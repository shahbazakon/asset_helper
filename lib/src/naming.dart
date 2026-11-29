/// Dart identifier generation for asset names.
library;

/// Dart reserved words and built-in identifiers that cannot (or should not) be
/// used as member names, plus `Object` members that would clash inside a
/// generated class.
const Set<String> dartReservedWords = {
  // Reserved words.
  'assert', 'break', 'case', 'catch', 'class', 'const', 'continue', 'default',
  'do', 'else', 'enum', 'extends', 'false', 'final', 'finally', 'for', 'if',
  'in', 'is', 'new', 'null', 'rethrow', 'return', 'super', 'switch', 'this',
  'throw', 'true', 'try', 'var', 'void', 'while', 'with',
  // Built-in identifiers and contextual keywords.
  'abstract', 'as', 'async', 'await', 'base', 'covariant', 'deferred',
  'dynamic', 'export', 'extension', 'external', 'factory', 'Function', 'get',
  'hide', 'implements', 'import', 'interface', 'late', 'library', 'mixin', 'of',
  'on', 'operator', 'part', 'required', 'sealed', 'set', 'show', 'static',
  'sync', 'typedef', 'when', 'yield',
  // Members every Dart object has; a static or getter with the same name
  // would not compile.
  'hashCode', 'runtimeType', 'toString', 'noSuchMethod',
  // Names the generator uses itself.
  'values', 'all',
};

final RegExp _nonAlnum = RegExp(r'[^A-Za-z0-9]+');
final RegExp _lowerUpper = RegExp(r'([a-z0-9])([A-Z])');
final RegExp _upperRun = RegExp(r'([A-Z]+)([A-Z][a-z])');

/// Splits `background-image`, `background_image`, `backgroundImage`,
/// `Background Image` and `ARVRContent` into lower-case words.
List<String> splitWords(String input) {
  final spaced = input
      .replaceAllMapped(_upperRun, (m) => '${m[1]} ${m[2]}')
      .replaceAllMapped(_lowerUpper, (m) => '${m[1]} ${m[2]}')
      .replaceAll(_nonAlnum, ' ');
  return spaced.split(' ').where((w) => w.isNotEmpty).map((w) => w.toLowerCase()).toList();
}

/// `background-image` -> `backgroundImage`; with [upperFirst] -> `BackgroundImage`.
String camelCase(String input, {bool upperFirst = false}) {
  final words = splitWords(input);
  if (words.isEmpty) return '';
  final buffer = StringBuffer();
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if (i == 0 && !upperFirst) {
      buffer.write(w);
    } else {
      buffer.write(w[0].toUpperCase());
      buffer.write(w.substring(1));
    }
  }
  return buffer.toString();
}

/// Turns any string into a usable lower camel-case Dart identifier.
///
/// Empty results become `asset`; names starting with a digit get an `a`
/// prefix (`1st_place` -> `a1stPlace`), like FlutterGen does.
String toIdentifier(String input, {bool upperFirst = false}) {
  var id = camelCase(input, upperFirst: upperFirst);
  if (id.isEmpty) id = upperFirst ? 'Asset' : 'asset';
  if (RegExp(r'^[0-9]').hasMatch(id)) id = '${upperFirst ? 'A' : 'a'}$id';
  return id;
}

bool isReserved(String identifier) => dartReservedWords.contains(identifier);

/// Assigns a unique, non-reserved identifier to every key in [items].
///
/// [base] produces the preferred identifier, [withSuffix] the fallback that
/// appends a disambiguator (usually the file extension). Items whose preferred
/// identifier collides with another item, or is reserved, all receive the
/// suffixed form; anything still colliding gets a numeric suffix.
Map<T, String> uniqueIdentifiers<T>(
  Iterable<T> items, {
  required String Function(T) base,
  required String Function(T) withSuffix,
  Set<String> reserved = const {},
}) {
  final list = items.toList();
  final preferred = {for (final it in list) it: base(it)};
  final counts = <String, int>{};
  for (final id in preferred.values) {
    counts[id] = (counts[id] ?? 0) + 1;
  }
  bool blocked(String id) => isReserved(id) || reserved.contains(id);
  final result = <T, String>{};
  final taken = <String>{...reserved};
  for (final it in list) {
    var id = preferred[it]!;
    if (counts[id]! > 1 || blocked(id)) id = withSuffix(it);
    if (blocked(id)) id = '${id}_';
    var candidate = id;
    var n = 2;
    while (taken.contains(candidate)) {
      candidate = '$id$n';
      n++;
    }
    taken.add(candidate);
    result[it] = candidate;
  }
  return result;
}
