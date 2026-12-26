//! Platform-independent simulation engine + C ABI used by the macOS host app.
//!
//! The Windows build drives `CatController` / `YarnSim` from `ui::overlay_view`.
//! On macOS the same `core` + `render` code runs behind this thin engine, which
//! reproduces the overlay orchestration (input feeding, yarn grab/carry/release,
//! sprite rendering and cropping) and exposes the two rendered sprites as
//! premultiplied RGBA bitmaps plus their logical-point rectangles.

use crate::core::clips::ClipId;
use crate::core::coats::CoatId;
use crate::core::controller::{CatController, GrabOpts, PawSide};
use crate::core::math::{cos_e, sin_e};
use crate::core::rig::RigWorkspace;
use crate::core::yarn::YarnSim;
use crate::render::canvas2d::Canvas2D;
use crate::render::cat_painter::{CatDrawOptions, draw_cat};
use crate::render::yarn_painter::draw_yarn;

const CANVAS_LOGICAL: u32 = 300;

pub struct Engine {
    w: f64,
    h: f64,
    sf: f64,
    coat: CoatId,
    scale: f64,
    reach_scale: f64,
    stay: bool,

    cat: Option<CatController>,
    rig_ws: RigWorkspace,
    yarn: Option<YarnSim>,
    held: bool,
    grabbed: bool,
    grip_time: f64,
    released_ms: f64,
    yarn_release_at: Option<f64>,
    yarn_until_ms: Option<f64>,

    origin: Option<(f64, f64)>,
    prev_pt: Option<(f64, f64)>,
    dragging: bool,
    drawn: bool,

    cat_canvas: Canvas2D,
    yarn_canvas: Canvas2D,
    cat_rgba: Vec<u8>,
    cat_w: u32,
    cat_h: u32,
    cat_rect: [f64; 4],
    cat_on: bool,
    yarn_rgba: Vec<u8>,
    yarn_w: u32,
    yarn_h: u32,
    yarn_rect: [f64; 4],
    yarn_on: bool,
}

/// Returns `(x0, y0, width, height, premultiplied_rgba)` of the tight sprite crop.
fn crop_premul_rgba(canvas: &Canvas2D) -> Option<(u32, u32, u32, u32, Vec<u8>)> {
    let w = canvas.pixmap.width() as usize;
    let h = canvas.pixmap.height() as usize;
    let src = canvas.pixmap.data();
    let mut min_x = w;
    let mut min_y = h;
    let mut max_x = 0usize;
    let mut max_y = 0usize;
    for y in 0..h {
        let row = &src[y * w * 4..(y + 1) * w * 4];
        for (x, px) in row.chunks_exact(4).enumerate() {
            if px[3] != 0 {
                if x < min_x {
                    min_x = x;
                }
                if x > max_x {
                    max_x = x;
                }
                if y < min_y {
                    min_y = y;
                }
                if y > max_y {
                    max_y = y;
                }
            }
        }
    }
    if min_y == h {
        return None;
    }
    let x0 = min_x.saturating_sub(2);
    let y0 = min_y.saturating_sub(2);
    let x1 = (max_x + 3).min(w);
    let y1 = (max_y + 3).min(h);
    let cw = x1 - x0;
    let ch = y1 - y0;
    let mut dst = vec![0u8; cw * ch * 4];
    for row in 0..ch {
        let sy = (y0 + row) * w * 4;
        let s = &src[sy + x0 * 4..sy + x1 * 4];
        let d = &mut dst[row * cw * 4..(row + 1) * cw * 4];
        d.copy_from_slice(s);
    }
    Some((x0 as u32, y0 as u32, cw as u32, ch as u32, dst))
}

impl Engine {
    pub fn new(
        w: f64,
        h: f64,
        sf: f64,
        coat: CoatId,
        scale: f64,
        reach_scale: f64,
        stay: bool,
    ) -> Self {
        let sf = sf.max(1.0);
        let px_dim = ((CANVAS_LOGICAL as f64) * sf).round().max(1.0) as u32;
        Self {
            w: w.max(1.0),
            h: h.max(1.0),
            sf,
            coat,
            scale,
            reach_scale,
            stay,
            cat: None,
            rig_ws: RigWorkspace::new(),
            yarn: None,
            held: false,
            grabbed: false,
            grip_time: 0.0,
            released_ms: 0.0,
            yarn_release_at: None,
            yarn_until_ms: None,
            origin: None,
            prev_pt: None,
            dragging: false,
            drawn: false,
            cat_canvas: Canvas2D::new(px_dim, px_dim),
            yarn_canvas: Canvas2D::new(px_dim, px_dim),
            cat_rgba: Vec::new(),
            cat_w: 0,
            cat_h: 0,
            cat_rect: [0.0; 4],
            cat_on: false,
            yarn_rgba: Vec::new(),
            yarn_w: 0,
            yarn_h: 0,
            yarn_rect: [0.0; 4],
            yarn_on: false,
        }
    }

