import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'asset.dart';
import 'backup.dart';
import 'config.dart';
import 'duplicates.dart';
import 'generator.dart';
import 'pubspec.dart';
import 'scanner.dart';
import 'usage.dart';

enum Severity { error, warning, info }

/// Applies a safe repair. Returns false when there was nothing to change, so
/// the caller never claims to have fixed something it did not.
typedef IssueFix = bool Function();

/// One finding of `asset_helper doctor`.
class Issue {
  Issue(
    this.severity,
    this.code,
    this.message, {
    this.hint,
    this.locations = const [],
    this.fix,
    this.fixLabel,
  });

  final Severity severity;

  /// Stable identifier, e.g. `undeclared_folder`.
  final String code;
  final String message;

  /// One sentence telling the reader what to do.
  final String? hint;

  /// Code positions, when the problem is in Dart source.
  final List<CodeLocation> locations;

  /// Applies the fix when `--fix` is passed.
  final IssueFix? fix;
  final String? fixLabel;

  bool get fixable => fix != null;
}

/// Images above these sizes get a warning. Flutter decodes to width*height*4
/// bytes of RAM, so a 4000x3000 PNG costs 48 MB however small the file is.
const int largeFileBytes = 500 * 1024;
const int largeDimension = 2048;

class DoctorReport {
  DoctorReport(this.issues, {this.scan, this.usage, this.duplicates = const []});
  final List<Issue> issues;
  final ScanResult? scan;
  final UsageReport? usage;
  final List<DuplicateGroup> duplicates;

  int count(Severity s) => issues.where((i) => i.severity == s).length;
  bool get hasErrors => count(Severity.error) > 0;
  bool get isHealthy => issues.isEmpty;
}

/// Finds everything that makes assets fail at build time or at runtime, and
/// explains each problem in one sentence a beginner can act on.
class Doctor {
  Doctor({required this.projectRoot, required this.config});

  final String projectRoot;
  final AssetHelperConfig config;

