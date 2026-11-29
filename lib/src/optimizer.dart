import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'asset.dart';
import 'backup.dart';
import 'config.dart';
import 'image_info.dart';

/// Minimum saving for a rewrite to be worth it: 5% of the original and at least
/// half a kilobyte, so tiny icons are not churned for a handful of bytes.
const int minSavingPercent = 5;
const int minSavingBytes = 512;

/// Extensions the optimizer knows how to handle.
const Set<String> optimizableExtensions = {'png', 'jpg', 'jpeg', 'svg', 'json', 'webp', 'gif'};

/// The optimizer's decision for one file. Nothing is written until
/// [applyOptimizations] runs.
class OptimizeResult {
  OptimizeResult({
    required this.path,
    required this.before,
    required this.after,
    this.action,
    this.bytes,
    this.newPath,
    this.lossy = false,
    this.note,
  });

  OptimizeResult.skipped(this.path, this.before, this.note)
      : after = before,
        action = null,
        bytes = null,
        newPath = null,
        lossy = false;

  /// Project-relative path of the original file.
  final String path;
  final int before;
  final int after;

  /// Human label of what will be done, e.g. `PNG palette (lossless)`.
  final String? action;

  /// New file contents, null when nothing should change.
  final Uint8List? bytes;

  /// Set when the file extension changes (WebP conversion).
  final String? newPath;

  /// Whether pixels were changed (quantized, re-encoded with loss, resized).
  final bool lossy;

  /// Why the file was skipped, or extra detail.
  final String? note;

  bool get hasGain => bytes != null && after < before;
  int get saved => hasGain ? before - after : 0;

  /// The same result as a skip, used when a target name turns out to be taken.
  OptimizeResult asSkipped(String why) => OptimizeResult.skipped(path, before, why);
}

/// Everything one isolate needs to optimize one file.
class OptimizeJob {
  const OptimizeJob({
    required this.absolutePath,
    required this.relativePath,
    required this.projectRoot,
    required this.lossy,
    required this.webp,
    required this.quality,
    required this.maxDimension,
    this.hasVariants = false,
  });

  final String absolutePath;
  final String relativePath;

  /// Needed to see whether a WebP target name is already taken on disk.
  final String projectRoot;
  final bool lossy;
  final bool webp;
  final int quality;
  final int? maxDimension;

  /// True when the asset has `2.0x`/`3.0x` variants. Renaming such a file would
  /// orphan the variants, so WebP conversion is skipped for it.
  final bool hasVariants;

  factory OptimizeJob.forAsset(Asset asset, OptimizeConfig config, {String projectRoot = ''}) => OptimizeJob(
        absolutePath: asset.absolutePath,
        relativePath: asset.path,
        projectRoot: projectRoot,
        lossy: config.lossy,
        webp: config.webp,
        quality: config.quality,
        maxDimension: config.maxDimension,
        hasVariants: asset.variants.isNotEmpty,
      );
}

/// Plans optimizations for [assets] in parallel isolates. Nothing is written.
Future<List<OptimizeResult>> planOptimizations(
  Iterable<Asset> assets,
  OptimizeConfig config, {
  int? concurrency,
  String projectRoot = '',
  void Function(OptimizeResult result)? onResult,
}) async {
  final jobs = assets
      .where((a) => optimizableExtensions.contains(a.extension))
      .map((a) => OptimizeJob.forAsset(a, config, projectRoot: projectRoot))
      .toList();
  final workers = math.max(1, math.min(concurrency ?? (Platform.numberOfProcessors - 1), jobs.length));
  final results = <OptimizeResult>[];
  var next = 0;

  Future<void> worker() async {
    while (next < jobs.length) {
      final job = jobs[next++];
      final result = await _inIsolate(job);
      results.add(result);
      onResult?.call(result);
    }
  }

  await Future.wait(List.generate(workers, (_) => worker()));
  final resolved = _resolveTargetClashes(results);
  resolved.sort((a, b) {
    final bySaved = b.saved.compareTo(a.saved);
    return bySaved != 0 ? bySaved : a.path.compareTo(b.path);
  });
  return resolved;
}