    pub fn reset(&mut self) {
        self.cat = None;
        self.yarn = None;
        self.held = false;
        self.grabbed = false;
        self.origin = None;
        self.dragging = false;
        self.prev_pt = None;
        self.yarn_release_at = None;
        self.yarn_until_ms = None;
        self.cat_on = false;
        self.yarn_on = false;
        self.cat_rgba.clear();
        self.yarn_rgba.clear();
        self.drawn = false;
    }

    pub fn set_bounds(&mut self, w: f64, h: f64, sf: f64) {
        let w = w.max(1.0);
        let h = h.max(1.0);
        let sf = sf.max(1.0);
        if (w - self.w).abs() > 0.01 || (h - self.h).abs() > 0.01 || (sf - self.sf).abs() > 0.001 {
            self.w = w;
            self.h = h;
            self.sf = sf;
            self.reset();
        }
    }

    pub fn set_config(&mut self, coat: CoatId, scale: f64, reach_scale: f64) {
        self.coat = coat;
        self.scale = scale;
        self.reach_scale = reach_scale;
    }

    fn ensure_cat(&mut self, x: f64, y: f64) {
        if self.cat.is_some() {
            return;
        }
        let mut c = CatController::new(x, y, self.scale);
        c.set_bounds(self.w, self.h);
        c.set_reach_scale(self.reach_scale);
        c.set_animal(self.coat.animal());
        if self.stay {
            c.set_stay_at(Some((x, y)));
            c.recenter_to(x, y);
        }
        self.cat = Some(c);
    }

    fn begin_yarn(
        &mut self,
        x: f64,
        y: f64,
        scale: f64,
        bounds: (f64, f64, f64, f64),
        until_ms: Option<f64>,
    ) {
        let mut yarn = YarnSim::new();
        yarn.set_bounds(bounds.0, bounds.1, bounds.2, bounds.3, scale, true);
        yarn.place_at_screen(x, y);
        let r = yarn.b.r;
        self.yarn = Some(yarn);
        self.held = true;
        self.grip_time = 0.0;
        let until = until_ms.unwrap_or(f64::INFINITY);
        self.yarn_until_ms = until_ms;
        self.grabbed = self
            .cat
            .as_mut()
            .map(|c| {
                c.grab(GrabOpts {
                    height: r * 1.45 / scale,
                    dy: r * cos_e(),
                    until_ms: until,
                })
            })
            .unwrap_or(false);
    }

    fn release_yarn(&mut self, now_ms: f64) {
        if let Some(c) = self.cat.as_mut() {
            c.drop_grab();
        }
        self.held = false;
        self.released_ms = now_ms;
        self.yarn_release_at = None;
        self.yarn_until_ms = None;
        if let Some(y) = self.yarn.as_mut() {
            y.release_clamp_speed();
        }
    }

    /// Mirrors `OverlayView::feed_input` on Windows.
    pub fn feed(&mut self, x: f64, y: f64, action: &str, dx: f64, dy: f64, now_ms: f64) {
        self.prev_pt = Some((x, y));
        self.ensure_cat(x, y);
        let scale = self.scale;
        if let Some(c) = self.cat.as_mut() {
            c.set_scale(scale);
            c.set_reach_scale(self.reach_scale);
            c.set_animal(self.coat.animal());
            c.pointer_move(x, y, now_ms);
        }
        match action {
            "drag" => {
                if !self.held {
                    self.begin_yarn(x, y, scale, (0.0, self.w, 0.0, self.h), None);
                }
            }
            "drop" => {
                if self.held {
                    self.release_yarn(now_ms);
                }
            }
            "scroll" => {
                if let Some(c) = self.cat.as_mut() {
                    c.scroll(dx, dy, now_ms);
                }
            }
            "left" => {
                if let Some(c) = self.cat.as_mut() {
                    c.press(PawSide::Left, x, y, now_ms);
                }
            }
            "right" => {
                if let Some(c) = self.cat.as_mut() {
                    c.press(PawSide::Right, x, y, now_ms);
                }
            }
            "both" => {
                if let Some(c) = self.cat.as_mut() {
                    c.press(PawSide::Both, x, y, now_ms);
                }
            }
            _ => {}
        }
    }

