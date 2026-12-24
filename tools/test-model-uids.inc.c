/*
 * test-model-uids.inc.c — each model's device and model UIDs, as the shared rule builds them (rane_device_uid,
 * rane_model_uid in plugin/RaneModel.h), against what the released driver gives (make uidtest). The same in every
 * driver (tools/shared.txt). Users' Audio MIDI Setup settings and saved MIDI settings are kept under these UIDs, so
 * they must not change. Each driver's tools/test-model-uids.c includes its plugin/<Box>Models.h, defines DRIVER_ID and
 * kReleased (each row's device and model UID, as its last release's driver gives them, in kRaneModels' order), then
 * includes this. Prints each, then PASS or FAIL; exit 0 or 1.
 */
#include <stdio.h>
#include <string.h>

int main(void) {
    int bad = 0;
    size_t n = sizeof kReleased / sizeof *kReleased;
    if (n != RANE_NMODELS) { printf("FAIL  %zu released UIDs for %zu models\n", n, (size_t)RANE_NMODELS); bad++; }
    for (size_t i = 0; i < RANE_NMODELS && i < n; i++) {
        char dev[128], mod[128];
        rane_device_uid(dev, sizeof dev, DRIVER_ID, &kRaneModels[i]);
        rane_model_uid(mod, sizeof mod, DRIVER_ID, &kRaneModels[i]);
        int d = strcmp(dev, kReleased[i][0]) == 0, m = strcmp(mod, kReleased[i][1]) == 0;
        printf("%s  %s: device %s (released: %s)\n", d ? "PASS" : "FAIL", kRaneModels[i].title, dev, d ? "the same" : kReleased[i][0]);
        printf("%s  %s: model  %s (released: %s)\n", m ? "PASS" : "FAIL", kRaneModels[i].title, mod, m ? "the same" : kReleased[i][1]);
        bad += !d + !m;
    }
    if (bad) { printf("test-model-uids: FAIL (%d)\n", bad); return 1; }
    printf("test-model-uids: PASS (every model's UIDs as released: %zu of %zu)\n", (size_t)RANE_NMODELS, (size_t)RANE_NMODELS);
    return 0;
}
