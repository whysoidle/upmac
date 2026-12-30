//! Stateful application engine orchestrating scanning, concurrent checking,
//! config persistence, and safe updates.

use std::collections::HashMap;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::checkers::{self, AppStatus, UpdateKind, UpdateSource};
use crate::config::{AppConfig, CustomSource};
use crate::scanner::{self, InstalledApp};
use crate::updater::{self, UpdateRequest, UpdateResult};

#[derive(Debug, Clone)]
pub struct AppRecord {
    pub id: String, // bundle_id if present, else bundle_path
    pub name: String,
    pub app_filename: String,
    pub bundle_path: String,
    pub bundle_id: String,
    pub current_version: String,
    pub current_build: String,
    pub latest_version: Option<String>,
    pub latest_build: Option<String>,
    pub status: AppStatus,
    pub source: UpdateSource,
    pub update_kind: UpdateKind,
    pub download_url: Option<String>,
    pub release_page_url: Option<String>,
    pub sha256: Option<String>,
    pub cask_token: Option<String>,
    pub github_repo: Option<String>,
    pub sparkle_feed_url: Option<String>,
    pub release_notes: Option<String>,
    pub source_detail: String,
    pub status_message: String,
    pub is_ignored: bool,
}

#[derive(Debug, Clone)]
pub struct EngineSnapshot {
    pub apps: Vec<AppRecord>,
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

pub struct UpMacEngine {
    pub config: AppConfig,
    pub apps: Vec<AppRecord>,
    pub app_store_count: usize,
    pub system_count: usize,
    pub last_check_epoch: u64,
}

impl UpMacEngine {
    pub fn new() -> Self {
        let config = AppConfig::load();
        let mut engine = Self {
            config,
            apps: Vec::new(),
            app_store_count: 0,
            system_count: 0,
            last_check_epoch: 0,
        };
        engine.scan_local_only();
        engine
    }

    /// Fast offline scan of installed non-App-Store applications (populates UI immediately).
    pub fn scan_local_only(&mut self) {
        let report = scanner::scan_installed_apps(&self.config);
        self.app_store_count = report.app_store_count;
        self.system_count = report.system_count;

        // Preserve any previous check results for unchanged apps.
        let prev_by_path: HashMap<String, AppRecord> = self
            .apps
            .drain(..)
            .map(|r| (r.bundle_path.clone(), r))
            .collect();

        self.apps = report
            .apps
            .into_iter()
            .map(|inst| {
                if let Some(mut old) = prev_by_path.get(&inst.bundle_path).cloned() {
                    old.name = inst.name;
                    old.current_version = inst.short_version;
                    old.current_build = inst.build_version;
                    old.is_ignored = inst.is_ignored;
                    old.sparkle_feed_url = inst.sparkle_feed_url;
                    old.github_repo = inst.github_repo;
                    return old;
                }
                Self::record_from_installed(inst)
            })
            .collect();
    }

    fn record_from_installed(inst: InstalledApp) -> AppRecord {
        let id = if inst.bundle_id.is_empty() {
            inst.bundle_path.clone()
        } else {
            inst.bundle_id.clone()
        };
        let initial_source = if inst.sparkle_feed_url.is_some() {
            UpdateSource::Sparkle
        } else if inst.github_repo.is_some() {
            UpdateSource::GitHub
        } else {
            UpdateSource::None
        };
        AppRecord {
            id,
            name: inst.name,
            app_filename: inst.app_filename,
            bundle_path: inst.bundle_path,
            bundle_id: inst.bundle_id,
            current_version: inst.short_version,
            current_build: inst.build_version,
            latest_version: None,
            latest_build: None,
            status: AppStatus::UnknownSource,
            source: initial_source,
            update_kind: UpdateKind::None,
            download_url: None,
            release_page_url: None,
            sha256: None,
            cask_token: inst.cask_token_override,
            github_repo: inst.github_repo,
            sparkle_feed_url: inst.sparkle_feed_url,
            release_notes: None,
            source_detail: String::new(),
            status_message: String::new(),
            is_ignored: inst.is_ignored,
        }
    }