    pub fn press(&mut self, side: u32, x: f64, y: f64, now_ms: f64) {
        let action = match side {
            0 => {
                self.origin = Some((x, y));
                self.dragging = false;
                "left"
            }
            1 => "right",
            _ => "both",
        };
        self.feed(x, y, action, 0.0, 0.0, now_ms);
    }

    pub fn button_up(&mut self, x: f64, y: f64, now_ms: f64) {
        self.origin = None;
        if self.dragging {
            self.dragging = false;
            self.feed(x, y, "drop", 0.0, 0.0, now_ms);
        }
    }

    pub fn scroll(&mut self, dx: f64, dy: f64, x: f64, y: f64, now_ms: f64) {
        self.feed(x, y, "scroll", dx, dy, now_ms);
    }

    pub fn meow(&mut self, loud: bool) {
        if let Some(c) = self.cat.as_mut() {
            c.meow(if loud { 1.0 } else { 0.0 });
        }
    }

    pub fn trigger(&mut self, clip: u32) {
        let id = ClipId::ALL[(clip as usize) % ClipId::ALL.len()];
        if let Some(c) = self.cat.as_mut() {
            c.trigger(id);
        }
    }

    /// Drops any active yarn ball without waiting for it to fade out.
    pub fn clear_yarn(&mut self) {
        if self.held {
            if let Some(c) = self.cat.as_mut() {
                c.drop_grab();
            }
        }
        self.held = false;
        self.yarn = None;
        self.yarn_on = false;
        self.yarn_release_at = None;
        self.yarn_until_ms = None;
    }

    /// Settings-stage yarn demo: grab a ball for 1.65 s, then let it roll out.
    pub fn demo_yarn(&mut self, now_ms: f64) {
        if self.cat.is_none() {
            return;
        }
        self.clear_yarn();
        let scale = self.scale;
        let cx = self.w * 0.5;
        let cy = self.h * 0.68;
        self.begin_yarn(
            cx - 28.0 * scale,
            cy + 18.0 * scale,
            scale,
            (16.0, self.w - 16.0, 16.0, self.h - 12.0),
            Some(now_ms + 1650.0),
        );
    }

