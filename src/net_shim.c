/* ***************************************************************************
 *                    Ada Flight Simulator - net_shim.c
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

/* Minimal libcurl wrapper used from Ada (curl_easy_setopt is variadic,
   so we keep the calls on the C side). Thread-safe after net_init(). */
#include <curl/curl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void net_init(void) { curl_global_init(CURL_GLOBAL_DEFAULT); }

static CURL *mk(const char *url) {
    CURL *c = curl_easy_init();
    if (!c) return NULL;
    curl_easy_setopt(c, CURLOPT_URL, url);
    curl_easy_setopt(c, CURLOPT_USERAGENT, "flightsim-ada/0.1");
    curl_easy_setopt(c, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(c, CURLOPT_CONNECTTIMEOUT, 15L);
    curl_easy_setopt(c, CURLOPT_TIMEOUT, 60L);
    curl_easy_setopt(c, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(c, CURLOPT_FAILONERROR, 1L);
    return c;
}

/* Download url into path (written to path.part then renamed). Returns HTTP
   status (200 on success) or a negative number on transport error. */
int net_fetch_file(const char *url, const char *path) {
    char tmp[4096];
    snprintf(tmp, sizeof tmp, "%s.part", path);
    FILE *f = fopen(tmp, "wb");
    if (!f) return -1;
    CURL *c = mk(url);
    if (!c) { fclose(f); return -2; }
    curl_easy_setopt(c, CURLOPT_WRITEDATA, f);
    CURLcode rc = curl_easy_perform(c);
    long code = 0;
    curl_easy_getinfo(c, CURLINFO_RESPONSE_CODE, &code);
    curl_easy_cleanup(c);
    fclose(f);
    if (rc != CURLE_OK || code != 200) {
        remove(tmp);
        return rc != CURLE_OK && code == 0 ? -3 : (int)code;
    }
    if (rename(tmp, path) != 0) return -4;
    return 200;
}

struct buf { char *p; size_t n; };
static size_t wr(void *d, size_t s, size_t n, void *u) {
    struct buf *b = u;
    size_t k = s * n;
    char *q = realloc(b->p, b->n + k + 1);
    if (!q) return 0;
    b->p = q;
    memcpy(b->p + b->n, d, k);
    b->n += k;
    b->p[b->n] = 0;
    return k;
}

/* Fetch url into memory; returns malloc'ed NUL-terminated string or NULL.
   Free with net_free. */
char *net_fetch_string(const char *url) {
    struct buf b = {NULL, 0};
    CURL *c = mk(url);
    if (!c) return NULL;
    curl_easy_setopt(c, CURLOPT_WRITEFUNCTION, wr);
    curl_easy_setopt(c, CURLOPT_WRITEDATA, &b);
    CURLcode rc = curl_easy_perform(c);
    curl_easy_cleanup(c);
    if (rc != CURLE_OK) { free(b.p); return NULL; }
    if (!b.p) { b.p = malloc(1); b.p[0] = 0; }
    return b.p;
}

void net_free(char *p) { free(p); }