/// Two files can convert to the same `.webp` name (`a.png` and `a.jpg`). Only
/// the bigger win keeps the name; the others are skipped, because writing both
/// would silently destroy one image and point its references at the other.
List<OptimizeResult> _resolveTargetClashes(List<OptimizeResult> results) {
  final byTarget = <String, List<OptimizeResult>>{};
  for (final r in results) {
    if (r.newPath != null && r.hasGain) byTarget.putIfAbsent(r.newPath!, () => []).add(r);
  }
  final losers = <String, String>{}; // path -> reason
  for (final entry in byTarget.entries) {
    if (entry.value.length < 2) continue;
    // Same tie-break as the caller's ordering, so the same tree always loses
    // the same file instead of flipping between runs.
    final sorted = [...entry.value]..sort((a, b) {
        final bySaved = b.saved.compareTo(a.saved);
        return bySaved != 0 ? bySaved : a.path.compareTo(b.path);
      });
    for (final loser in sorted.skip(1)) {
      losers[loser.path] = 'another file also converts to ${entry.key}';
    }
  }
  if (losers.isEmpty) return results;
  return results.map((r) => losers.containsKey(r.path) ? r.asSkipped(losers[r.path]!) : r).toList();
}

/// A top-level function, so the closure handed to the isolate captures only
/// [job] and never the caller's context (printers, sinks, ...).
Future<OptimizeResult> _inIsolate(OptimizeJob job) => Isolate.run(() => optimizeFile(job));

/// Optimizes a single file in memory. Safe to run inside an isolate.
OptimizeResult optimizeFile(OptimizeJob job) {
  final Uint8List bytes;
  try {
    bytes = File(job.absolutePath).readAsBytesSync();
  } on FileSystemException catch (e) {
    return OptimizeResult.skipped(job.relativePath, 0, 'cannot read: ${e.message}');
  }
  final ext = p.extension(job.relativePath).toLowerCase().replaceFirst('.', '');
  try {
    return switch (ext) {
      'png' => _optimizePng(job, bytes),
      'jpg' || 'jpeg' => _optimizeJpeg(job, bytes),
      'svg' => _optimizeText(job, bytes, minifySvg, 'SVG minify'),
      'json' => _optimizeText(job, bytes, minifyJson, 'JSON minify'),
      'webp' => _skip(job, bytes, 'already WebP'),
      'gif' => _skip(
          job, bytes, isAnimated(bytes) ? 'animated GIF' : 'GIF; convert to PNG or WebP by hand if needed'),
      _ => _skip(job, bytes, 'unsupported type'),
    };
  } catch (e) {
    return _skip(job, bytes, 'could not process: $e');
  }
}

OptimizeResult _skip(OptimizeJob job, Uint8List bytes, String note) =>
    OptimizeResult.skipped(job.relativePath, bytes.length, note);

/// Whether this job may rename the file to `.webp`.
bool _mayConvert(OptimizeJob job) {
  if (!job.webp) return false;
  if (job.hasVariants) return false;
  final target = p.posix.setExtension(job.relativePath, '.webp');
  if (target == job.relativePath) return false;
  if (job.projectRoot.isEmpty) return true;
  // Never overwrite a file the user already has at the target name.
  return !File(p.join(job.projectRoot, p.joinAll(p.posix.split(target)))).existsSync();
}

String? _webpBlockedReason(OptimizeJob job) {
  if (!job.webp) return null;
  if (job.hasVariants) return 'WebP skipped: it has 2.0x/3.0x variants that would be orphaned';
  final target = p.posix.setExtension(job.relativePath, '.webp');
  if (job.projectRoot.isNotEmpty &&
      File(p.join(job.projectRoot, p.joinAll(p.posix.split(target)))).existsSync()) {
    return 'WebP skipped: $target already exists';
  }
  return null;
}

