#ifndef CATCURSOR_MACOS_H
#define CATCURSOR_MACOS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opaque simulation + rendering engine backed by the shared Rust core.
typedef struct Engine CCEngine;

/// Creates an engine. `w` / `h` are logical view size in points, `sf` the backing
/// scale factor, `coat` indexes `CoatId::ALL` (0 black, 1 orange, 2 dog, 3 pug,
/// 4 dachshund, 5 hamster, 6 rabbit), `stay != 0` anchors the pet on a preview stage.
CCEngine *cc_engine_new(double w, double h, double sf, uint32_t coat, double scale,
                        double reach_scale, int32_t stay);
void cc_engine_free(CCEngine *e);

void cc_engine_set_bounds(CCEngine *e, double w, double h, double sf);
void cc_engine_set_config(CCEngine *e, uint32_t coat, double scale, double reach_scale);
void cc_engine_reset(CCEngine *e);

/// `side`: 0 = left, 1 = right, 2 = both (middle button).
void cc_engine_press(CCEngine *e, uint32_t side, double x, double y, double now_ms);
void cc_engine_button_up(CCEngine *e, double x, double y, double now_ms);
void cc_engine_scroll(CCEngine *e, double dx, double dy, double x, double y, double now_ms);
void cc_engine_meow(CCEngine *e, int32_t loud);
/// `clip` indexes `ClipId::ALL` (0 idle, 1 walk, 2 run, 3 sit, 4 loading, 5 lieDown,
/// 6 sleep, 7 wake, 8 pawLeft, 9 pawRight, 10 pawBoth, 11 spinFall, 12 purr360,
/// 13 stretch, 14 meow, 15 roll).
void cc_engine_trigger(CCEngine *e, uint32_t clip);
void cc_engine_clear_yarn(CCEngine *e);
void cc_engine_demo_yarn(CCEngine *e, double now_ms);

/// Advances the desktop pet by `dt` seconds and renders both sprites.
/// Bitmask result: bit0 drawn, bit1 dragging, bit2 yarn visible, bit3 cat visible.
uint32_t cc_engine_tick(CCEngine *e, double x, double y, int32_t left_down, double now_ms,
                        double dt);
/// Preview-stage tick with no pointer buttons.
uint32_t cc_engine_tick_stage(CCEngine *e, double x, double y, double now_ms, double dt);
uint32_t cc_engine_flags(const CCEngine *e);

/// Premultiplied RGBA8 pixels of the cropped sprite; valid until the next tick.
/// `rect` receives (x, y, w, h) in logical points. Returns NULL when nothing is drawn.
const uint8_t *cc_engine_cat_sprite(const CCEngine *e, double *rect, uint32_t *out_w,
                                    uint32_t *out_h);
const uint8_t *cc_engine_yarn_sprite(const CCEngine *e, double *rect, uint32_t *out_w,
                                     uint32_t *out_h);

#ifdef __cplusplus
}
#endif

#endif
