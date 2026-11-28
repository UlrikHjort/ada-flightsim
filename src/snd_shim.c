/* PulseAudio "simple" output: mono 16-bit, small buffer for low latency. */
#include <pulse/simple.h>
#include <pulse/error.h>
#include <stdio.h>

static pa_simple *pa;

int snd_open(int rate) {
    pa_sample_spec ss = {.format = PA_SAMPLE_S16LE, .rate = (uint32_t)rate, .channels = 1};
    pa_buffer_attr ba;
    ba.maxlength = (uint32_t)-1;
    ba.tlength = (uint32_t)(rate * 2 * 60 / 1000);   /* ~60 ms */
    ba.prebuf = (uint32_t)-1;
    ba.minreq = (uint32_t)-1;
    ba.fragsize = (uint32_t)-1;
    int err = 0;
    pa = pa_simple_new(NULL, "Ada Flight Simulator", PA_STREAM_PLAYBACK, NULL, "flight sim",
                       &ss, NULL, &ba, &err);
    if (!pa) { fprintf(stderr, "sound: %s\n", pa_strerror(err)); return -1; }
    return 0;
}

/* blocking write of n samples */
int snd_write(const short *buf, int n) {
    int err = 0;
    if (!pa) return -1;
    return pa_simple_write(pa, buf, (size_t)n * 2, &err) < 0 ? -1 : 0;
}

void snd_close(void) {
    if (pa) { int err; pa_simple_drain(pa, &err); pa_simple_free(pa); pa = NULL; }
}
