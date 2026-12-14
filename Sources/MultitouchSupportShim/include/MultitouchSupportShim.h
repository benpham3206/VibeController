#ifndef MULTITOUCH_SUPPORT_SHIM_H
#define MULTITOUCH_SUPPORT_SHIM_H
int restrictDirectNetworking(void);

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    float x;
    float y;
} MTSPoint;

typedef struct {
    MTSPoint position;
    MTSPoint velocity;
} MTSVector;

typedef enum {
    MTSStateNotTracking = 0,
    MTSStateStartInRange = 1,
    MTSStateHoverInRange = 2,
    MTSStateMakeTouch = 3,
    MTSStateTouching = 4,
    MTSStateBreakTouch = 5,
    MTSStateLingerInRange = 6,
    MTSStateOutOfRange = 7
} MTSState;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;
    MTSState state;
    int32_t fingerID;
    int32_t handID;
    MTSVector normalizedVector;
    float zTotal;
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    MTSVector absoluteVector;
    int32_t field14;
    int32_t field15;
    float zDensity;
} MTSTouch;

typedef CFTypeRef MTSDeviceRef;

typedef void (*MTSFrameCallbackRefconFunction)(MTSDeviceRef device,
                                               MTSTouch touches[],
                                               size_t numTouches,
                                               double timestamp,
                                               size_t frame,
                                               void *refcon);

CFArrayRef MTDeviceCreateList(void);
uint32_t MTDeviceGetService(MTSDeviceRef device) __attribute__((weak_import));
static inline uint32_t remoteService(MTSDeviceRef device) {
    return MTDeviceGetService ? MTDeviceGetService(device) : 0;
}
bool MTDeviceIsBuiltIn(MTSDeviceRef device) __attribute__((weak_import));
OSStatus MTDeviceStart(MTSDeviceRef device, int mode);
OSStatus MTDeviceStop(MTSDeviceRef device);
bool MTDeviceIsRunning(MTSDeviceRef device);
void MTRegisterContactFrameCallbackWithRefcon(MTSDeviceRef device, MTSFrameCallbackRefconFunction callback, void *refcon);
void MTUnregisterContactFrameCallback(MTSDeviceRef device, MTSFrameCallbackRefconFunction callback);

#endif
