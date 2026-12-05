#pragma once

#include <math.h>
#include <stdbool.h>

typedef struct {
    double x, y, width, height;
} NPGStackRect;

static inline bool NPGValidStackRect(NPGStackRect rect) {
    return isfinite(rect.x) && isfinite(rect.y) &&
        isfinite(rect.width) && isfinite(rect.height) &&
        rect.width > 2.0 && rect.height > 2.0 &&
        isfinite(rect.x + rect.width) && isfinite(rect.y + rect.height);
}

// Geometry is only a candidate. The caller must also verify list membership
// and that the covering card is drawn above the rear card.
static inline bool NPGStackCoversRear(NPGStackRect front, NPGStackRect rear) {
    if (!NPGValidStackRect(front) || !NPGValidStackRect(rear)) return false;
    const double width = fmin(front.width, rear.width);
    const double height = fmin(front.height, rear.height);
    const double deltaX = (rear.x + rear.width * 0.5) - (front.x + front.width * 0.5);
    const double tail = (rear.y + rear.height) - (front.y + front.height);
    if (fabs(deltaX) > fmax(3.0, width * 0.04) || rear.width < front.width * 0.80 ||
        rear.width > front.width * 1.05 || tail <= 1.0 ||
        tail > fmin(36.0, height * 0.50)) return false;

    const double horizontal = fmin(front.x + front.width, rear.x + rear.width) - fmax(front.x, rear.x);
    const double vertical = fmin(front.y + front.height, rear.y + rear.height) - fmax(front.y, rear.y);
    return horizontal >= width * 0.92 && vertical >= height * 0.60;
}
