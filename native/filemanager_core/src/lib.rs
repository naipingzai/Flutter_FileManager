//! FileManager 功能核心层：Dart 只做 UI，文件系统 / 哈希 / 扫描等
//! 功能逻辑在此实现，通过 C ABI 暴露给 Dart FFI。
//!
//! 约定：所有返回字符串的函数返回 C 字符串指针，由调用方用
//! `fm_free_string` 释放；所有函数不 panic（内部捕获，失败返回 null）。

use std::ffi::{c_char, CString};

mod fs;

fn to_c_string(s: String) -> *mut c_char {
    match CString::new(s) {
        Ok(c) => c.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn fm_version() -> *mut c_char {
    to_c_string(env!("CARGO_PKG_VERSION").to_string())
}

/// 释放由本库返回的字符串
#[no_mangle]
pub unsafe extern "C" fn fm_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

/// 计算文件哈希：算法支持 sha256 / sha1 / md5，失败返回 null
#[no_mangle]
pub unsafe extern "C" fn fm_hash_file(
    path: *const c_char,
    algo: *const c_char,
) -> *mut c_char {
    let result: Option<*mut c_char> = std::panic::catch_unwind(|| {
        let path = std::ffi::CStr::from_ptr(path).to_string_lossy().to_string();
        let algo = std::ffi::CStr::from_ptr(algo)
            .to_string_lossy()
            .to_lowercase();
        Some(to_c_string(fs::hash_file(&path, &algo)?))
    })
    .unwrap_or(None);
    result.unwrap_or(std::ptr::null_mut())
}
