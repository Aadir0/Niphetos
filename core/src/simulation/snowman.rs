//! The 3D Snowman and snowball fight simulation:
//! Build multiple snowmen from scratch by rolling snowballs along the ground drift or window ledges!
//! Hold the middle button over snow and move to roll a snowball and watch it grow.
//! Release the middle button to grab the snowball; middle-click again to place/stack it down.
//! Stack 3 snowballs (base, torso, head) to bring a snowman to life with classic proportions!
//! Snowmen can never leave or go outside the screen boundaries.
//! Right-click on any snowman to pick it up and relocate it anywhere on screen.
//! Middle-click off the snow throws a snowball at the cursor/targets; snowballs can also break hanging icicles.
//! Each snowman throws snowballs to randomized locations independently!

use super::{Air, Grain, Mode, Mote, Sprite, WindowId, WindowSurface};
use crate::geometry::V2;
use crate::layer::SnowLayer;
use std::collections::HashMap;
use std::f32::consts::TAU;

/// State of the snowman's animation and AI.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum SnowmanAction {
    Idle { next_throw: f32 },
    Scooping { progress: f32, target: V2 },
    Aiming { progress: f32, target: V2 },
    Throwing { progress: f32, target: V2 },
    Hit { timer: f32 },
    Cheering { timer: f32 },
    Dragged,
}

#[derive(Clone, Copy, Debug)]
pub struct Snowman {
    pub position: V2,                         // World base position (clamped inside screen)
    pub bound_window: Option<(WindowId, V2)>, // Optional window binding (id, offset from window origin)
    pub falling_vel: Option<f32>,             // Falling under gravity if window dock closed/minimized
    pub size: f32,
    pub base_radius: f32,
    pub torso_radius: f32,
    pub head_radius: f32,
    pub initial_size: f32,
    pub initial_base_radius: f32,
    pub initial_head_radius: f32,
    pub age: f32,
    pub facing: f32, // -1.0 = left, 1.0 = right
    pub action: SnowmanAction,
    pub breath: f32,
    pub wobble: f32,
    pub arm_angle: f32,
    pub holding_ball: bool,
    pub drag_pos: Option<V2>,
    pub seed: f32,
    pub hat_style: u8,   // 0 = Top Hat, 1 = Beanie, 2 = Bucket, 3 = Bare
    pub scarf_style: u8, // 0 = Red, 1 = Blue, 2 = Green, 3 = Gold, 4 = Purple, 5 = Teal
    pub twig_style: u8,  // 0 = Twigs, 1 = Broomstick, 2 = Waving, 3 = Candy Stick
    pub roam_dir: f32,
    pub roam_timer: f32,
}

impl Snowman {
    pub fn new(
        position: V2,
        bound_window: Option<(WindowId, V2)>,
        base_radius: f32,
        _torso_radius: f32,
        head_radius: f32,
        screen_width: f32,
        screen_height: f32,
        seed: f32,
    ) -> Snowman {
        // Clamp snowman proportions to a consistent medium size
        let b_r = base_radius.clamp(14.0, 22.0);
        let h_r = head_radius.clamp(10.0, 16.0);
        let t_r = (b_r + h_r) * 0.5;
        let total_h = 1.5 * b_r + 1.78 * h_r;
        let size = total_h * 1.40;

        // Strict screen boundary clamping: snowman can NEVER go outside the screen!
        let margin_x = size * 0.68;
        let clamped_x = position.x.clamp(margin_x, (screen_width - margin_x).max(margin_x));
        let max_y = (screen_height - size * 1.15).max(0.0);
        let clamped_y = position.y.clamp(0.0, max_y);
        let clamped_pos = V2::new(clamped_x, clamped_y);

        let hat_style = ((seed * 7.3) as usize % 4) as u8;
        let scarf_style = ((seed * 19.1) as usize % 6) as u8;
        let twig_style = 3u8;

        Snowman {
            position: clamped_pos,
            bound_window,
            falling_vel: None,
            size,
            base_radius: b_r,
            torso_radius: t_r,
            head_radius: h_r,
            initial_size: size,
            initial_base_radius: b_r,
            initial_head_radius: h_r,
            age: 0.0,
            facing: -1.0,
            action: SnowmanAction::Idle { next_throw: 2.5 + seed * 3.0 },
            breath: 0.0,
            wobble: 0.0,
            arm_angle: 0.35,
            holding_ball: false,
            drag_pos: None,
            seed,
            hat_style,
            scarf_style,
            twig_style,
            roam_dir: if seed < 0.5 { -1.0 } else { 1.0 },
            roam_timer: 2.0 + seed * 3.5,
        }
    }

    /// Center of the snowman's base in world coordinates (clamped strictly to screen & window).
    pub fn base_position(&self, surfaces: &[WindowSurface], screen_width: f32, screen_height: f32) -> V2 {
        if let Some(pos) = self.drag_pos {
            return pos - V2::new(0.0, self.size * 0.320);
        }

        let mut p = self.position;
        if self.falling_vel.is_none() {
            if let Some((win_id, offset)) = self.bound_window {
                if let Some(surf) = surfaces.iter().find(|s| s.id == win_id) {
                    let half_b = self.base_radius.min(surf.frame.width * 0.45);
                    let clamped_ox = offset.x.clamp(half_b, (surf.frame.width - half_b).max(half_b));
                    p = V2::new(surf.frame.x + clamped_ox, surf.frame.max_y() + offset.y.max(0.0));
                }
            }
        }

        // Clamp to screen so sprite quad NEVER touches or crosses display boundary
        let margin_x = self.size * 0.68;
        let cx = p.x.clamp(margin_x, (screen_width - margin_x).max(margin_x));
        let max_y = (screen_height - self.size * 1.15).max(0.0);
        let cy = p.y.clamp(0.0, max_y);
        V2::new(cx, cy)
    }

    /// Visual quad center of the snowman in world coordinates.
    pub fn center_position(&self, surfaces: &[WindowSurface], screen_width: f32, screen_height: f32) -> V2 {
        if let Some(pos) = self.drag_pos {
            return pos;
        }
        self.base_position(surfaces, screen_width, screen_height) + V2::new(0.0, self.size * 0.320)
    }

    /// The hand/paw throwing position.
    pub fn hand_position(&self, surfaces: &[WindowSurface], screen_width: f32, screen_height: f32) -> V2 {
        let base = self.base_position(surfaces, screen_width, screen_height);
        let shoulder = base + V2::new(0.0, self.base_radius * 1.1);
        let arm_len = self.base_radius * 1.02;
        let angle = self.arm_angle;
        let offset = V2::new(self.facing * angle.cos() * arm_len, angle.sin() * arm_len);
        shoulder + offset
    }

    /// Hitbox radius for snowballs.
    pub fn hit_radius(&self) -> f32 {
        self.size * 0.48
    }
}

/// A flying snowball projectile in ballistic flight.
#[derive(Clone, Copy, Debug)]
pub struct Snowball {
    pub from: V2,
    pub to: V2,
    pub target_layer: Option<WindowId>,
    pub age: f32,
    pub duration: f32,
    pub arc_height: f32,
    pub from_player: bool,
    pub spin: f32,
    pub radius: f32,
}

impl Snowball {
    pub fn new(from: V2, to: V2, target_layer: Option<WindowId>, from_player: bool, radius: f32) -> Snowball {
        let dist = (to - from).length();
        let duration = if from_player { (dist / 950.0).clamp(0.38, 0.70) } else { (dist / 650.0).clamp(0.45, 1.1) };
        let arc_height = (dist * 0.18).clamp(25.0, 140.0);
        Snowball { from, to, target_layer, age: 0.0, duration, arc_height, from_player, spin: 0.0, radius: radius.max(4.0) }
    }

    pub fn progress(&self) -> f32 {
        (self.age / self.duration).clamp(0.0, 1.0)
    }

    pub fn position(&self) -> V2 {
        let t = self.progress();
        let base = self.from + (self.to - self.from) * t;
        let arc = 4.0 * self.arc_height * t * (1.0 - t);
        V2::new(base.x, base.y + arc)
    }

    pub fn velocity(&self) -> V2 {
        let t = self.progress();
        let horiz = (self.to - self.from) / self.duration;
        let vert_arc = 4.0 * self.arc_height * (1.0 - 2.0 * t) / self.duration;
        V2::new(horiz.x, horiz.y + vert_arc)
    }

    pub fn ballistic_z(&self) -> f32 {
        let t = self.progress();
        4.0 * t * (1.0 - t)
    }

    /// Dynamic snowball rendering scaling with actual thrown radius.
    pub fn render_size(&self) -> f32 {
        let diam = self.radius * 2.0;
        if self.from_player {
            let t = self.progress();
            let depth = (diam * 1.18) * (1.0 - t) + (diam * 0.74) * t;
            let arc_pop = 1.0 + 0.15 * self.ballistic_z();
            depth * arc_pop
        } else {
            let z = self.ballistic_z();
            diam * (0.85 + 0.30 * z)
        }
    }
}

