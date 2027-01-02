//! 文档文本提取：docx / xlsx / pptx / odt / ods / odp / rtf / epub
//! 与 Dart 版 `_extractDocumentSync` 输出对齐。

use std::collections::BTreeMap;
use std::path::Path;

/// 极简 XML 事件扫描
enum XmlEv<'a> {
    /// 当前元素栈、文本内容
    Text(&'a [String], &'a str),
    /// 当前元素栈、标签局部名、是否为结束标签
    Tag(&'a [String], &'a str, bool),
}

fn scan_xml<F: FnMut(XmlEv)>(xml: &str, mut on_event: F) {
    let bytes = xml.as_bytes();
    let mut i = 0usize;
    let mut stack: Vec<String> = Vec::new();
    while i < bytes.len() {
        if bytes[i] == b'<' {
            let end = match xml[i..].find('>') {
                Some(p) => i + p,
                None => break,
            };
            if let Some(text_start) = xml[..i].rfind('>') {
                let text = &xml[text_start + 1..i];
                if !text.trim().is_empty() {
                    on_event(XmlEv::Text(&stack, text));
                }
            }
            let tag = &xml[i + 1..end];
            if let Some(rest) = tag.strip_prefix('/') {
                let name = local_name(rest.trim_end_matches('/'));
                while let Some(top) = stack.pop() {
                    if top == name {
                        break;
                    }
                }
                on_event(XmlEv::Tag(&stack, &name, true));
            } else {
                let self_closing = tag.ends_with('/');
                let trimmed = tag.trim_end_matches('/');
                let name_end = trimmed
                    .find(|c: char| c.is_whitespace())
                    .unwrap_or(trimmed.len());
                let name = local_name(&trimmed[..name_end]);
                if !trimmed.starts_with('!') && !trimmed.starts_with('?') {
                    if self_closing {
                        on_event(XmlEv::Tag(&stack, &name, true));
                    } else {
                        stack.push(name.clone());
                        on_event(XmlEv::Tag(&stack, &name, false));
                    }
                }
            }
            i = end + 1;
        } else {
            i += 1;
        }
    }
}

fn local_name(name: &str) -> String {
    match name.rfind(':') {
        Some(p) => name[p + 1..].to_string(),
        None => name.to_string(),
    }
}

fn decode_entities(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(p) = rest.find('&') {
        out.push_str(&rest[..p]);
        let tail = &rest[p..];
        let semi = match tail.find(';') {
            Some(sp) if sp <= 10 => sp,
            _ => {
                out.push('&');
                rest = &rest[p + 1..];
                continue;
            }
        };
        let entity = &tail[1..semi];
        let decoded = match entity {
            "amp" => Some('&'.to_string()),
            "lt" => Some('<'.to_string()),
            "gt" => Some('>'.to_string()),
            "quot" => Some('"'.to_string()),
            "apos" => Some('\''.to_string()),
            e if e.starts_with("#x") || e.starts_with("#X") => u32::from_str_radix(&e[2..], 16)
                .ok()
                .and_then(char::from_u32)
                .map(|c| c.to_string()),
            e if e.starts_with('#') => e[1..].parse::<u32>().ok().and_then(char::from_u32).map(|c| c.to_string()),
            _ => None,
        };
        match decoded {
            Some(d) => out.push_str(&d),
            None => {
                out.push('&');
                out.push_str(entity);
                out.push(';');
            }
        }
        rest = &tail[semi + 1..];
    }
    out.push_str(rest);
    out
}

fn normalize(text: String) -> String {
    let mut out = String::new();
    let mut blanks = 0;
    for line in text.replace("\r\n", "\n").split('\n') {
        let trimmed = line.split_whitespace().collect::<Vec<_>>().join(" ");
        if trimmed.is_empty() {
            blanks += 1;
            if blanks <= 2 {
                out.push('\n');
            }
        } else {
            blanks = 0;
            out.push_str(&trimmed);
            out.push('\n');
        }
    }
    out.trim().to_string()
}

