import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'pubspec.dart';

/// Shape of the generated Dart code.
enum CodeStyle {
  /// `Assets.imagesLogo` — one class, `static const String` per asset. Default.
  flat,

  /// `Assets.images.logo` — one class per folder, FlutterGen-like dotted access.
  nested,

  /// v1 names: `Assets.iconsHomeSVG`. For projects migrating from 1.x only.
  legacy;

  static CodeStyle parse(Object? value, {CodeStyle fallback = CodeStyle.flat}) {
    final s = value?.toString().toLowerCase();
    return CodeStyle.values.firstWhere((e) => e.name == s, orElse: () => fallback);
  }
}

/// A problem with the user's configuration, reported as one line.
class ConfigException implements Exception {
  ConfigException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Settings for `asset_helper optimize`.
class OptimizeConfig {
  const OptimizeConfig({
    this.lossy = false,
    this.webp = false,
    this.quality = 85,
    this.maxDimension,
    this.backup = true,
  });

  /// Allow lossy steps (palette quantization, JPEG re-encode, lossy WebP).
  final bool lossy;

  /// Convert PNG and JPEG files to WebP (and rewrite references).
  final bool webp;

  /// JPEG / lossy WebP quality, 1-100.
  final int quality;

  /// Downscale images whose longest side exceeds this many pixels. Off when null.
  final int? maxDimension;

  /// Copy originals to `.dart_tool/asset_helper/backup/` before overwriting.
  final bool backup;

  OptimizeConfig copyWith({
    bool? lossy,
    bool? webp,
    int? quality,
    int? maxDimension,
    bool? backup,
  }) =>
      OptimizeConfig(
        lossy: lossy ?? this.lossy,
        webp: webp ?? this.webp,
        quality: (quality ?? this.quality).clamp(1, 100),
        maxDimension: _sanitizeDimension(maxDimension) ?? this.maxDimension,
        backup: backup ?? this.backup,
      );

  /// A limit of zero or less is nonsense (it would shrink every image to one
  /// pixel), so it means "off".
  static int? _sanitizeDimension(int? value) => value == null || value <= 0 ? null : value;
}

/// Resolved configuration. Every key is optional; defaults work for a standard
/// Flutter project with an `assets/` folder.
///
/// Precedence (highest first): command-line flags, `asset_helper.yaml`,
/// the `asset_helper:` section of `pubspec.yaml`, built-in defaults.
class AssetHelperConfig {
  const AssetHelperConfig({
    this.output = defaultOutput,
    this.className = 'Assets',
    this.style = CodeStyle.flat,
    this.sources,
    this.include = const [],
    this.exclude = const [],
    this.comments = true,
    this.registerInPubspec = true,
    this.fonts = true,
    this.keep = const [],
    this.tests = false,
    this.package = false,
    this.preview = false,
    this.optimize = const OptimizeConfig(),
    this.warnings = const [],
  });

  static const defaultOutput = 'lib/gen/assets.gen.dart';

  /// Project-relative path of the generated Dart file.
  final String output;

  /// Name of the generated root class.
  final String className;

  final CodeStyle style;

  /// Folders (or files) to scan, project-relative and without a trailing slash.
  /// When null the tool scans `assets/` plus every entry declared under
  /// `flutter: assets:`.
  final List<String>? sources;

  /// Glob patterns; when non-empty only matching files are assets.
  final List<String> include;

  /// Glob patterns of files to ignore (e.g. `**/*.psd`, `assets/raw/**`).
  final List<String> exclude;

  /// Emit doc comments with path, size and image dimensions.
  final bool comments;

  /// Add missing asset folders to `pubspec.yaml` automatically.
  final bool registerInPubspec;

  /// Generate a `FontFamily` class from `flutter: fonts:`.
  final bool fonts;

  /// Glob patterns of assets that `clean` must never report as unused, e.g.
  /// files whose path is built at runtime (`assets/avatars/*.png`).
  final List<String> keep;

  /// Also write `test/assets_test.dart`, which fails when an asset file goes missing.
  final bool tests;

  /// Package-author mode: emit `packages/<name>/...` paths so other packages
  /// can load the assets.
  final bool package;

  /// Emit `/// ![](file:///…)` doc comments so IDE hover shows the image.
  /// Off by default because the absolute path differs per machine.
  final bool preview;

  final OptimizeConfig optimize;

  /// Notices produced while loading (deprecated keys, unknown keys).
  final List<String> warnings;