/// A snow splat clinging to a window or icon where a snowball exploded.
#[derive(Clone, Copy, Debug)]
pub struct SnowSplat {
    pub position: V2,
    pub layer: Option<WindowId>,
    pub local_offset: V2,
    pub size: f32,
    pub seed: f32,
    pub age: f32,
    pub max_age: f32,
    pub sag: f32,
}

impl SnowSplat {
    pub fn new(position: V2, layer: Option<WindowId>, local_offset: V2, seed: f32) -> SnowSplat {
        SnowSplat {
            position,
            layer,
            local_offset,
            size: 24.0 + (seed * 15.0).fract() * 10.0,
            seed,
            age: 0.0,
            max_age: 10.0, // Erased automatically after 10 seconds
            sag: 0.0,
        }
    }

    pub fn alpha(&self) -> f32 {
        let t = self.age / self.max_age;
        if t < 0.75 { 0.95 } else { 0.95 * (1.0 - (t - 0.75) / 0.25) }
    }
}

/// A snowball being rolled or carried by the user.
#[derive(Clone, Copy, Debug)]
pub struct RollingBall {
    pub position: V2,
    pub radius: f32,
    pub max_radius: f32,
    pub stage: usize, // 0 = base, 1 = head
    pub spin: f32,
    pub bound_window: Option<WindowId>,
}

/// A snow sphere placed down during snowman assembly.
#[derive(Clone, Copy, Debug)]
pub struct PiledSphere {
    pub position: V2,
    pub radius: f32,
    pub bound_window: Option<WindowId>,
}

/// Snowball fight and multi-snowman manager.
#[derive(Clone, Debug, Default)]
pub struct SnowballFight {
    pub enabled: bool,
    pub minigame: bool,
    pub score: u32,
    pub hits: u32,
    pub dodges: u32,
    pub streak: u32,
    pub snowmen: Vec<Snowman>,
    pub rolling: Option<RollingBall>,
    pub is_rolling: bool,
    pub lbutton_down: bool,
    pub mbutton_down: bool,
    pub held_ball: Option<RollingBall>, // Ball currently grabbed by cursor and being carried
    pub piled: Vec<PiledSphere>,
    pub snowballs: Vec<Snowball>,
    pub splats: Vec<SnowSplat>,
    pub prev_cursor: Option<V2>,
    pub dragging_index: Option<usize>,
    pub rng_seed: f32,
    pub prev_temperature: f32,
    pub is_halloween: bool,
}

impl SnowballFight {
    pub fn new() -> SnowballFight {
        SnowballFight {
            enabled: true,
            minigame: false,
            score: 0,
            hits: 0,
            dodges: 0,
            streak: 0,
            snowmen: Vec::new(),
            rolling: None,
            is_rolling: false,
            lbutton_down: false,
            mbutton_down: false,
            held_ball: None,
            piled: Vec::new(),
            snowballs: Vec::new(),
            splats: Vec::new(),
            prev_cursor: None,
            dragging_index: None,
            rng_seed: 0.42,
            prev_temperature: -2.0,
            is_halloween: false,
        }
    }

    /// Clears all snowmen, rolling balls, held balls, thrown snowballs, and splats.
    pub fn clear(&mut self) {
        self.snowmen.clear();
        self.snowballs.clear();
        self.splats.clear();
        self.piled.clear();
        self.rolling = None;
        self.is_rolling = false;
        self.held_ball = None;
        self.dragging_index = None;
        self.score = 0;
        self.hits = 0;
        self.dodges = 0;
        self.streak = 0;
    }

    /// Explodes a snowman into scattering snow chunks, motes, and accessories when dropping from a dock.
    pub(super) fn explode_snowman(center: V2, size: f32, air: &mut Air, clock: f32) {
        for k in 0..38 {
            let angle = (k as f32 / 38.0) * TAU + (clock * 3.1).sin();
            let speed = 55.0 + ((k * 17) as f32 % 95.0);
            air.grains.push(Grain {
                position: center + V2::new(angle.cos() * 12.0, angle.sin() * 12.0),
                velocity: V2::new(angle.cos() * speed, angle.sin() * speed + 30.0),
                area: 1.4,
                size: 3.5 + (k % 4) as f32 * 1.5,
                seed: (k as f32 * 0.17).fract(),
                kind: Mode::Snow,
                lump: 0.45,
                blown: true,
                bulk: true,
            });
        }

        // Accessories scattering: carrot nose, arms, coal buttons
        air.grains.push(Grain {
            position: center + V2::new(0.0, size * 0.3),
            velocity: V2::new(35.0, 45.0),
            area: 1.5,
            size: 4.5,
            seed: 0.33,
            kind: Mode::Snow,
            lump: 0.1,
            blown: true,
            bulk: true,
        });
        for side in &[-1.0f32, 1.0f32] {
            air.grains.push(Grain {
                position: center + V2::new(side * size * 0.25, size * 0.1),
                velocity: V2::new(side * 40.0, 35.0),
                area: 1.8,
                size: 5.0,
                seed: 0.88,
                kind: Mode::Snow,
                lump: 0.7,
                blown: true,
                bulk: true,
            });
        }
        for k in 0..5 {
            air.grains.push(Grain {
                position: center + V2::new((k as f32 - 2.0) * 4.0, (k as f32) * 5.0),
                velocity: V2::new((k as f32 - 2.0) * 18.0, 20.0),
                area: 0.7,
                size: 2.8,
                seed: 0.05,
                kind: Mode::Snow,
                lump: 0.0,
                blown: true,
                bulk: false,
            });
        }

        // Soft cloud of ice dust
        for m in 0..20 {
            let angle = (m as f32 / 20.0) * TAU;
            let speed = 25.0 + (m as f32 * 3.5);
            air.motes.push(Mote {
                position: center,
                velocity: V2::new(angle.cos() * speed, angle.sin() * speed),
                size: 14.0 + (m % 4) as f32 * 3.0,
                alpha: 0.85,
                age: 0.0,
                life: 0.55,
            });
        }
    }

    /// Throws the held snowball in the cursor's movement direction (or an arc across the screen) on left click.
    pub(super) fn throw_held_ball(&mut self, cursor: V2, cursor_vel: V2, screen_width: f32) {
        let Some(ball) = self.held_ball.take() else { return };
        let dir_x = if cursor_vel.x.abs() > 25.0 {
            cursor_vel.x.signum()
        } else if cursor.x < screen_width * 0.5 {
            1.0
        } else {
            -1.0
        };
        let dx = if cursor_vel.length() > 40.0 { cursor_vel.x.clamp(-320.0, 320.0) } else { dir_x * 220.0 };
        let dy = if cursor_vel.length() > 40.0 { cursor_vel.y.clamp(-140.0, 220.0) } else { 75.0 };
        let target = V2::new((ball.position.x + dx).clamp(20.0, (screen_width - 20.0).max(20.0)), (ball.position.y + dy).max(10.0));
        self.snowballs.push(Snowball::new(ball.position, target, None, true, ball.radius));
    }

    /// Throws a snowball coming from the bottom edge of the screen towards target in depth.
    pub fn player_throw(&mut self, cursor: V2, target: V2, screen_width: f32, target_layer: Option<WindowId>, radius: f32) {
        let from_x = (cursor.x * 0.70 + screen_width * 0.15).clamp(20.0, screen_width - 20.0);
        let from_y = -25.0; // Emerges from bottom screen edge
        let from = V2::new(from_x, from_y);
        self.snowballs.push(Snowball::new(from, target, target_layer, true, radius));
    }

    /// Checks if cursor is near actual accumulated snow (snow_depth >= 1.0).
    pub fn is_on_snow_accumulation(&self, cursor: V2, layers: &[SnowLayer], ids: &[WindowId], surfaces: &[WindowSurface]) -> bool {
        Self::surface_under_cursor(cursor, layers, ids, surfaces).is_some()
    }

    /// Checks if cursor is hovering over or above an existing base snowball ready to assemble a snowman.
    pub fn is_near_piled_ball(&self, cursor: V2) -> bool {
        let ball_r = self.held_ball.as_ref().map(|b| b.radius).unwrap_or(20.0);
        self.piled.iter().any(|s| {
            let dx = (cursor.x - s.position.x).abs();
            let dy = cursor.y - s.position.y;
            dx < s.radius * 1.5 && dy >= -s.radius * 0.2 && dy < (s.radius * 2.4 + ball_r * 1.6)
        })
    }

    /// Releasing the left button while rolling stops rolling and attaches the ball to the cursor.
    pub fn handle_left_release(&mut self, cursor: V2) {
        if let Some(mut ball) = self.rolling.take() {
            self.is_rolling = false;
            ball.position = cursor;
            self.held_ball = Some(ball);
        }
    }

    /// Releasing the middle button while rolling stops rolling and attaches the ball to the cursor.
    pub fn handle_middle_release(&mut self, cursor: V2) {
        if let Some(mut ball) = self.rolling.take() {
            self.is_rolling = false;
            ball.position = cursor;
            self.held_ball = Some(ball);
        }
    }