// ----------------------------- docx -----------------------------

pub(crate) fn extract_docx(bytes: &[u8]) -> Result<String, String> {
    let xml = zip_entry_text(bytes, "word/document.xml")
        .ok_or("无法解析 Word 文档内容")?;
    let mut out = String::new();
    let mut paragraph = String::new();
    let mut in_p = false;
    scan_xml(&xml, |ev| match ev {
        XmlEv::Text(_stack, text) => {
            if in_p {
                paragraph.push_str(&decode_entities(text));
            }
        }
        XmlEv::Tag(stack, tag, ended) => {
            let in_paragraph = stack.iter().any(|s| s == "p");
            if !ended && in_paragraph && tag == "tab" {
                paragraph.push('\t');
            } else if !ended && in_paragraph && (tag == "br" || tag == "cr") {
                paragraph.push('\n');
            } else if ended && tag == "p" && in_p {
                in_p = false;
                out.push_str(&paragraph);
                out.push('\n');
                paragraph.clear();
            }
        }
    });
    Ok(normalize(out))
}

// ----------------------------- xlsx -----------------------------

fn slide_number(name: &str) -> u64 {
    name.rsplit(|c| c == '/' || c == '.')
        .next()
        .and_then(|s| {
            s.trim_start_matches(|c: char| !c.is_ascii_digit())
                .parse::<u64>()
                .ok()
        })
        .unwrap_or(0)
}

pub(crate) fn extract_xlsx(bytes: &[u8]) -> Result<String, String> {
    let shared = zip_entry_text(bytes, "xl/sharedStrings.xml");
    let mut shared_strings: Vec<String> = Vec::new();
    if let Some(xml) = shared {
        let mut current = String::new();
        let mut in_si = false;
        scan_xml(&xml, |ev| match ev {
            XmlEv::Text(_stack, text) => {
                if in_si {
                    current.push_str(&decode_entities(text));
                }
            }
            XmlEv::Tag(stack, tag, ended) => {
                if stack.iter().any(|s| s == "si") {
                    in_si = true;
                    if ended && tag == "si" {
                        shared_strings.push(std::mem::take(&mut current));
                        in_si = false;
                    }
                }
            }
        });
    }

    let mut sheets: BTreeMap<(u64, String), String> = BTreeMap::new();
    for_each_zip_entry(bytes, |name, data| {
        let lower = name.to_lowercase();
        if lower.starts_with("xl/worksheets/sheet") && lower.ends_with(".xml") {
            sheets.insert((slide_number(&name), name.to_string()), data);
        }
    });
    if sheets.is_empty() {
        return Err("无法解析表格内容".into());
    }
    let mut out = String::new();
    let multi = sheets.len() > 1;
    for ((_num, sheet_name), xml) in &sheets {
        if multi {
            let base = sheet_name.rsplit('/').next().unwrap_or(sheet_name);
            out.push_str(&format!("=== {} ===\n", base));
        }
        // 行 / 单元格解析需要属性（t="s"），这里用专用扫描
        out.push_str(&xlsx_rows(xml, &shared_strings));
        out.push('\n');
    }
    Ok(normalize(out))
}

