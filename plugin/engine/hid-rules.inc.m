/* plugin/engine/hid-rules.inc.m: how the driver reads what comes back from the box on its HID IN pipe: whether a reply
   refuses its command (reply_refused), whether a report is the reply hid_cmd awaits (reply_is_awaited), and whether a
   report that isn't is one of the box's own or a reply that came too late (report_is_boxs). The same in the four
   drivers (tools/shared.txt), as every box answers with Rane's one HID core: [0] the command, [1..4] the request's tag,
   [5..] the reply. The driver's plugin/<BOX>Device.m includes it before hid_read, with CMD_EEPROM_WRITE defined. It
   isn't built on its own: it is part of the driver's one translation unit. The driver's engine doc describes this
   code, and its bug catalogue has its history. */

#ifndef ENGINE_DEBUG
#error "the driver defines ENGINE_DEBUG (0 or 1) before it includes an engine file"
#endif

/* A reply refuses its command: 0xFF the command is rejected, 0xFE refused (a bridge packet with no computer on the
   other port), 0xFD the firmware updater is busy with the other port's update. */
#define HID_REFUSED_MIN 0xFD
static bool reply_refused(const uint8_t *b) { return b[0] >= HID_REFUSED_MIN; }

/* The report is the reply to the command hid_cmd awaits (cmd, tagged seq; rseq is the report's tag): that command, or a
   refusal, with its tag. A refused EEPROM write (0x02, written only by the firmware tools) carries a stale tag, so while
   one is awaited any rejection is its answer. */
static bool reply_is_awaited(const uint8_t *b, uint32_t rseq, uint8_t cmd, uint32_t seq) {
    if (rseq == seq && (b[0] == cmd || reply_refused(b))) return true;
    return b[0] == 0xFF && cmd == CMD_EEPROM_WRITE;
}

/* A report that isn't an awaited reply is the box's own when bytes [1..3], where a reply has its tag, are Rane's vendor
   ID and the high byte of a product ID (1C C5 00, as the boxes with a Hidi core report) or zero (as a box whose firmware
   leaves the tag bytes clear reports); otherwise
   it is a reply that came after hid_cmd gave up. A tag looks like either only once in 2^24 commands, and then a reply is
   only logged as a report of a type the driver doesn't know. */
static bool report_is_boxs(const uint8_t *b) {
    return (b[1] == 0x1C && b[2] == 0xC5 && b[3] == 0x00) || (b[1] == 0 && b[2] == 0 && b[3] == 0);
}
