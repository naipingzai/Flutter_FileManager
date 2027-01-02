//! 文件系统功能：哈希、目录扫描（后续模块逐个迁入）

use std::io::Read;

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
