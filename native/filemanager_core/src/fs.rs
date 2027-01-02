//! 文件系统功能：哈希、目录扫描、递归统计、全文搜索
//! （后续模块逐个迁入；所有对外接口 JSON 序列化，通过 C ABI 暴露）

use std::io::Read;

use serde::Serialize;
use sha2::Digest;
use sha2::digest::DynDigest;

// DynDigest：digest 0.10 的动态派发兼容包装（Digest 本身不含 vtable）

/// 计算文件哈希；IO 失败返回 None
pub(crate) fn hash_file(path: &str, algo: &str) -> Option<String> {
    let mut file = std::fs::File::open(path).ok()?;
    let mut buffer = [0u8; 64 * 1024];
    let mut hasher: Box<dyn DynDigest> = match algo {
        "sha1" => Box::new(sha1::Sha1::new()),
        "md5" => Box::new(md5::Md5::new()),
        _ => Box::new(sha2::Sha256::new()),
    };
    loop {
        let n = file.read(&mut buffer).ok()?;
        if n == 0 {
            break;
        }
        hasher.update(&buffer[..n]);
    }
    Some(hex::encode(hasher.finalize()))
}

#[derive(Serialize)]
pub(crate) struct DirEntryJson {
    name: String,
    path: String,
    is_dir: bool,
    size: u64,
    mtime_ms: i64,
    is_hidden: bool,
    ext: String,
}

/// 枚举目录内容（单层，不递归）；失败返回 None
pub(crate) fn list_dir(path: &str, show_hidden: bool) -> Option<Vec<DirEntryJson>> {
    let mut out = Vec::new();
    for entry in std::fs::read_dir(path).ok()? {
        let entry = entry.ok()?;
        let meta = entry.metadata().ok()?;
        let name = entry.file_name().to_string_lossy().to_string();
        let is_hidden = name.starts_with('.');
        if is_hidden && !show_hidden {
            continue;
        }
        let is_dir = meta.is_dir();
        let ext = if is_dir {
            String::new()
        } else {
            std::path::Path::new(&name)
                .extension()
                .map(|e| e.to_string_lossy().to_lowercase())
                .unwrap_or_default()
        };
        out.push(DirEntryJson {
            name,
            path: entry.path().to_string_lossy().to_string(),
            is_dir,
            size: if is_dir { 0 } else { meta.len() },
            mtime_ms: meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_millis() as i64)
                .unwrap_or(0),
            is_hidden,
            ext,
        });
    }
    Some(out)
}

/// 首页最近文件扫描：roots（分号分隔）的顶层文件 + 一层子目录内文件，
/// 按修改时间倒序取前 max 个
pub(crate) fn scan_recents(
    roots: &str,
    show_hidden: bool,
    max: usize,
) -> Option<Vec<DirEntryJson>> {
    let mut out = Vec::new();
    for root in roots.split(';').filter(|s| !s.is_empty()) {
        let entries = match std::fs::read_dir(root) {
            Ok(e) => e,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let meta = match entry.metadata() {
                Ok(m) => m,
                Err(_) => continue,
            };
            let name = entry.file_name().to_string_lossy().to_string();
            let is_hidden = name.starts_with('.');
            if meta.is_dir() {
                // 一层子目录内的文件
                let children = match std::fs::read_dir(entry.path()) {
                    Ok(c) => c,
                    Err(_) => continue,
                };
                for child in children.flatten() {
                    let cmeta = match child.metadata() {
                        Ok(m) => m,
                        Err(_) => continue,
                    };
                    if cmeta.is_dir() {
                        continue;
                    }
                    let cname = child.file_name().to_string_lossy().to_string();
                    if cname.starts_with('.') && !show_hidden {
                        continue;
                    }
                    push_entry(
                        &mut out,
                        cname,
                        child.path().to_string_lossy().to_string(),
                        &cmeta,
                    );
                }
            } else {
                if is_hidden && !show_hidden {
                    continue;
                }
                push_entry(&mut out, name, entry.path().to_string_lossy().to_string(), &meta);
            }
        }
    }
    out.sort_by(|a, b| b.mtime_ms.cmp(&a.mtime_ms));
    out.truncate(max);
    Some(out)
}

fn push_entry(
    out: &mut Vec<DirEntryJson>,
    name: String,
    path: String,
    meta: &std::fs::Metadata,
) {
    let ext = std::path::Path::new(&name)
        .extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .unwrap_or_default();
    out.push(DirEntryJson {
        is_dir: false,
        size: meta.len(),
        mtime_ms: meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_millis() as i64)
            .unwrap_or(0),
        name,
        path,
        is_hidden: false,
        ext,
    });
}