  DoctorReport run() {
    final issues = <Issue>[];

    // 1. pubspec.yaml must parse. Nothing else can be checked otherwise.
    final pubspecFile = File(p.join(projectRoot, 'pubspec.yaml'));
    if (!pubspecFile.existsSync()) {
      issues.add(Issue(Severity.error, 'no_pubspec', 'No pubspec.yaml in $projectRoot.',
          hint: "Run asset_helper from the folder that contains your Flutter project's pubspec.yaml."));
      return DoctorReport(issues);
    }
    final Pubspec pubspec;
    try {
      pubspec = Pubspec.load(projectRoot);
    } on YamlException catch (e) {
      final line =
          e.span == null ? '' : ' at line ${e.span!.start.line + 1}, column ${e.span!.start.column + 1}';
      final hasTabs = pubspecFile.readAsStringSync().contains('\t');
      issues.add(Issue(Severity.error, 'invalid_pubspec', 'pubspec.yaml is not valid YAML$line: ${e.message}',
          hint: hasTabs
              ? 'YAML does not allow tab characters; indent with two spaces.'
              : 'YAML is indentation-sensitive: indent with two spaces and keep `assets:` nested under `flutter:`.'));
      return DoctorReport(issues);
    } on FormatException catch (e) {
      issues.add(Issue(Severity.error, 'invalid_pubspec', 'pubspec.yaml is not usable: ${e.message}',
          hint: 'A pubspec is a YAML map; it needs at least a `name:` line.'));
      return DoctorReport(issues);
    }

    // 2. Scan what is on disk.
    final sources = config.sources ?? AssetScanner.defaultSources(projectRoot, pubspec);
    final scan = AssetScanner(
      projectRoot: projectRoot,
      sources: sources,
      include: config.include,
      exclude: config.exclude,
      declared: declaredPaths(pubspec),
      readImageMetadata: true,
    ).scan();
    final assetPaths = scan.assets.map((a) => a.path).toSet();

    _checkMisplacedKeys(pubspec, issues);
    final slashLess = _checkDeclaredEntries(pubspec, scan, issues);
    _checkUndeclaredFolders(pubspec, scan, issues,
        alreadyReported: slashLess, fontOnly: fontOnlyDirectories(pubspec, scan));
    _checkJunk(scan, issues);
    _checkVariants(scan, issues);
    _checkFonts(pubspec, scan, issues);
    _checkFileNames(scan, issues);
    _checkLargeImages(scan, issues);
    _checkShaders(scan, issues);
    _checkLinks(scan, issues);

    final duplicates = findDuplicates(
      scan.assets,
      prefer: declaredFolderPaths(pubspec, scan),
      pinned: pubspec.referencedPaths.where(assetPaths.contains).toSet(),
    );
    for (final g in duplicates) {
      issues.add(Issue(
          Severity.warning,
          'duplicate_asset',
          '${g.assets.length} identical copies of ${g.keep.fileName} '
              '(${formatBytes(g.wastedBytes)} wasted): ${g.assets.map((a) => a.path).join(', ')}',
          hint: g.mustKeepAll
              ? 'More than one copy is referenced from pubspec.yaml, so remove one by hand.'
              : 'Run `dart run asset_helper optimize --apply` to keep ${g.keep.path} and update references.'));
    }

    // 3. Generated code and how the code uses assets.
    final generator = AssetCodeGenerator(config, fonts: pubspec.fonts, packageName: pubspec.name);
    final code = generator.generate(scan.assets);
    final outputFile = File(p.join(projectRoot, config.output));
    if (!outputFile.existsSync()) {
      issues.add(Issue(Severity.warning, 'not_generated', 'No generated asset file at ${config.output}.',
          hint: 'Run `dart run asset_helper` to create it and use '
              '`${config.className}.…` instead of typing paths.',
          fix: () => _write(outputFile, code.source),
          fixLabel: 'generate ${config.output}'));
    } else if (_normalize(outputFile.readAsStringSync()) != _normalize(code.source)) {
      issues.add(Issue(Severity.warning, 'stale_generated',
          '${config.output} is out of date with the files in your asset folders.',
          hint: 'Run `dart run asset_helper` to regenerate it.',
          fix: () => _write(outputFile, code.source),
          fixLabel: 'regenerate ${config.output}'));
    }

    if (config.package && pubspec.name == null) {
      issues.add(Issue(Severity.warning, 'package_without_name',
          '`package: true` needs a `name:` in pubspec.yaml; paths are generated without the `packages/` prefix.',
          hint: 'Add a `name:` line, or turn `package` off.'));
    }

    final usage = scanUsage(
      projectRoot: projectRoot,
      assets: scan.assets,
      symbols: code.symbols,
      generatedFile: config.output,
      sourceRoots: sources,
      keep: config.keep,
      pubspec: pubspec,
    );
    for (final entry in usage.leadingSlashPaths.entries) {
      issues.add(Issue(Severity.error, 'leading_slash',
          '"${entry.key}" starts with a slash; asset keys never do, so this throws "Unable to load asset".',
          hint: 'Write it as "${entry.key.replaceFirst(RegExp(r'^\./|^/'), '')}".', locations: entry.value));
    }
    for (final entry in usage.brokenPaths.entries) {
      final suggestion = _closest(entry.key, assetPaths);
      issues.add(Issue(Severity.error, 'missing_asset',
          '"${entry.key}" is used in code but no such file exists — this throws "Unable to load asset" at runtime.',
          hint: suggestion == null ? 'Check the spelling and the folder.' : 'Did you mean "$suggestion"?',
          locations: entry.value));
    }
    if (usage.svgInImageAsset.isNotEmpty) {
      final n = usage.svgInImageAsset.length;
      issues.add(Issue(Severity.error, 'svg_in_image_asset',
          'Image.asset() and AssetImage cannot render SVG files ($n call${n == 1 ? '' : 's'}).',
          hint: pubspec.dependsOn('flutter_svg')
              ? 'Use SvgPicture.asset(...) from flutter_svg instead.'
              : 'Add the flutter_svg package and use SvgPicture.asset(...) instead.',
          locations: usage.svgInImageAsset));
    }
    _checkPatterns(scan, usage, issues);
    _checkMaterialIcons(pubspec, issues);

    issues.sort((a, b) => a.severity.index.compareTo(b.severity.index));
    return DoctorReport(issues, scan: scan, usage: usage, duplicates: duplicates);
  }

