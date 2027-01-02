//! 文件操作：创建 / 重命名 / 回收站 / 复制移动粘贴

use std::ffi::c_char;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

fn join(dir: &str, name: &str) -> PathBuf {
    Path::new(dir).join(name)
}

/// 目标重名时追加序号：name、name (2)、name (3)…
pub(crate) fn unique_child_path(dir: &str, name: &str) -> String {
    let stem_ext = |n: &str| -> (String, String) {
        match n.rfind('.') {
            Some(i) if i > 0 => (n[..i].to_string(), n[i..].to_string()),
            _ => (n.to_string(), String::new()),
        }
    };
    let mut candidate = join(dir, name);
    if !candidate.exists() {
        return candidate.to_string_lossy().to_string();
    }
    let (stem, ext) = stem_ext(name);
    for i in 1..10000 {
        candidate = join(dir, &format!("{} ({}){}", stem, i, ext));
        if !candidate.exists() {
            return candidate.to_string_lossy().to_string();
        }
    }
    join(dir, &format!("{} ({}){}", stem, 10001, ext))
        .to_string_lossy()
        .to_string()
}

fn now_iso8601() -> String {
    let ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    let mut days = ms.div_euclid(86_400_000);
    let mut rem = ms.rem_euclid(86_400_000);
    // civil from days (Howard Hinnant 算法)
    days += 719_468;
    let era = days.div_euclid(146_097);
    let doe = days.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = if m <= 2 { y + 1 } else { y };
    let hour = rem / 3_600_000;
    rem %= 3_600_000;
    let min = rem / 60_000;
    let sec = (rem % 60_000) / 1000;
    let milli = rem % 1000;
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}.{:03}",
        year, m, d, hour, min, sec, milli
    )
}

pub(crate) fn create_entry(
    parent: &str,
    name: &str,
    is_dir: bool,
) -> Result<String, String> {
    let path = unique_child_path(parent, name);
    let p = Path::new(&path);
    if is_dir {
        std::fs::create_dir_all(p).map_err(|e| e.to_string())?;
    } else {
        std::fs::File::create(p).map_err(|e| e.to_string())?;
    }
    Ok(path)
}

pub(crate) fn rename_path(path: &str, new_name: &str) -> Result<String, String> {
    if new_name.contains('/') || new_name.contains('\\') {
        return Err("名称不能包含 / 或 \\".into());
    }
    let src = Path::new(path);
    let parent = src
        .parent()
        .map(|p| p.to_string_lossy().to_string())
        .ok_or("无效路径")?;
    let dest = join(&parent, new_name);
    if dest == Path::new(path) {
        return Ok(path.to_string());
    }
    if dest.exists() {
        return Err("同名条目已存在".into());
    }
    std::fs::rename(src, &dest).map_err(|e| e.to_string())?;
    Ok(dest.to_string_lossy().to_string())
}

