// What `ui.WindowHost` needs where the window belongs to an app: a handle stands for a CAMetalLayer
// that the app lays out, and the app itself takes the input, the pointer, the clipboard and
// accessibility. Main thread only.
#import <QuartzCore/CAMetalLayer.h>
#import <mach/mach_time.h>
#import "ui_abi.h"
#include "conterm_host.h"

typedef struct {
    UiMetal *metal;
    float w, h, scale;
    uint32_t generation;
    bool used;
    bool dropped;
} Host;

#define MAX_HOSTS 1024u
static Host hosts[MAX_HOSTS];

// The generation keeps a handle that was freed from meaning the next pane in its place.
static Host *host_of(uint64_t h) {
    uint32_t at = (uint32_t)h;
    if (at == 0 || at > MAX_HOSTS) return NULL;
    Host *s = &hosts[at - 1];
    return s->used && s->generation == (uint32_t)(h >> 32) ? s : NULL;
}

uint64_t conterm_host_new(uint64_t layer, float w, float h, float scale) {
    if (!layer || !(w >= 1) || !(h >= 1) || !(scale > 0)) return 0;
    for (uint32_t i = 0; i < MAX_HOSTS; i++) {
        Host *s = &hosts[i];
        if (s->used) continue;
        UiMetal *m = ui_metal_create((void *)layer, (uint32_t)w, (uint32_t)h, scale, false);
        if (!m) return 0;
        *s = (Host){ .metal = m, .w = w, .h = h, .scale = scale, .generation = s->generation + 1, .used = true };
        return ((uint64_t)s->generation << 32) | (i + 1);
    }
    return 0;
}

void conterm_host_resize(uint64_t h, float w, float height, float scale) {
    Host *s = host_of(h);
    if (!s || !(w >= 1) || !(height >= 1) || !(scale > 0)) return;
    s->w = w;
    s->h = height;
    s->scale = scale;
    ui_metal_resize(s->metal, (uint32_t)w, (uint32_t)height, scale);
}

void conterm_host_free(uint64_t h) {
    Host *s = host_of(h);
    if (!s) return;
    ui_metal_destroy(s->metal);
    s->metal = NULL;
    s->used = false;
}

uint64_t conterm_host_dropped(uint64_t h) {
    Host *s = host_of(h);
    if (!s) return false;
    bool was = s->dropped;
    s->dropped = false;
    return was;
}

uint64_t conterm_host_face(uint64_t h, uint32_t face, uint64_t descriptor) {
    Host *s = host_of(h);
    return s && ui_metal_set_face(s->metal, face, (const void *)descriptor);
}

uint64_t conterm_host_cell(uint64_t h, float width) {
    Host *s = host_of(h);
    if (s) ui_metal_set_cell(s->metal, width);
    return s != NULL;
}

uint64_t conterm_host_pixels(uint64_t h, uint8_t *out, uint64_t room) {
    Host *s = host_of(h);
    return s ? ui_metal_read_pixels(s->metal, out, room) : 0;
}

uint64_t conterm_host_picture(uint64_t h, const uint8_t *path, uint64_t n) {
    Host *s = host_of(h);
    char name[1024];
    if (!s || !path || n == 0 || n >= sizeof name) return 0;
    memcpy(name, path, n);
    name[n] = 0;
    return ui_metal_screenshot(s->metal, name);
}

// MARK: ui.WindowHost

uint64_t blood_ui_capabilities(void) { return 0x1uLL | 0x2uLL; }

uint64_t blood_ui_now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

uint64_t blood_ui_adopt(uint64_t h) { return host_of(h) ? h : 0; }

// The app frees the host after the pane.
uint64_t blood_ui_close(uint64_t h) { (void)h; return 0; }

uint64_t blood_ui_present_frame(uint64_t h, const QuadInst *quads, uint64_t quad_n, const TriInst *tris, uint64_t tri_n,
    const IconRun *icons, uint64_t icon_n, const TextRun *runs, uint64_t run_n, const uint8_t *text, uint64_t text_n,
    const StrokeInst *strokes, uint64_t stroke_n, const ImageInst *images, uint64_t image_n, const ClipRect *clips,
    uint64_t clip_n, uint64_t flags, uint64_t sidebar) {
    Host *s = host_of(h);
    (void)sidebar;
    if (!s || (quad_n | tri_n | icon_n | run_n | stroke_n | image_n | clip_n) > UINT32_MAX) return 0;
    uint64_t dropped = ui_metal_dropped_frames(s->metal);
    uint32_t how = ((flags & UI_PRESENT_SYNC_TX) ? UI_METAL_FRAME_SYNC : 0u)
        | ((flags & UI_PRESENT_OFFSCREEN) ? UI_METAL_FRAME_OFFSCREEN : 0u);
    uint64_t us = ui_metal_render_frame(s->metal, quads, (uint32_t)quad_n, tris, (uint32_t)tri_n, icons, (uint32_t)icon_n,
        runs, (uint32_t)run_n, text, text_n, strokes, (uint32_t)stroke_n, images, (uint32_t)image_n, clips,
        (uint32_t)clip_n, 0, how);
    if (ui_metal_dropped_frames(s->metal) != dropped) s->dropped = true;
    return us;
}

