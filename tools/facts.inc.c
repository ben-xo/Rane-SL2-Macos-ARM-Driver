/* tools/facts.inc.c: the device's facts for the shell tools, from its model table (the rows of plugin/RaneModel.h in the
   driver's <Box>Models.h), printed as tools/facts.sh: an assignment a line, for the scripts that source it after
   tools/device.sh. The same in the four drivers (tools/shared.txt). Each driver's tools/facts.c includes its models
   header, defines FACTS_VID (its USB vendor ID) and FACTS_MODELS (the header, named in the file's first line), and
   includes this file; `make facts` writes tools/facts.sh with it, and `make factstest` fails where the committed file
   isn't what it writes.

   For the driver as a whole, the same for every model (one that differs is refused: nothing printed, exit 1):
     USB_ID             each model's "<vendor> <product>", decimal, in the table's order: the IDs the driver opens
     USB_ID_ALL         each model's, followed by its alternate where it has one (alt_pid): every identity it shows on USB
     REPORTS_POWER      yes where the box reports its power supply, "" where it doesn't
     RATES              its sample rates, in the row's order
     RATE_CONTROL       who sets the rate: host (the Mac), box (its own control) or fixed (one rate)
     NDECKS_THRU        the stereo pairs with analogue thru
     SWITCHES_REPORTED  the LINE / PHONO switches the box reports
   Where the driver has one model only (with several, its device block sets these, from the status at run time):
     DEV                the CoreAudio device's name (the row's name)
     NCH_IN, NCH_OUT    its channels, each way */
#include <stdio.h>
#include <string.h>

/* Print the facts of n rows from the vendor vid, the header from named, to out. 0, or 1 where the rows differ in a fact
   for the driver as a whole (said on stderr). */
static int facts_print(FILE *out, const RaneModel *rows, size_t n, unsigned vid, const char *from) {
    /* Every fact for the driver as a whole, the same in each row. */
    for (size_t i = 1; i < n; i++) {
        const RaneModel *a = &rows[0], *b = &rows[i];
        bool same = a->reports_power == b->reports_power && a->rate_owner == b->rate_owner && a->nrates == b->nrates &&
                    a->thru_pairs == b->thru_pairs && a->phono_switches == b->phono_switches;
        for (unsigned r = 0; same && r < a->nrates; r++) same = a->rates[r] == b->rates[r];
        if (!same) {
            fprintf(stderr, "facts: the models %s and %s differ in a fact the shell tools hold for the driver as a whole\n",
                    a->title, b->title);
            return 1;
        }
    }
    fprintf(out, "# tools/facts.sh: the device's facts for the shell tools, from %s (tools/facts.c,\n", from);
    fprintf(out, "# tools/facts.inc.c, which says what each is). Written by make facts: never edited. Sourced after tools/device.sh.\n");
    fprintf(out, "# shellcheck shell=sh disable=SC2034\n");
    /* The USB IDs: each model's, then each model's and its alternate's. */
    fprintf(out, "USB_ID=\"");
    for (size_t i = 0; i < n; i++) fprintf(out, "%s%u %u", i ? " " : "", vid, rows[i].pid);
    fprintf(out, "\"\nUSB_ID_ALL=\"");
    for (size_t i = 0; i < n; i++) {
        fprintf(out, "%s%u %u", i ? " " : "", vid, rows[i].pid);
        if (rows[i].alt_pid) fprintf(out, " %u %u", vid, rows[i].alt_pid);
    }
    fprintf(out, "\"\n");
    /* What the box has and reports, and its rates. */
    fprintf(out, "REPORTS_POWER=\"%s\"\n", rows[0].reports_power ? "yes" : "");
    fprintf(out, "RATES=\"");
    for (unsigned r = 0; r < rows[0].nrates; r++) fprintf(out, "%s%.0f", r ? " " : "", rows[0].rates[r]);
    fprintf(out, "\"\nRATE_CONTROL=%s\n", rows[0].rate_owner == RANE_RATE_BOX ? "box" : rows[0].rate_owner == RANE_RATE_FIXED ? "fixed" : "host");
    fprintf(out, "NDECKS_THRU=%u\n", rows[0].thru_pairs);
    fprintf(out, "SWITCHES_REPORTED=%u\n", rows[0].phono_switches);
    /* One model: its name and channels. */
    if (n == 1) {
        fprintf(out, "DEV=\"%s\"\n", rows[0].name);
        fprintf(out, "NCH_IN=%u\nNCH_OUT=%u\n", rows[0].nch_in, rows[0].nch_out);
    }
    return 0;
}
