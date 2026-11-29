import 'dart:io';

/// Console output with optional ANSI colour. All commands print through this
/// so tests can capture output and `--quiet` / `--no-color` behave uniformly.
class Printer {
  Printer({
    StringSink? out,
    StringSink? err,
    bool? color,
    bool? ascii,
    this.quiet = false,
    this.verbose = false,
  })  : _out = out ?? stdout,
        _err = err ?? stderr,
        color =
            color ?? (out == null && stdout.supportsAnsiEscapes && Platform.environment['NO_COLOR'] == null),
        // The Windows console writes through the ANSI code page, where `✓` and
        // `→` come out as `?`.
        _ascii = ascii ?? (out == null && Platform.isWindows);

  final StringSink _out;
  final StringSink _err;
  final bool color;
  final bool _ascii;
  final bool quiet;
  final bool verbose;

  String _wrap(String code, String text) => color ? '\x1B[${code}m$text\x1B[0m' : text;

  String green(String s) => _wrap('32', s);
  String yellow(String s) => _wrap('33', s);
  String red(String s) => _wrap('31', s);
  String cyan(String s) => _wrap('36', s);
  String bold(String s) => _wrap('1', s);
  String dim(String s) => _wrap('2', s);

  String get _tick => _ascii ? 'OK' : '✓';
  String get _cross => _ascii ? 'x' : '✗';
  String get _dot => _ascii ? '-' : '·';
  String get arrow => _ascii ? '->' : '→';

  /// Normal output; suppressed by `--quiet`.
  void line([String text = '']) {
    if (!quiet) _out.writeln(text);
  }

  /// Always shown, even with `--quiet`: results and errors.
  void always(String text) => _out.writeln(text);

  void detail(String text) {
    if (verbose && !quiet) _out.writeln(dim(text));
  }

  void ok(String text) => line('${green(_tick)} $text');
  void warn(String text) => line('${yellow('!')} $text');
  void info(String text) => line('${cyan(_dot)} $text');
  void error(String text) => _err.writeln('${red(_cross)} $text');
  void hint(String text) => line('  ${dim(arrow)} ${dim(text)}');
}
