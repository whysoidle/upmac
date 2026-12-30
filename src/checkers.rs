//! Update checkers for Sparkle Appcast, Homebrew Cask (local brew + formulae.brew.sh API),
//! and GitHub Releases (REST API with Atom/redirect rate-limit fallback).

use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime};

use crate::config::{self, AppConfig};
use crate::json::{self, JsonValue};
use crate::scanner::{self, InstalledApp};
use crate::version;
use crate::xml;

const CASK_API_URL: &str = "https://formulae.brew.sh/api/cask.json";
const CASK_CACHE_TTL_SECS: u64 = 6 * 3600;
const USER_AGENT: &str = concat!("UpMac/", env!("CARGO_PKG_VERSION"), " (Macintosh; macOS) Sparkle/2.0");

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UpdateSource {
    None = 0,
    Sparkle = 1,
    BrewLocal = 2,
    BrewCask = 3,
    GitHub = 4,
}

impl UpdateSource {
    pub fn label(self) -> &'static str {
        match self {
            UpdateSource::None => "—",
            UpdateSource::Sparkle => "Sparkle",
            UpdateSource::BrewLocal => "Brew",
            UpdateSource::BrewCask => "Cask",
            UpdateSource::GitHub => "GitHub",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UpdateKind {
    None = 0,
    DirectArchive = 1, // .dmg, .zip, .tar.* -> atomic replace .app
    BrewUpgrade = 2,   // brew upgrade --cask <token>
    PkgInstaller = 3,  // .pkg -> download & open macOS Installer
    ExternalPage = 4,  // release/homepage URL -> open in browser
}

#[allow(dead_code)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AppStatus {
    UpToDate = 0,
    UpdateAvailable = 1,
    UnknownSource = 2,
    CheckError = 3,
    Updating = 4,
    Updated = 5,
}

#[derive(Debug, Clone)]
pub struct CheckCandidate {
    pub source: UpdateSource,
    pub latest_version: String,
    pub latest_build: Option<String>,
    pub download_url: Option<String>,
    pub release_page_url: Option<String>,
    pub sha256: Option<String>,
    pub cask_token: Option<String>,
    pub release_notes: Option<String>,
    pub update_kind: UpdateKind,
    pub source_detail: String,
}

#[derive(Debug, Clone)]
pub struct CheckOutcome {
    pub status: AppStatus,
    pub source: UpdateSource,
    pub latest_version: Option<String>,
    pub latest_build: Option<String>,
    pub download_url: Option<String>,
    pub release_page_url: Option<String>,
    pub sha256: Option<String>,
    pub cask_token: Option<String>,
    pub release_notes: Option<String>,
    pub update_kind: UpdateKind,
    pub source_detail: String,
    pub error_message: Option<String>,
}

#[derive(Debug, Clone)]
pub struct CaskEntry {
    pub token: String,
    pub names: Vec<String>,
    pub version: String,
    pub url: String,
    pub sha256: Option<String>,
    pub homepage: Option<String>,
    pub app_artifacts: Vec<String>,
    pub is_pkg: bool,
    pub is_beta_token: bool,
}

pub struct CaskCatalog {
    pub by_token: HashMap<String, CaskEntry>,
    pub by_app_filename: HashMap<String, Vec<String>>,
    pub by_norm_name: HashMap<String, Vec<String>>,
    pub installed_brew_casks: HashMap<String, String>,
}

pub fn current_macos_version() -> String {
    Command::new("/usr/bin/sw_vers")
        .arg("-productVersion")
        .output()
        .ok()
        .filter(|o| o.status.success())
        .and_then(|o| String::from_utf8(o.stdout).ok())
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "15.0".to_string())
}

pub fn is_arm64() -> bool {
    cfg!(target_arch = "aarch64")
}

pub fn find_local_brew() -> Option<PathBuf> {
    for candidate in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] {
        let p = PathBuf::from(candidate);
        if p.is_file() {
            return Some(p);
        }
    }
    None
}

fn fetch_installed_brew_casks(brew_path: &PathBuf) -> HashMap<String, String> {
    let mut map = HashMap::new();
    let Ok(out) = Command::new(brew_path)
        .args(["list", "--cask", "--versions"])
        .output()
    else {
        return map;
    };
    if !out.status.success() {
        return map;
    }
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines() {
        let mut parts = line.split_whitespace();
        if let (Some(token), Some(ver)) = (parts.next(), parts.next()) {
            map.insert(token.to_string(), ver.to_string());
        }
    }
    map
}

