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
}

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
    params.n_ctx = 512; params.n_batch = 512; params.n_ubatch = 512; params.n_seq_max = 1;
    const int device_threads =
        static_cast<int>(std::thread::hardware_concurrency());
    const int inference_threads = std::clamp(device_threads, 2, 4);
    params.n_threads = inference_threads;
    params.n_threads_batch = inference_threads;
    params.embeddings = true; params.pooling_type = LLAMA_POOLING_TYPE_CLS;
    params.attention_type = LLAMA_ATTENTION_TYPE_NON_CAUSAL;
    params.abort_callback = abort_callback; params.abort_callback_data = result;
    result->context = llama_init_from_model(model, params);
    if (!result->context) { delete result; return nullptr; }
    return result;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_run(void *handle, const int32_t *tokens, int count, float *output, int capacity) {
    if (!handle || !tokens || !output || count < 1 || count > 512) return -1;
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
    const bool encode_only =
        llama_model_has_encoder(state->model) && !llama_model_has_decoder(state->model);
    if (!encode_only) {
        if (auto *mem = llama_get_memory(state->context)) {
            llama_memory_clear(mem, true);
        }
    }
    const int result = encode_only
        ? llama_encode(state->context, batch)
        : llama_decode(state->context, batch);
    llama_batch_free(batch);
    if (result != 0 || state->cancelled.load(std::memory_order_relaxed)) return -3;
    float *embedding = llama_get_embeddings_seq(state->context, 0);
    if (!embedding) return -4;
    double norm = 0;
    for (int i = 0; i < dimension; ++i) {
        if (!std::isfinite(embedding[i])) return -5;
        norm += static_cast<double>(embedding[i]) * embedding[i];
    }
    if (!(norm > 0) || !std::isfinite(norm)) return -6;
    const float inverse = static_cast<float>(1.0 / std::sqrt(norm));
    for (int i = 0; i < dimension; ++i) output[i] = embedding[i] * inverse;
    return dimension;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_embed_text(void *handle, const char *text, float *output, int capacity) {
    if (!handle || !text || !output) return -1;
    auto *state = static_cast<RecallContext *>(handle);
    const size_t length = std::strlen(text);
    if (length == 0 || length > INT32_MAX) return -1;
    const auto *vocab = llama_model_get_vocab(state->model);
    std::vector<llama_token> tokens(512);
    auto tokenize = [&]() {
        return llama_tokenize(vocab, text, static_cast<int32_t>(length), tokens.data(),
                              static_cast<int32_t>(tokens.size()), true, false);
    };
    int count = tokenize();
    if (count < 0) {
        constexpr int max_tokens = 1 << 20;
        if (count == INT32_MIN || -count > max_tokens) return -2;
        tokens.resize(-count);
        count = tokenize();
    }
    // BGE WordPiece adds CLS and SEP. Keep both when clipping the body.
    if (count < 2 || count > static_cast<int>(tokens.size()) ||
        tokens.front() != 101 || tokens[count - 1] != 102) return -3;
    if (count > 512) {
        tokens[511] = tokens[count - 1];
        count = 512;
    }
    return bass_recall_run(handle, reinterpret_cast<const int32_t *>(tokens.data()), count, output, capacity);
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