OptimizeResult _optimizePng(OptimizeJob job, Uint8List bytes) {
  if (isAnimated(bytes)) return _skip(job, bytes, 'animated PNG');
  var image = img.decodePng(bytes);
  if (image == null) return _skip(job, bytes, 'not a valid PNG');

  var lossy = false;
  final actions = <String>[];
  final resized = _resizeIfNeeded(image, job.maxDimension);
  if (resized != null) {
    image = resized;
    lossy = true;
    actions.add('resize to ${image.width}x${image.height}');
  }

  final candidates = <_Candidate>[
    _Candidate('PNG recompress', img.encodePng(image, level: 9), lossy),
  ];

  // A palette PNG is only lossless when every colour survives, which needs the
  // full RGB(A) channels: on a 1- or 2-channel image the green and blue
  // components read as zero and the result would be tinted.
  final paletteSource =
      image.format == img.Format.uint8 && !image.hasPalette && image.numChannels >= 3 ? image : null;
  final colors = paletteSource == null ? null : uniqueColors(paletteSource, limit: 256);
  if (paletteSource != null && colors != null) {
    final palette = toPaletteImage(paletteSource, colors);
    if (samePixels(paletteSource, palette)) {
      candidates.add(_Candidate('PNG palette (lossless)', img.encodePng(palette, level: 9), lossy));
    }
  } else if (job.lossy && !image.hasPalette) {
    final quantized = img.quantize(image, numberOfColors: 256, method: img.QuantizeMethod.octree);
    candidates.add(_Candidate('PNG quantize to 256 colors', img.encodePng(quantized, level: 9), true));
  }
  if (_mayConvert(job)) {
    candidates.add(_Candidate('WebP lossless', img.encodeWebP(image, lossless: true), lossy));
    if (job.lossy) {
      candidates.add(_Candidate(
          'WebP quality ${job.quality}', img.encodeWebP(image, lossless: false, quality: job.quality), true));
    }
  }
  return _pick(job, bytes, candidates, actions);
}

OptimizeResult _optimizeJpeg(OptimizeJob job, Uint8List bytes) {
  final canConvert = _mayConvert(job);
  if (!job.lossy && job.maxDimension == null && !canConvert) {
    return _skip(job, bytes, _webpBlockedReason(job) ?? 'JPEG cannot be shrunk losslessly; use --lossy');
  }
  // package:image does not carry EXIF through a decode, so re-encoding would
  // drop the Orientation tag and show the photo rotated.
  final orientation = jpegOrientation(bytes);
  if (orientation != null && orientation != 1) {
    return _skip(job, bytes, 'JPEG has EXIF orientation $orientation; re-encoding would rotate it');
  }
  var image = img.decodeJpg(bytes);
  if (image == null) return _skip(job, bytes, 'not a valid JPEG');

  final actions = <String>[];
  final resized = _resizeIfNeeded(image, job.maxDimension);
  if (resized != null) {
    image = resized;
    actions.add('resize to ${image.width}x${image.height}');
  }
  final candidates = <_Candidate>[];
  if (job.lossy || resized != null) {
    candidates
        .add(_Candidate('JPEG quality ${job.quality}', img.encodeJpg(image, quality: job.quality), true));
  }
  if (canConvert) {
    candidates.add(_Candidate('WebP lossless', img.encodeWebP(image, lossless: true), resized != null));
    if (job.lossy) {
      candidates.add(_Candidate(
          'WebP quality ${job.quality}', img.encodeWebP(image, lossless: false, quality: job.quality), true));
    }
  }
  return _pick(job, bytes, candidates, actions);
}

/// A minifier returns the smaller text, or the reason it declined.
typedef TextMinifier = MinifyResult Function(String source);

/// Either minified text or the reason the file was left as it is.
class MinifyResult {
  const MinifyResult.text(this.text) : reason = null;
  const MinifyResult.declined(this.reason) : text = null;

  final String? text;
  final String? reason;
}

OptimizeResult _optimizeText(OptimizeJob job, Uint8List bytes, TextMinifier minify, String label) {
  final String text;
  try {
    // allowMalformed would turn every undecodable byte into U+FFFD and the
    // rewrite would make that permanent, so a latin-1 SVG is left alone.
    text = utf8.decode(bytes);
  } on FormatException {
    return _skip(job, bytes, 'not UTF-8 encoded; minifying would corrupt it');
  }
  final result = minify(text);
  final minified = result.text;
  if (minified == null) return _skip(job, bytes, result.reason ?? 'could not parse');
  final out = Uint8List.fromList(utf8.encode(minified));
  return _pick(job, bytes, [_Candidate(label, out, false)], const []);
}

class _Candidate {
  _Candidate(this.label, this.bytes, this.lossy);
  final String label;
  final Uint8List bytes;
  final bool lossy;
}

OptimizeResult _pick(OptimizeJob job, Uint8List original, List<_Candidate> candidates, List<String> actions) {
  if (candidates.isEmpty) return _skip(job, original, 'nothing applicable');
  final best = candidates.reduce((a, b) => b.bytes.length < a.bytes.length ? b : a);
  final saved = original.length - best.bytes.length;
  if (saved < minSavingBytes || saved * 100 < original.length * minSavingPercent) {
    return _skip(job, original, _webpBlockedReason(job) ?? 'already optimized');
  }
  final newPath = best.label.startsWith('WebP') ? p.posix.setExtension(job.relativePath, '.webp') : null;
  return OptimizeResult(
    path: job.relativePath,
    before: original.length,
    after: best.bytes.length,
    action: [...actions, best.label].join(' + '),
    bytes: best.bytes,
    newPath: newPath == job.relativePath ? null : newPath,
    lossy: best.lossy,
  );
}