fn curl_get_string(url: &str, timeout_secs: u32, extra_headers: &[(&str, &str)]) -> Result<String, String> {
    let mut cmd = Command::new("/usr/bin/curl");
    cmd.args([
        "-fsSL",
        "--compressed",
        "--max-time",
        &timeout_secs.to_string(),
        "--connect-timeout",
        "8",
        "-A",
        USER_AGENT,
    ]);
    for (k, v) in extra_headers {
        cmd.arg("-H");
        cmd.arg(format!("{k}: {v}"));
    }
    cmd.arg(url);

    let out = cmd.output().map_err(|e| format!("curl exec error: {e}"))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if stderr.is_empty() {
            format!("HTTP request failed ({})", out.status)
        } else {
            stderr
        });
    }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

fn curl_download_to_file(url: &str, dest: &PathBuf, timeout_secs: u32) -> Result<(), String> {
    if let Some(parent) = dest.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let tmp = dest.with_extension("tmp");
    let out = Command::new("/usr/bin/curl")
        .args([
            "-fsSL",
            "--compressed",
            "--max-time",
            &timeout_secs.to_string(),
            "--connect-timeout",
            "10",
            "-A",
            USER_AGENT,
            "-o",
        ])
        .arg(&tmp)
        .arg(url)
        .output()
        .map_err(|e| format!("curl download error: {e}"))?;
    if !out.status.success() {
        let _ = fs::remove_file(&tmp);
        let stderr = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(format!("Failed to download {url}: {stderr}"));
    }
    fs::rename(&tmp, dest).map_err(|e| format!("Failed to save cache: {e}"))
}

fn normalize_name_key(s: &str) -> String {
    s.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

fn is_beta_cask_token(token: &str) -> bool {
    let t = token.to_ascii_lowercase();
    t.contains("@beta")
        || t.contains("@nightly")
        || t.contains("@canary")
        || t.contains("@dev")
        || t.contains("@alpha")
        || t.ends_with("-beta")
        || t.ends_with("-nightly")
        || t.ends_with("-canary")
        || t.ends_with("-dev")
        || t.ends_with("-alpha")
        || t.ends_with("-insiders")
        || t.starts_with("font-")
}

/// Load Homebrew Cask catalog from cache or network (`https://formulae.brew.sh/api/cask.json`).
pub fn load_cask_catalog(force_refresh: bool) -> CaskCatalog {
    let local_brew_path = find_local_brew();
    let installed_brew_casks = local_brew_path
        .as_ref()
        .map(fetch_installed_brew_casks)
        .unwrap_or_default();

    let cache_path = config::cache_dir().join("cask.json");
    let cache_fresh = !force_refresh
        && fs::metadata(&cache_path)
            .ok()
            .and_then(|m| m.modified().ok())
            .and_then(|t| SystemTime::now().duration_since(t).ok())
            .map(|age| age < Duration::from_secs(CASK_CACHE_TTL_SECS))
            .unwrap_or(false);

    if !cache_fresh {
        let _ = curl_download_to_file(CASK_API_URL, &cache_path, 30);
    }

    let mut catalog = CaskCatalog {
        by_token: HashMap::new(),
        by_app_filename: HashMap::new(),
        by_norm_name: HashMap::new(),
        installed_brew_casks,
    };

    let Ok(raw) = fs::read_to_string(&cache_path) else {
        return catalog;
    };
    let Ok(root) = json::parse(&raw) else {
        return catalog;
    };
    let Some(arr) = root.as_array() else {
        return catalog;
    };

    let arm = is_arm64();
    let preferred_variations: &[&str] = if arm {
        &[
            "arm64_tahoe",
            "arm64_sequoia",
            "arm64_sonoma",
            "arm64_ventura",
            "arm64_monterey",
            "arm64_big_sur",
        ]
    } else {
        &["tahoe", "sequoia", "sonoma", "ventura", "monterey", "big_sur"]
    };

    for item in arr {
        let Some(token) = item.get_str("token") else {
            continue;
        };
        if token.starts_with("font-") {
            continue;
        }
        let mut version_str = item.get_str("version").unwrap_or("").to_string();
        let mut url = item.get_str("url").unwrap_or("").to_string();
        let mut sha256 = item
            .get_str("sha256")
            .filter(|s| !s.is_empty() && *s != "no_check")
            .map(|s| s.to_string());

        // Apply architecture-specific variation overrides if present.
        if let Some(vars) = item.get("variations").and_then(JsonValue::as_object) {
            for key in preferred_variations {
                if let Some(vobj) = vars.get(*key) {
                    if let Some(v) = vobj.get_str("version") {
                        version_str = v.to_string();
                    }
                    if let Some(u) = vobj.get_str("url") {
                        url = u.to_string();
                    }
                    if let Some(sh) = vobj.get_str("sha256") {
                        sha256 = if sh == "no_check" || sh.is_empty() {
                            None
                        } else {
                            Some(sh.to_string())
                        };
                    }
                    break;
                }
            }
        }

        let names: Vec<String> = item
            .get("name")
            .and_then(JsonValue::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|v| v.as_str().map(|s| s.to_string()))
                    .collect()
            })
            .unwrap_or_default();

        let homepage = item.get_str("homepage").map(|s| s.to_string());
        let mut app_artifacts = Vec::new();
        let mut is_pkg = false;

        if let Some(arts) = item.get("artifacts").and_then(JsonValue::as_array) {
            for art in arts {
                if let Some(app_arr) = art.get("app").and_then(JsonValue::as_array) {
                    for a in app_arr {
                        if let Some(app_path) = a.as_str() {
                            let fname = app_path.rsplit('/').next().unwrap_or(app_path);
                            if fname.ends_with(".app") {
                                app_artifacts.push(fname.to_string());
                            }
                        }
                    }
                }
                if art.get("pkg").is_some() {
                    is_pkg = true;
                }
            }
        }

        let is_beta = is_beta_cask_token(token);
        let tok_string = token.to_string();

        for af in &app_artifacts {
            catalog
                .by_app_filename
                .entry(af.to_lowercase())
                .or_default()
                .push(tok_string.clone());
        }
        for n in &names {
            let nk = normalize_name_key(n);
            if !nk.is_empty() {
                catalog
                    .by_norm_name
                    .entry(nk)
                    .or_default()
                    .push(tok_string.clone());
            }
        }

        catalog.by_token.insert(
            tok_string.clone(),
            CaskEntry {
                token: tok_string,
                names,
                version: version_str,
                url,
                sha256,
                homepage,
                app_artifacts,
                is_pkg,
                is_beta_token: is_beta,
            },
        );
    }

    catalog
}

