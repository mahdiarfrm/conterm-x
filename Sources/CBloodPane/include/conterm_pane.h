/* A terminal for the window of an app, on the pane and the renderer of the Blood project.
 *
 * Main thread only. Times are of the clock CLOCK_UPTIME_RAW. Calls that make text answer its
 * length in bytes; cbp_take copies it out. Calls that take input answer how many actions wait.
 * Negative answers are errors. */
#ifndef CONTERM_PANE_H
#define CONTERM_PANE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* cbp_action: what the pane wants done, with its text in cbp_take */
#define CBP_ACTION_SEND 1             /* bytes for the program */
#define CBP_ACTION_RESIZE 2           /* value: columns * 65536 + rows */
#define CBP_ACTION_COPY 3
#define CBP_ACTION_LINK 4             /* value: 0 for a URL, else 1 + the line in the file */
#define CBP_ACTION_BELL 5
#define CBP_ACTION_TITLE 6
#define CBP_ACTION_FOLDER 7
#define CBP_ACTION_NOTIFY 8           /* title, a zero byte, body */
#define CBP_ACTION_PROGRESS 9         /* value: state * 1000 + per cent, states as in OSC 9;4 */
#define CBP_ACTION_FINISHED 10        /* value: exit code or CBP_NO_VALUE */
#define CBP_ACTION_CLIPBOARD 11       /* OSC 52 sets it */
#define CBP_ACTION_POINTER 12         /* CSS name of a pointer shape, empty for the usual one */
#define CBP_ACTION_STARTED 13
#define CBP_ACTION_CLIPBOARD_ASKED 14 /* OSC 52 asks for it */
#define CBP_NO_VALUE INT32_MIN

/* cbp_info.flags */
#define CBP_ALTERNATE 1u
#define CBP_SELECTION 2u
#define CBP_MOUSE 4u  /* the program follows the pointer */
#define CBP_CURSOR 8u
#define CBP_LINK 16u  /* the pointer is over one */
#define CBP_KITTY 32u /* the program asked for the Kitty keyboard protocol */
#define CBP_BRACKETS 64u /* and for pastes in brackets */

/* cbp_key: a character, or CBP_KEYS + one of these; F1 is 101 */
#define CBP_KEYS 0x110000u
#define CBP_KEY_ENTER 1u
#define CBP_KEY_TAB 2u
#define CBP_KEY_BACKSPACE 3u
#define CBP_KEY_ESCAPE 4u
#define CBP_KEY_INSERT 5u
#define CBP_KEY_DELETE 6u
#define CBP_KEY_LEFT 7u
#define CBP_KEY_RIGHT 8u
#define CBP_KEY_UP 9u
#define CBP_KEY_DOWN 10u
#define CBP_KEY_HOME 11u
#define CBP_KEY_END 12u
#define CBP_KEY_PAGE_UP 13u
#define CBP_KEY_PAGE_DOWN 14u
#define CBP_KEY_F 100u

#define CBP_SHIFT 1u
#define CBP_CONTROL 2u
#define CBP_OPTION 4u
#define CBP_COMMAND 8u
#define CBP_CAPS_LOCK 16u
#define CBP_RIGHT_OPTION 256u

typedef struct cbp_style {
    float font_size;
    float cell_width, cell_height;
    float baseline; /* from the top of a cell to where its letters stand */
    float pad_x, pad_y;
    float scale;
    float background_alpha;
    float dim; /* a veil over the pane */
    float min_contrast;
    uint32_t cursor_blinks; /* this and `cursor` until the program asks for another */
    uint32_t copies_selection;
    uint32_t option_is_alt; /* 0 none, 1 both, 2 left, 3 right */
    uint32_t cursor; /* 0 a block, 1 a bar, 2 a line below */
} cbp_style;

typedef struct cbp_info {
    uint32_t cols, rows;
    float cell_width, cell_height;
    float pad_x, pad_y;
    uint32_t cursor_x, cursor_y;
    uint32_t flags;
    uint32_t matches;
    uint32_t active_match; /* from 1 for the newest, 0 without one */
    uint32_t reserved;
    uint64_t history;
    uint64_t offset; /* rows scrolled up from the end */
    /* the first and the last cell of the selection, with rows from the start of the history */
    uint64_t from_row, to_row;
    uint32_t from_col, to_col;
} cbp_info;

