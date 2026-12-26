#define _GNU_SOURCE
#include "cxsys.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/syscall.h>
#endif

struct cx_ring {
    uint32_t magic, version;
    uint64_t capacity;
    _Atomic uint64_t tail, base, seen;
    _Atomic uint32_t waiting, exited;
    int32_t status;
    /// Ever added; the last CX_RING_SIZES are kept.
    _Atomic uint32_t size_count;
    cx_ring_size sizes[CX_RING_SIZES];
};
/// The bytes start on a page of their own, whatever is added above.
#define DATA 16384
_Static_assert(sizeof(struct cx_ring) < DATA, "the head has outgrown its page");

int cx_memory(size_t size) {
#ifdef __linux__
#ifdef SYS_memfd_create
    int fd = (int)syscall(SYS_memfd_create, "conterm-x", 1u /* MFD_CLOEXEC */);
#else
    int fd = -1;
    errno = ENOSYS;
#endif
#else
    char name[32];
    int fd = -1;
    for (int i = 0; i < 16 && fd < 0; i++) {
        snprintf(name, sizeof name, "/cx.%08x%08x", arc4random(), arc4random());
        fd = shm_open(name, O_RDWR | O_CREAT | O_EXCL, 0600);
        if (fd < 0 && errno != EEXIST) return -1;
    }
    if (fd >= 0) shm_unlink(name);
#endif
    if (fd < 0) return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (ftruncate(fd, (off_t)size) != 0) { int e = errno; close(fd); errno = e; return -1; }
    return fd;
}

int cx_memory_from(const void *data, size_t n) {
    int fd = cx_memory(n);
    if (fd < 0) return -1;
    void *m = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (m == MAP_FAILED) { close(fd); return -1; }
    memcpy(m, data, n);
    munmap(m, n);
    return fd;
}

