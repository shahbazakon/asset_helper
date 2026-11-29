/// A string literal found in Dart source.
class DartStringLiteral {
  const DartStringLiteral({
    required this.start,
    required this.end,
    required this.content,
    required this.isRaw,
    required this.isTriple,
  });

  /// Offset of the first character of the literal (the `r` of a raw string).
  final int start;

  /// Offset just past the closing quote.
  final int end;

  /// The text between the quotes, exactly as written.
  final String content;

  /// `r'...'`: backslashes and `$` are literal, so it cannot be rewritten as
  /// an expression but it does reference whatever it spells.
  final bool isRaw;

  /// `'''...'''` or `"""..."""`.
  final bool isTriple;

  /// Whether the literal interpolates something, so its value is not fixed.
  bool get hasInterpolation => !isRaw && content.contains(r'$');

  /// Whether replacing the whole literal with an expression is safe.
  bool get isPlain => !isRaw && !isTriple && !hasInterpolation;
}

/// Finds every string literal in [source], skipping comments.
///
/// A regular expression cannot do this: it mistakes a quoted path *inside*
/// another string for a literal of its own, misses raw and triple-quoted
/// strings, and happily rewrites text in comments. `migrate` and the usage
/// scan both read code the user wrote, so they use this instead.
List<DartStringLiteral> findStringLiterals(String source) => _scan(source).literals;

/// Returns [source] with the contents of every comment and string literal
/// replaced by spaces, keeping every other character at its original offset.
///
/// Searching code for a directive has to ignore text that only looks like one:
/// a line beginning `part of` inside a help string is not a part directive.
String maskStringsAndComments(String source) {
  final scan = _scan(source);
  final buffer = List<String>.from(source.split(''));
  void blank(int start, int end) {
    for (var i = start; i < end && i < buffer.length; i++) {
      if (buffer[i] != '\n' && buffer[i] != '\r') buffer[i] = ' ';
    }
  }

  for (final c in scan.comments) {
    blank(c.$1, c.$2);
  }
  for (final l in scan.literals) {
    blank(l.start, l.end);
  }
  return buffer.join();
}

/// What one pass over the source found.
class _Scan {
  final List<DartStringLiteral> literals = [];

  /// (start, end) of each comment.
  final List<(int, int)> comments = [];
}

_Scan _scan(String source) {
  final result = _Scan();
  var i = 0;
  final length = source.length;

  bool startsWith(String token, int at) => source.startsWith(token, at);

  while (i < length) {
    final char = source[i];

    // Comments.
    if (startsWith('//', i)) {
      final newline = source.indexOf('\n', i);
      final end = newline == -1 ? length : newline;
      result.comments.add((i, end));
      i = newline == -1 ? length : newline + 1;
      continue;
    }
    if (startsWith('/*', i)) {
      final start = i;
      var depth = 1;
      i += 2;
      while (i < length && depth > 0) {
        if (startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      result.comments.add((start, i));
      continue;
    }

    final isRaw = (char == 'r') && i + 1 < length && (source[i + 1] == "'" || source[i + 1] == '"');
    if (char != "'" && char != '"' && !isRaw) {
      i++;
      continue;
    }

    final start = i;
    final quoteStart = isRaw ? i + 1 : i;
    final quote = source[quoteStart];
    final isTriple = startsWith(quote * 3, quoteStart);
    final delimiter = isTriple ? quote * 3 : quote;
    var cursor = quoteStart + delimiter.length;
    final contentStart = cursor;

    while (cursor < length) {
      if (!isRaw && source[cursor] == r'\') {
        cursor += 2;
        continue;
      }
      if (startsWith(delimiter, cursor)) break;
      // A single-quoted string cannot span lines; an unterminated one means the
      // source does not compile, so stop rather than swallow the rest of it.
      if (!isTriple && source[cursor] == '\n') break;
      cursor++;
    }
    if (cursor >= length || !startsWith(delimiter, cursor)) {
      i = contentStart;
      continue;
    }
    result.literals.add(DartStringLiteral(
      start: start,
      end: cursor + delimiter.length,
      content: source.substring(contentStart, cursor),
      isRaw: isRaw,
      isTriple: isTriple,
    ));
    i = cursor + delimiter.length;
  }
  return result;
}
