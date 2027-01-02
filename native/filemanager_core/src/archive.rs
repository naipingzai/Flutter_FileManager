//! 压缩 / 解压：zip（含 deflate）与 tar / tar.gz

use std::io::Read;
use std::path::Path;

use serde::Serialize;

fn add_path_to_zip<W: std::io::Write + std::io::Seek>(
    zip: &mut zip::ZipWriter<W>,
    path: &Path,
    name: &str,
) -> Result<u64, String> {
    let meta = std::fs::symlink_metadata(path).map_err(|e| e.to_string())?;
    if meta.is_dir() {
        let options: zip::write::FileOptions<'_, ()> = zip::write::FileOptions::default();
        zip.add_directory(name, options).map_err(|e| e.to_string())?;
        let mut count = 0u64;
        for entry in std::fs::read_dir(path).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            let child_name = entry.file_name().to_string_lossy().to_string();
            count += add_path_to_zip(zip, &entry.path(), &format!("{}/{}", name, child_name))?;
        }
        Ok(count)
    } else {
        let options: zip::write::FileOptions<'_, ()> = zip::write::FileOptions::default();
        zip.start_file(name, options).map_err(|e| e.to_string())?;
        let mut file = std::fs::File::open(path).map_err(|e| e.to_string())?;
        std::io::copy(&mut file, zip).map_err(|e| e.to_string())?;
        Ok(1)
    }
}

/// 创建压缩包；format: zip / tar / tgz。返回打包的条目数
pub(crate) fn create_archive(
    paths_csv: &str,
    dest: &str,
    format: &str,
) -> Result<u64, String> {
    let paths: Vec<&str> = paths_csv.split(';').filter(|s| !s.is_empty()).collect();
    if paths.is_empty() {
        return Err("没有可打包的条目".into());
    }
    let file = std::fs::File::create(dest).map_err(|e| e.to_string())?;
    let mut count = 0u64;
    match format {
        "zip" => {
            let writer = zip::ZipWriter::new(file);
            let mut zip = writer;
            for p in &paths {
                let base = Path::new(p)
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .ok_or("无效路径")?;
                count += add_path_to_zip(&mut zip, Path::new(p), &base)?;
            }
            zip.finish().map_err(|e| e.to_string())?;
        }
        "tar" | "tgz" => {
            let buffered = std::io::BufWriter::new(file);
            let gz = if format == "tgz" {
                Output::Gz(flate2::write::GzEncoder::new(
                    buffered,
                    flate2::Compression::default(),
                ))
            } else {
                Output::Raw(buffered)
            };
            let mut builder = tar::Builder::new(gz);
            for p in &paths {
                let path = Path::new(p);
                let meta = std::fs::symlink_metadata(path).map_err(|e| e.to_string())?;
                let base = path
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .ok_or("无效路径")?;
                if meta.is_dir() {
                    builder
                        .append_dir_all(&base, path)
                        .map_err(|e| e.to_string())?;
                    count += count_dir(path)?;
                } else {
                    builder
                        .append_path_with_name(path, &base)
                        .map_err(|e| e.to_string())?;
                    count += 1;
                }
            }
            builder.into_inner().map_err(|e| e.to_string())?;
        }
        _ => return Err(format!("不支持的格式：{}", format)),
    }
    Ok(count)
}

enum Output {
    Raw(std::io::BufWriter<std::fs::File>),
    Gz(flate2::write::GzEncoder<std::io::BufWriter<std::fs::File>>),
}

impl std::io::Write for Output {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        match self {
            Output::Raw(w) => w.write(buf),
            Output::Gz(w) => w.write(buf),
        }
    }
    fn flush(&mut self) -> std::io::Result<()> {
        match self {
            Output::Raw(w) => w.flush(),
            Output::Gz(w) => w.flush(),
        }
    }
}

fn count_dir(path: &Path) -> Result<u64, String> {
    let mut count = 0u64;
    for entry in std::fs::read_dir(path).map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let meta = entry.metadata().map_err(|e| e.to_string())?;
        if meta.is_dir() {
            count += count_dir(&entry.path())?;
        } else {
            count += 1;
        }
    }
    Ok(count)
}

#[derive(Serialize)]
pub(crate) struct ArchiveEntry {
    name: String,
    size: u64,
    is_dir: bool,
}

