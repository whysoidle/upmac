//! C-ABI bridge exposing the Rust `UpMacEngine` to the native macOS AppKit UI (`src/macos_ui.m`).

use std::ffi::{CStr, CString, c_char, c_void};
use std::ptr;
use std::sync::{Mutex, OnceLock};

use crate::config;
use crate::engine::{AppRecord, EngineSnapshot, UpMacEngine};
use crate::updater;

#[repr(C)]
pub struct CAppItem {
    pub id: *mut c_char,
    pub name: *mut c_char,
    pub bundle_path: *mut c_char,
    pub bundle_id: *mut c_char,
    pub current_version: *mut c_char,
    pub current_build: *mut c_char,
    pub latest_version: *mut c_char,
    pub latest_build: *mut c_char,
    pub status: u32,
    pub source: u32,
    pub update_kind: u32,
    pub download_url: *mut c_char,
    pub release_page_url: *mut c_char,
    pub github_repo: *mut c_char,
    pub cask_token: *mut c_char,
    pub release_notes: *mut c_char,
    pub source_detail: *mut c_char,
    pub status_message: *mut c_char,
    pub is_ignored: bool,
}

#[repr(C)]
pub struct CAppSnapshot {
    pub app_count: usize,
    pub apps: *mut CAppItem,
    pub app_store_count: usize,
    pub system_count: usize,
    pub updates_count: usize,
    pub auto_updates_count: usize,
    pub up_to_date_count: usize,
    pub unknown_count: usize,
    pub ignored_count: usize,
    pub last_check_epoch: u64,
    pub check_interval_hours: u32,
    pub notify_on_updates: bool,
    pub include_prereleases: bool,
    pub theme_mode: u32,
}

#[repr(C)]
pub struct CActionResult {
    pub ok: bool,
    pub installed_in_place: bool,
    pub message: *mut c_char,
}

pub type UpMacProgressCallback = Option<extern "C" fn(usize, usize, *const c_char, *mut c_void)>;
pub type UpMacStageCallback = Option<extern "C" fn(*const c_char, *mut c_void)>;

static ENGINE: OnceLock<Mutex<UpMacEngine>> = OnceLock::new();

fn engine() -> &'static Mutex<UpMacEngine> {
    ENGINE.get_or_init(|| Mutex::new(UpMacEngine::new()))
}

fn to_c_string(s: &str) -> *mut c_char {
    if !s.as_bytes().contains(&0) {
        if let Ok(cs) = CString::new(s) {
            return cs.into_raw();
        }
    }
    let clean: String = s.chars().filter(|&c| c != '\0').collect();
    CString::new(clean)
        .unwrap_or_else(|_| CString::new("").unwrap())
        .into_raw()
}

fn opt_to_c_string(s: &Option<String>) -> *mut c_char {
    match s {
        Some(v) if !v.is_empty() => to_c_string(v),
        _ => ptr::null_mut(),
    }
}

unsafe fn free_c_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

fn c_str_to_str<'a>(ptr: *const c_char) -> &'a str {
    if ptr.is_null() {
        ""
    } else {
        unsafe { CStr::from_ptr(ptr) }.to_str().unwrap_or("")
    }
}

fn convert_app(a: &AppRecord) -> CAppItem {
    CAppItem {
        id: to_c_string(&a.id),
        name: to_c_string(&a.name),
        bundle_path: to_c_string(&a.bundle_path),
        bundle_id: to_c_string(&a.bundle_id),
        current_version: to_c_string(&a.current_version),
        current_build: to_c_string(&a.current_build),
        latest_version: opt_to_c_string(&a.latest_version),
        latest_build: opt_to_c_string(&a.latest_build),
        status: a.status as u32,
        source: a.source as u32,
        update_kind: a.update_kind as u32,
        download_url: opt_to_c_string(&a.download_url),
        release_page_url: opt_to_c_string(&a.release_page_url),
        github_repo: opt_to_c_string(&a.github_repo),
        cask_token: opt_to_c_string(&a.cask_token),
        release_notes: opt_to_c_string(&a.release_notes),
        source_detail: to_c_string(&a.source_detail),
        status_message: to_c_string(&a.status_message),
        is_ignored: a.is_ignored,
    }
}

