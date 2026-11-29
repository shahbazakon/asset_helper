import 'dart:io';

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import 'asset.dart';
import 'image_info.dart';
import 'pubspec.dart';

/// Resolution-variant folder names Flutter recognises: `2.0x`, `3x`, `1.5x`.
/// Same expression the Flutter tool uses.
final RegExp variantDirectory = RegExp(r'^(\d+(\.\d*)?)x$');

/// Folder names that look like a resolution variant but are not one, so Flutter
/// bundles their contents as ordinary assets: `@2x`, `2x_hd`, `hdpi`, `x2`.
final RegExp variantLookalikeDirectory =
    RegExp(r'^@?\d+(\.\d+)?[xX]([_-].*)?$|^x\d+$|^(?:l|m|h|xh|xxh|xxxh)dpi$', caseSensitive: false);

/// Files the operating system or an editor left behind. Flutter would bundle
/// them into the app, and deleting them is safe.
bool isJunkFile(String fileName) {
  const names = {'.DS_Store', 'Thumbs.db', 'desktop.ini', '.Spotlight-V100', '.Trashes', '.AppleDouble'};
  return names.contains(fileName) ||
      fileName.startsWith('._') ||
      fileName.endsWith('~') ||
      fileName.endsWith('.tmp');
}

/// Files that exist only to keep an empty folder in version control. They are
/// not assets, but they are the user's and must never be deleted.
bool isPlaceholderFile(String fileName) =>
    const {'.gitkeep', '.keep', '.gitignore', '.nomedia'}.contains(fileName);

/// Everything a scan discovered.
class ScanResult {
  ScanResult({
    required this.assets,
    required this.directories,
    required this.junkFiles,
    required this.orphanVariants,
    required this.excluded,
    required this.missingSources,
    this.unusedExcludes = const [],
    this.skippedLinks = const [],
  });

  /// Asset files, sorted by path. Variant files are folded into their base asset.
  final List<Asset> assets;

  /// Every folder that directly contains at least one asset (trailing `/`),
  /// i.e. exactly what `flutter: assets:` must list. Variant folders excluded.
  final List<String> directories;

  /// `.DS_Store` and friends found inside scanned folders.
  final List<String> junkFiles;

  /// Files in a `2.0x`-style folder with no 1x base file next to the folder.
  final List<String> orphanVariants;

  /// Files skipped because of include/exclude patterns.
  final List<String> excluded;

  /// Configured or declared sources that do not exist on disk.
  final List<String> missingSources;

  /// `exclude:` patterns that matched nothing, usually a typo.
  final List<String> unusedExcludes;

  /// Symbolic links that could not be followed (a loop, or a broken link).
  final List<String> skippedLinks;

  int get totalBytes => assets.fold(0, (sum, a) => sum + a.size);

  Map<AssetType, List<Asset>> get byType {
    final map = <AssetType, List<Asset>>{};
    for (final a in assets) {
      map.putIfAbsent(a.type, () => []).add(a);
    }
    return map;
  }
}

/// Walks the project's asset folders.
class AssetScanner {
  AssetScanner({
    required this.projectRoot,
    required this.sources,
    this.include = const [],
    this.exclude = const [],
    this.declared = const {},
    this.readImageMetadata = false,
  })  : _include = include.map((g) => Glob(g, context: p.posix, caseSensitive: false)).toList(),
        _exclude = exclude.map((g) => Glob(g, context: p.posix, caseSensitive: false)).toList();

  final String projectRoot;

  /// Project-relative folders or files to scan.
  final List<String> sources;
  final List<String> include;
  final List<String> exclude;

  /// Paths declared in `pubspec.yaml` (no trailing slash). A hidden file or
  /// folder the user declared on purpose, such as `.env`, is scanned.
  final Set<String> declared;

  /// Read width/height of images (costs one file read per image).
  final bool readImageMetadata;

  final List<Glob> _include;
  final List<Glob> _exclude;
  final Set<String> _matchedExcludes = {};
  final List<String> _skippedLinks = [];

  /// Decides what to scan when the user configured nothing: the `assets/`
  /// folder if it exists, plus every folder or file declared in `pubspec.yaml`.
  static List<String> defaultSources(String projectRoot, Pubspec? pubspec) {
    final sources = <String>{};
    if (Directory(p.join(projectRoot, 'assets')).existsSync()) sources.add('assets');
    for (final entry in pubspec?.assets ?? const <AssetEntry>[]) {
      final path = entry.normalized;
      if (path.isEmpty || path.startsWith('..') || p.posix.isAbsolute(path)) continue;
      sources.add(path);
    }
    // Drop any source that another source already covers recursively.
    final result = sources.where((s) => !sources.any((o) => o != s && s.startsWith('$o/'))).toList()..sort();
    return result;
  }