/// 列出压缩包内容；format_name 用于选择解码器
pub(crate) fn list_archive(path: &str, format_name: &str) -> Result<Vec<ArchiveEntry>, String> {
    let lower = format_name.to_lowercase();
    let file = std::fs::File::open(path).map_err(|e| e.to_string())?;
    if lower.ends_with(".zip") {
        let mut zip = zip::ZipArchive::new(file).map_err(|e| e.to_string())?;
        let mut out = Vec::new();
        for i in 0..zip.len() {
            let f = zip.by_index(i).map_err(|e| e.to_string())?;
            out.push(ArchiveEntry {
                name: f.name().to_string(),
                size: f.size(),
                is_dir: f.is_dir(),
            });
        }
        return Ok(out);
    }
    // tar 家族统一走 tar::Archive
    let decoder: Box<dyn Read> = if lower.ends_with(".tar.gz") || lower.ends_with(".tgz") {
        Box::new(flate2::read::GzDecoder::new(file))
    } else if lower.ends_with(".tar") {
        Box::new(file)
    } else {
        // 其他压缩格式由 Dart 侧 ffmpeg/回退路径处理
        return Err("该压缩格式暂不支持在原生层列出".into());
    };
    let mut archive = tar::Archive::new(decoder);
    let mut out = Vec::new();
    for entry in archive.entries().map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let header = entry.header();
        out.push(ArchiveEntry {
            name: entry
                .path()
                .map(|p| p.to_string_lossy().to_string())
                .unwrap_or_default(),
            size: if header.entry_type().is_dir() {
                0
            } else {
                header.size().unwrap_or(0)
            },
            is_dir: header.entry_type().is_dir(),
        });
    }
    Ok(out)
}

/// 解压到目标目录，返回解出的文件数
pub(crate) fn extract(path: &str, dest_dir: &str) -> Result<u64, String> {
    let lower = path.to_lowercase();
    std::fs::create_dir_all(dest_dir).map_err(|e| e.to_string())?;
    let file = std::fs::File::open(path).map_err(|e| e.to_string())?;
    let mut count = 0u64;
    if lower.ends_with(".zip") {
        let mut zip = zip::ZipArchive::new(file).map_err(|e| e.to_string())?;
        for i in 0..zip.len() {
            let mut f = zip.by_index(i).map_err(|e| e.to_string())?;
            let out_path = match f.enclosed_name() {
                Some(p) => Path::new(dest_dir).join(p),
                None => continue, // 跳过路径穿越条目
            };
            if f.is_dir() {
                std::fs::create_dir_all(&out_path).map_err(|e| e.to_string())?;
                continue;
            }
            if let Some(parent) = out_path.parent() {
                std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let mut out = std::fs::File::create(&out_path).map_err(|e| e.to_string())?;
            std::io::copy(&mut f, &mut out).map_err(|e| e.to_string())?;
            count += 1;
        }
        return Ok(count);
    }
    let decoder: Box<dyn Read> = if lower.ends_with(".tar.gz") || lower.ends_with(".tgz") {
        Box::new(flate2::read::GzDecoder::new(file))
    } else if lower.ends_with(".tar") {
        Box::new(file)
    } else {
        return Err("该压缩格式暂不支持在原生层解压".into());
    };
    let mut archive = tar::Archive::new(decoder);
    archive.set_preserve_permissions(false);
    for entry in archive.entries().map_err(|e| e.to_string())? {
        let mut entry = entry.map_err(|e| e.to_string())?;
        if entry.header().entry_type().is_dir() {
            continue;
        }
        let out_path = match entry.path() {
            Ok(p) => match Path::new(p).file_name() {
                Some(n) => Path::new(dest_dir).join(n),
                None => continue,
            },
            Err(_) => continue,
        };
        if let Some(parent) = out_path.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let mut out = std::fs::File::create(&out_path).map_err(|e| e.to_string())?;
        std::io::copy(&mut entry, &mut out).map_err(|e| e.to_string())?;
        count += 1;
    }
    Ok(count)
}

/// 运行系统 ffmpeg（桌面端转换通路），返回 (exit_code, stderr)
pub(crate) fn run_ffmpeg(args_csv: &str) -> Result<String, String> {
    let args: Vec<&str> = args_csv.split('\u{1F}').collect();
    let output = std::process::Command::new("ffmpeg")
        .args(&args)
        .output()
        .map_err(|e| format!("未找到 ffmpeg：{}", e))?;
    let stderr = String::from_utf8_lossy(&output.stderr).to_string();
    Ok(serde_json::json!({
        "exit_code": output.status.code().unwrap_or(-1),
        "stderr": stderr,
    })
    .to_string())
}
