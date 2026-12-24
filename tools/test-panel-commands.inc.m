/*
 * test-panel-commands.inc.m — the box-neutral part of a status tool's command test (make paneltest), the same in
 * every driver (tools/shared.txt). Each driver's tools/test-panel-commands.m defines PANEL_NAME (its tool's command
 * name, such as "sl2panel"), replaces CoreAudio's calls and its box with stand-ins, includes the tool's source with
 * its main (int argc, const char *argv[]) renamed panel_main, then includes this, which gives:
 *   check(line, rc, want): runs the tool with the command line `line` (words split at spaces, at most 7); a case
 *     that passes if it exits `rc` and printed `want` to either output;
 *   expect(ok, fmt, ...): a case of the wrapper's own, its failure described by fmt;
 *   finish(): the summary line; the test's exit status (0 PASS, 1 FAIL).
 */
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int bad, cases;

/* Run a command line; its exit status, and everything it printed to either output holding `want`. */
static void check(const char *line, int rc, const char *want) {
    char words[128]; const char *argv[8] = { PANEL_NAME }; int argc = 1;
    snprintf(words, sizeof words, "%s", line);
    for (char *w = strtok(words, " "); w && argc < 8; w = strtok(NULL, " ")) argv[argc++] = w;
    fflush(stdout); fflush(stderr);
    char path[] = "/tmp/test-panel-commands.XXXXXX"; int f = mkstemp(path), out = dup(1), err = dup(2);
    if (f < 0 || out < 0 || err < 0) { printf("FAIL  couldn't capture the output\n"); exit(1); }
    unlink(path); dup2(f, 1); dup2(f, 2);
    int got = panel_main(argc, argv);
    fflush(stdout); fflush(stderr); dup2(out, 1); dup2(err, 2); close(out); close(err);
    static char all[8192]; ssize_t n = pread(f, all, sizeof all - 1, 0); close(f); all[n > 0 ? n : 0] = 0;
    cases++;
    if (got != rc || !strstr(all, want)) { bad++; printf("FAIL  " PANEL_NAME " %s: exit %d, wanted %d and \"%s\" in:\n%s", line, got, rc, want, all); }
}

/* A case of the wrapper's own: passes if ok; otherwise prints FAIL and the description. */
static void expect(bool ok, const char *fmt, ...) {
    cases++;
    if (ok) return;
    bad++;
    va_list a; va_start(a, fmt);
    printf("FAIL  "); vprintf(fmt, a); printf("\n");
    va_end(a);
}

/* The summary; the exit status. */
static int finish(void) {
    if (bad) { printf("test-panel-commands: FAIL (%d of %d)\n", bad, cases); return 1; }
    printf("test-panel-commands: PASS (%d checks)\n", cases);
    return 0;
}
