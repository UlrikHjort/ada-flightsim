/* ***************************************************************************
 *                    Ada Flight Simulator - glx_shim.c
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

/* Native X11/GLX output: an X child window inside the GTK window with its
   own OpenGL 3.3 core context.  Swapping buffers directly avoids GTK3's
   slow GtkGLArea compositing path on X11 (CPU read-back every frame). */
#include <X11/Xlib.h>
#include <GL/glx.h>
#include <GL/glxext.h>
#include <stdio.h>

static Display *dpy;
static Window win;
static GLXContext ctx;

static GLXFBConfig choose(int samples) {
    int att[] = {GLX_X_RENDERABLE, True, GLX_DRAWABLE_TYPE, GLX_WINDOW_BIT,
                 GLX_RENDER_TYPE, GLX_RGBA_BIT, GLX_X_VISUAL_TYPE, GLX_TRUE_COLOR,
                 GLX_RED_SIZE, 8, GLX_GREEN_SIZE, 8, GLX_BLUE_SIZE, 8,
                 GLX_DEPTH_SIZE, 24, GLX_DOUBLEBUFFER, True,
                 GLX_SAMPLE_BUFFERS, samples > 0, GLX_SAMPLES, samples, None};
    int n = 0;
    GLXFBConfig *fbc = glXChooseFBConfig(dpy, DefaultScreen(dpy), att, &n);
    if (!fbc || n == 0) return NULL;
    GLXFBConfig c = fbc[0];
    XFree(fbc);
    return c;
}

/* Returns 0 on success. */
int glx_create(void *display, unsigned long parent, int w, int h, int samples) {
    dpy = (Display *)display;
    GLXFBConfig fb = choose(samples);
    if (!fb) fb = choose(0);
    if (!fb) { fprintf(stderr, "glx: no suitable framebuffer config\n"); return 1; }
    XVisualInfo *vi = glXGetVisualFromFBConfig(dpy, fb);
    if (!vi) return 2;
    XSetWindowAttributes swa;
    swa.colormap = XCreateColormap(dpy, parent, vi->visual, AllocNone);
    swa.border_pixel = 0;
    swa.event_mask = 0;   /* let input events propagate to the GTK window */
    win = XCreateWindow(dpy, parent, 0, 0, w > 0 ? w : 1, h > 0 ? h : 1, 0, vi->depth, InputOutput,
                        vi->visual, CWColormap | CWBorderPixel | CWEventMask, &swa);
    XFree(vi);
    XMapWindow(dpy, win);

    PFNGLXCREATECONTEXTATTRIBSARBPROC cca = (PFNGLXCREATECONTEXTATTRIBSARBPROC)
        glXGetProcAddressARB((const GLubyte *)"glXCreateContextAttribsARB");
    int ca[] = {GLX_CONTEXT_MAJOR_VERSION_ARB, 3, GLX_CONTEXT_MINOR_VERSION_ARB, 3,
                GLX_CONTEXT_PROFILE_MASK_ARB, GLX_CONTEXT_CORE_PROFILE_BIT_ARB, None};
    ctx = cca ? cca(dpy, fb, 0, True, ca) : glXCreateNewContext(dpy, fb, GLX_RGBA_TYPE, 0, True);
    if (!ctx) { fprintf(stderr, "glx: context creation failed\n"); return 3; }
    XSync(dpy, False);
    if (!glXMakeCurrent(dpy, win, ctx)) return 4;

    PFNGLXSWAPINTERVALEXTPROC si = (PFNGLXSWAPINTERVALEXTPROC)
        glXGetProcAddressARB((const GLubyte *)"glXSwapIntervalEXT");
    if (si) si(dpy, win, 1);
    return 0;
}

void glx_make_current(void) { glXMakeCurrent(dpy, win, ctx); }
void glx_swap(void) { glXSwapBuffers(dpy, win); }
void glx_resize(int w, int h) {
    if (dpy && win) { XResizeWindow(dpy, win, w > 0 ? w : 1, h > 0 ? h : 1); XFlush(dpy); }
}
