// devlist [uid-prefix]   every CoreAudio device the Mac lists, one line each: "<UID>\t<name>"; with a prefix, only those
// whose UID starts with it. tools/lifecycle.sh counts a driver's devices with it, by their UID ("com.rane.<slug>.hal.device",
// which each Rane driver's device UID starts with), since a device's name can be its model's, not the latency tools'
// name for the device. Exit status 0.
#include <CoreAudio/CoreAudio.h>
#include <stdio.h>

// A device's string property, into buf ("" if it has none).
static void str(AudioObjectID d, AudioObjectPropertySelector sel, char *buf, size_t len) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef v = NULL;
    UInt32 sz = sizeof v;
    buf[0] = 0;
    if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &v) || !v) return;
    CFStringGetCString(v, buf, (CFIndex)len, kCFStringEncodingUTF8);
    CFRelease(v);
}

// s starts with prefix. (A loop: clang makes strncmp and strlen of the library's prefix tests, and neither is known to be
// on macOS 12.)
static int starts_with(const char *s, const char *prefix) {
    while (*prefix) if (*s++ != *prefix++) return 0;
    return 1;
}

int main(int argc, char **argv) {
    // The devices (up to 64).
    AudioObjectPropertyAddress a = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 sz = 0;
    AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, NULL, &sz);
    AudioObjectID ids[64];
    if (sz > sizeof ids) sz = sizeof ids;
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &sz, ids);
    // Each one's UID and name, where its UID starts with the prefix.
    for (UInt32 i = 0; i < sz / sizeof(AudioObjectID); i++) {
        char uid[256], name[256];
        str(ids[i], kAudioDevicePropertyDeviceUID, uid, sizeof uid);
        if (argc > 1 && !starts_with(uid, argv[1])) continue;
        str(ids[i], kAudioObjectPropertyName, name, sizeof name);
        printf("%s\t%s\n", uid, name);
    }
    return 0;
}
