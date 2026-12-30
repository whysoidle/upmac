//! macOS application version normalization, pre-release detection, and comparison.

use std::cmp::Ordering;

#[derive(Debug, Clone, PartialEq, Eq)]
enum Segment {
    Num(u64),
    Text(String),
}

/// Strip common prefixes (`v`, `V`, `release-`, `client-v`, `mac-v`, etc.) and whitespace.
pub fn normalize_version(raw: &str) -> String {
    let mut s = raw.trim();
    // Strip tag prefixes like `client-v0.1.5`, `macos-v1.2.3`, `release-2.0`, `app_v3.1`
    if let Some(pos) = s.find(|c: char| c == '-' || c == '_') {
        let prefix = &s[..pos];
        let rest = &s[pos + 1..];
        if !prefix.is_empty()
            && prefix.chars().all(|c| c.is_ascii_alphabetic())
            && ((rest.starts_with('v') || rest.starts_with('V'))
                && rest
                    .as_bytes()
                    .get(1)
                    .map(|b| b.is_ascii_digit())
                    .unwrap_or(false)
                || rest
                    .as_bytes()
                    .first()
                    .map(|b| b.is_ascii_digit())
                    .unwrap_or(false))
        {
            s = rest;
        }
    }
    if (s.starts_with('v') || s.starts_with('V'))
        && s.as_bytes()
            .get(1)
            .map(|b| b.is_ascii_digit())
            .unwrap_or(false)
    {
        s = &s[1..];
    }
    s.trim().to_string()
}

/// Split Homebrew cask style `short,build` (e.g. `"1.6.0,5638"` or `"4.1.0,14718.1.99"`).
pub fn split_cask_version(raw: &str) -> (String, Option<String>) {
    let s = raw.trim();
    if let Some((left, right)) = s.split_once(',') {
        let short = normalize_version(left);
        let build = right
            .split(',')
            .next()
            .map(|b| b.trim().to_string())
            .filter(|b| !b.is_empty());
        (short, build)
    } else {
        (normalize_version(s), None)
    }
}

/// Detect whether a version string represents a pre-release (alpha, beta, rc, nightly, canary, dev).
pub fn is_prerelease(ver: &str) -> bool {
    let low = ver.to_ascii_lowercase();
    for marker in [
        "alpha", "beta", "canary", "nightly", "pre", "preview", "snapshot", "dev", "rc",
    ] {
        if low.contains(marker) {
            return true;
        }
    }
    // Check patterns like `1.2.0-b1` or `1.2.0b2`
    let bytes = low.as_bytes();
    for i in 0..bytes.len().saturating_sub(1) {
        if (bytes[i] == b'a' || bytes[i] == b'b')
            && bytes[i + 1].is_ascii_digit()
            && (i == 0 || bytes[i - 1] == b'-' || bytes[i - 1] == b'.' || bytes[i - 1].is_ascii_digit())
        {
            return true;
        }
    }
    false
}

fn prerelease_rank(tag: &str) -> (u8, Vec<Segment>) {
    let low = tag.to_ascii_lowercase();
    let tier = if low.contains("dev") || low.contains("nightly") || low.contains("canary") {
        1
    } else if low.contains("alpha") || low.starts_with('a') {
        2
    } else if low.contains("beta") || low.starts_with('b') {
        3
    } else if low.contains("pre") || low.contains("preview") {
        4
    } else if low.contains("rc") {
        5
    } else {
        6
    };
    (tier, tokenize(&low))
}

fn split_main_and_pre(ver: &str) -> (&str, Option<&str>) {
    // Strip build metadata after '+'
    let core = ver.split('+').next().unwrap_or(ver);
    if let Some((main, pre)) = core.split_once('-') {
        (main, Some(pre))
    } else {
        // Also handle trailing space-separated pre-release e.g. "2.0 beta 1"
        if let Some((main, pre)) = core.split_once(' ') {
            if is_prerelease(pre) {
                return (main, Some(pre));
            }
        }
        (core, None)
    }
}