uint64_t blood_ui_gpu_fence(uint64_t h, uint64_t token) {
    Host *s = host_of(h);
    return s ? ui_metal_gpu_fence(s->metal, token) : 0;
}

float blood_ui_measure_text(uint64_t h, const uint8_t *text, uint64_t n, float size, uint64_t weight, const uint8_t *family, uint64_t family_n) {
    Host *s = host_of(h);
    return s ? ui_metal_measure_text(s->metal, text, n, size, (uint32_t)weight, family, family_n) : 0;
}

uint64_t blood_ui_font_metrics(uint64_t h, float size, uint64_t face, float *out, uint64_t cap) {
    Host *s = host_of(h);
    float m[4] = { 0 };
    if (!s || !out || cap < 4 || face > UINT32_MAX || !ui_metal_font_metrics(s->metal, size, (uint32_t)face, m)) return 0;
    memcpy(out, m, sizeof m);
    return 4;
}

uint64_t blood_ui_font(uint64_t h, uint64_t face, const uint8_t *spec, uint64_t n, uint64_t weight) {
    Host *s = host_of(h);
    return s && face <= UINT32_MAX && ui_metal_register_face(s->metal, (uint32_t)face, spec, n, (uint32_t)weight);
}

uint64_t blood_ui_font_features(uint64_t h, uint64_t face, const uint8_t *features, uint64_t n) {
    Host *s = host_of(h);
    return s && face <= UINT32_MAX && ui_metal_set_face_features(s->metal, (uint32_t)face, features, n);
}

uint64_t blood_ui_field_offsets(uint64_t h, const uint8_t *text, uint64_t n, float size, uint64_t face, const uint64_t *bytes, uint64_t count, float *out, uint64_t cap) {
    Host *s = host_of(h);
    return s ? ui_metal_field_offsets(s->metal, text, n, size, face, bytes, count, out, cap) : 0;
}

uint64_t blood_ui_image(uint64_t h, uint64_t id, const uint8_t *rgba, uint64_t n, uint64_t w, uint64_t height) {
    Host *s = host_of(h);
    return s && (id | w | height) <= UINT32_MAX ? ui_metal_upload_image(s->metal, (uint32_t)id, rgba, n, (uint32_t)w, (uint32_t)height) : 0;
}

uint64_t blood_ui_image_release(uint64_t h, uint64_t id) {
    Host *s = host_of(h);
    if (!s || id > UINT32_MAX) return 0;
    ui_metal_release_image(s->metal, (uint32_t)id);
    return 1;
}

uint64_t blood_ui_read_pixels(uint64_t h, uint8_t *dst, uint64_t cap) {
    Host *s = host_of(h);
    return s ? ui_metal_read_pixels(s->metal, dst, cap) : 0;
}

float blood_ui_ui_scale(uint64_t h) { (void)h; return 1; }

