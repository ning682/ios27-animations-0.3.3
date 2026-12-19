#include "../iOS27Animations/LiquidDesktopFeature/I27LDTextureAdmission.h"
#include <cassert>
#include <cstdio>
#include <vector>

struct Slot {
    int size;
    bool fullPod;
    bool inUse;
    std::uint64_t lastUsedFrame;
};

int main() {
    struct Item { int texture; bool inUse; };
    for (int shift=0; shift<48; ++shift) for (int mask=0; mask<16; ++mask) {
        std::vector<Item> pool;
        for (int i=0;i<48;++i) pool.push_back({1+(i+shift)%48, (i%3)!=0});
        auto before=pool;
        const int a=(mask&1)?1:0, b=(mask&2)?10:0, c=(mask&4)?35:0, crop=(mask&8)?48:0;
        I27LD::releaseCompleted(pool,a,b,c,crop);
        for (int i=0;i<48;++i) {
            const auto k=before[i].texture;
            assert(pool[i].inUse==(before[i].inUse && k!=a && k!=b && k!=c && k!=crop));
        }
    }
    std::puts("PASS: 768 completion cases; 36864 ownership checks");
    // Model clipped cards with varying sizes interleaved with a recurring set
    // of complete cards. No rendering, frame-rate or power claim is implied.
    std::vector<Slot> lru, guarded;
    std::uint64_t seq = 0;
    unsigned lruPodMiss = 0, guardedPodMiss = 0;
    auto use = [&](auto &pool, int size, bool pod, bool protect, unsigned &miss) {
        for (auto &slot : pool) {
            if (!slot.inUse && slot.size == size) {
                slot.fullPod |= pod;
                slot.lastUsedFrame = ++seq;
                return;
            }
        }
        if (pod) ++miss;
        if (pool.size() == 48) {
            auto victim = protect ? I27LD::textureVictim(pool, pod) : pool.size();
            if (!protect) {
                for (std::size_t i = 0; i < pool.size(); ++i) {
                    if (!pool[i].inUse && (victim == pool.size() ||
                        pool[i].lastUsedFrame < pool[victim].lastUsedFrame)) victim = i;
                }
            }
            if (victim == pool.size()) return; // uncached checkout
            assert(!pool[victim].inUse);
            pool.erase(pool.begin() + victim);
        }
        pool.push_back({size, pod, false, ++seq});
    };
    for (int pass = 0; pass < 10; ++pass) {
        for (int i = 0; i < 12; ++i) {
            use(lru, i, true, false, lruPodMiss);
            use(guarded, i, true, true, guardedPodMiss);
        }
        for (int i = 0; i < 60; ++i) {
            const int size = 100 + pass * 60 + i;
            use(lru, size, false, false, lruPodMiss);
            use(guarded, size, false, true, guardedPodMiss);
        }
    }
    assert(lruPodMiss == 120 && guardedPodMiss == 12);
    assert(lru.size() == 48 && guarded.size() == 48);

    // Never recycle anything still owned by an unfinished command buffer.
    for (auto &slot : guarded) slot.inUse = true;
    assert(I27LD::textureVictim(guarded, false) == guarded.size());
    assert(I27LD::textureVictim(guarded, true) == guarded.size());
    std::vector<Slot> busy(48, {0, false, true, 10});
    for (std::size_t i = 0; i < I27LD::kReservedPodTextures; ++i)
        busy[i] = {0, true, false, i};
    assert(I27LD::textureVictim(busy, false) == busy.size());
    assert(I27LD::textureVictim(busy, true) == 0);
    busy[16] = {0, true, false, 100};
    assert(I27LD::textureVictim(busy, false) == 0);
    std::printf("Synthetic scrolling trace: %u -> %u complete-card allocation misses; 48-slot cap and in-flight protection verified\n", lruPodMiss, guardedPodMiss);

    // Verify bucketed scratch dimensions, zero-allocation App Library scrolling,
    // single-triple-per-frame sharing, and zero-VRAM idle reclamation.
    assert(I27LD::alignBucket(0) == 64);
    assert(I27LD::alignBucket(1) == 64);
    assert(I27LD::alignBucket(64) == 64);
    assert(I27LD::alignBucket(65) == 128);
    assert(I27LD::alignBucket(255) == 256);

    auto fullPodBucket = I27LD::scratchBucketDims(255, 255, true);
    assert(fullPodBucket.width == 256 && fullPodBucket.height == 256);
    for (std::size_t h = 20; h <= 255; h += 13) {
        auto clippedPodBucket = I27LD::scratchBucketDims(255, h, true);
        assert(clippedPodBucket.width == 256 && clippedPodBucket.height == 256);
    }
    auto smallFolderBucket = I27LD::scratchBucketDims(97, 97, false);
    assert(smallFolderBucket.width == 128 && smallFolderBucket.height == 128);

    struct FastSlot {
        int texture;
        std::size_t width, height;
        int format;
        bool inUse;
        std::uint64_t lastUsedFrame;
        bool fullPod;
    };
    struct FastCmdEntry {
        std::uintptr_t cmdKey;
        std::size_t width, height;
        int format;
        int t0, t1, t2;
    };
    std::vector<FastSlot> fastPool;
    std::vector<FastCmdEntry> activeCmds;
    int nextTexId = 1;
    std::uint64_t fastSeq = 0;
    unsigned totalAllocs = 0;
    unsigned totalCompletionHandlers = 0;

    // Simulate 600 frames of 120Hz App Library scrolling (10 full pods + 4 moving clipped pods/frame).
    for (int frame = 0; frame < 600; ++frame) {
        const std::uintptr_t cmdKey = static_cast<std::uintptr_t>(0x1000 + frame);
        activeCmds.clear();
        for (int pod = 0; pod < 14; ++pod) {
            const std::size_t blurW = 255;
            const std::size_t blurH = (pod < 4) ? static_cast<std::size_t>(24 + ((frame * 7 + pod * 41) % 230)) : 255;
            const auto hit = I27LD::findActiveCmdScratch(activeCmds, cmdKey, blurW, blurH, 80, 80);
            if (hit != activeCmds.size()) continue;
            // Checkout triple (scratchA bucketed, detailTex & coarseTex exact-matched to scratchA).
            auto checkout = [&](std::size_t w, std::size_t h, bool exact) -> std::pair<int, std::pair<std::size_t, std::size_t>> {
                std::size_t idx = fastPool.size();
                if (exact) {
                    for (std::size_t i = 0; i < fastPool.size(); ++i) {
                        if (!fastPool[i].inUse && fastPool[i].width == w && fastPool[i].height == h && fastPool[i].format == 80) {
                            idx = i;
                            break;
                        }
                    }
                } else {
                    idx = I27LD::findReusableScratch(fastPool, w, h, 80, true);
                }
                if (idx != fastPool.size()) {
                    fastPool[idx].inUse = true;
                    fastPool[idx].lastUsedFrame = ++fastSeq;
                    return {fastPool[idx].texture, {fastPool[idx].width, fastPool[idx].height}};
                }
                auto b = exact ? I27LD::BucketDims{w, h} : I27LD::scratchBucketDims(w, h, true);
                ++totalAllocs;
                int id = nextTexId++;
                if (fastPool.size() < I27LD::kMaxFastPooledTextures) {
                    fastPool.push_back({id, b.width, b.height, 80, true, ++fastSeq, true});
                }
                return {id, {b.width, b.height}};
            };
            auto [t0, dims] = checkout(blurW, blurH, false);
            auto [t1, dims1] = checkout(dims.first, dims.second, true);
            auto [t2, dims2] = checkout(dims.first, dims.second, true);
            assert(dims1 == dims && dims2 == dims);
            activeCmds.push_back({cmdKey, dims.first, dims.second, 80, t0, t1, t2});
            ++totalCompletionHandlers;
        }
        // Complete GPU command buffer.
        for (const auto &e : activeCmds) {
            I27LD::releaseCompleted(fastPool, e.t0, e.t1, e.t2, 0);
        }
    }
    assert(totalAllocs == 3);
    assert(totalCompletionHandlers == 600);
    assert(fastPool.size() == 3);

    // Idle trim must never evict in-use textures and must drop resident VRAM to 0 when idle.
    fastPool[0].inUse = true;
    assert(I27LD::trimIdleTextures(fastPool, 0) == 2);
    assert(fastPool.size() == 1 && fastPool[0].inUse);
    fastPool[0].inUse = false;
    assert(I27LD::trimIdleTextures(fastPool, 0) == 1);
    assert(fastPool.empty());
    std::puts("PASS: 600-frame App Library scroll trace: 3 total allocs (0 scroll churn), 1 completion/frame, idle VRAM -> 0");
}
