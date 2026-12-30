//! Safe, atomic macOS application updater.
//!
//! Supports:
//! 1. Local Homebrew `brew upgrade --cask <token>`
//! 2. Direct `.dmg`, `.zip`, `.tar.gz`, `.tgz`, `.tar.xz`, `.tar.bz2` download -> SHA-256 verify
//!    -> extract/mount -> bundle ID verification -> graceful app quit -> atomic swap with Trash backup
//!    and automatic rollback on failure.
//! 3. `.pkg` installers -> download + SHA-256 verify -> launch native macOS Installer.
//! 4. External release page -> open in default browser.

use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use crate::checkers::{self, UpdateKind};
use crate::scanner;
use crate::xml;

const USER_AGENT: &str = concat!("UpMac/", env!("CARGO_PKG_VERSION"), " (Macintosh; macOS)");

#[derive(Debug, Clone)]
pub struct UpdateRequest {
    pub app_name: String,
    pub app_filename: String,
    pub bundle_path: String,
    pub bundle_id: String,
    pub current_version: String,
    pub latest_version: String,
    pub update_kind: UpdateKind,
    pub download_url: Option<String>,
    pub release_page_url: Option<String>,
    pub sha256: Option<String>,
    pub cask_token: Option<String>,
}

#[derive(Debug, Clone)]
pub struct UpdateResult {
    pub ok: bool,
    pub installed_in_place: bool,
    pub message: String,
}

struct TempDirGuard(PathBuf);
impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct DmgMountGuard(PathBuf);
impl Drop for DmgMountGuard {
    fn drop(&mut self) {
        let _ = Command::new("/usr/bin/hdiutil")
            .args(["detach", "-quiet", "-force"])
            .arg(&self.0)
            .status();
    }
}

pub fn perform_update<F>(req: &UpdateRequest, on_stage: F) -> UpdateResult
where
    F: Fn(&str),
{
    match req.update_kind {
        UpdateKind::BrewUpgrade => run_brew_upgrade(req, &on_stage),
        UpdateKind::DirectArchive => run_direct_archive_update(req, &on_stage),
        UpdateKind::PkgInstaller => run_pkg_installer(req, &on_stage),
        UpdateKind::ExternalPage => open_external_page(req),
        UpdateKind::None => UpdateResult {
            ok: false,
            installed_in_place: false,
            message: "Нет источника для обновления".to_string(),
        },
    }
}

fn open_external_page(req: &UpdateRequest) -> UpdateResult {
    let Some(url) = req
        .release_page_url
        .as_deref()
        .or(req.download_url.as_deref())
    else {
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: "Ссылка на страницу релиза отсутствует".to_string(),
        };
    };
    match Command::new("/usr/bin/open").arg(url).status() {
        Ok(s) if s.success() => UpdateResult {
            ok: true,
            installed_in_place: false,
            message: format!("Открыта страница загрузки {}", req.app_name),
        },
        _ => UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("Не удалось открыть ссылку {url}"),
        },
    }
}

fn run_brew_upgrade<F>(req: &UpdateRequest, on_stage: &F) -> UpdateResult
where
    F: Fn(&str),
{
    let Some(token) = req.cask_token.as_deref() else {
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: "Не указан Homebrew Cask token".to_string(),
        };
    };
    let Some(brew) = checkers::find_local_brew() else {
        // Fallback to direct download if brew vanished.
        if req.download_url.is_some() {
            return run_direct_archive_update(req, on_stage);
        }
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: "Homebrew не найден в системе".to_string(),
        };
    };

    on_stage("Обновление через brew upgrade --cask...");
    let out = Command::new(brew)
        .args(["upgrade", "--cask", token])
        .output();

    match out {
        Ok(o) if o.status.success() => UpdateResult {
            ok: true,
            installed_in_place: true,
            message: format!(
                "{} обновлён до {} через Homebrew",
                req.app_name, req.latest_version
            ),
        },
        Ok(o) => {
            let err = String::from_utf8_lossy(&o.stderr).trim().to_string();
            UpdateResult {
                ok: false,
                installed_in_place: false,
                message: format!("Ошибка brew upgrade: {}", truncate(&err, 180)),
            }
        }
        Err(e) => UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("Не удалось запустить brew: {e}"),
        },
    }
}