  /// Paths the pubspec declares, without trailing slashes, so the scanner knows
  /// a hidden file such as `.env` is a deliberate asset.
  static Set<String> declaredPaths(Pubspec pubspec) =>
      {for (final e in pubspec.assets) e.normalized}..removeWhere((s) => s.isEmpty);

  /// Assets that sit in a folder `pubspec.yaml` already declares. Keeping one of
  /// those when removing duplicates means the survivor is really bundled.
  static Set<String> declaredFolderPaths(Pubspec pubspec, ScanResult scan) {
    final dirs = {for (final e in pubspec.assets.where((e) => e.isDirectory)) e.normalized};
    return {
      for (final a in scan.assets)
        if (dirs.contains(a.directory)) a.path
    };
  }

  void _checkMisplacedKeys(Pubspec pubspec, List<Issue> issues) {
    for (final key in pubspec.misplacedFlutterKeys) {
      final name = key.split('.').last;
      final where = key.startsWith('dependencies.') ? 'under `dependencies:`' : 'at the top level';
      issues.add(Issue(Severity.error, 'key_not_under_flutter',
          '`$name:` is written $where of pubspec.yaml; Flutter only reads it under `flutter:` and ignores it silently.',
          hint: 'Move the block so it is indented two spaces under the `flutter:` key.'));
    }
  }

  void _checkShaders(ScanResult scan, List<Issue> issues) {
    final shaders = scan.assets.where((a) => a.type == AssetType.shader).map((a) => a.path).toList();
    if (shaders.isEmpty) return;
    issues.add(Issue(Severity.info, 'shader_in_assets',
        '${shaders.length} shader file${shaders.length == 1 ? '' : 's'} found: ${shaders.join(', ')}',
        hint: 'Fragment shaders are declared under `flutter: shaders:` (not `assets:`) '
            'and loaded with FragmentProgram.fromAsset.'));
  }

  void _checkLinks(ScanResult scan, List<Issue> issues) {
    if (scan.skippedLinks.isEmpty) return;
    issues.add(Issue(
        Severity.warning,
        'broken_link',
        '${scan.skippedLinks.length} symbolic link${scan.skippedLinks.length == 1 ? '' : 's'} in your asset folders '
            'point nowhere: ${scan.skippedLinks.join(', ')}',
        hint: 'Flutter cannot bundle a broken link; fix the target or remove the link.'));
  }

  void _checkPatterns(ScanResult scan, UsageReport usage, List<Issue> issues) {
    for (final pattern in scan.unusedExcludes) {
      issues.add(Issue(Severity.info, 'unused_exclude', 'The `exclude` pattern "$pattern" matches no file.',
          hint: 'Patterns are globs relative to the project root, e.g. "**/*.psd" or "assets/raw".'));
    }
    for (final pattern in usage.unusedKeepPatterns) {
      issues.add(Issue(Severity.info, 'unused_keep', 'The `keep` pattern "$pattern" protects no file.',
          hint: 'Write a folder ("assets/translations") or a glob ("assets/avatars/*.png").'));
    }
  }

  void _checkMaterialIcons(Pubspec pubspec, List<Issue> issues) {
    if (pubspec.usesMaterialDesign || !pubspec.isFlutterProject) return;
    final libDir = p.join(projectRoot, 'lib');
    final usesIcons = sourceFiles(projectRoot, generated: [config.output])
        .any((f) => p.isWithin(libDir, f.path) && f.readAsStringSync().contains('Icons.'));
    if (!usesIcons) return;
    issues.add(Issue(
        Severity.warning,
        'uses_material_design',
        'The code uses `Icons.…` but pubspec.yaml lacks `uses-material-design: true`, '
            'so icon glyphs may render blank.',
        hint: 'Add `uses-material-design: true` under `flutter:`.',
        fix: () => _editPubspec((fresh) => fresh.withFlutterKey('uses-material-design', true)),
        fixLabel: 'add uses-material-design: true'));
  }