pub(crate) fn copy_tree(src: &Path, dst: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dst).map_err(|e| e.to_string())?;
    for entry in std::fs::read_dir(src).map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let to = dst.join(entry.file_name());
        let meta = entry.metadata().map_err(|e| e.to_string())?;
        if meta.is_dir() {
            copy_tree(&entry.path(), &to)?;
        } else {
            std::fs::copy(entry.path(), &to).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

fn transfer_to(src: &str, dest: &str) -> Result<(), String> {
    let meta = std::fs::symlink_metadata(src).map_err(|e| e.to_string())?;
    if meta.is_dir() {
        copy_tree(Path::new(src), Path::new(dest))
    } else {
        std::fs::copy(src, dest).map(|_| ()).map_err(|e| e.to_string())
    }
}

pub(crate) fn trash(path: &str, trash_root: &str) -> Result<String, String> {
    let meta = std::fs::symlink_metadata(path).map_err(|_| "目标不存在".to_string())?;
    std::fs::create_dir_all(trash_root).map_err(|e| e.to_string())?;
    let name = Path::new(path)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .ok_or("无效路径")?;
    let dest = unique_child_path(trash_root, &name);
    if std::fs::rename(path, &dest).is_err() {
        // 跨挂载点：复制 + 删除
        transfer_to(path, &dest)?;
        if meta.is_dir() {
            std::fs::remove_dir_all(path).map_err(|e| e.to_string())?;
        } else {
            std::fs::remove_file(path).map_err(|e| e.to_string())?;
        }
    }
    let meta_json = serde_json::json!({
        "origin": path,
        "deleted_at": now_iso8601(),
        "is_directory": meta.is_dir(),
    });
    std::fs::write(format!("{}.__meta", dest), meta_json.to_string())
        .map_err(|e| e.to_string())?;
    Ok(dest)
}

pub(crate) fn restore(trash_path: &str) -> Result<String, String> {
    let meta_text = std::fs::read_to_string(format!("{}.__meta", trash_path))
        .map_err(|_| "回收站元信息缺失".to_string())?;
    let j: serde_json::Value =
        serde_json::from_str(&meta_text).map_err(|e| e.to_string())?;
    let origin = j
        .get("origin")
        .and_then(|v| v.as_str())
        .ok_or("回收站元信息缺失")?
        .to_string();
    let name = Path::new(trash_path)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .ok_or("无效路径")?;
    let origin_parent = Path::new(&origin)
        .parent()
        .map(|p| p.to_string_lossy().to_string())
        .ok_or("无效路径")?;
    std::fs::create_dir_all(&origin_parent).map_err(|e| e.to_string())?;
    let dest = unique_child_path(&origin_parent, &name);
    if std::fs::rename(trash_path, &dest).is_err() {
        transfer_to(trash_path, &dest)?;
        let meta = std::fs::symlink_metadata(trash_path).map_err(|e| e.to_string())?;
        if meta.is_dir() {
            std::fs::remove_dir_all(trash_path).map_err(|e| e.to_string())?;
        } else {
            std::fs::remove_file(trash_path).map_err(|e| e.to_string())?;
        }
    }
    let _ = std::fs::remove_file(format!("{}.__meta", trash_path));
    Ok(dest)
}

/// 单条目复制 / 移动到目标目录；[mode]: rename / overwrite / skip
pub(crate) fn transfer(
    src: &str,
    dest_dir: &str,
    mode: &str,
    cut: bool,
) -> Result<String, String> {
    if dest_dir == src || Path::new(dest_dir).starts_with(src) {
        return Ok(String::new()); // 跳过自身目录内
    }
    let name = Path::new(src)
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .ok_or("无效路径")?;
    let existing = join(dest_dir, &name);
    let has_conflict = existing.exists();
    if has_conflict && mode == "skip" {
        return Ok(String::new());
    }
    let dest = if has_conflict && mode == "overwrite" {
        let meta = std::fs::symlink_metadata(&existing).map_err(|e| e.to_string())?;
        if meta.is_dir() {
            std::fs::remove_dir_all(&existing).map_err(|e| e.to_string())?;
        } else {
            std::fs::remove_file(&existing).map_err(|e| e.to_string())?;
        }
        existing.to_string_lossy().to_string()
    } else {
        unique_child_path(dest_dir, &name)
    };
    if cut {
        if std::fs::rename(src, &dest).is_err() {
            transfer_to(src, &dest)?;
            let meta = std::fs::symlink_metadata(src).map_err(|e| e.to_string())?;
            if meta.is_dir() {
                std::fs::remove_dir_all(src).map_err(|e| e.to_string())?;
            } else {
                std::fs::remove_file(src).map_err(|e| e.to_string())?;
            }
        }
    } else {
        transfer_to(src, &dest)?;
    }
    Ok(dest)
}

/// 暴露给 Dart 的操作接口（JSON 出参）
pub(crate) fn ops_call(
    op: &str,
    a: &str,
    b: &str,
    c: &str,
) -> Option<String> {
    let inner = |op: &str| -> Result<String, String> {
        match op {
            "create_dir" => create_entry(a, b, true),
            "create_file" => create_entry(a, b, false),
            "rename" => rename_path(a, b),
            "trash" => trash(a, b),
            "restore" => restore(a),
            "transfer" => transfer(a, b, c, true),
            "copy" => transfer(a, b, c, false),
            "unique" => Ok(unique_child_path(a, b)),
            "delete" => {
                let meta = std::fs::symlink_metadata(a).map_err(|e| e.to_string())?;
                if meta.is_dir() {
                    std::fs::remove_dir_all(a).map_err(|e| e.to_string())?;
                } else {
                    std::fs::remove_file(a).map_err(|e| e.to_string())?;
                }
                Ok(a.to_string())
            }
            "exists" => {
                Ok(if Path::new(a).exists() { "1" } else { "0" }.to_string())
            }
            _ => Ok("__unknown_op__".to_string()),
        }
    };
    let value =
        std::panic::catch_unwind(|| inner(op)).unwrap_or(Err("panic".into()));
    match value {
        Ok(s) if s == "__unknown_op__" => return None,
        Ok(path) => Some(
            serde_json::json!({ "ok": true, "path": path }).to_string(),
        ),
        Err(e) => Some(
            serde_json::json!({ "ok": false, "error": e }).to_string(),
        ),
    }
}

#[allow(dead_code)]
pub(crate) fn unused_c_char(_: *const c_char) {}
