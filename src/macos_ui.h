#ifndef UPMAC_MACOS_UI_H
#define UPMAC_MACOS_UI_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

/* Matches Rust UpdateSource enum */
#define UPMAC_SOURCE_NONE       0
#define UPMAC_SOURCE_SPARKLE    1
#define UPMAC_SOURCE_BREW_LOCAL 2
#define UPMAC_SOURCE_BREW_CASK  3
#define UPMAC_SOURCE_GITHUB     4

/* Matches Rust UpdateKind enum */
#define UPMAC_KIND_NONE           0
#define UPMAC_KIND_DIRECT_ARCHIVE 1
#define UPMAC_KIND_BREW_UPGRADE   2
#define UPMAC_KIND_PKG_INSTALLER  3
#define UPMAC_KIND_EXTERNAL_PAGE  4

/* Matches Rust AppStatus enum */
#define UPMAC_STATUS_UP_TO_DATE       0
#define UPMAC_STATUS_UPDATE_AVAILABLE 1
#define UPMAC_STATUS_UNKNOWN_SOURCE   2
#define UPMAC_STATUS_CHECK_ERROR      3
#define UPMAC_STATUS_UPDATING         4
#define UPMAC_STATUS_UPDATED          5

typedef struct {
    char    *id;
    char    *name;
    char    *bundle_path;
    char    *bundle_id;
    char    *current_version;
    char    *current_build;
    char    *latest_version;    /* NULL if unknown */
    char    *latest_build;      /* NULL if unknown */
    uint32_t status;
    uint32_t source;
    uint32_t update_kind;
    char    *download_url;      /* NULL if none */
    char    *release_page_url;  /* NULL if none */
    char    *github_repo;       /* NULL if none */
    char    *cask_token;        /* NULL if none */
    char    *release_notes;     /* NULL if none */
    char    *source_detail;
    char    *status_message;
    bool     is_ignored;
} CAppItem;

typedef struct {
    size_t    app_count;
    CAppItem *apps;
    size_t    app_store_count;
    size_t    system_count;
    size_t    updates_count;
    size_t    auto_updates_count;
    size_t    up_to_date_count;
    size_t    unknown_count;
    size_t    ignored_count;
    uint64_t  last_check_epoch;
    uint32_t  check_interval_hours;
    bool      notify_on_updates;
    bool      include_prereleases;
    uint32_t  theme_mode; /* 0 = System, 1 = Light, 2 = Dark */
} CAppSnapshot;

typedef struct {
    bool  ok;
    bool  installed_in_place;
    char *message;
} CActionResult;

typedef void (*UpMacProgressCallback)(size_t done, size_t total, const char *label, void *ctx);
typedef void (*UpMacStageCallback)(const char *stage, void *ctx);

/* Implemented in Rust (src/bridge.rs) */
CAppSnapshot *upmac_get_snapshot(void);
CAppSnapshot *upmac_check_all(bool force_refresh_catalog, UpMacProgressCallback cb, void *ctx);
void          upmac_free_snapshot(CAppSnapshot *snapshot);
CActionResult upmac_update_app(const char *app_id, UpMacStageCallback cb, void *ctx);
CActionResult upmac_set_ignored(const char *bundle_id, bool ignored);
CActionResult upmac_set_custom_github(const char *bundle_id, const char *repo);
CActionResult upmac_set_settings(uint32_t interval_hours, bool notify, bool include_prereleases, uint32_t theme_mode);
char         *upmac_config_path(void);
void          upmac_free_string(char *s);

/* Implemented in Objective-C (src/macos_ui.m) */
void upmac_run_app(void);

#endif