/// xlsx 行解析：需要读取 c 元素的 t 属性与 v 子元素文本
fn xlsx_rows(xml: &str, shared: &[String]) -> String {
    let mut out = String::new();
    let mut stack: Vec<String> = Vec::new();
    let mut cell_type = String::new();
    let mut cell_value = String::new();
    let mut row_cells: Vec<String> = Vec::new();
    let bytes = xml.as_bytes();
    let mut i = 0usize;
    while i < bytes.len() {
        if bytes[i] == b'<' {
            let end = match xml[i..].find('>') {
                Some(p) => i + p,
                None => break,
            };
            // 标签前的文本 → 单元格值
            if let Some(prev) = xml[..i].rfind('>') {
                let text = &xml[prev + 1..i];
                if !text.is_empty()
                    && stack.last().map(|s| s == "v").unwrap_or(false)
                {
                    cell_value.push_str(&decode_entities(text));
                }
            }
            let tag = &xml[i + 1..end];
            if let Some(rest) = tag.strip_prefix('/') {
                let name = local_name(rest);
                if name == "c" {
                    let value = if cell_type == "s" {
                        cell_value
                            .trim()
                            .parse::<usize>()
                            .ok()
                            .and_then(|idx| shared.get(idx).cloned())
                            .unwrap_or_default()
                    } else {
                        cell_value.clone()
                    };
                    if !value.trim().is_empty() {
                        row_cells.push(value);
                    }
                    cell_value.clear();
                    cell_type.clear();
                } else if name == "row" {
                    if !row_cells.is_empty() {
                        out.push_str(&row_cells.join(" "));
                        out.push('\n');
                    }
                    row_cells.clear();
                }
                while let Some(top) = stack.pop() {
                    if top == name {
                        break;
                    }
                }
            } else {
                let self_closing = tag.ends_with('/');
                let trimmed = tag.trim_end_matches('/');
                let name_end = trimmed
                    .find(|c: char| c.is_whitespace())
                    .unwrap_or(trimmed.len());
                let name = local_name(&trimmed[..name_end]);
                if name == "c" {
                    cell_type = attribute_of(trimmed, "t");
                }
                if self_closing {
                    if name == "c" {
                        // 空单元格
                        if !cell_value.trim().is_empty() {
                            row_cells.push(cell_value.clone());
                        }
                        cell_value.clear();
                        cell_type.clear();
                    }
                } else {
                    stack.push(name.clone());
                }
            }
            i = end + 1;
        } else {
            i += 1;
        }
    }
    if !row_cells.is_empty() {
        out.push_str(&row_cells.join(" "));
        out.push('\n');
    }
    out
}

fn attribute_of(tag: &str, name: &str) -> String {
    // 查找 name="value" 或 name='value'
    let pattern = format!("{}=\"", name);
    if let Some(p) = tag.find(&pattern) {
        let rest = &tag[p + pattern.len()..];
        if let Some(e) = rest.find('"') {
            return rest[..e].to_string();
        }
    }
    let pattern2 = format!("{}='", name);
    if let Some(p) = tag.find(&pattern2) {
        let rest = &tag[p + pattern2.len()..];
        if let Some(e) = rest.find('\'') {
            return rest[..e].to_string();
        }
    }
    String::new()
}

// ----------------------------- pptx -----------------------------

pub(crate) fn extract_pptx(bytes: &[u8]) -> Result<String, String> {
    let mut slides: BTreeMap<(u64, String), String> = BTreeMap::new();
    for_each_zip_entry(bytes, |name, data| {
        let lower = name.to_lowercase();
        if lower.starts_with("ppt/slides/slide") && lower.ends_with(".xml") {
            slides.insert((slide_number(&name), name.to_string()), data);
        }
    });
    if slides.is_empty() {
        return Err("无法解析演示文稿内容".into());
    }
    let mut out = String::new();
    for ((_num, _name), xml) in &slides {
        let mut text = String::new();
        scan_xml(xml, |ev| match ev {
            XmlEv::Text(_stack, t) => {
                text.push_str(&decode_entities(t));
            }
            XmlEv::Tag(stack, tag, ended) => {
                if ended && tag == "p" && stack.len() > 1 {
                    text.push('\n');
                }
            }
        });
        out.push_str(&normalize(text));
        out.push('\n');
    }
    Ok(normalize(out))
}

// ----------------------------- odf -----------------------------