fn tokenize(s: &str) -> Vec<Segment> {
    let mut segs = Vec::new();
    let mut chars = s.chars().peekable();
    while let Some(&ch) = chars.peek() {
        if ch.is_ascii_digit() {
            let mut num_str = String::new();
            while let Some(&c) = chars.peek() {
                if c.is_ascii_digit() {
                    num_str.push(c);
                    chars.next();
                } else {
                    break;
                }
            }
            if let Ok(n) = num_str.parse::<u64>() {
                segs.push(Segment::Num(n));
            } else {
                segs.push(Segment::Text(num_str));
            }
        } else if ch.is_ascii_alphabetic() {
            let mut txt = String::new();
            while let Some(&c) = chars.peek() {
                if c.is_ascii_alphabetic() {
                    txt.push(c.to_ascii_lowercase());
                    chars.next();
                } else {
                    break;
                }
            }
            segs.push(Segment::Text(txt));
        } else {
            chars.next();
        }
    }
    segs
}

fn compare_segments(a: &[Segment], b: &[Segment]) -> Ordering {
    let max_len = a.len().max(b.len());
    for i in 0..max_len {
        let sa = a.get(i);
        let sb = b.get(i);
        let ord = match (sa, sb) {
            (Some(Segment::Num(x)), Some(Segment::Num(y))) => x.cmp(y),
            (Some(Segment::Num(x)), None) => x.cmp(&0),
            (None, Some(Segment::Num(y))) => 0u64.cmp(y),
            (Some(Segment::Text(x)), Some(Segment::Text(y))) => x.cmp(y),
            (Some(Segment::Num(_)), Some(Segment::Text(_))) => Ordering::Greater,
            (Some(Segment::Text(_)), Some(Segment::Num(_))) => Ordering::Less,
            (Some(Segment::Text(_)), None) => Ordering::Less, // e.g., 1.0b1 < 1.0
            (None, Some(Segment::Text(_))) => Ordering::Greater,
            (None, None) => Ordering::Equal,
        };
        if ord != Ordering::Equal {
            return ord;
        }
    }
    Ordering::Equal
}

/// Compare two version strings cleanly (`Ordering::Greater` means `a > b`).
pub fn compare_versions(a_raw: &str, b_raw: &str) -> Ordering {
    let a = normalize_version(a_raw);
    let b = normalize_version(b_raw);
    if a == b {
        return Ordering::Equal;
    }
    let (a_main, a_pre) = split_main_and_pre(&a);
    let (b_main, b_pre) = split_main_and_pre(&b);

    let main_ord = compare_segments(&tokenize(a_main), &tokenize(b_main));
    if main_ord != Ordering::Equal {
        return main_ord;
    }

    match (a_pre, b_pre) {
        (None, None) => Ordering::Equal,
        (None, Some(_)) => Ordering::Greater, // stable > prerelease
        (Some(_), None) => Ordering::Less,    // prerelease < stable
        (Some(pa), Some(pb)) => {
            let (ra, sa) = prerelease_rank(pa);
            let (rb, sb) = prerelease_rank(pb);
            ra.cmp(&rb).then_with(|| compare_segments(&sa, &sb))
        }
    }
}

/// Returns true if the version string looks numeric/parseable (not empty, not "latest").
pub fn is_comparable_version(ver: &str) -> bool {
    let v = normalize_version(ver);
    if v.is_empty() || v.eq_ignore_ascii_case("latest") {
        return false;
    }
    v.chars().any(|c| c.is_ascii_digit())
}