img.Image? _resizeIfNeeded(img.Image image, int? maxDimension) {
  if (maxDimension == null || maxDimension <= 0) return null;
  final longest = math.max(image.width, image.height);
  if (longest <= maxDimension) return null;
  final scale = maxDimension / longest;
  return img.copyResize(
    image,
    width: math.max(1, (image.width * scale).round()),
    height: math.max(1, (image.height * scale).round()),
    interpolation: img.Interpolation.average,
  );
}

/// Distinct RGBA colors of an 8-bit image, or null once more than [limit]
/// are seen. Used to decide whether a palette PNG would be lossless.
List<int>? uniqueColors(img.Image image, {int limit = 256}) {
  final seen = <int>{};
  for (final pixel in image) {
    final key = _colorKey(pixel);
    if (seen.add(key) && seen.length > limit) return null;
  }
  return seen.toList();
}

int _colorKey(img.Pixel pixel) =>
    (pixel.r.toInt() << 24) | (pixel.g.toInt() << 16) | (pixel.b.toInt() << 8) | pixel.a.toInt();

/// Re-expresses [image] with an exact palette of [colors]; no pixel changes.
img.Image toPaletteImage(img.Image image, List<int> colors) {
  final palette = img.PaletteUint8(colors.length, 4);
  final index = <int, int>{};
  for (var i = 0; i < colors.length; i++) {
    final c = colors[i];
    palette.setRgba(i, (c >> 24) & 0xFF, (c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF);
    index[c] = i;
  }
  final out = img.Image(
      width: image.width, height: image.height, numChannels: 1, withPalette: true, palette: palette);
  for (final pixel in image) {
    out.setPixelIndex(pixel.x, pixel.y, index[_colorKey(pixel)]!);
  }
  return out;
}

/// Whether two images hold exactly the same colours — the check that lets a
/// candidate be labelled lossless.
bool samePixels(img.Image a, img.Image b) {
  if (a.width != b.width || a.height != b.height) return false;
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      if (_colorKey(a.getPixel(x, y)) != _colorKey(b.getPixel(x, y))) return false;
    }
  }
  return true;
}

/// Reads the EXIF Orientation tag straight out of a JPEG's APP1 segment.
/// Returns null when the file carries no orientation.
int? jpegOrientation(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  var offset = 2;
  while (offset + 4 <= bytes.length) {
    if (bytes[offset] != 0xFF) break;
    // A marker may be preceded by any number of 0xFF fill bytes; reading one of
    // those as the marker would abandon the scan and report "no orientation",
    // which is what would let a rotated photo through.
    var at = offset + 1;
    while (at < bytes.length && bytes[at] == 0xFF) {
      at++;
    }
    if (at + 2 >= bytes.length) break;
    final marker = bytes[at];
    offset = at - 1;
    if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      offset += 2;
      continue;
    }
    if (marker == 0xDA || marker == 0xD9) break; // start of scan / end of image
    final length = (bytes[offset + 2] << 8) | bytes[offset + 3];
    if (length < 2 || offset + 2 + length > bytes.length) break;
    if (marker == 0xE1 && length >= 14) {
      final header = bytes.sublist(offset + 4, offset + 10);
      if (String.fromCharCodes(header.take(4)) == 'Exif' && header[4] == 0 && header[5] == 0) {
        final value = _exifOrientation(bytes, offset + 10, offset + 2 + length);
        if (value != null) return value;
      }
    }
    offset += 2 + length;
  }
  return null;
}

int? _exifOrientation(Uint8List bytes, int tiffStart, int end) {
  if (tiffStart + 8 > end) return null;
  final littleEndian = bytes[tiffStart] == 0x49 && bytes[tiffStart + 1] == 0x49;
  final bigEndian = bytes[tiffStart] == 0x4D && bytes[tiffStart + 1] == 0x4D;
  if (!littleEndian && !bigEndian) return null;
  int u16(int at) => littleEndian ? bytes[at] | (bytes[at + 1] << 8) : (bytes[at] << 8) | bytes[at + 1];
  int u32(int at) => littleEndian
      ? bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16) | (bytes[at + 3] << 24)
      : (bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3];

  final ifdOffset = u32(tiffStart + 4);
  final ifd = tiffStart + ifdOffset;
  if (ifd + 2 > end) return null;
  final count = u16(ifd);
  for (var i = 0; i < count; i++) {
    final entry = ifd + 2 + i * 12;
    if (entry + 12 > end) break;
    if (u16(entry) == 0x0112) {
      final value = u16(entry + 8);
      return value >= 1 && value <= 8 ? value : null;
    }
  }
  return null;
}

