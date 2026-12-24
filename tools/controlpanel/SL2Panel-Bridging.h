/*
 * SL2Panel-Bridging.h — the C the SL 2's Control Panel imports (build-app.sh's STATUS_HEADER): the driver's status
 * layout and the box's model row (plugin/SL2Models.h), with what Swift needs to read the row.
 */
#include "../../plugin/RaneStatus.h"
#include "../../plugin/SL2Models.h"

/* The table's rows, which Swift can't count itself in a C array. */
static inline size_t rane_model_count(void) { return RANE_NMODELS; }
static inline const RaneModel *rane_model_at(size_t i) { return &kRaneModels[i]; }
/* The driver's ID, which its models' device UIDs start with (rane_device_uid). */
static const char *const kDriverID = SL2_DRIVER_ID;