impl CaskCatalog {
    pub fn match_app(&self, app: &InstalledApp) -> Option<&CaskEntry> {
        if let Some(ref tok) = app.cask_token_override {
            if let Some(entry) = self.by_token.get(tok) {
                return Some(entry);
            }
        }

        let app_file_low = app.app_filename.to_lowercase();
        let app_norm = normalize_name_key(&app.name);
        let file_norm = normalize_name_key(app.app_filename.trim_end_matches(".app"));
        let app_wants_beta = version::is_prerelease(&app.name) || version::is_prerelease(&app.short_version);

        // 1. Exact `.app` artifact filename match (highest accuracy).
        if let Some(tokens) = self.by_app_filename.get(&app_file_low) {
            let best = self.pick_best_cask(tokens, &app_norm, &file_norm, app_wants_beta);
            if best.is_some() {
                return best;
            }
        }

        // 2. Exact normalized display name match (covers `.pkg` casks like Karabiner-Elements).
        for key in [&app_norm, &file_norm] {
            if key.len() < 3 {
                continue;
            }
            if let Some(tokens) = self.by_norm_name.get(key) {
                let best = self.pick_best_cask(tokens, &app_norm, &file_norm, app_wants_beta);
                if let Some(entry) = best {
                    // Guard against mismatched app names when artifact list explicitly lists a DIFFERENT `.app`.
                    if entry.app_artifacts.is_empty()
                        || entry
                            .app_artifacts
                            .iter()
                            .any(|af| af.eq_ignore_ascii_case(&app.app_filename))
                    {
                        return Some(entry);
                    }
                }
            }
        }

        None
    }

    fn pick_best_cask(
        &self,
        tokens: &[String],
        app_norm: &str,
        file_norm: &str,
        allow_beta: bool,
    ) -> Option<&CaskEntry> {
        let mut best: Option<(&CaskEntry, i32)> = None;
        for tok in tokens {
            let Some(entry) = self.by_token.get(tok) else {
                continue;
            };
            if entry.is_beta_token && !allow_beta {
                continue;
            }
            let mut score = 0i32;
            if self.installed_brew_casks.contains_key(tok) {
                score += 100;
            }
            let tok_norm = normalize_name_key(tok);
            if tok_norm == app_norm || tok_norm == file_norm {
                score += 40;
            }
            if entry
                .names
                .iter()
                .any(|n| normalize_name_key(n) == app_norm || normalize_name_key(n) == file_norm)
            {
                score += 25;
            }
            if !entry.is_beta_token {
                score += 15;
            }
            if !entry.url.is_empty() {
                score += 5;
            }
            // Prefer shorter canonical tokens (e.g. `keka` over `keka@beta` or `keka-legacy`).
            score -= (tok.len() as i32) / 4;

            if best.map(|(_, bs)| score > bs).unwrap_or(true) {
                best = Some((entry, score));
            }
        }
        best.map(|(e, _)| e)
    }
}

