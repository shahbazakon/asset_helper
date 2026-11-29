import 'package:asset_helper/src/naming.dart';
import 'package:test/test.dart';

void main() {
  group('splitWords', () {
    test('handles snake, kebab, camel, spaces and acronyms', () {
      expect(splitWords('background-image'), ['background', 'image']);
      expect(splitWords('background_image'), ['background', 'image']);
      expect(splitWords('backgroundImage'), ['background', 'image']);
      expect(splitWords('Background Image'), ['background', 'image']);
      expect(splitWords('ARVRContent'), ['arvr', 'content']);
      expect(splitWords('Group1'), ['group1']);
      expect(splitWords('icon@2x'), ['icon', '2x']);
      expect(splitWords('café-latté'), ['caf', 'latt']);
    });
  });

  group('toIdentifier', () {
    test('produces lower camel case', () {
      expect(toIdentifier('background-image'), 'backgroundImage');
      expect(toIdentifier('splash_screen'), 'splashScreen');
      expect(toIdentifier('Academic_year'), 'academicYear');
      expect(toIdentifier('placeholder_no_Data'), 'placeholderNoData');
    });

    test('upper first', () {
      expect(toIdentifier('images', upperFirst: true), 'Images');
      expect(toIdentifier('GIF', upperFirst: true), 'Gif');
    });

    test('never starts with a digit and never is empty', () {
      expect(toIdentifier('1st_place'), 'a1stPlace');
      expect(toIdentifier('404'), 'a404');
      expect(toIdentifier('___'), 'asset');
      expect(toIdentifier('日本'), 'asset');
    });
  });

  group('uniqueIdentifiers', () {
    test('appends the suffix only when names collide', () {
      final ids = uniqueIdentifiers(
        ['logo.png', 'logo.svg', 'home.png'],
        base: (f) => toIdentifier(f.split('.').first),
        withSuffix: (f) => toIdentifier(f.replaceAll('.', ' ')),
      );
      expect(ids['logo.png'], 'logoPng');
      expect(ids['logo.svg'], 'logoSvg');
      expect(ids['home.png'], 'home');
    });

    test('reserved words get the suffix', () {
      final ids = uniqueIdentifiers(
        ['default.png', 'values.json', 'hashCode.txt', 'new.png'],
        base: (f) => toIdentifier(f.split('.').first),
        withSuffix: (f) => toIdentifier(f.replaceAll('.', ' ')),
      );
      expect(ids['default.png'], 'defaultPng');
      expect(ids['values.json'], 'valuesJson');
      expect(ids['hashCode.txt'], 'hashCodeTxt');
      expect(ids['new.png'], 'newPng');
    });

    test('still-colliding names get a numeric suffix', () {
      final ids = uniqueIdentifiers(
        ['Logo.png', 'logo.png', 'LOGO.png'],
        base: (f) => toIdentifier(f.split('.').first),
        withSuffix: (f) => toIdentifier(f.replaceAll('.', ' ')),
      );
      expect(ids.values.toSet().length, 3);
      expect(ids.values, containsAll(['logoPng', 'logoPng2', 'logoPng3']));
    });
  });
}
