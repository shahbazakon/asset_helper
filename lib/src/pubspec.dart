import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// One entry under `flutter: assets:` in `pubspec.yaml`.
///
/// Both the plain form (`- assets/images/`) and the map form
/// (`- path: assets/images/ \n flavors: [...] \n transformers: [...]`) are
/// supported.
class AssetEntry {
  const AssetEntry(
    this.path, {
    this.flavors = const [],
    this.platforms = const [],
    this.hasTransformers = false,
  });

  /// Path exactly as written, e.g. `assets/images/` or `assets/logo.png`.
  final String path;
  final List<String> flavors;
  final List<String> platforms;
  final bool hasTransformers;

  /// Flutter treats a trailing slash as "every file directly in this folder".
  bool get isDirectory => path.endsWith('/');

  /// [path] without the trailing slash, with `./` and `//` collapsed, so two
  /// spellings of the same folder compare equal.
  String get normalized {
    final withoutSlash = isDirectory ? path.substring(0, path.length - 1) : path;
    final clean = p.posix.normalize(withoutSlash);
    return clean == '.' ? '' : clean;
  }

  @override
  String toString() => path;
}

/// One font family declared under `flutter: fonts:`.
class FontEntry {
  const FontEntry(this.family, this.files);

  final String family;

  /// Asset paths of the font files, e.g. `assets/fonts/Roboto-Regular.ttf`.
  final List<String> files;
}

/// The result of an edit to `flutter: assets:`.
class PubspecEdit {
  const PubspecEdit(this.source, {this.added = const [], this.slashFixed = const []});

  /// The new file contents. Equal to the old one when nothing changed.
  final String source;

  /// Entries that were appended.
  final List<String> added;

  /// Entries that existed without their trailing slash and were repaired,
  /// as the new (slashed) path.
  final List<String> slashFixed;

  bool get isEmpty => added.isEmpty && slashFixed.isEmpty;
}

/// A parsed `pubspec.yaml` with the pieces asset tooling needs, plus
/// comment-preserving edits through `yaml_edit`.
class Pubspec {
  Pubspec._(this.source, this.yaml, this.filePath);

  /// Parses [source]. Throws a [YamlException] (with line and column) when the
  /// file is not valid YAML, or a [FormatException] when its root is not a map
  /// (an empty file, a comment-only file, or a list).
  factory Pubspec.parse(String source, {String? filePath}) {
    final doc = loadYaml(source, sourceUrl: filePath == null ? null : Uri.file(filePath));
    if (doc is! YamlMap) {
      final what = source.trim().isEmpty ? 'is empty' : 'does not contain a YAML map';
      throw FormatException('${filePath == null ? 'pubspec.yaml' : p.basename(filePath)} $what', source);
    }
    return Pubspec._(source, doc, filePath);
  }

  /// Reads `<projectRoot>/pubspec.yaml`.
  factory Pubspec.load(String projectRoot) {
    final file = File(p.join(projectRoot, 'pubspec.yaml'));
    if (!file.existsSync()) {
      throw PubspecNotFound(file.path);
    }
    return Pubspec.parse(file.readAsStringSync(), filePath: file.path);
  }

  final String source;
  final YamlMap yaml;
  final String? filePath;

  String? get name => yaml['name'] is String ? yaml['name'] as String : null;

  YamlMap? get _flutter => yaml['flutter'] is YamlMap ? yaml['flutter'] as YamlMap : null;

  YamlList? get _assetList => _flutter?['assets'] is YamlList ? _flutter!['assets'] as YamlList : null;

  /// True when the project depends on Flutter (so generated code may import it).
  bool get isFlutterProject => dependsOn('flutter') || _flutter != null;

  /// Names of all regular and dev dependencies.
  Set<String> get allDependencies {
    final names = <String>{};
    for (final key in ['dependencies', 'dev_dependencies']) {
      final section = yaml[key];
      if (section is YamlMap) names.addAll(section.keys.map((k) => k.toString()));
    }
    return names;
  }

