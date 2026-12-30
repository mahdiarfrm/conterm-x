#define _GNU_SOURCE
#include "cxsys.h"
#include <errno.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/un.h>
#endif
#ifdef __APPLE__
#include <util.h>
#else
#include <pty.h>
#include <sys/syscall.h>
#endif

#ifdef __APPLE__
#define CX_CLOEXEC_DEFAULT POSIX_SPAWN_CLOEXEC_DEFAULT
static void cloexec_all(void) {}
#else
// Linux can't have posix_spawn close what it isn't told about, so everything
// but the std streams is marked beforehand.
#define CX_CLOEXEC_DEFAULT 0
#ifndef SYS_close_range
#define SYS_close_range 436
#endif
#ifndef CLOSE_RANGE_CLOEXEC
#define CLOSE_RANGE_CLOEXEC (1U << 2)
#endif
static void cloexec_all(void) {
    if (syscall(SYS_close_range, 3, ~0U, CLOSE_RANGE_CLOEXEC) == 0) return;
    // Before Linux 5.11.
    int max_fd = getdtablesize();
    if (max_fd > 65536) max_fd = 65536;
    for (int i = 3; i < max_fd; i++) fcntl(i, F_SETFD, FD_CLOEXEC);
}
#endif

int cx_socket(void) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    cx_no_sigpipe(fd);
    return fd;
}

void cx_no_sigpipe(int fd) {
#ifdef __APPLE__
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
#else
    // Not to be had for one socket there.
    (void)fd;
    signal(SIGPIPE, SIG_IGN);
#endif
}

int cx_peer_uid(int fd, uid_t *uid) {
#ifdef __APPLE__
    gid_t gid;
    return getpeereid(fd, uid, &gid);
#else
    struct ucred c;
    socklen_t n = sizeof c;
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &c, &n) != 0) return -1;
    *uid = c.uid;
    return 0;
#endif
}

pid_t cx_peer_pid(int fd) {
#ifdef __APPLE__
    pid_t pid = -1;
    socklen_t n = sizeof pid;
    return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &n) == 0 ? pid : -1;
#else
    struct ucred c;
    socklen_t n = sizeof c;
    return getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &c, &n) == 0 ? c.pid : -1;
#endif
}

pid_t cx_spawn_pty(const char *path, char *const argv[], char *const envp[],
                   const char *cwd, const char *fallback_cwd,
                   uint16_t cols, uint16_t rows, uint16_t xpix, uint16_t ypix,
                   int *out_fd) {
    struct winsize ws = {.ws_row = rows, .ws_col = cols, .ws_xpixel = xpix, .ws_ypixel = ypix};
    int max_fd = getdtablesize();
    if (max_fd > 4096) max_fd = 4096;
    cloexec_all();
    int fd = -1;
    pid_t pid = forkpty(&fd, NULL, NULL, &ws);
    if (pid < 0) return -1;
    if (pid == 0) {
        // Child: async-signal-safe calls only.
        for (int s = 1; s < NSIG; s++) signal(s, SIG_DFL);
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        for (int i = 3; i < max_fd; i++) close(i);
        if (!cwd || chdir(cwd) != 0) {
            if (fallback_cwd) (void)chdir(fallback_cwd);
        }
        execve(path, argv, envp);
        _exit(127);
    }
    struct termios t;
    if (tcgetattr(fd, &t) == 0) {
        t.c_iflag |= IUTF8;  // backspace erases whole characters, as Ghostty sets it
        tcsetattr(fd, TCSANOW, &t);
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    *out_fd = fd;
    return pid;
}

int cx_set_winsize(int fd, uint16_t cols, uint16_t rows, uint16_t xpix, uint16_t ypix) {
    struct winsize ws = {.ws_row = rows, .ws_col = cols, .ws_xpixel = xpix, .ws_ypixel = ypix};
    return ioctl(fd, TIOCSWINSZ, &ws);
}

int cx_get_winsize(int fd, uint16_t *cols, uint16_t *rows, uint16_t *xpix, uint16_t *ypix) {
    struct winsize ws;
    if (ioctl(fd, TIOCGWINSZ, &ws) != 0) return -1;
    *cols = ws.ws_col; *rows = ws.ws_row; *xpix = ws.ws_xpixel; *ypix = ws.ws_ypixel;
    return 0;
}

int cx_spawn_detached(const char *path, char *const argv[], char *const envp[],
                      const char *log_path) {
    posix_spawn_file_actions_t fa;
    posix_spawnattr_t at;
    posix_spawn_file_actions_init(&fa);
    posix_spawnattr_init(&at);
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&fa, 2, log_path ? log_path : "/dev/null",
                                     O_WRONLY | O_CREAT | O_APPEND, 0600);
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_setsigmask(&at, &none);
    posix_spawnattr_setsigdefault(&at, &all);
    posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK |
                                  POSIX_SPAWN_SETSIGDEF | CX_CLOEXEC_DEFAULT);
    cloexec_all();
    pid_t pid;
    int rc = posix_spawn(&pid, path, &fa, &at, argv, envp);
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&at);
    return rc;
}

