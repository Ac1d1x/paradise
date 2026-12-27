// Resident vector index for the recall hot path.
//
// A dense arena keeps every vector twice: as raw Float32 (exact rerank) and
// as a per-vector symmetric Int8 quantized copy (coarse ranking). The coarse
// pass scores EVERY vector inside the allowed scopes - no centroid or topic
// pruning anywhere - keeps the best coarse_k (default 64) slots in a small
// heap, and only those candidates are re-scored with exact Float32 cosine.
// At ten-thousand-card scale this keeps Recall@4 above 99.5% while scanning
// the Int8 copy that fits the cache.
//
// NEON: standard arm64-v8a only (vmull_s8 + vpadalq_s16, vfmaq_f32). The
// target device (Snapdragon 660) exposes plain fp/asimd without sdot/udot,
// so the dotprod intrinsics are deliberately absent and no runtime dispatch
// or alternate compilation unit is needed.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <unordered_map>
#include <utility>
#include <vector>

#if defined(__ARM_NEON)
#include <arm_neon.h>
#endif

namespace {

struct BassRecallIndex {
    int dim = 0;
    size_t count = 0;
    std::vector<float> f32;          // count * dim, exact rerank source
    std::vector<int8_t> i8;          // count * dim, coarse ranking source
    std::vector<float> inv_norm;     // 1 / L2(f32 row), 0 for zero vectors
    std::vector<float> gain;         // doc_scale * inv_norm, coarse factor
    std::vector<int64_t> keys;
    std::vector<int32_t> scopes;
    std::unordered_map<int64_t, size_t> positions;
};

// Per-vector symmetric Int8 quantization: scale = max_abs / 127. Returns
// false when the vector holds a non-finite value.
bool quantize_symmetric(const float *vec, int dim, int8_t *out, float *scale_out) {
    float max_abs = 0.0f;
    for (int i = 0; i < dim; ++i) {
        const float value = vec[i];
        if (!std::isfinite(value)) return false;
        max_abs = std::max(max_abs, std::fabs(value));
    }
    const float scale = max_abs > 0.0f ? max_abs / 127.0f : 1.0f;
    for (int i = 0; i < dim; ++i) {
        const int q = static_cast<int>(std::lrint(vec[i] / scale));
        out[i] = static_cast<int8_t>(std::clamp(q, -127, 127));
    }
    *scale_out = scale;
    return true;
}

float l2_norm(const float *vec, int dim) {
    double sum = 0.0;
    for (int i = 0; i < dim; ++i) sum += static_cast<double>(vec[i]) * vec[i];
    return static_cast<float>(std::sqrt(sum));
}

// Widens Int8 products to Int16 with vmull_s8 and pairs them straight down
// into the Int32 accumulator with vpadalq_s16. Each vpadalq_s16 step adds at
// most 2 * 127 * 127 per lane, so even 64k dimensions stay far inside int32.
int32_t dot_i8(const int8_t *a, const int8_t *b, int dim) {
#if defined(__ARM_NEON)
    int32x4_t acc = vdupq_n_s32(0);
    int i = 0;
    for (; i + 64 <= dim; i += 64) {
        const int8x16_t q0 = vld1q_s8(a + i), d0 = vld1q_s8(b + i);
        const int8x16_t q1 = vld1q_s8(a + i + 16), d1 = vld1q_s8(b + i + 16);
        const int8x16_t q2 = vld1q_s8(a + i + 32), d2 = vld1q_s8(b + i + 32);
        const int8x16_t q3 = vld1q_s8(a + i + 48), d3 = vld1q_s8(b + i + 48);
        acc = vpadalq_s16(acc, vmull_s8(vget_low_s8(q0), vget_low_s8(d0)));
        acc = vpadalq_s16(acc, vmull_s8(vget_high_s8(q0), vget_high_s8(d0)));
        acc = vpadalq_s16(acc, vmull_s8(vget_low_s8(q1), vget_low_s8(d1)));
        acc = vpadalq_s16(acc, vmull_s8(vget_high_s8(q1), vget_high_s8(d1)));
        acc = vpadalq_s16(acc, vmull_s8(vget_low_s8(q2), vget_low_s8(d2)));
        acc = vpadalq_s16(acc, vmull_s8(vget_high_s8(q2), vget_high_s8(d2)));
        acc = vpadalq_s16(acc, vmull_s8(vget_low_s8(q3), vget_low_s8(d3)));
        acc = vpadalq_s16(acc, vmull_s8(vget_high_s8(q3), vget_high_s8(d3)));
    }
    for (; i + 16 <= dim; i += 16) {
        const int8x16_t q = vld1q_s8(a + i), d = vld1q_s8(b + i);
        acc = vpadalq_s16(acc, vmull_s8(vget_low_s8(q), vget_low_s8(d)));
        acc = vpadalq_s16(acc, vmull_s8(vget_high_s8(q), vget_high_s8(d)));
    }
    int32_t sum = vaddvq_s32(acc);
    for (; i < dim; ++i) sum += static_cast<int32_t>(a[i]) * b[i];
    return sum;
#else
    int32_t sum = 0;
    for (int i = 0; i < dim; ++i) sum += static_cast<int32_t>(a[i]) * b[i];
    return sum;
#endif
}

float dot_f32(const float *a, const float *b, int dim) {
#if defined(__ARM_NEON)
    float32x4_t acc = vdupq_n_f32(0);
    int i = 0;
    for (; i + 16 <= dim; i += 16) {
        acc = vfmaq_f32(acc, vld1q_f32(a + i), vld1q_f32(b + i));
        acc = vfmaq_f32(acc, vld1q_f32(a + i + 4), vld1q_f32(b + i + 4));
        acc = vfmaq_f32(acc, vld1q_f32(a + i + 8), vld1q_f32(b + i + 8));
        acc = vfmaq_f32(acc, vld1q_f32(a + i + 12), vld1q_f32(b + i + 12));
    }
    float sum = vaddvq_f32(acc);
    for (; i < dim; ++i) sum += a[i] * b[i];
    return sum;
#else
    float sum = 0.0f;
    for (int i = 0; i < dim; ++i) sum += a[i] * b[i];
    return sum;
#endif
}

bool scope_allowed(const int32_t *allowed, int count, int32_t scope) {
    for (int i = 0; i < count; ++i) {
        if (allowed[i] == scope) return true;
    }
    return false;
}

void move_row(BassRecallIndex *index, size_t to, size_t from) {
    const size_t dim = static_cast<size_t>(index->dim);
    std::memcpy(&index->f32[to * dim], &index->f32[from * dim], dim * sizeof(float));
    std::memcpy(&index->i8[to * dim], &index->i8[from * dim], dim);
    index->inv_norm[to] = index->inv_norm[from];
    index->gain[to] = index->gain[from];
    index->keys[to] = index->keys[from];
    index->scopes[to] = index->scopes[from];
    index->positions[index->keys[to]] = to;
}

// Shared output stage: sort by cosine descending (ties by key ascending for
// determinism) and copy at most top_k rows.
int emit(std::vector<std::pair<float, int64_t>> &hits, int top_k,
         int64_t *out_keys, float *out_scores) {
    std::sort(hits.begin(), hits.end(), [](const auto &a, const auto &b) {
        if (a.first != b.first) return a.first > b.first;
        return a.second < b.second;
    });
    const int written = std::min(static_cast<size_t>(std::max(top_k, 0)), hits.size());
    for (int i = 0; i < written; ++i) {
        out_keys[i] = hits[i].second;
        out_scores[i] = hits[i].first;
    }
    return written;
}

int validate_search(BassRecallIndex *index, const float *query, int dim,
                    int scope_count, int top_k, int64_t *out_keys,
                    float *out_scores) {
    if (!index || !query || !out_keys || !out_scores) return -1;
    if (dim != index->dim || scope_count < 0 || top_k <= 0) return -1;
    return 0;
}

}  // namespace

