/* Linux joystick API (/dev/input/jsN) helpers, non-blocking. */
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <sys/ioctl.h>
#include <linux/joystick.h>

int joy_open(const char *path) { return open(path, O_RDONLY | O_NONBLOCK); }
void joy_close(int fd) { if (fd >= 0) close(fd); }

/* name (NUL-terminated, max len), axis count, button count and the axis map
   (ABS_* code for each axis index, up to 64 entries). Returns 0 on success. */
int joy_info(int fd, char *name, int len, int *axes, int *buttons, unsigned char *axmap) {
    unsigned char a = 0, b = 0;
    if (ioctl(fd, JSIOCGAXES, &a) < 0) return -1;
    if (ioctl(fd, JSIOCGBUTTONS, &b) < 0) return -1;
    if (ioctl(fd, JSIOCGNAME(len), name) < 0) strncpy(name, "unknown", len);
    name[len - 1] = 0;
    *axes = a;
    *buttons = b;
    memset(axmap, 0, 64);
    if (ioctl(fd, JSIOCGAXMAP, axmap) < 0) {
        for (int i = 0; i < 64; i++) axmap[i] = (unsigned char)i;
    }
    return 0;
}

/* 1 = event read, 0 = no event pending, -1 = device gone. type: 1 button, 2 axis
   (the init flag 0x80 is stripped). */
int joy_read(int fd, int *type, int *number, int *value) {
    struct js_event e;
    ssize_t n = read(fd, &e, sizeof e);
    if (n == (ssize_t)sizeof e) {
        *type = e.type & ~JS_EVENT_INIT;
        *number = e.number;
        *value = e.value;
        return 1;
    }
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return 0;
    return -1;
}