fn run_pkg_installer<F>(req: &UpdateRequest, on_stage: &F) -> UpdateResult
where
    F: Fn(&str),
{
    let Some(url) = req.download_url.as_deref() else {
        return open_external_page(req);
    };

    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    let downloads = PathBuf::from(home).join("Downloads");
    let _ = fs::create_dir_all(&downloads);

    let fname = infer_filename_from_url(url, &format!("{}-{}.pkg", req.app_name, req.latest_version));
    let dest = downloads.join(fname);

    on_stage("Скачивание установщика .pkg…");
    if let Err(e) = download_file_with_progress(url, &dest, on_stage) {
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: e,
        };
    }

    if let Some(ref expected) = req.sha256 {
        on_stage("Проверка SHA-256...");
        if let Err(e) = verify_sha256(&dest, expected) {
            let _ = fs::remove_file(&dest);
            return UpdateResult {
                ok: false,
                installed_in_place: false,
                message: e,
            };
        }
    }

    on_stage("Запуск установщика macOS...");
    match Command::new("/usr/bin/open").arg(&dest).status() {
        Ok(s) if s.success() => UpdateResult {
            ok: true,
            installed_in_place: false,
            message: format!("Установщик {} открыт ({})", req.app_name, dest.display()),
        },
        _ => UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("Файл скачан ({}), но не удалось открыть Installer", dest.display()),
        },
    }
}