static pid_t spawn_piped(const char *path, char *const argv[], char *const envp[],
                         int *out_fd, int *err_fd, short more) {
    int s[2], e[2] = {-1, -1};
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, s) != 0) return -1;
    if (err_fd && pipe(e) != 0) { close(s[0]); close(s[1]); return -1; }
    fcntl(s[0], F_SETFD, FD_CLOEXEC);
    if (err_fd) fcntl(e[0], F_SETFD, FD_CLOEXEC);
    posix_spawn_file_actions_t fa;
    posix_spawnattr_t at;
    posix_spawn_file_actions_init(&fa);
    posix_spawnattr_init(&at);
    posix_spawn_file_actions_adddup2(&fa, s[1], 0);
    posix_spawn_file_actions_adddup2(&fa, s[1], 1);
    posix_spawn_file_actions_adddup2(&fa, err_fd ? e[1] : 2, 2);
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_setsigmask(&at, &none);
    posix_spawnattr_setsigdefault(&at, &all);
    posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | CX_CLOEXEC_DEFAULT | more);
    cloexec_all();
    pid_t pid;
    int rc = posix_spawn(&pid, path, &fa, &at, argv, envp);
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&at);
    close(s[1]);
    if (err_fd) close(e[1]);
    if (rc != 0) {
        close(s[0]);
        if (err_fd) close(e[0]);
        errno = rc;
        return -1;
    }
    cx_no_sigpipe(s[0]);
    *out_fd = s[0];
    if (err_fd) *err_fd = e[0];
    return pid;
}

pid_t cx_spawn_piped(const char *path, char *const argv[], char *const envp[],
                     int *out_fd, int *err_fd) {
    return spawn_piped(path, argv, envp, out_fd, err_fd, 0);
}

pid_t cx_spawn_piped_group(const char *path, char *const argv[], char *const envp[],
                           int *out_fd) {
    // Group 0, which the attributes have from the start, is one of its own.
    return spawn_piped(path, argv, envp, out_fd, NULL, POSIX_SPAWN_SETPGROUP);
}

pid_t cx_hold_spawn(const char *path, char *const argv[], char *const envp[], int *out_fd) {
    int s[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, s) != 0) return -1;
    fcntl(s[0], F_SETFD, FD_CLOEXEC);
    posix_spawn_file_actions_t fa;
    posix_spawnattr_t at;
    posix_spawn_file_actions_init(&fa);
    posix_spawnattr_init(&at);
    posix_spawn_file_actions_adddup2(&fa, s[1], 0);
    posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_adddup2(&fa, 2, 2);
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_setsigmask(&at, &none);
    posix_spawnattr_setsigdefault(&at, &all);
    // Apart from the server's session, or it would end with it.
    posix_spawnattr_setflags(&at, POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK |
                                  POSIX_SPAWN_SETSIGDEF | CX_CLOEXEC_DEFAULT);
    cloexec_all();
    pid_t pid;
    int rc = posix_spawn(&pid, path, &fa, &at, argv, envp);
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&at);
    close(s[1]);
    if (rc != 0) { close(s[0]); errno = rc; return -1; }
    cx_no_sigpipe(s[0]);
    *out_fd = s[0];
    return pid;
}

void cx_unblock_signals(void) {
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
}

int cx_run_quietly(const char *path, char *const argv[]) {
    extern char **environ;
    posix_spawn_file_actions_t fa;
    posix_spawnattr_t at;
    posix_spawn_file_actions_init(&fa);
    posix_spawnattr_init(&at);
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
    posix_spawnattr_setflags(&at, CX_CLOEXEC_DEFAULT);
    cloexec_all();
    pid_t pid;
    int rc = posix_spawn(&pid, path, &fa, &at, argv, environ), status = 0;
    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&at);
    if (rc != 0) return -1;
    while (waitpid(pid, &status, 0) < 0)
        if (errno != EINTR) return -1;
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

int cx_rename_new(const char *from, const char *to) {
#ifdef __APPLE__
    if (renamex_np(from, to, RENAME_EXCL) == 0) return 0;
#else
    // RENAME_NOREPLACE, which not every C library names.
    if (syscall(SYS_renameat2, AT_FDCWD, from, AT_FDCWD, to, 1) == 0) return 0;
#endif
    int why = errno;
    struct stat a, b;
    if (why == EEXIST) {
        // The same file by a name that differs only in its case.
        if (lstat(from, &a) != 0 || lstat(to, &b) != 0 || a.st_dev != b.st_dev || a.st_ino != b.st_ino || a.st_nlink > 1) return why;
    } else if (why == ENOTSUP || why == EINVAL || why == ENOSYS) {
        // Not every disk can do it in one step.
        if (lstat(to, &b) == 0) return EEXIST;
        if (errno != ENOENT) return errno;
    } else return why;
    return rename(from, to) == 0 ? 0 : errno;
}