  /// Loads configuration for the project at [projectRoot].
  ///
  /// [overrides] are command-line values in config-key form (`output`,
  /// `class_name`, `style`, ...). A pre-parsed [pubspec] avoids reading twice.
  static AssetHelperConfig load(
    String projectRoot, {
    Pubspec? pubspec,
    Map<String, Object?> overrides = const {},
  }) {
    final layers = <Map<String, Object?>>[];
    final warnings = <String>[];

    final fromPubspec = (pubspec ?? _tryLoadPubspec(projectRoot))?.assetHelperSection;
    if (fromPubspec != null) layers.add(fromPubspec);

    final yamlFile = File(p.join(projectRoot, 'asset_helper.yaml'));
    if (yamlFile.existsSync()) {
      final Object? doc;
      try {
        doc = loadYaml(yamlFile.readAsStringSync(), sourceUrl: yamlFile.uri);
      } on YamlException catch (e) {
        final where =
            e.span == null ? '' : ' at line ${e.span!.start.line + 1}, column ${e.span!.start.column + 1}';
        throw ConfigException('asset_helper.yaml is not valid YAML$where: ${e.message}');
      }
      if (doc is YamlMap) {
        layers.add({for (final e in doc.entries) e.key.toString(): _plain(e.value)});
      } else if (doc != null) {
        warnings.add('asset_helper.yaml is not a YAML map and was ignored.');
      }
    }
    layers.add(overrides);
    return fromLayers(layers, warnings: warnings);
  }

  /// Merges [layers] (lowest precedence first) into a config.
  static AssetHelperConfig fromLayers(
    List<Map<String, Object?>> layers, {
    List<String> warnings = const [],
  }) {
    final merged = <String, Object?>{};
    final notes = [...warnings];
    for (final layer in layers) {
      for (final entry in layer.entries) {
        if (entry.value == null) continue;
        final mapped = _mapLegacyKey(entry.key, entry.value, notes);
        if (mapped == null) continue;
        final existing = merged[mapped.key];
        final value = mapped.value;
        // Sub-maps (`optimize:`) merge key by key, like the top level.
        merged[mapped.key] =
            existing is Map && value is Map ? {..._stringKeyed(existing), ..._stringKeyed(value)} : value;
      }
    }
    for (final key in merged.keys) {
      if (!_knownKeys.contains(key)) notes.add('Unknown asset_helper option "$key" was ignored.');
    }

    final optimizeRaw = merged['optimize'];
    final opt = optimizeRaw is Map ? _stringKeyed(optimizeRaw) : const <String, Object?>{};

    return AssetHelperConfig(
      output: _string(merged['output']) ?? defaultOutput,
      className: _string(merged['class_name']) ?? 'Assets',
      style: CodeStyle.parse(merged['style']),
      sources: _sources(merged['sources'], notes),
      include: (_stringList(merged['include']) ?? const []).map(normalizeGlob).toList(),
      exclude: (_stringList(merged['exclude']) ?? const []).map(normalizeGlob).toList(),
      comments: _bool(merged['comments']) ?? true,
      registerInPubspec: _bool(merged['pubspec']) ?? true,
      fonts: _bool(merged['fonts']) ?? true,
      keep: (_stringList(merged['keep']) ?? const []).map(normalizeGlob).toList(),
      tests: _bool(merged['tests']) ?? false,
      package: _bool(merged['package']) ?? false,
      preview: _bool(merged['preview']) ?? false,
      optimize: OptimizeConfig(
        lossy: _bool(opt['lossy']) ?? false,
        webp: _bool(opt['webp']) ?? false,
        quality: (_int(opt['quality']) ?? 85).clamp(1, 100),
        maxDimension: OptimizeConfig._sanitizeDimension(_int(opt['max_dimension'])),
        backup: _bool(opt['backup']) ?? true,
      ),
      warnings: notes,
    );
  }

  /// The commented YAML block `asset_helper init` writes. Comments are why this
  /// is text and not a map: yaml_edit cannot emit them.
  static String defaultsAsYamlBlock() => '''
# asset_helper configuration — every key is optional, these are the defaults.
# Docs: https://pub.dev/packages/asset_helper
asset_helper:
  output: $defaultOutput   # the generated file
  class_name: Assets                # the generated class
  style: flat                       # flat: Assets.imagesLogo · nested: Assets.images.logo
  pubspec: true                     # add missing asset folders to flutter: assets:
  comments: true                    # doc comments with path, size and dimensions
  fonts: true                       # generate FontFamily from flutter: fonts:
  tests: false                      # also write test/assets_test.dart
  package: false                    # package authors: emit packages/<name>/... paths
  preview: false                    # ![](file:///…) hover previews (machine-specific paths)
  # sources: [assets]               # folders to scan; default: assets/ plus what pubspec declares
  # exclude: ["**/*.psd"]           # files that are not assets
  # keep: [assets/translations]     # never reported as unused by `clean`
  # optimize:
  #   lossy: false                  # allow quality loss
  #   webp: false                   # convert PNG/JPEG to WebP
  #   quality: 85                   # JPEG / lossy WebP quality
  #   max_dimension: 2048           # downscale images larger than this
  #   backup: true                  # keep originals in .dart_tool/asset_helper/backup/
''';

  static const _knownKeys = {
    'output',
    'class_name',
    'style',
    'sources',
    'include',
    'exclude',
    'keep',
    'comments',
    'pubspec',
    'fonts',
    'tests',
    'package',
    'preview',
    'optimize',
  };

