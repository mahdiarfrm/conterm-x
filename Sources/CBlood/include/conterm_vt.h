/* Terminals without a window, on the engine of the Blood project (package `vt`).
 *
 * Any thread may use a handle, but only one at a time. Calls that make text answer its length
 * in bytes; cvt_take copies it out. Negative answers are errors. */
#ifndef CONTERM_VT_H
#define CONTERM_VT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CVT_ERR_HANDLE (-1)
#define CVT_ERR_ARGUMENT (-2)

/* cvt_event */
#define CVT_EVENT_REPLY 1        /* text: bytes for the program */
#define CVT_EVENT_PROMPT 2       /* OSC 133 A, N or P of a first prompt */
#define CVT_EVENT_INPUT 3        /* OSC 133 B or I */
#define CVT_EVENT_OUTPUT 4       /* OSC 133 C; text: the command, if the shell told */
#define CVT_EVENT_FINISHED 5     /* OSC 133 D; value: exit code or CVT_NO_VALUE */
#define CVT_EVENT_NOTIFICATION 6 /* OSC 9; text: the message */
#define CVT_EVENT_BELL 7
#define CVT_NO_VALUE INT32_MIN

/* cvt_replay */
#define CVT_STATE 1u
#define CVT_MODES 2u

/* cvt_string */
#define CVT_TITLE 0u
#define CVT_PWD 1u

struct cvt_info {
    uint32_t cols, rows, cursor_x, cursor_y;
    uint32_t pending_wrap, cursor_visible, alternate, unfinished;
    uint32_t kitty_flags, reserved;
    uint64_t history_rows, cell_bytes;
};

/* 0 when there is no room for another terminal. history_bytes counts 8 bytes a cell. */
extern uint64_t cvt_new(uint32_t cols, uint32_t rows, uint64_t history_bytes);
extern void cvt_free(uint64_t handle);
/* A second terminal in the same state, without the events that wait. */
extern uint64_t cvt_clone(uint64_t handle);

/* Both answer how many events wait. */
extern int64_t cvt_feed(uint64_t handle, const uint8_t *bytes_ptr, size_t bytes_len);
extern int64_t cvt_resize(uint64_t handle, uint32_t cols, uint32_t rows, uint32_t cell_width, uint32_t cell_height);

/* The oldest event; its text is then what cvt_take copies. Negative without one. */
extern int64_t cvt_event(uint64_t handle, int32_t *kind, int32_t *value);

extern int64_t cvt_get_info(uint64_t handle, struct cvt_info *out);
extern int64_t cvt_string(uint64_t handle, uint32_t which);
/* The start of a sequence or character that the bytes so far left open. */
extern int64_t cvt_unfinished(uint64_t handle);
/* Rows of the active screen, without trailing blanks; unwrap joins soft-wrapped ones. */
extern int64_t cvt_rows(uint64_t handle, uint32_t from, uint32_t rows, bool unwrap);
extern int64_t cvt_row_styled(uint64_t handle, uint32_t row);
/* History and screen of the active screen: as text, or as bytes for a cleared terminal. */
extern int64_t cvt_text(uint64_t handle);
extern int64_t cvt_replay(uint64_t handle, uint32_t what);

extern int64_t cvt_snapshot(uint64_t handle);
extern uint64_t cvt_from_snapshot(const uint8_t *bytes_ptr, size_t bytes_len, uint64_t history_bytes);

extern int64_t cvt_take(uint64_t handle, uint8_t *out_ptr, size_t out_len);

/* A call that failed inside answers 0 and leaves its reason here, on the same thread. Its handle
 * can only be freed after that. */
extern int32_t cvt_rt_last_trap_code(void);
extern const char *cvt_rt_last_trap_msg(void);

#ifdef __cplusplus
}
#endif
#endif