pub(crate) fn extract_odf(bytes: &[u8]) -> Result<String, String> {
    let xml = zip_entry_text(bytes, "content.xml").ok_or("无法解析文档内容")?;
    let mut out = String::new();
    let mut paragraph = String::new();
    scan_xml(&xml, |ev| match ev {
        XmlEv::Text(_stack, text) => {
            paragraph.push_str(&decode_entities(text));
        }
        XmlEv::Tag(stack, tag, ended) => {
            let in_para = stack.iter().any(|s| s == "p" || s == "h");
            if in_para && ended && (tag == "p" || tag == "h") {
                if !paragraph.trim().is_empty() {
                    out.push_str(paragraph.trim());
                    out.push('\n');
                }
                paragraph.clear();
            }
        }
    });
    Ok(normalize(out))
}

// ----------------------------- rtf -----------------------------

pub(crate) fn extract_rtf(bytes: &[u8]) -> Result<String, String> {
    let raw = String::from_utf8_lossy(bytes).to_string();
    let mut out = String::new();
    let mut chars = raw.chars().peekable();
    let mut skip_depth = 0usize;
    while let Some(c) = chars.next() {
        match c {
            '{' => {
                // 跳过字体表等控制组：{\fonttbl {\fontinfom...}} / {\colortbl}
                if raw_lookahead_is_control(chars.clone(), &[
                    "\\fonttbl", "\\colortbl", "\\stylesheet", "\\info",
                ]) {
                    skip_depth += 1;
                }
            }
            '}' => {
                if skip_depth > 0 {
                    skip_depth -= 1;
                }
            }
            '\\' => {
                let word: String = chars
                    .clone()
                    .take_while(|ch| ch.is_ascii_alphabetic() || ch.is_ascii_digit() || *ch == '\'')
                    .take(10)
                    .collect();
                if word.starts_with('u') && word.len() > 1 {
                    // \uN：Unicode 字符（后跟一个 fallback 字符，跳过）
                    let mut num = String::new();
                    while let Some(&n) = chars.peek() {
                        if n.is_ascii_digit() {
                            num.push(n);
                            chars.next();
                        } else {
                            break;
                        }
                    }
                    if let Ok(code) = num.parse::<i32>() {
                        if let Some(uc) = char::from_u32(if code < 0 {
                            (65536 + code) as u32
                        } else {
                            code as u32
                        }) {
                            if skip_depth == 0 {
                                out.push(uc);
                            }
                        }
                    }
                    if let Some(&n) = chars.peek() {
                        if !n.is_ascii_alphanumeric() {
                            chars.next();
                        }
                    }
                } else if word == "par" {
                    if skip_depth == 0 {
                        out.push('\n');
                    }
                    for _ in 0..3 {
                        chars.next();
                    }
                } else if word == "tab" {
                    if skip_depth == 0 {
                        out.push('\t');
                    }
                    for _ in 0..3 {
                        chars.next();
                    }
                } else if word.starts_with('\'') {
                    // \'xx 十六进制字节
                    let hex: String = word[1..].chars().collect();
                    if let Ok(byte) = u8::from_str_radix(&hex, 16) {
                        if skip_depth == 0 {
                            out.push(byte as char);
                        }
                    }
                    for _ in 0..word.len() {
                        chars.next();
                    }
                } else {
                    // 普通控制词：跳过该词与可选数字参数
                    for _ in 0..word.len() {
                        chars.next();
                    }
                    while let Some(&n) = chars.peek() {
                        if n.is_ascii_digit() {
                            chars.next();
                        } else {
                            break;
                        }
                    }
                    if let Some(&n) = chars.peek() {
                        if n == ' ' {
                            chars.next();
                        }
                    }
                }
            }
            '\n' | '\r' => {}
            other => {
                if skip_depth == 0 {
                    out.push(other);
                }
            }
        }
    }
    let text: String = out
        .split('\n')
        .map(|line| line.split_whitespace().collect::<Vec<_>>().join(" "))
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    Ok(text)
}

fn raw_lookahead_is_control<I: Iterator<Item = char>>(mut it: I, needles: &[&str]) -> bool {
    let mut buf = String::new();
    for _ in 0..24 {
        if let Some(c) = it.next() {
            buf.push(c);
        }
    }
    needles.iter().any(|n| buf.contains(n))
}