  /// Translates v1 keys to their v2 equivalents, recording a notice.
  static MapEntry<String, Object?>? _mapLegacyKey(String key, Object? value, List<String> notes) {
    switch (key) {
      case 'output_dir':
        notes.add(
            '"output_dir" is deprecated; use "output: ${p.posix.join(value.toString(), 'assets.dart')}".');
        return MapEntry('output', p.posix.join(value.toString(), 'assets.dart'));
      case 'asset_class_name':
        notes.add('"asset_class_name" is deprecated; use "class_name".');
        return MapEntry('class_name', value);
      case 'include_comments':
        notes.add('"include_comments" is deprecated; use "comments".');
        return MapEntry('comments', value);
      case 'use_new_naming_convention':
        // The replacement has to preserve the names the project already uses:
        // v1's `true` produced the flat FolderFileEXT names, which is `legacy`.
        final style = value == false ? 'nested' : 'legacy';
        notes.add('"use_new_naming_convention" is deprecated; use "style: $style" '
            '(or "style: flat" to switch to the shorter v2 names).');
        return MapEntry('style', style);
      case 'asset_dirs':
        notes.add('"asset_dirs" is deprecated; use "sources".');
        return MapEntry('sources', value);
      case 'include_extensions':
        notes.add('"include_extensions" is deprecated; use "include" with glob patterns.');
        return MapEntry('include', value);
      case 'exclude_extensions':
        notes.add('"exclude_extensions" is deprecated; use "exclude" with glob patterns.');
        return MapEntry('exclude', value);
      default:
        return MapEntry(key, value);
    }
  }

  static Pubspec? _tryLoadPubspec(String root) {
    try {
      return Pubspec.load(root);
    } on PubspecNotFound {
      return null;
    } on YamlException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Configured sources, canonical and inside the project. A path that climbs
  /// out would put generated keys, and backup copies, outside the project.
  static List<String>? _sources(Object? value, List<String> notes) {
    final raw = _stringList(value);
    if (raw == null) return null;
    final result = <String>[];
    for (final entry in raw) {
      final source = normalizeSource(entry);
      if (source.isEmpty) continue;
      if (source.startsWith('..') || p.posix.isAbsolute(source) || p.isAbsolute(entry)) {
        notes.add('The source "$entry" is outside the project and was ignored; '
            'asset folders have to be inside the folder that holds pubspec.yaml.');
        continue;
      }
      result.add(source);
    }
    return result;
  }

  static Map<String, Object?> _stringKeyed(Map<Object?, Object?> map) =>
      {for (final e in map.entries) e.key.toString(): e.value};

  static Object? _plain(Object? v) => switch (v) {
        YamlMap m => {for (final e in m.entries) e.key.toString(): _plain(e.value)},
        YamlList l => l.map(_plain).toList(),
        _ => v,
      };

  static String? _string(Object? v) => v is String && v.isNotEmpty ? v : null;
  static bool? _bool(Object? v) => v is bool ? v : (v is String ? v == 'true' : null);
  static int? _int(Object? v) => v is int ? v : (v is String ? int.tryParse(v) : null);
  static List<String>? _stringList(Object? v) {
    if (v is String) return [v];
    if (v is List) return v.map((e) => e.toString()).toList();
    return null;
  }
}

/// Canonical form of a configured source folder: forward slashes, no `./`,
/// no trailing slash, so every consumer compares the same string.
String normalizeSource(String source) {
  final cleaned = p.posix.normalize(source.trim().replaceAll(r'\', '/'));
  final stripped = cleaned.endsWith('/') ? cleaned.substring(0, cleaned.length - 1) : cleaned;
  return stripped == '.' ? '' : stripped;
}

/// Accepts the shorthand people actually type and turns it into a glob that
/// matches at any depth:
///
/// * `png` or `.png` -> `**.png` plus `**/png/**`, because a bare word can name
///   an extension or a folder and the user should not have to know which.
/// * `*.psd` -> `**/*.psd` (a pattern without a slash would otherwise match
///   only files in the project root).
/// * `assets/raw` -> `assets/raw/**`, `assets/raw/` -> `assets/raw/**`.
/// * anything already containing a slash and a magic character is left alone.
String normalizeGlob(String pattern) {
  var s = pattern.trim().replaceAll(r'\', '/');
  if (s.isEmpty) return s;
  if (s.startsWith('./')) s = s.substring(2);
  final hasMagic = s.contains('*') || s.contains('?') || s.contains('{') || s.contains('[');
  if (hasMagic) return s.contains('/') ? s : '**/$s';
  if (RegExp(r'^\.[A-Za-z0-9]+$').hasMatch(s)) return '**$s';
  if (!s.contains('/')) return '{**.$s,**/$s/**}';
  if (s.endsWith('/')) return '$s**';
  if (!p.posix.basename(s).contains('.')) return '$s/**';
  return s;
}
