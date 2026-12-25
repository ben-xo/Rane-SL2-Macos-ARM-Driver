/* tools/test-facts.c — tools/facts.inc.c on stand-in model tables (make factstest; the same in the four drivers): one
   model's facts, its name and channels with them; several models' IDs in order, each alternate after its model's and none
   where a model has none, with no name or channels; a box that doesn't report its power supply; and a fact for the
   driver as a whole that differs between models refused, with nothing printed. */
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include "RaneModel.h"
#include "facts.inc.c"

static int failed;
static void check(const char *what, bool ok) { printf("%s  %s\n", ok ? "PASS" : "FAIL", what); failed += !ok; }

/* What facts_print writes for these rows, and its result. */
static int print(const RaneModel *rows, size_t n, char **text) {
    size_t size = 0;
    FILE *f = open_memstream(text, &size);
    int rc = facts_print(f, rows, n, 7365, "plugin/Test.h");
    fclose(f);
    return rc;
}

int main(void) {
    static const double two[] = { 44100, 48000 }, one[] = { 48000 }, other[] = { 96000 };
    char *t = NULL;

    // One model, with an alternate: every fact, its name and channels too.
    const RaneModel solo[] = { { .pid = 19, .alt_pid = 20, .nch_out = 4, .nch_in = 6, .name = "Box", .title = "Box",
                                 .rates = two, .nrates = 2, .rate_owner = RANE_RATE_HOST, .thru_pairs = 2,
                                 .phono_switches = 1, .reports_power = true } };
    check("one model: printed", print(solo, 1, &t) == 0);
    check("  its IDs, the alternate after its own",
          strstr(t, "\nUSB_ID=\"7365 19\"\n") && strstr(t, "\nUSB_ID_ALL=\"7365 19 7365 20\"\n"));
    check("  its power supply, rates in order, who sets them, its decks and switches",
          strstr(t, "\nREPORTS_POWER=\"yes\"\n") && strstr(t, "\nRATES=\"44100 48000\"\n") && strstr(t, "\nRATE_CONTROL=host\n") &&
          strstr(t, "\nNDECKS_THRU=2\n") && strstr(t, "\nSWITCHES_REPORTED=1\n"));
    check("  its name and channels", strstr(t, "\nDEV=\"Box\"\n") && strstr(t, "\nNCH_IN=6\nNCH_OUT=4\n"));
    free(t);

    // Several models: each one's IDs in the table's order, an alternate only where a model has one; no name or channels;
    // a box that reports no power supply, at one fixed rate.
    const RaneModel many[] = {
        { .pid = 17, .alt_pid = 18, .name = "A", .title = "A", .rates = one, .nrates = 1, .rate_owner = RANE_RATE_FIXED },
        { .pid = 9, .alt_pid = 0, .name = "B", .title = "B", .rates = one, .nrates = 1, .rate_owner = RANE_RATE_FIXED },
        { .pid = 4, .alt_pid = 5, .name = "C", .title = "C", .rates = one, .nrates = 1, .rate_owner = RANE_RATE_FIXED } };
    check("several models: printed", print(many, 3, &t) == 0);
    check("  their IDs in order, each alternate after its model's",
          strstr(t, "\nUSB_ID=\"7365 17 7365 9 7365 4\"\n") && strstr(t, "\nUSB_ID_ALL=\"7365 17 7365 18 7365 9 7365 4 7365 5\"\n"));
    check("  no power supply reported: said, as empty", strstr(t, "\nREPORTS_POWER=\"\"\n") && strstr(t, "\nRATE_CONTROL=fixed\n"));
    check("  no name or channels", !strstr(t, "DEV=") && !strstr(t, "NCH_IN=") && !strstr(t, "NCH_OUT="));
    free(t);

    // A fact for the driver as a whole that differs between models: refused, nothing printed.
    RaneModel differ[] = { many[0], many[1] };
    differ[1].rates = other;
    check("models whose rates differ: refused, nothing printed", print(differ, 2, &t) == 1 && t[0] == 0);
    free(t);

    printf("test-facts: %s\n", failed ? "FAIL" : "PASS");
    return failed != 0;
}
