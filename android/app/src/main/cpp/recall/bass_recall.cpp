#include <android/log.h>
#include <llama.h>
#include <atomic>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <cstdlib>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace {
struct RecallModel { llama_model *model = nullptr; };
struct RecallContext {
    llama_model *model = nullptr;
    llama_context *context = nullptr;
    std::atomic<bool> cancelled{false};
};
bool abort_callback(void *data) {
    return static_cast<RecallContext *>(data)->cancelled.load(std::memory_order_relaxed);
}

constexpr int kMaxTokens = 512;
constexpr int kMaxBatch = 8;

// Tokenizes text and keeps BERT special tokens when clipping the body.
// Returns the token count or a negative error code.
int tokenize_limited(const llama_vocab *vocab, const char *text, size_t length,
                     int max_tokens, std::vector<llama_token> &tokens) {
    tokens.resize(kMaxTokens);
    auto tokenize = [&]() {
        return llama_tokenize(vocab, text, static_cast<int32_t>(length), tokens.data(),
                              static_cast<int32_t>(tokens.size()), true, false);
    };
    int count = tokenize();
    if (count < 0) {
        // llama_tokenize returns the buffer size it needs when it overflows.
        constexpr int probe_limit = 1 << 20;
        if (count == INT32_MIN || -count > probe_limit) return -2;
        tokens.resize(-count);
        count = tokenize();
    }
    // BGE WordPiece adds CLS and SEP. Keep both when clipping the body.
    if (count < 2 || count > static_cast<int>(tokens.size()) ||
        tokens.front() != 101 || tokens[count - 1] != 102) return -3;
    if (count > max_tokens) {
        tokens[max_tokens - 1] = tokens[count - 1];
        count = max_tokens;
    }
    tokens.resize(count);
    return count;
}

// Writes a normalized pooled embedding into out. Returns the dimension or a
// negative error code.
int normalize_seq_embedding(llama_context *context, const llama_model *model, llama_seq_id seq, float *out) {
    const int dimension = llama_model_n_embd(model);
    float *embedding = llama_get_embeddings_seq(context, seq);
    if (!embedding) return -4;
    double norm = 0;
    for (int i = 0; i < dimension; ++i) {
        if (!std::isfinite(embedding[i])) return -5;
        norm += static_cast<double>(embedding[i]) * embedding[i];
    }
    if (!(norm > 0) || !std::isfinite(norm)) return -6;
    const float inverse = static_cast<float>(1.0 / std::sqrt(norm));
    for (int i = 0; i < dimension; ++i) out[i] = embedding[i] * inverse;
    return dimension;
}
}

extern "C" int bass_recall_embed_text_limited(void *handle, const char *text, int max_tokens, float *output, int capacity);

