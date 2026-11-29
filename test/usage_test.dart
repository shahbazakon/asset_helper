import 'dart:io';

import 'package:asset_helper/src/asset.dart';
import 'package:asset_helper/src/pubspec.dart';
import 'package:asset_helper/src/usage.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  Asset asset(String path) => Asset(path: path, absolutePath: p.join(tmp.path, path), size: 10);

  void write(String rel, String content) {
    File(p.join(tmp.path, rel))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String read(String rel) => File(p.join(tmp.path, rel)).readAsStringSync();

  setUp(() => tmp = Directory.systemTemp.createTempSync('ah_usage_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  const paths = [
    'assets/images/logo.png',
    'assets/images/logo_dark.png',
    'assets/icons/home.svg',
    'assets/avatars/1.png',
    'assets/avatars/2.png',
    'assets/flags/de.png',
    'assets/translations/en.json',
    'assets/fonts/Roboto.ttf',
    'assets/unused.png',
  ];

  List<Asset> assets() => paths.map(asset).toList();
  Map<Asset, String> symbolsFor(List<Asset> list) => {for (final a in list) a: 'Assets.${a.name}'};

  UsageReport scan({List<String> keep = const [], Pubspec? pubspec}) {
    final list = assets();
    return scanUsage(
      projectRoot: tmp.path,
      assets: list,
      symbols: symbolsFor(list),
      generatedFile: 'lib/gen/assets.gen.dart',
      sourceRoots: ['assets'],
      keep: keep,
      pubspec: pubspec,
    );
  }

  test('path literals, generated symbols and pubspec references count as used', () {
    write('lib/a.dart', '''
final a = Image.asset('assets/images/logo.png');
final b = Assets.home;
final c = Assets.logo_dark.length;
''');
    final pubspec = Pubspec.parse('''
name: x
flutter:
  fonts:
    - family: Roboto
      fonts:
        - asset: assets/fonts/Roboto.ttf
''');
    final report = scan(pubspec: pubspec);
    expect(
        report.used,
        containsAll([
          'assets/images/logo.png',
          'assets/icons/home.svg',
          'assets/images/logo_dark.png',
          'assets/fonts/Roboto.ttf',
        ]));
    expect(report.unused(assets()).map((a) => a.path), [
      'assets/avatars/1.png',
      'assets/avatars/2.png',
      'assets/flags/de.png',
      'assets/translations/en.json',
      'assets/unused.png'
    ]);
  });

  test('a reference to Assets.all means every asset is used', () {
    write('lib/precache.dart', '''
void warm(BuildContext context) {
  for (final path in Assets.all) {
    precacheImage(AssetImage(path), context);
  }
}
''');
    final report = scan();
    // The README's own precache loop names no single constant; treating the
    // assets as unused would let `clean --delete` remove all of them.
    expect(report.unused(assets()), isEmpty);
  });

  test('a folder values list counts as usage too', () {
    write('lib/gallery.dart', 'final all = Assets.images.values;');
    final list = assets();
    final report = scanUsage(
      projectRoot: tmp.path,
      assets: list,
      symbols: {for (final a in list) a: 'Assets.images.${a.name}'},
      generatedFile: 'lib/gen/assets.gen.dart',
      sourceRoots: ['assets'],
    );
    expect(report.unused(list), isEmpty);
  });

  test('interpolated and concatenated paths mark everything under the prefix as used', () {
    write('lib/a.dart', r"""
String avatar(int id) => 'assets/avatars/$id.png';
String flag(String code) => 'assets/flags/' + code + '.png';
""");
    final report = scan();
    expect(report.dynamicPrefixes, containsAll(['assets/avatars/', 'assets/flags/']));
    expect(report.used, containsAll(['assets/avatars/1.png', 'assets/avatars/2.png', 'assets/flags/de.png']));
    expect(report.used, isNot(contains('assets/unused.png')));
  });

  test('a raw string still references the file it spells', () {
    write('lib/a.dart', r"final a = Image.asset(r'assets/images/logo.png');");
    expect(scan().used, contains('assets/images/logo.png'));
  });

  test('keep globs protect files and unmatched patterns are reported', () {
    write('lib/a.dart', '');
    final report = scan(keep: ['{**.json,**/translations/**}', '{**.nope,**/nope/**}']);
    expect(report.kept, {'assets/translations/en.json'});
    expect(report.used, contains('assets/translations/en.json'));
    expect(report.unusedKeepPatterns, ['{**.nope,**/nope/**}']);
  });

  test('broken paths, leading slashes and svg in Image.asset are reported with locations', () {
    write('lib/a.dart', '''
const a = 'assets/images/Logo.png';
const b = '/assets/images/logo.png';
const c = './assets/icons/home.svg';
const d = 'http://example.com/assets/x.png';
final f = Image.asset('assets/icons/home.svg');
final g = Image.asset(Assets.home);
final h = AssetImage("assets/icons/home.svg");
// const i = 'assets/images/InAComment.png';
''');
    final report = scan();
    expect(report.brokenPaths.keys, ['assets/images/Logo.png']);
    expect(report.brokenPaths['assets/images/Logo.png']!.single.line, 1);
    expect(report.leadingSlashPaths.keys, ['/assets/images/logo.png', './assets/icons/home.svg']);
    expect(report.svgInImageAsset.map((l) => l.line), [5, 6, 7]);
    expect(report.svgInImageAsset.first.file, 'lib/a.dart');
  });

  test('files asset_helper generated are not read as the app using an asset', () {
    write('test/assets_test.dart', '''
// GENERATED CODE - DO NOT MODIFY BY HAND
// Generated by asset_helper 2.0.0. Fails when a bundled asset file is missing.
import 'dart:io';
void main() {
  test('assets/unused.png', () => expect(File('assets/unused.png').existsSync(), isTrue));
}
''');
    write('lib/a.dart', "const a = 'assets/images/logo.png';");
    final report = scan();
    expect(report.scannedFiles, 1);
    expect(report.used, isNot(contains('assets/unused.png')));
  });

  group('rewriteReferences', () {
    test('replaces whole path tokens only', () {
      write('lib/a.dart', """
const a = 'assets/images/logo.png';
const b = 'assets/images/logo.png.bak';
const c = 'packages/other/assets/images/logo.png';
const d = 'my_assets/images/logo.png';
""");
      final changed =
          rewriteReferences(tmp.path, paths: {'assets/images/logo.png': 'assets/images/brand.png'});
      expect(changed, ['lib/a.dart']);
      final text = read('lib/a.dart');
      expect(text, contains("const a = 'assets/images/brand.png';"));
      expect(text, contains("const b = 'assets/images/logo.png.bak';"));
      expect(text, contains("const c = 'packages/other/assets/images/logo.png';"));
      expect(text, contains("const d = 'my_assets/images/logo.png';"));
    });

    test('renames a constant even when a member follows, but leaves lookalikes alone', () {
      write('lib/a.dart', '''
const a = Assets.logo;
const b = Assets.logo.length;
const c = Assets.logoDark;
const d = MyAssets.logo;
''');
      rewriteReferences(tmp.path, symbols: {'Assets.logo': 'Assets.brand'});
      final text = read('lib/a.dart');
      expect(text, contains('const a = Assets.brand;'));
      expect(text, contains('const b = Assets.brand.length;'));
      expect(text, contains('const c = Assets.logoDark;'));
      expect(text, contains('const d = MyAssets.logo;'));
    });

    test('reports the files it changed and backs them up first', () {
      write('lib/a.dart', "const a = 'assets/images/logo.png';");
      write('lib/b.dart', 'const b = 1;');
      final seen = <String>[];
      final changed = rewriteReferences(tmp.path,
          paths: {'assets/images/logo.png': 'assets/x.png'}, beforeWrite: seen.add);
      expect(changed, ['lib/a.dart']);
      expect(seen, ['lib/a.dart']);
    });
  });

  group('migrateLiterals', () {
    test('rewrites plain literals, adds the import, and leaves unsafe forms alone', () {
      write('lib/a.dart', r"""
import 'dart:io';
import 'package:flutter/material.dart';

final a = Image.asset('assets/images/logo.png');
final b = AssetImage("assets/icons/home.svg");
final c = 'assets/images/missing.png';
final d = Image.asset(r'assets/images/logo.png');
final e = '''assets/images/logo.png''';
final f = "could not load 'assets/images/logo.png' from the bundle";
final g = 'assets/images/$name.png';
// final h = 'assets/images/logo.png';
""");
      final list = assets();
      final symbols = {for (final a in list) a: 'Assets.${a.name}'};
      final files = <String, int>{};
      final changed = migrateLiterals(
        tmp.path,
        symbols: symbols,
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
        onFile: (f, n) => files[f] = n,
      );
      expect(changed, ['lib/a.dart']);
      expect(files, {'lib/a.dart': 2});
      final text = read('lib/a.dart');
      expect(text, contains('final a = Image.asset(Assets.logo);'));
      expect(text, contains('final b = AssetImage(Assets.home);'));
      expect(text, contains("final c = 'assets/images/missing.png';"));
      expect(text, contains(r"final d = Image.asset(r'assets/images/logo.png');"));
      expect(text, contains("final e = '''assets/images/logo.png''';"));
      expect(text, contains('''final f = "could not load 'assets/images/logo.png' from the bundle";'''));
      expect(text, contains(r"final g = 'assets/images/$name.png';"));
      expect(text, contains("// final h = 'assets/images/logo.png';"));
      expect(text,
          contains("import 'package:flutter/material.dart';\nimport 'package:demo/gen/assets.gen.dart';"));
    });

    test('a part file is rewritten but gets no import', () {
      write('lib/main.dart', "part 'part.dart';\nfinal a = Image.asset('assets/images/logo.png');");
      write('lib/part.dart', "part of 'main.dart';\nfinal b = Image.asset('assets/images/logo.png');");
      final list = assets();
      migrateLiterals(
        tmp.path,
        symbols: {for (final a in list) a: 'Assets.${a.name}'},
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
      );
      expect(read('lib/part.dart'), 'part of \'main.dart\';\nfinal b = Image.asset(Assets.logo);');
      expect(read('lib/main.dart'), startsWith("import 'package:demo/gen/assets.gen.dart';"));
    });

    test('a "part of" line inside a string does not suppress the import', () {
      write('lib/doc.dart', '''
const help = \'\'\'
How layering works:
part of the screen is drawn by the header.
\'\'\';

final a = Image.asset('assets/images/logo.png');
''');
      final list = assets();
      migrateLiterals(
        tmp.path,
        symbols: {for (final a in list) a: 'Assets.${a.name}'},
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
      );
      final text = read('lib/doc.dart');
      expect(text, contains('final a = Image.asset(Assets.logo);'));
      expect(text, startsWith("import 'package:demo/gen/assets.gen.dart';"));
      expect(text, contains('part of the screen is drawn by the header.'));
    });

    test('an import line inside a multi-line string is not the insertion point', () {
      write('test/template_test.dart', '''
const expected = \'\'\'
import 'package:foo/foo.dart';

void main() {}
\'\'\';

final a = Image.asset('assets/images/logo.png');
''');
      final list = assets();
      migrateLiterals(
        tmp.path,
        symbols: {for (final a in list) a: 'Assets.${a.name}'},
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
      );
      final text = read('test/template_test.dart');
      // The string keeps its own import, and the real one goes to the top.
      expect(text, startsWith("import 'package:demo/gen/assets.gen.dart';"));
      expect(text, contains("const expected = '''\nimport 'package:foo/foo.dart';"));
      expect(text, contains('final a = Image.asset(Assets.logo);'));
      expect(RegExp("import 'package:demo/gen/assets.gen.dart';").allMatches(text), hasLength(1));
    });

    test('importForGenerated tells the caller when no import is possible', () {
      expect(importForGenerated('lib/gen/assets.gen.dart', 'demo'),
          "import 'package:demo/gen/assets.gen.dart';");
      expect(importForGenerated('gen/assets.gen.dart', 'demo'), isNull);
    });

    test('the import keeps CRLF line endings', () {
      write('lib/a.dart', "import 'dart:io';\r\nfinal a = Image.asset('assets/images/logo.png');\r\n");
      final list = assets();
      migrateLiterals(
        tmp.path,
        symbols: {for (final a in list) a: 'Assets.${a.name}'},
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
      );
      final text = read('lib/a.dart');
      expect(text, contains("import 'dart:io';\r\nimport 'package:demo/gen/assets.gen.dart';\r\n"));
      expect(text.split('\n').where((l) => l.isNotEmpty && !l.endsWith('\r')), isEmpty);
    });

    test('a literal inside a const expression is skipped when symbols are getters', () {
      write('lib/old.dart', '''
Widget a() => Image.asset('assets/images/logo.png');
Widget b() => const Image(image: AssetImage('assets/images/logo_dark.png'));
''');
      final list = assets();
      final skipped = <String>[];
      migrateLiterals(
        tmp.path,
        symbols: {for (final a in list) a: 'Assets.images.${a.name}'},
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
        symbolsAreConst: false,
        onSkipped: (_, reason) => skipped.add(reason),
      );
      final text = read('lib/old.dart');
      expect(text, contains('Image.asset(Assets.images.logo)'));
      // A getter cannot go inside const, so that one keeps its literal.
      expect(text, contains("const Image(image: AssetImage('assets/images/logo_dark.png'))"));
      expect(skipped, ['inside a const expression']);
    });

    test('a raw string is left alone, and the caller is told', () {
      write('lib/raw.dart', "final a = Image.asset(r'assets/images/logo.png');");
      final list = assets();
      final skipped = <String>[];
      final changed = migrateLiterals(
        tmp.path,
        symbols: {for (final a in list) a: 'Assets.${a.name}'},
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
        onSkipped: (_, reason) => skipped.add(reason),
      );
      expect(changed, isEmpty);
      expect(skipped, ['raw string']);
      expect(read('lib/raw.dart'), contains(r"r'assets/images/logo.png'"));
    });

    test('dry run touches nothing', () {
      write('lib/a.dart', "const a = 'assets/images/logo.png';");
      final list = assets();
      final changed = migrateLiterals(
        tmp.path,
        symbols: {for (final a in list) a: 'Assets.${a.name}'},
        generatedFile: 'lib/gen/assets.gen.dart',
        packageName: 'demo',
        dryRun: true,
      );
      expect(changed, ['lib/a.dart']);
      expect(read('lib/a.dart'), "const a = 'assets/images/logo.png';");
    });
  });
}