// The rest belongs to the app's own window.
uint64_t blood_ui_open(uint64_t w, uint64_t h, const uint8_t *t, uint64_t n, uint64_t k) { (void)w; (void)h; (void)t; (void)n; (void)k; return 0; }
uint64_t blood_ui_set_visible(uint64_t h, uint64_t v) { (void)h; (void)v; return 0; }
uint64_t blood_ui_set_title(uint64_t h, const uint8_t *t, uint64_t n) { (void)h; (void)t; (void)n; return 0; }
uint64_t blood_ui_set_theme(uint64_t h, uint64_t l) { (void)h; (void)l; return 1; }
uint64_t blood_ui_set_window_level(uint64_t h, uint64_t l) { (void)h; (void)l; return 0; }
void blood_ui_set_logical_size(uint64_t h, uint32_t w, uint32_t y) { (void)h; (void)w; (void)y; }
uint64_t blood_ui_set_min_size(uint64_t h, float w, float y) { (void)h; (void)w; (void)y; return 0; }
uint64_t blood_ui_set_cursor(uint64_t h, uint32_t k) { (void)h; (void)k; return 0; }
uint64_t blood_ui_set_overlay_hits(uint64_t h, const ClipRect *r, uint64_t n, uint64_t b) { (void)h; (void)r; (void)n; (void)b; return 0; }
uint64_t blood_ui_toggle_fullscreen(uint64_t h) { (void)h; return 0; }
uint64_t blood_ui_post_event(uint64_t h, uint64_t k, uint64_t m, int64_t a, int64_t b) { (void)h; (void)k; (void)m; (void)a; (void)b; return 0; }
uint64_t blood_ui_poll(uint64_t h, uint64_t w, HostEvent *e, uint64_t n) { (void)h; (void)w; (void)e; (void)n; return 0; }
uint64_t blood_ui_poll_live(uint64_t h, uint64_t w, HostEvent *e, uint64_t n, UiLiveEventFn f, uint64_t c) { (void)h; (void)w; (void)e; (void)n; (void)f; (void)c; return 0; }
void blood_ui_wait(uint64_t w) { (void)w; }
uint64_t blood_ui_clipboard_read(uint64_t h, uint8_t *o, uint64_t n) { (void)h; (void)o; (void)n; return 0; }
uint64_t blood_ui_clipboard_write(uint64_t h, const uint8_t *t, uint64_t n) { (void)h; (void)t; (void)n; return 0; }
uint64_t blood_ui_screenshot(uint64_t h, const uint8_t *p, uint64_t n) { (void)h; (void)p; (void)n; return 0; }
uint64_t blood_ui_display_at_pointer(uint64_t h, DisplayMetrics *o, uint64_t n) { (void)h; (void)o; (void)n; return 0; }
uint64_t blood_ui_window_display(uint64_t h, DisplayMetrics *o, uint64_t n) { (void)h; (void)o; (void)n; return 0; }
uint64_t blood_ui_set_ui_scale(uint64_t h, uint64_t m) { (void)h; (void)m; return 0; }
uint64_t blood_ui_register_hotkey(uint64_t h, uint64_t i, uint64_t k, uint64_t m) { (void)h; (void)i; (void)k; (void)m; return 0; }
uint64_t blood_ui_unregister_hotkey(uint64_t h, uint64_t i) { (void)h; (void)i; return 0; }
uint64_t blood_ui_set_glass(uint64_t h, const GlassKnobs *k, uint64_t n) { (void)h; (void)k; (void)n; return 0; }
uint64_t blood_ui_upload_external_pixels(uint64_t h, uint64_t s, const uint8_t *p, uint64_t n, uint64_t w, uint64_t y, uint64_t r, uint64_t o) { (void)h; (void)s; (void)p; (void)n; (void)w; (void)y; (void)r; (void)o; return 0; }
uint64_t blood_ui_clear_external_texture(uint64_t h, uint64_t s) { (void)h; (void)s; return 0; }
uint64_t blood_ui_evict_icon(uint64_t h, const uint8_t *k, uint64_t n) { (void)h; (void)k; (void)n; return 0; }
uint64_t blood_ui_haptic(uint64_t h, uint64_t k) { (void)h; (void)k; return 0; }
uint64_t blood_ui_set_screen_share_private(uint64_t h, uint64_t v) { (void)h; (void)v; return 0; }
uint64_t blood_ui_set_dock_icon_visible(uint64_t h, uint64_t v) { (void)h; (void)v; return 0; }
uint64_t blood_ui_panel_has_key_focus(uint64_t h) { (void)h; return 0; }
uint64_t blood_ui_panel_origin(uint64_t h, float *o, uint64_t n) { (void)h; (void)o; (void)n; return 0; }
uint64_t blood_ui_set_panel_origin(uint64_t h, float x, float y) { (void)h; (void)x; (void)y; return 0; }
uint64_t blood_ui_hide_to_app(uint64_t h, int32_t p) { (void)h; (void)p; return 0; }
int32_t blood_ui_launch_prev_pid(uint64_t h) { (void)h; return 0; }
uint64_t blood_ui_reload_shaders(uint64_t h, const uint8_t *m, uint64_t n) { (void)h; (void)m; (void)n; return 0; }
uint64_t blood_ui_shader_reload_status(uint64_t h, uint8_t *o, uint64_t n) { (void)h; (void)o; (void)n; return 0; }
uint64_t blood_ui_a11y_update(uint64_t h, const A11yNode *a, uint64_t n, const uint64_t *r, uint64_t rn, const uint8_t *t, uint64_t tn, uint64_t f, uint64_t c) { (void)h; (void)a; (void)n; (void)r; (void)rn; (void)t; (void)tn; (void)f; (void)c; return 0; }
uint64_t blood_ui_a11y_announce(uint64_t h, const uint8_t *t, uint64_t n, uint64_t p) { (void)h; (void)t; (void)n; (void)p; return 0; }
uint64_t blood_ui_set_ime_cursor(uint64_t h, const ImeCursor *c, uint64_t n) { (void)h; (void)c; (void)n; return 0; }
uint64_t blood_ui_ime_preedit(uint64_t h, uint8_t *o, uint64_t n) { (void)h; (void)o; (void)n; return 0; }
uint64_t blood_ui_ime_commit(uint64_t h, uint8_t *o, uint64_t n) { (void)h; (void)o; (void)n; return 0; }
uint64_t blood_ui_watch_fd(uint64_t h, int32_t f, uint32_t k) { (void)h; (void)f; (void)k; return 0; }
uint64_t blood_ui_rearm_fd(uint64_t w) { (void)w; return 0; }
uint64_t blood_ui_unwatch_fd(uint64_t w) { (void)w; return 0; }
uint64_t blood_mac_set_external_texture(uint64_t h, uint64_t s, uint64_t k, uint64_t o, uint64_t f) { (void)h; (void)s; (void)k; (void)o; (void)f; return 0; }