  /// Returns the folders declared without their trailing slash, which
  /// [_checkUndeclaredFolders] must not report a second time.
  Set<String> _checkDeclaredEntries(Pubspec pubspec, ScanResult scan, List<Issue> issues) {
    final slashLess = <String>{};
    for (final entry in pubspec.assets) {
      final abs = p.join(projectRoot, p.joinAll(p.posix.split(entry.normalized)));
      final type = FileSystemEntity.typeSync(abs);
      if (type == FileSystemEntityType.notFound) {
        final suggestion = _closest('${entry.normalized}/', scan.directories) ??
            _closest(entry.normalized, scan.assets.map((a) => a.path).toSet());
        issues.add(Issue(
            Severity.error,
            'declared_missing',
            'pubspec.yaml declares "${entry.path}" but it does not exist — '
                '`flutter build` fails with "unable to find directory entry".',
            hint: suggestion == null ? 'Create it or remove the line.' : 'Did you mean "$suggestion"?'));
        continue;
      }
      if (type == FileSystemEntityType.directory && !entry.isDirectory) {
        slashLess.add('${entry.normalized}/');
        issues.add(Issue(
            Severity.error,
            'missing_trailing_slash',
            '"${entry.path}" is a folder but is declared without a trailing slash, '
                'so Flutter looks for a file and bundles nothing.',
            hint: 'Write it as "${entry.path}/".',
            fix: () => _renameEntry(entry.path, '${entry.path}/'),
            fixLabel: 'add trailing slash to ${entry.path}'));
      }
      if (type == FileSystemEntityType.file && entry.isDirectory) {
        issues.add(Issue(Severity.error, 'file_declared_as_folder',
            '"${entry.path}" is a file but is declared with a trailing slash.',
            hint: 'Write it as "${entry.normalized}".',
            fix: () => _renameEntry(entry.path, entry.normalized),
            fixLabel: 'remove trailing slash from ${entry.path}'));
      }
      final actualCase = _actualCasePath(entry.normalized);
      if (actualCase != null && actualCase != entry.normalized) {
        issues.add(Issue(Severity.error, 'case_mismatch',
            '"${entry.path}" is declared with different letter case than the real path "$actualCase".',
            hint: 'This works on macOS and Windows but fails on Linux and in CI; match the exact case.'));
      }
    }
    return slashLess;
  }

  /// Folders whose every file is already declared under `flutter: fonts:`.
  /// Fonts load by family name, so such a folder needs no `assets:` entry.
  static Set<String> fontOnlyDirectories(Pubspec pubspec, ScanResult scan) {
    final fontFiles = {for (final f in pubspec.fonts) ...f.files};
    if (fontFiles.isEmpty) return const {};
    return {
      for (final dir in scan.directories)
        if (scan.assets.where((a) => '${a.directory}/' == dir).every((a) => fontFiles.contains(a.path))) dir
    };
  }

  void _checkUndeclaredFolders(
    Pubspec pubspec,
    ScanResult scan,
    List<Issue> issues, {
    Set<String> alreadyReported = const {},
    Set<String> fontOnly = const {},
  }) {
    final declared = pubspec.assets.where((e) => e.isDirectory).map((e) => e.path).toSet();
    final undeclared = undeclaredDirectories(pubspec.assets, scan)
        .where((d) => !alreadyReported.contains(d) && !fontOnly.contains(d))
        .toList();
    if (undeclared.isEmpty) return;
    final parentDeclared = undeclared.where((d) => declared.any((x) => d.startsWith(x))).toList();
    final hint = parentDeclared.isNotEmpty
        ? 'Flutter only bundles files directly inside a declared folder; every subfolder must be '
            'listed too. Run `dart run asset_helper` to add them.'
        : 'Add them under `flutter: assets:` or run `dart run asset_helper` to do it for you.';
    issues.add(Issue(
        Severity.error,
        'undeclared_folder',
        '${undeclared.length} asset folder${undeclared.length == 1 ? ' is' : 's are'} '
            'not declared in pubspec.yaml: ${undeclared.join(', ')}',
        hint: hint,
        fix: () => _editPubspec((fresh) => fresh.withAssetDirectories(undeclared).source),
        fixLabel: 'declare ${undeclared.length} folder${undeclared.length == 1 ? '' : 's'} in pubspec.yaml'));
  }

