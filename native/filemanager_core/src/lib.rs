//! FileManager 功能核心层：Dart 只做 UI，文件系统 / 哈希 / 扫描 / 搜索等
//! 功能逻辑在此实现，通过 C ABI 暴露给 Dart FFI。
//!
//! 约定：所有返回字符串的函数返回 C 字符串指针，由调用方用
//! `fm_free_string` 释放；所有函数不 panic（内部捕获，失败返回 null）。

use std::ffi::{c_char, CString};

mod archive;
mod document;
mod fs;
mod ops;

fn to_c_string(s: String) -> *mut c_char {
    match CString::new(s) {
        Ok(c) => c.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

// 就地执行闭包：取 C 字符串参数、执行、序列化结果
macro_rules! c_string_fn {
    ($name:ident, |$($arg:ident: $ty:ty),*| -> Option<String> $body:block) => {
        #[no_mangle]
        pub unsafe extern "C" fn $name($($arg: $ty),*) -> *mut c_char {
            let result: Option<*mut c_char> = std::panic::catch_unwind(|| {
                $( let $arg = std::ffi::CStr::from_ptr($arg)
                    .to_string_lossy().to_string(); )*
                $body.and_then(|s| Some(to_c_string(s)))
            })
            .unwrap_or(None);
            result.unwrap_or(std::ptr::null_mut())
        }
    };
}

#[no_mangle]
pub extern "C" fn fm_version() -> *mut c_char {
    to_c_string(env!("CARGO_PKG_VERSION").to_string())
}

// 释放由本库返回的字符串
#[no_mangle]
pub unsafe extern "C" fn fm_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

c_string_fn!(fm_hash_file, |path: *const c_char, algo: *const c_char| -> Option<String> {
    fs::hash_file(&path, &algo)
});

// 枚举目录内容，JSON 数组：[{name,path,is_dir,size,mtime_ms,is_hidden,ext}]
c_string_fn!(fm_list_dir, |path: *const c_char, show_hidden: *const c_char| -> Option<String> {
    let show_hidden = show_hidden == "1" || show_hidden == "true";
    let entries = fs::list_dir(&path, show_hidden)?;
    serde_json::to_string(&entries).ok()
});

// 递归统计，JSON：{size,files,dirs}
c_string_fn!(fm_recursive_stats, |path: *const c_char| -> Option<String> {
    let stats = fs::recursive_stats(&path)?;
    serde_json::to_string(&stats).ok()
});

// 回收站扫描，JSON 数组：[{path,name,is_dir,size,mtime_ms,origin,deleted_at_ms}]
c_string_fn!(fm_scan_trash, |trash_root: *const c_char| -> Option<String> {
    let items = fs::scan_trash(&trash_root)?;
    serde_json::to_string(&items).ok()
});

// 清理工具扫描，JSON：{empty_files,empty_dirs,thumb_files,trash_items,thumbs_size,trash_size}
c_string_fn!(fm_cleanup_scan, |root: *const c_char, app_root: *const c_char, trash_root: *const c_char| -> Option<String> {
    let scan = fs::cleanup_scan(&root, &app_root, &trash_root)?;
    serde_json::to_string(&scan).ok()
});

// 收藏条目解析，JSON 数组：[{path,missing,entry?}]
c_string_fn!(fm_resolve_favorites, |paths: *const c_char| -> Option<String> {
    let items = fs::resolve_favorites(&paths)?;
    serde_json::to_string(&items).ok()
});

// 文件操作统一入口：op + 最多 3 个字符串参数
// 返回 JSON：{ok:bool, path?:String, error?:String}；null = 本库不可用
c_string_fn!(fm_ops, |op: *const c_char, a: *const c_char, b: *const c_char, c: *const c_char| -> Option<String> {
    ops::ops_call(&op, &a, &b, &c)
});

// 压缩：paths_csv 分号分隔；format: zip/tar/tgz；返回 JSON {ok,count|error}
c_string_fn!(fm_archive_create, |paths: *const c_char, dest: *const c_char, format: *const c_char| -> Option<String> {
    let result: Result<u64, String> = std::panic::catch_unwind(|| {
        archive::create_archive(&paths, &dest, &format)
    })
    .unwrap_or(Err("panic".into()));
    Some(match result {
        Ok(count) => serde_json::json!({ "ok": true, "count": count }).to_string(),
        Err(e) => serde_json::json!({ "ok": false, "error": e }).to_string(),
    })
});

// 列出压缩包内容；返回 JSON 数组 [{name,size,is_dir}]
c_string_fn!(fm_archive_list, |path: *const c_char, format_name: *const c_char| -> Option<String> {
    let result: Result<Vec<archive::ArchiveEntry>, String> = std::panic::catch_unwind(|| {
        archive::list_archive(&path, &format_name)
    })
    .unwrap_or(Err("panic".into()));
    match result {
        Ok(entries) => serde_json::to_string(&entries).ok(),
        Err(_) => None,
    }
});

// 解压到目录；返回 JSON {ok,count|error}
c_string_fn!(fm_archive_extract, |path: *const c_char, dest: *const c_char| -> Option<String> {
    let result: Result<u64, String> = std::panic::catch_unwind(|| {
        archive::extract(&path, &dest)
    })
    .unwrap_or(Err("panic".into()));
    Some(match result {
        Ok(count) => serde_json::json!({ "ok": true, "count": count }).to_string(),
        Err(e) => serde_json::json!({ "ok": false, "error": e }).to_string(),
    })
});

// 运行系统 ffmpeg（桌面端）；参数用 \u{1F} 分隔；返回 JSON {exit_code,stderr}
c_string_fn!(fm_ffmpeg, |args: *const c_char| -> Option<String> {
    let result: Result<String, String> = std::panic::catch_unwind(|| {
        archive::run_ffmpeg(&args)
    })
    .unwrap_or(Err("panic".into()));
    result.ok()
});

// 图片尺寸探测，JSON：{width,height}
c_string_fn!(fm_image_size, |path: *const c_char, ext: *const c_char| -> Option<String> {
    let bytes = std::fs::read(&path).ok()?;
    let (w, h) = fs::image_size(&bytes, &ext)?;
    Some(serde_json::json!({ "width": w, "height": h }).to_string())
});

// 文档文本提取：ext 支持 doc/docx/xlsx/pptx/odt/ods/odp/rtf/epub
// 返回纯文本；不支持或解析失败返回 null
c_string_fn!(fm_doc_text, |path: *const c_char, ext: *const c_char| -> Option<String> {
    let ext = ext.to_lowercase();
    let bytes = std::fs::read(&path).ok()?;
    let text = match ext.as_str() {
        "docx" => document::extract_docx(&bytes).ok()?,
        "xlsx" => document::extract_xlsx(&bytes).ok()?,
        "pptx" => document::extract_pptx(&bytes).ok()?,
        "odt" | "ods" | "odp" => document::extract_odf(&bytes).ok()?,
        "rtf" => document::extract_rtf(&bytes).ok()?,
        "epub" => document::extract_epub(&bytes).ok()?,
        "doc" | "xls" | "ppt" => document::extract_legacy(&bytes, &path, &ext)?,
        _ => return None,
    };
    Some(text)
});

// 旧版 Office（doc/xls/ppt 二进制 OLE）与未知格式不在原生层处理，返回 null
// （Dart 回退实现兜底）

// 首页最近文件扫描：roots（分号分隔）+ 一层子目录，按 mtime 倒序取 max 个
c_string_fn!(fm_scan_recents, |roots: *const c_char, show_hidden: *const c_char, max: *const c_char| -> Option<String> {
    let show_hidden = show_hidden == "1" || show_hidden == "true";
    let max: usize = max.parse().unwrap_or(100);
    let entries = fs::scan_recents(&roots, show_hidden, max)?;
    serde_json::to_string(&entries).ok()
});

// 目录树遍历（原始条目，过滤在 Dart 展示层），JSON 数组
c_string_fn!(fm_search, |root: *const c_char, show_hidden: *const c_char, max: *const c_char| -> Option<String> {
    let show_hidden = show_hidden == "1" || show_hidden == "true";
    let max: usize = max.parse().unwrap_or(2000);
    let hits = fs::search(&root, show_hidden, max)?;
    serde_json::to_string(&hits).ok()
});
