import 'package:asset_helper/src/dart_strings.dart';
import 'package:test/test.dart';

void main() {
  List<String> contents(String source) => findStringLiterals(source).map((l) => l.content).toList();

  test('finds plain literals of both quote kinds', () {
    expect(contents("const a = 'one'; const b = \"two\";"), ['one', 'two']);
  });

  test('a quoted path inside another string is not a literal of its own', () {
    final literals = findStringLiterals('const m = "could not load \'assets/a.png\' from the bundle";');
    expect(literals, hasLength(1));
    expect(literals.single.content, "could not load 'assets/a.png' from the bundle");
  });

  test('raw and triple-quoted strings are marked, not rewritable', () {
    final literals = findStringLiterals("""
const r = r'assets/a.png';
const t = '''assets/b.png''';
const d = \"\"\"assets/c.png\"\"\";
""");
    expect(literals.map((l) => l.content), ['assets/a.png', 'assets/b.png', 'assets/c.png']);
    expect(literals[0].isRaw, isTrue);
    expect(literals[0].isPlain, isFalse);
    expect(literals[1].isTriple, isTrue);
    expect(literals[1].isPlain, isFalse);
    expect(literals[2].isTriple, isTrue);
  });

  test('interpolation is detected, and raw strings never interpolate', () {
    final literals = findStringLiterals(r"""
const a = 'assets/$name.png';
const b = r'assets/$name.png';
""");
    expect(literals[0].hasInterpolation, isTrue);
    expect(literals[0].isPlain, isFalse);
    expect(literals[1].hasInterpolation, isFalse);
  });

  test('comments are skipped', () {
    expect(contents("""
// const a = 'in a line comment';
/* const b = 'in a block comment'; /* nested */ still a comment */
const c = 'real';
"""), ['real']);
  });

  test('escapes do not end a literal', () {
    expect(contents(r"const a = 'it\'s here'; const b = 'back\\slash';"), [r"it\'s here", r'back\\slash']);
  });

  test('a triple-quoted string may contain quotes and newlines', () {
    expect(contents("const a = '''line one\n'quoted'\nline two''';"), ["line one\n'quoted'\nline two"]);
  });

  test('offsets point at the whole literal, including the r prefix', () {
    const source = "const a = r'x';";
    final literal = findStringLiterals(source).single;
    expect(source.substring(literal.start, literal.end), "r'x'");
  });

  group('maskStringsAndComments', () {
    test('blanks comment and literal text but keeps every offset and line', () {
      const source = "const a = 'hello'; // part of the header\nconst b = 2;";
      final masked = maskStringsAndComments(source);
      expect(masked.length, source.length);
      expect(masked.split('\n').length, source.split('\n').length);
      expect(masked, isNot(contains('hello')));
      expect(masked, isNot(contains('part of')));
      expect(masked, contains('const a = '));
      expect(masked, contains('const b = 2;'));
    });

    test('a directive that only looks like one is masked away', () {
      const source = '''
const help = \'\'\'
part of the screen is the header
\'\'\';
''';
      expect(RegExp(r'^\s*part\s+of\b', multiLine: true).hasMatch(source), isTrue);
      expect(RegExp(r'^\s*part\s+of\b', multiLine: true).hasMatch(maskStringsAndComments(source)), isFalse);
    });

    test('a real directive survives masking', () {
      const source = "part of 'main.dart';\nfinal a = 'x';";
      expect(RegExp(r'^\s*part\s+of\b', multiLine: true).hasMatch(maskStringsAndComments(source)), isTrue);
    });
  });

  test('an unterminated literal does not swallow the rest of the file', () {
    final literals = findStringLiterals("const a = 'oops\nconst b = 'fine';");
    expect(literals.map((l) => l.content), contains('fine'));
  });
}
