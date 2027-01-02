import '../core/native/native_core.dart';

class DocumentException implements Exception {
  DocumentException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 文档文本提取：全部由 Rust 核心库实现
/// 支持 doc / docx / xls / xlsx / ppt / pptx / odt / ods / odp / rtf / epub
class DocumentService {
  DocumentService._();

  static const _supported = {
    'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx',
    'odt', 'ods', 'odp', 'rtf', 'epub',
  };

  static Future<String> extractText(String path, String ext) async {
    final normalized = ext.toLowerCase();
    if (!_supported.contains(normalized)) {
      throw DocumentException('暂不支持预览该文档格式');
    }
    final text = NativeCore.docText(path, normalized);
    if (text == null) {
      throw DocumentException('无法解析文档内容');
    }
    return text;
  }
}
