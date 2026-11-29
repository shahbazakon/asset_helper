import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Pixel size of an image.
class ImageDimensions {
  const ImageDimensions(this.width, this.height);
  final int width;
  final int height;

  int get longestSide => width > height ? width : height;

  @override
  String toString() => '${width}x$height';
}

final RegExp _svgTag = RegExp(r'<svg\b[^>]*>', caseSensitive: false);
final RegExp _svgWidth = RegExp(r'''\swidth\s*=\s*["']([0-9.]+)[a-z%]*["']''', caseSensitive: false);
final RegExp _svgHeight = RegExp(r'''\sheight\s*=\s*["']([0-9.]+)[a-z%]*["']''', caseSensitive: false);
final RegExp _svgViewBox = RegExp(
  r'''viewBox\s*=\s*["']\s*[-0-9.]+[\s,]+[-0-9.]+[\s,]+([0-9.]+)[\s,]+([0-9.]+)\s*["']''',
  caseSensitive: false,
);

/// Reads width and height from a PNG, JPEG, GIF, WebP, BMP or SVG file without
/// decoding pixels. Returns null for unsupported or broken files.
ImageDimensions? readImageDimensions(String path) {
  try {
    final bytes = File(path).readAsBytesSync();
    return dimensionsFromBytes(bytes, path);
  } on FileSystemException {
    return null;
  }
}

/// Same as [readImageDimensions] for bytes already in memory.
ImageDimensions? dimensionsFromBytes(Uint8List bytes, String path) {
  if (path.toLowerCase().endsWith('.svg')) return _svgDimensions(bytes);
  try {
    final decoder = img.findDecoderForData(bytes);
    if (decoder == null) return null;
    final info = decoder.startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) return null;
    return ImageDimensions(info.width, info.height);
  } catch (_) {
    return null;
  }
}

ImageDimensions? _svgDimensions(Uint8List bytes) {
  final head = String.fromCharCodes(bytes.take(8192));
  final tag = _svgTag.firstMatch(head)?.group(0);
  if (tag == null) return null;
  final width = double.tryParse(_svgWidth.firstMatch(tag)?.group(1) ?? '');
  final height = double.tryParse(_svgHeight.firstMatch(tag)?.group(1) ?? '');
  if (width != null && height != null && width > 0 && height > 0) {
    return ImageDimensions(width.round(), height.round());
  }
  final vb = _svgViewBox.firstMatch(tag);
  if (vb != null) {
    final w = double.tryParse(vb[1]!), h = double.tryParse(vb[2]!);
    if (w != null && h != null && w > 0 && h > 0) return ImageDimensions(w.round(), h.round());
  }
  return null;
}

/// True for GIF/WebP/APNG files with more than one frame. Such files must never
/// be re-encoded by the optimizer.
bool isAnimated(Uint8List bytes) {
  try {
    final decoder = img.findDecoderForData(bytes);
    if (decoder == null) return false;
    final info = decoder.startDecode(bytes);
    return (info?.numFrames ?? 1) > 1;
  } catch (_) {
    return false;
  }
}
