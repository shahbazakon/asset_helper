import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:asset_helper/src/asset.dart';
import 'package:asset_helper/src/backup.dart';
import 'package:asset_helper/src/config.dart';
import 'package:asset_helper/src/optimizer.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  Asset write(String rel, List<int> bytes, {List<String> variants = const []}) {
    final f = File(p.join(tmp.path, rel))..createSync(recursive: true);
    f.writeAsBytesSync(bytes);
    return Asset(path: rel, absolutePath: f.path, size: bytes.length, variants: variants);
  }

  OptimizeJob job(Asset asset, OptimizeConfig config) =>
      OptimizeJob.forAsset(asset, config, projectRoot: tmp.path);

  /// 120x120 with four flat colors: a palette PNG is lossless and much smaller
  /// than the truecolor encoding at level 0 we start from.
  img.Image flatImage() {
    final im = img.Image(width: 120, height: 120, numChannels: 4);
    for (final px in im) {
      final q = (px.x ~/ 60) + 2 * (px.y ~/ 60);
      px
        ..r = [255, 0, 0, 255][q]
        ..g = [0, 255, 0, 255][q]
        ..b = [0, 0, 255, 0][q]
        ..a = q == 3 ? 128 : 255;
    }
    return im;
  }

  /// Smooth gradient: lossless PNG filters compress it very well.
  img.Image gradientImage() {
    final im = img.Image(width: 160, height: 120);
    for (final px in im) {
      px
        ..r = px.x * 255 ~/ 159
        ..g = px.y * 255 ~/ 119
        ..b = (px.x + px.y) % 256;
    }
    return im;
  }

  /// Photo-like: thousands of colors with noise, so lossless PNG barely shrinks
  /// while quantization and lossy WebP shrink it a lot.
  img.Image noisyImage() {
    final rng = math.Random(42);
    final im = img.Image(width: 160, height: 120);
    for (final px in im) {
      px
        ..r = (px.x * 255 ~/ 159 + rng.nextInt(64) - 32).clamp(0, 255)
        ..g = (px.y * 255 ~/ 119 + rng.nextInt(64) - 32).clamp(0, 255)
        ..b = rng.nextInt(256);
    }
    return im;
  }

  setUp(() => tmp = Directory.systemTemp.createTempSync('ah_opt_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('flat PNG becomes a lossless palette PNG and decodes to identical pixels', () {
    final src = flatImage();
    final asset = write('assets/flat.png', img.encodePng(src, level: 0));
    final r = optimizeFile(job(asset, const OptimizeConfig()));
    expect(r.hasGain, isTrue, reason: r.note);
    expect(r.action, 'PNG palette (lossless)');
    expect(r.lossy, isFalse);
    expect(r.newPath, isNull);
    final back = img.decodePng(r.bytes!)!;
    expect(back.width, 120);
    for (final px in src) {
      final o = back.getPixel(px.x, px.y);
      expect([o.r, o.g, o.b, o.a], [px.r, px.g, px.b, px.a]);
    }
  });

  test('a grayscale PNG is never palette-converted into a red-tinted copy', () {
    final gray = img.Image(width: 64, height: 64, numChannels: 1);
    for (final px in gray) {
      px.r = (px.x * 4) % 256;
    }
    final asset = write('assets/gray.png', img.encodePng(gray, level: 0));
    final r = optimizeFile(job(asset, const OptimizeConfig()));
    // The palette path keys colours off r/g/b, which a 1-channel image does not
    // have, so it must not be offered at all.
    expect(r.action, anyOf(isNull, 'PNG recompress'));
    if (r.hasGain) {
      final back = img.decodePng(r.bytes!)!;
      expect(back.numChannels, gray.numChannels);
      for (final px in gray) {
        final o = back.getPixel(px.x, px.y);
        expect([o.r, o.g, o.b], [px.r, px.g, px.b], reason: 'grey must stay grey');
      }
    }
  });

  test('smooth gradient PNG: lossless recompress wins, nothing lossy is done by default', () {
    final asset = write('assets/gradient.png', img.encodePng(gradientImage(), level: 0));
    final r = optimizeFile(job(asset, const OptimizeConfig()));
    expect(r.hasGain, isTrue);
    expect(r.lossy, isFalse);
    expect(r.action, 'PNG recompress');
  });

  test('noisy PNG: untouched by default, quantized with --lossy', () {
    final asset = write('assets/noise.png', img.encodePng(noisyImage(), level: 9));
    final lossless = optimizeFile(job(asset, const OptimizeConfig()));
    expect(lossless.hasGain, isFalse);
    expect(lossless.note, 'already optimized');

    final lossy = optimizeFile(job(asset, const OptimizeConfig(lossy: true)));
    expect(lossy.hasGain, isTrue);
    expect(lossy.action, 'PNG quantize to 256 colors');
    expect(lossy.lossy, isTrue);
    expect(lossy.after, lessThan(asset.size ~/ 2));
  });

  group('WebP conversion', () {
    test('renames the file when WebP is the smallest candidate', () {
      final asset = write('assets/photo.png', img.encodePng(noisyImage(), level: 9));
      final r = optimizeFile(job(asset, const OptimizeConfig(webp: true, lossy: true, quality: 75)));
      expect(r.hasGain, isTrue);
      expect(r.action, 'WebP quality 75');
      expect(r.newPath, 'assets/photo.webp');
      expect(r.lossy, isTrue);
    });

    test('a JPEG can convert to WebP without --lossy when that is really smaller', () {
      // Flat artwork saved as JPEG: lossless WebP beats it by a wide margin.
      final asset = write('assets/art.jpg', img.encodeJpg(flatImage(), quality: 100));
      final r = optimizeFile(job(asset, const OptimizeConfig(webp: true)));
      expect(r.hasGain, isTrue, reason: r.note);
      expect(r.action, 'WebP lossless');
      expect(r.newPath, 'assets/art.webp');
      expect(r.lossy, isFalse);
    });

    test('never overwrites a .webp the user already has', () {
      final mine = img.encodeWebP(flatImage());
      write('assets/photo.webp', mine);
      final asset = write('assets/photo.png', img.encodePng(noisyImage(), level: 9));
      final r = optimizeFile(job(asset, const OptimizeConfig(webp: true)));
      expect(r.newPath, isNull);
      expect(r.note, contains('assets/photo.webp already exists'));
      // Even with another candidate available, the rename never happens.
      final lossy = optimizeFile(job(asset, const OptimizeConfig(webp: true, lossy: true)));
      expect(lossy.newPath, isNull);
      applyOptimizations(tmp.path, [lossy]);
      expect(File(p.join(tmp.path, 'assets/photo.webp')).readAsBytesSync(), mine);
      expect(File(p.join(tmp.path, 'assets/photo.png')).existsSync(), isTrue);
    });

    test('an asset with resolution variants keeps its extension', () {
      final asset = write('assets/images/logo.png', img.encodePng(noisyImage(), level: 9),
          variants: ['assets/images/2.0x/logo.png']);
      final r = optimizeFile(job(asset, const OptimizeConfig(webp: true)));
      expect(r.newPath, isNull);
      expect(r.note, contains('2.0x/3.0x variants'));
      // Renaming the 1x file would orphan the variants, so it never happens.
      expect(optimizeFile(job(asset, const OptimizeConfig(webp: true, lossy: true))).newPath, isNull);
    });

    test('two files that would become the same .webp: only one wins', () async {
      final png = write('assets/b.png', img.encodePng(noisyImage(), level: 9));
      final jpg = write('assets/b.jpg', img.encodeJpg(noisyImage(), quality: 100));
      final results = await planOptimizations(
        [png, jpg],
        const OptimizeConfig(webp: true, lossy: true),
        projectRoot: tmp.path,
        concurrency: 2,
      );
      final converting = results.where((r) => r.newPath == 'assets/b.webp').toList();
      expect(converting, hasLength(1));
      final skipped = results.firstWhere((r) => r.newPath == null);
      expect(skipped.note, contains('also converts to assets/b.webp'));

      applyOptimizations(tmp.path, results);
      expect(File(p.join(tmp.path, 'assets/b.webp')).existsSync(), isTrue);
      // Exactly one source was consumed; the other is still there.
      final left = [png.path, jpg.path].where((f) => File(p.join(tmp.path, f)).existsSync());
      expect(left, hasLength(1));
    });
  });

  test('a non-UTF-8 text asset is left byte-identical instead of being mangled', () {
    final latin = <int>[];
    latin.addAll('<?xml version="1.0" encoding="ISO-8859-1"?>\n'.codeUnits);
    latin.addAll('<!-- ${'padding ' * 300} -->\n'.codeUnits);
    latin.addAll('<svg xmlns="http://www.w3.org/2000/svg"><desc>caf'.codeUnits);
    latin.add(0xE9); // é in latin-1, not valid UTF-8
    latin.addAll('</desc></svg>'.codeUnits);
    final asset = write('assets/latin.svg', latin);
    final r = optimizeFile(job(asset, const OptimizeConfig()));
    expect(r.hasGain, isFalse);
    expect(r.note, contains('not UTF-8'));
  });

  test('two files targeting one .webp always lose the same one', () async {
    // Identical content means identical savings, so only a tie-break keeps the
    // outcome stable across runs.
    final bytes = img.encodePng(noisyImage(), level: 9);
    final a = write('assets/same.png', bytes);
    final b = write('assets/same.jpeg', bytes);
    final winners = <String>{};
    for (var i = 0; i < 3; i++) {
      final results = await planOptimizations([a, b], const OptimizeConfig(webp: true, lossy: true),
          projectRoot: tmp.path, concurrency: 2);
      winners.add(results.firstWhere((r) => r.newPath != null).path);
    }
    expect(winners, hasLength(1));
  });

  test('max_dimension downsizes and marks the result lossy; zero means off', () {
    final asset = write('assets/big.png', img.encodePng(gradientImage(), level: 0));
    final r = optimizeFile(job(asset, const OptimizeConfig(maxDimension: 80)));
    expect(r.hasGain, isTrue);
    expect(r.lossy, isTrue);
    expect(r.action, contains('resize to 80x60'));
    expect(img.decodePng(r.bytes!)!.width, 80);

    final zero = optimizeFile(job(asset, const OptimizeConfig(maxDimension: 0)));
    expect(zero.action, isNot(contains('resize')));
  });

  group('JPEG', () {
    test('is skipped unless lossy', () {
      final asset = write('assets/photo.jpg', img.encodeJpg(gradientImage(), quality: 100));
      final skipped = optimizeFile(job(asset, const OptimizeConfig()));
      expect(skipped.hasGain, isFalse);
      expect(skipped.note, contains('--lossy'));
      final lossy = optimizeFile(job(asset, const OptimizeConfig(lossy: true, quality: 60)));
      expect(lossy.hasGain, isTrue);
      expect(lossy.action, 'JPEG quality 60');
    });

    test('a photo with an EXIF orientation is left alone, so it cannot come out rotated', () {
      final bytes = img.encodeJpg(gradientImage(), quality: 100);
      final withExif = _withOrientation(bytes, 6);
      expect(jpegOrientation(withExif), 6);
      final asset = write('assets/rotated.jpg', withExif);
      final r = optimizeFile(job(asset, const OptimizeConfig(lossy: true)));
      expect(r.hasGain, isFalse);
      expect(r.note, contains('EXIF orientation 6'));

      // Orientation 1 is the default and needs no protection.
      final upright = write('assets/upright.jpg', _withOrientation(bytes, 1));
      expect(jpegOrientation(File(upright.absolutePath).readAsBytesSync()), 1);
      expect(optimizeFile(job(upright, const OptimizeConfig(lossy: true))).hasGain, isTrue);
    });

    test('fill bytes before the EXIF segment do not hide the orientation', () {
      final bytes = img.encodeJpg(gradientImage(), quality: 100);
      final withExif = _withOrientation(bytes, 6);
      // JPEG allows any number of 0xFF fill bytes before a marker.
      final padded = Uint8List.fromList([withExif[0], withExif[1], 0xFF, 0xFF, ...withExif.skip(2)]);
      expect(jpegOrientation(padded), 6);
      final asset = write('assets/padded.jpg', padded);
      expect(
          optimizeFile(job(asset, const OptimizeConfig(lossy: true))).note, contains('EXIF orientation 6'));
    });

    test('a plain JPEG without EXIF reports no orientation', () {
      expect(jpegOrientation(img.encodeJpg(gradientImage(), quality: 90)), isNull);
      expect(jpegOrientation(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });

  test('animated GIF and existing WebP are never touched', () {
    final anim = img.Image(width: 8, height: 8)..addFrame(img.Image(width: 8, height: 8));
    final gif = write('assets/anim.gif', img.encodeGif(anim));
    expect(optimizeFile(job(gif, const OptimizeConfig(lossy: true))).note, 'animated GIF');
    final webp = write('assets/x.webp', img.encodeWebP(flatImage()));
    expect(optimizeFile(job(webp, const OptimizeConfig(lossy: true, webp: true))).note, 'already WebP');
  });

  group('SVG minify', () {
    test('removes comments, metadata and the DOCTYPE', () {
      final junk = 'x' * 1500;
      final svg = '''<?xml version="1.0"?>
<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
<!-- Exported by a design tool -->
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">
  <metadata>
    <rdf:RDF xmlns:rdf="x">$junk</rdf:RDF>
  </metadata>
  <path d="M0 0h24v24H0z" fill="none"/>
</svg>
''';
      final asset = write('assets/icon.svg', svg.codeUnits);
      final r = optimizeFile(job(asset, const OptimizeConfig()));
      expect(r.hasGain, isTrue);
      final out = String.fromCharCodes(r.bytes!);
      expect(out, isNot(contains('<!--')));
      expect(out, isNot(contains('metadata')));
      expect(out, isNot(contains('DOCTYPE')));
      expect(out, contains('<path d="M0 0h24v24H0z" fill="none"/>'));
    });

    test('a DOCTYPE with an internal subset keeps the file well formed', () {
      final svg = '''<?xml version="1.0"?>
<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "svg11.dtd" [
\t<!ENTITY ns_flows "http://ns.adobe.com/Flows/1.0/">
\t<!ENTITY ns_extend "http://ns.adobe.com/Extensibility/1.0/">
]>
<!-- ${'c' * 2000} -->
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">
  <path d="M0 0h24v24H0z"/>
</svg>
''';
      final asset = write('assets/ai.svg', svg.codeUnits);
      final r = optimizeFile(job(asset, const OptimizeConfig()));
      final out = r.hasGain ? String.fromCharCodes(r.bytes!) : svg;
      expect(out, isNot(contains('<!ENTITY')));
      expect(out, isNot(contains(']>')));
      expect(out, startsWith('<?xml'));
      expect(out, contains('<svg'));
    });

    test('a file that uses XML entities is left alone, and says why', () {
      final svg = '<!DOCTYPE svg [ <!ENTITY cr "&#13;"> ]>\n'
          '<svg xmlns="http://www.w3.org/2000/svg"><text>&cr;${'y' * 2000}</text></svg>';
      final asset = write('assets/entity.svg', svg.codeUnits);
      final r = optimizeFile(job(asset, const OptimizeConfig()));
      expect(r.hasGain, isFalse);
      // "could not parse" would send the user looking for a broken file.
      expect(r.note, 'uses XML entities; left as it is');
    });

    test('whitespace inside text elements is preserved, because SVG renders it', () {
      final svg = '<svg xmlns="http://www.w3.org/2000/svg">\n'
          '  <!-- ${'c' * 2000} -->\n'
          '  <text>\n    <tspan>Hello</tspan>\n    <tspan>World</tspan>\n  </text>\n'
          '  <rect x="0"/>\n</svg>';
      final asset = write('assets/text.svg', svg.codeUnits);
      final r = optimizeFile(job(asset, const OptimizeConfig()));
      expect(r.hasGain, isTrue);
      final out = String.fromCharCodes(r.bytes!);
      expect(out, contains('<tspan>Hello</tspan>\n    <tspan>World</tspan>'));
      expect(out, isNot(contains('<!--')));
      expect(out, contains('<rect x="0"/>'));
    });

    test('xml:space="preserve" switches minification off entirely', () {
      final svg = '<svg xmlns="http://www.w3.org/2000/svg" xml:space="preserve">'
          '<!-- ${'c' * 2000} --><text> spaced </text></svg>';
      final asset = write('assets/preserve.svg', svg.codeUnits);
      final r = optimizeFile(job(asset, const OptimizeConfig()));
      expect(r.hasGain, isFalse);
      expect(r.note, 'xml:space="preserve"; left as it is');
    });
  });

  test('JSON is minified; broken JSON is skipped', () {
    final padding = ' ' * 2000;
    final jsonAsset =
        write('assets/anim.json', '{\n  "v": "5.5",\n  "layers": [ 1, 2, 3 ]$padding\n}\n'.codeUnits);
    final j = optimizeFile(job(jsonAsset, const OptimizeConfig()));
    expect(String.fromCharCodes(j.bytes!), '{"v":"5.5","layers":[1,2,3]}');

    final bad = write('assets/bad.json', '{ nope '.codeUnits);
    expect(optimizeFile(job(bad, const OptimizeConfig())).note, 'not valid JSON; left as it is');
  });

  test('planOptimizations runs in isolates and applyOptimizations writes with backup', () async {
    final a = write('assets/flat.png', img.encodePng(flatImage(), level: 0));
    final b = write('assets/photo.png', img.encodePng(noisyImage(), level: 9));
    final c = write('assets/font.ttf', List.filled(100, 0));
    final results = await planOptimizations(
      [a, b, c],
      const OptimizeConfig(webp: true, lossy: true),
      projectRoot: tmp.path,
      concurrency: 2,
    );
    expect(results.length, 2); // ttf is not optimizable
    expect(results.first.saved, greaterThanOrEqualTo(results.last.saved));
    expect(results.every((r) => r.hasGain), isTrue);

    final backup = Backup.create(tmp.path, label: 'optimize --apply');
    final summary = applyOptimizations(tmp.path, results, backup: backup);
    expect(summary.filesChanged, 2);
    expect(summary.bytesSaved, results.fold(0, (s, r) => s + r.saved));
    expect(summary.renamed, containsPair('assets/photo.png', 'assets/photo.webp'));
    expect(File(p.join(tmp.path, 'assets/photo.webp')).existsSync(), isTrue);
    expect(File(p.join(tmp.path, 'assets/photo.png')).existsSync(), isFalse);
    expect(File(p.join(backup.directory, 'assets/photo.png')).lengthSync(), b.size);
    expect(File(p.join(backup.directory, 'assets/flat.png')).lengthSync(), a.size);
    expect(backup.created, contains('assets/photo.webp'));

    final restored = Backup.latest(tmp.path)!.restore();
    expect(restored, 2);
    expect(File(p.join(tmp.path, 'assets/photo.png')).lengthSync(), b.size);
    expect(File(p.join(tmp.path, 'assets/photo.webp')).existsSync(), isFalse);
    expect(File(a.absolutePath).lengthSync(), a.size);
  });

  test('uniqueColors stops at the limit and samePixels compares exactly', () {
    expect(uniqueColors(flatImage())!.length, 4);
    expect(uniqueColors(gradientImage(), limit: 256), isNull);
    final flat = flatImage();
    expect(samePixels(flat, toPaletteImage(flat, uniqueColors(flat)!)), isTrue);
    expect(samePixels(flat, gradientImage()), isFalse);
  });
}

/// Wraps [jpeg] in an APP1 Exif segment carrying [orientation].
Uint8List _withOrientation(Uint8List jpeg, int orientation) {
  // Little-endian TIFF with one IFD entry: Orientation (0x0112), SHORT, 1.
  final tiff = <int>[
    0x49, 0x49, 0x2A, 0x00, // "II", magic
    0x08, 0x00, 0x00, 0x00, // IFD0 at offset 8
    0x01, 0x00, // one entry
    0x12, 0x01, // tag 0x0112
    0x03, 0x00, // type SHORT
    0x01, 0x00, 0x00, 0x00, // count 1
    orientation, 0x00, 0x00, 0x00, // value
    0x00, 0x00, 0x00, 0x00, // next IFD: none
  ];
  final payload = <int>[...'Exif'.codeUnits, 0x00, 0x00, ...tiff];
  final length = payload.length + 2;
  return Uint8List.fromList([
    jpeg[0], jpeg[1], // SOI
    0xFF, 0xE1, (length >> 8) & 0xFF, length & 0xFF,
    ...payload,
    ...jpeg.skip(2),
  ]);
}
