import 'package:asset_helper/src/pubspec.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

const _sample = '''
name: demo
description: Demo app   # keep me

dependencies:
  flutter:
    sdk: flutter
  flutter_svg: ^2.0.0

dev_dependencies:
  asset_helper: ^2.0.0

flutter:
  uses-material-design: true
  # assets start here
  assets:
    - assets/images/
    - assets/logo.png
    - path: assets/flavored/
      flavors:
        - free
        - paid
    - path: assets/svg/
      transformers:
        - package: vector_graphics_compiler
  fonts:
    - family: Bariol
      fonts:
        - asset: assets/fonts/bariol_regular.ttf
        - asset: assets/fonts/bariol_bold.ttf
          weight: 700

flutter_launcher_icons:
  image_path: assets/icons/app_icon.png

asset_helper:
  class_name: R
  exclude:
    - "**.psd"
''';

void main() {
  late Pubspec pubspec;
  setUp(() => pubspec = Pubspec.parse(_sample));

  test('reads basics and dependencies', () {
    expect(pubspec.name, 'demo');
    expect(pubspec.isFlutterProject, isTrue);
    expect(pubspec.dependsOn('flutter_svg'), isTrue);
    expect(pubspec.dependsOn('asset_helper'), isTrue);
    expect(pubspec.dependsOn('lottie'), isFalse);
    expect(pubspec.usesMaterialDesign, isTrue);
  });

  test('parses plain and map asset entries', () {
    final assets = pubspec.assets;
    expect(
        assets.map((a) => a.path), ['assets/images/', 'assets/logo.png', 'assets/flavored/', 'assets/svg/']);
    expect(assets[0].isDirectory, isTrue);
    expect(assets[1].isDirectory, isFalse);
    expect(assets[1].normalized, 'assets/logo.png');
    expect(assets[2].flavors, ['free', 'paid']);
    expect(assets[3].hasTransformers, isTrue);
  });

  test('normalized collapses ./ and // so two spellings compare equal', () {
    expect(const AssetEntry('./assets/images/').normalized, 'assets/images');
    expect(const AssetEntry('assets//images/').normalized, 'assets/images');
    expect(const AssetEntry('assets/images').normalized, 'assets/images');
  });

  test('parses fonts', () {
    final fonts = pubspec.fonts;
    expect(fonts.single.family, 'Bariol');
    expect(fonts.single.files, ['assets/fonts/bariol_regular.ttf', 'assets/fonts/bariol_bold.ttf']);
  });

  test('exposes the asset_helper section as plain maps', () {
    expect(pubspec.assetHelperSection, {
      'class_name': 'R',
      'exclude': ['**.psd']
    });
  });

  test('collects paths referenced anywhere in the pubspec', () {
    expect(pubspec.referencedPaths, contains('assets/icons/app_icon.png'));
    expect(pubspec.referencedPaths, contains('assets/fonts/bariol_bold.ttf'));
  });

  group('withAssetDirectories', () {
    test('appends only missing folders and keeps comments', () {
      final edit =
          pubspec.withAssetDirectories(['assets/images/', 'assets/icons', 'assets/images/placeholder/']);
      expect(edit.added, ['assets/icons/', 'assets/images/placeholder/']);
      expect(edit.slashFixed, isEmpty);
      expect(edit.source, contains('# keep me'));
      expect(edit.source, contains('# assets start here'));
      final reparsed = Pubspec.parse(edit.source);
      expect(reparsed.assets.map((a) => a.path), [
        'assets/images/',
        'assets/logo.png',
        'assets/icons/',
        'assets/images/placeholder/',
        'assets/flavored/',
        'assets/svg/',
      ]);
      expect(reparsed.assets[4].flavors, ['free', 'paid']);
      expect(reparsed.assets[5].hasTransformers, isTrue);
      // Idempotent.
      expect(reparsed.withAssetDirectories(['assets/icons/']).source, edit.source);
      expect(reparsed.withAssetDirectories(['assets/icons/']).isEmpty, isTrue);
    });

    test('repairs a folder declared without its trailing slash, in place', () {
      final source = Pubspec.parse('''
name: x
flutter:
  assets:
    - assets/images
    - assets/icons/
''');
      final edit = source.withAssetDirectories(['assets/images/']);
      expect(edit.slashFixed, ['assets/images/']);
      expect(edit.added, isEmpty);
      final reparsed = Pubspec.parse(edit.source);
      // Repaired in place: still the first entry, no duplicate.
      expect(reparsed.assets.map((a) => a.path), ['assets/images/', 'assets/icons/']);
      // And now it is a no-op.
      expect(reparsed.withAssetDirectories(['assets/images/']).isEmpty, isTrue);
    });

    test('repairing a map-form entry keeps its flavors and transformers', () {
      final source = Pubspec.parse('''
name: x
flutter:
  assets:
    - path: assets/images
      flavors: [free]
      transformers:
        - package: vector_graphics_compiler
''');
      final edit = source.withAssetDirectories(['assets/images/']);
      expect(edit.slashFixed, ['assets/images/']);
      final reparsed = Pubspec.parse(edit.source);
      final entry = reparsed.assets.single;
      expect(entry.path, 'assets/images/');
      expect(entry.flavors, ['free']);
      expect(entry.hasTransformers, isTrue);
    });

    test('a folder spelled ./assets/images/ counts as declared', () {
      final source = Pubspec.parse('name: x\nflutter:\n  assets:\n    - ./assets/images/\n');
      expect(source.withAssetDirectories(['assets/images/']).isEmpty, isTrue);
    });

    test('creates the flutter and assets keys when absent', () {
      final noFlutter = Pubspec.parse('name: x\ndependencies:\n  path: ^1.0.0\n');
      final out = Pubspec.parse(noFlutter.withAssetDirectories(['assets/']).source);
      expect(out.assets.single.path, 'assets/');

      final noAssets = Pubspec.parse('name: x\nflutter:\n  uses-material-design: true\n');
      final out2 = Pubspec.parse(noAssets.withAssetDirectories(['assets/images/']).source);
      expect(out2.assets.single.path, 'assets/images/');
      expect(out2.usesMaterialDesign, isTrue);
    });

    test('a comment below the flutter section stays below the new assets key', () {
      final withTrailingComment = Pubspec.parse('''
name: x
flutter:
  uses-material-design: true

# asset_helper configuration
asset_helper:
  style: flat
''');
      final out = withTrailingComment.withAssetDirectories(['assets/']).source;
      expect(out.indexOf('assets:'), lessThan(out.indexOf('# asset_helper configuration')));
      final reparsed = Pubspec.parse(out);
      expect(reparsed.assets.single.path, 'assets/');
      expect(reparsed.assetHelperSection, {'style': 'flat'});
    });

    test('a new assets key keeps the file CRLF when the file is CRLF', () {
      final crlf = Pubspec.parse('name: x\r\nflutter:\r\n  uses-material-design: true\r\n');
      final out = crlf.withAssetDirectories(['assets/images']).source;
      expect(out, contains('assets:\r\n'));
      expect(out, contains('- assets/images/\r\n'));
      expect(RegExp(r'(?<!\r)\n').hasMatch(out), isFalse, reason: 'mixed line endings');
      expect(Pubspec.parse(out).assets.single.path, 'assets/images/');
    });

    test('a new assets key goes after the other flutter keys, keeping their comments attached', () {
      final stock = Pubspec.parse('''
name: x
flutter:
  # The following line ensures that the Material Icons font is included.
  uses-material-design: true
''');
      final out = stock.withAssetDirectories(['assets/']).source;
      expect(out.indexOf('uses-material-design'), lessThan(out.indexOf('assets:')));
      expect(Pubspec.parse(out).assets.single.path, 'assets/');
    });
  });

  group('withRenamedEntry', () {
    test('renames a plain entry in place', () {
      final out = Pubspec.parse(pubspec.withRenamedEntry('assets/logo.png', 'assets/logo.webp'));
      expect(out.assets.map((a) => a.path),
          ['assets/images/', 'assets/logo.webp', 'assets/flavored/', 'assets/svg/']);
      expect(out.source, contains('# assets start here'));
    });

    test('renames a map entry and keeps its flavors and transformers', () {
      final out = Pubspec.parse(pubspec.withRenamedEntry('assets/flavored/', 'assets/flavoured/'));
      final entry = out.assets.firstWhere((a) => a.path == 'assets/flavoured/');
      expect(entry.flavors, ['free', 'paid']);
      expect(out.assets.firstWhere((a) => a.path == 'assets/svg/').hasTransformers, isTrue);
    });

    test('an unknown path changes nothing', () {
      expect(pubspec.withRenamedEntry('assets/nope.png', 'assets/x.png'), pubspec.source);
    });

    test('the only entry stays a block list', () {
      final single = Pubspec.parse('name: x\nflutter:\n  assets:\n    - assets/a.png\n');
      final out = single.withRenamedEntry('assets/a.png', 'assets/a.webp');
      expect(out, contains('    - assets/a.webp'));
      expect(out, isNot(contains('[')));
      expect(Pubspec.parse(out).assets.single.path, 'assets/a.webp');
    });
  });

  test('withAssetFiles appends plain file entries in block style', () {
    final out = Pubspec.parse(pubspec.withAssetFiles(['assets/extra.png', 'assets/logo.png']));
    expect(out.assets.map((a) => a.path), contains('assets/extra.png'));
    expect(out.assets.where((a) => a.path == 'assets/logo.png'), hasLength(1));
    expect(out.source, contains('- assets/extra.png'));
    expect(out.source, isNot(contains('assets/extra.png/')));
  });

  test('withAssetFiles creates the key when there is none', () {
    final bare = Pubspec.parse('name: x\nflutter:\n  uses-material-design: true\n');
    final out = Pubspec.parse(bare.withAssetFiles(['assets/a.png']));
    expect(out.assets.single.path, 'assets/a.png');
  });

  group('withoutAssetEntries', () {
    test('removes plain and map entries', () {
      final out = Pubspec.parse(pubspec.withoutAssetEntries(['assets/logo.png', 'assets/flavored/']));
      expect(out.assets.map((a) => a.path), ['assets/images/', 'assets/svg/']);
    });

    test('an entry this class cannot parse is neither dropped nor a crash', () {
      final odd = Pubspec.parse('''
name: x
flutter:
  assets:
    - assets/a.png
    - path: 123
''');
      // The int-valued path is not an AssetEntry, so it must survive untouched.
      final out = Pubspec.parse(odd.withoutAssetEntries(['assets/a.png']));
      expect(out.hasAssetsKey, isTrue);
      expect(out.source, contains('path: 123'));
      expect(out.assets, isEmpty);
    });

    test('removing every entry drops the assets key, so later edits stay block style', () {
      final single = Pubspec.parse('name: x\nflutter:\n  assets:\n    - assets/a.png\n');
      final emptied = Pubspec.parse(single.withoutAssetEntries(['assets/a.png']));
      expect(emptied.hasAssetsKey, isFalse);
      expect(emptied.source, isNot(contains('[]')));
      final refilled = Pubspec.parse(emptied.withAssetFiles(['assets/a.webp']));
      expect(refilled.assets.single.path, 'assets/a.webp');
      expect(refilled.source, contains('- assets/a.webp'));
    });
  });

  test('withAssetHelperSection replaces the section', () {
    final out = Pubspec.parse(pubspec.withAssetHelperSection({'class_name': 'Assets', 'style': 'nested'}));
    expect(out.assetHelperSection, {'class_name': 'Assets', 'style': 'nested'});
    expect(out.assets.length, 4);
  });

  test('withAppendedBlock keeps comments, which yaml_edit cannot emit', () {
    final bare = Pubspec.parse('name: x\nflutter:\n  uses-material-design: true\n');
    final out = bare.withAppendedBlock('# a comment\nasset_helper:\n  style: nested\n');
    expect(out, contains('# a comment'));
    expect(Pubspec.parse(out).assetHelperSection, {'style': 'nested'});
  });

  test('misplacedFlutterKeys finds keys Flutter would ignore', () {
    final bad = Pubspec.parse('''
name: x
assets:
  - assets/
dependencies:
  fonts:
    - family: X
flutter:
  uses-material-design: true
''');
    expect(bad.misplacedFlutterKeys, ['assets', 'dependencies.fonts']);
    expect(pubspec.misplacedFlutterKeys, isEmpty);
  });

  test('indexOfEntry locates plain and map entries', () {
    expect(pubspec.indexOfEntry('assets/images/'), 0);
    expect(pubspec.indexOfEntry('assets/flavored/'), 2);
    expect(pubspec.indexOfEntry('nope'), -1);
  });

  test('invalid yaml throws with position, a non-map throws FormatException', () {
    expect(() => Pubspec.parse('flutter:\n  assets: [\n    - a\n'), throwsA(isA<YamlException>()));
    expect(() => Pubspec.parse('- just\n- a list\n'), throwsA(isA<FormatException>()));
    expect(() => Pubspec.parse(''), throwsA(isA<FormatException>()));
    expect(() => Pubspec.parse('# only a comment\n'), throwsA(isA<FormatException>()));
  });

  test('CRLF files keep their line endings', () {
    final crlf = Pubspec.parse('name: x\r\nflutter:\r\n  assets:\r\n    - assets/a/\r\n');
    final out = crlf.withAssetDirectories(['assets/b/']).source;
    expect(out, contains('- assets/b/\r\n'));
    expect(Pubspec.parse(out).assets.map((a) => a.path), ['assets/a/', 'assets/b/']);
  });
}