    /// Full scan + parallel network check across Sparkle, Homebrew Cask, and GitHub Releases.
    pub fn check_all<F>(&mut self, force_refresh_catalog: bool, on_progress: F)
    where
        F: Fn(usize, usize, &str) + Send + Sync,
    {
        on_progress(0, 1, "Сканирование /Applications...");
        let report = scanner::scan_installed_apps(&self.config);
        self.app_store_count = report.app_store_count;
        self.system_count = report.system_count;

        on_progress(0, report.apps.len().max(1), "Загрузка каталога Homebrew Cask...");
        let catalog = checkers::load_cask_catalog(force_refresh_catalog);

        let outcomes = checkers::check_all_apps(&report.apps, &catalog, &self.config, on_progress);

        self.apps = report
            .apps
            .into_iter()
            .zip(outcomes)
            .map(|(inst, out)| {
                let mut rec = Self::record_from_installed(inst);
                rec.status = out.status;
                rec.source = out.source;
                rec.latest_version = out.latest_version;
                rec.latest_build = out.latest_build;
                rec.download_url = out.download_url;
                rec.release_page_url = out.release_page_url;
                rec.sha256 = out.sha256;
                rec.cask_token = out.cask_token;
                rec.release_notes = out.release_notes;
                rec.update_kind = out.update_kind;
                rec.source_detail = out.source_detail;
                rec.status_message = out.error_message.unwrap_or_default();
                rec
            })
            .collect();

        // Sort: updates available first, then up-to-date, then unknown/errors, alphabetically within each.
        self.apps.sort_by(|a, b| {
            let rank = |r: &AppRecord| match r.status {
                AppStatus::UpdateAvailable => 0,
                AppStatus::Updating => 0,
                AppStatus::Updated => 1,
                AppStatus::UpToDate => 2,
                AppStatus::CheckError => 3,
                AppStatus::UnknownSource => 4,
            };
            a.is_ignored
                .cmp(&b.is_ignored)
                .then_with(|| rank(a).cmp(&rank(b)))
                .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
        });

        self.last_check_epoch = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
    }

    pub fn build_update_request(&self, id: &str) -> Option<UpdateRequest> {
        let rec = self.apps.iter().find(|a| a.id == id || a.bundle_path == id)?;
        Some(UpdateRequest {
            app_name: rec.name.clone(),
            app_filename: rec.app_filename.clone(),
            bundle_path: rec.bundle_path.clone(),
            bundle_id: rec.bundle_id.clone(),
            current_version: rec.current_version.clone(),
            latest_version: rec
                .latest_version
                .clone()
                .unwrap_or_else(|| rec.current_version.clone()),
            update_kind: rec.update_kind,
            download_url: rec.download_url.clone(),
            release_page_url: rec.release_page_url.clone(),
            sha256: rec.sha256.clone(),
            cask_token: rec.cask_token.clone(),
        })
    }

    pub fn apply_update_result(&mut self, id: &str, res: &UpdateResult) {
        if let Some(rec) = self.apps.iter_mut().find(|a| a.id == id || a.bundle_path == id) {
            rec.status_message = res.message.clone();
            if res.ok && res.installed_in_place {
                // Re-read Info.plist so the displayed version matches the actual disk bundle!
                let plist_path = std::path::Path::new(&rec.bundle_path).join("Contents/Info.plist");
                if let Some(plist) = scanner::read_plist_json(&plist_path) {
                    if let Some(v) = plist.get_str("CFBundleShortVersionString") {
                        rec.current_version = v.to_string();
                    }
                    if let Some(b) = plist.get_str("CFBundleVersion") {
                        rec.current_build = b.to_string();
                    }
                } else if let Some(ref lv) = rec.latest_version {
                    rec.current_version = lv.clone();
                }
                rec.status = AppStatus::Updated;
            }
        }
    }