    /// Looks up the actual snowpile surface Y coordinate beneath `x` on the given window or ground.
    fn snowpile_surface_y(layers: &[SnowLayer], ids: &[WindowId], surfaces: &[WindowSurface], bound_window: Option<WindowId>, x: f32) -> f32 {
        match bound_window {
            Some(win_id) => {
                if let Some(li) = ids.iter().position(|&id| id == win_id) {
                    if let Some(layer) = layers.get(li) {
                        return layer.surface(layer.clamped_index(x));
                    }
                }
                surfaces.iter().find(|s| s.id == win_id).map(|s| s.frame.max_y()).unwrap_or(0.0)
            }
            None => layers.first().map(|g| g.surface(g.clamped_index(x))).unwrap_or(0.0),
        }
    }

    /// Places a dragged/held snowball down on the snowpile:
    /// - If placed atop an existing base snowball, check ratio constraint (0.40 <= head / base <= 0.90):
    ///   - If valid: assemble snowman nestled into the snowpile!
    ///   - If invalid: head snowball slides down the side of the base ball to the snowpile!
    /// - If placed on empty snowpile or window dock: places as a base sphere nestled into the snow.
    pub(super) fn place_held_ball(
        &mut self,
        cursor: V2,
        layers: &[SnowLayer],
        ids: &[WindowId],
        surfaces: &[WindowSurface],
        screen_width: f32,
        screen_height: f32,
        air: &mut Air,
    ) -> bool {
        let Some(ball) = self.held_ball.take() else {
            return false;
        };

        // Check if cursor is placing this snowball atop an existing placed sphere
        let target_base_idx = self.piled.iter().position(|s| {
            let dx = (cursor.x - s.position.x).abs();
            let dy = cursor.y - s.position.y;
            dx < s.radius * 1.5 && dy >= -s.radius * 0.2 && dy < (s.radius * 2.4 + ball.radius * 1.6)
        });

        if let Some(base_idx) = target_base_idx {
            let base_sphere = self.piled[base_idx];
            let ratio = ball.radius / base_sphere.radius.max(1.0);
            let snow_y = Self::snowpile_surface_y(layers, ids, surfaces, base_sphere.bound_window, base_sphere.position.x);

            // Ratio constraint (0.40 <= R_head / R_base <= 0.90)
            if ratio >= 0.40 && ratio <= 0.90 {
                // Valid ratio: build snowman nestled into the snowpile (flush on window top edge if on a window)
                self.piled.remove(base_idx);
                let on_window = base_sphere.bound_window.is_some();
                let seat_y = if on_window { snow_y } else { (snow_y - base_sphere.radius * 0.14).max(0.0) };
                let snowman_pos = V2::new(base_sphere.position.x, seat_y);
                let bound_window = base_sphere.bound_window.and_then(|win_id| {
                    surfaces
                        .iter()
                        .find(|s| s.id == win_id)
                        .map(|surf| (win_id, V2::new(snowman_pos.x - surf.frame.x, (seat_y - surf.frame.max_y()).max(0.0))))
                });

                self.rng_seed = (self.rng_seed * 17.3 + 0.19).fract();

                let mut sm = Snowman::new(
                    snowman_pos,
                    bound_window,
                    base_sphere.radius,
                    base_sphere.radius * 0.75,
                    ball.radius,
                    screen_width,
                    screen_height,
                    self.rng_seed,
                );
                if self.is_halloween {
                    sm.hat_style = 6;
                }
                sm.action = SnowmanAction::Idle { next_throw: 3.0 + self.rng_seed * 2.5 };
                sm.wobble = 0.0;
                self.snowmen.push(sm);

                // Gentle puff of tiny snow crumbs at neck seam
                let snap_y = seat_y + base_sphere.radius * 1.5;
                for k in 0..6 {
                    let angle = (k as f32 / 6.0) * TAU;
                    let speed = 9.0;
                    air.grains.push(Grain {
                        position: V2::new(snowman_pos.x, snap_y),
                        velocity: V2::new(angle.cos() * speed, angle.sin() * speed + 3.0),
                        area: 0.5,
                        size: 2.0,
                        seed: (k as f32 * 0.14).fract(),
                        kind: Mode::Snow,
                        lump: 0.1,
                        blown: true,
                        bulk: false,
                    });
                }
                true
            } else {
                // Invalid ratio: snowball slides down the side of the base sphere onto the snowpile!
                let slide_dir = if cursor.x >= base_sphere.position.x { 1.0 } else { -1.0 };

                for k in 0..12 {
                    let t = k as f32 / 11.0;
                    let angle = (1.0 - t) * (std::f32::consts::PI * 0.5);
                    let crumb_x = base_sphere.position.x + slide_dir * (base_sphere.radius * (1.0 - angle.sin()) + ball.radius * 0.4);
                    let crumb_y = snow_y + base_sphere.radius * (angle.sin() + 0.5) * (1.0 - t * 0.55);
                    air.grains.push(Grain {
                        position: V2::new(crumb_x, crumb_y),
                        velocity: V2::new(slide_dir * (18.0 + t * 24.0), -12.0 - t * 18.0),
                        area: 0.45,
                        size: 2.2,
                        seed: (k as f32 * 0.17).fract(),
                        kind: Mode::Snow,
                        lump: 0.1,
                        blown: true,
                        bulk: false,
                    });
                }

                let land_x = (base_sphere.position.x + slide_dir * (base_sphere.radius + ball.radius + 12.0))
                    .clamp(ball.radius * 1.2, screen_width - ball.radius * 1.2);
                let land_snow_y = Self::snowpile_surface_y(layers, ids, surfaces, base_sphere.bound_window, land_x);
                let sink_offset = ball.radius * 0.45;
                let land_pos = V2::new(land_x, land_snow_y + sink_offset);

                self.piled.push(PiledSphere { position: land_pos, radius: ball.radius, bound_window: base_sphere.bound_window });

                for k in 0..5 {
                    air.grains.push(Grain {
                        position: land_pos,
                        velocity: V2::new(slide_dir * 8.0 + (k as f32 - 2.0) * 6.0, 8.0),
                        area: 0.4,
                        size: 2.0,
                        seed: (k as f32 * 0.2).fract(),
                        kind: Mode::Snow,
                        lump: 0.1,
                        blown: true,
                        bulk: false,
                    });
                }
                true
            }
        } else {
            // Place as base sphere nestled into the snowpile
            let sink_offset = ball.radius * 0.28;
            let mut place_pos = cursor;
            let mut bound_win = None;
            for surf in surfaces {
                if cursor.x >= surf.frame.min_x() && cursor.x <= surf.frame.max_x() && (cursor.y - surf.frame.max_y()).abs() < 100.0 {
                    let half_b = ball.radius.min(surf.frame.width * 0.45);
                    let ox = (cursor.x - surf.frame.x).clamp(half_b, (surf.frame.width - half_b).max(half_b));
                    let wx = surf.frame.x + ox;
                    let snow_y = Self::snowpile_surface_y(layers, ids, surfaces, Some(surf.id), wx);
                    place_pos = V2::new(wx, snow_y + sink_offset);
                    bound_win = Some(surf.id);
                    break;
                }
            }
            if bound_win.is_none() {
                let snow_y = Self::snowpile_surface_y(layers, ids, surfaces, None, cursor.x);
                place_pos = V2::new(cursor.x, snow_y + sink_offset);
            }

            self.piled.push(PiledSphere { position: place_pos, radius: ball.radius, bound_window: bound_win });

            for k in 0..6 {
                air.grains.push(Grain {
                    position: place_pos - V2::new(0.0, sink_offset * 0.6),
                    velocity: V2::new((k as f32 - 2.5) * 6.0, 6.0),
                    area: 0.5,
                    size: 2.2,
                    seed: k as f32 * 0.1,
                    kind: Mode::Snow,
                    lump: 0.15,
                    blown: true,
                    bulk: false,
                });
            }
            true
        }
    }

    /// Places a carved pumpkin head directly onto a nearby base snowball in Halloween mode.
    #[allow(clippy::too_many_arguments)]
    pub(super) fn place_pumpkin_on_base(
        &mut self,
        cursor: V2,
        layers: &[SnowLayer],
        ids: &[WindowId],
        surfaces: &[WindowSurface],
        screen_width: f32,
        screen_height: f32,
        air: &mut Air,
    ) -> bool {
        let Some(base_idx) = self.piled.iter().position(|s| {
            let dx = (cursor.x - s.position.x).abs();
            let dy = cursor.y - s.position.y;
            dx < s.radius * 2.2 && dy >= -s.radius * 1.2 && dy < s.radius * 3.5
        }) else {
            return false;
        };
        let base_sphere = self.piled[base_idx];
        let head_r = (base_sphere.radius * 0.72).clamp(10.0, 16.0);
        self.held_ball =
            Some(RollingBall { position: cursor, radius: head_r, max_radius: head_r, stage: 1, spin: 0.0, bound_window: base_sphere.bound_window });
        self.place_held_ball(base_sphere.position + V2::new(0.0, base_sphere.radius), layers, ids, surfaces, screen_width, screen_height, air)
    }