fn run_direct_archive_update<F>(req: &UpdateRequest, on_stage: &F) -> UpdateResult
where
    F: Fn(&str),
{
    let Some(url) = req.download_url.as_deref() else {
        return open_external_page(req);
    };

    let ts = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let tmp_root = PathBuf::from(format!("/tmp/upmac-update-{}-{ts}", std::process::id()));
    if let Err(e) = fs::create_dir_all(&tmp_root) {
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("Не удалось создать временную папку: {e}"),
        };
    }
    let _guard = TempDirGuard(tmp_root.clone());

    let archive_name = infer_filename_from_url(url, "update.download");
    let archive_path = tmp_root.join(&archive_name);

    on_stage("Скачивание обновления…");
    if let Err(e) = download_file_with_progress(url, &archive_path, on_stage) {
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: e,
        };
    }

    if let Some(ref expected) = req.sha256 {
        on_stage("Проверка SHA-256...");
        if let Err(e) = verify_sha256(&archive_path, expected) {
            return UpdateResult {
                ok: false,
                installed_in_place: false,
                message: e,
            };
        }
    }

    let low = archive_name.to_ascii_lowercase();
    let extract_dir = tmp_root.join("extracted");
    let _ = fs::create_dir_all(&extract_dir);

    let mut _dmg_guard: Option<DmgMountGuard> = None;
    let search_root: PathBuf;

    let detected_fmt = detect_archive_format(&archive_path, &low);

    if detected_fmt == ArchiveFormat::Pkg {
        let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
        let dst = PathBuf::from(home)
            .join("Downloads")
            .join(format!("{}-{}.pkg", req.app_name, req.latest_version));
        if fs::copy(&archive_path, &dst).is_ok() {
            let _ = Command::new("/usr/bin/open").arg(&dst).status();
            return UpdateResult {
                ok: true,
                installed_in_place: false,
                message: format!("Установщик {} открыт ({})", req.app_name, dst.display()),
            };
        }
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: "Не удалось скопировать .pkg установщик".to_string(),
        };
    } else if detected_fmt == ArchiveFormat::Dmg {
        on_stage("Монтирование образа .dmg...");
        match mount_dmg(&archive_path) {
            Ok(mp) => {
                search_root = mp.clone();
                _dmg_guard = Some(DmgMountGuard(mp));
            }
            Err(e) => {
                return UpdateResult {
                    ok: false,
                    installed_in_place: false,
                    message: e,
                };
            }
        }
    } else if detected_fmt == ArchiveFormat::Zip {
        on_stage("Распаковка .zip...");
        let st = Command::new("/usr/bin/ditto")
            .args(["-xk"])
            .arg(&archive_path)
            .arg(&extract_dir)
            .status();
        if !st.map(|s| s.success()).unwrap_or(false) {
            return UpdateResult {
                ok: false,
                installed_in_place: false,
                message: "Не удалось распаковать .zip архив".to_string(),
            };
        }
        search_root = extract_dir;
    } else if detected_fmt == ArchiveFormat::Tar {
        on_stage("Распаковка tar-архива...");
        let st = Command::new("/usr/bin/tar")
            .args(["-xf"])
            .arg(&archive_path)
            .arg("-C")
            .arg(&extract_dir)
            .status();
        if !st.map(|s| s.success()).unwrap_or(false) {
            return UpdateResult {
                ok: false,
                installed_in_place: false,
                message: "Не удалось распаковать tar-архив".to_string(),
            };
        }
        search_root = extract_dir;
    } else {
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("Неподдерживаемый формат файла: {archive_name}"),
        };
    }

    on_stage("Поиск и проверка .app...");
    let Some(new_app_path) = find_matching_app(&search_root, &req.app_filename, &req.bundle_id)
    else {
        // If a .pkg is inside the DMG instead of an .app, open it gracefully!
        if let Some(pkg) = find_first_pkg(&search_root) {
            let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
            let dst = PathBuf::from(home)
                .join("Downloads")
                .join(pkg.file_name().unwrap_or_default());
            if fs::copy(&pkg, &dst).is_ok() {
                let _ = Command::new("/usr/bin/open").arg(&dst).status();
                return UpdateResult {
                    ok: true,
                    installed_in_place: false,
                    message: format!("В образе найден .pkg — запущен установщик ({})", dst.display()),
                };
            }
        }
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("В архиве не найден {}", req.app_filename),
        };
    };

    // Verify CFBundleIdentifier matches installed app to prevent replacing the wrong app.
    if !req.bundle_id.is_empty() {
        let new_plist = new_app_path.join("Contents/Info.plist");
        if let Some(json) = scanner::read_plist_json(&new_plist) {
            if let Some(new_bid) = json.get_str("CFBundleIdentifier") {
                if !new_bid.is_empty() && new_bid != req.bundle_id {
                    return UpdateResult {
                        ok: false,
                        installed_in_place: false,
                        message: format!(
                            "Bundle ID не совпадает ({new_bid} != {}) — обновление отменено",
                            req.bundle_id
                        ),
                    };
                }
            }
        }
    }

    // Check if the app is running and ask it to quit gracefully.
    let was_running = is_app_running(&req.bundle_id);
    if was_running {
        on_stage("Закрытие запущенного приложения...");
        if !quit_app_gracefully(&req.bundle_id) {
            return UpdateResult {
                ok: false,
                installed_in_place: false,
                message: format!(
                    "Закройте {} вручную и повторите обновление",
                    req.app_name
                ),
            };
        }
    }

    let target_path = PathBuf::from(&req.bundle_path);
    let Some(parent_dir) = target_path.parent() else {
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: "Некорректный путь приложения".to_string(),
        };
    };

    let staging_path = parent_dir.join(format!(".{}.upmac-staging.app", req.app_filename));
    let backup_path = parent_dir.join(format!(".{}.upmac-backup-{ts}.app", req.app_filename));
    let _ = fs::remove_dir_all(&staging_path);

    on_stage("Копирование новой версии...");
    let copy_ok = Command::new("/usr/bin/ditto")
        .arg(&new_app_path)
        .arg(&staging_path)
        .status()
        .map(|s| s.success())
        .unwrap_or(false);

    if !copy_ok {
        let _ = fs::remove_dir_all(&staging_path);
        // Try privileged replace via AppleScript if `/Applications` requires admin rights.
        on_stage("Запрос прав администратора...");
        match privileged_replace(&new_app_path, &target_path, &req.app_filename, ts) {
            Ok(()) => {
                if was_running {
                    let _ = Command::new("/usr/bin/open").arg(&target_path).status();
                }
                return UpdateResult {
                    ok: true,
                    installed_in_place: true,
                    message: format!("{} обновлён до {}", req.app_name, req.latest_version),
                };
            }
            Err(e) => {
                return UpdateResult {
                    ok: false,
                    installed_in_place: false,
                    message: e,
                };
            }
        }
    }

    // Clear quarantine flag on freshly installed bundle so LaunchServices opens smoothly.
    let _ = Command::new("/usr/bin/xattr")
        .args(["-dr", "com.apple.quarantine"])
        .arg(&staging_path)
        .status();

    on_stage("Замена старой версии...");
    // Atomic swap: target -> backup, staging -> target, backup -> Trash (rollback if step 2 fails).
    if let Err(e) = fs::rename(&target_path, &backup_path) {
        let _ = fs::remove_dir_all(&staging_path);
        // Retry with admin privileges if permission denied.
        if e.kind() == std::io::ErrorKind::PermissionDenied {
            on_stage("Запрос прав администратора...");
            return match privileged_replace(&new_app_path, &target_path, &req.app_filename, ts) {
                Ok(()) => {
                    if was_running {
                        let _ = Command::new("/usr/bin/open").arg(&target_path).status();
                    }
                    UpdateResult {
                        ok: true,
                        installed_in_place: true,
                        message: format!("{} обновлён до {}", req.app_name, req.latest_version),
                    }
                }
                Err(pe) => UpdateResult {
                    ok: false,
                    installed_in_place: false,
                    message: pe,
                },
            };
        }
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("Не удалось переместить старую версию: {e}"),
        };
    }

    if let Err(e) = fs::rename(&staging_path, &target_path) {
        // Immediate rollback!
        let _ = fs::rename(&backup_path, &target_path);
        let _ = fs::remove_dir_all(&staging_path);
        return UpdateResult {
            ok: false,
            installed_in_place: false,
            message: format!("Ошибка установки (выполнен откат): {e}"),
        };
    }

    // Move old version to Trash (or delete backup if Trash fails).
    move_to_trash(&backup_path, &req.app_filename, &req.current_version, ts);

    if was_running {
        let _ = Command::new("/usr/bin/open").arg(&target_path).status();
    }

    UpdateResult {
        ok: true,
        installed_in_place: true,
        message: format!("{} обновлён до {}", req.app_name, req.latest_version),
    }
}

