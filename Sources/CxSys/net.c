#include "cxsys.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

/// A peer that vanished without a word is noticed in about 20 seconds, as
/// ssh is told to; a key pressed is sent at once.
void cx_tcp_tune(int fd) {
    int on = 1, idle = 5, every = 5, count = 3;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
    setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &on, sizeof on);
#ifdef __APPLE__
    int drop = 20;
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPALIVE, &idle, sizeof idle);
    setsockopt(fd, IPPROTO_TCP, TCP_RXT_CONNDROPTIME, &drop, sizeof drop);
#else
    unsigned int drop = 20000;
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPIDLE, &idle, sizeof idle);
    setsockopt(fd, IPPROTO_TCP, TCP_USER_TIMEOUT, &drop, sizeof drop);
#endif
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &every, sizeof every);
    setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &count, sizeof count);
    cx_no_sigpipe(fd);
}

static struct addrinfo *look(const char *host, uint16_t port, int flags) {
    struct addrinfo want, *found = NULL;
    char service[8];
    memset(&want, 0, sizeof want);
    want.ai_family = AF_UNSPEC;
    want.ai_socktype = SOCK_STREAM;
    want.ai_flags = flags | AI_NUMERICSERV;
    snprintf(service, sizeof service, "%u", port);
    return getaddrinfo(host, service, &want, &found) == 0 ? found : NULL;
}

/// `address` is numeric: nothing is ever bound by a name that could change.
int cx_tcp_listen(const char *address, uint16_t port) {
    struct addrinfo *a = look(address, port, AI_NUMERICHOST);
    if (!a) { errno = EADDRNOTAVAIL; return -1; }
    int fd = socket(a->ai_family, SOCK_STREAM, 0), on = 1;
    if (fd >= 0) {
        fcntl(fd, F_SETFD, FD_CLOEXEC);
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
        if (bind(fd, a->ai_addr, a->ai_addrlen) != 0 || listen(fd, 64) != 0) {
            int e = errno;
            close(fd);
            fd = -1;
            errno = e;
        }
    }
    freeaddrinfo(a);
    return fd;
}

int cx_tcp_connect(const char *host, uint16_t port, int timeout_ms) {
    struct addrinfo *all = look(host, port, 0);
    int fd = -1, e = EHOSTUNREACH;
    for (struct addrinfo *a = all; a && fd < 0; a = a->ai_next) {
        fd = socket(a->ai_family, SOCK_STREAM, 0);
        if (fd < 0) { e = errno; continue; }
        fcntl(fd, F_SETFD, FD_CLOEXEC);
        fcntl(fd, F_SETFL, O_NONBLOCK);
        e = connect(fd, a->ai_addr, a->ai_addrlen) == 0 ? 0 : errno;
        if (e == EINPROGRESS) {
            struct pollfd p = { .fd = fd, .events = POLLOUT };
            socklen_t n = sizeof e;
            int r;
            do r = poll(&p, 1, timeout_ms); while (r < 0 && errno == EINTR);
            if (r == 0) e = ETIMEDOUT;
            else getsockopt(fd, SOL_SOCKET, SO_ERROR, &e, &n);
        }
        if (e != 0) { close(fd); fd = -1; continue; }
        fcntl(fd, F_SETFL, 0);
        cx_tcp_tune(fd);
    }
    if (all) freeaddrinfo(all);
    if (fd < 0) errno = e;
    return fd;
}

int cx_tcp_peer(int fd, char *address, size_t size, uint16_t *port) {
    struct sockaddr_storage s;
    socklen_t n = sizeof s;
    char service[8];
    if (getpeername(fd, (struct sockaddr *)&s, &n) != 0) return -1;
    if (getnameinfo((struct sockaddr *)&s, n, address, (socklen_t)size, service, sizeof service,
                    NI_NUMERICHOST | NI_NUMERICSERV) != 0) return -1;
    unsigned int p = 0;
    if (sscanf(service, "%u", &p) != 1) return -1;
    *port = (uint16_t)p;
    return 0;
}

uint16_t cx_tcp_port(int fd) {
    struct sockaddr_storage s;
    socklen_t n = sizeof s;
    if (getsockname(fd, (struct sockaddr *)&s, &n) != 0) return 0;
    return ntohs(s.ss_family == AF_INET6 ? ((struct sockaddr_in6 *)&s)->sin6_port : ((struct sockaddr_in *)&s)->sin_port);
}

int cx_is_own_address(const char *address) {
    struct in_addr v4;
    struct in6_addr v6;
    int family = inet_pton(AF_INET, address, &v4) == 1 ? AF_INET : inet_pton(AF_INET6, address, &v6) == 1 ? AF_INET6 : 0;
    struct ifaddrs *all = NULL;
    if (!family || getifaddrs(&all) != 0) return -1;
    int found = 0;
    for (struct ifaddrs *i = all; i && !found; i = i->ifa_next) {
        if (!i->ifa_addr || i->ifa_addr->sa_family != family) continue;
        found = family == AF_INET ? memcmp(&((struct sockaddr_in *)i->ifa_addr)->sin_addr, &v4, sizeof v4) == 0
                                  : memcmp(&((struct sockaddr_in6 *)i->ifa_addr)->sin6_addr, &v6, sizeof v6) == 0;
    }
    freeifaddrs(all);
    return found;
}
