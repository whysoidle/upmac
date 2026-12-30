//! Persistent user configuration stored in `~/Library/Application Support/UpMac/config.json`.

use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs;
use std::path::PathBuf;

use crate::json::{self, JsonValue};

#[derive(Debug, Clone, Default)]
pub struct CustomSource {
    pub github_repo: Option<String>,
    pub sparkle_url: Option<String>,
    pub cask_token: Option<String>,
}

#[derive(Debug, Clone)]
pub struct AppConfig {
    /// Background check interval in hours (0 = manual only).
    pub check_interval_hours: u32,
    pub notify_on_updates: bool,
    pub include_prereleases: bool,
    /// Theme mode: 0 = System, 1 = Light, 2 = Dark
    pub theme_mode: u32,
    pub ignored_bundle_ids: BTreeSet<String>,
    pub custom_sources: BTreeMap<String, CustomSource>,
}

impl Default for AppConfig {
    fn default() -> Self {
        Self {
            check_interval_hours: 6,
            notify_on_updates: true,
            include_prereleases: false,
            theme_mode: 0,
            ignored_bundle_ids: BTreeSet::new(),
            custom_sources: BTreeMap::new(),
        }
    }
}

pub fn app_support_dir() -> PathBuf {
    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    PathBuf::from(home)
        .join("Library")
        .join("Application Support")
        .join("UpMac")
}

pub fn cache_dir() -> PathBuf {
    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    PathBuf::from(home)
        .join("Library")
        .join("Caches")
        .join("UpMac")
}

pub fn config_path() -> PathBuf {
    app_support_dir().join("config.json")
}

impl AppConfig {
    pub fn load() -> Self {
        let path = config_path();
        let Ok(raw) = fs::read_to_string(&path) else {
            return Self::default();
        };
        let Ok(val) = json::parse(&raw) else {
            return Self::default();
        };

        let mut cfg = Self::default();
        if let Some(h) = val.get("check_interval_hours").and_then(JsonValue::as_u64) {
            cfg.check_interval_hours = h.min(168) as u32;
        }
        if let Some(n) = val.get("notify_on_updates").and_then(JsonValue::as_bool) {
            cfg.notify_on_updates = n;
        }
        if let Some(p) = val.get("include_prereleases").and_then(JsonValue::as_bool) {
            cfg.include_prereleases = p;
        }
        if let Some(t) = val.get_str("theme") {
            cfg.theme_mode = match t {
                "light" => 1,
                "dark" => 2,
                _ => 0,
            };
        }
        if let Some(arr) = val.get("ignored_bundle_ids").and_then(JsonValue::as_array) {
            for item in arr {
                if let Some(s) = item.as_str() {
                    if !s.trim().is_empty() {
                        cfg.ignored_bundle_ids.insert(s.trim().to_string());
                    }
                }
            }
        }
        if let Some(obj) = val.get("custom_sources").and_then(JsonValue::as_object) {
            for (bid, entry) in obj {
                let cs = CustomSource {
                    github_repo: entry
                        .get_str("github_repo")
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty()),
                    sparkle_url: entry
                        .get_str("sparkle_url")
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty()),
                    cask_token: entry
                        .get_str("cask_token")
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty()),
                };
                if cs.github_repo.is_some() || cs.sparkle_url.is_some() || cs.cask_token.is_some() {
                    cfg.custom_sources.insert(bid.clone(), cs);
                }
            }
        }
        cfg
    }

    pub fn save(&self) -> Result<(), String> {
        let dir = app_support_dir();
        fs::create_dir_all(&dir).map_err(|e| format!("Failed to create config dir: {e}"))?;

        let mut out = String::new();
        out.push_str("{\n");
        out.push_str(&format!(
            "  \"check_interval_hours\": {},\n",
            self.check_interval_hours
        ));
        out.push_str(&format!(
            "  \"notify_on_updates\": {},\n",
            self.notify_on_updates
        ));
        out.push_str(&format!(
            "  \"include_prereleases\": {},\n",
            self.include_prereleases
        ));
        let theme_str = match self.theme_mode {
            1 => "light",
            2 => "dark",
            _ => "system",
        };
        out.push_str(&format!("  \"theme\": \"{}\",\n", theme_str));

        out.push_str("  \"ignored_bundle_ids\": [");
        for (i, bid) in self.ignored_bundle_ids.iter().enumerate() {
            if i > 0 {
                out.push_str(", ");
            }
            out.push_str(&json::escape_string(bid));
        }
        out.push_str("],\n");

        out.push_str("  \"custom_sources\": {");
        if !self.custom_sources.is_empty() {
            out.push('\n');
            for (i, (bid, cs)) in self.custom_sources.iter().enumerate() {
                out.push_str("    ");
                out.push_str(&json::escape_string(bid));
                out.push_str(": {");
                let mut fields = Vec::new();
                if let Some(ref gh) = cs.github_repo {
                    fields.push(format!("\"github_repo\": {}", json::escape_string(gh)));
                }
                if let Some(ref sp) = cs.sparkle_url {
                    fields.push(format!("\"sparkle_url\": {}", json::escape_string(sp)));
                }
                if let Some(ref ck) = cs.cask_token {
                    fields.push(format!("\"cask_token\": {}", json::escape_string(ck)));
                }
                out.push_str(&fields.join(", "));
                out.push('}');
                if i + 1 < self.custom_sources.len() {
                    out.push(',');
                }
                out.push('\n');
            }
            out.push_str("  ");
        }
        out.push_str("}\n}\n");

        let path = config_path();
        fs::write(&path, out).map_err(|e| format!("Failed to write {}: {e}", path.display()))
    }
}