    /// Cycles snowman accessories (hat, scarf, or twig/broom) when clicked with modifiers or middle-click.
    pub(super) fn cycle_accessory(
        &mut self,
        cursor: V2,
        surfaces: &[WindowSurface],
        screen_width: f32,
        screen_height: f32,
        part: usize, // 0 = hat, 1 = scarf, 2 = twigs/broom, 3 = all/contextual
        air: &mut Air,
    ) -> bool {
        for sm in &mut self.snowmen {
            let base_pos = sm.base_position(surfaces, screen_width, screen_height);
            let c_base = base_pos + V2::new(0.0, sm.base_radius * 0.5);
            let c_head = base_pos + V2::new(0.0, sm.base_radius * 1.5 + sm.head_radius * 0.78);
            let dist_head = (cursor - c_head).length();
            let dist_base = (cursor - c_base).length();

            if dist_head <= sm.head_radius * 1.5 || dist_base <= sm.base_radius * 1.5 {
                let target_part = if part < 3 {
                    part
                } else if cursor.y > c_head.y + sm.head_radius * 0.2 {
                    0 // Hat
                } else if cursor.y > c_base.y + sm.base_radius * 0.65 {
                    1 // Scarf
                } else {
                    2 // Twigs / Broom
                };

                match target_part {
                    0 => {
                        let max_hat = if self.is_halloween { 7 } else { 6 };
                        sm.hat_style = (sm.hat_style + 1) % max_hat;
                    }
                    1 => sm.scarf_style = (sm.scarf_style + 1) % 6,
                    _ => sm.twig_style = (sm.twig_style + 1) % 5,
                }
                sm.wobble = 0.9;

                // Cheerful sparkle motes
                for k in 0..10 {
                    let angle = (k as f32 / 10.0) * TAU;
                    air.motes.push(Mote {
                        position: c_head + V2::new(0.0, sm.head_radius * 0.5),
                        velocity: V2::new(angle.cos() * 24.0, angle.sin() * 24.0 + 8.0),
                        size: 11.0,
                        alpha: 0.9,
                        age: 0.0,
                        life: 0.50,
                    });
                }
                return true;
            }
        }
        false
    }

    /// Interactive click on a snowman (without holding a snowball or modifier keys):
    /// Snowman hops with a delighted wobble, waves both arms cheerfully, faces the cursor,
    /// and shakes off a dusting of glistening snow motes!
    pub(super) fn handle_click(&mut self, _cursor: V2, _surfaces: &[WindowSurface], _screen_width: f32, _screen_height: f32, _air: &mut Air) -> bool {
        false
    }

    /// Right-click action:
    /// 1. If clicking a Snowman's snowball:
    ///    - Click head: Head breaks into accessories/crumbs, lower snowball stays on ground as a placed sphere!
    ///    - Click base: Base breaks into twig arms/buttons, head snowball drops to ground as a placed sphere!
    /// 2. If clicking an existing placed sphere: Destroys it into snow crumbs/motes!
    pub(super) fn handle_right_click(&mut self, cursor: V2, surfaces: &[WindowSurface], screen_width: f32, screen_height: f32, air: &mut Air) {
        if let Some(ball) = self.held_ball.take() {
            for k in 0..10 {
                let angle = (k as f32 / 10.0) * TAU;
                air.grains.push(Grain {
                    position: ball.position,
                    velocity: V2::new(angle.cos() * 20.0, angle.sin() * 20.0 + 8.0),
                    area: 0.6,
                    size: 2.4,
                    seed: (k as f32 * 0.17).fract(),
                    kind: Mode::Snow,
                    lump: 0.15,
                    blown: true,
                    bulk: false,
                });
            }
            return;
        }

        // Check if right-clicking on any Snowman's upper or lower snowball
        let mut hit_snowman = None;
        for (idx, sm) in self.snowmen.iter().enumerate() {
            let base_pos = sm.base_position(surfaces, screen_width, screen_height);
            let c_base = base_pos + V2::new(0.0, sm.base_radius * 0.5);
            let c_head = base_pos + V2::new(0.0, sm.base_radius * 1.5 + sm.head_radius * 0.78);

            let d_base = (cursor - c_base).length();
            let d_head = (cursor - c_head).length();

            let norm_base = d_base / sm.base_radius.max(1.0);
            let norm_head = d_head / sm.head_radius.max(1.0);

            if norm_head <= 1.25 || norm_base <= 1.25 {
                let hit_head = norm_head < norm_base;
                hit_snowman = Some((idx, hit_head, c_head, c_base, base_pos));
                break;
            }
        }

        if let Some((idx, hit_head, c_head, c_base, base_pos)) = hit_snowman {
            let sm = self.snowmen.remove(idx);
            let bound_win = sm.bound_window.map(|(w, _)| w);

            if hit_head {
                // Upper snowball (head) breaks!
                // Scatter carrot nose
                air.grains.push(Grain {
                    position: c_head + V2::new(sm.facing * 5.0, 0.0),
                    velocity: V2::new(sm.facing * 35.0, 30.0),
                    area: 1.2,
                    size: 4.2,
                    seed: 0.33,
                    kind: Mode::Snow,
                    lump: 0.1,
                    blown: true,
                    bulk: true,
                });
                // Scatter coal eyes
                for side in &[-1.0f32, 1.0f32] {
                    air.grains.push(Grain {
                        position: c_head + V2::new(side * 4.0, 4.0),
                        velocity: V2::new(side * 18.0, 22.0),
                        area: 0.6,
                        size: 2.2,
                        seed: 0.05,
                        kind: Mode::Snow,
                        lump: 0.0,
                        blown: true,
                        bulk: false,
                    });
                }
                // Snow crumbs & motes burst
                for k in 0..16 {
                    let angle = (k as f32 / 16.0) * TAU;
                    let spd = 20.0 + ((k * 11) as f32 % 40.0);
                    air.grains.push(Grain {
                        position: c_head,
                        velocity: V2::new(angle.cos() * spd, angle.sin() * spd + 15.0),
                        area: 0.8,
                        size: 2.8,
                        seed: (k as f32 * 0.19).fract(),
                        kind: Mode::Snow,
                        lump: 0.2,
                        blown: true,
                        bulk: false,
                    });
                }
                for m in 0..8 {
                    let angle = (m as f32 / 8.0) * TAU;
                    air.motes.push(Mote {
                        position: c_head,
                        velocity: V2::new(angle.cos() * 15.0, angle.sin() * 15.0),
                        size: 12.0,
                        alpha: 0.75,
                        age: 0.0,
                        life: 0.5,
                    });
                }

                // Lower snowball remains placed at base position!
                self.piled.push(PiledSphere { position: c_base, radius: sm.base_radius, bound_window: bound_win });
            } else {
                // Lower snowball (base) breaks!
                // Scatter twig arms
                for side in &[-1.0f32, 1.0f32] {
                    air.grains.push(Grain {
                        position: c_base + V2::new(side * sm.base_radius * 0.5, sm.base_radius * 0.2),
                        velocity: V2::new(side * 45.0, 28.0),
                        area: 1.6,
                        size: 5.0,
                        seed: 0.88,
                        kind: Mode::Snow,
                        lump: 0.7,
                        blown: true,
                        bulk: true,
                    });
                }
                // Scatter coal buttons
                for k in 0..3 {
                    air.grains.push(Grain {
                        position: c_base + V2::new(0.0, (k as f32 - 1.0) * 6.0),
                        velocity: V2::new((k as f32 - 1.0) * 15.0, 18.0),
                        area: 0.6,
                        size: 2.5,
                        seed: 0.05,
                        kind: Mode::Snow,
                        lump: 0.0,
                        blown: true,
                        bulk: false,
                    });
                }
                // Base snow burst
                for k in 0..20 {
                    let angle = (k as f32 / 20.0) * TAU;
                    let spd = 25.0 + ((k * 13) as f32 % 50.0);
                    air.grains.push(Grain {
                        position: c_base,
                        velocity: V2::new(angle.cos() * spd, angle.sin() * spd + 18.0),
                        area: 0.9,
                        size: 3.2,
                        seed: (k as f32 * 0.17).fract(),
                        kind: Mode::Snow,
                        lump: 0.3,
                        blown: true,
                        bulk: false,
                    });
                }
                for m in 0..10 {
                    let angle = (m as f32 / 10.0) * TAU;
                    air.motes.push(Mote {
                        position: c_base,
                        velocity: V2::new(angle.cos() * 18.0, angle.sin() * 18.0),
                        size: 14.0,
                        alpha: 0.8,
                        age: 0.0,
                        life: 0.5,
                    });
                }

                // Upper snowball drops down to the surface ledge to become a PiledSphere!
                let surface_y = base_pos.y;
                let new_head_pos = V2::new(base_pos.x, surface_y + sm.head_radius * 0.5);
                self.piled.push(PiledSphere { position: new_head_pos, radius: sm.head_radius, bound_window: bound_win });
                // Small drop settle puff
                for k in 0..5 {
                    air.grains.push(Grain {
                        position: new_head_pos,
                        velocity: V2::new((k as f32 - 2.0) * 7.0, 8.0),
                        area: 0.4,
                        size: 2.0,
                        seed: (k as f32 * 0.22).fract(),
                        kind: Mode::Snow,
                        lump: 0.1,
                        blown: true,
                        bulk: false,
                    });
                }
            }
            return;
        }

        // 3. Check if right-clicking on an existing PiledSphere: destroy it!
        let mut hit_sphere = None;
        for (idx, sphere) in self.piled.iter().enumerate() {
            let dist = (cursor - sphere.position).length();
            if dist <= sphere.radius * 1.25 {
                hit_sphere = Some(idx);
                break;
            }
        }

        if let Some(idx) = hit_sphere {
            let sphere = self.piled.remove(idx);
            for k in 0..16 {
                let angle = (k as f32 / 16.0) * TAU;
                let spd = 20.0 + ((k * 9) as f32 % 35.0);
                air.grains.push(Grain {
                    position: sphere.position,
                    velocity: V2::new(angle.cos() * spd, angle.sin() * spd + 12.0),
                    area: 0.8,
                    size: 2.8,
                    seed: (k as f32 * 0.15).fract(),
                    kind: Mode::Snow,
                    lump: 0.2,
                    blown: true,
                    bulk: false,
                });
            }
            for m in 0..8 {
                let angle = (m as f32 / 8.0) * TAU;
                air.motes.push(Mote {
                    position: sphere.position,
                    velocity: V2::new(angle.cos() * 14.0, angle.sin() * 14.0),
                    size: 12.0,
                    alpha: 0.75,
                    age: 0.0,
                    life: 0.5,
                });
            }
            return;
        }
    }

