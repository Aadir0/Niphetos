use std::ffi::c_void;
use std::time::{SystemTime, UNIX_EPOCH};

use windows::Win32::Foundation::{ERROR_SUCCESS, WIN32_ERROR};
use windows::Win32::System::Registry::{
    HKEY_CURRENT_USER, REG_DWORD, REG_SZ, RRF_RT_REG_BINARY, RRF_RT_REG_DWORD, RRF_RT_REG_SZ, RegDeleteKeyValueW, RegGetValueW, RegSetKeyValueW,
};
use windows::Win32::UI::WindowsAndMessaging::{SPI_GETCLIENTAREAANIMATION, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, SystemParametersInfoW};
use windows::core::{BOOL, PCWSTR, w};

use snowmate_core::halloween::Choice;
use snowmate_core::modes::{self, Picked};
use snowmate_core::simulation::Mode;

const KEY: PCWSTR = w!("Software\\Snowmate");
const RUN: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const RUN_VALUE: PCWSTR = w!("Snowmate");
const STARTUP_APPROVED: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run");

#[derive(Clone)]
pub struct Settings {
    /// How much falls, in percent: 0 to 100 in steps of 5.
    pub intensity: u32,
    /// Snow and leaves settle along the bottom of the screen.
    pub ground: bool,
    pub melt: bool,
    pub snow_on_windows: bool,
    pub behind_windows: bool,
    /// The snow stays over full-screen apps instead of fading out of their way.
    pub over_full_screen: bool,
    /// The snow settles at the bottom of the screen, under the taskbar, for a taskbar made see-through, as by TranslucentTB.
    pub behind_taskbar: bool,
    pub show_in_screenshots: bool,
    /// The snow also settles on what the desktop draws without a window of its own: a selection dragged across it.
    pub deep_interaction: bool,
    pub welcomed: bool,
    /// Unix seconds of the first run, or 0 for an install older than the stamp.
    pub installed_at: u32,
    pub halloween: Choice,
    /// What falls: the kind picked last, or two mixed.
    pub picked: Picked,
    /// Drawn at the display's highest rate all the time, instead of only while something is pushed around.
    pub max_performance: bool,
    /// How opaque what falls is drawn, in percent: 10 to 100 in steps of 5.
    pub opacity: u32,
    pub snowman: bool,
    pub snowball_fight: bool,
    pub snow_3d: bool,
    pub temperature: f32,
    pub wind: f32,
    pub fall_speed: f32,
    pub swirl_strength: f32,
    pub swirl_radius: f32,
    pub minigame: bool,
    pub minecraft_snow: bool,
    pub dynamic_lighting: bool,
    pub place_lights: bool,
    pub light_color: u32,
    pub custom_light_color: u32,
    pub light_intensity: f32,
    pub snow_on_overlays: bool,
    pub excluded_tasks: Vec<String>,
}

impl Settings {
    /// Whether snow settles anywhere.
    pub fn accumulates(&self) -> bool {
        self.ground || self.snow_on_windows || self.snow_on_overlays
    }

