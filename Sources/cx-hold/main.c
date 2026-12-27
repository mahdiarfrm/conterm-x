// Keeps one pane's shell and pty for as long as the shell runs, whatever
// happens to the server. See cxhold.h for what the two say to each other.
//
// cx-hold <socket, or empty> <folder> <other folder> <cols> <rows> <xpix> <ypix> <shell> <argv0> [arg...]
//
// Standard input is the first server's connection; the environment is the
// shell's. A bug here ends a shell, so there is as little as possible.
#define _GNU_SOURCE
#include "cxsys.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

static int ended[2];
static void on_child(int s) { (void)s; int e = errno; (void)!write(ended[1], "c", 1); errno = e; }

static const char *socket_path = "";
static int server = -1, pty = -1, ring_fd = -1, snapshot = -1;
/// 0 once it has been collected, when its number may be another's.
static pid_t shell;
static pid_t shell_was;
static char *meta;
static uint32_t meta_length;
static cx_ring *ring;

static void leave(void) {
    if (*socket_path) unlink(socket_path);
    _exit(0);
}

static void dismiss(void) { if (server >= 0) close(server); server = -1; }

static void greet(int s) {
    dismiss();
    server = s;
    fcntl(s, F_SETFD, FD_CLOEXEC);
    fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK);
    cx_no_sigpipe(s);
    cx_hold_hello h = {.magic = CX_HOLD_MAGIC, .version = CX_HOLD_VERSION, .pid = shell_was, .holder = getpid(),
                       .meta_length = meta_length, .has_snapshot = snapshot >= 0};
    struct stat st;
    if (snapshot >= 0 && fstat(snapshot, &st) == 0) h.snapshot_length = (uint64_t)st.st_size;
    int fds[3] = {pty, ring_fd, snapshot};
    if (cx_hold_send(s, &h, sizeof h, meta, meta_length, fds, snapshot >= 0 ? 3 : 2) != 0) dismiss();
}

static int listen_at(const char *path) {
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    if (!*path || strlen(path) >= sizeof a.sun_path) return -1;
    strcpy(a.sun_path, path);
    int l = cx_socket();
    if (l < 0) return -1;
    mode_t old = umask(0177);
    int rc = bind(l, (struct sockaddr *)&a, sizeof a);
    umask(old);
    if (rc != 0 || listen(l, 4) != 0) { close(l); return -1; }
    fcntl(l, F_SETFL, O_NONBLOCK);
    socket_path = path;
    return l;
}

static void welcome(int l) {
    int s = accept(l, NULL, NULL);
    if (s < 0) return;
    uid_t uid;
    if (cx_peer_uid(s, &uid) != 0 || uid != getuid()) { close(s); return; }
    // Only one server runs at a time, so an older connection is a dead one's.
    greet(s);
}

static void obey(void) {
    cx_hold_message m;
    int fd = -1, count = 0;
    char *data = NULL;
    if (cx_hold_receive(server, &m, sizeof m, &fd, 1, &count) != 0) return dismiss();
    if (m.length > 0) {
        if (m.length > 16u << 20 || !(data = malloc(m.length)) || cx_hold_receive(server, data, m.length, NULL, 0, NULL) != 0) {
            free(data);
            if (count) close(fd);
            return dismiss();
        }
    }
    switch (m.kind) {
    case CX_HOLD_META:
        free(meta);
        meta = data;
        meta_length = m.length;
        data = NULL;
        break;
    case CX_HOLD_SNAPSHOT:
        // Its output may be overwritten from here on, so in this order.
        if (snapshot >= 0) close(snapshot);
        snapshot = count ? fd : -1;
        count = 0;
        cx_ring_set_base(ring, m.value);
        break;
    case CX_HOLD_SIGNAL:
        // Not once it is collected: the number may be another's by then.
        if (shell > 0) { kill(-shell, (int)m.value); kill(shell, (int)m.value); }
        break;
    case CX_HOLD_END:
        if (shell > 0) { kill(-shell, SIGHUP); kill(shell, SIGHUP); }
        leave();
    default: break;
    }
    free(data);
    if (count) close(fd);
}

