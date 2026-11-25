#include "DockSwipeBridge.h"

#include <dispatch/dispatch.h>
#include <dlfcn.h>

// IOKit event layout verified by the StatsBar dock-swipe probe on macOS 27.
typedef struct __IOHIDEvent *HIDRef;
extern HIDRef IOHIDEventCreate(CFAllocatorRef, uint32_t, uint64_t, uint32_t);
extern void IOHIDEventSetSenderID(HIDRef, uint64_t);
extern void IOHIDEventSetEventFlags(HIDRef, uint32_t);
extern void IOHIDEventSetIntegerValue(HIDRef, uint32_t, CFIndex);
extern void IOHIDEventSetDoubleValue(HIDRef, uint32_t, double);
extern void IOHIDEventAppendEvent(HIDRef, HIDRef, uint32_t);

enum {
    DockEventType = 30,
    VelocityType = 9,
    SwipeType = 23,
    MotionField = (SwipeType << 16) + 1,
    ProgressField = (SwipeType << 16) + 2,
    FlavorField = (SwipeType << 16) + 5,
    DockPrimaryFlavor = 3,
    VelocityX = VelocityType << 16,
    VelocityY = VelocityX + 1,
    VelocityZ = VelocityX + 2,
    PhaseShift = 24
};

CGEventRef DockSwipeCreateEvent(DockSwipeMotion motion, DockSwipePhase phase,
                                double progress, double exitSpeed) {
    static void (*attachPayload)(CGEventRef, HIDRef);
    static dispatch_once_t loadBridge;
    dispatch_once(&loadBridge, ^{
        void *skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW | RTLD_LOCAL);
        if (skyLight) attachPayload = (void (*)(CGEventRef, HIDRef))dlsym(skyLight, "SLEventSetIOHIDEvent");
    });
    if (!attachPayload) return NULL;

    HIDRef payload = IOHIDEventCreate(kCFAllocatorDefault, SwipeType, 0, 0);
    if (!payload) return NULL;
    IOHIDEventSetSenderID(payload, 0);
    IOHIDEventSetEventFlags(payload, (uint32_t)phase << PhaseShift);
    IOHIDEventSetIntegerValue(payload, MotionField, motion);
    IOHIDEventSetIntegerValue(payload, FlavorField, DockPrimaryFlavor);
    IOHIDEventSetDoubleValue(payload, ProgressField, progress);

    if (phase == DockSwipePhaseEnded || phase == DockSwipePhaseCancelled) {
        HIDRef velocity = IOHIDEventCreate(kCFAllocatorDefault, VelocityType, 0, 0);
        if (!velocity) {
            CFRelease(payload);
            return NULL;
        }
        IOHIDEventSetSenderID(velocity, 0);
        IOHIDEventSetDoubleValue(velocity, VelocityX, exitSpeed);
        IOHIDEventSetDoubleValue(velocity, VelocityY, exitSpeed);
        IOHIDEventSetDoubleValue(velocity, VelocityZ, 0);
        IOHIDEventAppendEvent(payload, velocity, 0);
        CFRelease(velocity);
    }

    CGEventRef event = CGEventCreate(NULL);
    if (event) {
        CGEventSetType(event, (CGEventType)DockEventType);
        attachPayload(event, payload);
    }
    CFRelease(payload);
    return event;
}