final RegExp _xmlComment = RegExp(r'<!--[\s\S]*?-->');
final RegExp _svgMetadata = RegExp(r'<metadata\b[\s\S]*?</metadata>', caseSensitive: false);
// A DOCTYPE may carry an internal subset in brackets, as Illustrator exports
// do; stopping at the first `>` would leave the entity declarations behind.
final RegExp _doctype = RegExp(r'<!DOCTYPE[^\[>]*(\[[\s\S]*?\])?\s*>', caseSensitive: false);
final RegExp _betweenTags = RegExp(r'>\s*\n\s*<');
final RegExp _svgTextElement =
    RegExp(r'<(text|tspan|textPath|title|desc|style)\b[\s\S]*?</\1>', caseSensitive: false);

/// Strips comments, metadata, the DOCTYPE and indentation between tags.
/// Rendering is unaffected: whitespace inside text elements is left alone,
/// because SVG renders it, and files that use XML entities are not touched.
MinifyResult minifySvg(String source) {
  if (!source.contains('<svg')) return const MinifyResult.declined('not an SVG file');
  // `&name;` references need their DOCTYPE entity declarations to stay.
  if (RegExp(r'&(?!amp;|lt;|gt;|quot;|apos;|#)\w+;').hasMatch(source)) {
    return const MinifyResult.declined('uses XML entities; left as it is');
  }
  if (source.contains('xml:space="preserve"')) {
    return const MinifyResult.declined('xml:space="preserve"; left as it is');
  }

  var out = source.replaceAll(_xmlComment, '').replaceAll(_svgMetadata, '').replaceAll(_doctype, '');
  // Protect text content from whitespace collapsing.
  final protected = <String>[];
  out = out.replaceAllMapped(_svgTextElement, (m) {
    protected.add(m.group(0)!);
    return '\u0000${protected.length - 1}\u0000';
  });
  out = out.replaceAll(_betweenTags, '><').trim();
  for (var i = 0; i < protected.length; i++) {
    out = out.replaceFirst('\u0000$i\u0000', protected[i]);
  }
  return MinifyResult.text(out);
}

/// Re-serializes JSON without whitespace.
MinifyResult minifyJson(String source) {
  try {
    return MinifyResult.text(jsonEncode(jsonDecode(source)));
  } on FormatException {
    return const MinifyResult.declined('not valid JSON; left as it is');
  }
}

/// Result of writing optimizations to disk.
class ApplySummary {
  ApplySummary({required this.filesChanged, required this.bytesSaved, required this.renamed});
  final int filesChanged;
  final int bytesSaved;

  /// Old project-relative path to new path for converted files.
  final Map<String, String> renamed;
}

/// Writes every result with a gain. When [backup] is given, each original is
/// copied into it first and converted files are recorded as created.
ApplySummary applyOptimizations(String projectRoot, Iterable<OptimizeResult> results, {Backup? backup}) {
  final gains = results.where((r) => r.hasGain).toList();
  var saved = 0;
  final renamed = <String, String>{};
  final written = <String>{};
  for (final r in gains) {
    final original = File(p.join(projectRoot, p.joinAll(p.posix.split(r.path))));
    final target = r.newPath;
    if (target != null) {
      final targetFile = File(p.join(projectRoot, p.joinAll(p.posix.split(target))));
      // Planning rejects taken targets; this is the last line of defence
      // against overwriting a file we cannot restore.
      if (targetFile.existsSync() || written.contains(target)) continue;
      backup?.save(r.path);
      targetFile.writeAsBytesSync(r.bytes!);
      backup?.markCreated(target);
      original.deleteSync();
      renamed[r.path] = target;
      written.add(target);
    } else {
      backup?.save(r.path);
      original.writeAsBytesSync(r.bytes!);
      written.add(r.path);
    }
    saved += r.saved;
  }
  return ApplySummary(filesChanged: written.length, bytesSaved: saved, renamed: renamed);
}