    pub fn load() -> Settings {
        let calm = !animations_enabled();
        // Before the slider, the intensity was one of Off, Light, Steady, Heavy and Variable.
        let stop = read(w!("snowfall")).map(|i| i.min(4) as usize);
        let welcomed = read(w!("welcomed")).is_some_and(|v| v != 0);
        let installed_at = read(w!("installedAt")).unwrap_or_else(|| {
            let stamp = if welcomed { 0 } else { now() };
            write(w!("installedAt"), stamp);
            stamp
        });
        // Before Accumulate picked where snow settles, it turned settling off everywhere at once.
        let settled = read(w!("accumulate")).is_none_or(|v| v != 0) || read(w!("settleGround")).is_some();
        Settings {
            intensity: read(w!("intensity")).map(|v| v.clamp(0, 100)).or(stop.map(|i| [0, 25, 50, 75, 50][i])).unwrap_or(if calm { 25 } else { 50 }),
            ground: read(w!("settleGround")).map_or(settled, |v| v != 0),
            melt: read(w!("meltSnow")).is_none_or(|v| v != 0),
            snow_on_windows: settled && read(w!("snowOnWindows")).is_none_or(|v| v != 0),
            behind_windows: read(w!("behindWindows")).is_some_and(|v| v != 0),
            over_full_screen: read(w!("showOverFullScreen")).is_some_and(|v| v != 0),
            behind_taskbar: read(w!("behindTaskbar")).is_some_and(|v| v != 0),
            show_in_screenshots: read(w!("showInScreenshots")).is_some_and(|v| v != 0),
            deep_interaction: read(w!("deepInteraction")).is_some_and(|v| v != 0),
            welcomed,
            installed_at,
            halloween: Choice { on: read(w!("halloweenOn")).is_some_and(|v| v != 0), skipped: read(w!("halloweenSkipped")).unwrap_or(0) },
            max_performance: read(w!("performance")).is_some_and(|v| v == 1),
            opacity: read(w!("fallingOpacity")).map_or(100, |v| v.clamp(10, 100)),
            snowman: read(w!("snowman")).is_none_or(|v| v != 0),
            snowball_fight: read(w!("snowballFight")).is_none_or(|v| v != 0),
            snow_3d: read(w!("snow3D")).is_none_or(|v| v != 0),
            temperature: read(w!("temperature")).map_or(-2.0, |v| (v as i32) as f32),
            wind: read(w!("wind")).map_or(1.0, |v| ((v as i32) as f32) / 10.0),
            fall_speed: read(w!("fallSpeed")).map_or(1.0, |v| (v as f32 / 100.0).clamp(0.25, 3.0)),
            swirl_strength: read(w!("swirlStrength")).map_or(1.0, |v| (v as f32 / 100.0).clamp(0.25, 2.5)),
            swirl_radius: read(w!("swirlRadius")).map_or(80.0, |v| (v as f32).clamp(40.0, 160.0)),
            minigame: read(w!("minigame")).is_some_and(|v| v != 0),
            minecraft_snow: read(w!("minecraftSnow")).is_some_and(|v| v != 0),
            dynamic_lighting: read(w!("dynamicLighting")).is_some_and(|v| v != 0),
            place_lights: read(w!("placeLights")).is_some_and(|v| v != 0),
            light_color: read(w!("lightColor")).map_or(0, |v| v.min(6)),
            custom_light_color: read(w!("customLightColor")).unwrap_or(0x00FF_C766),
            light_intensity: read(w!("lightIntensity")).map_or(1.0, |v| (v as f32 / 100.0).clamp(0.25, 2.0)),
            snow_on_overlays: read(w!("snowOnOverlays")).is_some_and(|v| v != 0),
            excluded_tasks: read_string(w!("excludedTasks"))
                .map_or_else(Vec::new, |s| s.split(';').filter(|p| !p.is_empty()).map(str::to_string).collect()),
            picked: Picked::load(read(w!("mode")), read(w!("autumn")), read(w!("mixed")), [read(w!("mix0")), read(w!("mix1"))]),
        }
    }

    pub fn save(&self) {
        write(w!("intensity"), self.intensity);
        write(w!("settleGround"), self.ground as u32);
        write(w!("meltSnow"), self.melt as u32);
        write(w!("snowOnWindows"), self.snow_on_windows as u32);
        write(w!("behindWindows"), self.behind_windows as u32);
        write(w!("showOverFullScreen"), self.over_full_screen as u32);
        write(w!("behindTaskbar"), self.behind_taskbar as u32);
        write(w!("showInScreenshots"), self.show_in_screenshots as u32);
        write(w!("deepInteraction"), self.deep_interaction as u32);
        write(w!("welcomed"), self.welcomed as u32);
        write(w!("installedAt"), self.installed_at);
        write(w!("halloweenOn"), self.halloween.on as u32);
        write(w!("halloweenSkipped"), self.halloween.skipped);
        write(w!("mode"), modes::number(self.picked.mode));
        write(w!("mixed"), self.picked.mixed as u32);
        write(w!("mix0"), modes::number(self.picked.mix[0]));
        write(w!("mix1"), modes::number(self.picked.mix[1]));
        write(w!("autumn"), (self.picked.mode == Mode::Autumn) as u32);
        write(w!("performance"), self.max_performance as u32);
        write(w!("fallingOpacity"), self.opacity);
        write(w!("snowman"), self.snowman as u32);
        write(w!("snowballFight"), self.snowball_fight as u32);
        write(w!("snow3D"), self.snow_3d as u32);
        write(w!("temperature"), self.temperature as i32 as u32);
        write(w!("wind"), (self.wind * 10.0) as i32 as u32);
        write(w!("fallSpeed"), (self.fall_speed * 100.0).round() as u32);
        write(w!("swirlStrength"), (self.swirl_strength * 100.0).round() as u32);
        write(w!("swirlRadius"), self.swirl_radius.round() as u32);
        write(w!("minigame"), self.minigame as u32);
        write(w!("minecraftSnow"), self.minecraft_snow as u32);
        write(w!("dynamicLighting"), self.dynamic_lighting as u32);
        write(w!("placeLights"), self.place_lights as u32);
        write(w!("lightColor"), self.light_color);
        write(w!("customLightColor"), self.custom_light_color);
        write(w!("lightIntensity"), (self.light_intensity * 100.0).round() as u32);
        write(w!("snowOnOverlays"), self.snow_on_overlays as u32);
        write_string(w!("excludedTasks"), &self.excluded_tasks.join(";"));
    }
}

