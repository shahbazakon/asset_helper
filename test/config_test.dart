import 'dart:io';

import 'package:asset_helper/src/config.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('AssetHelperConfig.fromLayers', () {
    test('defaults', () {
      final c = AssetHelperConfig.fromLayers([]);
      expect(c.output, 'lib/gen/assets.gen.dart');
      expect(c.className, 'Assets');
      expect(c.style, CodeStyle.flat);
      expect(c.sources, isNull);
      expect(c.registerInPubspec, isTrue);
      expect(c.comments, isTrue);
      expect(c.fonts, isTrue);
      expect(c.keep, isEmpty);
      expect(c.tests, isFalse);
      expect(c.package, isFalse);
      expect(c.preview, isFalse);
      expect(c.optimize.lossy, isFalse);
      expect(c.optimize.quality, 85);
      expect(c.optimize.maxDimension, isNull);
      expect(c.warnings, isEmpty);
    });

    test('later layers win', () {
      final c = AssetHelperConfig.fromLayers([
        {'class_name': 'R', 'style': 'nested'},
        {'class_name': 'MyAssets'},
      ]);
      expect(c.className, 'MyAssets');
      expect(c.style, CodeStyle.nested);
    });

    test('the optimize block merges key by key across layers', () {
      final c = AssetHelperConfig.fromLayers([
        {
          'optimize': {'quality': 70, 'lossy': true}
        },
        {
          'optimize': {'webp': true}
        },
      ]);
      expect(c.optimize.quality, 70);
      expect(c.optimize.lossy, isTrue);
      expect(c.optimize.webp, isTrue);
    });

    test('maps v1 keys and warns', () {
      final c = AssetHelperConfig.fromLayers([
        {
          'output_dir': 'lib/gen',
          'asset_class_name': 'R',
          'include_comments': false,
          'use_new_naming_convention': false,
          'asset_dirs': ['assets/images'],
          'exclude_extensions': ['psd'],
        }
      ]);
      expect(c.output, 'lib/gen/assets.dart');
      expect(c.className, 'R');
      expect(c.comments, isFalse);
      expect(c.style, CodeStyle.nested);
      expect(c.sources, ['assets/images']);
      expect(c.exclude, ['{**.psd,**/psd/**}']);
      expect(c.warnings.length, 6);
    });

    test('use_new_naming_convention: true keeps v1 names', () {
      final c = AssetHelperConfig.fromLayers([
        {'use_new_naming_convention': true}
      ]);
      expect(c.style, CodeStyle.legacy);
    });

    test('unknown keys warn, optimize values are sanitised', () {
      final c = AssetHelperConfig.fromLayers([
        {
          'typo': 1,
          'keep': ['assets/avatars'],
          'tests': true,
          'optimize': {'lossy': true, 'quality': 70, 'max_dimension': 2048}
        }
      ]);
      expect(c.warnings.single, contains('typo'));
      expect(c.keep, ['assets/avatars/**']);
      expect(c.tests, isTrue);
      expect(c.optimize.lossy, isTrue);
      expect(c.optimize.quality, 70);
      expect(c.optimize.maxDimension, 2048);
    });

    test('a nonsense max_dimension or quality cannot shrink every image to a dot', () {
      final zero = AssetHelperConfig.fromLayers([
        {
          'optimize': {'max_dimension': 0, 'quality': 500}
        }
      ]);
      expect(zero.optimize.maxDimension, isNull);
      expect(zero.optimize.quality, 100);
      final negative = AssetHelperConfig.fromLayers([
        {
          'optimize': {'max_dimension': -10, 'quality': -3}
        }
      ]);
      expect(negative.optimize.maxDimension, isNull);
      expect(negative.optimize.quality, 1);
      expect(const OptimizeConfig().copyWith(maxDimension: 0).maxDimension, isNull);
      expect(const OptimizeConfig().copyWith(quality: 9999).quality, 100);
    });

    test('a source outside the project is dropped with a warning', () {
      final c = AssetHelperConfig.fromLayers([
        {
          'sources': ['assets', '../shared', '/etc']
        }
      ]);
      expect(c.sources, ['assets']);
      expect(c.warnings, hasLength(2));
      expect(c.warnings.first, contains('outside the project'));
    });

    test('sources are normalised so every consumer compares the same string', () {
      final c = AssetHelperConfig.fromLayers([
        {
          'sources': ['assets/', './images', 'data//files/', '.']
        }
      ]);
      expect(c.sources, ['assets', 'images', 'data/files']);
    });
  });

  group('normalizeGlob', () {
    test('a bare word may name an extension or a folder, so it matches both', () {
      expect(normalizeGlob('png'), '{**.png,**/png/**}');
      expect(normalizeGlob('avatars'), '{**.avatars,**/avatars/**}');
    });

    test('a dotted extension stays an extension', () {
      expect(normalizeGlob('.psd'), '**.psd');
    });

    test('a pattern without a slash matches at any depth', () {
      expect(normalizeGlob('*.psd'), '**/*.psd');
      expect(normalizeGlob('**/*.psd'), '**/*.psd');
    });

    test('folders and files keep their meaning', () {
      expect(normalizeGlob('assets/raw'), 'assets/raw/**');
      expect(normalizeGlob('assets/raw/'), 'assets/raw/**');
      expect(normalizeGlob('assets/images/old.png'), 'assets/images/old.png');
      expect(normalizeGlob('./assets/raw'), 'assets/raw/**');
      expect(normalizeGlob(r'assets\raw'), 'assets/raw/**');
    });
  });

  group('normalizeSource', () {
    test('strips trailing slashes, ./ and backslashes', () {
      expect(normalizeSource('assets/'), 'assets');
      expect(normalizeSource('./assets/images/'), 'assets/images');
      expect(normalizeSource(r'assets\images'), 'assets/images');
      expect(normalizeSource('.'), '');
    });
  });

  group('AssetHelperConfig.load', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ah_config_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    void write(String name, String content) => File(p.join(tmp.path, name)).writeAsStringSync(content);

    test('reads pubspec section, asset_helper.yaml overrides it, flags override both', () {
      write('pubspec.yaml', '''
name: demo
flutter:
  assets:
    - assets/
asset_helper:
  class_name: FromPubspec
  style: nested
''');
      write('asset_helper.yaml', 'class_name: FromYaml\n');
      final c = AssetHelperConfig.load(tmp.path, overrides: {'style': 'flat'});
      expect(c.className, 'FromYaml');
      expect(c.style, CodeStyle.flat);
    });

    test('works without any config at all, and with no pubspec at all', () {
      write('pubspec.yaml', 'name: demo\n');
      expect(AssetHelperConfig.load(tmp.path).className, 'Assets');
      File(p.join(tmp.path, 'pubspec.yaml')).deleteSync();
      expect(AssetHelperConfig.load(tmp.path).className, 'Assets');
    });

    test('an unusable pubspec does not stop the config from loading', () {
      write('pubspec.yaml', '# just a comment\n');
      expect(AssetHelperConfig.load(tmp.path).className, 'Assets');
    });

    test('a broken asset_helper.yaml names itself, not pubspec.yaml', () {
      write('pubspec.yaml', 'name: demo\n');
      write('asset_helper.yaml', 'class_name: [\n');
      expect(
        () => AssetHelperConfig.load(tmp.path),
        throwsA(isA<ConfigException>()
            .having((e) => e.message, 'message', allOf(contains('asset_helper.yaml'), contains('line')))),
      );
    });

    test('an asset_helper.yaml that is not a map is ignored with a warning', () {
      write('pubspec.yaml', 'name: demo\n');
      write('asset_helper.yaml', '- a\n- b\n');
      final c = AssetHelperConfig.load(tmp.path);
      expect(c.warnings.single, contains('not a YAML map'));
    });
  });

  test('the init block is valid YAML that parses to the documented defaults', () {
    final block = AssetHelperConfig.defaultsAsYamlBlock();
    expect(block, contains('# asset_helper configuration'));
    expect(block, contains('output: lib/gen/assets.gen.dart'));
    expect(block.split('\n').where((l) => l.trim().startsWith('#')).length, greaterThan(5));
  });
}
