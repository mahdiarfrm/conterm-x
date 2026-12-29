#pragma once
#include <stdint.h>

// `layer` is a CAMetalLayer. It has to outlive the host.
uint64_t conterm_host_new(uint64_t layer, float width, float height, float scale);
void conterm_host_resize(uint64_t host, float width, float height, float scale);
void conterm_host_free(uint64_t host);
// Whether a frame since the last call wasn't shown, so that another is due.
uint64_t conterm_host_dropped(uint64_t host);
// `descriptor` is a CTFontDescriptor, which the host keeps for as long as it needs it.
uint64_t conterm_host_face(uint64_t host, uint32_t face, uint64_t descriptor);
// How wide a cell is in points, for the characters of a word to stand in theirs.
uint64_t conterm_host_cell(uint64_t host, float width);
// What the pane shows, as BGRA with its colours multiplied by alpha. Without room, only the size: width << 32 | height.
uint64_t conterm_host_pixels(uint64_t host, uint8_t *out, uint64_t room);
uint64_t conterm_host_picture(uint64_t host, const uint8_t *path, uint64_t path_len);
