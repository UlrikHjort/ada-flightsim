/* ***************************************************************************
 *                    Ada Flight Simulator - cap_shim.c
 *
 *           Copyright (C) 2026 By Ulrik Hørlyk Hjort
 *
 * Permission is hereby granted, free of charge, to any person obtaining
 * a copy of this software and associated documentation files (the
 * "Software"), to deal in the Software without restriction, including
 * without limitation the rights to use, copy, modify, merge, publish,
 * distribute, sublicense, and/or sell copies of the Software, and to
 * permit persons to whom the Software is furnished to do so, subject to
 * the following conditions:
 *
 * The above copyright notice and this permission notice shall be
 * included in all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
 * EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
 * MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
 * NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
 * LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
 * OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
 * WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
 * *************************************************************************** */

/* Screen capture helpers: PNG writing via gdk-pixbuf, video via an ffmpeg pipe. */
#include <stdio.h>
#include <string.h>
#include <signal.h>

/* gdk-pixbuf prototypes (avoid pulling in the pkg-config include paths) */
typedef void GdkPixbuf;
typedef void GError;
extern GdkPixbuf *gdk_pixbuf_new_from_data(const unsigned char *data, int colorspace, int has_alpha,
                                           int bits, int w, int h, int stride, void *destroy, void *data2);
extern int gdk_pixbuf_savev(GdkPixbuf *p, const char *file, const char *type, char **keys, char **values,
                            GError **err);
extern void g_object_unref(void *);

/* RGB, top row first. Returns 0 on success. */
int cap_save_png(const unsigned char *rgb, int w, int h, const char *path) {
    GdkPixbuf *pb = gdk_pixbuf_new_from_data(rgb, 0 /* GDK_COLORSPACE_RGB */, 0, 8, w, h, w * 3, NULL, NULL);
    if (!pb) return -1;
    GError *err = NULL;
    int ok = gdk_pixbuf_savev(pb, path, "png", NULL, NULL, &err);
    g_object_unref(pb);
    return ok ? 0 : -2;
}

static FILE *video;

/* Start ffmpeg reading raw RGB frames (bottom row first, as glReadPixels
   delivers them) from stdin; with_audio records the default PulseAudio
   output (the simulator's sound). Returns 0 on success. */
int cap_video_start(int w, int h, const char *path, int with_audio) {
    char sink[256] = "";
    if (with_audio) {
        FILE *p = popen("pactl get-default-sink 2>/dev/null", "r");
        if (p) {
            if (!fgets(sink, sizeof sink, p)) sink[0] = 0;
            pclose(p);
            sink[strcspn(sink, "\r\n")] = 0;
        }
    }
    char audio_in[400] = "", audio_out[64] = "";
    if (sink[0]) {
        snprintf(audio_in, sizeof audio_in, "-thread_queue_size 1024 -f pulse -i %s.monitor", sink);
        snprintf(audio_out, sizeof audio_out, "-c:a aac -b:a 160k -shortest");
    }
    char cmd[1600];
    snprintf(cmd, sizeof cmd,
             "ffmpeg -loglevel error -y -use_wallclock_as_timestamps 1 -thread_queue_size 64 "
             "-f rawvideo -pix_fmt rgb24 -video_size %dx%d -i - %s "
             "-vf vflip -vsync cfr -r 60 -c:v libx264 -preset veryfast -crf 20 -pix_fmt yuv420p %s '%s'",
             w, h, audio_in, audio_out, path);
    signal(SIGPIPE, SIG_IGN);
    video = popen(cmd, "w");
    return video ? 0 : -1;
}

int cap_video_frame(const unsigned char *rgb, int bytes) {
    if (!video) return -1;
    return fwrite(rgb, 1, (size_t)bytes, video) == (size_t)bytes ? 0 : -1;
}

void cap_video_stop(void) {
    if (video) { pclose(video); video = NULL; }
}