    /// Moves the dragged snowman or held snowball with the cursor.
    pub fn drag_to(&mut self, cursor: V2, screen_width: f32, screen_height: f32) {
        if let Some(ref mut ball) = self.held_ball {
            ball.position = cursor;
        }

        if let Some(idx) = self.dragging_index {
            if let Some(sm) = self.snowmen.get_mut(idx) {
                // Strict clamping during drag so snowman CANNOT go outside the screen!
                let margin_x = sm.size * 0.68;
                let cx = cursor.x.clamp(margin_x, (screen_width - margin_x).max(margin_x));
                let min_cy = sm.size * 0.68;
                let max_cy = (screen_height - sm.size * 0.68).max(min_cy);
                let cy = cursor.y.clamp(min_cy, max_cy);
                sm.drag_pos = Some(V2::new(cx, cy));
                sm.wobble = 0.5;
            }
        }
    }

    /// Drops the dragged snowman strictly within screen bounds and ledge bounds.
    pub fn end_drag_right(&mut self, surfaces: &[WindowSurface], screen_width: f32, screen_height: f32) {
        if let Some(idx) = self.dragging_index.take() {
            if let Some(sm) = self.snowmen.get_mut(idx) {
                if let Some(drag_pos) = sm.drag_pos.take() {
                    let margin_x = sm.size * 0.68;
                    let cx = drag_pos.x.clamp(margin_x, (screen_width - margin_x).max(margin_x));
                    let max_y = (screen_height - sm.size * 1.15).max(0.0);
                    let cy = (drag_pos.y - sm.size * 0.320).clamp(0.0, max_y);
                    let base_pos = V2::new(cx, cy);
                    sm.position = base_pos;

                    // Snowman can ONLY be on window docks or taskbar place:
                    let mut placed_on_window = false;
                    for surf in surfaces {
                        if drag_pos.x >= surf.frame.min_x() && drag_pos.x <= surf.frame.max_x() && (drag_pos.y - surf.frame.max_y()).abs() < 100.0 {
                            let half_b = sm.base_radius.min(surf.frame.width * 0.45);
                            let min_ox = half_b;
                            let max_ox = (surf.frame.width - half_b).max(min_ox);
                            let ox = (cx - surf.frame.x).clamp(min_ox, max_ox);
                            sm.bound_window = Some((surf.id, V2::new(ox, 0.0)));
                            sm.position = V2::new(surf.frame.x + ox, surf.frame.max_y());
                            sm.falling_vel = None;
                            placed_on_window = true;
                            break;
                        }
                    }

                    if !placed_on_window {
                        // Taskbar place only!
                        sm.bound_window = None;
                        sm.position = V2::new(cx, 0.0);
                        sm.falling_vel = None;
                    }

                    sm.action = SnowmanAction::Idle { next_throw: 2.0 };
                    sm.wobble = 1.2;
                }
            }
        }
    }

    /// Finds a snow surface near the cursor (ground drift or window top ledge)
    /// ONLY if real accumulated snow exists (snow_depth >= 3.0).
    fn surface_under_cursor(cursor: V2, layers: &[SnowLayer], ids: &[WindowId], surfaces: &[WindowSurface]) -> Option<(Option<WindowId>, f32)> {
        // 1. Check window top ledges
        for surf in surfaces {
            if surf.frame.width >= 120.0 && cursor.x >= surf.frame.min_x() + 8.0 && cursor.x <= surf.frame.max_x() - 8.0 {
                let mut ledge_y = surf.frame.max_y();
                let mut snow_depth = 0.0;
                if let Some(li) = ids.iter().position(|&id| id == surf.id) {
                    if let Some(layer) = layers.get(li) {
                        let col = layer.clamped_index(cursor.x);
                        ledge_y = layer.surface(col);
                        snow_depth = layer.heights.get(col).copied().unwrap_or(0.0);
                    }
                }
                if snow_depth >= 0.3 && ((cursor.y - ledge_y).abs() < 55.0 || (cursor.y < ledge_y + 35.0 && cursor.y > ledge_y - 25.0)) {
                    return Some((Some(surf.id), ledge_y));
                }
            }
        }

        // 2. Check desktop ground drift
        if let Some(ground) = layers.first() {
            let col = ground.clamped_index(cursor.x);
            let surf_y = ground.surface(col);
            let snow_depth = ground.heights.get(col).copied().unwrap_or(0.0);
            if snow_depth >= 0.3 && ((cursor.y - surf_y).abs() < 55.0 || (cursor.y < surf_y + 35.0 && cursor.y > surf_y - 25.0)) {
                return Some((None, surf_y));
            }
        }

        None
    }