    pub fn set_ignored(&mut self, app_id: &str, ignored: bool) -> Result<(), String> {
        if app_id.is_empty() {
            return Err("Некорректный идентификатор приложения".to_string());
        }
        if ignored {
            self.config.ignored_bundle_ids.insert(app_id.to_string());
        } else {
            self.config.ignored_bundle_ids.remove(app_id);
        }
        for app in &mut self.apps {
            if app.id == app_id || app.bundle_id == app_id {
                app.is_ignored = ignored;
            }
        }
        self.config.save()
    }

    pub fn set_custom_github(&mut self, app_id: &str, repo: &str) -> Result<(), String> {
        if app_id.is_empty() {
            return Err("Некорректный идентификатор приложения".to_string());
        }
        let cleaned = repo
            .trim()
            .trim_start_matches("https://github.com/")
            .trim_start_matches("http://github.com/")
            .trim_end_matches('/')
            .trim_end_matches(".git")
            .to_string();

        if cleaned.is_empty() {
            if let Some(entry) = self.config.custom_sources.get_mut(app_id) {
                entry.github_repo = None;
            }
        } else {
            if !cleaned.contains('/') {
                return Err("Формат репозитория: owner/repo (например, iina/iina)".to_string());
            }
            let entry = self
                .config
                .custom_sources
                .entry(app_id.to_string())
                .or_insert_with(CustomSource::default);
            entry.github_repo = Some(cleaned.clone());
        }
        self.config.save()
    }

    pub fn set_settings(
        &mut self,
        interval_hours: u32,
        notify: bool,
        include_prereleases: bool,
        theme_mode: u32,
    ) -> Result<(), String> {
        self.config.check_interval_hours = interval_hours;
        self.config.notify_on_updates = notify;
        self.config.include_prereleases = include_prereleases;
        self.config.theme_mode = theme_mode.min(2);
        self.config.save()
    }

    pub fn update_one_blocking<F>(&mut self, id: &str, on_stage: F) -> UpdateResult
    where
        F: Fn(&str),
    {
        let Some(req) = self.build_update_request(id) else {
            return UpdateResult {
                ok: false,
                installed_in_place: false,
                message: "Приложение не найдено".to_string(),
            };
        };
        let res = updater::perform_update(&req, on_stage);
        self.apply_update_result(id, &res);
        res
    }

    pub fn snapshot(&self) -> EngineSnapshot {
        let mut updates_count = 0;
        let mut auto_updates_count = 0;
        let mut up_to_date_count = 0;
        let mut unknown_count = 0;
        let mut ignored_count = 0;

        for app in &self.apps {
            if app.is_ignored {
                ignored_count += 1;
                continue;
            }
            match app.status {
                AppStatus::UpdateAvailable => {
                    updates_count += 1;
                    if matches!(
                        app.update_kind,
                        UpdateKind::DirectArchive | UpdateKind::BrewUpgrade
                    ) {
                        auto_updates_count += 1;
                    }
                }
                AppStatus::UpToDate | AppStatus::Updated => up_to_date_count += 1,
                AppStatus::UnknownSource | AppStatus::CheckError => unknown_count += 1,
                AppStatus::Updating => updates_count += 1,
            }
        }

        EngineSnapshot {
            apps: self.apps.clone(),
            app_store_count: self.app_store_count,
            system_count: self.system_count,
            updates_count,
            auto_updates_count,
            up_to_date_count,
            unknown_count,
            ignored_count,
            last_check_epoch: self.last_check_epoch,
            check_interval_hours: self.config.check_interval_hours,
            notify_on_updates: self.config.notify_on_updates,
            include_prereleases: self.config.include_prereleases,
            theme_mode: self.config.theme_mode,
        }
    }
}
