#include "PlanetsPrivate.h"
#include <dlfcn.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>

typedef CGError (*SetFrontProcessFn)(ProcessSerialNumber *, uint32_t, uint32_t);
typedef int (*MainConnectionFn)(void);
typedef CGError (*GetWindowBoundsFn)(int, uint32_t, CGRect *);
typedef CGError (*GetFrontProcessFn)(ProcessSerialNumber *);
typedef CFArrayRef (*CopySpacesForWindowsFn)(int, int, CFArrayRef);
typedef CFArrayRef (*CopyDisplaySpacesFn)(int);
typedef uint64_t (*GetActiveSpaceFn)(int);

static SetFrontProcessFn setFrontProcess;
static MainConnectionFn mainConnection;
static GetWindowBoundsFn getWindowBounds;
static GetFrontProcessFn getFrontProcess;
static CopySpacesForWindowsFn copySpacesForWindows;
static CopyDisplaySpacesFn copyDisplaySpaces;
static GetActiveSpaceFn getActiveSpace;

// SAFETY: SkyLight symbols are loaded via dlsym and null-checked before every call.
static void load(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (!skylight) return;
        setFrontProcess = (SetFrontProcessFn)dlsym(skylight, "_SLPSSetFrontProcessWithOptions");
        mainConnection = (MainConnectionFn)dlsym(skylight, "SLSMainConnectionID");
        getWindowBounds = (GetWindowBoundsFn)dlsym(skylight, "SLSGetWindowBounds");
        getFrontProcess = (GetFrontProcessFn)dlsym(skylight, "_SLPSGetFrontProcess");
        copySpacesForWindows = (CopySpacesForWindowsFn)dlsym(skylight, "SLSCopySpacesForWindows");
        copyDisplaySpaces = (CopyDisplaySpacesFn)dlsym(skylight, "SLSCopyManagedDisplaySpaces");
        getActiveSpace = (GetActiveSpaceFn)dlsym(skylight, "SLSGetActiveSpace");
    });
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static bool psn_for_pid(pid_t pid, ProcessSerialNumber *psn) {
    return GetProcessForPID(pid, psn) == noErr;
}
#pragma clang diagnostic pop

bool planets_activate_process(pid_t pid) {
    load();
    if (!setFrontProcess) return false;
    ProcessSerialNumber psn;
    if (!psn_for_pid(pid, &psn)) return false;
    return setFrontProcess(&psn, 0, 0x400) == kCGErrorSuccess;
}

bool planets_window_bounds(CGWindowID windowID, CGRect *outBounds) {
    load();
    if (mainConnection && getWindowBounds) {
        return getWindowBounds(mainConnection(), windowID, outBounds) == kCGErrorSuccess;
    }
    const void *values[] = { (const void *)(uintptr_t)windowID };
    CFArrayRef ids = CFArrayCreate(NULL, values, 1, NULL);
    CFArrayRef list = CGWindowListCreateDescriptionFromArray(ids);
    CFRelease(ids);
    bool found = false;
    if (list && CFArrayGetCount(list) > 0) {
        CFDictionaryRef info = CFArrayGetValueAtIndex(list, 0);
        CFDictionaryRef bounds = CFDictionaryGetValue(info, kCGWindowBounds);
        found = bounds && CGRectMakeWithDictionaryRepresentation(bounds, outBounds);
    }
    if (list) CFRelease(list);
    return found;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
pid_t planets_front_process(void) {
    load();
    if (!getFrontProcess) return -1;
    ProcessSerialNumber psn;
    if (getFrontProcess(&psn) != kCGErrorSuccess) return -1;
    pid_t pid = -1;
    if (GetProcessPID(&psn, &pid) != noErr) return -1;
    return pid;
}
#pragma clang diagnostic pop

uint64_t planets_window_space(CGWindowID windowID) {
    load();
    if (!mainConnection || !copySpacesForWindows) return 0;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberSInt32Type, &windowID);
    CFArrayRef ids = CFArrayCreate(NULL, (const void **)&number, 1, &kCFTypeArrayCallBacks);
    CFRelease(number);
    CFArrayRef spaces = copySpacesForWindows(mainConnection(), 7, ids);
    CFRelease(ids);
    uint64_t space = 0;
    if (spaces && CFArrayGetCount(spaces) == 1) {
        CFNumberGetValue(CFArrayGetValueAtIndex(spaces, 0), kCFNumberSInt64Type, &space);
    }
    if (spaces) CFRelease(spaces);
    return space;
}

static uint64_t space_id(CFDictionaryRef space) {
    uint64_t id = 0;
    CFNumberRef number = space ? CFDictionaryGetValue(space, CFSTR("ManagedSpaceID")) : NULL;
    if (number) CFNumberGetValue(number, kCFNumberSInt64Type, &id);
    return id;
}