// ----------------------------- epub -----------------------------

pub(crate) fn extract_epub(bytes: &[u8]) -> Result<String, String> {
    let mut pages: BTreeMap<String, String> = BTreeMap::new();
    for_each_zip_entry(bytes, |name, data| {
        let lower = name.to_lowercase();
        if lower.ends_with(".xhtml") || lower.ends_with(".html") || lower.ends_with(".htm") {
            pages.insert(name.to_string(), data);
        }
    });
    if pages.is_empty() {
        return Err("无法解析 EPUB 内容".into());
    }
    let mut out = String::new();
    for (_name, xml) in pages {
        let mut text = String::new();
        scan_xml(&xml, |ev| match ev {
            XmlEv::Text(_stack, t) => {
                text.push_str(&decode_entities(t));
            }
            XmlEv::Tag(_stack, tag, ended) => {
                if ended && (tag == "p" || tag == "h1" || tag == "h2" || tag == "div") {
                    text.push('\n');
                }
            }
        });
        out.push_str(&normalize(text));
        out.push('\n');
    }
    Ok(normalize(out))
}

// ----------------------------- zip 工具 -----------------------------

fn for_each_zip_entry(
    bytes: &[u8],
    mut f: impl FnMut(&str, String),
) {
    let cursor = std::io::Cursor::new(bytes);
    let mut archive = match zip::ZipArchive::new(cursor) {
        Ok(a) => a,
        Err(_) => return,
    };
    for i in 0..archive.len() {
        let mut file = match archive.by_index(i) {
            Ok(f) => f,
            Err(_) => continue,
        };
        if file.is_dir() {
            continue;
        }
        let name = file.name().to_string();
        let mut data = String::new();
        if std::io::Read::read_to_string(&mut file, &mut data).is_ok() {
            f(&name, data);
        }
    }
}

fn zip_entry_text(bytes: &[u8], name: &str) -> Option<String> {
    let cursor = std::io::Cursor::new(bytes);
    let mut archive = zip::ZipArchive::new(cursor).ok()?;
    let mut file = archive.by_name(name).ok()?;
    let mut data = String::new();
    std::io::Read::read_to_string(&mut file, &mut data).ok()?;
    Some(data)
}
// ----------------------------- 旧版 Office / HTML / 二进制 -----------------------------

fn html_to_text(xml: &str) -> String {
    let mut out = String::new();
    let bytes = xml.as_bytes();
    let mut i = 0usize;
    let mut in_tag = false;
    while i < bytes.len() {
        let c = xml[i..].chars().next().unwrap();
        if c == '<' {
            in_tag = true;
            out.push(' ');
        } else if c == '>' && in_tag {
            in_tag = false;
        } else if !in_tag {
            out.push(c);
        }
        i += c.len_utf8();
    }
    normalize(decode_entities(&out))
}

/// 二进制文本抓取：UTF-16LE 段 + ASCII 段，去重后按行拼接
fn binary_text(bytes: &[u8]) -> String {
    let mut segments: Vec<String> = Vec::new();
    // UTF-16LE
    let mut buf = String::new();
    let mut i = 0usize;
    while i + 1 < bytes.len() {
        let code = u16::from_le_bytes([bytes[i], bytes[i + 1]]);
        let printable = code == 9
            || code == 10
            || code == 13
            || (code >= 32 && code != 0xFFFE && code != 0xFFFF);
        if printable {
            buf.push(char::from_u32(code as u32).unwrap_or(' '));
            i += 2;
        } else {
            let t = buf.trim().to_string();
            if t.chars().count() >= 4 {
                segments.push(t);
            }
            buf.clear();
            i += 2;
        }
    }
    let t = buf.trim().to_string();
    if t.chars().count() >= 4 {
        segments.push(t);
    }
    // ASCII
    let mut ascii = String::new();
    for &b in bytes {
        if b == 9 || b == 10 || b == 13 || (32..127).contains(&b) {
            ascii.push(b as char);
        } else {
            let t = ascii.trim().to_string();
            if t.chars().count() >= 8 {
                segments.push(t);
            }
            ascii.clear();
        }
    }
    let t = ascii.trim().to_string();
    if t.chars().count() >= 8 {
        segments.push(t);
    }

    let mut seen = std::collections::HashSet::new();
    let mut lines: Vec<String> = Vec::new();
    for item in &segments {
        for line in item.split('\n') {
            let clean = line.trim().to_string();
            if clean.chars().count() >= 4
                && clean.chars().count() < 500
                && seen.insert(clean.clone())
            {
                lines.push(clean);
            }
        }
    }
    lines.join("\n")
}

