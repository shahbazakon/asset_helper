import 'dart:convert';
import 'dart:io';

import 'package:asset_helper/src/asset.dart';
import 'package:asset_helper/src/config.dart';
import 'package:asset_helper/src/generator.dart';
import 'package:asset_helper/src/pubspec.dart';
import 'package:asset_helper/src/version.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

import 'legacy_names_fixture.dart';

Asset asset(String path, {int size = 1000, int? w, int? h, List<String> variants = const []}) =>
    Asset(path: path, absolutePath: '/proj/$path', size: size, width: w, height: h, variants: variants);

final sample = [
  asset('assets/images/logo.png', size: 616381, w: 900, h: 600, variants: ['assets/images/2.0x/logo.png']),
  asset('assets/images/logo.svg'),
  asset('assets/images/placeholder/no_data.jpg'),
  asset('assets/icons/home.svg', w: 24, h: 24),
  asset('assets/icons/default.png'),
  asset('assets/readme.txt'),
  asset('images/outside.png'),
  asset('assets/GIF/gif2.gif'),
];

/// Analyzes [files] as a throwaway package and returns the analyzer output.
Future<String> analyzeGenerated(Map<String, String> files) async {
  final tmp = Directory.systemTemp.createTempSync('ah_gen_compile_');
  try {
    File(p.join(tmp.path, 'pubspec.yaml'))
        .writeAsStringSync('name: gen_check\nenvironment:\n  sdk: ^3.0.0\n');
    files.forEach((name, source) {
      File(p.join(tmp.path, 'lib', name))
        ..createSync(recursive: true)
        ..writeAsStringSync(source);
    });
    final result = await Process.run('dart', ['analyze', '--fatal-infos', tmp.path]);
    return result.exitCode == 0 ? '' : '${result.stdout}\n${result.stderr}';
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  test('version constant matches pubspec.yaml', () {
    final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    expect(packageVersion, pubspec['version']);
  });

  group('dartString', () {
    test('escapes what Dart would otherwise read as code', () {
      expect(dartString('assets/logo.png'), "'assets/logo.png'");
      expect(dartString(r'assets/$logo.png'), r"'assets/\$logo.png'");
      expect(dartString("assets/it's.png"), r"'assets/it\'s.png'");
      expect(dartString(r'assets/back\slash.png'), r"'assets/back\\slash.png'");
    });
  });

  group('flat style', () {
    final code = AssetCodeGenerator(const AssetHelperConfig()).generate(sample);

    test('names drop the assets prefix, strip extensions and disambiguate', () {
      expect(code.symbols[sample[0]], 'Assets.imagesLogoPng');
      expect(code.symbols[sample[1]], 'Assets.imagesLogoSvg');
      expect(code.symbols[sample[2]], 'Assets.imagesPlaceholderNoData');
      expect(code.symbols[sample[3]], 'Assets.iconsHome');
      expect(code.symbols[sample[4]], 'Assets.iconsDefault');
      expect(code.symbols[sample[5]], 'Assets.readme');
      expect(code.symbols[sample[6]], 'Assets.imagesOutside');
      expect(code.symbols[sample[7]], 'Assets.gifGif2');
    });

    test('emits static consts, docs, the all list and a header', () {
      final src = code.source;
      expect(src, startsWith('// GENERATED CODE - DO NOT MODIFY BY HAND'));
      expect(src, contains('asset_helper $packageVersion'));
      expect(src, contains('// ignore_for_file: type=lint'));
      // Without this marker `dart format` rewraps the long path lines, so the
      // file would show up as changed on every format run.
      expect(src, contains('// dart format off'));
      expect(src, contains('class Assets {\n  Assets._();'));
      expect(
          src,
          contains('  /// `assets/images/logo.png` · 601.9 KB · 900x600 · 1 resolution variant\n'
              "  static const String imagesLogoPng = 'assets/images/logo.png';"));
      expect(
          src,
          contains('  /// `assets/icons/home.svg` · 1000 B · 24x24\n'
              "  static const String iconsHome = 'assets/icons/home.svg';"));
      expect(src, contains('  static const List<String> all = [\n    gifGif2,\n'));
      expect(src, isNot(contains('FontFamily')));
    });

    test('the example shows a widget that can really render the asset', () {
      // A raster image is preferred (a GIF is one), not the SVG that sorts near it.
      expect(code.showcase!.path, 'assets/GIF/gif2.gif');
      expect(code.example, 'Image.asset(Assets.gifGif2)');
      expect(code.source, contains('/// Example: `Image.asset(Assets.gifGif2)`'));

      final svgOnly =
          AssetCodeGenerator(const AssetHelperConfig()).generate([asset('assets/icons/home.svg')]);
      expect(svgOnly.example, 'SvgPicture.asset(Assets.iconsHome)');

      final dataOnly = AssetCodeGenerator(const AssetHelperConfig()).generate([asset('assets/data/en.json')]);
      expect(dataOnly.example, 'rootBundle.loadString(Assets.dataEn)');
    });

    test('comments can be turned off', () {
      final src = AssetCodeGenerator(const AssetHelperConfig(comments: false)).generate(sample).source;
      expect(src, isNot(contains('· ')));
      expect(src, contains("static const String iconsHome = 'assets/icons/home.svg';"));
    });

    test('custom class name', () {
      final out = AssetCodeGenerator(const AssetHelperConfig(className: 'R')).generate(sample);
      expect(out.symbols[sample[3]], 'R.iconsHome');
      expect(out.source, contains('class R {\n  R._();'));
    });

    test('package mode prefixes the paths, and does nothing without a name', () {
      final out = AssetCodeGenerator(const AssetHelperConfig(package: true), packageName: 'my_pkg')
          .generate([sample[3]]);
      expect(out.source, contains("= 'packages/my_pkg/assets/icons/home.svg';"));
      final noName = AssetCodeGenerator(const AssetHelperConfig(package: true)).generate([sample[3]]);
      expect(noName.source, contains("= 'assets/icons/home.svg';"));
    });

    test('empty project still produces a valid file', () {
      final src = AssetCodeGenerator(const AssetHelperConfig()).generate([]).source;
      expect(src, contains('class Assets {'));
      expect(src, contains('static const List<String> all = [\n  ];'));
      expect(src, contains('/// Example: `Image.asset(Assets.yourAsset)`'));
    });
  });

  group('nested style', () {
    final code = AssetCodeGenerator(const AssetHelperConfig(style: CodeStyle.nested)).generate(sample);

    test('dotted expressions per folder', () {
      expect(code.symbols[sample[0]], 'Assets.images.logoPng');
      expect(code.symbols[sample[1]], 'Assets.images.logoSvg');
      expect(code.symbols[sample[2]], 'Assets.images.placeholder.noData');
      expect(code.symbols[sample[3]], 'Assets.icons.home');
      expect(code.symbols[sample[4]], 'Assets.icons.defaultPng');
      expect(code.symbols[sample[5]], 'Assets.readme');
      expect(code.symbols[sample[6]], 'Assets.images.outside');
      expect(code.symbols[sample[7]], 'Assets.gif.gif2');
    });

    test('emits one class per folder with values lists', () {
      final src = code.source;
      expect(src, contains('class Assets {\n  Assets._();\n'));
      expect(src, contains('  static const \$AssetsImages images = \$AssetsImages();'));
      expect(src, contains("  static const String readme = 'assets/readme.txt';"));
      expect(src, contains('class \$AssetsImages {\n  const \$AssetsImages();'));
      expect(
          src,
          contains('  \$AssetsImagesPlaceholder get placeholder => '
              'const \$AssetsImagesPlaceholder();'));
      expect(src, contains("  String get logoPng => 'assets/images/logo.png';"));
      expect(src, contains('  List<String> get values => [logoPng, logoSvg, outside];'));
      expect(src, contains('class \$AssetsImagesPlaceholder {'));
      expect(src, contains("  static const List<String> all = [\n    'assets/GIF/gif2.gif',"));
    });

    test('a file named like a sibling folder gets the extension suffix', () {
      final out = AssetCodeGenerator(const AssetHelperConfig(style: CodeStyle.nested)).generate([
        asset('assets/images/icons.png'),
        asset('assets/images/icons/a.png'),
      ]);
      expect(out.symbols.values, containsAll(['Assets.images.iconsPng', 'Assets.images.icons.a']));
    });

    test('folder paths that camel-case to the same class name stay distinct', () {
      final out = AssetCodeGenerator(const AssetHelperConfig(style: CodeStyle.nested)).generate([
        asset('assets/foo/bar/one.png'),
        asset('assets/foo_bar/two.png'),
        asset('assets/images/icons/home.png'),
        asset('assets/images_icons/x.png'),
      ]);
      final classNames =
          RegExp(r'^class (\S+) \{', multiLine: true).allMatches(out.source).map((m) => m[1]).toList();
      expect(classNames.toSet().length, classNames.length, reason: out.source);
      expect(out.symbols.values.toSet().length, 4);
    });
  });

  group('legacy style', () {
    test('reproduces v1.0.6 names', () {
      final code = AssetCodeGenerator(const AssetHelperConfig(style: CodeStyle.legacy)).generate([
        asset('assets/GIF/gif2.gif'),
        asset('assets/icons/Academic_year.png'),
        asset('assets/fonts/bariol/bariol_bold-webfont.ttf'),
        asset('assets/icons/img.png'),
        asset('assets/images/img.png'),
      ]);
      expect(code.symbols.values, [
        'Assets.gIFGif2GIF',
        'Assets.bariolBariolBoldWebfontTTF',
        'Assets.iconsAcademicYearPNG',
        'Assets.iconsImgPNG',
        'Assets.imagesImgPNG',
      ]);
      expect(code.source, contains("static const String gIFGif2GIF = 'assets/GIF/gif2.gif';"));
    });

    test('every one of the 91 names published by 1.0.6 still matches', () {
      final assets = legacyNamesOf106.keys.map((path) => asset(path)).toList();
      final code = AssetCodeGenerator(const AssetHelperConfig(style: CodeStyle.legacy)).generate(assets);
      final produced = {for (final e in code.symbols.entries) e.key.path: e.value.split('.').last};
      expect(produced.length, 91);
      for (final entry in legacyNamesOf106.entries) {
        expect(produced[entry.key], entry.value, reason: entry.key);
      }
    });

    test('a name starting with a symbol does not become a private member', () {
      final code = AssetCodeGenerator(const AssetHelperConfig(style: CodeStyle.legacy)).generate([
        asset('assets/@2x/at.png'),
        asset('assets/images/-dash.png'),
      ]);
      for (final symbol in code.symbols.values) {
        expect(symbol, isNot(contains('._')), reason: symbol);
      }
    });
  });

  group('names that are hard to turn into identifiers', () {
    test('quotes, dollars and backslashes are escaped, not emitted raw', () {
      final code = AssetCodeGenerator(const AssetHelperConfig(), fonts: const [
        FontEntry("O'Neil", ['assets/fonts/o.ttf']),
        FontEntry(r'Font$Awesome', ['assets/fonts/fa.ttf']),
      ]).generate([
        asset(r'assets/images/$logo.png'),
        asset("assets/images/it's.png"),
        asset(r'assets/images/back\slash.png'),
      ]);
      expect(code.source, contains(r"\$logo.png'"));
      expect(code.source, contains(r"it\'s.png'"));
      expect(code.source, contains(r"back\\slash.png'"));
      expect(code.source, contains(r"= 'O\'Neil';"));
      expect(code.source, contains(r"= 'Font\$Awesome';"));
    });

    test('names with no ASCII letters fall back to assetN, never to the extension', () {
      final code = AssetCodeGenerator(const AssetHelperConfig()).generate([
        asset('assets/日本/中文.png'),
        asset('assets/日本/日本.png'),
      ]);
      for (final symbol in code.symbols.values) {
        expect(symbol, isNot('Assets.png'));
        expect(symbol, startsWith('Assets.asset'));
      }
      expect(code.symbols.values.toSet().length, 2);
    });
  });

  group('fonts', () {
    test('FontFamily class from pubspec fonts', () {
      final gen = AssetCodeGenerator(
        const AssetHelperConfig(),
        fonts: const [
          FontEntry('Bariol', ['assets/fonts/bariol_regular.ttf', 'assets/fonts/bariol_bold.ttf']),
          FontEntry('Open Sans', ['assets/fonts/OpenSans.ttf']),
        ],
      );
      final code = gen.generate([]);
      expect(code.fontSymbols, {'Bariol': 'FontFamily.bariol', 'Open Sans': 'FontFamily.openSans'});
      expect(
          code.source,
          contains('  /// 2 files: bariol_regular.ttf, bariol_bold.ttf\n'
              "  static const String bariol = 'Bariol';"));
      expect(code.source, contains("static const String openSans = 'Open Sans';"));
      expect(code.source, contains('TextStyle(fontFamily: FontFamily.bariol)'));
    });

    test('fonts: false suppresses the class', () {
      final gen =
          AssetCodeGenerator(const AssetHelperConfig(fonts: false), fonts: const [FontEntry('X', [])]);
      expect(gen.generate([]).source, isNot(contains('FontFamily')));
    });
  });

  // `// dart format off` is only honoured from language version 3.7 on, so on
  // the older SDKs this package supports the file has to already be what the
  // formatter would write -- hence the blank line the generator puts before
  // every doc comment. There it still rewraps a declaration longer than the
  // page width, which is what the marker stops from 3.7 on, so the older run
  // uses paths that fit. dart format reads the version from package_config.
  const shortPaths = ['assets/icons/home.svg', 'assets/images/logo.png'];
  for (final (languageVersion, paths) in [
    ('3.2', shortPaths),
    ('3.7', null),
  ]) {
    test('dart format leaves the generated file alone (language version $languageVersion)', () async {
      final tmp = Directory.systemTemp.createTempSync('ah_fmt_');
      try {
        File(p.join(tmp.path, 'pubspec.yaml'))
            .writeAsStringSync('name: fmt_check\nenvironment:\n  sdk: ^$languageVersion.0\n');
        File(p.join(tmp.path, '.dart_tool', 'package_config.json'))
          ..createSync(recursive: true)
          ..writeAsStringSync(jsonEncode({
            'configVersion': 2,
            'packages': [
              {
                'name': 'fmt_check',
                'rootUri': '../',
                'packageUri': 'lib/',
                'languageVersion': languageVersion,
              },
            ],
          }));
        final assets = paths == null ? sample : [for (final path in paths) asset(path)];
        for (final style in CodeStyle.values) {
          final source = AssetCodeGenerator(
            AssetHelperConfig(style: style),
            fonts: const [
              FontEntry('Bariol', ['assets/fonts/bariol/bariol_regular-webfont.ttf']),
            ],
          ).generate(assets).source;
          final file = File(p.join(tmp.path, 'lib', 'assets.gen.dart'))
            ..createSync(recursive: true)
            ..writeAsStringSync(source);
          final result = await Process.run('dart', ['format', file.path]);
          expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
          expect(file.readAsStringSync(), source, reason: 'style: ${style.name}');
        }
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });
  }

  test('generated code compiles for every style, including awkward names', () async {
    final nasty = [
      ...sample,
      asset(r'assets/images/$logo.png'),
      asset("assets/images/it's.png"),
      asset(r'assets/images/back\slash.png'),
      asset('assets/images/1st_place.png'),
      asset('assets/default/new.png'),
      asset('assets/foo/bar/one.png'),
      asset('assets/foo_bar/two.png'),
      asset('assets/日本/中文.png'),
      asset('assets/values/all.png'),
    ];
    const fonts = [
      FontEntry("O'Neil", ['assets/fonts/o.ttf']),
      FontEntry(r'Font$Awesome', ['assets/fonts/fa.ttf']),
    ];
    final files = <String, String>{};
    for (final style in CodeStyle.values) {
      files['${style.name}.dart'] = AssetCodeGenerator(AssetHelperConfig(style: style), fonts: fonts)
          .generate(nasty)
          .source
          // One file per style, so the FontFamily class needs a unique name.
          .replaceAll('FontFamily', 'FontFamily${style.name}')
          .replaceAll('class Assets ', 'class Assets${style.name} ')
          .replaceAll('Assets._()', 'Assets${style.name}._()')
          .replaceAll(r'$Assets', '\$Assets${style.name}');
    }
    expect(await analyzeGenerated(files), isEmpty);
  });
}
