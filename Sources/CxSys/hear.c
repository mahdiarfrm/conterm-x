#include "cxsys.h"
#ifdef __APPLE__
#include <fcntl.h>
#include <notify.h>

int cx_hear(const char *name, int *token) {
    int fd = -1;
    if (notify_register_file_descriptor(name, &fd, 0, token) != NOTIFY_STATUS_OK) return -1;
    fcntl(fd, F_SETFL, O_NONBLOCK);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    return fd;
}
void cx_hear_end(int token) { notify_cancel(token); }
void cx_tell(const char *name) { notify_post(name); }
#else
int cx_hear(const char *name, int *token) { (void)name; (void)token; return -1; }
void cx_hear_end(int token) { (void)token; }
void cx_tell(const char *name) { (void)name; }
#endif
