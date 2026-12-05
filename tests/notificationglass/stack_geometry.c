#include "../../iOS27Animations/NotificationGlass/NPGStackGeometry.h"
#include <assert.h>
#include <float.h>
#include <stdio.h>

int main(void) {
    const NPGStackRect front = {20, 100, 390, 80};
    const NPGStackRect middle = {27, 112, 376, 79};
    const NPGStackRect back = {34, 123, 362, 79};
    assert(NPGStackCoversRear(front, middle));
    assert(NPGStackCoversRear(front, back));
    assert(NPGStackCoversRear(middle, back));
    assert(!NPGStackCoversRear(back, middle));
    assert(!NPGStackCoversRear(middle, front));
    assert(!NPGStackCoversRear(front, front));

    // Expanded rows, loose overlap, a swiped card, and mismatched widths.
    assert(!NPGStackCoversRear(front, (NPGStackRect){20, 188, 390, 80}));
    assert(!NPGStackCoversRear(front, (NPGStackRect){20, 142, 390, 80}));
    assert(!NPGStackCoversRear(front, (NPGStackRect){-40, 112, 390, 80}));
    assert(!NPGStackCoversRear(front, (NPGStackRect){130, 112, 170, 80}));
    assert(!NPGStackCoversRear(front, (NPGStackRect){0, 112, 430, 80}));
    assert(!NPGStackCoversRear(front, (NPGStackRect){20, 101, 390, 80}));

    assert(!NPGValidStackRect((NPGStackRect){NAN, 100, 390, 80}));
    assert(!NPGValidStackRect((NPGStackRect){20, 100, 390, INFINITY}));
    assert(!NPGValidStackRect((NPGStackRect){DBL_MAX, 0, DBL_MAX, 80}));
    assert(!NPGValidStackRect((NPGStackRect){20, 100, 0, 80}));
    assert(!NPGValidStackRect((NPGStackRect){20, 100, 390, -80}));

    // The bottom edge cannot order a pair in both directions.
    for (int y = -50; y <= 50; ++y) {
        for (int x = -50; x <= 50; ++x) {
            const NPGStackRect other = {20 + x, 100 + y, 390, 80};
            assert(!(NPGStackCoversRear(front, other) && NPGStackCoversRear(other, front)));
        }
    }
    puts("stack geometry tests passed");
    return 0;
}
