//! macOS application bundle scanner.
//!
//! Discovers installed `.app` bundles in `/Applications` and `~/Applications`,
//! filters out App Store apps (`Contents/_MASReceipt/receipt`), Apple system apps,
//! symlinks/aliases, and hidden helper bundles, and extracts update metadata from `Info.plist`.

use std::collections::HashSet;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::config::AppConfig;
use crate::json::{self, JsonValue};

#[derive(Debug, Clone)]
pub struct InstalledApp {
    pub name: String,
    pub app_filename: String,
    pub bundle_path: String,
    pub bundle_id: String,
    pub short_version: String,
    pub build_version: String,
    pub sparkle_feed_url: Option<String>,
    pub github_repo: Option<String>,
    pub cask_token_override: Option<String>,
    pub is_ignored: bool,
}

#[derive(Debug, Clone)]
pub struct ScanReport {
    pub apps: Vec<InstalledApp>,
    pub app_store_count: usize,
    pub system_count: usize,
}

/// Read `Info.plist` (binary or XML) using macOS's built-in `plutil -convert json`.
pub fn read_plist_json(plist_path: &Path) -> Option<JsonValue> {
    let output = Command::new("/usr/bin/plutil")
        .args(["-convert", "json", "-o", "-"])
        .arg(plist_path)
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8(output.stdout).ok()?;
    json::parse(&text).ok()
}

fn plist_string(val: &JsonValue, key: &str) -> Option<String> {
    val.get(key)
        .and_then(JsonValue::as_str)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

/// Extract `owner/repo` from a GitHub URL if present.
pub fn extract_github_repo_from_url(url: &str) -> Option<String> {
    let cleaned = url.trim();
    for prefix in [
        "https://github.com/",
        "http://github.com/",
        "https://www.github.com/",
        "https://raw.githubusercontent.com/",
        "https://api.github.com/repos/",
    ] {
        if let Some(rest) = cleaned.strip_prefix(prefix) {
            let mut parts = rest.split('/');
            let owner = parts.next()?.trim();
            let repo_raw = parts.next()?.trim();
            let repo = repo_raw.trim_end_matches(".git");
            if is_valid_gh_ident(owner)
                && is_valid_gh_ident(repo)
                && !matches!(
                    owner.to_ascii_lowercase().as_str(),
                    "sponsors" | "orgs" | "topics" | "settings" | "features"
                )
            {
                return Some(format!("{owner}/{repo}"));
            }
        }
    }
    None
}

fn is_valid_gh_ident(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 100
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
}

/// Scan specific safe metadata keys inside `Info.plist` for a GitHub repository URL.
fn find_github_in_plist(val: &JsonValue) -> Option<String> {
    let map = val.as_object()?;
    for key in [
        "SUFeedURL",
        "GitHubRepository",
        "NSHumanReadableCopyright",
        "CFBundleGetInfoString",
    ] {
        if let Some(JsonValue::String(s)) = map.get(key) {
            if s.contains("github.com/") || s.contains("raw.githubusercontent.com/") {
                for tok in s.split_whitespace() {
                    let trimmed = tok.trim_matches(|c| {
                        matches!(c, '(' | ')' | '<' | '>' | '"' | '\'' | ',' | ';')
                    });
                    if let Some(repo) = extract_github_repo_from_url(trimmed) {
                        return Some(repo);
                    }
                }
            }
        }
    }
    None
}

/// Built-in curated map of popular open-source macOS bundle IDs to GitHub `owner/repo`.
fn known_github_repo(bundle_id: &str) -> Option<&'static str> {
    match bundle_id {
        "org.godotengine.godot" => Some("godotengine/godot"),
        "org.keepassxc.keepassxc" => Some("keepassxreboot/keepassxc"),
        "org.localsend.localsendApp" => Some("localsend/localsend"),
        "md.obsidian" => Some("obsidianmd/obsidian-releases"),
        "com.orcaslicer.OrcaSlicer" => Some("SoftFever/OrcaSlicer"),
        "com.moonlight-stream.Moonlight" => Some("moonlight-stream/moonlight-qt"),
        "com.caldis.Mos" => Some("Caldis/Mos"),
        "io.balena.etcher" => Some("balena-io/etcher"),
        "com.raspberrypi.rpi-imager" => Some("raspberrypi/rpi-imager"),
        "org.pqrs.Karabiner-Elements.Settings" => Some("pqrs-org/Karabiner-Elements"),
        "com.yourcompany.LibreCAD" => Some("LibreCAD/LibreCAD"),
        "com.colliderli.iina" => Some("iina/iina"),
        "com.aone.keka" => Some("aonez/Keka"),
        "org.m0k.transmission" => Some("transmission/transmission"),
        "com.finetuneapp.FineTune" => Some("ronitsingh10/FineTune"),
        "com.electron.vscodium" => Some("VSCodium/vscodium"),
        "com.mitchellh.ghostty" => Some("ghostty-org/ghostty"),
        "net.kovidgoyal.kitty" => Some("kovidgoyal/kitty"),
        "com.github.wez.wezterm" => Some("wezterm/wezterm"),
        "org.alacritty" => Some("alacritty/alacritty"),
        "com.utmapp.UTM" => Some("utmapp/UTM"),
        "com.lwouis.alt-tab-macos" => Some("lwouis/alt-tab-macos"),
        "com.knollsoft.Rectangle" => Some("rxhanson/Rectangle"),
        "org.p0deje.Maccy" => Some("p0deje/Maccy"),
        "com.exelban.Stats" => Some("exelban/stats"),
        "com.jordanbaird.Ice" => Some("jordanbaird/Ice"),
        "com.alienator88.Pearcleaner" => Some("alienator88/Pearcleaner"),
        "dev.zed.Zed" => Some("zed-industries/zed"),
        "org.prismlauncher.PrismLauncher" => Some("PrismLauncher/PrismLauncher"),
        "org.polymc.PolyMC" => Some("PolyMC/PolyMC"),
        "com.obsproject.obs-studio" => Some("obsproject/obs-studio"),
        "org.qbittorrent.qBittorrent" => Some("qbittorrent/qBittorrent"),
        "org.mozilla.firefox" => None,
        "local.membar.app" => Some("whysoidle/membar"),
        "local.lumabar.app" => Some("whysoidle/lumabar"),
        _ => None,
    }
}