#[derive(Serialize)]
pub(crate) struct TrashItem {
    path: String,
    name: String,
    is_dir: bool,
    size: u64,
    mtime_ms: i64,
    origin: String,
    deleted_at_ms: i64,
}

/// 回收站扫描：遍历 trashRoot，读取 `<path>.__meta` 元信息
pub(crate) fn scan_trash(trash_root: &str) -> Option<Vec<TrashItem>> {
    let mut out = Vec::new();
    let meta = std::fs::symlink_metadata(trash_root).ok()?;
    if !meta.is_dir() {
        return Some(out);
    }
    for entry in std::fs::read_dir(trash_root).ok()?.flatten() {
        let path = entry.path();
        let path_str = path.to_string_lossy().to_string();
        if path_str.ends_with(".__meta") {
            continue;
        }
        let m = match entry.metadata() {
            Ok(m) => m,
            Err(_) => continue,
        };
        let mut origin = String::new();
        let mut deleted_at_ms = 0i64;
        if let Ok(text) = std::fs::read_to_string(format!("{}.__meta", path_str)) {
            if let Ok(j) = serde_json::from_str::<serde_json::Value>(&text) {
                origin = j
                    .get("origin")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                if let Some(s) = j.get("deleted_at").and_then(|v| v.as_str()) {
                    deleted_at_ms = parse_iso8601_ms(s);
                }
            }
        }
        if deleted_at_ms == 0 {
            deleted_at_ms = m
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_millis() as i64)
                .unwrap_or(0);
        }
        out.push(TrashItem {
            name: path
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_default(),
            is_dir: m.is_dir(),
            size: if m.is_dir() { 0 } else { m.len() },
            mtime_ms: m
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_millis() as i64)
                .unwrap_or(0),
            path: path_str,
            origin,
            deleted_at_ms,
        });
    }
    Some(out)
}

/// 解析 ISO8601 时间为毫秒（简化：按 `YYYY-MM-DDTHH:MM:SS(.fff)` 处理，UTC）
fn parse_iso8601_ms(s: &str) -> i64 {
    // 去掉毫秒与时区，按 UTC 时间戳处理；本地时区偏移由 Dart 端校正展示
    let cleaned: String = s
        .chars()
        .filter(|c| c.is_ascii_digit() || *c == '-' || *c == ':' || *c == '.')
        .collect();
    let parts: Vec<&str> = cleaned.split(|c| c == '-' || c == ':' || c == '.').collect();
    if parts.len() < 6 {
        return 0;
    }
    let year: i64 = parts[0].parse().unwrap_or(1970);
    let month: i64 = parts[1].parse().unwrap_or(1);
    let day: i64 = parts[2].parse().unwrap_or(1);
    let hour: i64 = parts[3].parse().unwrap_or(0);
    let min: i64 = parts[4].parse().unwrap_or(0);
    let sec: i64 = parts[5].parse().unwrap_or(0);
    // days from civil epoch
    let mut days = 0i64;
    for y in 1970..year {
        days += if (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 {
            366
        } else {
            365
        };
    }
    const MONTH_DAYS: [i64; 12] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    for m in 0..(month - 1).clamp(0, 11) {
        days += MONTH_DAYS[m as usize];
    }
    if month > 2 && ((year % 4 == 0 && year % 100 != 0) || year % 400 == 0) {
        days += 1;
    }
    days += day - 1;
    ((days * 24 + hour) * 60 + min) * 60 * 1000 + sec * 1000
}

#[derive(Serialize)]
pub(crate) struct CleanupScan {
    empty_files: Vec<String>,
    empty_dirs: Vec<String>,
    thumb_files: Vec<String>,
    trash_items: Vec<String>,
    thumbs_size: u64,
    trash_size: u64,
}

fn collect_files(dir: &str, recursive: bool, skip_meta: bool) -> Vec<String> {
    let mut out = Vec::new();
    let path = std::path::Path::new(dir);
    if !path.is_dir() {
        return out;
    }
    let mut stack = vec![path.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let entries = match std::fs::read_dir(&dir) {
            Ok(e) => e,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let meta = match entry.metadata() {
                Ok(m) => m,
                Err(_) => continue,
            };
            if meta.is_dir() {
                if recursive {
                    stack.push(entry.path());
                }
            } else {
                let p = entry.path().to_string_lossy().to_string();
                if skip_meta && p.ends_with(".__meta") {
                    continue;
                }
                out.push(p);
            }
        }
    }
    out
}

/// 清理工具扫描：空文件 / 空目录 / 缩略图缓存 / 回收站内容
pub(crate) fn cleanup_scan(
    root: &str,
    app_data_root: &str,
    trash_root: &str,
) -> Option<CleanupScan> {
    let mut empty_files = Vec::new();
    let mut empty_dirs = Vec::new();
    if std::path::Path::new(root).is_dir() {
        let mut stack = vec![std::path::PathBuf::from(root)];
        while let Some(dir) = stack.pop() {
            let entries = match std::fs::read_dir(&dir) {
                Ok(e) => e,
                Err(_) => continue,
            };
            let mut child_count = 0usize;
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().to_string();
                if name.starts_with('.') {
                    continue;
                }
                let meta = match entry.metadata() {
                    Ok(m) => m,
                    Err(_) => continue,
                };
                if meta.is_dir() {
                    child_count += 1;
                    stack.push(entry.path());
                } else if meta.is_file() {
                    child_count += 1;
                    if meta.len() == 0 {
                        empty_files.push(entry.path().to_string_lossy().to_string());
                    }
                }
            }
            // 目录是否为空：再查一次原始列表（忽略隐藏项）
            if child_count == 0 {
                if let Ok(all) = std::fs::read_dir(&dir) {
                    if all.count() == 0 {
                        empty_dirs.push(dir.to_string_lossy().to_string());
                    }
                }
            }
        }
    }
    let thumb_dir = std::path::Path::new(app_data_root).join("thumbs");
    let thumb_files = collect_files(&thumb_dir.to_string_lossy(), true, false);
    let trash_items = collect_files(trash_root, true, true);
    let size_of = |paths: &[String]| -> u64 {
        paths
            .iter()
            .filter_map(|p| std::fs::metadata(p).ok())
            .map(|m| m.len())
            .sum()
    };
    Some(CleanupScan {
        thumbs_size: size_of(&thumb_files),
        trash_size: size_of(&trash_items),
        empty_files,
        empty_dirs,
        thumb_files,
        trash_items,
    })
}