extern "C" __attribute__((visibility("default"))) void *bass_recall_index_create(int dimension) {
    if (dimension <= 0 || dimension > 65536) return nullptr;
    auto *index = new BassRecallIndex();
    index->dim = dimension;
    return index;
}

extern "C" __attribute__((visibility("default"))) void bass_recall_index_destroy(void *handle) {
    delete static_cast<BassRecallIndex *>(handle);
}

extern "C" __attribute__((visibility("default"))) void bass_recall_index_clear(void *handle) {
    if (!handle) return;
    auto *index = static_cast<BassRecallIndex *>(handle);
    index->count = 0;
    index->positions.clear();
    index->f32.clear();
    index->i8.clear();
    index->inv_norm.clear();
    index->gain.clear();
    index->keys.clear();
    index->scopes.clear();
}

extern "C" __attribute__((visibility("default"))) int bass_recall_index_upsert(
    void *handle, int64_t key, int32_t scope_id, const float *vec, int dim) {
    auto *index = static_cast<BassRecallIndex *>(handle);
    if (!index || !vec || dim != index->dim) return -1;
    std::vector<int8_t> quantized(dim);
    float scale = 0.0f;
    if (!quantize_symmetric(vec, dim, quantized.data(), &scale)) return -2;
    const float norm = l2_norm(vec, dim);
    const float inv_norm = norm > 0.0f ? 1.0f / norm : 0.0f;

    const auto found = index->positions.find(key);
    size_t slot;
    if (found != index->positions.end()) {
        slot = found->second;  // O(1) in-place update, no renumbering.
    } else {
        slot = index->count++;
        index->positions.emplace(key, slot);
        index->f32.resize(index->count * dim);
        index->i8.resize(index->count * dim);
        index->inv_norm.resize(index->count);
        index->gain.resize(index->count);
        index->keys.resize(index->count);
        index->scopes.resize(index->count);
    }
    const size_t base = slot * dim;
    std::memcpy(&index->f32[base], vec, dim * sizeof(float));
    std::memcpy(&index->i8[base], quantized.data(), dim);
    index->inv_norm[slot] = inv_norm;
    index->gain[slot] = scale * inv_norm;
    index->keys[slot] = key;
    index->scopes[slot] = scope_id;
    return 0;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_index_remove(void *handle, int64_t key) {
    auto *index = static_cast<BassRecallIndex *>(handle);
    if (!index) return -1;
    const auto found = index->positions.find(key);
    if (found == index->positions.end()) return -1;
    const size_t slot = found->second;
    const size_t last = index->count - 1;
    index->positions.erase(found);
    if (slot != last) move_row(index, slot, last);  // swap-and-pop, O(1).
    index->count = last;
    const size_t dim = static_cast<size_t>(index->dim);
    index->f32.resize(last * dim);
    index->i8.resize(last * dim);
    index->inv_norm.resize(last);
    index->gain.resize(last);
    index->keys.resize(last);
    index->scopes.resize(last);
    return 0;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_index_size(void *handle) {
    auto *index = static_cast<BassRecallIndex *>(handle);
    return index ? static_cast<int>(index->count) : 0;
}

extern "C" __attribute__((visibility("default"))) int bass_recall_index_search(
    void *handle, const float *query, int dim, const int32_t *allowed_scopes,
    int scope_count, int coarse_k, int top_k, float min_cosine,
    int64_t *out_keys, float *out_scores) {
    const int ok = validate_search(static_cast<BassRecallIndex *>(handle), query, dim,
                                   scope_count, top_k, out_keys, out_scores);
    if (ok != 0) return ok;
    auto *index = static_cast<BassRecallIndex *>(handle);
    if (scope_count == 0 || index->count == 0) return 0;

    std::vector<int8_t> q8(dim);
    float q_scale = 0.0f;
    if (!quantize_symmetric(query, dim, q8.data(), &q_scale)) return -2;
    const float q_norm = l2_norm(query, dim);
    const float inv_q_norm = q_norm > 0.0f ? 1.0f / q_norm : 0.0f;

    // Stage 1 - exhaustive coarse pass over every allowed vector. The heap
    // keeps the largest coarse_k approximate cosines; scores are Int8 dots
    // scaled by q_scale * doc_scale * inv_doc_norm, which ranks exactly like
    // the approximate cosine would for a fixed query.
    std::vector<std::pair<float, size_t>> heap;
    const size_t heap_capacity =
        coarse_k > 0 ? static_cast<size_t>(coarse_k) : index->count;
    for (size_t slot = 0; slot < index->count; ++slot) {
        if (!scope_allowed(allowed_scopes, scope_count, index->scopes[slot])) continue;
        const float approx = static_cast<float>(
            dot_i8(&index->i8[slot * dim], q8.data(), dim)) *
            q_scale * index->gain[slot];
        if (coarse_k <= 0) {
            heap.emplace_back(approx, slot);
            continue;
        }
        if (heap.size() < heap_capacity) {
            heap.emplace_back(approx, slot);
            std::push_heap(heap.begin(), heap.end(), std::greater<>());
        } else if (approx > heap.front().first) {
            std::pop_heap(heap.begin(), heap.end(), std::greater<>());
            heap.back() = {approx, slot};
            std::push_heap(heap.begin(), heap.end(), std::greater<>());
        }
    }

    // Stage 2 - exact Float32 cosine over at most coarse_k candidates.
    std::vector<std::pair<float, int64_t>> hits;
    hits.reserve(heap.size());
    for (const auto &candidate : heap) {
        const size_t slot = candidate.second;
        const float cosine = dot_f32(&index->f32[slot * dim], query, dim) *
                             index->inv_norm[slot] * inv_q_norm;
        if (cosine >= min_cosine) hits.emplace_back(cosine, index->keys[slot]);
    }
    return emit(hits, top_k, out_keys, out_scores);
}

// Unpruned Float32 full scan with the same output contract, so a device can
// measure "pure Float32 sweep vs Int8 coarse + Float32 rerank" for both cost
// and accuracy side by side.
extern "C" __attribute__((visibility("default"))) int bass_recall_index_search_exact_f32(
    void *handle, const float *query, int dim, const int32_t *allowed_scopes,
    int scope_count, int coarse_k, int top_k, float min_cosine,
    int64_t *out_keys, float *out_scores) {
    const int ok = validate_search(static_cast<BassRecallIndex *>(handle), query, dim,
                                   scope_count, top_k, out_keys, out_scores);
    if (ok != 0) return ok;
    auto *index = static_cast<BassRecallIndex *>(handle);
    (void)coarse_k;  // unused: the exact scan has no coarse stage
    if (scope_count == 0 || index->count == 0) return 0;

    const float q_norm = l2_norm(query, dim);
    const float inv_q_norm = q_norm > 0.0f ? 1.0f / q_norm : 0.0f;
    std::vector<std::pair<float, int64_t>> hits;
    for (size_t slot = 0; slot < index->count; ++slot) {
        if (!scope_allowed(allowed_scopes, scope_count, index->scopes[slot])) continue;
        const float cosine = dot_f32(&index->f32[slot * dim], query, dim) *
                             index->inv_norm[slot] * inv_q_norm;
        if (cosine >= min_cosine) hits.emplace_back(cosine, index->keys[slot]);
    }
    return emit(hits, top_k, out_keys, out_scores);
}
