import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Copies of files before asset_helper changes or deletes them, under
/// `.dart_tool/asset_helper/backup/<timestamp>/`.
///
/// It has to be a dot-directory: a backed-up `lib/main.dart` keeps its relative
/// path inside the set, and anywhere else in the project the analyzer would
/// read that stale copy and report errors in a file the user never wrote.
/// `.dart_tool/` is also already ignored by every Flutter project.
class Backup {
  Backup._(this.projectRoot, this.directory, this.label);

  static const relativeRoot = '.dart_tool/asset_helper/backup';

  final String projectRoot;

  /// Absolute path of this backup set.
  final String directory;

  /// Which command made it, so `undo` can say what it is reverting.
  final String label;

  final List<String> _saved = [];
  final List<String> _created = [];

  /// Starts a new, empty backup set. Nothing is written until [save] is called.
  ///
  /// The directory name carries milliseconds and, if that still collides, a
  /// counter: two commands in the same second must not share a set, or undoing
  /// one would discard the other's originals.
  factory Backup.create(String projectRoot, {String label = ''}) {
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    var directory = p.join(projectRoot, relativeRoot, stamp);
    var n = 2;
    while (Directory(directory).existsSync()) {
      directory = p.join(projectRoot, relativeRoot, '$stamp-$n');
      n++;
    }
    return Backup._(projectRoot, directory, label);
  }

  /// The most recent backup set, or null.
  static Backup? latest(String projectRoot) {
    final root = Directory(p.join(projectRoot, relativeRoot));
    if (!root.existsSync()) return null;
    // Only a set with a manifest counts: any other directory here (a leftover,
    // something the user dropped in) would otherwise sort last and hide every
    // real backup, so `undo` would report that there is nothing to undo.
    final sets = root
        .listSync()
        .whereType<Directory>()
        .where((d) => File(p.join(d.path, 'manifest.json')).existsSync())
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    if (sets.isEmpty) return null;
    final manifest = File(p.join(sets.last.path, 'manifest.json'));
    var label = '';
    final saved = <String>[];
    final created = <String>[];
    if (manifest.existsSync()) {
      try {
        final data = jsonDecode(manifest.readAsStringSync()) as Map<String, dynamic>;
        label = (data['label'] as String?) ?? '';
        saved.addAll((data['saved'] as List? ?? const []).cast<String>());
        created.addAll((data['created'] as List? ?? const []).cast<String>());
      } on FormatException {
        // A corrupt manifest must not stop the rest of the restore.
      }
    }
    return Backup._(projectRoot, sets.last.path, label)
      .._saved.addAll(saved)
      .._created.addAll(created);
  }

  bool get isEmpty => _saved.isEmpty && _created.isEmpty;
  List<String> get saved => List.unmodifiable(_saved);
  List<String> get created => List.unmodifiable(_created);

  /// Copies the project-relative [relativePath] into the backup set.
  /// Saving the same path twice keeps the first (oldest) copy.
  void save(String relativePath) {
    if (_saved.contains(relativePath)) return;
    // A path that climbs out of the project would land outside the set, where
    // `restore` could not find it and `delete` would leave it behind.
    if (!_isContained(relativePath)) return;
    final source = File(p.join(projectRoot, p.joinAll(p.posix.split(relativePath))));
    if (!source.existsSync()) return;
    final target = File(p.join(directory, p.joinAll(p.posix.split(relativePath))))
      ..parent.createSync(recursive: true);
    source.copySync(target.path);
    _saved.add(relativePath);
    _writeManifest();
  }

  /// Records that [relativePath] is a new file, so [restore] can remove it.
  void markCreated(String relativePath) {
    if (_created.contains(relativePath)) return;
    _created.add(relativePath);
    _writeManifest();
  }

  /// Puts every saved file back and deletes files created alongside them.
  /// Returns the number of files restored.
  int restore() {
    var count = 0;
    for (final rel in _saved) {
      final source = File(p.join(directory, p.joinAll(p.posix.split(rel))));
      if (!source.existsSync()) continue;
      final target = File(p.join(projectRoot, p.joinAll(p.posix.split(rel))))
        ..parent.createSync(recursive: true);
      source.copySync(target.path);
      count++;
    }
    for (final rel in _created) {
      if (_saved.contains(rel)) continue; // the file turned out to be the user's
      final f = File(p.join(projectRoot, p.joinAll(p.posix.split(rel))));
      if (f.existsSync()) f.deleteSync();
    }
    return count;
  }

  /// Removes this backup set from disk.
  void delete() {
    final dir = Directory(directory);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  /// Whether [relativePath] stays inside the project, so its copy stays inside
  /// the backup set.
  static bool _isContained(String relativePath) {
    if (p.isAbsolute(relativePath) || p.posix.isAbsolute(relativePath)) return false;
    final normalized = p.posix.normalize(relativePath);
    return !normalized.startsWith('..') && normalized != '.';
  }

  void _writeManifest() {
    Directory(directory).createSync(recursive: true);
    File(p.join(directory, 'manifest.json'))
        .writeAsStringSync(jsonEncode({'label': label, 'saved': _saved, 'created': _created}));
  }
}