    pub fn tick(
        &mut self,
        x: f64,
        y: f64,
        now_ms: f64,
        dt: f64,
        dragging_now: Option<bool>,
    ) -> u32 {
        // --- pointer / drag state (mirrors OverlayView::process_normal_inputs) ---
        let pointer_moved = self.prev_pt != Some((x, y));
        let mut feed_moved = pointer_moved;
        if let Some(down) = dragging_now {
            if down {
                if let Some((ox, oy)) = self.origin {
                    if !self.dragging && (x - ox) * (x - ox) + (y - oy) * (y - oy) >= 9.0 {
                        self.dragging = true;
                        self.feed(x, y, "drag", 0.0, 0.0, now_ms);
                        feed_moved = false;
                    }
                } else {
                    self.origin = Some((x, y));
                }
            } else if self.origin.is_some() {
                self.origin = None;
                if self.dragging {
                    self.dragging = false;
                    self.feed(x, y, "drop", 0.0, 0.0, now_ms);
                    feed_moved = false;
                }
            }
        }
        if feed_moved || self.cat.is_none() {
            self.feed(x, y, "", 0.0, 0.0, now_ms);
        }

        // Release stage yarn after its hold window.
        if self.held {
            if let Some(until) = self.yarn_until_ms {
                if now_ms >= until {
                    self.release_yarn(now_ms);
                }
            }
        }

        if self.cat.is_none() {
            return self.flags();
        }

        let dt = dt.clamp(0.001, 0.05);
        let coat = self.coat;
        let scale = self.scale;
        let reach = self.reach_scale;
        let sf = self.sf;
        let (lw, lh) = (self.w, self.h);

        // --- update + render cat ---
        let out = {
            let cat = self.cat.as_mut().unwrap();
            cat.set_scale(scale);
            cat.set_reach_scale(reach);
            cat.set_animal(coat.animal());
            cat.update(dt, Some(now_ms))
        };

        let px_dim = ((CANVAS_LOGICAL as f64) * sf).round().max(1.0) as u32;
        let cx_off = out.x.round() - 150.0;
        let cy_off = out.y.round() - 190.0;
        {
            let Self {
                cat_canvas,
                rig_ws,
                cat_rgba,
                cat_w,
                cat_h,
                cat_rect,
                cat_on,
                ..
            } = self;
            cat_canvas.ensure_size(px_dim, px_dim);
            cat_canvas.clear();
            cat_canvas.scale(sf, sf);
            cat_canvas.translate(-cx_off, -cy_off);
            draw_cat(
                cat_canvas,
                rig_ws,
                &out.pose,
                CatDrawOptions {
                    x: out.x,
                    y: out.y,
                    scale: out.scale,
                    coat,
                    view: Some([0.0, 0.0, lw, lh]),
                },
            );
            if let Some((ox, oy, cw, ch, data)) = crop_premul_rgba(cat_canvas) {
                *cat_rgba = data;
                *cat_w = cw;
                *cat_h = ch;
                *cat_rect = [
                    cx_off + (ox as f64) / sf,
                    cy_off + (oy as f64) / sf,
                    cw as f64 / sf,
                    ch as f64 / sf,
                ];
                *cat_on = true;
            } else {
                *cat_on = false;
            }
        }

        // --- yarn update + render (mirrors OverlayView::tick_frame) ---
        if self.yarn.is_some() {
            let sin = sin_e();
            let cos = cos_e();
            if self.held {
                if !self.grabbed {
                    let r = self.yarn.as_ref().unwrap().b.r;
                    self.grabbed = self
                        .cat
                        .as_mut()
                        .map(|c| {
                            c.grab(GrabOpts {
                                height: r * 1.45 / out.scale,
                                dy: r * cos,
                                until_ms: f64::INFINITY,
                            })
                        })
                        .unwrap_or(false);
                }
                self.grip_time += dt;
                let g = out.grip.map(|gr| gr.g).unwrap_or(0.0);
                let gx = out.grip.map(|gr| gr.x).unwrap_or(0.0);
                let gy = out.grip.map(|gr| gr.y).unwrap_or(0.0);
                let angle = out.pose.root.yaw;
                let yarn = self.yarn.as_mut().unwrap();
                let r = yarn.b.r;
                let hx = out.hotspot_x;
                let hy = out.hotspot_y + r * cos;
                let tx = hx + g * (gx + angle.sin() * r * 0.85 - hx);
                let ty = hy + g * (gy + angle.cos() * r * 0.85 * sin - hy);
                let blend = (1.0 - (-dt / 0.035).exp()).max((self.grip_time / 0.3).min(1.0));
                let nx = yarn.b.x + (tx - yarn.b.x) * blend;
                let nz = yarn.b.z + (ty / sin - yarn.b.z) * blend;
                yarn.carry(nx, nz, dt);
            } else if now_ms - self.released_ms >= 900.0 {
                self.yarn = None;
                self.yarn_on = false;
            }
        }

        if let Some(yarn) = self.yarn.as_mut() {
            yarn.step(dt, self.held);
            let opacity = if self.held {
                1.0_f32
            } else {
                ((900.0 - (now_ms - self.released_ms)) / 500.0).clamp(0.0, 1.0) as f32
            };
            let yx = yarn.b.x.round() - 150.0;
            let yy = (yarn.b.z * sin_e()).round() - 150.0;
            let Self {
                yarn_canvas,
                yarn_rgba,
                yarn_w,
                yarn_h,
                yarn_rect,
                yarn_on,
                ..
            } = self;
            yarn_canvas.ensure_size(px_dim, px_dim);
            yarn_canvas.clear();
            yarn_canvas.scale(sf, sf);
            yarn_canvas.translate(-yx, -yy);
            draw_yarn(yarn_canvas, yarn, opacity);
            if let Some((ox, oy, cw, ch, data)) = crop_premul_rgba(yarn_canvas) {
                *yarn_rgba = data;
                *yarn_w = cw;
                *yarn_h = ch;
                *yarn_rect = [
                    yx + (ox as f64) / sf,
                    yy + (oy as f64) / sf,
                    cw as f64 / sf,
                    ch as f64 / sf,
                ];
                *yarn_on = true;
            } else {
                *yarn_on = false;
            }
        }

        self.drawn = true;
        self.flags()
    }

    fn flags(&self) -> u32 {
        (self.drawn as u32)
            | ((self.dragging as u32) << 1)
            | ((self.yarn_on as u32) << 2)
            | ((self.cat_on as u32) << 3)
    }
}

// ---------------------------------------------------------------------------
// C ABI
// ---------------------------------------------------------------------------

pub fn coat_from_u32(v: u32) -> CoatId {
    CoatId::ALL[(v as usize) % CoatId::ALL.len()]
}