fn privileged_replace(
    src_app: &Path,
    dst_app: &Path,
    app_filename: &str,
    ts: u64,
) -> Result<(), String> {
    let parent = dst_app
        .parent()
        .ok_or_else(|| "Некорректный путь приложения".to_string())?;
    let staging = parent.join(format!(".{app_filename}.upmac-priv-staging-{ts}.app"));
    let trash_dir = PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".to_string()))
        .join(".Trash");
    let trash_dst = trash_dir.join(format!("{app_filename}.old-{ts}"));

    let esc_src = shell_escape(&src_app.to_string_lossy());
    let esc_dst = shell_escape(&dst_app.to_string_lossy());
    let esc_stg = shell_escape(&staging.to_string_lossy());
    let esc_tr = shell_escape(&trash_dst.to_string_lossy());

    // Atomic staged swap with automatic rollback if final move fails, and isolated xattr cleanup
    // so command exit status genuinely reflects success/failure of the swap!
    let shell_cmd = format!(
        "rm -rf {esc_stg} && ditto {esc_src} {esc_stg} && (xattr -dr com.apple.quarantine {esc_stg} 2>/dev/null || true) && mv {esc_dst} {esc_tr} && (mv {esc_stg} {esc_dst} || (mv {esc_tr} {esc_dst}; rm -rf {esc_stg}; exit 1))"
    );
    let script = format!(
        "do shell script \"{}\" with administrator privileges",
        shell_cmd.replace('\\', "\\\\").replace('"', "\\\"")
    );
    let out = Command::new("/usr/bin/osascript")
        .args(["-e", &script])
        .output()
        .map_err(|e| format!("osascript error: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        Err(format!("Обновление отменено или нет прав: {}", truncate(&err, 140)))
    }
}

fn shell_escape(s: &str) -> String {
    format!("'{}'", s.replace('\'', "'\\''"))
}

fn move_to_trash(backup: &Path, app_filename: &str, old_ver: &str, ts: u64) {
    if let Ok(home) = env::var("HOME") {
        let trash = PathBuf::from(home).join(".Trash");
        let base = app_filename.trim_end_matches(".app");
        let clean_ver: String = old_ver
            .chars()
            .filter(|c| c.is_alphanumeric() || *c == '.' || *c == '-')
            .collect();
        let name = if clean_ver.is_empty() {
            format!("{base}-{ts}.app")
        } else {
            format!("{base}-{clean_ver}-{ts}.app")
        };
        if fs::rename(backup, trash.join(name)).is_ok() {
            return;
        }
    }
    let _ = fs::remove_dir_all(backup);
}

fn is_app_running(bundle_id: &str) -> bool {
    if bundle_id.is_empty() {
        return false;
    }
    // Use LaunchServices `lsappinfo` directly — requires ZERO Automation/System Events privacy prompts.
    Command::new("/usr/bin/lsappinfo")
        .args(["find", &format!("bundleid={bundle_id}")])
        .output()
        .ok()
        .map(|o| {
            o.status.success() && !String::from_utf8_lossy(&o.stdout).trim().is_empty()
        })
        .unwrap_or(false)
}

fn quit_app_gracefully(bundle_id: &str) -> bool {
    let script = format!("tell application id \"{}\" to quit", bundle_id.replace('"', ""));
    let _ = Command::new("/usr/bin/osascript")
        .args(["-e", &script])
        .status();
    for _ in 0..25 {
        thread::sleep(Duration::from_millis(200));
        if !is_app_running(bundle_id) {
            return true;
        }
    }
    false
}

fn format_mb(bytes: u64) -> String {
    if bytes >= 1024 * 1024 {
        format!("{:.1} МБ", bytes as f64 / (1024.0 * 1024.0))
    } else if bytes >= 1024 {
        format!("{:.0} КБ", bytes as f64 / 1024.0)
    } else {
        format!("{bytes} Б")
    }
}

fn parse_curl_progress_pct(line: &str) -> Option<u32> {
    for tok in line.split_whitespace().rev() {
        if let Some(num) = tok.strip_suffix('%') {
            if let Ok(v) = num.replace(',', ".").parse::<f32>() {
                if v.is_finite() && (0.0..=100.0).contains(&v) {
                    return Some(v.round() as u32);
                }
            }
        }
    }
    None
}

fn download_file_with_progress<F>(url: &str, dest: &Path, on_stage: &F) -> Result<(), String>
where
    F: Fn(&str),
{
    use std::io::Read;
    use std::time::Instant;

    let mut child = Command::new("/usr/bin/curl")
        .args([
            "-fL",
            "--progress-bar",
            "--retry",
            "2",
            "--max-time",
            "600",
            "--connect-timeout",
            "15",
            "-A",
            USER_AGENT,
            "-o",
        ])
        .arg(dest)
        .arg(url)
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Ошибка запуска curl: {e}"))?;

    let mut last_err_line = String::new();
    let mut last_pct: Option<u32> = None;
    let mut last_emit = Instant::now() - Duration::from_secs(1);

    if let Some(mut stderr) = child.stderr.take() {
        let mut buf = [0u8; 256];
        let mut line = Vec::with_capacity(128);
        loop {
            match stderr.read(&mut buf) {
                Ok(0) => break,
                Ok(n) => {
                    for &b in &buf[..n] {
                        if b == b'\r' || b == b'\n' {
                            if !line.is_empty() {
                                let text = String::from_utf8_lossy(&line).trim().to_string();
                                if let Some(pct) = parse_curl_progress_pct(&text) {
                                    let now = Instant::now();
                                    if last_pct != Some(pct)
                                        || now.duration_since(last_emit) >= Duration::from_millis(200)
                                    {
                                        last_pct = Some(pct);
                                        last_emit = now;
                                        let bytes = fs::metadata(dest).map(|m| m.len()).unwrap_or(0);
                                        if bytes > 0 {
                                            on_stage(&format!(
                                                "Скачивание {pct}% · {}",
                                                format_mb(bytes)
                                            ));
                                        } else {
                                            on_stage(&format!("Скачивание {pct}%…"));
                                        }
                                    }
                                } else if !text.is_empty() && !text.chars().all(|c| c == '#' || c == ' ') {
                                    last_err_line = text;
                                } else {
                                    // Chunked download without Content-Length: report downloaded MB periodically
                                    let now = Instant::now();
                                    if now.duration_since(last_emit) >= Duration::from_millis(300) {
                                        last_emit = now;
                                        let bytes = fs::metadata(dest).map(|m| m.len()).unwrap_or(0);
                                        if bytes > 0 {
                                            on_stage(&format!("Скачивание {}…", format_mb(bytes)));
                                        }
                                    }
                                }
                                line.clear();
                            }
                        } else if line.len() < 512 {
                            line.push(b);
                        }
                    }
                }
                Err(_) => break,
            }
        }
        if !line.is_empty() {
            let text = String::from_utf8_lossy(&line).trim().to_string();
            if parse_curl_progress_pct(&text).is_none()
                && !text.is_empty()
                && !text.chars().all(|c| c == '#' || c == ' ')
            {
                last_err_line = text;
            }
        }
    }

    let status = child
        .wait()
        .map_err(|e| format!("Ошибка ожидания curl: {e}"))?;
    if !status.success() {
        let detail = if last_err_line.is_empty() {
            format!("код выхода {status}")
        } else {
            truncate(&last_err_line, 160)
        };
        return Err(format!("Ошибка скачивания: {detail}"));
    }
    Ok(())
}

fn verify_sha256(path: &Path, expected_hex: &str) -> Result<(), String> {
    let out = Command::new("/usr/bin/shasum")
        .args(["-a", "256"])
        .arg(path)
        .output()
        .map_err(|e| format!("Ошибка shasum: {e}"))?;
    if !out.status.success() {
        return Err("Не удалось вычислить SHA-256".to_string());
    }
    let stdout = String::from_utf8_lossy(&out.stdout);
    let actual = stdout.split_whitespace().next().unwrap_or("");
    if actual.eq_ignore_ascii_case(expected_hex.trim()) {
        Ok(())
    } else {
        Err(format!(
            "Контрольная сумма SHA-256 не совпала (ожидалось {}, получено {})",
            truncate(expected_hex.trim(), 12),
            truncate(actual, 12)
        ))
    }
}

fn mount_dmg(dmg_path: &Path) -> Result<PathBuf, String> {
    // Pipe `Y\n` to accept DMG EULAs if present.
    let mut child = Command::new("/usr/bin/hdiutil")
        .args(["attach", "-nobrowse", "-readonly", "-plist"])
        .arg(dmg_path)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Ошибка hdiutil: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        use std::io::Write;
        let _ = stdin.write_all(b"Y\n");
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("Ошибка ожидания hdiutil: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(format!("Не удалось смонтировать DMG: {}", truncate(&err, 140)));
    }
    let plist_xml = String::from_utf8_lossy(&out.stdout);
    // Find `<key>mount-point</key>` followed by `<string>/Volumes/...</string>`
    if let Some(pos) = plist_xml.find("<key>mount-point</key>") {
        let rest = &plist_xml[pos..];
        if let Some(s_start) = rest.find("<string>") {
            let after = &rest[s_start + 8..];
            if let Some(s_end) = after.find("</string>") {
                let mp = xml::decode_entities(after[..s_end].trim());
                if !mp.is_empty() {
                    return Ok(PathBuf::from(mp));
                }
            }
        }
    }
    Err("Не удалось определить точку монтирования DMG".to_string())
}

fn find_matching_app(root: &Path, expected_filename: &str, expected_bundle_id: &str) -> Option<PathBuf> {
    let mut found = Vec::new();
    collect_apps(root, 0, 2, &mut found);

    // 1. Exact filename match
    if let Some(p) = found.iter().find(|p| {
        p.file_name()
            .and_then(|n| n.to_str())
            .map(|n| n.eq_ignore_ascii_case(expected_filename))
            .unwrap_or(false)
    }) {
        return Some(p.clone());
    }
    // 2. Exact CFBundleIdentifier match
    if !expected_bundle_id.is_empty() {
        for p in &found {
            if let Some(pl) = scanner::read_plist_json(&p.join("Contents/Info.plist")) {
                if pl.get_str("CFBundleIdentifier") == Some(expected_bundle_id) {
                    return Some(p.clone());
                }
            }
        }
    }
    // 3. Single `.app` inside the archive
    if found.len() == 1 {
        return found.into_iter().next();
    }
    None
}

fn collect_apps(dir: &Path, depth: usize, max_depth: usize, out: &mut Vec<PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let p = entry.path();
        let Some(name) = p.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        if name.starts_with('.') || name == "__MACOSX" {
            continue;
        }
        let Ok(meta) = fs::symlink_metadata(&p) else {
            continue;
        };
        if !meta.is_dir() || meta.file_type().is_symlink() {
            continue;
        }
        if name.ends_with(".app") {
            out.push(p);
        } else if depth < max_depth {
            collect_apps(&p, depth + 1, max_depth, out);
        }
    }
}

