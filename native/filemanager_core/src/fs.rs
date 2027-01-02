//! 文件系统功能：哈希、目录扫描、递归统计、全文搜索
//! （后续模块逐个迁入；所有对外接口 JSON 序列化，通过 C ABI 暴露）

use std::io::Read;

use serde::Serialize;
use sha2::Digest;

/// 计算文件哈希；IO 失败返回 None
pub(crate) fn hash_file(path: &str, algo: &str) -> Option<String> {
    let mut file = std::fs::File::open(path).ok()?;
    let mut buffer = [0u8; 64 * 1024];
    let mut hasher: Box<dyn Digest> = match algo {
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

#[derive(Serialize)]
pub(crate) struct RecursiveStats {
    size: u64,
    files: u64,
    dirs: u64,
}

/// 递归统计目录大小 / 文件数 / 目录数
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