static cx_ring *map(int fd) {
    void *m = mmap(NULL, DATA + CX_RING_CAPACITY, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    return m == MAP_FAILED ? NULL : m;
}

cx_ring *cx_ring_create(int *out_fd) {
    int fd = cx_memory(DATA + CX_RING_CAPACITY);
    if (fd < 0) return NULL;
    cx_ring *r = map(fd);
    if (!r) { close(fd); return NULL; }
    r->magic = CX_HOLD_MAGIC;
    r->version = CX_HOLD_VERSION;
    r->capacity = CX_RING_CAPACITY;
    *out_fd = fd;
    return r;
}

cx_ring *cx_ring_map(int fd) {
    struct stat s;
    if (fstat(fd, &s) != 0 || s.st_size < (off_t)(DATA + CX_RING_CAPACITY)) return NULL;
    cx_ring *r = map(fd);
    if (r && (r->magic != CX_HOLD_MAGIC || r->capacity != CX_RING_CAPACITY)) { cx_ring_unmap(r); return NULL; }
    return r;
}

void cx_ring_unmap(cx_ring *r) { if (r) munmap(r, DATA + CX_RING_CAPACITY); }

uint64_t cx_ring_tail(cx_ring *r) { return atomic_load(&r->tail); }
uint64_t cx_ring_base(cx_ring *r) { return atomic_load(&r->base); }
uint64_t cx_ring_seen(cx_ring *r) { return atomic_load(&r->seen); }

const uint8_t *cx_ring_at(cx_ring *r, uint64_t at, uint64_t limit, size_t *n) {
    uint64_t o = at % CX_RING_CAPACITY, left = CX_RING_CAPACITY - o, have = atomic_load(&r->tail) - at;
    if (have > left) have = left;
    if (have > limit) have = limit;
    *n = (size_t)have;
    return (const uint8_t *)r + DATA + o;
}

// Each side writes its own word and then reads the other's, both in one order
// for all: either the holder sees the room or the server sees it waiting.
int cx_ring_set_seen(cx_ring *r, uint64_t at) {
    atomic_store(&r->seen, at);
    return atomic_load(&r->waiting) != 0;
}
void cx_ring_set_waiting(cx_ring *r, int on) { atomic_store(&r->waiting, on ? 1u : 0u); }

uint8_t *cx_ring_room(cx_ring *r, int served, size_t *n) {
    uint64_t t = atomic_load(&r->tail), room = CX_RING_CAPACITY - (t - atomic_load(&r->base));
    if (served) {
        uint64_t ahead = t - atomic_load(&r->seen), may = ahead < CX_RING_AHEAD ? CX_RING_AHEAD - ahead : 0;
        if (room > may) room = may;
    }
    uint64_t o = t % CX_RING_CAPACITY;
    if (room > CX_RING_CAPACITY - o) room = CX_RING_CAPACITY - o;
    *n = (size_t)room;
    return (uint8_t *)r + DATA + o;
}
void cx_ring_advance(cx_ring *r, size_t n) { atomic_fetch_add(&r->tail, n); }
void cx_ring_set_base(cx_ring *r, uint64_t at) {
    if (at >= atomic_load(&r->base) && at <= atomic_load(&r->tail)) atomic_store(&r->base, at);
}

void cx_ring_set_exited(cx_ring *r, int status) {
    r->status = status;
    atomic_store(&r->exited, 1);
}
int cx_ring_exited(cx_ring *r, int *status) {
    if (!atomic_load(&r->exited)) return 0;
    *status = r->status;
    return 1;
}

int cx_ring_add_size(cx_ring *r, cx_ring_size s) {
    uint32_t c = atomic_load(&r->size_count);
    if (c >= CX_RING_SIZES && r->sizes[c % CX_RING_SIZES].at >= atomic_load(&r->base)) return 0;
    r->sizes[c % CX_RING_SIZES] = s;
    atomic_store(&r->size_count, c + 1);
    return 1;
}
int cx_ring_size_from(cx_ring *r, uint64_t at, unsigned skip, cx_ring_size *out) {
    uint32_t c = atomic_load(&r->size_count);
    for (uint32_t i = c > CX_RING_SIZES ? c - CX_RING_SIZES : 0; i < c; i++) {
        if (r->sizes[i % CX_RING_SIZES].at < at) continue;
        if (skip-- > 0) continue;
        *out = r->sizes[i % CX_RING_SIZES];
        return 1;
    }
    return 0;
}

int cx_hold_send(int s, const void *head, size_t head_n, const void *data, size_t n, const int *fds, int fd_count) {
    union { struct cmsghdr h; char c[CMSG_SPACE(4 * sizeof(int))]; } u;
    memset(&u, 0, sizeof u);
    size_t off = 0, all = head_n + n;
    while (off < all) {
        struct iovec v[2];
        int c = 0;
        if (off < head_n) v[c++] = (struct iovec){(char *)head + off, head_n - off};
        size_t d = off > head_n ? off - head_n : 0;
        if (n > d) v[c++] = (struct iovec){(char *)data + d, n - d};
        struct msghdr m = {.msg_iov = v, .msg_iovlen = c};
        if (off == 0 && fd_count > 0 && fd_count <= 4) {
            m.msg_control = u.c;
            m.msg_controllen = (socklen_t)CMSG_SPACE(fd_count * sizeof(int));
            struct cmsghdr *h = CMSG_FIRSTHDR(&m);
            h->cmsg_level = SOL_SOCKET;
            h->cmsg_type = SCM_RIGHTS;
            h->cmsg_len = (socklen_t)CMSG_LEN(fd_count * sizeof(int));
            memcpy(CMSG_DATA(h), fds, fd_count * sizeof(int));
        }
        ssize_t k = sendmsg(s, &m, 0);
        if (k > 0) { off += (size_t)k; continue; }
        if (k < 0 && errno == EINTR) continue;
        if (k < 0 && (errno == EAGAIN || errno == ENOBUFS)) {
            struct pollfd p = {s, POLLOUT, 0};
            int r = poll(&p, 1, 2000);
            if (r > 0 || (r < 0 && errno == EINTR)) continue;
            errno = ETIMEDOUT;
        }
        return -1;
    }
    return 0;
}

int cx_hold_receive(int s, void *out, size_t n, int *fds, int max_fds, int *fd_count) {
    size_t off = 0;
    if (fd_count) *fd_count = 0;
    while (off < n) {
        union { struct cmsghdr h; char c[CMSG_SPACE(4 * sizeof(int))]; } u;
        struct iovec v = {(char *)out + off, n - off};
        struct msghdr m = {.msg_iov = &v, .msg_iovlen = 1, .msg_control = u.c, .msg_controllen = sizeof u.c};
        ssize_t k = recvmsg(s, &m, 0);
        if (k < 0 && errno == EINTR) continue;
        if (k < 0 && errno == EAGAIN) {
            struct pollfd p = {s, POLLIN, 0};
            int r = poll(&p, 1, 2000);
            if (r > 0 || (r < 0 && errno == EINTR)) continue;
            errno = ETIMEDOUT;
            return -1;
        }
        if (k <= 0) { if (k == 0) errno = ECONNRESET; return -1; }
        for (struct cmsghdr *h = CMSG_FIRSTHDR(&m); h; h = CMSG_NXTHDR(&m, h)) {
            if (h->cmsg_level != SOL_SOCKET || h->cmsg_type != SCM_RIGHTS) continue;
            int count = (int)((h->cmsg_len - CMSG_LEN(0)) / sizeof(int));
            for (int i = 0; i < count; i++) {
                int fd;
                memcpy(&fd, CMSG_DATA(h) + i * sizeof(int), sizeof fd);
                fcntl(fd, F_SETFD, FD_CLOEXEC);
                if (fds && fd_count && *fd_count < max_fds) fds[(*fd_count)++] = fd; else close(fd);
            }
        }
        off += (size_t)k;
    }
    return 0;
}