fn libreoffice_convert(path: &str, ext: &str) -> Option<String> {
    if !cfg!(any(target_os = "linux", target_os = "windows", target_os = "macos")) {
        return None;
    }
    let temp = std::env::temp_dir().join(format!("fm_lo_{}", std::process::id()));
    let out_dir = temp.join("out");
    let profile = temp.join("profile");
    let _ = std::fs::create_dir_all(&out_dir);
    let _ = std::fs::create_dir_all(&profile);
    let target = match ext {
        "doc" => "txt:Text (encoded):UTF8",
        "xls" => "xlsx",
        _ => "pptx",
    };
    let args = [
        "--headless".to_string(),
        "--norestore".to_string(),
        format!("-env:UserInstallation={}", profile.to_string_lossy()),
        "--convert-to".to_string(),
        target.to_string(),
        "--outdir".to_string(),
        out_dir.to_string_lossy().to_string(),
        path.to_string(),
    ];
    let mut result = None;
    for cmd in ["soffice", "libreoffice"] {
        if let Ok(output) = std::process::Command::new(cmd).args(&args).output() {
            if output.status.success() {
                result = Some(());
                break;
            }
        }
    }
    if result.is_none() {
        let _ = std::fs::remove_dir_all(&temp);
        return None;
    }
    let base = Path::new(path)
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_default();
    let converted = match ext {
        "doc" => std::fs::read_to_string(out_dir.join(format!("{}.txt", base))).ok(),
        "xls" => {
            let xlsx = out_dir.join(format!("{}.xlsx", base));
            std::fs::read(&xlsx).ok().and_then(|b| extract_xlsx(&b).ok())
        }
        _ => {
            let pptx = out_dir.join(format!("{}.pptx", base));
            std::fs::read(&pptx).ok().and_then(|b| extract_pptx(&b).ok())
        }
    };
    let _ = std::fs::remove_dir_all(&temp);
    converted.filter(|s| !s.trim().is_empty())
}

/// 旧版 Office（doc/xls/ppt）：rtf 伪装 / OOXML 伪装 / HTML / LibreOffice 转换 / 二进制抓取
pub(crate) fn extract_legacy(bytes: &[u8], path: &str, ext: &str) -> Option<String> {
    if bytes.len() >= 4 {
        if bytes[..4].starts_with(b"{\\rt") {
            return extract_rtf(bytes).ok();
        }
        if bytes[0] == 0x50 && bytes[1] == 0x4B {
            // 实际为 OOXML 压缩包但扩展名为旧格式
            if ext == "doc" {
                if let Ok(text) = extract_docx(bytes) {
                    return Some(text);
                }
            }
            if ext == "xls" {
                if let Ok(text) = extract_xlsx(bytes) {
                    return Some(text);
                }
            }
        }
    }
    let head_len = bytes.len().min(512);
    let head = String::from_utf8_lossy(&bytes[..head_len])
        .trim_start()
        .to_lowercase();
    if head.starts_with('<') {
        let html = String::from_utf8_lossy(bytes).to_string();
        return Some(html_to_text(&html));
    }
    if let Some(converted) = libreoffice_convert(path, ext) {
        return Some(normalize(converted));
    }
    let fallback = binary_text(bytes);
    if !fallback.trim().is_empty() {
        return Some(normalize(fallback));
    }
    None
}