#[unsafe(no_mangle)]
pub extern "C" fn cc_engine_new(
    w: f64,
    h: f64,
    sf: f64,
    coat: u32,
    scale: f64,
    reach_scale: f64,
    stay: i32,
) -> *mut Engine {
    Box::into_raw(Box::new(Engine::new(
        w,
        h,
        sf,
        coat_from_u32(coat),
        scale,
        reach_scale,
        stay != 0,
    )))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_free(e: *mut Engine) {
    if !e.is_null() {
        drop(unsafe { Box::from_raw(e) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_set_bounds(e: *mut Engine, w: f64, h: f64, sf: f64) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.set_bounds(w, h, sf);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_set_config(
    e: *mut Engine,
    coat: u32,
    scale: f64,
    reach_scale: f64,
) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.set_config(coat_from_u32(coat), scale, reach_scale);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_reset(e: *mut Engine) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.reset();
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_press(e: *mut Engine, side: u32, x: f64, y: f64, now_ms: f64) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.press(side, x, y, now_ms);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_button_up(e: *mut Engine, x: f64, y: f64, now_ms: f64) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.button_up(x, y, now_ms);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_scroll(
    e: *mut Engine,
    dx: f64,
    dy: f64,
    x: f64,
    y: f64,
    now_ms: f64,
) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.scroll(dx, dy, x, y, now_ms);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_meow(e: *mut Engine, loud: i32) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.meow(loud != 0);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_trigger(e: *mut Engine, clip: u32) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.trigger(clip);
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_clear_yarn(e: *mut Engine) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.clear_yarn();
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_demo_yarn(e: *mut Engine, now_ms: f64) {
    if let Some(e) = unsafe { e.as_mut() } {
        e.demo_yarn(now_ms);
    }
}

/// Advances the simulation by `dt` seconds and renders sprites.
/// Returns a flag bitmask: bit0 drawn, bit1 dragging, bit2 yarn visible, bit3 cat visible.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_tick(
    e: *mut Engine,
    x: f64,
    y: f64,
    left_down: i32,
    now_ms: f64,
    dt: f64,
) -> u32 {
    match unsafe { e.as_mut() } {
        Some(e) => e.tick(x, y, now_ms, dt, Some(left_down != 0)),
        None => 0,
    }
}

/// Preview-stage tick: no pointer buttons, cat stays anchored at its stage position.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_tick_stage(
    e: *mut Engine,
    x: f64,
    y: f64,
    now_ms: f64,
    dt: f64,
) -> u32 {
    match unsafe { e.as_mut() } {
        Some(e) => e.tick(x, y, now_ms, dt, None),
        None => 0,
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_flags(e: *const Engine) -> u32 {
    match unsafe { e.as_ref() } {
        Some(e) => e.flags(),
        None => 0,
    }
}

/// Copies the current cat sprite metadata into `rect` (x, y, w, h in logical points).
/// Returns a pointer to premultiplied RGBA pixels (valid until the next tick) or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_cat_sprite(
    e: *const Engine,
    rect: *mut f64,
    out_w: *mut u32,
    out_h: *mut u32,
) -> *const u8 {
    let Some(e) = (unsafe { e.as_ref() }) else {
        return std::ptr::null();
    };
    if !e.cat_on || e.cat_rgba.is_empty() {
        return std::ptr::null();
    }
    unsafe {
        if !rect.is_null() {
            std::ptr::copy_nonoverlapping(e.cat_rect.as_ptr(), rect, 4);
        }
        if !out_w.is_null() {
            *out_w = e.cat_w;
        }
        if !out_h.is_null() {
            *out_h = e.cat_h;
        }
    }
    e.cat_rgba.as_ptr()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn cc_engine_yarn_sprite(
    e: *const Engine,
    rect: *mut f64,
    out_w: *mut u32,
    out_h: *mut u32,
) -> *const u8 {
    let Some(e) = (unsafe { e.as_ref() }) else {
        return std::ptr::null();
    };
    if !e.yarn_on || e.yarn_rgba.is_empty() {
        return std::ptr::null();
    }
    unsafe {
        if !rect.is_null() {
            std::ptr::copy_nonoverlapping(e.yarn_rect.as_ptr(), rect, 4);
        }
        if !out_w.is_null() {
            *out_w = e.yarn_w;
        }
        if !out_h.is_null() {
            *out_h = e.yarn_h;
        }
    }
    e.yarn_rgba.as_ptr()
}