int main(int n, char **a) {
    if (n < 10) return 64;
    cx_unblock_signals();
    signal(SIGHUP, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);
    (void)!chdir("/");
    int first = fcntl(0, F_DUPFD_CLOEXEC, 3);
    int null = open("/dev/null", O_RDWR);
    if (first < 0 || null < 0) return 71;
    dup2(null, 0);
    if (null > 2) close(null);
    if (!(ring = cx_ring_create(&ring_fd))) return 71;
    if (pipe(ended) != 0) return 71;
    for (int i = 0; i < 2; i++) { fcntl(ended[i], F_SETFD, FD_CLOEXEC); fcntl(ended[i], F_SETFL, O_NONBLOCK); }
    int listener = listen_at(a[1]);
    struct sigaction sa = {.sa_handler = on_child, .sa_flags = SA_RESTART | SA_NOCLDSTOP};
    sigaction(SIGCHLD, &sa, NULL);

    // The server may have more files open than programs are used to. Its shell
    // starts with what the server started with.
    struct rlimit files;
    const char *most = getenv("CX_FILES");
    if (most && getrlimit(RLIMIT_NOFILE, &files) == 0) { files.rlim_cur = (rlim_t)strtoull(most, NULL, 10); setrlimit(RLIMIT_NOFILE, &files); }
    unsetenv("CX_FILES");

    extern char **environ;
    uint16_t size[4];
    for (int i = 0; i < 4; i++) size[i] = (uint16_t)atoi(a[4 + i]);
    shell = cx_spawn_pty(a[8], a + 9, environ, *a[2] ? a[2] : NULL, *a[3] ? a[3] : NULL,
                         size[0], size[1], size[2], size[3], &pty);
    if (shell < 0) { if (*socket_path) unlink(socket_path); return 71; }
    shell_was = shell;
    greet(first);

    int hung_up = 0, status = 0, last_reads = 0, finished = 0;
    for (;;) {
        int served = server >= 0;
        size_t room = 0;
        uint8_t *to = cx_ring_room(ring, served, &room);
        if (room == 0) {
            cx_ring_set_waiting(ring, 1);
            to = cx_ring_room(ring, served, &room);
        }
        if (room > 0) cx_ring_set_waiting(ring, 0);

        // After the shell its last words: what it wrote is in the pty already.
        // Something it left running can't keep the pane open.
        int last = shell == 0 && !finished;
        struct pollfd p[4] = {{ended[0], POLLIN, 0}, {listener, POLLIN, 0}, {server, POLLIN, 0},
                              {!hung_up && !finished && room > 0 ? pty : -1, POLLIN, 0}};
        if (poll(p, 4, last && (room > 0 || hung_up) ? 0 : -1) < 0 && errno != EINTR) return 71;

        if (p[0].revents) {
            char b[64];
            while (read(ended[0], b, sizeof b) > 0) {}
            if (shell > 0 && waitpid(shell, &status, WNOHANG) == shell) { shell = 0; continue; }
        }
        // First of all, so that a dead server's limit doesn't hold a new one up.
        if (p[2].revents) { obey(); continue; }
        if (p[1].revents) { welcome(listener); continue; }

        ssize_t k = -1;
        if (p[3].revents || (last && room > 0 && !hung_up)) {
            k = read(pty, to, room < 65536 ? room : 65536);
            if (k > 0) cx_ring_advance(ring, (size_t)k);
            else if (k == 0 || (errno != EAGAIN && errno != EINTR)) hung_up = 1;
        }
        if (last && (hung_up || (room > 0 && (k <= 0 || ++last_reads >= 256)))) {
            cx_ring_set_exited(ring, status);
            finished = 1;
            k = 1;
        }
        // One that isn't taken is not needed: the server has yet to read others.
        if (k > 0 && server >= 0) (void)!write(server, "w", 1);
    }
}