  bool dependsOn(String package) => allDependencies.contains(package);

  /// `flutter: assets:` entries in declaration order.
  List<AssetEntry> get assets {
    final raw = _assetList;
    if (raw == null) return const [];
    final result = <AssetEntry>[];
    for (final item in raw) {
      if (item is String) {
        result.add(AssetEntry(item));
      } else if (item is YamlMap && item['path'] is String) {
        result.add(AssetEntry(
          item['path'] as String,
          flavors: _stringList(item['flavors']),
          platforms: _stringList(item['platforms']),
          hasTransformers: item['transformers'] is YamlList && (item['transformers'] as YamlList).isNotEmpty,
        ));
      }
    }
    return result;
  }

  /// Whether the `flutter: assets:` key exists at all (even if empty).
  bool get hasAssetsKey => _flutter?.containsKey('assets') ?? false;

  /// `flutter: fonts:` families with their asset files.
  List<FontEntry> get fonts {
    final raw = _flutter?['fonts'];
    if (raw is! YamlList) return const [];
    final result = <FontEntry>[];
    for (final item in raw) {
      if (item is! YamlMap) continue;
      final family = item['family'];
      if (family is! String) continue;
      final files = <String>[];
      final fontFiles = item['fonts'];
      if (fontFiles is YamlList) {
        for (final f in fontFiles) {
          if (f is YamlMap && f['asset'] is String) files.add(f['asset'] as String);
        }
      }
      result.add(FontEntry(family, files));
    }
    return result;
  }

  /// The `asset_helper:` configuration section, if present.
  Map<String, Object?>? get assetHelperSection {
    final raw = yaml['asset_helper'];
    if (raw is! YamlMap) return null;
    return _toPlainMap(raw);
  }

  /// Every string value anywhere in the pubspec that looks like an asset path.
  ///
  /// Used to treat assets referenced by other tools (flutter_launcher_icons,
  /// flutter_native_splash, fonts) as "used".
  Set<String> get referencedPaths {
    final found = <String>{};
    void visit(Object? node) {
      if (node is String) {
        if (node.contains('/') || node.contains('.')) found.add(node);
      } else if (node is YamlMap) {
        node.values.forEach(visit);
      } else if (node is YamlList) {
        node.forEach(visit);
      }
    }

    visit(yaml);
    return found;
  }

