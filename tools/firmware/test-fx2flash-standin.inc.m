/* tools/firmware/test-fx2flash-standin.inc.m: a box with no firmware running, as an FX2-based box's flasher opens it to load
   Rane's bootstrap (tools/firmware/fx2flash.inc.m, stage 1), for its stand-in test. Shared by sl2flash and sl3flash
   (tools/shared.txt). The box's own stand-in (test-<flasher>-standin.m) includes it after is() and wrote(), and asks it
   g_loaded (the bootstrap was started: the box then runs it) and g_gone (the cable is out: the box answers nothing).

   It has the FX2's RAM and its CPU's reset, and takes only the EZ-USB's own request (0xA0). To the file WROTE it logs "ram" at
   the first write and "run" as the CPU is let go. What goes wrong is FAIL, at most one of:
     ram              a byte of the RAM reads back wrong
     dropped-buffers  the cable is pulled as the flasher makes its buffers
     dropped-write    after the tenth piece written
     dropped-read     after the tenth piece read back
     dropped-run      after the last piece read back, before the bootstrap is started
   As the cable is pulled, the buffers' memory goes too, as macOS 12 to 14 takes it away from under whoever still has the
   buffer: touching one then ends the flasher by a signal. */
#import <IOUSBHost/IOUSBHost.h>
#include <errno.h>
#include <mach/mach.h>
#include <sys/mman.h>

static bool g_loaded, g_gone;
#define IO_BUFFERS 4
static struct { void *at; size_t bytes; } g_io[IO_BUFFERS];   // the memory of every buffer that is still held
static int g_io_n;
static void cable_out(void) {
    g_gone = true;
    for (int i = 0; i < g_io_n; i++) mprotect(g_io[i].at, g_io[i].bytes, PROT_NONE);
}

/* ioDataWithCapacity:'s memory: whole pages of its own. */
@interface StandInIOData : NSMutableData
@end
@implementation StandInIOData { void *at; NSUInteger length; }
- (instancetype)initWithCapacity:(NSUInteger)n {
    if (!(self = [super init])) return nil;
    length = n;
    size_t bytes = (n + vm_page_size - 1) / vm_page_size * vm_page_size;
    at = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_ANON | MAP_SHARED, -1, 0);
    if (at == MAP_FAILED || g_io_n == IO_BUFFERS) { printf("stand-in: no memory for a buffer\n"); exit(99); }
    g_io[g_io_n].at = at;
    g_io[g_io_n++].bytes = bytes;
    return self;
}
- (NSUInteger)length { return length; }
- (const void *)bytes { return at; }
- (void *)mutableBytes { return at; }
- (void)dealloc {
    for (int i = 0; i < g_io_n; i++) if (g_io[i].at == at) { munmap(at, g_io[i].bytes); g_io[i] = g_io[--g_io_n]; break; }
}
@end

@implementation StandInUSBHostDevice { uint8_t ram[0x4000]; bool halted; int writes, reads; size_t top; }
- (instancetype)initWithIOService:(io_service_t)service options:(IOUSBHostObjectInitOptions)options
                            queue:(dispatch_queue_t)queue error:(NSError **)error
                  interestHandler:(IOUSBHostInterestHandler)handler { return [super init]; }
- (BOOL)sendDeviceRequest:(IOUSBDeviceRequest)r data:(NSMutableData *)data bytesTransferred:(NSUInteger *)sent
        completionTimeout:(NSTimeInterval)timeout error:(NSError **)error {
    bool in = r.bmRequestType == 0xC0, cpu = r.wValue == 0xE600;
    *sent = 0;
    if (g_gone || r.bRequest != 0xA0 || (!in && r.bmRequestType != 0x40) || r.wLength != data.length || (cpu && (in || r.wLength != 1)) ||
        (!cpu && (!halted || r.wValue + r.wLength > (int)sizeof ram))) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:g_gone ? ENXIO : EINVAL
                                            userInfo:@{ NSLocalizedDescriptionKey: g_gone ? @"no device" : @"refused" }];
        return NO;
    }
    *sent = r.wLength;
    if (cpu) {
        halted = ((const uint8_t *)data.bytes)[0] & 1;
        if (!halted) { g_loaded = true; wrote("run"); }
    } else if (in) {
        memcpy(data.mutableBytes, ram + r.wValue, r.wLength);
        if (is("FAIL", "ram") && r.wValue == 0x40) ((uint8_t *)data.mutableBytes)[3] ^= 1;
        if ((++reads == 10 && is("FAIL", "dropped-read")) || (r.wValue + r.wLength == (int)top && is("FAIL", "dropped-run"))) cable_out();
    } else {
        if (!writes) wrote("ram");
        memcpy(ram + r.wValue, data.bytes, r.wLength);
        top = r.wValue + r.wLength;
        if (++writes == 10 && is("FAIL", "dropped-write")) cable_out();
    }
    return YES;
}
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)capacity error:(NSError **)error {
    NSMutableData *d = [[StandInIOData alloc] initWithCapacity:capacity];
    if (is("FAIL", "dropped-buffers")) cable_out();
    return d;
}
- (void)destroy {}
@end
