import 'dart:io';

import 'package:crypto/crypto.dart';

import 'asset.dart';

/// Two or more assets with byte-identical content.
class DuplicateGroup {
  DuplicateGroup(List<Asset> assets, {Set<String> prefer = const {}, Set<String> pinned = const {}})
      : assets = List.unmodifiable(_order(assets, prefer, pinned)),
        pinnedCount = assets.where((a) => pinned.contains(a.path)).length;

  /// Members, [keep] first.
  final List<Asset> assets;

  /// How many members something outside the Dart code points at (a `pubspec.yaml`
  /// entry, a font, a launcher icon). Deleting one of those would break a
  /// reference this tool cannot rewrite.
  final int pinnedCount;

  /// The copy to keep: one that is already referenced or declared if there is
  /// one, else the shortest path. Stable and predictable, which matters more
  /// here than cleverness.
  Asset get keep => assets.first;

  /// Copies that can be deleted.
  List<Asset> get redundant => assets.sublist(1);

  /// True when more than one copy is referenced from outside the Dart code, so
  /// removing any of them is unsafe.
  bool get mustKeepAll => pinnedCount > 1;

  int get size => keep.size;

  /// Bytes the app ships for nothing.
  int get wastedBytes => size * redundant.length;

  static List<Asset> _order(List<Asset> assets, Set<String> prefer, Set<String> pinned) {
    int rank(Asset a) {
      if (pinned.contains(a.path)) return 0;
      if (prefer.contains(a.path)) return 1;
      return 2;
    }

    return [...assets]..sort((a, b) {
        final byRank = rank(a).compareTo(rank(b));
        if (byRank != 0) return byRank;
        final byLength = a.path.length.compareTo(b.path.length);
        return byLength != 0 ? byLength : a.path.compareTo(b.path);
      });
  }
}

/// Finds byte-identical files. Files are grouped by size first, so only
/// candidates with a matching size are hashed.
///
/// [prefer] names paths that should be the surviving copy when there is a
/// choice (for example, files in a folder `pubspec.yaml` already declares).
/// [pinned] names paths referenced from outside the Dart code, which must
/// survive.
List<DuplicateGroup> findDuplicates(
  Iterable<Asset> assets, {
  Set<String> prefer = const {},
  Set<String> pinned = const {},
}) {
  final bySize = <int, List<Asset>>{};
  for (final a in assets) {
    if (a.size == 0) continue;
    bySize.putIfAbsent(a.size, () => []).add(a);
  }
  final groups = <DuplicateGroup>[];
  for (final candidates in bySize.values) {
    if (candidates.length < 2) continue;
    final byHash = <String, List<Asset>>{};
    for (final a in candidates) {
      final file = File(a.absolutePath);
      if (!file.existsSync()) continue;
      final digest = sha1.convert(file.readAsBytesSync()).toString();
      byHash.putIfAbsent(digest, () => []).add(a);
    }
    for (final same in byHash.values) {
      if (same.length > 1) groups.add(DuplicateGroup(same, prefer: prefer, pinned: pinned));
    }
  }
  groups.sort((a, b) => b.wastedBytes.compareTo(a.wastedBytes));
  return groups;
}

/// Assets that share a file name (not content) across folders — often an
/// accidental copy that was later edited in one place only.
Map<String, List<Asset>> sameNameDifferentContent(Iterable<Asset> assets, List<DuplicateGroup> exact) {
  final exactPaths = {
    for (final g in exact)
      for (final a in g.assets) a.path
  };
  final byName = <String, List<Asset>>{};
  for (final a in assets) {
    byName.putIfAbsent(a.fileName.toLowerCase(), () => []).add(a);
  }
  return {
    for (final e in byName.entries)
      if (e.value.length > 1 && e.value.any((a) => !exactPaths.contains(a.path))) e.key: e.value,
  };
}
