#pragma once
#include <cstddef>
#include <cstdint>

namespace I27LD {
// Called with the renderer lock held and only by the completion of the
// owning command buffer. Unpooled textures and old devices may be absent.
template<class Slots, class Texture>
void releaseCompleted(Slots &slots, Texture a, Texture b, Texture c, Texture crop) {
    unsigned remaining = !!a + !!b + !!c + !!crop;
    if (!remaining) return;
    for (auto &slot : slots) {
        if (!slot.inUse) continue;
        if (slot.texture == a || slot.texture == b || slot.texture == c || slot.texture == crop) {
            slot.inUse = false;
            if (!--remaining) break;
        }
    }
}

// Preserve a bounded working set for fully visible pods when scrolling creates
// many one-off clipped sizes. Only exact dimensions/format are ever reused.
inline constexpr std::size_t kReservedPodTextures = 16;

template<class Slots>
std::size_t textureVictim(const Slots &slots, bool fullPod) {
    const auto end = slots.size();
    auto transient = end, pod = end;
    std::size_t pods = 0;
    for (std::size_t i = 0; i < end; ++i) {
        const auto &s = slots[i];
        pods += s.fullPod;
        if (s.inUse) continue;
        auto &oldest = s.fullPod ? pod : transient;
        if (oldest == end || s.lastUsedFrame < slots[oldest].lastUsedFrame) oldest = i;
    }
    // A clipped request cannot reduce the complete-pod working set below
    // the reservation. Beyond that floor, keep the normal LRU policy.
    if ((fullPod && pods < kReservedPodTextures) ||
        (!fullPod && pods <= kReservedPodTextures)) {
        if (transient != end || !fullPod) return transient;
    }
    if (transient == end) return pod;
    if (pod == end) return transient;
    return slots[pod].lastUsedFrame < slots[transient].lastUsedFrame ? pod : transient;
}
}