/// Decide whether candidate `(cand_short, cand_build)` is strictly newer than
/// installed `(inst_short, inst_build)`.
pub fn is_newer_version(
    inst_short: &str,
    inst_build: &str,
    cand_short: Option<&str>,
    cand_build: Option<&str>,
) -> bool {
    let has_inst_short = is_comparable_version(inst_short);
    let has_cand_short = cand_short.map(is_comparable_version).unwrap_or(false);

    if has_inst_short && has_cand_short {
        let cs = cand_short.unwrap();
        match compare_versions(cs, inst_short) {
            Ordering::Greater => return true,
            Ordering::Less => return false,
            Ordering::Equal => {
                // Short versions match; only use build number when BOTH builds are clean
                // comparable numbers and look like the same scheme (avoid comparing e.g.
                // `2024.01.11` vs `3.5.0` or `54635` vs `5.3.3`).
                if let Some(cb) = cand_build {
                    if is_comparable_version(inst_build)
                        && is_comparable_version(cb)
                        && builds_same_scheme(inst_build, cb)
                    {
                        return compare_versions(cb, inst_build) == Ordering::Greater;
                    }
                }
                return false;
            }
        }
    }

    // Fallback when one side only has build version (common in some Sparkle feeds).
    let lhs = cand_short
        .filter(|s| is_comparable_version(s))
        .or_else(|| cand_build.filter(|s| is_comparable_version(s)));
    let rhs = if has_inst_short {
        Some(inst_short)
    } else if is_comparable_version(inst_build) {
        Some(inst_build)
    } else {
        None
    };

    match (lhs, rhs) {
        (Some(c), Some(i)) => {
            if builds_same_scheme(i, c) || (has_cand_short && has_inst_short) {
                compare_versions(c, i) == Ordering::Greater
            } else {
                false
            }
        }
        _ => false,
    }
}

/// Heuristic to avoid comparing a plain integer build (`5638`) against a dotted semver (`1.6.0`).
fn builds_same_scheme(a: &str, b: &str) -> bool {
    let a = normalize_version(a);
    let b = normalize_version(b);
    let a_dots = a.matches('.').count();
    let b_dots = b.matches('.').count();
    if (a_dots == 0) != (b_dots == 0) {
        return false;
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn compares_semver_and_v_prefix() {
        assert_eq!(compare_versions("v2.2.1", "2.2.1"), Ordering::Equal);
        assert_eq!(compare_versions("1.10.0", "1.9.9"), Ordering::Greater);
        assert_eq!(compare_versions("2.0.05", "2.0.5"), Ordering::Equal);
        assert_eq!(compare_versions("1.2.0", "1.2.0-beta.2"), Ordering::Greater);
        assert_eq!(
            compare_versions("1.2.0-rc.1", "1.2.0-beta.9"),
            Ordering::Greater
        );
    }

    #[test]
    fn handles_sparkle_short_plus_build() {
        assert!(is_newer_version("1.4.1", "160", Some("1.4.2"), Some("165")));
        assert!(!is_newer_version("1.4.1", "160", Some("1.4.1"), Some("160")));
        assert!(is_newer_version("1.4.1", "160", Some("1.4.1"), Some("161")));
        assert!(!is_newer_version(
            "5.3.3",
            "54635",
            Some("5.3.3"),
            Some("5.3.3")
        ));
    }

    #[test]
    fn strips_prefixed_github_tags() {
        assert_eq!(normalize_version("client-v0.1.5"), "0.1.5");
        assert_eq!(normalize_version("macos-v2.3.1"), "2.3.1");
        assert_eq!(normalize_version("release-1.4.0"), "1.4.0");
        assert_eq!(compare_versions("client-v0.1.6", "0.1.5"), Ordering::Greater);
        assert_eq!(compare_versions("client-v0.1.5", "0.1.5"), Ordering::Equal);
    }

    #[test]
    fn splits_homebrew_comma_versions() {
        assert_eq!(
            split_cask_version("1.6.0,5638"),
            ("1.6.0".to_string(), Some("5638".to_string()))
        );
        assert_eq!(split_cask_version("2.7.11"), ("2.7.11".to_string(), None));
    }
}