/// Detect `io.github.<owner>.<repo>` or `com.github.<owner>.<repo>` bundle IDs.
fn github_repo_from_bundle_id(bundle_id: &str) -> Option<String> {
    for prefix in ["io.github.", "com.github."] {
        if let Some(rest) = bundle_id.strip_prefix(prefix) {
            let mut parts = rest.split('.');
            let owner = parts.next()?;
            let repo = parts.next()?;
            if is_valid_gh_ident(owner) && is_valid_gh_ident(repo) {
                return Some(format!("{owner}/{repo}"));
            }
        }
    }
    None
}

pub fn scan_installed_apps(config: &AppConfig) -> ScanReport {
    let mut dirs: Vec<PathBuf> = vec![PathBuf::from("/Applications")];
    if let Ok(home) = env::var("HOME") {
        let user_apps = PathBuf::from(home).join("Applications");
        if user_apps.is_dir() {
            dirs.push(user_apps);
        }
    }

    let mut apps = Vec::new();
    let mut seen_paths = HashSet::new();
    let mut app_store_count = 0usize;
    let mut system_count = 0usize;

    for dir in dirs {
        let Ok(entries) = fs::read_dir(&dir) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            let Some(file_name_os) = path.file_name() else {
                continue;
            };
            let file_name = file_name_os.to_string_lossy().to_string();

            // Skip hidden helper bundles (e.g., `.Karabiner-VirtualHIDDevice-Manager.app`)
            // and anything not ending strictly in `.app` (e.g., `.app.previous-12345`).
            if file_name.starts_with('.') || !file_name.ends_with(".app") {
                continue;
            }

            // Skip symlinks and Finder aliases — only real `.app` directories.
            let Ok(meta) = fs::symlink_metadata(&path) else {
                continue;
            };
            if !meta.is_dir() || meta.file_type().is_symlink() {
                continue;
            }

            // Skip firmlinked /System apps (e.g. Safari.app resolves to /System/Cryptexes/App/...).
            if let Ok(canon) = fs::canonicalize(&path) {
                let canon_str = canon.to_string_lossy();
                if canon_str.starts_with("/System/") {
                    system_count += 1;
                    continue;
                }
                if !seen_paths.insert(canon_str.into_owned()) {
                    continue;
                }
            }

            // Exclude Mac App Store applications.
            if path.join("Contents/_MASReceipt/receipt").exists() {
                app_store_count += 1;
                continue;
            }

            let plist_path = path.join("Contents/Info.plist");
            let Some(plist) = read_plist_json(&plist_path) else {
                continue;
            };

            let bundle_id = plist_string(&plist, "CFBundleIdentifier").unwrap_or_default();
            if bundle_id.starts_with("com.apple.") {
                system_count += 1;
                continue;
            }
            // Skip our own app bundle to avoid self-clobbering.
            if bundle_id == "local.upmac.app" {
                continue;
            }

            let fallback_name = file_name.trim_end_matches(".app").to_string();
            let name = plist_string(&plist, "CFBundleDisplayName")
                .or_else(|| plist_string(&plist, "CFBundleName"))
                .unwrap_or(fallback_name);

            let short_version = plist_string(&plist, "CFBundleShortVersionString").unwrap_or_default();
            let build_version = plist_string(&plist, "CFBundleVersion").unwrap_or_default();

            let app_key = if bundle_id.is_empty() {
                path.to_string_lossy().into_owned()
            } else {
                bundle_id.clone()
            };
            let custom = config.custom_sources.get(&app_key);

            let sparkle_feed_url = custom
                .and_then(|c| c.sparkle_url.clone())
                .or_else(|| {
                    plist_string(&plist, "SUFeedURL").filter(|u| {
                        u.starts_with("https://") || u.starts_with("http://")
                    })
                });

            let github_repo = custom
                .and_then(|c| c.github_repo.clone())
                .or_else(|| known_github_repo(&bundle_id).map(|s| s.to_string()))
                .or_else(|| github_repo_from_bundle_id(&bundle_id))
                .or_else(|| find_github_in_plist(&plist));

            let cask_token_override = custom.and_then(|c| c.cask_token.clone());
            let is_ignored = config.ignored_bundle_ids.contains(&app_key);

            apps.push(InstalledApp {
                name,
                app_filename: file_name,
                bundle_path: path.to_string_lossy().into_owned(),
                bundle_id,
                short_version,
                build_version,
                sparkle_feed_url,
                github_repo,
                cask_token_override,
                is_ignored,
            });
        }
    }

    apps.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));

    ScanReport {
        apps,
        app_store_count,
        system_count,
    }
}
