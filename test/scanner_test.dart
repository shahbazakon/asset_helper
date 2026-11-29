import 'dart:io';

import 'package:asset_helper/src/asset.dart';
import 'package:asset_helper/src/duplicates.dart';
import 'package:asset_helper/src/pubspec.dart';
import 'package:asset_helper/src/scanner.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// A valid 1x1 PNG.
final onePixelPng = img.encodePng(img.Image(width: 1, height: 1));

void main() {
  late Directory tmp;

  void write(String rel, [List<int>? bytes]) {
    final f = File(p.join(tmp.path, rel))..createSync(recursive: true);
    f.writeAsBytesSync(bytes ?? rel.codeUnits);
  }

  ScanResult scan({
    List<String> sources = const ['assets'],
    List<String> include = const [],
    List<String> exclude = const [],
    Set<String> declared = const {},
    bool metadata = false,
  }) =>
      AssetScanner(
        projectRoot: tmp.path,
        sources: sources,
        include: include,
        exclude: exclude,
        declared: declared,
        readImageMetadata: metadata,
      ).scan();

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ah_scan_');
    write('assets/images/logo.png', onePixelPng);
    write('assets/images/2.0x/logo.png', onePixelPng);
    write('assets/images/3.0x/logo.png', onePixelPng);
    write('assets/images/3.0x/orphan.png', onePixelPng);
    write('assets/images/placeholder/empty.jpg');
    write('assets/images/.DS_Store');
    write('assets/icons/home.svg',
        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>'.codeUnits);
    write('assets/icons/home_copy.svg',
        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>'.codeUnits);
    write('assets/raw/design.psd');
    write('assets/.gitkeep');
    write('assets/data/.hidden/secret.txt');
    write('images/outside.png', onePixelPng);
    write('lib/main.dart');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('defaultSources picks assets/ plus declared entries outside it', () {
    final pubspec = Pubspec.parse('''
name: x
flutter:
  assets:
    - assets/images/
    - images/
    - lib/not_an_asset.txt
''');
    expect(AssetScanner.defaultSources(tmp.path, pubspec), ['assets', 'images', 'lib/not_an_asset.txt']);
    expect(AssetScanner.defaultSources(tmp.path, null), ['assets']);
  });

  test('defaultSources drops a source another source already covers, in either order', () {
    final nested = Pubspec.parse('''
name: x
flutter:
  assets:
    - assets/images/icons/
    - assets/images/
''');
    expect(AssetScanner.defaultSources(tmp.path, nested), ['assets']);
    final reversed = Pubspec.parse('''
name: x
flutter:
  assets:
    - images/
    - images/icons/
''');
    expect(AssetScanner.defaultSources(tmp.path, reversed), ['assets', 'images']);
  });

  test('scans recursively, folds variants, skips junk, applies excludes', () {
    final result = scan(
      sources: ['assets', 'images', 'missing/dir'],
      exclude: ['assets/raw/**'],
      metadata: true,
    );

    expect(result.assets.map((a) => a.path), [
      'assets/icons/home.svg',
      'assets/icons/home_copy.svg',
      'assets/images/logo.png',
      'assets/images/placeholder/empty.jpg',
      'images/outside.png',
    ]);
    final logo = result.assets.firstWhere((a) => a.name == 'logo');
    expect(logo.variants, ['assets/images/2.0x/logo.png', 'assets/images/3.0x/logo.png']);
    expect(logo.width, 1);
    expect(logo.height, 1);
    expect(logo.type, AssetType.image);
    expect(result.assets.firstWhere((a) => a.name == 'home').width, 24);

    expect(result.orphanVariants, ['assets/images/3.0x/orphan.png']);
    expect(result.junkFiles, ['assets/images/.DS_Store']);
    expect(result.excluded, ['assets/raw/design.psd']);
    expect(result.missingSources, ['missing/dir']);
    expect(result.directories, ['assets/icons/', 'assets/images/', 'assets/images/placeholder/', 'images/']);
    expect(result.totalBytes, greaterThan(0));
    expect(result.unusedExcludes, isEmpty);
  });

  group('dotfiles', () {
    test('placeholders are skipped silently and never called junk', () {
      final result = scan();
      expect(result.junkFiles, ['assets/images/.DS_Store']);
      expect(result.junkFiles, isNot(contains('assets/.gitkeep')));
      expect(result.assets.map((a) => a.path), isNot(contains('assets/.gitkeep')));
    });

    test('a declared dotfile is an ordinary asset, not junk', () {
      write('.env', 'API_KEY=secret'.codeUnits);
      final result = scan(sources: ['.env', 'assets'], declared: {'.env'});
      expect(result.assets.map((a) => a.path), contains('.env'));
      expect(result.junkFiles, isNot(contains('.env')));
    });

    test('a hidden folder is skipped unless the user declared it', () {
      expect(scan().assets.map((a) => a.path), isNot(contains('assets/data/.hidden/secret.txt')));
      final declared = scan(declared: {'assets/data/.hidden'});
      expect(declared.assets.map((a) => a.path), contains('assets/data/.hidden/secret.txt'));
    });
  });

  group('symlinks', () {
    test('a linked file and a linked folder are scanned, and a loop does not hang', () {
      write('shared/brand.png', onePixelPng);
      Directory(p.join(tmp.path, 'shared/deep')).createSync(recursive: true);
      write('shared/deep/inner.png', onePixelPng);
      Link(p.join(tmp.path, 'assets/linked.png')).createSync(p.join(tmp.path, 'shared/brand.png'));
      Link(p.join(tmp.path, 'assets/linkdir')).createSync(p.join(tmp.path, 'shared/deep'));
      // A link back to an ancestor would loop forever without the visited set.
      Link(p.join(tmp.path, 'assets/loop')).createSync(p.join(tmp.path, 'assets'));

      final result = scan();
      expect(result.assets.map((a) => a.path), contains('assets/linked.png'));
      expect(result.assets.map((a) => a.path), contains('assets/linkdir/inner.png'));
      expect(result.skippedLinks, isEmpty);
    });

    test('two declared paths to the same real folder both yield their assets', () {
      Directory(p.join(tmp.path, 'shared/brand')).createSync(recursive: true);
      write('shared/brand/logo.png', onePixelPng);
      Link(p.join(tmp.path, 'assets/brand')).createSync(p.join(tmp.path, 'shared/brand'));
      Link(p.join(tmp.path, 'assets/brand_alias')).createSync(p.join(tmp.path, 'shared/brand'));
      final paths = scan().assets.map((a) => a.path);
      // Flutter bundles both declared keys, so both must exist.
      expect(paths, contains('assets/brand/logo.png'));
      expect(paths, contains('assets/brand_alias/logo.png'));
    });

    test('a broken link is reported, not silently dropped', () {
      Link(p.join(tmp.path, 'assets/dangling.png')).createSync(p.join(tmp.path, 'nowhere.png'));
      final result = scan();
      expect(result.skippedLinks, ['assets/dangling.png']);
      expect(result.assets.map((a) => a.path), isNot(contains('assets/dangling.png')));
    });
  });

  test('include patterns restrict the scan and are case-insensitive', () {
    write('assets/icons/UPPER.SVG', '<svg/>'.codeUnits);
    final result = scan(include: ['**.svg']);
    expect(result.assets.map((a) => a.extension.toLowerCase()).toSet(), {'svg'});
    expect(result.assets.map((a) => a.path), contains('assets/icons/UPPER.SVG'));
  });

  test('an exclude pattern that matches nothing is reported', () {
    final result = scan(exclude: ['**.psd', '**.nope']);
    expect(result.unusedExcludes, ['**.nope']);
  });

  test('every pattern that matches gets the credit, junk files included', () {
    write('assets/raw/.DS_Store');
    final result = scan(exclude: ['assets/raw/**', '**.psd', '**/.DS_Store']);
    // The psd is covered by the folder pattern too, and the DS_Store is junk;
    // all three patterns are doing their job.
    expect(result.unusedExcludes, isEmpty);
  });

  test('findDuplicates groups byte-identical files and keeps the shortest path', () {
    final result = scan(sources: ['assets', 'images']);
    final groups = findDuplicates(result.assets);
    expect(groups.length, 2);
    final svg = groups.firstWhere((g) => g.keep.extension == 'svg');
    expect(svg.keep.path, 'assets/icons/home.svg');
    expect(svg.redundant.single.path, 'assets/icons/home_copy.svg');
    expect(svg.wastedBytes, svg.keep.size);
  });

  test('findDuplicates keeps a preferred or pinned copy over the shortest path', () {
    final result = scan(sources: ['assets', 'images']);
    final plain = findDuplicates(result.assets).firstWhere((g) => g.keep.extension == 'png');
    expect(plain.keep.path, 'images/outside.png'); // shortest

    final preferred = findDuplicates(result.assets, prefer: {'assets/images/logo.png'})
        .firstWhere((g) => g.keep.extension == 'png');
    expect(preferred.keep.path, 'assets/images/logo.png');
    expect(preferred.mustKeepAll, isFalse);

    final pinnedBoth = findDuplicates(result.assets, pinned: {'assets/images/logo.png', 'images/outside.png'})
        .firstWhere((g) => g.keep.extension == 'png');
    expect(pinnedBoth.mustKeepAll, isTrue);
  });

  test('isJunkFile, isPlaceholderFile and the variant expressions', () {
    expect(isJunkFile('.DS_Store'), isTrue);
    expect(isJunkFile('Thumbs.db'), isTrue);
    expect(isJunkFile('._resource'), isTrue);
    expect(isJunkFile('draft.tmp'), isTrue);
    expect(isJunkFile('.env'), isFalse);
    expect(isJunkFile('.gitkeep'), isFalse);
    expect(isJunkFile('logo.png'), isFalse);
    expect(isPlaceholderFile('.gitkeep'), isTrue);
    expect(isPlaceholderFile('.env'), isFalse);

    expect(variantDirectory.hasMatch('2.0x'), isTrue);
    expect(variantDirectory.hasMatch('3x'), isTrue);
    expect(variantDirectory.hasMatch('1.5x'), isTrue);
    expect(variantDirectory.hasMatch('2x_hd'), isFalse);
    expect(variantDirectory.hasMatch('@2x'), isFalse);
    for (final name in ['@2x', '2x_hd', '2x-hd', 'hdpi', 'xxhdpi', 'x2']) {
      expect(variantLookalikeDirectory.hasMatch(name), isTrue, reason: name);
    }
    expect(variantLookalikeDirectory.hasMatch('images'), isFalse);
  });

  group('undeclaredDirectories', () {
    test('lists folders pubspec does not cover', () {
      final result = scan();
      final declared = Pubspec.parse('name: x\nflutter:\n  assets:\n    - assets/images/\n').assets;
      expect(undeclaredDirectories(declared, result),
          ['assets/icons/', 'assets/images/placeholder/', 'assets/raw/']);
    });

    test('a folder declared without its slash is reported once, as the slash mistake', () {
      final result = scan();
      final declared =
          Pubspec.parse('name: x\nflutter:\n  assets:\n    - assets/images\n    - assets/icons/\n').assets;
      expect(undeclaredDirectories(declared, result), contains('assets/images/'));
      expect(undeclaredDirectories(declared, result, countSlashLessAsDeclared: true),
          isNot(contains('assets/images/')));
    });

    test('a folder whose every file is declared individually does not count', () {
      final result = scan(sources: ['assets/icons']);
      final declared = Pubspec.parse('''
name: x
flutter:
  assets:
    - assets/icons/home.svg
    - assets/icons/home_copy.svg
''').assets;
      expect(undeclaredDirectories(declared, result), isEmpty);
    });
  });

  test('formatBytes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(2048), '2.0 KB');
    expect(formatBytes(3 * 1024 * 1024), '3.00 MB');
  });
}