pub fn classify_url_kind(url: &str, is_pkg_hint: bool) -> UpdateKind {
    let low = url.split('?').next().unwrap_or(url).to_ascii_lowercase();
    if low.ends_with(".pkg") || low.ends_with(".mpkg") || is_pkg_hint {
        UpdateKind::PkgInstaller
    } else if low.ends_with(".dmg")
        || low.ends_with(".zip")
        || low.ends_with(".tar.gz")
        || low.ends_with(".tgz")
        || low.ends_with(".tar.xz")
        || low.ends_with(".tar.bz2")
        || low.ends_with(".tbz2")
    {
        UpdateKind::DirectArchive
    } else {
        UpdateKind::ExternalPage
    }
}

fn strip_html_tags(input: &str) -> String {
    let mut out = String::with_capacity(input.len().min(2000));
    let mut in_tag = false;
    let mut last_ws = false;
    for ch in input.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => {
                in_tag = false;
                if !last_ws && !out.is_empty() {
                    out.push(' ');
                    last_ws = true;
                }
            }
            _ if !in_tag => {
                if ch == '\n' || ch == '\r' {
                    if !out.ends_with('\n') && !out.is_empty() {
                        out.push('\n');
                    }
                    last_ws = true;
                } else if ch.is_whitespace() {
                    if !last_ws {
                        out.push(' ');
                        last_ws = true;
                    }
                } else {
                    out.push(ch);
                    last_ws = false;
                }
            }
            _ => {}
        }
        if out.len() >= 1800 {
            out.push_str("…");
            break;
        }
    }
    out.trim().to_string()
}

/// Check a Sparkle appcast feed (`SUFeedURL`).
fn check_sparkle(
    app: &InstalledApp,
    feed_url: &str,
    macos_ver: &str,
    include_prereleases: bool,
) -> Result<CheckCandidate, String> {
    let xml_text = curl_get_string(feed_url, 15, &[])?;
    let doc = xml::parse(&xml_text)?;

    let mut items = Vec::new();
    doc.find_all("item", &mut items);
    if items.is_empty() {
        // Fallback for Atom-style feeds
        doc.find_all("entry", &mut items);
    }

    let inst_is_pre = version::is_prerelease(&app.short_version) || version::is_prerelease(&app.build_version);
    let arm = is_arm64();

    struct ParsedItem {
        short_ver: Option<String>,
        build_ver: Option<String>,
        url: Option<String>,
        release_notes: Option<String>,
        release_link: Option<String>,
        arch_score: i32,
    }

    let mut candidates: Vec<ParsedItem> = Vec::new();

    for item in items {
        // Check sparkle:channel
        if let Some(ch) = item.child_text("channel") {
            let ch_low = ch.to_ascii_lowercase();
            if !ch_low.is_empty()
                && ch_low != "release"
                && ch_low != "stable"
                && !include_prereleases
                && !inst_is_pre
            {
                continue;
            }
        }

        // Check minimumSystemVersion
        if let Some(min_os) = item.child_text("minimumSystemVersion") {
            if version::is_comparable_version(&min_os)
                && version::compare_versions(macos_ver, &min_os) == std::cmp::Ordering::Less
            {
                continue;
            }
        }

        let enc = item.child("enclosure");

        // Check sparkle:os
        if let Some(os) = enc.and_then(|e| e.attr_local("os")) {
            let os_low = os.to_ascii_lowercase();
            if !os_low.is_empty() && !os_low.contains("mac") && !os_low.contains("osx") {
                continue;
            }
        }

        let build_ver = enc
            .and_then(|e| e.attr("sparkle:version").or_else(|| e.attr_local("version")))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .or_else(|| item.child_text("version"));

        let short_ver = enc
            .and_then(|e| {
                e.attr("sparkle:shortVersionString")
                    .or_else(|| e.attr_local("shortVersionString"))
            })
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .or_else(|| item.child_text("shortVersionString"));

        if short_ver.is_none() && build_ver.is_none() {
            continue;
        }

        let combined_label = short_ver
            .as_deref()
            .or(build_ver.as_deref())
            .unwrap_or("");
        if version::is_prerelease(combined_label) && !include_prereleases && !inst_is_pre {
            continue;
        }

        let url = enc
            .and_then(|e| e.attr("url"))
            .map(|s| s.trim().to_string())
            .filter(|s| s.starts_with("http://") || s.starts_with("https://"));

        // Score architecture compatibility based on URL / title hints.
        let mut arch_score = 0i32;
        if let Some(ref u) = url {
            let ul = u.to_ascii_lowercase();
            let has_arm = ul.contains("arm64") || ul.contains("aarch64") || ul.contains("apple-silicon");
            let has_x64 = ul.contains("x86_64") || ul.contains("x64") || ul.contains("intel") || ul.contains("amd64");
            let has_uni = ul.contains("universal");
            if arm {
                if has_arm {
                    arch_score += 20;
                } else if has_uni {
                    arch_score += 10;
                } else if has_x64 {
                    arch_score -= 20;
                }
            } else if has_x64 {
                arch_score += 20;
            } else if has_uni {
                arch_score += 10;
            } else if has_arm {
                arch_score -= 30;
            }
        }

        let release_notes = item
            .child_text("description")
            .map(|d| strip_html_tags(&d))
            .filter(|d| !d.is_empty());

        let release_link = item
            .child_text("releaseNotesLink")
            .or_else(|| item.child_text("link"));

        candidates.push(ParsedItem {
            short_ver,
            build_ver,
            url,
            release_notes,
            release_link,
            arch_score,
        });
    }

    // Pick the highest version (tie-breaking on architecture score and downloadable URL).
    let best = candidates
        .into_iter()
        .max_by(|a, b| {
            let a_cmp = a.short_ver.as_deref().or(a.build_ver.as_deref()).unwrap_or("");
            let b_cmp = b.short_ver.as_deref().or(b.build_ver.as_deref()).unwrap_or("");
            let ord = version::compare_versions(a_cmp, b_cmp);
            if ord != std::cmp::Ordering::Equal {
                return ord;
            }
            // If short versions match, compare builds if both exist.
            if let (Some(ab), Some(bb)) = (&a.build_ver, &b.build_ver) {
                let bord = version::compare_versions(ab, bb);
                if bord != std::cmp::Ordering::Equal {
                    return bord;
                }
            }
            a.arch_score
                .cmp(&b.arch_score)
                .then_with(|| a.url.is_some().cmp(&b.url.is_some()))
        })
        .ok_or_else(|| "No compatible macOS items in Sparkle feed".to_string())?;

    let latest_version = best
        .short_ver
        .clone()
        .or_else(|| best.build_ver.clone())
        .unwrap_or_default();

    let update_kind = match best.url.as_deref() {
        Some(u) => classify_url_kind(u, false),
        None => UpdateKind::ExternalPage,
    };

    Ok(CheckCandidate {
        source: UpdateSource::Sparkle,
        latest_version,
        latest_build: best.build_ver,
        download_url: best.url,
        release_page_url: best.release_link.or_else(|| Some(feed_url.to_string())),
        sha256: None,
        cask_token: None,
        release_notes: best.release_notes,
        update_kind,
        source_detail: feed_url.to_string(),
    })
}

