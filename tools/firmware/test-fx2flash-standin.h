// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * A stand-in for <IOUSBHost/IOUSBHost.h>, for the FX2-based boxes' flasher's stand-in test, shared by sl2flash and
 * sl3flash (tools/firmware/test-<flasher>-standin.sh), which copies it into a framework folder of its own
 * (IOUSBHost.framework/Headers/IOUSBHost.h) and puts that first on the framework search path when it builds the flasher.
 * It declares only what tools/firmware/fx2flash.inc.m uses of IOUSBHost, under a class name of its own, and
 * test-fx2flash-standin.inc.m implements it: the build doesn't link IOUSBHost, so the code that loads the bootstrap, which
 * opens the box directly, reaches the stand-in box and no device.
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/AppleUSBDefinitions.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>

typedef NS_OPTIONS(NSUInteger, IOUSBHostObjectInitOptions) { IOUSBHostObjectInitOptionsNone = 0 };
typedef void (^IOUSBHostInterestHandler)(id hostObject, uint32_t messageType, void *messageArgument);

#define IOUSBHostDevice StandInUSBHostDevice

@interface StandInUSBHostDevice : NSObject
- (instancetype)initWithIOService:(io_service_t)service options:(IOUSBHostObjectInitOptions)options
                            queue:(dispatch_queue_t)queue error:(NSError **)error
                  interestHandler:(IOUSBHostInterestHandler)handler;
- (BOOL)sendDeviceRequest:(IOUSBDeviceRequest)request data:(NSMutableData *)data bytesTransferred:(NSUInteger *)sent
        completionTimeout:(NSTimeInterval)timeout error:(NSError **)error;
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)capacity error:(NSError **)error;
- (void)destroy;
@end