fn convert_snapshot(snap: &EngineSnapshot) -> *mut CAppSnapshot {
    let (apps_ptr, app_count) = if snap.apps.is_empty() {
        (ptr::null_mut(), 0)
    } else {
        let vec: Vec<CAppItem> = snap.apps.iter().map(convert_app).collect();
        let len = vec.len();
        (Box::into_raw(vec.into_boxed_slice()) as *mut CAppItem, len)
    };

    Box::into_raw(Box::new(CAppSnapshot {
        app_count,
        apps: apps_ptr,
        app_store_count: snap.app_store_count,
        system_count: snap.system_count,
        updates_count: snap.updates_count,
        auto_updates_count: snap.auto_updates_count,
        up_to_date_count: snap.up_to_date_count,
        unknown_count: snap.unknown_count,
        ignored_count: snap.ignored_count,
        last_check_epoch: snap.last_check_epoch,
        check_interval_hours: snap.check_interval_hours,
        notify_on_updates: snap.notify_on_updates,
        include_prereleases: snap.include_prereleases,
        theme_mode: snap.theme_mode,
    }))
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_get_snapshot() -> *mut CAppSnapshot {
    let eng = engine().lock().unwrap_or_else(|e| e.into_inner());
    convert_snapshot(&eng.snapshot())
}

struct SendPtr(*mut c_void);
unsafe impl Send for SendPtr {}
unsafe impl Sync for SendPtr {}
impl SendPtr {
    fn as_ptr(&self) -> *mut c_void {
        self.0
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_check_all(
    force_refresh_catalog: bool,
    cb: UpMacProgressCallback,
    ctx: *mut c_void,
) -> *mut CAppSnapshot {
    let ctx_wrap = SendPtr(ctx);
    let snap = {
        let mut eng = engine().lock().unwrap_or_else(|e| e.into_inner());
        eng.check_all(force_refresh_catalog, |done, total, label| {
            if let Some(func) = cb {
                if let Ok(c_label) = CString::new(label.replace('\0', "")) {
                    func(done, total, c_label.as_ptr(), ctx_wrap.as_ptr());
                }
            }
        });
        eng.snapshot()
    };
    convert_snapshot(&snap)
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_free_snapshot(snapshot: *mut CAppSnapshot) {
    if snapshot.is_null() {
        return;
    }
    unsafe {
        let snap = Box::from_raw(snapshot);
        if !snap.apps.is_null() && snap.app_count > 0 {
            let slice_ptr = ptr::slice_from_raw_parts_mut(snap.apps, snap.app_count);
            let boxed = Box::from_raw(slice_ptr);
            for a in boxed.iter() {
                free_c_string(a.id);
                free_c_string(a.name);
                free_c_string(a.bundle_path);
                free_c_string(a.bundle_id);
                free_c_string(a.current_version);
                free_c_string(a.current_build);
                free_c_string(a.latest_version);
                free_c_string(a.latest_build);
                free_c_string(a.download_url);
                free_c_string(a.release_page_url);
                free_c_string(a.github_repo);
                free_c_string(a.cask_token);
                free_c_string(a.release_notes);
                free_c_string(a.source_detail);
                free_c_string(a.status_message);
            }
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_update_app(
    app_id: *const c_char,
    cb: UpMacStageCallback,
    ctx: *mut c_void,
) -> CActionResult {
    let id = c_str_to_str(app_id).to_string();
    let req = {
        let eng = engine().lock().unwrap_or_else(|e| e.into_inner());
        eng.build_update_request(&id)
    };
    let Some(req) = req else {
        return CActionResult {
            ok: false,
            installed_in_place: false,
            message: to_c_string("Приложение не найдено"),
        };
    };

    // Perform network download & file replacement WITHOUT holding the engine mutex
    // so UI snapshot reads remain non-blocking.
    let res = updater::perform_update(&req, |stage| {
        if let Some(func) = cb {
            if let Ok(cs) = CString::new(stage.replace('\0', "")) {
                func(cs.as_ptr(), ctx);
            }
        }
    });

    {
        let mut eng = engine().lock().unwrap_or_else(|e| e.into_inner());
        eng.apply_update_result(&id, &res);
    }

    CActionResult {
        ok: res.ok,
        installed_in_place: res.installed_in_place,
        message: to_c_string(&res.message),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_set_ignored(bundle_id: *const c_char, ignored: bool) -> CActionResult {
    let bid = c_str_to_str(bundle_id);
    let mut eng = engine().lock().unwrap_or_else(|e| e.into_inner());
    match eng.set_ignored(bid, ignored) {
        Ok(()) => CActionResult {
            ok: true,
            installed_in_place: false,
            message: to_c_string(if ignored {
                "Приложение скрыто"
            } else {
                "Приложение возвращено в список"
            }),
        },
        Err(e) => CActionResult {
            ok: false,
            installed_in_place: false,
            message: to_c_string(&e),
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_set_custom_github(
    bundle_id: *const c_char,
    repo: *const c_char,
) -> CActionResult {
    let bid = c_str_to_str(bundle_id);
    let repo_s = c_str_to_str(repo);
    let mut eng = engine().lock().unwrap_or_else(|e| e.into_inner());
    match eng.set_custom_github(bid, repo_s) {
        Ok(()) => CActionResult {
            ok: true,
            installed_in_place: false,
            message: to_c_string("GitHub-источник сохранён"),
        },
        Err(e) => CActionResult {
            ok: false,
            installed_in_place: false,
            message: to_c_string(&e),
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_set_settings(
    interval_hours: u32,
    notify: bool,
    include_prereleases: bool,
    theme_mode: u32,
) -> CActionResult {
    let mut eng = engine().lock().unwrap_or_else(|e| e.into_inner());
    match eng.set_settings(interval_hours, notify, include_prereleases, theme_mode) {
        Ok(()) => CActionResult {
            ok: true,
            installed_in_place: false,
            message: to_c_string("Настройки сохранены"),
        },
        Err(e) => CActionResult {
            ok: false,
            installed_in_place: false,
            message: to_c_string(&e),
        },
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_config_path() -> *mut c_char {
    let p = config::config_path();
    // Ensure file exists so opening it works out of the box.
    if !p.exists() {
        let eng = engine().lock().unwrap_or_else(|e| e.into_inner());
        let _ = eng.config.save();
    }
    to_c_string(&p.to_string_lossy())
}

#[unsafe(no_mangle)]
pub extern "C" fn upmac_free_string(s: *mut c_char) {
    unsafe {
        free_c_string(s);
    }
}

unsafe extern "C" {
    pub fn upmac_run_app();
}