extern "C" __attribute__((visibility("default"))) void *bass_recall_model_load(const char *path, int threads) {
    if (!path || threads < 1 || threads > 16) return nullptr;
    llama_backend_init();
    llama_model_params params = llama_model_default_params();
    params.n_gpu_layers = 0;
    auto *result = new RecallModel();
    result->model = llama_model_load_from_file(path, params);
    if (!result->model) { delete result; return nullptr; }
    return result;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_dimension(void *handle) {
    if (!handle) return 0;
    return llama_model_n_embd(static_cast<RecallModel *>(handle)->model);
}

extern "C" __attribute__((visibility("default"))) void *bass_recall_context_create(void *handle, int threads) {
    if (!handle || threads < 1 || threads > 16) return nullptr;
    auto *model = static_cast<RecallModel *>(handle)->model;
    auto *result = new RecallContext();
    result->model = model;
    auto params = llama_context_default_params();
    params.n_ctx = kMaxTokens; params.n_batch = kMaxTokens; params.n_ubatch = kMaxTokens;
    params.n_seq_max = kMaxBatch;
    // The caller (Dart) decides the thread budget; big.LITTLE phones stall when
    // inference threads spill onto LITTLE cores behind a sync barrier.
    const int device_threads =
        static_cast<int>(std::thread::hardware_concurrency());
    const int inference_threads =
        std::clamp(threads, 1, std::max(1, std::min(4, device_threads)));
    params.n_threads = inference_threads;
    params.n_threads_batch = inference_threads;
    params.embeddings = true; params.pooling_type = LLAMA_POOLING_TYPE_CLS;
    params.attention_type = LLAMA_ATTENTION_TYPE_NON_CAUSAL;
    params.abort_callback = abort_callback; params.abort_callback_data = result;
    result->context = llama_init_from_model(model, params);
    if (!result->context) { delete result; return nullptr; }
    return result;
}

// Runs one encode pass over a pre-built batch and normalizes the pooled
// embedding of every sequence that carries logits into outputs[s].
// Returns the number of sequences written, or a negative error code.
int run_batch(llama_context *context, const llama_model *model, llama_batch &batch, int sequences,
              float *outputs, int dimension) {
    const bool encode_only =
        llama_model_has_encoder(model) && !llama_model_has_decoder(model);
    if (!encode_only) {
        if (auto *mem = llama_get_memory(context)) {
            llama_memory_clear(mem, true);
        }
    }
    const int result = encode_only
        ? llama_encode(context, batch)
        : llama_decode(context, batch);
    if (result != 0) return -3;
    for (int s = 0; s < sequences; ++s) {
        const int written = normalize_seq_embedding(context, model, s, outputs + s * dimension);
        if (written < 0) return written;
    }
    return sequences;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_run(void *handle, const int32_t *tokens, int count, float *output, int capacity) {
    if (!handle || !tokens || !output || count < 1 || count > kMaxTokens) return -1;
    auto *state = static_cast<RecallContext *>(handle);
    const int dimension = llama_model_n_embd(state->model);
    if (capacity != dimension) return -2;
    state->cancelled.store(false, std::memory_order_relaxed);
    auto batch = llama_batch_init(count, 0, 1);
    batch.n_tokens = count;
    for (int i = 0; i < count; ++i) {
        batch.token[i] = tokens[i]; batch.pos[i] = i;
        batch.n_seq_id[i] = 1; batch.seq_id[i][0] = 0; batch.logits[i] = 1;
    }
    const int result = run_batch(state->context, state->model, batch, 1, output, dimension);
    llama_batch_free(batch);
    if (state->cancelled.load(std::memory_order_relaxed)) return -3;
    if (result < 0) return result;
    return dimension;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_embed_text(void *handle, const char *text, float *output, int capacity) {
    return bass_recall_embed_text_limited(handle, text, kMaxTokens, output, capacity);
}

extern "C" __attribute__((visibility("default"))) int bass_recall_embed_text_limited(void *handle, const char *text, int max_tokens, float *output, int capacity) {
    if (!handle || !text || !output) return -1;
    auto *state = static_cast<RecallContext *>(handle);
    const size_t length = std::strlen(text);
    if (length == 0 || length > INT32_MAX) return -1;
    const int limit = std::clamp(max_tokens, 2, kMaxTokens);
    const auto *vocab = llama_model_get_vocab(state->model);
    std::vector<llama_token> tokens;
    const int count = tokenize_limited(vocab, text, length, limit, tokens);
    if (count < 0) return count;
    return bass_recall_run(handle, reinterpret_cast<const int32_t *>(tokens.data()), count, output, capacity);
}

extern "C" __attribute__((visibility("default"))) int bass_recall_embed_batch(void *handle, const char *const *texts, int count, int max_tokens, float *output, int capacity) {
    if (!handle || !texts || !output) return -1;
    if (count < 1 || count > kMaxBatch) return -1;
    auto *state = static_cast<RecallContext *>(handle);
    const int dimension = llama_model_n_embd(state->model);
    if (capacity != count * dimension) return -2;
    const int limit = std::clamp(max_tokens, 2, kMaxTokens);
    const auto *vocab = llama_model_get_vocab(state->model);

    // Tokenize every text first; one bad input fails the whole call so the
    // caller does not silently store partial batches.
    std::vector<std::vector<llama_token>> tokenized(count);
    for (int s = 0; s < count; ++s) {
        const char *text = texts[s];
        if (!text) return -1;
        const size_t length = std::strlen(text);
        if (length == 0 || length > INT32_MAX) return -1;
        const int rc = tokenize_limited(vocab, text, length, limit, tokenized[s]);
        if (rc < 0) return rc;
    }

    state->cancelled.store(false, std::memory_order_relaxed);

    // The encoder reads each submitted batch in one pass (non-causal attention
    // requires n_ubatch >= n_tokens), so slice the work at sequence boundaries
    // whenever the pending tokens would exceed the context's physical batch.
    const uint32_t n_ubatch = llama_n_ubatch(state->context);
    int done = 0;
    while (done < count) {
        if (state->cancelled.load(std::memory_order_relaxed)) return -3;
        int end = done + 1;
        int pending = static_cast<int>(tokenized[done].size());
        while (end < count) {
            const int next = pending + static_cast<int>(tokenized[end].size());
            if (next > static_cast<int>(n_ubatch)) break;
            pending = next;
            ++end;
        }
        const int sequences = end - done;
        auto batch = llama_batch_init(pending, 0, 1);
        batch.n_tokens = pending;
        int idx = 0;
        for (int s = done; s < end; ++s) {
            const auto &tokens = tokenized[s];
            for (int p = 0; p < static_cast<int>(tokens.size()); ++p, ++idx) {
                batch.token[idx] = tokens[p];
                batch.pos[idx] = static_cast<llama_pos>(p);
                batch.n_seq_id[idx] = 1;
                batch.seq_id[idx][0] = static_cast<llama_seq_id>(s - done);
                batch.logits[idx] = 1;
            }
        }
        const int rc = run_batch(state->context, state->model, batch, sequences,
                                 output + done * dimension, dimension);
        llama_batch_free(batch);
        if (rc < 0) return rc;
        done = end;
        // embeddings for seq ids [0, sequences) were written relative to the
        // slice base in outputs, so each slice reuses seq ids 0..n-1.
    }
    if (state->cancelled.load(std::memory_order_relaxed)) return -3;
    return count;
}

extern "C" __attribute__((visibility("default"))) void bass_recall_cancel(void *handle) {
    if (handle) static_cast<RecallContext *>(handle)->cancelled.store(true, std::memory_order_relaxed);
}
extern "C" __attribute__((visibility("default"))) void bass_recall_context_destroy(void *handle) {
    if (!handle) return;
    auto *state = static_cast<RecallContext *>(handle);
    if (state->context) llama_free(state->context);
    delete state;
}
extern "C" __attribute__((visibility("default"))) void bass_recall_model_destroy(void *handle) {
    if (!handle) return;
    auto *state = static_cast<RecallModel *>(handle);
    if (state->model) llama_model_free(state->model);
    delete state;
}