int planets_display_spaces(uint64_t space, uint64_t *ids, bool *fullScreen, int max, uint64_t *current) {
    load();
    if (!mainConnection || !copyDisplaySpaces) return 0;
    if (space == 0 && getActiveSpace) space = getActiveSpace(mainConnection());
    CFArrayRef displays = copyDisplaySpaces(mainConnection());
    if (!displays) return 0;
    int count = 0;
    for (CFIndex d = 0; d < CFArrayGetCount(displays) && count == 0; d++) {
        CFDictionaryRef display = CFArrayGetValueAtIndex(displays, d);
        CFArrayRef spaces = CFDictionaryGetValue(display, CFSTR("Spaces"));
        if (!spaces) continue;
        bool has = false;
        for (CFIndex i = 0; i < CFArrayGetCount(spaces); i++) {
            if (space_id(CFArrayGetValueAtIndex(spaces, i)) == space) { has = true; break; }
        }
        if (!has) continue;
        for (CFIndex i = 0; i < CFArrayGetCount(spaces) && count < max; i++) {
            CFDictionaryRef entry = CFArrayGetValueAtIndex(spaces, i);
            int type = 0;
            CFNumberRef number = CFDictionaryGetValue(entry, CFSTR("type"));
            if (number) CFNumberGetValue(number, kCFNumberIntType, &type);
            ids[count] = space_id(entry);
            fullScreen[count] = type == 4;
            count++;
        }
        *current = space_id(CFDictionaryGetValue(display, CFSTR("Current Space")));
    }
    CFRelease(displays);
    return count;
}

uint64_t planets_active_space(void) {
    load();
    return getActiveSpace && mainConnection ? getActiveSpace(mainConnection()) : 0;
}

static CGEventRef attachSwipe(CGEventRef event, CFDataRef payload) {
    CFDataRef data = CGEventCreateData(NULL, event);
    if (!data) return NULL;
    const UInt8 version[] = { 0, 0, 0, 2 };
    CFIndex length = CFDataGetLength(payload);
    // SAFETY: Only attach IOKit's own data when CoreGraphics uses the known version and the field length fits.
    bool supported = length > 0 && length <= UINT16_MAX && CFDataGetLength(data) >= sizeof(version) &&
                     memcmp(CFDataGetBytePtr(data), version, sizeof(version)) == 0;
    CFMutableDataRef packet = supported ? CFDataCreateMutableCopy(NULL, 0, data) : NULL;
    CFRelease(data);
    if (!packet) return NULL;
    const UInt8 hid[] = { length >> 8, length & 255, 0x10, 109 };
    CFDataAppendBytes(packet, hid, sizeof(hid));
    CFDataAppendBytes(packet, CFDataGetBytePtr(payload), length);
    CGEventRef result = CGEventCreateFromData(NULL, packet);
    CFRelease(packet);
    return result;
}

CGEventRef planets_create_dock_event(CGGesturePhase phase, bool rightward) {
    typedef CFTypeRef (*DockEvent)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, double, double, double, uint32_t);
    typedef CFTypeRef (*VelocityEvent)(CFAllocatorRef, uint64_t, double, double, double, uint32_t);
    typedef void (*AppendEvent)(CFTypeRef, CFTypeRef, uint32_t);
    typedef void (*SetPhase)(CFTypeRef, uint32_t);
    typedef CFDataRef (*EventData)(CFAllocatorRef, CFTypeRef);
    static DockEvent create;
    static VelocityEvent velocity;
    static AppendEvent append;
    static SetPhase setPhase;
    static EventData serialize;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (!kit) return;
        create = (DockEvent)dlsym(kit, "IOHIDEventCreateDockSwipeEvent");
        velocity = (VelocityEvent)dlsym(kit, "IOHIDEventCreateVelocityEvent");
        append = (AppendEvent)dlsym(kit, "IOHIDEventAppendEvent");
        setPhase = (SetPhase)dlsym(kit, "IOHIDEventSetPhase");
        serialize = (EventData)dlsym(kit, "IOHIDEventCreateData");
    });
    if (!create || !setPhase || !serialize || !velocity || !append) return NULL;

    enum { dockControl = 30, dockSwipe = 23, horizontal = 1 };
    uint64_t now = mach_absolute_time();
    double direction = rightward ? -1 : 1;
    double progress = direction / 65536;
    double speed = phase == kCGGesturePhaseEnded ? direction * 8192 : 0;
    CFTypeRef swipe = create(NULL, now, 0, horizontal, progress, 0.5, 0.5, 0);
    if (!swipe) return NULL;
    setPhase(swipe, phase);
    if (speed != 0) {
        CFTypeRef release = velocity(NULL, now, speed, 0, 0, 0);
        if (!release) {
            CFRelease(swipe);
            return NULL;
        }
        append(swipe, release, 0);
        CFRelease(release);
    }
    CFDataRef payload = serialize(NULL, swipe);
    CFRelease(swipe);
    if (!payload) return NULL;

    CGEventRef result = NULL;
    CGEventRef event = CGEventCreate(NULL);
    if (event) {
        CGEventSetType(event, dockControl);
        CGEventSetIntegerValueField(event, 110, dockSwipe);
        CGEventSetIntegerValueField(event, 123, horizontal);
        CGEventSetDoubleValueField(event, 124, progress);
        CGEventSetDoubleValueField(event, 129, speed);
        CGEventSetIntegerValueField(event, 132, phase);
        CGEventSetIntegerValueField(event, 134, phase);
        result = attachSwipe(event, payload);
        CFRelease(event);
    }
    CFRelease(payload);
    return result;
}