  /// Index of the `flutter: assets:` entry whose path is [path], or -1.
  int indexOfEntry(String path) {
    final list = _assetList;
    if (list == null) return -1;
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      final value = item is String ? item : (item is YamlMap ? item['path'] : null);
      if (value == path) return i;
    }
    return -1;
  }

  /// Declares [directories] (each a folder path, with or without the trailing
  /// slash) under `flutter: assets:`, keeping comments, ordering and map-form
  /// entries.
  ///
  /// A folder already declared is left alone. A folder declared *without* its
  /// trailing slash is repaired in place, because Flutter reads such an entry
  /// as a file and fails with "No file or variants found".
  PubspecEdit withAssetDirectories(Iterable<String> directories) {
    final wanted = directories.map((d) => d.endsWith('/') ? d : '$d/').toSet().toList()..sort();
    final declared = {for (final a in assets.where((a) => a.isDirectory)) a.normalized};
    final toAdd = <String>[];
    final toFix = <String, int>{}; // new path -> index of the slash-less entry

    for (final dir in wanted) {
      final key = AssetEntry(dir).normalized;
      if (declared.contains(key)) continue;
      final plainIndex = indexOfEntry(key);
      if (plainIndex >= 0) {
        toFix[dir] = plainIndex;
      } else {
        toAdd.add(dir);
      }
    }
    if (toAdd.isEmpty && toFix.isEmpty) return PubspecEdit(source);

    final editor = YamlEditor(source);
    for (final entry in toFix.entries) {
      // A map-form entry keeps its flavors/platforms/transformers: only the
      // `path` value changes. Replacing the whole item would drop them.
      _setEntryPath(editor, entry.value, entry.key);
    }
    var newSource = editor.toString();
    if (toAdd.isNotEmpty) {
      newSource = Pubspec.parse(newSource, filePath: filePath)._appendEntries(toAdd);
    }
    return PubspecEdit(newSource, added: toAdd, slashFixed: toFix.keys.toList());
  }

  /// Declares individual [files] (no trailing slash) under `flutter: assets:`.
  String withAssetFiles(Iterable<String> files) {
    final existing = assets.map((a) => a.path).toSet();
    final missing = files.where((f) => !existing.contains(f)).toList();
    if (missing.isEmpty) return source;
    return _appendEntries(missing);
  }

  /// Renames the entry whose path is [from] to [to], in place. Map-form entries
  /// keep their `flavors:`, `platforms:` and `transformers:` keys.
  String withRenamedEntry(String from, String to) {
    final index = indexOfEntry(from);
    if (index < 0) return source;
    final editor = YamlEditor(source);
    _setEntryPath(editor, index, to);
    return editor.toString();
  }

  /// Points the entry at [index] to [path], changing only the `path` value of a
  /// map-form entry.
  void _setEntryPath(YamlEditor editor, int index, String path) {
    if (_assetList![index] is YamlMap) {
      editor.update(['flutter', 'assets', index, 'path'], path);
    } else {
      editor.update(['flutter', 'assets', index], path);
    }
  }

  /// Appends [entries] to `flutter: assets:`, creating `flutter:` or `assets:`
  /// when they do not exist yet.
  String _appendEntries(List<String> entries) {
    final flutter = _flutter;
    if (flutter == null) {
      final editor = YamlEditor(source);
      editor.update(['flutter'], {'assets': entries});
      return editor.toString();
    }
    final list = _assetList;
    if (list == null) {
      return _createAssetsKey(entries);
    }
    final editor = YamlEditor(source);
    // yaml_edit cannot append after a block-map entry (`- path: …`), so insert
    // before the first map entry instead.
    var insertAt = list.length;
    for (var i = list.length - 1; i >= 0; i--) {
      if (list[i] is YamlMap) insertAt = i;
    }
    for (var i = 0; i < entries.length; i++) {
      editor.insertIntoList(['flutter', 'assets'], insertAt + i, entries[i]);
    }
    return editor.toString();
  }

  /// Creates the `assets:` key *after* the other keys of the `flutter:` map, so
  /// the comment that `flutter create` puts above `uses-material-design` keeps
  /// describing the line below it.
  String _createAssetsKey(List<String> entries) {
    final flutter = _flutter!;
    final editor = YamlEditor(source);
    if (flutter.isEmpty) {
      // Adding a key to an empty map gives flow style (`{assets: [...]}`), which
      // later edits cannot extend; replacing the whole map gives block style.
      editor.update(['flutter'], {'assets': entries});
      return editor.toString();
    }
    final spliced = _spliceAssetsKey(flutter, entries);
    if (spliced != null) return spliced;
    editor.update(['flutter', 'assets'], entries);
    return editor.toString();
  }

  /// Text-splices an `assets:` block at the end of the `flutter:` map. Returns
  /// null when the result would not parse back to exactly [entries].
  String? _spliceAssetsKey(YamlMap flutter, List<String> entries) {
    if (flutter.isEmpty) return null;
    try {
      final newline = source.contains('\r\n') ? '\r\n' : '\n';
      final indent = ' ' * (flutter.nodes.keys.first.span.start.column);
      final block = StringBuffer('${indent}assets:$newline');
      for (final e in entries) {
        block.write('$indent  - $e$newline');
      }
      // The map's own span reaches past trailing comments and blank lines, so
      // splice after its last *value* instead; a comment below the section then
      // stays below the new key.
      final end = flutter.nodes.values.map((v) => v.span.end.offset).fold(0, (a, b) => a > b ? a : b);
      if (end <= 0 || end > source.length) return null;
      final head = source.substring(0, end).replaceFirst(RegExp(r'\s*$'), newline);
      final candidate = '$head$block${source.substring(end)}';
      final reparsed = Pubspec.parse(candidate, filePath: filePath);
      if (reparsed.assets.map((a) => a.path).join('|') != entries.join('|')) return null;
      return candidate;
    } catch (_) {
      return null;
    }
  }

  /// Returns a new pubspec source with [entries] removed from `flutter: assets:`.
  ///
  /// When every entry is removed the `assets:` key goes too: an empty list makes
  /// yaml_edit switch the list to flow style, which later edits cannot extend.
  String withoutAssetEntries(Iterable<String> entries) {
    final remove = entries.toSet();
    final list = _assetList;
    if (list == null) return source;
    // Count over the raw list: an item this class cannot parse is still an
    // entry, and dropping the key would take it with it.
    final keptCount = list.where((item) {
      final path = item is String ? item : (item is YamlMap ? item['path'] : null);
      return !(path is String && remove.contains(path));
    }).length;
    final editor = YamlEditor(source);
    if (keptCount == 0) {
      editor.remove(['flutter', 'assets']);
      return editor.toString();
    }
    // Remove from the end so indices stay valid.
    for (var i = list.length - 1; i >= 0; i--) {
      final item = list[i];
      final path = item is String ? item : (item is YamlMap ? item['path'] : null);
      if (path is String && remove.contains(path)) {
        editor.remove(['flutter', 'assets', i]);
      }
    }
    return editor.toString();
  }

  /// Returns a new pubspec source with the `asset_helper:` section set to
  /// [config] (created or replaced).
  String withAssetHelperSection(Map<String, Object?> config) {
    final editor = YamlEditor(source);
    editor.update(['asset_helper'], config);
    return editor.toString();
  }

  /// Returns a new pubspec source with the text [block] appended, which lets
  /// `init` write a section with comments (yaml_edit cannot emit comments).
  String withAppendedBlock(String block) {
    final body = source.endsWith('\n') ? source : '$source\n';
    return '$body\n$block${block.endsWith('\n') ? '' : '\n'}';
  }

  /// Returns a new pubspec source with `flutter: <key>: <value>` set.
  String withFlutterKey(String key, Object value) {
    final editor = YamlEditor(source);
    if (_flutter == null) {
      editor.update(['flutter'], {key: value});
    } else {
      editor.update(['flutter', key], value);
    }
    return editor.toString();
  }

  /// `uses-material-design: true` under `flutter:`.
  bool get usesMaterialDesign => _flutter?['uses-material-design'] == true;

  /// Keys that only work under `flutter:` but were written at the top level
  /// (or under `dependencies:`), where Flutter silently ignores them.
  List<String> get misplacedFlutterKeys {
    const flutterOnly = ['assets', 'fonts', 'uses-material-design', 'shaders'];
    final found = <String>[];
    for (final key in flutterOnly) {
      if (yaml.containsKey(key)) found.add(key);
      final deps = yaml['dependencies'];
      if (deps is YamlMap && deps.containsKey(key)) found.add('dependencies.$key');
    }
    return found;
  }

  /// Writes [newSource] back to the file this pubspec was loaded from.
  void save(String newSource) {
    final path = filePath;
    if (path == null) throw StateError('This pubspec was not loaded from a file');
    File(path).writeAsStringSync(newSource);
  }

  static List<String> _stringList(Object? node) =>
      node is YamlList ? node.whereType<String>().toList() : const [];

  static Map<String, Object?> _toPlainMap(YamlMap map) {
    Object? plain(Object? v) => switch (v) {
          YamlMap m => _toPlainMap(m),
          YamlList l => l.map(plain).toList(),
          _ => v,
        };
    return {for (final e in map.entries) e.key.toString(): plain(e.value)};
  }
}

/// Thrown when no `pubspec.yaml` exists in the project root.
class PubspecNotFound implements Exception {
  PubspecNotFound(this.path);
  final String path;

  @override
  String toString() => 'No pubspec.yaml found at $path. Run this command from your Flutter project folder.';
}
