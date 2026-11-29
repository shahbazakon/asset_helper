import 'dart:io';
import 'dart:math' as math;

import 'package:asset_helper/src/cli/cli.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs the CLI against [root] and returns (exit code, output).
Future<(int, String)> run(String root, List<String> args) async {
  final out = StringBuffer();
  final code = await runCli([...args, '-p', root, '--no-color'], out: out, err: out);
  return (code, out.toString());
}

void main() {
  late Directory tmp;
  String path(String rel) => p.join(tmp.path, rel);
  void write(String rel, Object content) {
    final f = File(path(rel))..createSync(recursive: true);
    content is List<int> ? f.writeAsBytesSync(content) : f.writeAsStringSync(content as String);
  }

  String read(String rel) => File(path(rel)).readAsStringSync();
  bool exists(String rel) => File(path(rel)).existsSync();

  img.Image flat() {
    final im = img.Image(width: 64, height: 64, numChannels: 4);
    for (final px in im) {
      px
        ..r = px.x < 32 ? 255 : 0
        ..g = 0
        ..b = px.y < 32 ? 255 : 0
        ..a = 255;
    }
    return im;
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ah_cli_');
    write('pubspec.yaml', '''
name: demo_app
description: Demo

environment:
  sdk: ^3.0.0

dependencies:
  flutter:
    sdk: flutter

flutter:
  uses-material-design: true
  assets:
    - assets/images/
''');
    write('assets/images/logo.png', img.encodePng(flat(), level: 0));
    write('assets/images/logo_copy.png', img.encodePng(flat(), level: 0));
    write('assets/images/2.0x/logo.png', img.encodePng(flat()));
    write('assets/icons/home.svg',
        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"><!-- ${'c' * 2000} --><path d="M0 0h24v24H0z"/></svg>');
    write('assets/icons/.DS_Store', 'junk');
    write('assets/data/strings.json', '{ "a": 1 }');
    write('lib/main.dart', '''
import 'package:flutter/material.dart';

class Home extends StatelessWidget {
  const Home({super.key});
  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Image.asset('assets/images/logo.png'),
      Image.asset('assets/icons/home.svg'),
      Image.asset('assets/images/logo.PNG'),
      const Icon(Icons.add),
    ]);
  }
}
''');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  group('command line', () {
    test('--version and --help', () async {
      expect((await run(tmp.path, ['--version'])).$2, contains('asset_helper 2.'));
      final (code, text) = await run(tmp.path, ['--help']);
      expect(code, 0);
      expect(text, contains('Commands:'));
      expect(text, contains('dart run asset_helper optimize --apply'));
    });

    test('per-command help explains that command', () async {
      final (code, text) = await run(tmp.path, ['optimize', '--help']);
      expect(code, 0);
      expect(text, contains('Shrink images, SVG and JSON'));
      expect(text, contains('--lossy'));
    });

    test('unknown command exits 64', () async {
      expect((await run(tmp.path, ['frobnicate'])).$1, 64);
    });

    test('generation flags work without typing gen, as the docs show them', () async {
      final (code, text) = await run(tmp.path, ['--output', 'lib/res.dart', '--class-name', 'R']);
      expect(code, 0, reason: text);
      expect(read('lib/res.dart'), contains('class R {'));
    });
  });

  group('gen', () {
    test('registers folders, generates constants and prints hints', () async {
      final (code, text) = await run(tmp.path, []);
      expect(code, 0, reason: text);
      expect(text, contains('added - assets/data/'));
      expect(text, contains('added - assets/icons/'));
      expect(text, contains('lib/gen/assets.gen.dart'));
      expect(text, contains("import 'package:demo_app/gen/assets.gen.dart';"));
      expect(text, contains('junk file'));
      expect(text, contains('duplicate file group'));

      final pubspec = read('pubspec.yaml');
      expect(pubspec, contains('    - assets/images/\n    - assets/data/\n    - assets/icons/\n'));
      expect(pubspec, contains('uses-material-design: true'));

      final gen = read('lib/gen/assets.gen.dart');
      expect(gen, contains("static const String imagesLogo = 'assets/images/logo.png';"));
      expect(gen, contains("static const String imagesLogoCopy = 'assets/images/logo_copy.png';"));
      expect(gen, contains("static const String iconsHome = 'assets/icons/home.svg';"));
      expect(gen, contains("static const String dataStrings = 'assets/data/strings.json';"));
      expect(gen, contains('1 resolution variant'));
      expect(gen, isNot(contains('2.0x')));
      expect(gen, isNot(contains('DS_Store')));

      // Second run is a no-op.
      final (_, again) = await run(tmp.path, ['gen']);
      expect(again, contains('(unchanged)'));
      expect(again, isNot(contains('added -')));
    });

    test('a folder declared without its trailing slash is repaired once, not re-announced', () async {
      write('pubspec.yaml', read('pubspec.yaml').replaceFirst('- assets/images/', '- assets/images'));
      final (code, text) = await run(tmp.path, ['gen', '--no-pubspec']);
      expect(code, 0, reason: text);
      expect(text, isNot(contains('added')));

      final (_, fixing) = await run(tmp.path, ['gen']);
      expect(fixing, contains('added the missing trailing slash to - assets/images/'));
      expect(read('pubspec.yaml'), contains('- assets/images/'));
      expect(read('pubspec.yaml'), isNot(contains('- assets/images\n')));

      // The claim was true, so the next run has nothing to say and nothing to write.
      final before = read('pubspec.yaml');
      final (_, quiet) = await run(tmp.path, ['gen']);
      expect(quiet, isNot(contains('added')));
      expect(quiet, isNot(contains('hot restart')));
      expect(read('pubspec.yaml'), before);
    });

    test('honours flags and the pubspec config section', () async {
      write('pubspec.yaml', '${read('pubspec.yaml')}\nasset_helper:\n  class_name: R\n  tests: true\n');
      final (code, text) =
          await run(tmp.path, ['gen', '--style', 'nested', '--output', 'lib/res.dart', '--no-pubspec']);
      expect(code, 0, reason: text);
      final gen = read('lib/res.dart');
      expect(gen, contains('class R {'));
      expect(gen, contains("String get logo => 'assets/images/logo.png';"));
      expect(read('pubspec.yaml'), isNot(contains('assets/icons/')));
      expect(read('test/assets_test.dart'), contains("test('assets/images/logo.png'"));
    });

    test('a declared .env becomes a constant instead of being called junk', () async {
      write('.env', 'API_KEY=secret');
      write('pubspec.yaml',
          read('pubspec.yaml').replaceFirst('    - assets/images/', '    - assets/images/\n    - .env'));
      final (code, text) = await run(tmp.path, ['gen']);
      expect(code, 0, reason: text);
      expect(text, isNot(contains('.env')));
      expect(read('lib/gen/assets.gen.dart'), contains("static const String env = '.env';"));
      expect(exists('.env'), isTrue);
    });

    test('no assets gives friendly guidance', () async {
      Directory(path('assets')).deleteSync(recursive: true);
      write('pubspec.yaml', 'name: demo_app\nflutter:\n  uses-material-design: true\n');
      final (code, text) = await run(tmp.path, ['gen']);
      expect(code, 0);
      expect(text, contains('No asset files found'));
      expect(text, contains('Create an `assets/` folder'));
    });

    test('v1 config keys are mapped with a notice', () async {
      write('pubspec.yaml',
          '${read('pubspec.yaml')}\nasset_helper:\n  output_dir: lib/generated\n  use_new_naming_convention: true\n');
      final (code, text) = await run(tmp.path, ['gen']);
      expect(code, 0, reason: text);
      expect(text, contains('"output_dir" is deprecated'));
      expect(read('lib/generated/assets.dart'),
          contains("static const String imagesLogoPNG = 'assets/images/logo.png';"));
    });
  });

  group('doctor', () {
    test('finds the classic mistakes and --fix repairs the safe ones', () async {
      write('pubspec.yaml', '''
name: demo_app
dependencies:
  flutter:
    sdk: flutter
flutter:
  assets:
    - assets/images
    - assets/missing/
assets:
  - assets/icons/
''');
      var (code, text) = await run(tmp.path, ['doctor']);
      expect(code, 1);
      expect(text, contains('`assets:` is written at the top level'));
      expect(text, contains('declared without a trailing slash'));
      expect(text, contains('declares "assets/missing/" but it does not exist'));
      expect(text, contains('not declared in pubspec.yaml'));
      expect(text, contains('.DS_Store'));
      expect(text, contains('cannot render SVG'));
      expect(text, contains('"assets/images/logo.PNG" is used in code but no such file exists'));
      expect(text, contains('Did you mean "assets/images/logo.png"?'));
      expect(text, contains('identical copies of logo.png'));
      expect(text, contains('No generated asset file'));
      expect(text, contains('uses-material-design'));
      expect(text, contains('fixable with --fix'));
      // The slash-less folder is one problem, not two.
      expect(text, isNot(contains('not declared in pubspec.yaml: assets/images/')));

      (code, text) = await run(tmp.path, ['doctor', '--fix']);
      expect(text, contains('fixed: add trailing slash to assets/images'));
      expect(text, contains('fixed: delete 1 junk file'));
      expect(text, contains('fixed: generate lib/gen/assets.gen.dart'));
      expect(text, contains('fixed: add uses-material-design: true'));
      expect(exists('assets/icons/.DS_Store'), isFalse);
      expect(read('pubspec.yaml'), contains('- assets/images/\n'));
      expect(read('pubspec.yaml'), contains('uses-material-design: true'));
      // Errors that need a human remain.
      expect(code, 1);
      expect(text, contains('logo.PNG'));
    });

    test('--fix keeps a copy of every junk file it deletes', () async {
      await run(tmp.path, ['gen']);
      final (_, text) = await run(tmp.path, ['doctor', '--fix']);
      expect(text, contains('fixed: delete 1 junk file'));
      final backups = Directory(path('.dart_tool/asset_helper/backup')).listSync().whereType<Directory>();
      expect(backups, hasLength(1));
      expect(File(p.join(backups.first.path, 'assets/icons/.DS_Store')).existsSync(), isTrue);
    });

    test('--fix never deletes a declared dotfile such as .env', () async {
      write('.env', 'API_KEY=secret');
      write('pubspec.yaml',
          read('pubspec.yaml').replaceFirst('    - assets/images/', '    - assets/images/\n    - .env'));
      final (_, text) = await run(tmp.path, ['doctor', '--fix']);
      expect(text, isNot(contains('.env')));
      expect(exists('.env'), isTrue);
      expect(read('.env'), 'API_KEY=secret');
    });

    test('warns about variant lookalikes such as 2x_hd and hdpi', () async {
      write('assets/images/2x_hd/logo.png', img.encodePng(flat()));
      write('assets/images/hdpi/logo.png', img.encodePng(flat()));
      final (_, text) = await run(tmp.path, ['doctor']);
      expect(text, contains('look like resolution variants'));
      expect(text, contains('2x_hd'));
      expect(text, contains('hdpi'));
    });

    test('reports a keep or exclude pattern that matches nothing', () async {
      write('pubspec.yaml',
          '${read('pubspec.yaml')}\nasset_helper:\n  keep:\n    - nonexistent_folder\n  exclude:\n    - "**.nope"\n');
      final (_, text) = await run(tmp.path, ['doctor']);
      expect(text, contains('protects no file'));
      expect(text, contains('matches no file'));
    });

    test('a healthy project passes, --strict fails on warnings', () async {
      File(path('assets/icons/.DS_Store')).deleteSync();
      File(path('assets/images/logo_copy.png')).deleteSync();
      write('lib/main.dart',
          "const a = 'assets/images/logo.png'; const b = 'assets/icons/home.svg'; const c = 'assets/data/strings.json';");
      await run(tmp.path, ['gen']);
      final (code, text) = await run(tmp.path, ['doctor', '--strict']);
      expect(code, 0, reason: text);
      expect(text, contains('No problems found.'));
    });

    test('reports invalid YAML with a position, and an empty pubspec without crashing', () async {
      write('pubspec.yaml', 'name: x\nflutter:\n  assets: [\n');
      var (code, text) = await run(tmp.path, ['doctor']);
      expect(code, 1);
      expect(text, contains('pubspec.yaml is not valid YAML at line'));
      expect(text, contains('indent with two spaces'));

      write('pubspec.yaml', '# only a comment\n');
      (code, text) = await run(tmp.path, ['doctor']);
      expect(code, 1);
      expect(text, contains('not usable'));
      expect(text, isNot(contains('Unhandled exception')));

      write('pubspec.yaml', '');
      (code, text) = await run(tmp.path, ['gen']);
      expect(code, 1);
      expect(text, contains('is empty'));
    });

    test('--quiet still reports errors and the summary', () async {
      final (code, text) = await run(tmp.path, ['doctor', '-q']);
      expect(code, 1);
      expect(text, contains('logo.PNG'));
      expect(text, contains('error'));
      // Warnings and notes are the part --quiet drops.
      expect(text, isNot(contains('.DS_Store')));
    });

    test('a broken asset_helper.yaml blames itself, not pubspec.yaml', () async {
      write('asset_helper.yaml', 'class_name: [\n');
      final (code, text) = await run(tmp.path, ['doctor']);
      expect(code, 1);
      expect(text, contains('asset_helper.yaml is not valid YAML'));
      expect(text, isNot(contains('pubspec.yaml is not valid')));
    });

    test('missing pubspec is a clear error', () async {
      final empty = Directory.systemTemp.createTempSync('ah_empty_');
      try {
        final (code, text) = await run(empty.path, ['gen']);
        expect(code, 1);
        expect(text, contains('No pubspec.yaml found'));
      } finally {
        empty.deleteSync(recursive: true);
      }
    });
  });

  group('clean', () {
    test('lists unused assets and --delete removes them with backup and regeneration', () async {
      await run(tmp.path, ['gen']);
      var (code, text) = await run(tmp.path, ['clean']);
      expect(code, 0, reason: text);
      expect(text, contains('assets/data/strings.json'));
      expect(text, contains('assets/images/logo_copy.png'));
      expect(text, contains('2 unused assets'));
      expect(text, contains('Nothing was deleted'));
      expect(exists('assets/data/strings.json'), isTrue);

      write('pubspec.yaml', '${read('pubspec.yaml')}\nasset_helper:\n  keep:\n    - assets/data\n');
      (code, text) = await run(tmp.path, ['clean', '--delete']);
      expect(code, 0, reason: text);
      expect(text, contains('1 kept by config'));
      expect(text, contains('Deleted 1 unused asset'));
      expect(exists('assets/images/logo_copy.png'), isFalse);
      expect(exists('assets/data/strings.json'), isTrue);
      expect(read('lib/gen/assets.gen.dart'), isNot(contains('imagesLogoCopy')));

      (code, text) = await run(tmp.path, ['undo']);
      expect(text, contains('Restored'));
      expect(text, contains('clean --delete'));
      expect(exists('assets/images/logo_copy.png'), isTrue);
      expect(read('lib/gen/assets.gen.dart'), contains('imagesLogoCopy'));
    });

    test('undo restores the generated existence test as well', () async {
      write('pubspec.yaml', '${read('pubspec.yaml')}\nasset_helper:\n  tests: true\n');
      await run(tmp.path, ['gen']);
      final before = read('test/assets_test.dart');
      expect(before, contains('assets/images/logo_copy.png'));

      final (code, text) = await run(tmp.path, ['clean', '--delete']);
      expect(code, 0, reason: text);
      expect(read('test/assets_test.dart'), isNot(contains('assets/images/logo_copy.png')));

      await run(tmp.path, ['undo']);
      expect(read('test/assets_test.dart'), before);
    });

    test('the generated existence test does not make every asset look used', () async {
      write('pubspec.yaml', '${read('pubspec.yaml')}\nasset_helper:\n  tests: true\n');
      await run(tmp.path, ['gen']);
      expect(exists('test/assets_test.dart'), isTrue);
      final (code, text) = await run(tmp.path, ['clean']);
      expect(code, 0, reason: text);
      expect(text, contains('unused asset'));
      expect(text, contains('assets/data/strings.json'));
    });

    test('the precache loop from the README keeps every asset', () async {
      await run(tmp.path, ['gen']);
      write('lib/precache.dart', '''
import 'package:flutter/material.dart';
import 'package:demo_app/gen/assets.gen.dart';

void warm(BuildContext context) {
  for (final path in Assets.all) {
    precacheImage(AssetImage(path), context);
  }
}
''');
      final (code, text) = await run(tmp.path, ['clean']);
      expect(code, 0, reason: text);
      expect(text, contains('Every asset is referenced somewhere.'));
    });

    test('a folder holding only declared fonts is not reported as undeclared', () async {
      write('assets/fonts/Roboto-Regular.ttf', List<int>.filled(256, 0));
      write('pubspec.yaml', read('pubspec.yaml').replaceFirst('''
  assets:
    - assets/images/''', '''
  assets:
    - assets/images/
  fonts:
    - family: Roboto
      fonts:
        - asset: assets/fonts/Roboto-Regular.ttf'''));
      final (_, text) = await run(tmp.path, ['doctor']);
      // Fonts load by family name; the README tells people not to list the
      // folder under assets:, so doctor must not demand it.
      expect(text, isNot(contains('assets/fonts/')));
    });

    test('a path built at runtime keeps its folder alive', () async {
      write('assets/avatars/1.png', img.encodePng(img.Image(width: 2, height: 2)));
      write('assets/avatars/2.png', img.encodePng(img.Image(width: 3, height: 3)));
      await run(tmp.path, ['gen']);
      write('lib/dynamic.dart', r"String avatar(int id) => 'assets/avatars/$id.png';");
      final (_, text) = await run(tmp.path, ['clean']);
      expect(text, contains('dynamic paths under assets/avatars/'));
      expect(text, isNot(contains('assets/avatars/1.png')));
    });
  });

  group('optimize', () {
    test('is a dry run by default and --apply shrinks, dedupes and rewrites references', () async {
      await run(tmp.path, ['gen']);
      write('lib/other.dart',
          "import 'package:demo_app/gen/assets.gen.dart';\nconst a = Assets.imagesLogoCopy; const b = 'assets/images/logo_copy.png';");
      final before = File(path('assets/images/logo.png')).lengthSync();

      var (code, text) = await run(tmp.path, ['optimize']);
      expect(code, 0, reason: text);
      expect(text, contains('Dry run:'));
      expect(text, contains('duplicate assets/images/logo_copy.png'));
      expect(text, contains('keeps assets/images/logo.png'));
      expect(text, contains('assets/icons/home.svg'));
      expect(File(path('assets/images/logo.png')).lengthSync(), before);

      (code, text) = await run(tmp.path, ['optimize', '--apply']);
      expect(code, 0, reason: text);
      expect(text, contains('Applied:'));
      expect(text, contains('duplicate'));
      expect(text, contains('removed'));
      expect(File(path('assets/images/logo.png')).lengthSync(), lessThan(before));
      expect(exists('assets/images/logo_copy.png'), isFalse);
      expect(read('assets/icons/home.svg'), isNot(contains('<!--')));
      expect(read('lib/other.dart'), contains('const a = Assets.imagesLogo;'));
      expect(read('lib/other.dart'), contains("const b = 'assets/images/logo.png';"));
      expect(read('lib/gen/assets.gen.dart'), isNot(contains('imagesLogoCopy')));

      // Idempotent.
      (code, text) = await run(tmp.path, ['optimize', '--apply']);
      expect(text, contains('Nothing to shrink'));

      // Undo puts the assets, the code and the generated file back.
      (code, text) = await run(tmp.path, ['undo']);
      expect(File(path('assets/images/logo.png')).lengthSync(), before);
      expect(exists('assets/images/logo_copy.png'), isTrue);
      expect(read('lib/other.dart'), contains('const a = Assets.imagesLogoCopy;'));
      expect(read('lib/gen/assets.gen.dart'), contains('imagesLogoCopy'));
    });

    test('--webp converts, rewrites paths and renames the declared pubspec entry', () async {
      File(path('assets/images/logo_copy.png')).deleteSync();
      File(path('assets/images/2.0x/logo.png')).deleteSync();
      write('assets/images/photo.png', img.encodePng(_noisy(), level: 9));
      write(
          'pubspec.yaml',
          read('pubspec.yaml')
              .replaceFirst('    - assets/images/', '    - assets/images/\n    - assets/images/photo.png'));
      write('lib/main.dart', "const a = 'assets/images/photo.png';");
      await run(tmp.path, ['gen']);

      final (code, text) = await run(tmp.path, ['optimize', '--apply', '--webp', '--lossy']);
      expect(code, 0, reason: text);
      expect(exists('assets/images/photo.webp'), isTrue);
      expect(exists('assets/images/photo.png'), isFalse);
      expect(read('lib/main.dart'), contains("const a = 'assets/images/photo.webp';"));
      expect(read('lib/gen/assets.gen.dart'),
          contains("static const String imagesPhoto = 'assets/images/photo.webp';"));
      final pubspec = read('pubspec.yaml');
      expect(pubspec, contains('- assets/images/photo.webp'));
      expect(pubspec, isNot(contains('- assets/images/photo.png')));
      expect(pubspec, isNot(contains('photo.webp/')));
    });

    test('a duplicate that pubspec points at is never the one deleted', () async {
      // Two identical fonts, one of them registered under flutter: fonts:.
      final bytes = List<int>.filled(4096, 7);
      write('assets/fonts/Roboto.ttf', bytes);
      write('assets/spare/Roboto.ttf', bytes);
      write('pubspec.yaml', read('pubspec.yaml').replaceFirst('''
  assets:
    - assets/images/''', '''
  assets:
    - assets/images/
  fonts:
    - family: Roboto
      fonts:
        - asset: assets/fonts/Roboto.ttf'''));
      await run(tmp.path, ['gen']);
      final (code, text) = await run(tmp.path, ['optimize', '--apply']);
      expect(code, 0, reason: text);
      // The shorter path would have been assets/spare/Roboto.ttf.
      expect(exists('assets/fonts/Roboto.ttf'), isTrue);
      expect(exists('assets/spare/Roboto.ttf'), isFalse);
      expect(read('pubspec.yaml'), contains('asset: assets/fonts/Roboto.ttf'));
    });

    test('a generation flag typed before a subcommand is still honoured', () async {
      // Only gen and watch declare these options, but the docs show them as
      // plain overrides, so doctor must see them too.
      await run(tmp.path, ['gen', '--style', 'nested']);
      final (code, text) = await run(tmp.path, ['doctor', '--style', 'nested']);
      expect(code, 1, reason: text); // the fixture has real asset errors
      expect(text, isNot(contains('out of date')));
    });

    test('rejects a nonsense quality or size instead of shrinking everything to a dot', () async {
      var (code, text) = await run(tmp.path, ['optimize', '--max-dimension', '0']);
      expect(code, 64);
      expect(text, contains('--max-dimension must be a whole number between 16'));
      (code, text) = await run(tmp.path, ['optimize', '--quality', '900']);
      expect(code, 64);
      expect(text, contains('--quality must be a whole number between 1 and 100'));
      (code, text) = await run(tmp.path, ['optimize', '--quality', 'high']);
      expect(code, 64);
    });

    test('nothing to do says so and points at the opt-in flags', () async {
      File(path('assets/images/logo_copy.png')).deleteSync();
      write('assets/images/logo.png', img.encodePng(_noisy(), level: 9));
      write('assets/icons/home.svg', '<svg xmlns="http://www.w3.org/2000/svg"/>');
      write('assets/data/strings.json', '{"a":1}');
      final (code, text) = await run(tmp.path, ['optimize']);
      expect(code, 0, reason: text);
      expect(text, contains('Nothing to shrink losslessly'));
      expect(text, contains('--lossy'));
    });
  });

  group('migrate', () {
    test('replaces literals, adds the import, and undo brings the code back', () async {
      await run(tmp.path, ['gen']);
      var (code, text) = await run(tmp.path, ['migrate']);
      expect(code, 0, reason: text);
      expect(text, contains('Dry run: 2 literals in 1 file'));
      expect(read('lib/main.dart'), contains("Image.asset('assets/images/logo.png')"));

      (code, text) = await run(tmp.path, ['migrate', '--apply']);
      final main = read('lib/main.dart');
      expect(main, contains('Image.asset(Assets.imagesLogo),'));
      expect(main, contains('Image.asset(Assets.iconsHome),'));
      expect(main, contains("Image.asset('assets/images/logo.PNG'),")); // unknown path untouched
      expect(
          main,
          contains(
              "import 'package:flutter/material.dart';\nimport 'package:demo_app/gen/assets.gen.dart';"));
      expect(text, contains('undo'));

      (code, text) = await run(tmp.path, ['undo']);
      expect(text, contains('migrate --apply'));
      expect(read('lib/main.dart'), contains("Image.asset('assets/images/logo.png')"));
    });

    test('leaves raw strings, triple quotes and quoted-inside-quotes alone', () async {
      write('lib/tricky.dart', r"""
const a = r'assets/images/logo.png';
const b = '''assets/images/logo.png''';
const c = "could not load 'assets/images/logo.png'";
""");
      await run(tmp.path, ['gen']);
      await run(tmp.path, ['migrate', '--apply']);
      final text = read('lib/tricky.dart');
      expect(text, contains(r"const a = r'assets/images/logo.png';"));
      expect(text, contains("const b = '''assets/images/logo.png''';"));
      expect(text, contains("""const c = "could not load 'assets/images/logo.png'";"""));
    });
  });

  group('init', () {
    test('writes a commented block with the defaults and then generates', () async {
      final (code, text) = await run(tmp.path, ['init']);
      expect(code, 0, reason: text);
      final pubspec = read('pubspec.yaml');
      expect(pubspec, contains('# asset_helper configuration'));
      expect(pubspec, contains('asset_helper:'));
      expect(pubspec, contains('output: lib/gen/assets.gen.dart'));
      expect(pubspec, contains('# keep: [assets/translations]'));
      expect(exists('lib/gen/assets.gen.dart'), isTrue);

      final (_, again) = await run(tmp.path, ['init']);
      expect(again, contains('already has an asset_helper: section'));
      final (_, forced) = await run(tmp.path, ['init', '--force']);
      expect(forced, contains('Replaced the asset_helper: section'));
    });

    test('on a stock pubspec with no assets key the two edits do not collide', () async {
      write('pubspec.yaml', '''
name: demo_app
environment:
  sdk: ^3.7.0

flutter:
  # The following line ensures that the Material Icons font is
  # included with your application.
  uses-material-design: true
''');
      final (code, text) = await run(tmp.path, ['init']);
      expect(code, 0, reason: text);
      final pubspec = read('pubspec.yaml');
      // The assets key must land under flutter:, before the config block, and
      // the file must still parse.
      expect(pubspec.indexOf('uses-material-design'), lessThan(pubspec.indexOf('assets:')));
      expect(pubspec.indexOf('assets:'), lessThan(pubspec.indexOf('asset_helper:')));
      expect(pubspec, contains('# The following line ensures'));
      // The fixture project has deliberate asset mistakes, so doctor still
      // reports those; what matters here is that the pubspec itself is sound.
      final (_, doctorText) = await run(tmp.path, ['doctor']);
      expect(doctorText, isNot(contains('not valid')));
      expect(doctorText, isNot(contains('at the top level')));
      expect(doctorText, isNot(contains('not declared in pubspec.yaml')));
    });
  });

  test('legacy bin shims still work', () async {
    final result = await Process.run('dart', ['run', 'bin/generate.dart', '-p', tmp.path, '--no-color']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(exists('lib/gen/assets.gen.dart'), isTrue);
  });
}

/// Photo-like noise, which only lossy steps can shrink.
img.Image _noisy() {
  final rng = math.Random(42);
  final im = img.Image(width: 160, height: 120);
  for (final px in im) {
    px
      ..r = rng.nextInt(256)
      ..g = rng.nextInt(256)
      ..b = rng.nextInt(256);
  }
  return im;
}
