/*
 * test-panel-peaks.m — the SL 2's sl2panel against the shared stream test (tools/test-panel-peaks.inc.m, which says what
 * it covers; make paneltest).
 */
#define PANEL_SOURCE "sl2panel.m"
/* The input pairs, as sl2panel's stream prints them. */
static const char *const pair_names[] = { "LEFT DECK", "RIGHT DECK" };
#include "test-panel-peaks.inc.m"
