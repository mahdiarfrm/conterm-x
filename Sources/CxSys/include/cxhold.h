#ifndef CXHOLD_H
#define CXHOLD_H
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

/// Between `cxd` and `cx-hold`, which keeps one pane's shell alive.
///
/// The holder is the pty's only reader and writes what it reads to a ring in
/// memory both share. A server that dies therefore takes no output with it: the
/// next one starts from the last snapshot and reads on. A holder runs for as
/// long as its shell, through any number of updates, so what is here can only be
/// added to; CX_HOLD_VERSION changes when an older holder can't be served.
#define CX_HOLD_MAGIC 0x43584844u
#define CX_HOLD_VERSION 1u
#define CX_RING_CAPACITY (4u << 20)
/// With a server there, how far the program may be ahead of it. Little, so that
/// ctrl-c is not followed by megabytes printed before it.
#define CX_RING_AHEAD (256u << 10)
#define CX_RING_SIZES 64

typedef struct cx_ring cx_ring;
typedef struct { uint64_t at; uint16_t cols, rows, xpix, ypix; } cx_ring_size;

cx_ring *cx_ring_create(int *out_fd);
cx_ring *cx_ring_map(int fd);
void cx_ring_unmap(cx_ring *r);
/// How much was ever read from the pty.
uint64_t cx_ring_tail(cx_ring *r);
/// From here on everything is still in the ring.
uint64_t cx_ring_base(cx_ring *r);
/// How much a server has dealt with.
uint64_t cx_ring_seen(cx_ring *r);
/// The bytes at `at`, up to `limit` or to where the ring wraps.
const uint8_t *cx_ring_at(cx_ring *r, uint64_t at, uint64_t limit, size_t *n);
/// Returns 1 if the holder waits for this and has to be woken.
int cx_ring_set_seen(cx_ring *r, uint64_t at);
/// The shell has ended, and everything it printed is in the ring.
int cx_ring_exited(cx_ring *r, int *status);
/// Sizes are not in the output, so where each took effect is noted. Returns 0
/// when there is no room until the next snapshot.
int cx_ring_add_size(cx_ring *r, cx_ring_size s);
/// The oldest size from `at` on that is not among the first `skip`. Returns 0
/// after the last.
int cx_ring_size_from(cx_ring *r, uint64_t at, unsigned skip, cx_ring_size *out);

/// Only for the holder.
uint8_t *cx_ring_room(cx_ring *r, int served, size_t *n);
void cx_ring_advance(cx_ring *r, size_t n);
void cx_ring_set_waiting(cx_ring *r, int on);
void cx_ring_set_base(cx_ring *r, uint64_t at);
void cx_ring_set_exited(cx_ring *r, int status);

/// What a server tells a holder. A descriptor travels with its first byte.
enum {
    CX_HOLD_META = 'M',      // payload: what the server wants back later
    CX_HOLD_SNAPSHOT = 'S',  // value: where in the output; descriptor: its memory, if any
    CX_HOLD_WAKE = 'W',      // there is room again
    CX_HOLD_SIGNAL = 'K',    // value: for the shell and its group
    CX_HOLD_END = 'X',       // hang up and leave
};
typedef struct { uint8_t kind, zero[3]; uint32_t length; uint64_t value; } cx_hold_message;
/// What a holder answers a new connection with, followed by the meta. With it
/// come the pty, the ring and the snapshot, if there is one.
typedef struct {
    uint32_t magic, version;
    int32_t pid, holder;
    uint32_t meta_length, has_snapshot;
    uint64_t snapshot_length;
} cx_hold_hello;

/// Sends all of it. Gives up with -1 when the other side takes nothing for
/// two seconds.
int cx_hold_send(int s, const void *head, size_t head_n, const void *data, size_t n, const int *fds, int fd_count);
/// Reads exactly `n`. Descriptors that came along are stored in `fds`.
int cx_hold_receive(int s, void *out, size_t n, int *fds, int max_fds, int *fd_count);

/// Starts a holder with its first connection on `*out_fd`. Returns its pid, or
/// -1 with errno set.
pid_t cx_hold_spawn(const char *path, char *const argv[], char *const envp[], int *out_fd);

/// Memory without a name or a file, to be shared by its descriptor.
int cx_memory(size_t size);
int cx_memory_from(const void *data, size_t n);

#endif
