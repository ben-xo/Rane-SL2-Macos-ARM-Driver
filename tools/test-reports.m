// test-reports.m — the SL 2's driver against the shared report test (tools/test-reports.inc.m, which says what it covers),
// and the SL 2's own cases: its notes, note 0x00 logged in mid-stream only, and its deck and rate commands' bytes (make
// reporttest). Needs no box, and opens none.
#define DRIVER_SOURCE "SL2Device.m"
#define DRIVER(fn)    SL2_##fn
#define OWN_PROPS     kSL2PropHIDCommand, kSL2PropStatus, kSL2PropUnsolQueue, kSL2PropMeters, kSL2PropAppDecks, kSL2PropInSafety, kSL2PropThru
#define KEEP_ALSO     "The box's input overran"
static void box_cases(void);
#include "test-reports.inc.m"

#define NOTES(...) do { const uint8_t m_[] = { __VA_ARGS__ }; box_sends(SL2_REPORT_HIDI, m_, sizeof m_); } while (0)

static void box_cases(void) {
    // The four notes it knows, as the box's state dump has them: to the clients, the status follows, nothing logged.
    int lines0 = lines;
    uint64_t queued = g_unsol_w;
    NOTES(0x91, 0x5C, 0x40, 0x81, 0x5D, 0x40, 0x91, 0x61, 0x40, 0x91, 0x60, 0x40);
    check("the four known notes: passed to clients, none logged", g_unsol_w - queued == 1 && lines == lines0);
    check("and the status has them", g_st.thru[0] == 1 && g_st.thru[1] == 0 && g_st.phono[0] == 1 && g_st.ext_power == 2);
    NOTES(0x81, 0x60, 0x40);
    check("the power supply out: the status says so", g_st.ext_power == 1 && lines == lines0);

    // Note 0x00, as firmware 2.00 sends it, in bursts: logged only in mid-stream.
    #define BURST() for (int i = 0; i < 40; i++) NOTES(0x81, 0x00, 0x00)
    #define OVERRUN_AT(running, ms_in) do { \
        g_overrun_last = 0; \
        atomic_store(&g_io_running, (running)); \
        atomic_store(&g_stream_since, mach_absolute_time() - (uint64_t)((ms_in) * ticks_per_ms())); \
        BURST(); \
    } while (0)
    queued = g_unsol_w;
    OVERRUN_AT(true, 30);
    check("note 0x00 as a stream starts: not logged", lines == lines0);
    OVERRUN_AT(false, 60000);
    check("note 0x00 after it stops: not logged", lines == lines0);
    OVERRUN_AT(true, 60000);
    check("note 0x00 in mid-stream: logged once for the burst", lines == lines0 + 1 && strstr(line, "The box's input overran"));
    printf("      %s\n", line);
    check("and all of it goes to clients", g_unsol_w - queued == 120);
    usleep((OVERRUN_REST_MS + 50) * 1000);
    BURST();
    check("a second time: logged again", lines == lines0 + 2);
    atomic_store(&g_io_running, false);

    // A note it doesn't know, beside one it does: logged once a connection, and again after a reconnect.
    NOTES(0x91, 0x5D, 0x40, 0x91, 0x62, 0x40);
    check("an unknown note, beside a known one", lines == lines0 + 3 && strstr(line, "0x62 (91 62 40") && g_st.thru[1] == 1);
    NOTES(0x91, 0x62, 0x40);
    check("the same note again isn't", lines == lines0 + 3);
    check("after a reconnect", connect_standin());
    NOTES(0x91, 0x62, 0x40); NOTES(0x91, 0x62, 0x40);
    check("  it is logged again, once", lines == lines0 + 4);

    // The rate the SL 2 is set to: 48 kHz as 0xBB80 in [5..6].
    box_answers = true; g_sr = 48000.0; memset(last_cmd, 0, sizeof last_cmd);
    pthread_mutex_lock(&g_mutex); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the rate set: 0x31 with 48 kHz as BB 80", last_cmd[0] == SL2_CMD_SET_RATE && last_cmd[5] == 0xBB && last_cmd[6] == 0x80);

    // The decks (engine/deck.inc.m), from the SL 2's facts: a deck's command, and the log's list of them.
    deck_write(1, true);
    bool on = last_cmd[0] == SL2_CMD_HIDI && last_cmd[5] == 0x03 && last_cmd[6] == 0x90 && last_cmd[7] == 0x5D && last_cmd[8] == 0;
    deck_write(0, false);
    bool off = last_cmd[0] == SL2_CMD_HIDI && last_cmd[5] == 0x03 && last_cmd[6] == 0x80 && last_cmd[7] == 0x5C && last_cmd[8] == 0;
    check("a deck's command: Note On (thru) or Off (USB) of its note, 0x5C + the deck", on && off);
    char list[64]; const uint8_t decks[2] = { 1, 0 };
    check("the decks in the log: \"left thru, right USB\"", !strcmp(deck_list(decks, list, sizeof list), "left thru, right USB"));
    // Another note through the passthrough isn't a deck's.
    uint8_t other[HID_REPORT_LEN] = { SL2_CMD_HIDI, 1, 0, 0, 0, 0x03, 0x90, 0x61, 0x00 };
    g_routing_known[0] = g_routing_known[1] = 0;
    deck_catch(other);
    check("a client's other note isn't caught as a deck's", g_routing_known[0] == 0 && g_routing_known[1] == 0);
}