  void _checkJunk(ScanResult scan, List<Issue> issues) {
    if (scan.junkFiles.isEmpty) return;
    final n = scan.junkFiles.length;
    issues.add(Issue(
        Severity.warning,
        'junk_files',
        '$n system file${n == 1 ? '' : 's'} inside asset folders will be bundled into the app: '
            '${scan.junkFiles.join(', ')}',
        hint: 'Delete them (and add .DS_Store to .gitignore); `--fix` keeps a copy in '
            '${Backup.relativeRoot}/.', fix: () {
      final backup = Backup.create(projectRoot, label: 'doctor --fix');
      var deleted = 0;
      for (final f in scan.junkFiles) {
        final file = File(p.join(projectRoot, p.joinAll(p.posix.split(f))));
        if (!file.existsSync()) continue;
        backup.save(f);
        file.deleteSync();
        deleted++;
      }
      return deleted > 0;
    }, fixLabel: 'delete $n junk file${n == 1 ? '' : 's'}'));
  }

  void _checkVariants(ScanResult scan, List<Issue> issues) {
    if (scan.orphanVariants.isNotEmpty) {
      final n = scan.orphanVariants.length;
      issues.add(Issue(
          Severity.warning,
          'orphan_variant',
          '$n resolution variant${n == 1 ? ' has' : 's have'} no 1x file next to the variant folder: '
              '${scan.orphanVariants.join(', ')}',
          hint: 'Flutter resolves variants from the 1x path, e.g. assets/images/logo.png must exist '
              'for assets/images/2.0x/logo.png to be used.'));
    }
    // Folder names that look like variant folders but are not: @2x, 2x_hd, hdpi.
    final suspicious = <String>{};
    for (final a in scan.assets) {
      for (final seg in a.segments.sublist(0, a.segments.length - 1)) {
        if (!variantDirectory.hasMatch(seg) && variantLookalikeDirectory.hasMatch(seg)) {
          suspicious.add(seg);
        }
      }
    }
    if (suspicious.isNotEmpty) {
      issues.add(Issue(
          Severity.warning,
          'variant_folder_name',
          'Folder${suspicious.length == 1 ? '' : 's'} ${suspicious.join(', ')} look like resolution '
              'variants but Flutter only recognises names like 2.0x or 3x.',
          hint: 'Rename to 2.0x, 3.0x, 1.5x, …'));
    }
  }

  void _checkFonts(Pubspec pubspec, ScanResult scan, List<Issue> issues) {
    final registered = {for (final f in pubspec.fonts) ...f.files};
    final loose = scan.assets
        .where((a) => a.type == AssetType.font && !registered.contains(a.path))
        .map((a) => a.path)
        .toList();
    if (loose.isNotEmpty) {
      issues.add(Issue(
          Severity.warning,
          'font_not_registered',
          '${loose.length} font file${loose.length == 1 ? ' is' : 's are'} not declared under '
              '`flutter: fonts:`: ${loose.join(', ')}',
          hint: 'Fonts are used by family name, not path: add `fonts: - family: MyFont` with '
              '`- asset: <file>` (and `weight: 700` for bold files).'));
    }
    for (final font in pubspec.fonts) {
      if (font.files.isEmpty) {
        issues.add(Issue(
            Severity.warning, 'font_without_files', 'Font family "${font.family}" declares no font files.',
            hint: 'Add `fonts: - asset: assets/fonts/YourFont.ttf` under it.'));
      }
      for (final file in font.files) {
        if (!File(p.join(projectRoot, p.joinAll(p.posix.split(file)))).existsSync()) {
          issues.add(Issue(Severity.error, 'font_file_missing',
              'Font file "$file" (family ${font.family}) does not exist.',
              hint: 'Fix the path under `flutter: fonts:`; the text will silently fall back to '
                  'the default font otherwise.'));
        }
      }
    }
  }