    /// Steps the multi-snowman AI, building interactions, snowballs, and splats.
    pub(super) fn step(
        &mut self,
        dt: f32,
        clock: f32,
        width: f32,
        height: f32,
        layers: &mut [SnowLayer],
        ids: &[WindowId],
        surfaces: &[WindowSurface],
        cursor: V2,
        air: &mut Air,
        temperature: f32,
    ) {
        if !self.enabled {
            self.snowballs.clear();
            self.splats.clear();
            return;
        }

        // Temperature change reactions:
        let temp_diff = (temperature - self.prev_temperature).abs();
        if temp_diff > 0.5 {
            if temperature > 0.0 && self.prev_temperature <= 0.0 {
                // Warming up! Snowmen wobble in surprise and sweat water drops
                for sm in &mut self.snowmen {
                    sm.wobble = 1.0;
                    let c = sm.center_position(surfaces, width, height);
                    for _m in 0..6 {
                        air.motes.push(Mote {
                            position: c + V2::new(air.random.range(-sm.head_radius * 0.4, sm.head_radius * 0.4), air.random.range(-5.0, 5.0)),
                            velocity: V2::new(air.random.range(-6.0, 6.0), air.random.range(-20.0, -50.0)),
                            size: 4.0,
                            alpha: 0.85,
                            age: 0.0,
                            life: 0.6,
                        });
                    }
                }
            } else if temperature <= 0.0 && self.prev_temperature > 0.0 {
                // Freezing cold! Chill frost shimmer motes
                for sm in &mut self.snowmen {
                    sm.wobble = 0.5;
                    let c = sm.center_position(surfaces, width, height);
                    for m in 0..8 {
                        let angle = (m as f32 / 8.0) * TAU;
                        air.motes.push(Mote {
                            position: c,
                            velocity: V2::new(angle.cos() * 16.0, angle.sin() * 16.0),
                            size: 11.0,
                            alpha: 0.8,
                            age: 0.0,
                            life: 0.5,
                        });
                    }
                }
            }
            self.prev_temperature = temperature;
        }

        // 0. Snowball rolling:
        let prev = self.prev_cursor.unwrap_or(cursor);
        let move_vec = cursor - prev;
        let motion = move_vec.length();
        self.prev_cursor = Some(cursor);

        // Update held ball position with cursor
        if let Some(ref mut held) = self.held_ball {
            held.position = cursor;
        }

        // Middle button rolling for standard large snowballs (for building snowmen)
        if self.dragging_index.is_none() && self.held_ball.is_none() && self.snowmen.len() < 6 {
            if self.mbutton_down {
                let surf_contact = Self::surface_under_cursor(cursor, layers, ids, surfaces);

                if let Some((bound_win, snow_y)) = surf_contact {
                    // In Halloween mode, only the lower base snowball is rolled; the top is a carved pumpkin.
                    if self.is_halloween && !self.piled.is_empty() && self.rolling.is_none() {
                        // Do not roll a second snow head in Halloween mode.
                    } else if self.rolling.is_some() || (motion > 0.8 && motion < 90.0) {
                        if self.rolling.is_none() {
                            let stage = if self.piled.is_empty() { 0 } else { 1 };
                            let max_radius = match stage {
                                0 => 22.0,
                                _ => 16.0,
                            };
                            let init_radius = match stage {
                                0 => 14.0,
                                _ => 10.0,
                            };
                            self.rolling = Some(RollingBall {
                                position: V2::new(cursor.x, snow_y + init_radius),
                                radius: init_radius,
                                max_radius,
                                stage,
                                spin: 0.0,
                                bound_window: bound_win,
                            });
                            self.is_rolling = true;
                        } else if let Some(ref mut ball) = self.rolling {
                            ball.position.x = cursor.x;
                            ball.position.y = snow_y + ball.radius * 0.75;
                            ball.bound_window = bound_win;
                            ball.radius = (ball.radius + motion.min(90.0) * 0.06).min(ball.max_radius);
                            ball.spin += (move_vec.x / ball.radius.max(1.0)) * 1.4;

                            // Emit tiny glistening snow crumbs
                            if (clock * 25.0) as u32 % 3 == 0 {
                                air.grains.push(Grain {
                                    position: ball.position - V2::new(0.0, ball.radius * 0.4),
                                    velocity: V2::new(-move_vec.x * 0.12, 4.0 + (clock * 7.0).sin().abs() * 6.0),
                                    area: 0.4,
                                    size: 2.0 + (clock * 11.0).sin().abs() * 1.0,
                                    seed: (clock * 13.7).fract(),
                                    kind: Mode::Snow,
                                    lump: 0.15,
                                    blown: true,
                                    bulk: false,
                                });
                            }
                        }
                    }
                }
            }
        }

        // Detach/burst piled snowballs whose window closed or minimized so they don't float in mid-air.
        let mut p = self.piled.len();
        while p > 0 {
            p -= 1;
            if let Some(win_id) = self.piled[p].bound_window
                && surfaces.iter().all(|s| s.id != win_id)
            {
                let sphere = self.piled.swap_remove(p);
                for k in 0..10 {
                    let angle = (k as f32 / 10.0) * TAU;
                    air.grains.push(Grain {
                        position: sphere.position,
                        velocity: V2::new(angle.cos() * 18.0, angle.sin() * 18.0),
                        area: 0.6,
                        size: 2.5,
                        seed: (k as f32 * 0.17).fract(),
                        kind: Mode::Snow,
                        lump: 0.2,
                        blown: true,
                        bulk: false,
                    });
                }
            }
        }

        // Keep snowmen naturally seated in the snowpile beneath them
        for sm in &mut self.snowmen {
            if sm.drag_pos.is_none() && sm.falling_vel.is_none() {
                let win_id = sm.bound_window.map(|(id, _)| id);
                let x = sm.base_position(surfaces, width, height).x;
                let snow_y = Self::snowpile_surface_y(layers, ids, surfaces, win_id, x);
                let melt_sink = if temperature > 0.0 {
                    (1.0 - (sm.base_radius / sm.initial_base_radius.max(1.0)).clamp(0.0, 1.0)) * sm.base_radius * 0.35
                } else {
                    0.0
                };
                let target_y = (snow_y - sm.base_radius * 0.22 - melt_sink).max(0.0);
                if let Some((id, ref mut offset)) = sm.bound_window {
                    if let Some(surf) = surfaces.iter().find(|s| s.id == id) {
                        offset.y = (target_y - surf.frame.max_y()).max(-sm.base_radius * 0.30);
                    }
                } else {
                    sm.position.y += (target_y - sm.position.y) * (dt * 4.0).min(1.0);
                }
            }
        }

        // 1. Temperature-regulated snowman melting & mixing back into the snowpile
        if temperature > 0.0 {
            let melt_rate = (temperature / 10.0).clamp(0.05, 1.2) * dt;
            let mut melted_snowmen = Vec::new();
            for (idx, sm) in self.snowmen.iter_mut().enumerate() {
                let prev_r = sm.base_radius;
                sm.base_radius = (sm.base_radius - melt_rate * 0.45).max(0.0);
                sm.head_radius = (sm.head_radius - melt_rate * 0.40).max(0.0);
                sm.size = (1.5 * sm.base_radius + 1.78 * sm.head_radius) * 1.40;
                sm.wobble = (sm.wobble + dt * 0.2).min(0.8);

                // Mix melted snow volume back into the snowpile underneath the snowman
                let dr = (prev_r - sm.base_radius).max(0.0);
                if dr > 0.0 {
                    let base = sm.base_position(surfaces, width, height);
                    let li = sm.bound_window.and_then(|(id, _)| ids.iter().position(|&wid| wid == id)).unwrap_or(0);
                    if let Some(layer) = layers.get_mut(li) {
                        let spread_x = base.x + air.random.range(-sm.base_radius * 0.7, sm.base_radius * 0.7);
                        layer.deposit(dr * 3.5, spread_x, true, super::Blend::SNOW);
                        air.heights_changed = true;
                    }
                }

                // Water dripping animation while melting
                if air.random.next() < (melt_rate * 2.5).min(1.0) {
                    let c = sm.center_position(surfaces, width, height);
                    let drip_x = c.x + air.random.range(-sm.head_radius * 0.6, sm.head_radius * 0.6);
                    let drip_y = c.y - sm.head_radius * 0.4;
                    air.motes.push(Mote {
                        position: V2::new(drip_x, drip_y),
                        velocity: V2::new(air.random.range(-4.0, 4.0), air.random.range(-30.0, -80.0)),
                        size: 3.5,
                        alpha: 0.85,
                        age: 0.0,
                        life: 0.6,
                    });
                }

                if sm.base_radius < 6.0 || sm.head_radius < 4.0 {
                    melted_snowmen.push(idx);
                }
            }

            for idx in melted_snowmen.into_iter().rev() {
                let sm = self.snowmen.remove(idx);
                let base = sm.base_position(surfaces, width, height);
                let li = sm.bound_window.and_then(|(id, _)| ids.iter().position(|&wid| wid == id)).unwrap_or(0);
                if let Some(layer) = layers.get_mut(li) {
                    for s in -3..=3 {
                        layer.deposit(2.5, base.x + s as f32 * 4.0, true, super::Blend::SNOW);
                    }
                    air.heights_changed = true;
                }
            }
        }

        // Snowmen aging
        for snowman in &mut self.snowmen {
            snowman.age += dt;
        }

        // Snowmen state update & Randomized Throwing!
        let num_snowmen = self.snowmen.len();
        let peer_data: Vec<(V2, V2)> =
            self.snowmen.iter().map(|sm| (sm.base_position(surfaces, width, height), sm.center_position(surfaces, width, height))).collect();

        for sm_idx in 0..num_snowmen {
            let (target, should_throw) = {
                let snowman = &mut self.snowmen[sm_idx];
                snowman.breath = (clock * 1.8 + snowman.seed * 5.0).sin();
                if snowman.wobble > 0.0 {
                    snowman.wobble = (snowman.wobble - dt * 2.2).max(0.0);
                }

                let mut picked_target = V2::ZERO;
                let mut fire = false;

                match snowman.action {
                    SnowmanAction::Dragged => {
                        snowman.wobble = 0.6;
                        snowman.arm_angle = 0.8 + (clock * 14.0).sin() * 0.3;
                    }
                    SnowmanAction::Idle { next_throw } => {
                        let remaining = next_throw - dt;
                        snowman.arm_angle = 0.15 + snowman.breath * 0.08;
                        snowman.holding_ball = false;

                        // Halloween pumpkin snowmen roam around here and there on their snowpile or window ledge.
                        if self.is_halloween && snowman.drag_pos.is_none() && snowman.falling_vel.is_none() {
                            snowman.roam_timer -= dt;
                            if snowman.roam_timer <= 0.0 {
                                let turn_seed = (clock * 13.3 + snowman.seed * 41.7 + sm_idx as f32 * 7.1).sin();
                                if turn_seed > 0.15 {
                                    snowman.roam_dir = -snowman.roam_dir;
                                }
                                snowman.roam_timer = 2.0 + turn_seed.abs() * 3.5;
                            }
                            let hop_wave = (clock * 6.5 + snowman.seed * 11.0).sin().abs();
                            if hop_wave > 0.30 {
                                let step_x = snowman.roam_dir * 32.0 * dt * hop_wave;
                                snowman.facing = snowman.roam_dir;
                                snowman.wobble = snowman.wobble.max(0.22 * hop_wave);
                                if let Some((win_id, ref mut offset)) = snowman.bound_window {
                                    if let Some(surf) = surfaces.iter().find(|s| s.id == win_id) {
                                        let half_b = snowman.base_radius.min(surf.frame.width * 0.45);
                                        let min_ox = half_b;
                                        let max_ox = (surf.frame.width - half_b).max(min_ox);
                                        offset.x += step_x;
                                        if offset.x <= min_ox {
                                            offset.x = min_ox;
                                            snowman.roam_dir = 1.0;
                                        } else if offset.x >= max_ox {
                                            offset.x = max_ox;
                                            snowman.roam_dir = -1.0;
                                        }
                                        snowman.position.x = surf.frame.x + offset.x;
                                    }
                                } else {
                                    let margin_x = snowman.size * 0.68;
                                    let max_x = (width - margin_x).max(margin_x);
                                    snowman.position.x += step_x;
                                    if snowman.position.x <= margin_x {
                                        snowman.position.x = margin_x;
                                        snowman.roam_dir = 1.0;
                                    } else if snowman.position.x >= max_x {
                                        snowman.position.x = max_x;
                                        snowman.roam_dir = -1.0;
                                    }
                                }
                            }
                        }

                        let my_base = snowman.base_position(surfaces, width, height);

                        let mut closest_peer = None;
                        let mut min_peer_dist = 260.0;
                        for (other_idx, &(peer_base, _)) in peer_data.iter().enumerate() {
                            if other_idx != sm_idx {
                                let dist = (peer_base - my_base).length();
                                if dist < min_peer_dist {
                                    min_peer_dist = dist;
                                    closest_peer = Some((peer_base, dist));
                                }
                            }
                        }

                        // Peer Snowman Social Interactions:
                        if let Some((peer_base, dist)) = closest_peer {
                            if dist < 220.0 {
                                let wave_phase = (clock * 2.0 + snowman.seed * 10.0).sin();
                                if wave_phase > 0.0 {
                                    snowman.facing = if peer_base.x < my_base.x { -1.0 } else { 1.0 };
                                    snowman.arm_angle = 0.5 + (clock * 6.0 + snowman.seed * 7.0).sin() * 0.35;
                                }
                            }
                        }

                        if remaining <= 0.0 {
                            let s = (clock * 7.3 + snowman.seed * 31.7 + sm_idx as f32 * 19.1).sin().abs();
                            if num_snowmen > 1 {
                                let peer_idx = (sm_idx + 1 + ((s * 10.0) as usize % (num_snowmen - 1))) % num_snowmen;
                                let chosen_target = peer_data[peer_idx].1;
                                let base = snowman.base_position(surfaces, width, height);
                                snowman.facing = if chosen_target.x < base.x { -1.0 } else { 1.0 };
                                snowman.action = SnowmanAction::Scooping { progress: 0.0, target: chosen_target };
                            } else {
                                snowman.action = SnowmanAction::Idle { next_throw: 3.5 };
                            }
                        } else {
                            snowman.action = SnowmanAction::Idle { next_throw: remaining };
                        }
                    }
                    SnowmanAction::Scooping { ref mut progress, target } => {
                        *progress += dt * 2.4;
                        snowman.arm_angle = -0.6 + (*progress).sin() * 0.4;
                        if *progress >= 1.0 {
                            snowman.holding_ball = true;
                            snowman.action = SnowmanAction::Aiming { progress: 0.0, target };
                        }
                    }
                    SnowmanAction::Aiming { ref mut progress, target } => {
                        *progress += dt * 3.0;
                        snowman.arm_angle = 0.4 + (*progress) * 0.8;
                        if *progress >= 1.0 {
                            snowman.action = SnowmanAction::Throwing { progress: 0.0, target };
                        }
                    }
                    SnowmanAction::Throwing { progress, target } => {
                        let next_progress = progress + dt * 5.0;
                        snowman.arm_angle = 1.2 - next_progress * 1.6;
                        if next_progress >= 0.5 && snowman.holding_ball {
                            snowman.holding_ball = false;
                            picked_target = target;
                            fire = true;
                        }
                        if next_progress >= 1.0 {
                            // In minigame mode, throw faster!
                            let wait = if self.minigame {
                                1.4 + ((clock * 2.3 + snowman.seed * 17.0).sin().abs()) * 1.8
                            } else {
                                2.5 + ((clock * 3.1 + snowman.seed * 23.0).sin().abs()) * 4.5
                            };
                            snowman.action = SnowmanAction::Idle { next_throw: wait };
                        } else {
                            snowman.action = SnowmanAction::Throwing { progress: next_progress, target };
                        }
                    }
                    SnowmanAction::Hit { timer } => {
                        let remaining = timer - dt;
                        snowman.wobble = 1.6;
                        snowman.arm_angle = 0.6 + (clock * 18.0).sin() * 0.4;
                        if remaining <= 0.0 {
                            if num_snowmen > 1 {
                                let peer_idx = (sm_idx + 1) % num_snowmen;
                                let retal_target = peer_data[peer_idx].1;
                                let base = snowman.base_position(surfaces, width, height);
                                snowman.facing = if retal_target.x < base.x { -1.0 } else { 1.0 };
                                snowman.action = SnowmanAction::Scooping { progress: 0.0, target: retal_target };
                            } else {
                                snowman.action = SnowmanAction::Idle { next_throw: 3.0 };
                            }
                        } else {
                            snowman.action = SnowmanAction::Hit { timer: remaining };
                        }
                    }
                    SnowmanAction::Cheering { ref mut timer } => {
                        *timer -= dt;
                        snowman.arm_angle = 0.9 + (clock * 12.0).sin() * 0.4;
                        if *timer <= 0.0 {
                            snowman.action = SnowmanAction::Idle { next_throw: 2.0 };
                        }
                    }
                }
                (picked_target, fire)
            };

            if should_throw {
                let sm = &self.snowmen[sm_idx];
                let hand = sm.hand_position(surfaces, width, height);
                // Requirement 1: Variable size snowballs as per their size, max half of their size!
                let max_r = (sm.head_radius * 0.88).min(sm.size * 0.48);
                let min_r = (sm.head_radius * 0.22).max(4.0);
                let seed_r = (clock * 11.3 + sm.seed * 29.7 + sm_idx as f32 * 17.1).sin().abs();
                let throw_radius = min_r + seed_r * (max_r - min_r);
                self.snowballs.push(Snowball::new(hand, target, None, false, throw_radius));
            }
        }

        // 2. Snowman Window Detachment & Falling Physics:
        // Snowmen can ONLY exist on window docks or taskbar ground (y = 0.0).
        // When a window closes or minimizes, the snowman drops and breaks when landing!
        for sm in &mut self.snowmen {
            if sm.drag_pos.is_none() {
                if let Some((win_id, _)) = sm.bound_window {
                    let win_exists = surfaces.iter().any(|s| s.id == win_id);
                    if !win_exists {
                        sm.bound_window = None;
                        if sm.falling_vel.is_none() {
                            sm.falling_vel = Some(-50.0);
                            sm.wobble = 2.0;
                        }
                    }
                }
            }
        }

        let mut shattered_snowmen = Vec::new();
        for (idx, sm) in self.snowmen.iter_mut().enumerate() {
            if let Some(vy) = sm.falling_vel {
                let new_vy = vy - 750.0 * dt;
                sm.falling_vel = Some(new_vy);
                sm.position.y += new_vy * dt;
                sm.wobble = (sm.wobble + dt * 4.0).min(2.5);

                // Check landing on taskbar or another window dock
                let mut landed = sm.position.y <= 12.0;
                if !landed {
                    for surf in surfaces {
                        if sm.position.x >= surf.frame.min_x() && sm.position.x <= surf.frame.max_x() {
                            if sm.position.y <= surf.frame.max_y() + 5.0 && sm.position.y >= surf.frame.max_y() - 25.0 {
                                landed = true;
                                break;
                            }
                        }
                    }
                }

                if landed {
                    shattered_snowmen.push(idx);
                }
            }
        }

        for idx in shattered_snowmen.into_iter().rev() {
            let sm = self.snowmen.remove(idx);
            let center = sm.center_position(surfaces, width, height);
            Self::explode_snowman(center, sm.size, air, clock);
        }

        // 3. Snowball projectile flight, collision, and hit effects
        let mut i = self.snowballs.len();
        while i > 0 {
            i -= 1;
            let ball = &mut self.snowballs[i];
            ball.age += dt;
            ball.spin += dt * 16.0;

            // Snowballs break upon reaching target
            if ball.progress() >= 1.0 {
                let hit_pos = ball.to;
                let from_player = ball.from_player;
                let target_layer = ball.target_layer;
                let ball_radius = ball.radius;
                self.snowballs.swap_remove(i);

                // Shatter effect: radial burst of crisp snow grains and motes scaling with snowball size!
                let impact = (ball_radius / 10.0).clamp(0.4, 4.0);
                let num_grains = ((14.0 * impact) as usize).clamp(6, 45);
                for k in 0..num_grains {
                    let angle = (k as f32 / num_grains as f32) * TAU + (clock * 5.0).sin();
                    let speed = (25.0 + ((k * 13) as f32 % 55.0)) * impact.sqrt();
                    let vel = V2::new(angle.cos() * speed, angle.sin() * speed + 15.0 * impact);
                    air.grains.push(Grain {
                        position: hit_pos,
                        velocity: vel,
                        area: 0.9 * impact,
                        size: (2.5 * impact.sqrt()).clamp(1.5, 6.5),
                        seed: (k as f32 * 0.17).fract(),
                        kind: Mode::Snow,
                        lump: 0.30,
                        blown: true,
                        bulk: impact > 1.8,
                    });
                }

                // Cloud of soft motes scaling with impact!
                let num_motes = ((8.0 * impact) as usize).clamp(4, 20);
                for m in 0..num_motes {
                    let angle = (m as f32 / num_motes as f32) * TAU;
                    let speed = (15.0 + (m as f32 * 3.0)) * impact.sqrt();
                    air.motes.push(Mote {
                        position: hit_pos,
                        velocity: V2::new(angle.cos() * speed, angle.sin() * speed),
                        size: (12.0 * impact.sqrt()).clamp(8.0, 32.0),
                        alpha: 0.8,
                        age: 0.0,
                        life: 0.55,
                    });
                }

                // Clinging snow splat on target - size scales with snowball radius!
                let seed = (clock * 19.3).fract();
                let local = V2::ZERO;
                let mut splat = SnowSplat::new(hit_pos, target_layer, local, seed);
                splat.size = (ball_radius * 2.5).clamp(16.0, 95.0);
                self.splats.push(splat);

                if !from_player {
                    // Check if hit cursor or dodged in minigame
                    if self.minigame && (hit_pos - cursor).length() < 35.0 {
                        self.streak = 0; // Hit by snowman!
                    } else if self.minigame && (hit_pos - cursor).length() < 120.0 {
                        self.dodges += 1;
                        self.score += 50;
                    }

                    for other_sm in &mut self.snowmen {
                        let center = other_sm.center_position(surfaces, width, height);
                        let dist = (hit_pos - center).length();
                        if dist <= other_sm.hit_radius() * 1.35 {
                            // Direct hit on snowman: wobbles proportionally!
                            other_sm.wobble = (1.5 * impact).clamp(1.2, 3.0);
                            other_sm.action = SnowmanAction::Hit { timer: 1.2 };
                        } else if dist < 180.0 {
                            other_sm.wobble = (0.7 * impact).clamp(0.5, 1.5);
                        } else if matches!(other_sm.action, SnowmanAction::Idle { .. }) {
                            other_sm.action = SnowmanAction::Cheering { timer: 0.9 };
                        }
                    }
                } else {
                    // Player hit snowman!
                    for other_sm in &mut self.snowmen {
                        let center = other_sm.center_position(surfaces, width, height);
                        let dist = (hit_pos - center).length();
                        if dist <= other_sm.hit_radius() * 1.35 {
                            other_sm.wobble = (2.2 * impact).clamp(1.5, 3.8);
                            other_sm.action = SnowmanAction::Hit { timer: 1.5 };
                            self.hits += 1;
                            self.streak += 1;
                            self.score += 100 * self.streak.min(5);

                            // Celebration star motes
                            for c in 0..8 {
                                let angle = (c as f32 / 8.0) * TAU;
                                air.motes.push(Mote {
                                    position: center,
                                    velocity: V2::new(angle.cos() * 28.0, angle.sin() * 28.0 + 10.0),
                                    size: 14.0,
                                    alpha: 0.95,
                                    age: 0.0,
                                    life: 0.65,
                                });
                            }
                        }
                    }
                }
            }
        }

        // 3. Snow splat aging, sagging, and automatic fade away after 10 seconds
        let mut s = self.splats.len();
        while s > 0 {
            s -= 1;
            let splat = &mut self.splats[s];
            splat.age += dt;
            splat.sag += dt * 0.6;

            // Automatically erase mark after 10 seconds (never removed by cursor hover)
            if splat.age >= splat.max_age {
                self.splats.swap_remove(s);
            }
        }
    }

