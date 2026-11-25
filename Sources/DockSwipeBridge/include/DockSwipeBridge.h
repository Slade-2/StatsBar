#ifndef STATSBAR_DOCK_SWIPE_BRIDGE_H
#define STATSBAR_DOCK_SWIPE_BRIDGE_H

#include <CoreGraphics/CoreGraphics.h>

typedef CF_ENUM(uint32_t, DockSwipeMotion) {
    DockSwipeMotionHorizontal = 1,
    DockSwipeMotionVertical = 2,
};

typedef CF_ENUM(uint32_t, DockSwipePhase) {
    DockSwipePhaseBegan = 1,
    DockSwipePhaseChanged = 2,
    DockSwipePhaseEnded = 4,
    DockSwipePhaseCancelled = 8,
};

CGEventRef _Nullable DockSwipeCreateEvent(DockSwipeMotion motion, DockSwipePhase phase,
                                          double progress, double exitSpeed) CF_RETURNS_RETAINED;

#endif