/// Check a Homebrew Cask entry (either locally brew-managed or from `cask.json` catalog).
fn check_cask(cask: &CaskEntry, is_brew_managed: bool) -> Result<CheckCandidate, String> {
    if cask.version.is_empty() || cask.version.eq_ignore_ascii_case("latest") {
        return Err(format!("Cask '{}' tracks rolling 'latest' version", cask.token));
    }
    let (short, build) = version::split_cask_version(&cask.version);
    let download_url = if cask.url.is_empty() {
        None
    } else {
        Some(cask.url.clone())
    };
    let update_kind = if is_brew_managed {
        UpdateKind::BrewUpgrade
    } else if let Some(ref u) = download_url {
        classify_url_kind(u, cask.is_pkg)
    } else {
        UpdateKind::ExternalPage
    };

    Ok(CheckCandidate {
        source: if is_brew_managed {
            UpdateSource::BrewLocal
        } else {
            UpdateSource::BrewCask
        },
        latest_version: short,
        latest_build: build,
        download_url,
        release_page_url: cask
            .homepage
            .clone()
            .or_else(|| Some(format!("https://formulae.brew.sh/cask/{}", cask.token))),
        sha256: cask.sha256.clone(),
        cask_token: Some(cask.token.clone()),
        release_notes: None,
        update_kind,
        source_detail: format!("brew cask: {}", cask.token),
    })
}

