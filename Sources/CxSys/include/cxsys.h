#ifndef CXSYS_H
#define CXSYS_H
#include <sys/types.h>
#include <stdint.h>
#include "cxhold.h"

/// A local stream socket no child inherits, and whose peer going away is an
/// error to handle and not a signal.
int cx_socket(void);
void cx_no_sigpipe(int fd);
/// Who is at the other end of a local socket. Returns 0, or -1.
int cx_peer_uid(int fd, uid_t *uid);
/// The process at the other end of a local socket, or -1.
pid_t cx_peer_pid(int fd);

/// Runs a program with its stdin and stdout on one end of a socket and gives
/// back the other; `err_fd`, if wanted, reads its stderr. Returns the pid, or
/// -1 with errno set.
pid_t cx_spawn_piped(const char *path, char *const argv[], char *const envp[],
                     int *out_fd, int *err_fd);
/// The same in a process group of its own, by whose number all that it starts
/// can be ended with it. Not for what may ask something on the terminal: only
/// the group in front can read there.
pid_t cx_spawn_piped_group(const char *path, char *const argv[], char *const envp[],
                           int *out_fd);

/// Start `path` on a new pty as a session leader. Returns the pid and stores
/// the pty's controlling side in `*out_fd`; -1 with errno set on failure.
/// Swift cannot fork safely, so everything between fork and exec lives here.
pid_t cx_spawn_pty(const char *path, char *const argv[], char *const envp[],
                   const char *cwd, const char *fallback_cwd,
                   uint16_t cols, uint16_t rows, uint16_t xpix, uint16_t ypix,
                   int *out_fd);
int cx_set_winsize(int fd, uint16_t cols, uint16_t rows, uint16_t xpix, uint16_t ypix);
int cx_get_winsize(int fd, uint16_t *cols, uint16_t *rows, uint16_t *xpix, uint16_t *ypix);
/// Start `path` detached in its own session, with std streams on /dev/null
/// (stderr on `log_path` when given). Returns 0, or an errno value.
int cx_spawn_detached(const char *path, char *const argv[], char *const envp[],
                      const char *log_path);
/// Run `path` with nothing to read or say. Returns its exit status, or -1.
int cx_run_quietly(const char *path, char *const argv[]);
/// TCP, for machines on the tailnet and forwarded ports.
void cx_tcp_tune(int fd);
int cx_tcp_listen(const char *address, uint16_t port);
int cx_tcp_connect(const char *host, uint16_t port, int timeout_ms);
int cx_tcp_peer(int fd, char *address, size_t size, uint16_t *port);
uint16_t cx_tcp_port(int fd);
/// 1 when a numeric address is one of this machine's interfaces', 0 when not,
/// -1 when there is no telling.
int cx_is_own_address(const char *address);
/// A file that can be read from every so many seconds, those in which the
/// machine sleeps included, so that it can be as soon as it wakes. -1 with errno
/// set on failure. `cx_beat_took` makes it wait for the next time.
int cx_beat(int seconds);
void cx_beat_took(int fd);

/// Words between the programs of one user, on a Mac. The descriptor can be read
/// from once `name` was told; -1 where there are none. `token` ends it, and
/// closes the descriptor.
int cx_hear(const char *name, int *token);
void cx_hear_end(int token);
void cx_tell(const char *name);
/// A number that stays with a name for as long as somebody hears it.
void cx_note(int token, uint64_t number);
uint64_t cx_noted(int token);
/// Takes signals whatever whoever started us had blocked. Call it first.
void cx_unblock_signals(void);

/// Renames, but never over something that is there. Returns 0, or an errno
/// value: EEXIST for that.
int cx_rename_new(const char *from, const char *to);

/// The programs of a process group, at most `n` of them. How many there are.
int cx_group(pid_t group, pid_t *pids, int n);
/// What a program was started with, each word ended by a zero byte, and the
/// folder it is in. Sets `size` to what there is of the words. 0, or -1 for one
/// that is gone or another user's, and for more words than fit.
int cx_program(pid_t pid, char *words, size_t *size, char *folder, size_t folder_size);

#endif
