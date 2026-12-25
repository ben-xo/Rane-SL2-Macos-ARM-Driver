/* tools/facts.c — the SL 2's facts for the shell tools, from plugin/SL2Models.h (tools/facts.inc.c says which): make facts
   writes tools/facts.sh with it. */
#include "SL2Models.h"
#define FACTS_VID    SL2_VID
#define FACTS_MODELS "plugin/SL2Models.h"
#include "facts.inc.c"

int main(void) { return facts_print(stdout, kRaneModels, RANE_NMODELS, FACTS_VID, FACTS_MODELS); }