    /// Writes sprites that sit in the snowpile (piled spheres and snowmen) so piles can draw over their bottoms.
    pub fn write_grounded_sprites(&self, surfaces: &[WindowSurface], screen_width: f32, screen_height: f32, buffer: &mut [Sprite]) -> usize {
        if !self.enabled {
            return 0;
        }

        let surface_map: HashMap<WindowId, &WindowSurface> = surfaces.iter().map(|s| (s.id, s)).collect();
        let mut sprites = Vec::new();

        // 1. Piled snowballs (ghost[0] = -4.0)
        for sphere in &self.piled {
            let mut covered = false;
            if let Some(win_id) = sphere.bound_window {
                if let Some(surf) = surface_map.get(&win_id) {
                    if surf.cover.iter().any(|c| c.contains(sphere.position)) {
                        covered = true;
                    }
                }
            }
            if !covered {
                sprites.push(Sprite {
                    position: sphere.position,
                    size: sphere.radius * 2.0,
                    alpha: 1.0,
                    soft: 0.12,
                    tint: [1.0, 1.0, 1.0],
                    ghost: [-4.0, 0.0, 1.0, 0.0],
                    ..Sprite::default()
                });
            }
        }

        // 2. Living Snowmen sprites (ghost[0] = -1.0)
        for sm in &self.snowmen {
            let base = sm.base_position(surfaces, screen_width, screen_height);
            let center = base + V2::new(0.0, sm.size * 0.320);

            let mut covered = false;
            if let Some((win_id, _)) = sm.bound_window {
                if sm.drag_pos.is_none() && sm.falling_vel.is_none() {
                    if let Some(surf) = surface_map.get(&win_id) {
                        if surf.cover.iter().any(|c| c.contains(center)) {
                            covered = true;
                        }
                    }
                }
            }

            if !covered {
                let r_base = sm.base_radius / sm.size;
                let r_head = sm.head_radius / sm.size;

                sprites.push(Sprite {
                    position: center,
                    size: sm.size,
                    alpha: 1.0,
                    soft: 1.0,
                    tint: [1.0, 1.0, 1.0],
                    lump: if sm.bound_window.is_some() { 1.0 } else { 0.0 },
                    ghost: [-1.0, sm.facing, sm.wobble, sm.scarf_style as f32],
                    pose: [sm.arm_angle, sm.twig_style as f32, sm.breath, sm.hat_style as f32],
                    mood: [r_base, r_head],
                    ..Sprite::default()
                });
            }
        }

        let count = sprites.len().min(buffer.len());
        buffer[..count].copy_from_slice(&sprites[..count]);
        count
    }