/// 递归统计目录大小 / 文件数 / 目录数
#[derive(Serialize)]
pub(crate) struct RecursiveStats {
    size: u64,
    files: u64,
    dirs: u64,
}

pub(crate) fn recursive_stats(path: &str) -> Option<RecursiveStats> {
    let mut stats = RecursiveStats {
        size: 0,
        files: 0,
        dirs: 0,
    };
    let meta = std::fs::symlink_metadata(path).ok()?;
    if meta.is_file() {
        stats.size = meta.len();
        stats.files = 1;
        return Some(stats);
    }
    if !meta.is_dir() {
        return Some(stats);
    }
    stats.dirs = 1;
    let mut stack = vec![std::path::PathBuf::from(path)];
    while let Some(dir) = stack.pop() {
        let entries = match std::fs::read_dir(&dir) {
            Ok(e) => e,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let meta = match entry.metadata() {
                Ok(m) => m,
                Err(_) => continue,
            };
            if meta.is_dir() {
                stats.dirs += 1;
                stack.push(entry.path());
            } else if meta.is_file() {
                stats.files += 1;
                stats.size += meta.len();
            }
        }
    }
    Some(stats)
}

#[derive(Serialize)]
pub(crate) struct SearchHit {
    name: String,
    path: String,
    is_dir: bool,
    size: u64,
    mtime_ms: i64,
    is_hidden: bool,
    ext: String,
    depth: usize,
}

/// 递归遍历目录树，返回原始条目（过滤展示逻辑由 Dart 完成）
pub(crate) fn search(
    root: &str,
    show_hidden: bool,
    max_results: usize,
) -> Option<Vec<SearchHit>> {
    let mut out = Vec::new();
    let mut stack = vec![(std::path::PathBuf::from(root), 0usize)];
    while let Some((dir, depth)) = stack.pop() {
        if out.len() >= max_results || depth > 12 {
            continue;
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(e) => e,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_string();
            let is_hidden = name.starts_with('.');
            if is_hidden && !show_hidden {
                continue;
            }
            let meta = match entry.metadata() {
                Ok(m) => m,
                Err(_) => continue,
            };
            let is_dir = meta.is_dir();
            if out.len() < max_results {
                let ext = if is_dir {
                    String::new()
                } else {
                    std::path::Path::new(&name)
                        .extension()
                        .map(|e| e.to_string_lossy().to_lowercase())
                        .unwrap_or_default()
                };
                out.push(SearchHit {
                    name,
                    path: entry.path().to_string_lossy().to_string(),
                    is_dir,
                    size: if is_dir { 0 } else { meta.len() },
                    mtime_ms: meta
                        .modified()
                        .ok()
                        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                        .map(|d| d.as_millis() as i64)
                        .unwrap_or(0),
                    is_hidden,
                    ext,
                    depth,
                });
            }
            if is_dir {
                stack.push((entry.path(), depth + 1));
            }
        }
    }
    Some(out)
}
