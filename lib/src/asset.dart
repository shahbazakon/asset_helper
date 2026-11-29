import 'package:path/path.dart' as p;

/// Broad category of an asset, derived from its file extension.
enum AssetType {
  image,
  svg,
  font,
  json,
  yaml,
  text,
  video,
  audio,
  rive,
  shader,
  other;

  /// Human readable label, e.g. `Images`.
  String get label => switch (this) {
        AssetType.image => 'Images',
        AssetType.svg => 'SVG',
        AssetType.font => 'Fonts',
        AssetType.json => 'JSON',
        AssetType.yaml => 'YAML',
        AssetType.text => 'Text',
        AssetType.video => 'Video',
        AssetType.audio => 'Audio',
        AssetType.rive => 'Rive',
        AssetType.shader => 'Shaders',
        AssetType.other => 'Other',
      };
}

/// Maps a file extension (with or without the dot, any case) to an [AssetType].
extension AssetTypeFromExtension on String {
  AssetType toAssetType() {
    final ext = toLowerCase().replaceFirst('.', '');
    return switch (ext) {
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' || 'avif' || 'heic' || 'ico' => AssetType.image,
      'svg' => AssetType.svg,
      'ttf' || 'otf' || 'woff' || 'woff2' => AssetType.font,
      'json' => AssetType.json,
      'yaml' || 'yml' => AssetType.yaml,
      'txt' || 'md' || 'csv' || 'html' || 'xml' || 'env' => AssetType.text,
      'mp4' || 'mov' || 'avi' || 'mkv' || 'webm' => AssetType.video,
      'mp3' || 'wav' || 'ogg' || 'm4a' || 'aac' || 'flac' => AssetType.audio,
      'riv' => AssetType.rive,
      'frag' || 'glsl' => AssetType.shader,
      _ => AssetType.other,
    };
  }
}

/// One asset file found in the project.
///
/// Paths are project-relative and always use `/` separators, exactly as they
/// appear in `pubspec.yaml` and in `Image.asset('...')` calls.
class Asset {
  Asset({
    required this.path,
    required this.absolutePath,
    required this.size,
    List<String> variants = const [],
    this.width,
    this.height,
  }) : variants = List.unmodifiable(variants);

  /// Project-relative path, e.g. `assets/images/logo.png`.
  final String path;

  /// Absolute path on disk.
  final String absolutePath;

  /// File size in bytes.
  final int size;

  /// Resolution-aware variants of this asset, e.g. `assets/images/2.0x/logo.png`.
  final List<String> variants;

  /// Pixel width when image metadata was read, otherwise null.
  final int? width;

  /// Pixel height when image metadata was read, otherwise null.
  final int? height;

  /// Lower-case extension without the dot, e.g. `png`.
  String get extension => p.posix.extension(path).replaceFirst('.', '').toLowerCase();

  /// File name without directory or extension, e.g. `logo`.
  String get name => p.posix.basenameWithoutExtension(path);

  /// File name with extension, e.g. `logo.png`.
  String get fileName => p.posix.basename(path);

  /// Directory part of [path] without trailing slash, e.g. `assets/images`.
  String get directory => p.posix.dirname(path);

  AssetType get type => extension.toAssetType();

  bool get isImage => type == AssetType.image;

  /// `assets/images/logo.png` split into `['assets', 'images', 'logo.png']`.
  List<String> get segments => p.posix.split(path);

  Asset copyWith({int? width, int? height, List<String>? variants}) => Asset(
        path: path,
        absolutePath: absolutePath,
        size: size,
        variants: variants ?? this.variants,
        width: width ?? this.width,
        height: height ?? this.height,
      );

  @override
  String toString() => 'Asset($path, $size bytes)';

  @override
  bool operator ==(Object other) => other is Asset && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

/// Formats a byte count for humans: `616.4 KB`, `1.2 MB`.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}
