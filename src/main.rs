mod bridge;
mod checkers;
mod config;
mod engine;
mod json;
mod scanner;
mod updater;
mod version;
mod xml;

use std::env;
use std::io::{self, Write};

use checkers::{AppStatus, UpdateKind};
use engine::UpMacEngine;

const VERSION: &str = env!("CARGO_PKG_VERSION");
const BUILD: &str = env!("UPMAC_BUILD");

fn print_help() {
    println!(
        "UpMac v{VERSION} (build {BUILD}) — обновление macOS-приложений не из App Store\n\
         \n\
         Использование:\n\
           upmac                   Запустить оконное приложение (по умолчанию)\n\
           upmac --list            Показать установленные сторонние приложения (офлайн)\n\
           upmac --check           Проверить обновления (Sparkle, Homebrew Cask, GitHub)\n\
           upmac --refresh         Сбросить кэш каталога Homebrew Cask при --check\n\
           upmac --update <ИМЯ>    Обновить конкретное приложение по имени или Bundle ID\n\
           upmac --update-all      Автоматически обновить все доступные приложения\n\
           upmac --version         Показать версию\n\
           upmac --help            Показать эту справку"
    );
}

fn run_list() {
    let eng = UpMacEngine::new();
    let snap = eng.snapshot();
    println!(
        "Найдено сторонних приложений: {}  (скрыто из App Store: {}, системных: {})\n",
        snap.apps.len(),
        snap.app_store_count,
        snap.system_count
    );
    println!(
        "{:<28}  {:<14}  {:<36}  {}",
        "ПРИЛОЖЕНИЕ", "ВЕРСИЯ", "BUNDLE ID", "ЛОКАЛЬНЫЕ ИСТОЧНИКИ"
    );
    println!("{}", "-".repeat(100));
    for app in &snap.apps {
        let mut hints = Vec::new();
        if app.sparkle_feed_url.is_some() {
            hints.push("Sparkle");
        }
        if let Some(ref gh) = app.github_repo {
            hints.push(gh.as_str());
        }
        let ver = if app.current_version.is_empty() {
            "—"
        } else {
            app.current_version.as_str()
        };
        println!(
            "{:<28}  {:<14}  {:<36}  {}",
            truncate(&app.name, 28),
            truncate(ver, 14),
            truncate(&app.bundle_id, 36),
            hints.join(", ")
        );
    }
}

fn run_check(force_refresh: bool, update_target: Option<&str>, update_all: bool) {
    let mut eng = UpMacEngine::new();
    eprint!("Проверка обновлений...");
    let _ = io::stderr().flush();
    eng.check_all(force_refresh, |done, total, label| {
        eprint!("\r\x1b[2K[{done}/{total}] {label}");
        let _ = io::stderr().flush();
    });
    eprintln!("\r\x1b[2KГотово.");

    let snap = eng.snapshot();
    println!(
        "\nСторонних: {} | Обновлений: {} (авто: {}) | Актуально: {} | Без источника: {} | App Store скрыто: {}\n",
        snap.apps.len(),
        snap.updates_count,
        snap.auto_updates_count,
        snap.up_to_date_count,
        snap.unknown_count,
        snap.app_store_count
    );

    println!(
        "{:<26}  {:<13}  {:<13}  {:<8}  {:<12}  {}",
        "ПРИЛОЖЕНИЕ", "ТЕКУЩАЯ", "НОВАЯ", "ИСТОЧНИК", "СПОСОБ", "СТАТУС"
    );
    println!("{}", "-".repeat(98));

    for app in &snap.apps {
        if app.is_ignored {
            continue;
        }
        let status_str = match app.status {
            AppStatus::UpdateAvailable => "ДОСТУПНО ОБНОВЛЕНИЕ",
            AppStatus::UpToDate => "актуально",
            AppStatus::Updated => "обновлено",
            AppStatus::UnknownSource => "нет источника",
            AppStatus::CheckError => "ошибка проверки",
            AppStatus::Updating => "обновляется",
        };
        let kind_str = match app.update_kind {
            UpdateKind::BrewUpgrade => "brew",
            UpdateKind::DirectArchive => "авто (.app)",
            UpdateKind::PkgInstaller => ".pkg",
            UpdateKind::ExternalPage => "ссылка",
            UpdateKind::None => "—",
        };
        let cur = if app.current_version.is_empty() {
            "—"
        } else {
            app.current_version.as_str()
        };
        let lat = app.latest_version.as_deref().unwrap_or("—");

        println!(
            "{:<26}  {:<13}  {:<13}  {:<8}  {:<12}  {}",
            truncate(&app.name, 26),
            truncate(cur, 13),
            truncate(lat, 13),
            app.source.label(),
            kind_str,
            status_str
        );
    }

    if let Some(query) = update_target {
        let q_low = query.to_lowercase();
        let target_id = eng
            .apps
            .iter()
            .find(|a| {
                a.name.to_lowercase() == q_low
                    || a.bundle_id.to_lowercase() == q_low
                    || a.name.to_lowercase().contains(&q_low)
            })
            .map(|a| a.id.clone());

        match target_id {
            Some(id) => {
                println!("\nОбновление {id}...");
                let res = eng.update_one_blocking(&id, |stage| {
                    println!("  -> {stage}");
                });
                println!("Результат: {}", res.message);
            }
            None => {
                eprintln!("\nПриложение '{query}' не найдено.");
            }
        }
    } else if update_all {
        let ids: Vec<String> = eng
            .apps
            .iter()
            .filter(|a| {
                !a.is_ignored
                    && a.status == AppStatus::UpdateAvailable
                    && matches!(a.update_kind, UpdateKind::DirectArchive | UpdateKind::BrewUpgrade)
            })
            .map(|a| a.id.clone())
            .collect();

        if ids.is_empty() {
            println!("\nНет приложений для автоматического обновления.");
            return;
        }
        println!("\nЗапуск автоматического обновления ({} шт.):", ids.len());
        for id in ids {
            println!("• {id}");
            let res = eng.update_one_blocking(&id, |stage| {
                println!("    {stage}");
            });
            println!("    {}", if res.ok { format!("✓ {}", res.message) } else { format!("✗ {}", res.message) });
        }
    }
}

fn truncate(s: &str, max_chars: usize) -> String {
    if s.chars().count() <= max_chars {
        s.to_string()
    } else {
        let cut: String = s.chars().take(max_chars.saturating_sub(1)).collect();
        format!("{cut}…")
    }
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let mut list_only = false;
    let mut check_only = false;
    let mut force_refresh = false;
    let mut update_all = false;
    let mut update_target: Option<String> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--help" | "-h" => {
                print_help();
                return;
            }
            "--version" | "-V" => {
                println!("upmac {VERSION} (build {BUILD})");
                return;
            }
            "--list" => list_only = true,
            "--check" => check_only = true,
            "--refresh" => force_refresh = true,
            "--update-all" => {
                check_only = true;
                update_all = true;
            }
            "--update" => {
                check_only = true;
                if let Some(val) = args.get(i + 1) {
                    update_target = Some(val.clone());
                    i += 1;
                }
            }
            _ => {}
        }
        i += 1;
    }

    if list_only {
        run_list();
    } else if check_only {
        run_check(force_refresh, update_target.as_deref(), update_all);
    } else {
        unsafe {
            bridge::upmac_run_app();
        }
    }
}
