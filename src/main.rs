#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

// The tray binary uses GPUIkit + Win32; on other platforms only the shared library
// (`--lib`, used by the macOS host app) is built, so keep a stub entry point around
// to let `cargo test` work on macOS/Linux.
#[cfg(not(target_os = "windows"))]
fn main() {
    eprintln!("CatCursor 的 Windows 托盘版只能在 Windows 上构建；macOS 请运行 ./build-macos.sh。");
}

#[cfg(target_os = "windows")]
mod windows_app {

use cat_cursor::config::AppConfig;
use cat_cursor::platform::cursor::restore_system_cursors;
use cat_cursor::platform::guard::run_guard_process;
use cat_cursor::platform::mouse_hook::{get_cursor_pos, monitor_from_point};
use cat_cursor::platform::single_instance::SingleInstanceGuard;
use cat_cursor::ui::SharedState;
use cat_cursor::ui::overlay_view::{OverlayView, RunMode};
use cat_cursor::ui::settings_window::open_settings_window;
use gpui_kit::*;

/// Opt out of Windows 11 EcoQoS / background power throttling so the non-activating
/// desktop overlay keeps smooth high-refresh-rate animation even without window focus.
fn disable_background_power_throttling() {
    use std::ffi::c_void;
    use std::mem::size_of;
    use windows::Win32::System::Threading::{
        GetCurrentProcess, PROCESS_POWER_THROTTLING_CURRENT_VERSION,
        PROCESS_POWER_THROTTLING_EXECUTION_SPEED,
        PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION, PROCESS_POWER_THROTTLING_STATE,
        ProcessPowerThrottling, SetProcessInformation,
    };
    let state = PROCESS_POWER_THROTTLING_STATE {
        Version: PROCESS_POWER_THROTTLING_CURRENT_VERSION,
        ControlMask: PROCESS_POWER_THROTTLING_EXECUTION_SPEED
            | PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION,
        StateMask: 0,
    };
    unsafe {
        let _ = SetProcessInformation(
            GetCurrentProcess(),
            ProcessPowerThrottling,
            &state as *const _ as *const c_void,
            size_of::<PROCESS_POWER_THROTTLING_STATE>() as u32,
        );
    }
}

pub fn main() {
    disable_background_power_throttling();
    let args: Vec<String> = std::env::args().skip(1).collect();

    // 1. --restore: immediately restore Windows system cursors and exit.
    if args.len() == 1 && args[0] == "--restore" {
        std::process::exit(if restore_system_cursors() { 0 } else { 1 });
    }

    // 2. --guard <parent_pid>: watchdog process that restores cursors if parent dies abnormally.
    if args.len() == 2 && args[0] == "--guard" {
        let code = match args[1].parse::<u32>() {
            Ok(pid) => run_guard_process(pid),
            Err(_) => 1,
        };
        std::process::exit(code);
    }

    let mode = if args.iter().any(|a| a == "--self-test") {
        RunMode::SelfTest
    } else if args.iter().any(|a| a == "--benchmark-drag") {
        RunMode::BenchmarkDrag
    } else {
        RunMode::Normal
    };
    let open_settings_on_start = args.iter().any(|a| a == "--settings");

    // 3. Single-instance mutex (matches original Local\CatCursor.Windows exit code 2).
    let _single_instance = match SingleInstanceGuard::acquire() {
        Some(g) => g,
        None => std::process::exit(2),
    };

    // 4. Panic hook safeguard: always restore system cursors on panic.
    let prev_hook = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        restore_system_cursors();
        prev_hook(info);
    }));

    let config = AppConfig::load();
    let shared = SharedState::new(config);
    let (cx_pt, cy_pt) = get_cursor_pos().unwrap_or((400, 400));
    let initial_monitor = monitor_from_point(cx_pt, cy_pt);

    gpui_kit::application()
        .with_assets(gpui_kit::assets::Assets)
        .run(move |cx| {
            gpui_kit::init(cx);

            let sf = initial_monitor.scale_factor() as f32;
            let logical_w = (initial_monitor.width as f32 / sf).max(300.0);
            let logical_h = (initial_monitor.height as f32 / sf).max(300.0);
            let options = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(Bounds {
                    origin: point(
                        px(initial_monitor.x as f32 / sf),
                        px(initial_monitor.y as f32 / sf),
                    ),
                    size: size(px(logical_w), px(logical_h)),
                })),
                titlebar: None,
                kind: WindowKind::PopUp,
                window_background: WindowBackgroundAppearance::Transparent,
                focus: false,
                show: true,
                is_movable: false,
                is_resizable: false,
                is_minimizable: false,
                // The overlay is WS_EX_NOACTIVATE (always inactive) and never receives
                // direct window mouse events; disable gpui-fast's default 30 FPS inactive cap
                // so the desktop cat runs at full display VSync refresh rate (e.g. 144 Hz).
                inactive_frame_interval: None,
                low_power_frame_interval: None,
                ..Default::default()
            };

            let shared_overlay = shared.clone();
            cx.open_window(options, move |window, cx| {
                cx.new(|cx| OverlayView::new(shared_overlay, mode, initial_monitor, window, cx))
            })
            .detach();

            if open_settings_on_start && mode == RunMode::Normal {
                open_settings_window(shared.clone(), cx);
            }
        });

    // Final safety net on normal shutdown
    restore_system_cursors();
}
}

#[cfg(target_os = "windows")]
fn main() {
    windows_app::main();
}
