import 'package:path/path.dart' as p;

/// 文件类型扩展名归类：图片 / 视频 / 音频 / 文本 / 压缩包统一在此维护
class FileTypes {
  FileTypes._();

  static const imageExtensions = <String>{
    'jpg',
    'jpeg',
    'jpe',
    'jfif',
    'png',
    'apng',
    'gif',
    'webp',
    'bmp',
    'wbmp',
    'tif',
    'tiff',
    'ico',
    'cur',
    'tga',
    'icb',
    'vda',
    'vst',
    'psd',
    'pvr',
    'pnm',
    'pbm',
    'pgm',
    'ppm',
    'exr',
    'svg',
    'svgz',
    'heic',
    'heif',
    'hif',
    'avif',
    'jp2',
    'j2k',
    'jpf',
    'jpx',
    'jxl',
  };

  /// Flutter 引擎可直接渲染的栅格图片格式
  static const directImageExtensions = <String>{
    'jpg',
    'jpeg',
    'jpe',
    'jfif',
    'png',
    'apng',
    'gif',
    'webp',
    'bmp',
  };

  /// 由 Dart image 包直接解码的栅格格式
  static const dartRasterExtensions = <String>{
    'tif',
    'tiff',
    'ico',
    'cur',
    'tga',
    'icb',
    'vda',
    'vst',
    'psd',
    'pvr',
    'pnm',
    'pbm',
    'pgm',
    'ppm',
    'exr',
    'wbmp',
  };

  static const svgExtensions = <String>{'svg', 'svgz'};

  static const videoExtensions = <String>{
    'mp4',
    'm4v',
    'mov',
    'mkv',
    'webm',
    'avi',
    'ts',
    'flv',
    'f4v',
    '3gp',
    '3g2',
    'mpg',
    'mpeg',
    'm2v',
    'm2ts',
    'mts',
    'vob',
    'ogv',
    'wmv',
    'asf',
    'rm',
    'rmvb',
    'mxf',
    'dv',
  };

  static const audioExtensions = <String>{
    'mp3',
    'flac',
    'wav',
    'm4a',
    'aac',
    'ogg',
    'oga',
    'opus',
    'aiff',
    'aif',
    'alac',
    'ape',
    'amr',
    'wma',
    'ac3',
    'dts',
    'm4b',
    'mid',
    'midi',
    'pcm',
  };

  static const textExtensions = <String>{
    'txt',
    'text',
    'md',
    'markdown',
    'mdown',
    'mkd',
    'mkdn',
    'rst',
    'diff',
    'patch',
    'log',
    'ini',
    'conf',
    'config',
    'cfg',
    'env',
    'properties',
    'toml',
    'plist',
    'csv',
    'tsv',
    'json',
    'jsonc',
    'json5',
    'yaml',
    'yml',
    'xml',
    'html',
    'htm',
    'css',
    'scss',
    'sass',
    'less',
    'js',
    'jsx',
    'mjs',
    'cjs',
    'ts',
    'tsx',
    'vue',
    'svelte',
    'py',
    'pyw',
    'java',
    'kt',
    'kts',
    'scala',
    'groovy',
    'gradle',
    'c',
    'h',
    'cpp',
    'cxx',
    'cc',
    'hpp',
    'hh',
    'cs',
    'go',
    'rs',
    'rb',
    'php',
    'swift',
    'm',
    'mm',
    'lua',
    'r',
    'pl',
    'pm',
    'sh',
    'bash',
    'zsh',
    'fish',
    'bat',
    'cmd',
    'ps1',
    'dart',
    'sql',
    'graphql',
    'gql',
    'proto',
    'tex',
    'bib',
    'srt',
    'vtt',
    'ass',
    'ssa',
    'lrc',
    'cmake',
    'mk',
    'dockerfile',
    'gitignore',
    'gitattributes',
    'editorconfig',
    'xib',
    'storyboard',
  };

  static const codeExtensions = <String>{
    'dart',
    'py',
    'pyw',
    'js',
    'jsx',
    'mjs',
    'cjs',
    'ts',
    'tsx',
    'java',
    'kt',
    'kts',
    'scala',
    'groovy',
    'gradle',
    'c',
    'h',
    'cpp',
    'cxx',
    'cc',
    'hpp',
    'hh',
    'cs',
    'go',
    'rs',
    'rb',
    'php',
    'swift',
    'm',
    'mm',
    'lua',
    'r',
    'pl',
    'pm',
    'sh',
    'bash',
    'zsh',
    'fish',
    'bat',
    'cmd',
    'ps1',
    'sql',
    'json',
    'jsonc',
    'yaml',
    'yml',
    'xml',
    'html',
    'htm',
    'css',
    'scss',
    'sass',
    'less',
    'vue',
    'svelte',
    'graphql',
    'gql',
    'proto',
  };

  static const markdownExtensions = <String>{
    'md',
    'markdown',
    'mdown',
    'mkd',
    'mkdn',
  };

  static const documentExtensions = <String>{
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'odt',
    'ods',
    'odp',
    'rtf',
    'epub',
  };

  static const hexExtensions = <String>{'bin', 'dat'};

  static const archiveExtensions = <String>{
    'zip',
    'rar',
    '7z',
    'tar',
    'gz',
    'tgz',
    'bz2',
    'tbz',
    'tbz2',
    'xz',
    'txz',
    'zst',
    'tzst',
    'tzstd',
  };

  static const _textNames = <String>{
    'makefile',
    'dockerfile',
    'readme',
    'license',
    'licence',
    'changelog',
    'procfile',
    '.gitignore',
    '.gitattributes',
    '.editorconfig',
    '.env',
    '.npmrc',
    '.yarnrc',
  };

  static String extensionOf(String path) =>
      p.extension(path).replaceFirst('.', '').toLowerCase();

  static bool isImage(String ext) => imageExtensions.contains(ext);

  static bool isDirectImage(String ext) => directImageExtensions.contains(ext);

  static bool isSvg(String ext) => svgExtensions.contains(ext);

  static bool isVideo(String ext) => videoExtensions.contains(ext);

  static bool isAudio(String ext) => audioExtensions.contains(ext);

  static bool isArchive(String ext) =>
      archiveExtensions.contains(ext) ||
      (ext != '000' && RegExp(r'^\d{3}$').hasMatch(ext));

  static bool isDocument(String ext) => documentExtensions.contains(ext);

  static bool isPdf(String ext) => ext == 'pdf';

  static bool isHex(String ext) => hexExtensions.contains(ext);

  static bool isTextExtension(String ext) => textExtensions.contains(ext);

  static bool isMarkdown(String ext) => markdownExtensions.contains(ext);

  static bool isTextName(String name) =>
      _textNames.contains(name.toLowerCase());

  static String? kindOfExtension(String ext) {
    if (isImage(ext)) return 'image';
    if (isVideo(ext)) return 'video';
    if (isAudio(ext)) return 'audio';
    if (isArchive(ext)) return 'archive';
    if (isPdf(ext)) return 'pdf';
    if (isDocument(ext)) return 'document';
    if (isHex(ext)) return 'hex';
    if (isTextExtension(ext)) return 'text';
    return null;
  }

  static String? kindOfEntry(String name, String ext) =>
      kindOfExtension(ext) ?? (isTextName(name) ? 'text' : null);
}