  ScanResult scan() {
    final assets = <String, Asset>{};
    final variants = <String, Set<String>>{}; // base path -> variant paths
    final junk = <String>{};
    final orphans = <String>{};
    final excluded = <String>{};
    final missing = <String>[];

    for (final source in sources) {
      final abs = _absolute(source);
      final type = FileSystemEntity.typeSync(abs); // follows links
      if (type == FileSystemEntityType.directory) {
        _walk(Directory(abs), assets, variants, junk, excluded, const {});
      } else if (type == FileSystemEntityType.file) {
        _addFile(File(abs), assets, variants, junk, excluded, inVariantDir: false);
      } else {
        missing.add(source);
      }
    }

    // Attach variants to their base asset.
    for (final entry in variants.entries) {
      final base = assets[entry.key];
      if (base == null) {
        orphans.addAll(entry.value);
      } else {
        assets[entry.key] = base.copyWith(variants: entry.value.toList()..sort());
      }
    }

    var list = assets.values.toList()..sort((a, b) => a.path.compareTo(b.path));
    if (readImageMetadata) {
      list = list.map((a) {
        if (a.type != AssetType.image && a.type != AssetType.svg) return a;
        final dims = readImageDimensions(a.absolutePath);
        return dims == null ? a : a.copyWith(width: dims.width, height: dims.height);
      }).toList();
    }

    final dirs = {for (final a in list) '${a.directory}/'}.toList()..sort();
    return ScanResult(
      assets: list,
      directories: dirs,
      junkFiles: junk.toList()..sort(),
      orphanVariants: orphans.toList()..sort(),
      excluded: excluded.toList()..sort(),
      missingSources: missing,
      unusedExcludes: exclude.where((g) => !_matchedExcludes.contains(g)).toList(),
      skippedLinks: _skippedLinks..sort(),
    );
  }

  void _walk(
    Directory dir,
    Map<String, Asset> assets,
    Map<String, Set<String>> variants,
    Set<String> junk,
    Set<String> excluded,
    Set<String> ancestors,
  ) {
    // Only an ancestor repeating itself is a loop. A scan-wide "visited" set
    // would also drop the second of two declared paths that reach the same real
    // folder, which Flutter bundles twice.
    final canonical = _canonical(dir.path);
    if (ancestors.contains(canonical)) return;
    final branch = {...ancestors, canonical};

    final isVariant = variantDirectory.hasMatch(p.basename(dir.path));
    for (final entity in dir.listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      final type = entity is Link ? _linkTarget(entity) : FileSystemEntity.typeSync(entity.path);
      if (type == FileSystemEntityType.directory) {
        // Hidden folders (.git, .dart_tool) are skipped unless the user declared
        // this one on purpose.
        if (name.startsWith('.') && !declared.contains(_relative(entity.path))) continue;
        if (isVariant) continue; // Flutter ignores folders inside variant folders
        _walk(Directory(entity.path), assets, variants, junk, excluded, branch);
      } else if (type == FileSystemEntityType.file) {
        _addFile(File(entity.path), assets, variants, junk, excluded, inVariantDir: isVariant);
      }
    }
  }

  FileSystemEntityType _linkTarget(Link link) {
    try {
      final type = FileSystemEntity.typeSync(link.path); // follows the link
      if (type == FileSystemEntityType.notFound) _skippedLinks.add(_relative(link.path));
      return type;
    } on FileSystemException {
      _skippedLinks.add(_relative(link.path));
      return FileSystemEntityType.notFound;
    }
  }

  void _addFile(
    File file,
    Map<String, Asset> assets,
    Map<String, Set<String>> variants,
    Set<String> junk,
    Set<String> excluded, {
    required bool inVariantDir,
  }) {
    final rel = _relative(file.path);
    final name = p.basename(file.path);
    final matches = _matches(rel);
    // A file the user declared explicitly is an asset, whatever it is called.
    if (!declared.contains(rel)) {
      if (isJunkFile(name)) {
        // An exclude written for this file has done its job; calling it a
        // pattern that matches nothing would send the user to delete the line.
        if (matches) junk.add(rel);
        return;
      }
      if (isPlaceholderFile(name)) return;
    }
    if (!matches) {
      excluded.add(rel);
      return;
    }
    if (inVariantDir) {
      // assets/images/2.0x/logo.png -> base assets/images/logo.png
      final parent = p.posix.dirname(p.posix.dirname(rel));
      final base = p.posix.join(parent, name);
      variants.putIfAbsent(base, () => {}).add(rel);
      return;
    }
    final size = file.existsSync() ? file.lengthSync() : 0;
    assets[rel] = Asset(path: rel, absolutePath: file.path, size: size);
  }

  bool _matches(String relativePath) {
    if (_include.isNotEmpty && !_include.any((g) => g.matches(relativePath))) return false;
    // Credit every pattern that matches, not just the first: each one is doing
    // its job even when another already excluded the file.
    var excluded = false;
    for (var i = 0; i < _exclude.length; i++) {
      if (_exclude[i].matches(relativePath)) {
        _matchedExcludes.add(exclude[i]);
        excluded = true;
      }
    }
    return !excluded;
  }

  String _absolute(String relative) => p.join(projectRoot, p.joinAll(p.posix.split(relative)));

  String _relative(String absolute) => p.posix.joinAll(p.split(p.relative(absolute, from: projectRoot)));

  String _canonical(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return path;
    }
  }
}

/// Folders that hold assets but are not covered by `flutter: assets:` — the
/// ones Flutter will not bundle. A folder whose every file is declared
/// individually does not count, and neither does one declared without its
/// trailing slash (that is reported as the trailing-slash mistake instead).
List<String> undeclaredDirectories(
  List<AssetEntry> declared,
  ScanResult scan, {
  bool countSlashLessAsDeclared = false,
}) {
  final dirs = {for (final e in declared.where((e) => e.isDirectory)) e.normalized};
  final slashLess = {for (final e in declared.where((e) => !e.isDirectory)) e.normalized};
  final files = declared.where((e) => !e.isDirectory).map((e) => e.path).toSet();
  return scan.directories.where((d) {
    final key = AssetEntry(d).normalized;
    if (dirs.contains(key)) return false;
    if (countSlashLessAsDeclared && slashLess.contains(key)) return false;
    final inDir = scan.assets.where((a) => '${a.directory}/' == d);
    return !inDir.every((a) => files.contains(a.path));
  }).toList();
}