fn find_first_pkg(root: &Path) -> Option<PathBuf> {
    let entries = fs::read_dir(root).ok()?;
    for entry in entries.flatten() {
        let p = entry.path();
        if let Some(name) = p.file_name().and_then(|n| n.to_str()) {
            if !name.starts_with('.') && (name.ends_with(".pkg") || name.ends_with(".mpkg")) {
                return Some(p);
            }
        }
    }
    None
}

fn infer_filename_from_url(url: &str, fallback: &str) -> String {
    let clean = url.split('?').next().unwrap_or(url);
    clean
        .rsplit('/')
        .next()
        .filter(|s| !s.is_empty() && s.contains('.'))
        .map(|s| {
            s.chars()
                .filter(|c| c.is_alphanumeric() || matches!(c, '.' | '-' | '_'))
                .collect::<String>()
        })
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| fallback.to_string())
}

fn truncate(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        let cut: String = s.chars().take(max).collect();
        format!("{cut}…")
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ArchiveFormat {
    Dmg,
    Zip,
    Tar,
    Pkg,
    Unknown,
}

fn detect_archive_format(path: &Path, lower_name: &str) -> ArchiveFormat {
    // 1. Check filename extension first when explicit.
    if lower_name.ends_with(".dmg") {
        return ArchiveFormat::Dmg;
    }
    if lower_name.ends_with(".zip") {
        return ArchiveFormat::Zip;
    }
    if lower_name.ends_with(".pkg") || lower_name.ends_with(".mpkg") {
        return ArchiveFormat::Pkg;
    }
    if lower_name.ends_with(".tar.gz")
        || lower_name.ends_with(".tgz")
        || lower_name.ends_with(".tar.xz")
        || lower_name.ends_with(".tar.bz2")
        || lower_name.ends_with(".tbz2")
        || lower_name.ends_with(".tar")
    {
        return ArchiveFormat::Tar;
    }

    // 2. Magic-byte sniffing for extensionless redirect downloads (e.g. https://u.keka.io).
    use std::io::{Read, Seek, SeekFrom};
    let Ok(mut file) = fs::File::open(path) else {
        return ArchiveFormat::Unknown;
    };
    let mut head = [0u8; 8];
    let n = file.read(&mut head).unwrap_or(0);
    if n >= 4 {
        if &head[..4] == b"PK\x03\x04" || &head[..4] == b"PK\x05\x06" {
            return ArchiveFormat::Zip;
        }
        if &head[..4] == b"xar!" {
            return ArchiveFormat::Pkg;
        }
        if head[0] == 0x1F && head[1] == 0x8B {
            return ArchiveFormat::Tar;
        }
        if &head[..3] == b"BZh" {
            return ArchiveFormat::Tar;
        }
        if n >= 6 && &head[..6] == b"\xFD7zXZ\x00" {
            return ArchiveFormat::Tar;
        }
    }
    // UDIF DMG files end with a 512-byte 'koly' trailer.
    if let Ok(meta) = file.metadata() {
        if meta.len() >= 512 && file.seek(SeekFrom::End(-512)).is_ok() {
            let mut trailer = [0u8; 4];
            if file.read_exact(&mut trailer).is_ok() && &trailer == b"koly" {
                return ArchiveFormat::Dmg;
            }
        }
    }
    ArchiveFormat::Unknown
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_curl_progress_percent() {
        assert_eq!(parse_curl_progress_pct("######### 42.6%"), Some(43));
        assert_eq!(parse_curl_progress_pct("######## 100.0%"), Some(100));
        assert_eq!(parse_curl_progress_pct("curl: (22) 404"), None);
    }

    #[test]
    fn sniffs_extensionless_archive_formats() {
        let dir = PathBuf::from("/tmp/upmac-test-sniff");
        let _ = fs::create_dir_all(&dir);

        let zip_p = dir.join("download_zip");
        fs::write(&zip_p, b"PK\x03\x04dummy").unwrap();
        assert_eq!(detect_archive_format(&zip_p, "download_zip"), ArchiveFormat::Zip);

        let pkg_p = dir.join("download_pkg");
        fs::write(&pkg_p, b"xar!dummy").unwrap();
        assert_eq!(detect_archive_format(&pkg_p, "download_pkg"), ArchiveFormat::Pkg);

        let dmg_p = dir.join("download_dmg");
        let mut dmg_bytes = vec![0u8; 512];
        dmg_bytes[0..4].copy_from_slice(b"koly");
        fs::write(&dmg_p, &dmg_bytes).unwrap();
        assert_eq!(detect_archive_format(&dmg_p, "download_dmg"), ArchiveFormat::Dmg);

        let _ = fs::remove_dir_all(&dir);
    }
}