/* `layer` is a CAMetalLayer that outlives the pane. 0 when its renderer can't be had. */
uint64_t cbp_new(uint64_t layer, float width, float height, float scale, uint64_t history_lines);
void cbp_free(uint64_t pane);

/* `which`: 0 plain, 1 bold, 2 italic, 3 both. `descriptor` is a CTFontDescriptor. */
int64_t cbp_font(uint64_t pane, uint32_t which, uint64_t descriptor);
int64_t cbp_set_style(uint64_t pane, const cbp_style *style);
/* 25 colours of three bytes: 16 of ANSI, text, ground, cursor, text under it, grounds of a
 * selection, of a match, of the one that is shown, links, and text that is selected. */
int64_t cbp_set_colors(uint64_t pane, const uint8_t *rgb, size_t rgb_len, uint32_t light);

int64_t cbp_feed(uint64_t pane, const uint8_t *bytes, size_t bytes_len, uint64_t now);
/* `more_x` and `more_y`: by how much less room there is on the right than on the left, and below than above. */
int64_t cbp_resize(uint64_t pane, float width, float height, float more_x, float more_y, float scale, uint64_t now);
int64_t cbp_focus(uint64_t pane, bool focused, uint64_t now);

/* `action`: 0 press, 1 again, 2 release. `shifted` and `base` are what the key gives with Shift
 * and on a US keyboard, or 0. */
int64_t cbp_key(uint64_t pane, uint32_t key, uint32_t mods, uint32_t action, const uint8_t *text, size_t text_len,
                uint32_t shifted, uint32_t base, uint64_t now);
/* `how`: 0 typed, 1 composed, 2 pasted, 3 being composed, where empty text ends it. */
int64_t cbp_text(uint64_t pane, const uint8_t *text, size_t text_len, uint32_t how, uint32_t cursor, uint64_t now);
/* `what`: 0 moved, 1 pressed, 2 let go. `button`: 0 left, 1 right, 2 middle, 3 none. In points from the top left. */
int64_t cbp_pointer(uint64_t pane, uint32_t what, uint32_t button, float x, float y, uint32_t clicks, uint32_t mods, uint64_t now);
int64_t cbp_scroll(uint64_t pane, int32_t lines_up, float x, float y, uint32_t mods, uint64_t now);

/* `to`: 0 the top, 1 the end, 2 up by `n` rows, 3 by `n` prompts. */
int64_t cbp_go(uint64_t pane, uint32_t to, int32_t n, uint64_t now);
/* An empty text ends the search. It begins with the newest match; `by` goes on to older ones. */
int64_t cbp_find(uint64_t pane, const uint8_t *text, size_t text_len);
int64_t cbp_find_next(uint64_t pane, int32_t by);
/* `what`: 0 selects all, 1 nothing, 2 forgets the history, 3 starts over. */
int64_t cbp_do(uint64_t pane, uint32_t what);

#define CBP_FRAME_FORCE 1u  /* though nothing has changed */
#define CBP_FRAME_LAYOUT 2u /* shown in step with the app's layout */
#define CBP_FRAME_HIDDEN 4u /* nothing is drawn, only what is due gets done */
/* Draws if something has changed. Answers when to call again, or 0 if nothing moves. */
uint64_t cbp_frame(uint64_t pane, uint64_t now, uint32_t how);
/* What the pane shows, as BGRA with its colours multiplied by alpha. Without room, only the size: width << 32 | height. */
uint64_t cbp_pixels(uint64_t pane, uint8_t *out, size_t out_len);
bool cbp_picture(uint64_t pane, const uint8_t *path, size_t path_len);

int64_t cbp_get_info(uint64_t pane, cbp_info *out);
/* `from` counts from the start of the history. */
int64_t cbp_rows(uint64_t pane, uint64_t from, uint64_t rows, bool joins);
int64_t cbp_selected(uint64_t pane);
/* The oldest waiting action. Negative without one. */
int64_t cbp_action(uint64_t pane, int32_t *kind, int32_t *value);
int64_t cbp_take(uint64_t pane, uint8_t *out, size_t out_len);

/* The last error inside the library, 0 without one. */
int32_t cbp_rt_last_trap_code(void);
const char *cbp_rt_last_trap_msg(void);

#ifdef __cplusplus
}
#endif

#endif