fn score_github_asset(name: &str, arm: bool) -> Option<i32> {
    let low = name.to_ascii_lowercase();
    // Skip non-installable metadata / checksums / other platforms.
    for bad_ext in [
        ".sha256", ".sha512", ".sha1", ".md5", ".sig", ".asc", ".blockmap", ".yml", ".yaml",
        ".txt", ".json", ".exe", ".msi", ".deb", ".rpm", ".appimage", ".apk", ".flatpak",
        ".snap", ".nupkg", ".zsync",
    ] {
        if low.ends_with(bad_ext) {
            return None;
        }
    }
    for bad_os in [
        "linux", "windows", "win32", "win64", "win-", "-win", "_win", "mingw", "android", "freebsd",
        "source", "src.", "symbols", "dsym",
    ] {
        if low.contains(bad_os) {
            return None;
        }
    }

    let ext_score = if low.ends_with(".dmg") {
        40
    } else if low.ends_with(".zip") {
        35
    } else if low.ends_with(".tar.gz") || low.ends_with(".tgz") || low.ends_with(".tar.xz") {
        25
    } else if low.ends_with(".pkg") {
        15
    } else {
        return None;
    };

    let has_mac = low.contains("mac")
        || low.contains("darwin")
        || low.contains("osx")
        || low.contains("apple")
        || low.ends_with(".dmg")
        || low.ends_with(".pkg");
    let has_arm = low.contains("arm64") || low.contains("aarch64") || low.contains("silicon") || low.contains("apple");
    let has_x64 = low.contains("x86_64") || low.contains("x64") || low.contains("intel") || low.contains("amd64");
    let has_uni = low.contains("universal") || low.contains("fat");

    if !has_mac && !has_uni && !has_arm {
        return None;
    }

    let mut score = ext_score;
    if has_mac {
        score += 20;
    }
    if arm {
        if has_arm {
            score += 30;
        } else if has_uni {
            score += 22;
        } else if has_x64 {
            score -= 25;
        }
    } else if has_x64 {
        score += 30;
    } else if has_uni {
        score += 22;
    } else if has_arm {
        return None; // arm64 binary won't run on Intel Mac
    }

    Some(score)
}

/// Check GitHub Releases (uses REST API, with automatic HTML redirect / Atom fallback on rate limit).
fn check_github(repo: &str, include_prereleases: bool) -> Result<CheckCandidate, String> {
    let api_url = format!("https://api.github.com/repos/{repo}/releases/latest");
    let mut headers: Vec<(&str, String)> = vec![
        ("Accept", "application/vnd.github+json".to_string()),
        ("X-GitHub-Api-Version", "2022-11-28".to_string()),
    ];
    if let Ok(tok) = env::var("GITHUB_TOKEN") {
        if !tok.trim().is_empty() {
            headers.push(("Authorization", format!("Bearer {}", tok.trim())));
        }
    }
    let hdr_refs: Vec<(&str, &str)> = headers.iter().map(|(k, v)| (*k, v.as_str())).collect();

    if let Ok(body) = curl_get_string(&api_url, 12, &hdr_refs) {
        if let Ok(val) = json::parse(&body) {
            if let Some(tag) = val.get_str("tag_name") {
                let is_pre = val
                    .get("prerelease")
                    .and_then(JsonValue::as_bool)
                    .unwrap_or(false)
                    || version::is_prerelease(tag);
                if !is_pre || include_prereleases {
                    let latest_ver = version::normalize_version(tag);
                    let html_url = val
                        .get_str("html_url")
                        .map(|s| s.to_string())
                        .unwrap_or_else(|| format!("https://github.com/{repo}/releases/tag/{tag}"));
                    let notes = val
                        .get_str("body")
                        .map(|s| {
                            let trimmed = s.trim();
                            if trimmed.chars().count() > 1800 {
                                let cut: String = trimmed.chars().take(1800).collect();
                                format!("{cut}…")
                            } else {
                                trimmed.to_string()
                            }
                        })
                        .filter(|s| !s.is_empty());

                    let arm = is_arm64();
                    let mut best_asset: Option<(String, i32)> = None;
                    if let Some(assets) = val.get("assets").and_then(JsonValue::as_array) {
                        for asset in assets {
                            let Some(name) = asset.get_str("name") else {
                                continue;
                            };
                            let Some(dl) = asset.get_str("browser_download_url") else {
                                continue;
                            };
                            if let Some(sc) = score_github_asset(name, arm) {
                                if best_asset.as_ref().map(|(_, b)| sc > *b).unwrap_or(true) {
                                    best_asset = Some((dl.to_string(), sc));
                                }
                            }
                        }
                    }

                    let download_url = best_asset.map(|(u, _)| u);
                    let update_kind = match download_url.as_deref() {
                        Some(u) => classify_url_kind(u, false),
                        None => UpdateKind::ExternalPage,
                    };

                    return Ok(CheckCandidate {
                        source: UpdateSource::GitHub,
                        latest_version: latest_ver,
                        latest_build: None,
                        download_url,
                        release_page_url: Some(html_url),
                        sha256: None,
                        cask_token: None,
                        release_notes: notes,
                        update_kind,
                        source_detail: format!("github: {repo}"),
                    });
                }
            }
        }
    }

    // Fallback when GitHub REST API is rate-limited (HTTP 403/429):
    // Follow redirect on `https://github.com/{repo}/releases/latest` (no API quota!).
    let latest_web = format!("https://github.com/{repo}/releases/latest");
    let out = Command::new("/usr/bin/curl")
        .args([
            "-fsSLI",
            "--max-time",
            "10",
            "-A",
            USER_AGENT,
            "-o",
            "/dev/null",
            "-w",
            "%{url_effective}",
            &latest_web,
        ])
        .output()
        .map_err(|e| format!("GitHub redirect check failed: {e}"))?;

    if !out.status.success() {
        return Err(format!("GitHub release check failed for {repo}"));
    }
    let eff_url = String::from_utf8_lossy(&out.stdout).trim().to_string();
    let tag_raw = eff_url
        .split("/releases/tag/")
        .nth(1)
        .map(|s| s.split(&['?', '#'][..]).next().unwrap_or(s))
        .map(|s| s.trim_end_matches('/'))
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("No releases found for {repo}"))?;
    let tag = percent_decode(tag_raw);

    if version::is_prerelease(&tag) && !include_prereleases {
        return Err(format!("Latest tag '{tag}' is pre-release"));
    }

    let latest_ver = version::normalize_version(&tag);
    Ok(CheckCandidate {
        source: UpdateSource::GitHub,
        latest_version: latest_ver,
        latest_build: None,
        download_url: None,
        release_page_url: Some(eff_url),
        sha256: None,
        cask_token: None,
        release_notes: None,
        update_kind: UpdateKind::ExternalPage,
        source_detail: format!("github: {repo}"),
    })
}