  void _checkFileNames(ScanResult scan, List<Issue> issues) {
    final byLower = <String, List<String>>{};
    for (final a in scan.assets) {
      byLower.putIfAbsent(a.path.toLowerCase(), () => []).add(a.path);
    }
    for (final group in byLower.values.where((g) => g.length > 1)) {
      issues.add(Issue(Severity.error, 'case_collision',
          '${group.join(' and ')} differ only by letter case and collide on macOS and Windows.',
          hint: 'Rename one of them.'));
    }
    final odd =
        scan.assets.where((a) => RegExp(r'[^A-Za-z0-9._/@-]').hasMatch(a.path)).map((a) => a.path).toList();
    if (odd.isNotEmpty) {
      issues.add(Issue(
          Severity.info,
          'unusual_file_name',
          '${odd.length} asset path${odd.length == 1 ? ' has' : 's have'} spaces or special '
              'characters: ${odd.take(5).join(', ')}${odd.length > 5 ? ', …' : ''}',
          hint: 'Prefer lowercase letters, digits, "_" and "-"; spaces break on the web and in some tools.'));
    }
  }

  void _checkLargeImages(ScanResult scan, List<Issue> issues) {
    final big = scan.assets
        .where((a) =>
            a.isImage &&
            (a.size > largeFileBytes || (a.width ?? 0) > largeDimension || (a.height ?? 0) > largeDimension))
        .toList();
    if (big.isEmpty) return;
    final list = big
        .map((a) => '${a.path} (${formatBytes(a.size)}${a.width != null ? ', ${a.width}x${a.height}' : ''})')
        .join(', ');
    issues.add(Issue(
        Severity.warning, 'large_image', '${big.length} large image${big.length == 1 ? '' : 's'}: $list',
        hint: 'Run `dart run asset_helper optimize` to shrink them, and pass cacheWidth/cacheHeight '
            'to Image.asset for images shown small.'));
  }

  // ------------------------------------------------------------- helpers

  /// Fixes run one after another, so each one starts from the file as it is
  /// now, not from the pubspec parsed when the report was made.
  bool _editPubspec(String Function(Pubspec fresh) edit) {
    final fresh = Pubspec.load(projectRoot);
    final updated = edit(fresh);
    if (updated == fresh.source) return false;
    fresh.save(updated);
    return true;
  }

  /// Renames an entry in place, so a map-form entry keeps its `flavors:` and
  /// `transformers:` keys and the list keeps its block style.
  bool _renameEntry(String from, String to) => _editPubspec((fresh) => fresh.withRenamedEntry(from, to));

  /// The path with the letter case the file system actually has, or null when
  /// it cannot be determined (missing path).
  String? _actualCasePath(String relative) {
    final segments = p.posix.split(relative);
    var current = Directory(projectRoot);
    final actual = <String>[];
    for (final seg in segments) {
      final List<FileSystemEntity> children;
      try {
        children = current.listSync(followLinks: false);
      } on FileSystemException {
        return null;
      }
      final match = children.where((e) => p.basename(e.path).toLowerCase() == seg.toLowerCase()).toList();
      if (match.isEmpty) return null;
      final exact = match.where((e) => p.basename(e.path) == seg);
      final chosen = exact.isNotEmpty ? exact.first : match.first;
      actual.add(p.basename(chosen.path));
      if (chosen is! Directory) break;
      current = chosen;
    }
    return actual.length == segments.length ? actual.join('/') : null;
  }

  static bool _write(File file, String content) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
    return true;
  }

  static String _normalize(String s) => s.replaceAll('\r\n', '\n').trim();
}

/// Closest string by edit distance, when reasonably close.
String? _closest(String target, Iterable<String> candidates) {
  String? best;
  var bestScore = 1 << 30;
  final t = target.toLowerCase();
  for (final c in candidates) {
    final score = _levenshtein(t, c.toLowerCase());
    if (score < bestScore) {
      bestScore = score;
      best = c;
    }
  }
  if (best == null) return null;
  return bestScore <= (target.length ~/ 3).clamp(2, 12) ? best : null;
}

int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var curr = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    curr[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      curr[j] = [prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost].reduce((x, y) => x < y ? x : y);
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}
