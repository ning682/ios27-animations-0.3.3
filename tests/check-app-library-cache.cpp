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
}