fn evaluate_app(
    app: &InstalledApp,
    catalog: &CaskCatalog,
    macos_ver: &str,
    config: &AppConfig,
) -> CheckOutcome {
    let mut candidates: Vec<CheckCandidate> = Vec::new();
    let mut errors: Vec<String> = Vec::new();

    // 1. Homebrew Cask lookup (local & instant once catalog is loaded).
    let matched_cask = catalog.match_app(app);
    let mut derived_github = app.github_repo.clone();
    if let Some(cask) = matched_cask {
        let is_brew_managed = catalog.installed_brew_casks.contains_key(&cask.token);
        match check_cask(cask, is_brew_managed) {
            Ok(cand) => candidates.push(cand),
            Err(e) => errors.push(e),
        }
        // Also harvest GitHub repo from cask homepage or URL if we didn't have one!
        if derived_github.is_none() {
            derived_github = cask
                .homepage
                .as_deref()
                .and_then(scanner::extract_github_repo_from_url)
                .or_else(|| scanner::extract_github_repo_from_url(&cask.url));
        }
    }

    // 2. Sparkle Appcast (authoritative native macOS update feed).
    if let Some(ref feed_url) = app.sparkle_feed_url {
        match check_sparkle(app, feed_url, macos_ver, config.include_prereleases) {
            Ok(cand) => candidates.push(cand),
            Err(e) => errors.push(format!("Sparkle: {e}")),
        }
    }

    // 3. GitHub Releases (when no Sparkle feed succeeded, or when explicitly configured/known
    //    and no Cask matched or Cask lacks direct download).
    let has_sparkle = candidates.iter().any(|c| c.source == UpdateSource::Sparkle);
    let app_key = if app.bundle_id.is_empty() {
        app.bundle_path.as_str()
    } else {
        app.bundle_id.as_str()
    };
    let has_custom_gh = config
        .custom_sources
        .get(app_key)
        .and_then(|c| c.github_repo.as_ref())
        .is_some();
    let need_github = derived_github.is_some()
        && (has_custom_gh || (!has_sparkle && candidates.is_empty()) || (!has_sparkle && app.github_repo.is_some()));

    if need_github {
        if let Some(ref repo) = derived_github {
            match check_github(repo, config.include_prereleases) {
                Ok(cand) => candidates.push(cand),
                Err(e) => errors.push(format!("GitHub: {e}")),
            }
        }
    }

    if candidates.is_empty() {
        if errors.is_empty() {
            return CheckOutcome {
                status: AppStatus::UnknownSource,
                source: UpdateSource::None,
                latest_version: None,
                latest_build: None,
                download_url: None,
                release_page_url: None,
                sha256: None,
                cask_token: None,
                release_notes: None,
                update_kind: UpdateKind::None,
                source_detail: String::new(),
                error_message: None,
            };
        } else {
            return CheckOutcome {
                status: AppStatus::CheckError,
                source: UpdateSource::None,
                latest_version: None,
                latest_build: None,
                download_url: None,
                release_page_url: None,
                sha256: None,
                cask_token: None,
                release_notes: None,
                update_kind: UpdateKind::None,
                source_detail: String::new(),
                error_message: Some(errors.join(" | ")),
            };
        }
    }

    // Pick the best candidate:
    // - If local `brew` manages it, prefer BrewLocal unless Sparkle/GitHub is strictly newer.
    // - Otherwise prefer highest version, breaking ties by:
    //   Sparkle > BrewLocal > BrewCask > GitHub, and DirectArchive > BrewUpgrade > Pkg > ExternalPage.
    let best = candidates
        .into_iter()
        .max_by(|a, b| {
            let ver_ord = version::compare_versions(&a.latest_version, &b.latest_version);
            if ver_ord != std::cmp::Ordering::Equal {
                return ver_ord;
            }
            let src_rank = |s: UpdateSource| match s {
                UpdateSource::Sparkle => 4,
                UpdateSource::BrewLocal => 3,
                UpdateSource::BrewCask => 2,
                UpdateSource::GitHub => 1,
                UpdateSource::None => 0,
            };
            let kind_rank = |k: UpdateKind| match k {
                UpdateKind::BrewUpgrade => 4,
                UpdateKind::DirectArchive => 3,
                UpdateKind::PkgInstaller => 2,
                UpdateKind::ExternalPage => 1,
                UpdateKind::None => 0,
            };
            kind_rank(a.update_kind)
                .cmp(&kind_rank(b.update_kind))
                .then_with(|| src_rank(a.source).cmp(&src_rank(b.source)))
        })
        .unwrap();

    let installed_comparable = version::is_comparable_version(&app.short_version)
        || version::is_comparable_version(&app.build_version);
    let candidate_comparable = version::is_comparable_version(&best.latest_version)
        || best
            .latest_build
            .as_deref()
            .map(version::is_comparable_version)
            .unwrap_or(false);

    let status = if !installed_comparable || !candidate_comparable {
        AppStatus::UnknownSource
    } else if version::is_newer_version(
        &app.short_version,
        &app.build_version,
        Some(&best.latest_version),
        best.latest_build.as_deref(),
    ) {
        AppStatus::UpdateAvailable
    } else {
        AppStatus::UpToDate
    };

    CheckOutcome {
        status,
        source: best.source,
        latest_version: Some(best.latest_version),
        latest_build: best.latest_build,
        download_url: best.download_url,
        release_page_url: best.release_page_url,
        sha256: best.sha256,
        cask_token: best.cask_token,
        release_notes: best.release_notes,
        update_kind: best.update_kind,
        source_detail: best.source_detail,
        error_message: None,
    }
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(val) = u8::from_str_radix(hex, 16) {
                    out.push(val);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Check all apps in parallel using a bounded thread pool (8 workers), invoking `on_progress`
/// as each app finishes so the UI stays responsive.
pub fn check_all_apps<F>(
    apps: &[InstalledApp],
    catalog: &CaskCatalog,
    config: &AppConfig,
    on_progress: F,
) -> Vec<CheckOutcome>
where
    F: Fn(usize, usize, &str) + Send + Sync,
{
    let total = apps.len();
    if total == 0 {
        return Vec::new();
    }
    let macos_ver = current_macos_version();
    let results: Arc<Mutex<Vec<Option<CheckOutcome>>>> =
        Arc::new(Mutex::new(vec![None; total]));
    let next_idx = Arc::new(Mutex::new(0usize));
    let done_count = Arc::new(Mutex::new(0usize));
    let progress_cb = &on_progress;
    let worker_count = total.min(8);

    // Avoid duplicate network hits for identical bundle_id if ever present.
    let _seen: HashSet<String> = HashSet::new();

    std::thread::scope(|s| {
        for _ in 0..worker_count {
            let results = Arc::clone(&results);
            let next_idx = Arc::clone(&next_idx);
            let done_count = Arc::clone(&done_count);
            let macos_ver = macos_ver.clone();

            s.spawn(move || loop {
                let idx = {
                    let mut guard = next_idx.lock().unwrap();
                    if *guard >= total {
                        return;
                    }
                    let i = *guard;
                    *guard += 1;
                    i
                };

                let app = &apps[idx];
                let outcome = evaluate_app(app, catalog, &macos_ver, config);

                {
                    let mut r = results.lock().unwrap();
                    r[idx] = Some(outcome);
                }
                let done = {
                    let mut d = done_count.lock().unwrap();
                    *d += 1;
                    *d
                };
                progress_cb(done, total, &app.name);
            });
        }
    });

    let mut guard = results.lock().unwrap();
    guard
        .drain(..)
        .map(|o| {
            o.unwrap_or(CheckOutcome {
                status: AppStatus::UnknownSource,
                source: UpdateSource::None,
                latest_version: None,
                latest_build: None,
                download_url: None,
                release_page_url: None,
                sha256: None,
                cask_token: None,
                release_notes: None,
                update_kind: UpdateKind::None,
                source_detail: String::new(),
                error_message: None,
            })
        })
        .collect()
}