    /// Writes airborne/foreground sprites (rolling/held snowball, flying snowballs, and splats).
    pub fn write_sprites(&self, surfaces: &[WindowSurface], _screen_width: f32, _screen_height: f32, buffer: &mut [Sprite]) -> usize {
        if !self.enabled {
            return 0;
        }

        let surface_map: HashMap<WindowId, &WindowSurface> = surfaces.iter().map(|s| (s.id, s)).collect();
        let mut sprites = Vec::new();

        // Currently rolling or held snowball (ghost[0] = -4.0)
        if let Some(ref ball) = self.held_ball.as_ref().or(self.rolling.as_ref()) {
            sprites.push(Sprite {
                position: ball.position,
                size: ball.radius * 2.0,
                alpha: 1.0,
                soft: 0.12,
                tint: [1.0, 1.0, 1.0],
                ghost: [-4.0, ball.spin, 0.0, 0.0],
                ..Sprite::default()
            });
        }

        // 4. Flying snowballs (ghost[0] = -4.0)
        for ball in &self.snowballs {
            let pos = ball.position();
            let size = ball.render_size();
            sprites.push(Sprite {
                position: pos,
                velocity: ball.velocity(),
                size,
                alpha: 1.0,
                soft: 0.12,
                tint: [1.0, 1.0, 1.0],
                ghost: [-4.0, ball.spin, 0.0, 0.0],
                ..Sprite::default()
            });
        }

        // 5. Clinging snow splats (ghost[0] = -2.0)
        for splat in &self.splats {
            let pos = splat.position - V2::new(0.0, splat.sag);

            let mut covered = false;
            if let Some(layer_id) = splat.layer {
                if let Some(surf) = surface_map.get(&layer_id) {
                    if surf.cover.iter().any(|c| c.contains(pos)) {
                        covered = true;
                    }
                }
            }

            if !covered {
                sprites.push(Sprite {
                    position: pos,
                    size: splat.size,
                    alpha: splat.alpha(),
                    soft: 0.25,
                    tint: [1.0, 1.0, 1.0],
                    ghost: [-2.0, splat.seed, splat.sag, splat.age / splat.max_age],
                    ..Sprite::default()
                });
            }
        }

        let count = sprites.len().min(buffer.len());
        buffer[..count].copy_from_slice(&sprites[..count]);
        count
    }

    pub fn sprite_count(&self) -> usize {
        self.snowmen.len()
            + (if self.rolling.is_some() || self.held_ball.is_some() { 1 } else { 0 })
            + self.piled.len()
            + self.snowballs.len()
            + self.splats.len()
    }
}
