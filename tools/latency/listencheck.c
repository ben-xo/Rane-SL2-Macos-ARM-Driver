// listencheck <device> <status-fourcc> <queue-fourcc> [seconds]   (the device as common.h's find() takes it)
// A client that listens instead of polling, as the Api frameworks will (each Rane driver has a status property and a
// report queue property, each with a four-character code): it listens to the device's status and report
// queue, and to the system's device list; at each change of the list it finds the device again and moves its two
// listeners to it, whatever its AudioObjectID, then reads the queue once (a first read registers this process as a
// reader). It prints one line per notification, "<seconds since 1970, to the ms> <what>", what being status, queue,
// devices, or "listening <id>" / "no device" after a list change, and "start <id>" first. It never reads the status
// and never sends anything to the box. tools/lifecycle.sh runs it and counts its lines (its listen step). Runs for
// [seconds] (default: until stopped).
#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/time.h>
#include <unistd.h>
#include "common.h"

static const char *g_name;
static AudioObjectPropertySelector g_status, g_queue;
static AudioObjectID g_dev = kAudioObjectUnknown;   // the device the two listeners are on (only the list's listener changes it)

static void say(const char *what, unsigned id) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    if (id) printf("%ld.%03d %s %u\n", (long)tv.tv_sec, (int)(tv.tv_usec / 1000), what, id);
    else printf("%ld.%03d %s\n", (long)tv.tv_sec, (int)(tv.tv_usec / 1000), what);
    fflush(stdout);
}

// The queue read once: a first read registers this process with the driver, which then keeps its reports for it.
static void read_queue(AudioObjectID d) {
    AudioObjectPropertyAddress a = { g_queue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef q = NULL;
    UInt32 sz = sizeof q;
    if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &q) == noErr && q) CFRelease(q);
}

static OSStatus on_device(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *c) {
    for (UInt32 i = 0; i < n; i++) {
        // Each queue notification is read, as a client does, so the driver's reader stays this process's.
        if (a[i].mSelector == g_queue) { say("queue", 0); read_queue(o); }
        if (a[i].mSelector == g_status) say("status", 0);
    }
    return 0;
}

// Move the two listeners to the device the list has now (or none).
static void listen_to(AudioObjectID d) {
    AudioObjectPropertyAddress s = { g_status, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectPropertyAddress q = { g_queue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (g_dev != kAudioObjectUnknown) {
        AudioObjectRemovePropertyListener(g_dev, &s, on_device, NULL);
        AudioObjectRemovePropertyListener(g_dev, &q, on_device, NULL);
    }
    g_dev = d;
    if (d == kAudioObjectUnknown) { say("no device", 0); return; }
    AudioObjectAddPropertyListener(d, &s, on_device, NULL);
    AudioObjectAddPropertyListener(d, &q, on_device, NULL);
    say("listening", d);
    read_queue(d);
}

static OSStatus on_list(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *c) {
    say("devices", 0);
    listen_to(find(g_name));
    return 0;
}

// A four-character code as a selector; 0 if s isn't four characters.
static AudioObjectPropertySelector fourcc(const char *s) {
    for (int i = 0; i < 4; i++) if (!s[i]) return 0;
    if (s[4]) return 0;
    return ((AudioObjectPropertySelector)(unsigned char)s[0] << 24) | ((unsigned char)s[1] << 16) |
           ((unsigned char)s[2] << 8) | (unsigned char)s[3];
}

int main(int argc, char **argv) {
    if (argc < 4) { fprintf(stderr, "usage: listencheck <device> <status-fourcc> <queue-fourcc> [seconds]\n"); return 2; }
    g_name = argv[1]; g_status = fourcc(argv[2]); g_queue = fourcc(argv[3]);
    if (!g_status || !g_queue) { fprintf(stderr, "the properties are four-character codes, such as sl2s\n"); return 2; }
    // The HAL calls the listeners on a thread of its own (no run loop here).
    CFRunLoopRef none = NULL;
    AudioObjectPropertyAddress rl = { kAudioHardwarePropertyRunLoop, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectSetPropertyData(kAudioObjectSystemObject, &rl, 0, NULL, sizeof none, &none);
    // The list first, then the device as it is now.
    AudioObjectPropertyAddress list = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(kAudioObjectSystemObject, &list, on_list, NULL);
    AudioObjectID d = find(g_name);
    say("start", d);
    listen_to(d);
    // Then wait: the listeners do the rest. (usleep: sleep and pause aren't known to be on macOS 12.)
    for (long left = argc > 4 ? atoi(argv[4]) * 10L : -1; left != 0; left -= left > 0) usleep(100 * 1000);
    return 0;
}
