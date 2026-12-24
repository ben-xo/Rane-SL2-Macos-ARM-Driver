// driver-facts.m — what the SL 2's driver says of the box that its Control Panel's BoxModel (SL2Panel.swift) repeats, one
// fact a line, as controlpaneltest prints the BoxModel's (--facts): test-control-panel.sh compares the two, so the panel's
// copy can't drift from the driver. Built with the driver's source and run on the host: no box, no CoreAudio server.
#include "SL2Device.m"

// A string the driver's device answers with, from its own property getter.
static void device_string(const char *what, AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef s = NULL;
    UInt32 size = sizeof s;
    char buf[256] = "";
    if (SL2_GetPropertyData(NULL, kObjDevice, 0, &a, 0, NULL, size, &size, &s) == 0 && s) {
        CFStringGetCString(s, buf, sizeof buf, kCFStringEncodingUTF8);
        CFRelease(s);
    }
    printf("%s %s\n", what, buf);
}

int main(void) {
    // The device's names and UID.
    device_string("name", kAudioObjectPropertyName);
    device_string("full name", kAudioObjectPropertyModelName);
    device_string("device uid", kAudioDevicePropertyDeviceUID);
    // Its custom properties' prefix: the status's selector without its last letter.
    printf("property prefix %c%c%c\n", (char)(kSL2PropStatus >> 24), (char)(kSL2PropStatus >> 16), (char)(kSL2PropStatus >> 8));
    // The USB IDs: the vendor's, and each model row's product ID.
    printf("vendor 0x%04x\n", VID);
    printf("products");
    for (size_t i = 0; i < NMODELS; i++) printf(" 0x%04x", kModels[i].pid);
    printf("\n");
    // ... and the one it reconnects with after HID 0x1a, which the driver doesn't open (plugin/SL2Models.h).
    printf("alt products 0x%04x\n", SL2_ALT_PID);
    // The decks and their thru notes, the channels metered (each deck's input and output, left and right), the rates.
    printf("decks %d\n", NDECKS);
    printf("thru notes");
    for (int d = 0; d < NDECKS; d++) printf(" 0x%02x", DECK_BASE + d * DECK_STRIDE);
    printf("\n");
    printf("meter channels %d\n", 2 * NCH);
    static const Float64 rates[] = { RATES };
    printf("rates");
    for (size_t i = 0; i < sizeof rates / sizeof *rates; i++) printf(" %d", (int)rates[i]);
    printf("\n");
    return 0;
}