pub fn opens_at_login() -> bool {
    if crate::store::packaged() {
        return crate::store::opens_at_login();
    }
    let mut buffer = [0u16; 1024];
    let mut size = (buffer.len() * 2) as u32;
    let status =
        unsafe { RegGetValueW(HKEY_CURRENT_USER, RUN, RUN_VALUE, RRF_RT_REG_SZ, None, Some(buffer.as_mut_ptr().cast::<c_void>()), Some(&mut size)) };
    if status != ERROR_SUCCESS {
        return false;
    }
    let length = buffer.iter().position(|&c| c == 0).unwrap_or(0);
    command().is_some_and(|command| command[..command.len() - 1] == buffer[..length]) && !startup_disabled()
}

/// Whether the system's startup list has Snowmate switched off: its record's first byte is odd then.
fn startup_disabled() -> bool {
    let mut record = [0u8; 64];
    let mut size = record.len() as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            STARTUP_APPROVED,
            RUN_VALUE,
            RRF_RT_REG_BINARY,
            None,
            Some(record.as_mut_ptr().cast::<c_void>()),
            Some(&mut size),
        )
    };
    status == ERROR_SUCCESS && size > 0 && record[0] & 1 == 1
}

pub fn set_opens_at_login(on: bool) -> WIN32_ERROR {
    if crate::store::packaged() {
        return crate::store::set_opens_at_login(on);
    }
    unsafe {
        if !on {
            return RegDeleteKeyValueW(HKEY_CURRENT_USER, RUN, RUN_VALUE);
        }
        let Some(command) = command() else { return WIN32_ERROR(1) };
        let _ = RegDeleteKeyValueW(HKEY_CURRENT_USER, STARTUP_APPROVED, RUN_VALUE);
        RegSetKeyValueW(HKEY_CURRENT_USER, RUN, RUN_VALUE, REG_SZ.0, Some(command.as_ptr().cast()), (command.len() * 2) as u32)
    }
}

/// The quoted path of this executable, NUL-terminated.
fn command() -> Option<Vec<u16>> {
    let path = std::env::current_exe().ok()?;
    Some(format!("\"{}\"", path.display()).encode_utf16().chain([0]).collect())
}

fn read(name: PCWSTR) -> Option<u32> {
    let mut value = 0u32;
    let mut size = 4u32;
    let status =
        unsafe { RegGetValueW(HKEY_CURRENT_USER, KEY, name, RRF_RT_REG_DWORD, None, Some((&raw mut value).cast::<c_void>()), Some(&mut size)) };
    (status == ERROR_SUCCESS).then_some(value)
}

fn now() -> u32 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs() as u32)
}

fn write(name: PCWSTR, value: u32) {
    unsafe {
        let _ = RegSetKeyValueW(HKEY_CURRENT_USER, KEY, name, REG_DWORD.0, Some((&raw const value).cast::<c_void>()), 4);
    }
}

fn read_string(name: PCWSTR) -> Option<String> {
    let mut buf = [0u16; 1024];
    let mut size = (buf.len() * 2) as u32;
    let status = unsafe {
        RegGetValueW(HKEY_CURRENT_USER, KEY, name, RRF_RT_REG_SZ, None, Some(buf.as_mut_ptr().cast::<c_void>()), Some(&mut size))
    };
    if status != ERROR_SUCCESS || size < 2 {
        return None;
    }
    let len = (size as usize / 2).saturating_sub(1);
    Some(String::from_utf16_lossy(&buf[..len]))
}

fn write_string(name: PCWSTR, value: &str) {
    let wide: Vec<u16> = value.encode_utf16().chain([0]).collect();
    unsafe {
        let _ = RegSetKeyValueW(HKEY_CURRENT_USER, KEY, name, REG_SZ.0, Some(wide.as_ptr().cast::<c_void>()), (wide.len() * 2) as u32);
    }
}

/// The "Animation effects" setting: off means the person prefers less motion.
pub fn animations_enabled() -> bool {
    let mut enabled = BOOL(1);
    let result = unsafe {
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some((&raw mut enabled).cast::<c_void>()), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0))
    };
    result.is_err() || enabled.as_bool()
}
