// memload [-t threads] [-m MB-per-thread] [-s seconds]
// A memory-bandwidth load for the glitch tests (dptest.sh). Each thread owns two buffers far larger than
// the last-level cache and, over and over, copies one into the other and then writes over the first, so
// the load is on DRAM bandwidth and the memory system, not only the cores (c.f. `yes`, which keeps a core
// busy but barely touches memory). Defaults: one thread per core (hw.ncpu), 256 MB per thread. The total
// is capped at a quarter of the Mac's memory, and at 8 GB, so it can't push the Mac into swap.
// Runs for <seconds>, or until SIGINT or SIGTERM, then prints the load it applied:
//   memload: <threads> threads x <MB> MB: <GB/s> GB/s for <seconds> s
// (GB/s counts bytes read and written, in units of 10^9 bytes.) Exit status 0, or 2 for bad arguments.
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

#define CHUNK (4u << 20)                  // a stop is seen within one chunk's copy (about a millisecond)
#define DEFAULT_MB 256                    // per thread, both buffers together
#define CAP_BYTES (8ull << 30)            // the total, at most (and at most a quarter of the Mac's memory)

static volatile sig_atomic_t g_stop;

typedef struct {
    pthread_t th;
    uint8_t *a, *b;                       // the two buffers, len bytes each
    size_t len;
    _Atomic uint64_t bytes;               // bytes read and written so far
    char pad[64];                         // keep each worker's counter on its own cache line
} worker_t;

static void on_signal(int sig) { (void)sig; g_stop = 1; }

static double now_s(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + t.tv_nsec / 1e9;
}

// One thread: copy a into b, then write over a, each a pass over the whole buffer, a chunk at a time.
static void *work(void *arg) {
    worker_t *w = arg;
    uint8_t v = 1;
    while (!g_stop) {
        // The copy: len bytes read and len written.
        for (size_t off = 0; off < w->len && !g_stop; off += CHUNK) {
            size_t n = w->len - off < CHUNK ? w->len - off : CHUNK;
            memcpy(w->b + off, w->a + off, n);
            atomic_fetch_add_explicit(&w->bytes, 2 * (uint64_t)n, memory_order_relaxed);
        }
        // The write pass: len bytes written, with a new value each time so it can't be skipped.
        for (size_t off = 0; off < w->len && !g_stop; off += CHUNK) {
            size_t n = w->len - off < CHUNK ? w->len - off : CHUNK;
            memset(w->a + off, v, n);
            atomic_fetch_add_explicit(&w->bytes, (uint64_t)n, memory_order_relaxed);
        }
        v++;
    }
    return NULL;
}

// Each thread's buffers, then the threads' table (calloc's zeros make a buffer never allocated NULL).
static void free_workers(worker_t *w, long threads) {
    for (long i = 0; i < threads; i++) { free(w[i].a); free(w[i].b); }
    free(w);
}

static int usage(const char *me) {
    fprintf(stderr, "usage: %s [-t threads] [-m MB-per-thread] [-s seconds]\n", me);
    return 2;
}

int main(int argc, char **argv) {
    // The options.
    long threads = -1, mb = DEFAULT_MB;        // -1: not given, one per core
    double secs = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-t") && i + 1 < argc) threads = atol(argv[++i]);
        else if (!strcmp(argv[i], "-m") && i + 1 < argc) mb = atol(argv[++i]);
        else if (!strcmp(argv[i], "-s") && i + 1 < argc) secs = atof(argv[++i]);
        else return usage(argv[0]);
    }
    int ncpu = 1; size_t sz = sizeof ncpu;
    sysctlbyname("hw.ncpu", &ncpu, &sz, NULL, 0);
    uint64_t memsize = 0; sz = sizeof memsize;
    sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0);
    if (threads == -1) threads = ncpu;
    if (threads < 1 || threads > 1024 || mb < 1 || secs < 0) return usage(argv[0]);

    // Each thread's buffers, within the cap (a quarter of the memory, at most 8 GB in all).
    uint64_t cap = memsize / 4 < CAP_BYTES ? memsize / 4 : CAP_BYTES;
    uint64_t per = (uint64_t)mb << 20;
    if (per * (uint64_t)threads > cap) per = cap / (uint64_t)threads;
    size_t len = (size_t)(per / 2) / CHUNK * CHUNK;
    if (len < CHUNK) { fprintf(stderr, "memload: %ld threads leave too little memory each\n", threads); return 2; }

    // Allocate and touch every page first, so the timing doesn't include the page faults.
    worker_t *w = calloc((size_t)threads, sizeof *w);
    if (!w) { fprintf(stderr, "memload: out of memory\n"); return 1; }
    for (long i = 0; i < threads; i++) {
        w[i].len = len;
        w[i].a = malloc(len);
        w[i].b = malloc(len);
        if (!w[i].a || !w[i].b) { fprintf(stderr, "memload: out of memory\n"); free_workers(w, threads); return 1; }
        memset(w[i].a, 0, len);
        memset(w[i].b, 0, len);
    }

    // Stop on SIGINT or SIGTERM (dptest.sh sends SIGTERM).
    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);

    // Run the threads for the time given, or until a signal.
    double t0 = now_s();
    for (long i = 0; i < threads; i++) pthread_create(&w[i].th, NULL, work, &w[i]);
    while (!g_stop && (secs == 0 || now_s() - t0 < secs)) usleep(20000);
    g_stop = 1;
    uint64_t total = 0;
    for (long i = 0; i < threads; i++) {
        pthread_join(w[i].th, NULL);
        total += atomic_load(&w[i].bytes);
    }
    double t = now_s() - t0;

    // The load applied.
    printf("memload: %ld threads x %zu MB: %.1f GB/s for %.1f s\n", threads, 2 * len >> 20,
           t > 0 ? total / t / 1e9 : 0.0, t);
    free_workers(w, threads);
    return 0;
}
