#include "cxsys.h"
#include <unistd.h>
#ifdef __APPLE__
#include <sys/event.h>
#else
#include <sys/timerfd.h>
#include <time.h>
#endif

int cx_beat(int seconds) {
#ifdef __APPLE__
    int q = kqueue();
    if (q < 0) return -1;
    struct kevent e;
    // Goes on in sleep: what became due meanwhile is due on waking.
    EV_SET(&e, 1, EVFILT_TIMER, EV_ADD, NOTE_SECONDS | NOTE_MACH_CONTINUOUS_TIME, seconds, 0);
    if (kevent(q, &e, 1, 0, 0, 0) < 0) { close(q); return -1; }
    return q;
#else
    int t = timerfd_create(CLOCK_BOOTTIME, TFD_NONBLOCK | TFD_CLOEXEC);
    if (t < 0) return -1;
    struct itimerspec s = {{seconds, 0}, {seconds, 0}};
    if (timerfd_settime(t, 0, &s, 0) < 0) { close(t); return -1; }
    return t;
#endif
}

void cx_beat_took(int fd) {
#ifdef __APPLE__
    struct kevent e;
    struct timespec now = {0, 0};
    kevent(fd, 0, 0, &e, 1, &now);
#else
    uint64_t n;
    ssize_t r = read(fd, &n, sizeof n);
    (void)r;
#endif
}
