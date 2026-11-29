import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';
import 'package:yaml/yaml.dart';

import '../asset.dart';
import '../backup.dart';
import '../config.dart';
import '../doctor.dart';
import '../duplicates.dart';
import '../generator.dart';
import '../optimizer.dart';
import '../pubspec.dart';
import '../scanner.dart';
import '../usage.dart';
import '../version.dart';
import 'printer.dart';

/// Exit codes.
const int exitOk = 0;
const int exitProblems = 1;
const int exitUsage = 64;

const Map<String, String> _aliases = {
  'generate': 'gen',
  'g': 'gen',
  'build': 'gen',
  'sync': 'gen',
  'w': 'watch',
  'check': 'doctor',
  'analyze': 'doctor',
  'opt': 'optimize',
  'compress': 'optimize',
  'unused': 'clean',
  'restore': 'undo',
};

/// Runs the asset_helper command line. Returns the process exit code.
///
/// [out] and [err] default to stdout/stderr; tests pass buffers.
Future<int> runCli(List<String> args, {StringSink? out, StringSink? err}) async {
  final parser = _buildParser();
  ArgResults results;
  try {
    results = parser.parse(args);
  } on FormatException catch (e) {
    Printer(out: out, err: err).error(e.message);
    (out ?? stdout).writeln(_usage(parser));
    return exitUsage;
  }

  final printer = Printer(
    out: out,
    err: err,
    color: results['color'] == false ? false : null,
    ascii: out != null ? false : null,
    quiet: results['quiet'] as bool,
    verbose: results['verbose'] as bool,
  );

  if (results['version'] as bool) {
    printer.always('asset_helper $packageVersion');
    return exitOk;
  }
  if (results['help'] as bool || results.command?.name == 'help') {
    printer.always(_usage(parser));
    return exitOk;
  }

  final command = results.command;
  if (command == null && results.rest.isNotEmpty) return _unknown(printer, parser, results.rest.first);
  final name = command == null ? 'gen' : (_aliases[command.name] ?? command.name!);
  if (command != null && command['help'] == true) {
    printer.always(_commandUsage(name, parser.commands[command.name]!));
    return exitOk;
  }

  final projectRoot = p.normalize(p.absolute(results['project'] as String));
  final cli = _Cli(printer, projectRoot, command ?? results, root_: results);

  try {
    return switch (name) {
      'gen' => await cli.gen(watch: (command ?? results)['watch'] == true),
      'watch' => await cli.gen(watch: true),
      'doctor' => cli.doctor(),
      'optimize' => await cli.optimize(),
      'clean' => cli.clean(),
      'undo' => cli.undo(),
      'migrate' => cli.migrate(),
      'init' => await cli.init(),
      _ => _unknown(printer, parser, name),
    };
  } on PubspecNotFound catch (e) {
    printer.error(e.toString());
    return exitProblems;
  } on YamlException catch (e) {
    final file = e.span?.sourceUrl == null ? 'pubspec.yaml' : p.basename(e.span!.sourceUrl!.path);
    final where =
        e.span == null ? '' : ' (line ${e.span!.start.line + 1}, column ${e.span!.start.column + 1})';
    printer.error('$file is not valid YAML$where: ${e.message}');
    printer.hint('YAML is indentation-sensitive: use two spaces, never tabs, '
        'and keep `assets:` under `flutter:`.');
    return exitProblems;
  } on ConfigException catch (e) {
    printer.error(e.message);
    return exitProblems;
  } on _CliException catch (e) {
    printer.error(e.message);
    return e.usageError ? exitUsage : exitProblems;
  } on FormatException catch (e) {
    printer.error('pubspec.yaml is not usable: ${e.message}');
    printer.hint('A pubspec is a YAML map; it needs at least a `name:` line.');
    return exitProblems;
  } on FileSystemException catch (e) {
    printer.error('${e.message}${e.path == null ? '' : ': ${e.path}'}');
    return exitProblems;
  }
}

int _unknown(Printer printer, ArgParser parser, String name) {
  printer.error('Unknown command "$name".');
  printer.always(_usage(parser));
  return exitUsage;
}

void _genOptions(ArgParser p) {
  p
    ..addOption('output', abbr: 'o', help: 'Generated file (default: ${AssetHelperConfig.defaultOutput}).')
    ..addOption('class-name', abbr: 'c', help: 'Generated class name (default: Assets).')
    ..addOption('style',
        allowed: ['flat', 'nested', 'legacy'],
        help: 'flat: Assets.imagesLogo · nested: Assets.images.logo · legacy: v1 names.')
    ..addFlag('pubspec', defaultsTo: null, help: 'Register asset folders in pubspec.yaml (default: on).')
    ..addFlag('comments', defaultsTo: null, help: 'Doc comments with size and dimensions (default: on).')
    ..addFlag('tests', defaultsTo: null, help: 'Also write test/assets_test.dart.');
}

ArgParser _buildParser() {
  final parser = ArgParser(usageLineLength: 100)
    ..addOption('project',
        abbr: 'p', help: 'Flutter project folder (default: current folder).', defaultsTo: '.')
    ..addFlag('quiet', abbr: 'q', negatable: false, help: 'Only print errors and final results.')
    ..addFlag('verbose', abbr: 'v', negatable: false, help: 'Print every file considered.')
    ..addFlag('color', help: 'Coloured output (default: on when the terminal supports it).', defaultsTo: null)
    ..addFlag('version', negatable: false, help: 'Print the version.')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show this help.');
  // The generation options work without typing `gen`, because that is the
  // default command and the docs show them that way.
  _genOptions(parser);
  parser.addFlag('watch', abbr: 'w', negatable: false, help: 'Keep running and regenerate on changes.');

  final gen = parser.addCommand('gen')
    ..addFlag('watch', abbr: 'w', negatable: false, help: 'Keep running and regenerate on changes.');
  _genOptions(gen);
  for (final alias in ['generate', 'g', 'build', 'sync']) {
    parser.addCommand(alias, gen);
  }
  final watch = parser.addCommand('watch');
  _genOptions(watch);
  parser.addCommand('w', watch);

  final doctor = parser.addCommand('doctor')
    ..addFlag('fix',
        negatable: false, help: 'Apply the safe fixes (pubspec entries, junk files, regenerate).')
    ..addFlag('strict', negatable: false, help: 'Exit with code 1 on warnings too (for CI).');
  parser.addCommand('check', doctor);
  parser.addCommand('analyze', doctor);

  final optimize = parser.addCommand('optimize')
    ..addFlag('apply', negatable: false, help: 'Write the optimized files (default: dry run).')
    ..addFlag('lossy',
        negatable: false, help: 'Allow quality loss: 256-colour PNG, JPEG re-encode, lossy WebP.')
    ..addFlag('webp', negatable: false, help: 'Convert PNG/JPEG to WebP and update references.')
    ..addOption('quality', help: 'JPEG / lossy WebP quality 1-100 (default: 85).')
    ..addOption('max-dimension', help: 'Downscale images whose longest side exceeds N pixels.')
    ..addFlag('dedupe', defaultsTo: true, help: 'Also remove byte-identical duplicate files.')
    ..addFlag('backup', defaultsTo: true, help: 'Keep originals in ${Backup.relativeRoot}/.');
  parser.addCommand('opt', optimize);
  parser.addCommand('compress', optimize);

  final clean = parser.addCommand('clean')
    ..addFlag('delete', negatable: false, help: 'Delete the unused files (backed up first).')
    ..addFlag('backup', defaultsTo: true, help: 'Keep deleted files in ${Backup.relativeRoot}/.');
  parser.addCommand('unused', clean);

  parser.addCommand('undo');
  parser.addCommand('restore', parser.commands['undo']);
  parser
      .addCommand('migrate')
      .addFlag('apply', negatable: false, help: 'Rewrite the files (default: dry run).');
  parser
      .addCommand('init')
      .addFlag('force', negatable: false, help: 'Overwrite an existing asset_helper: section.');
  parser.addCommand('help');

  for (final command in parser.commands.values.toSet()) {
    if (!command.options.containsKey('help')) {
      command.addFlag('help', abbr: 'h', negatable: false, help: 'Show help for this command.');
    }
  }
  return parser;
}

const Map<String, String> _commandHelp = {
  'gen': 'Register asset folders in pubspec.yaml and generate type-safe constants.\n'
      'Usage: dart run asset_helper [gen] [options]',
  'watch': 'Like gen, but keeps running and regenerates when files change.\n'
      'Usage: dart run asset_helper watch [options]',
  'doctor': 'Find everything that causes "Unable to load asset" and explain it.\n'
      'Usage: dart run asset_helper doctor [--fix] [--strict]',
  'optimize': 'Shrink images, SVG and JSON, and remove duplicate files. Dry run until --apply.\n'
      'Usage: dart run asset_helper optimize [--apply] [--lossy] [--webp] [--max-dimension N]',
  'clean': 'List assets no code references. --delete removes them (backed up first).\n'
      'Usage: dart run asset_helper clean [--delete]',
  'undo': 'Restore the files changed by the last optimize, clean or migrate.\n'
      'Usage: dart run asset_helper undo',
  'migrate': "Replace 'assets/...' string literals in your code with the generated constants.\n"
      'Usage: dart run asset_helper migrate [--apply]',
  'init': 'Write a commented asset_helper: config section into pubspec.yaml, then generate.\n'
      'Usage: dart run asset_helper init [--force]',
};

String _commandUsage(String name, ArgParser command) {
  final options = command.usage.trim();
  return '${_commandHelp[name] ?? name}${options.isEmpty ? '' : '\n\nOptions:\n${command.usage}'}';
}

String _usage(ArgParser parser) => '''
asset_helper $packageVersion — one command for Flutter assets.

Usage: dart run asset_helper [command] [options]

Commands:
  gen        (default) Register asset folders in pubspec.yaml and generate type-safe constants.
  watch      Like gen, but keeps running and regenerates when files change.
  doctor     Find everything that causes "Unable to load asset" and explain it. --fix repairs what is safe.
  optimize   Shrink images, SVG and JSON, and remove duplicate files. Dry run until --apply.
  clean      List assets no code references. --delete removes them (backed up first).
  migrate    Replace 'assets/...' string literals in your code with the generated constants. --apply writes.
  undo       Restore the files changed by the last optimize, clean or migrate.
  init       Write a commented asset_helper: config section into pubspec.yaml.

Examples:
  dart run asset_helper                      # the only command most projects need
  dart run asset_helper doctor --fix
  dart run asset_helper optimize --apply
  dart run asset_helper optimize --apply --lossy --webp
  dart run asset_helper clean --delete

Global options:
${parser.usage}

Options per command: dart run asset_helper <command> --help
Config lives under `asset_helper:` in pubspec.yaml (every key optional). Docs: https://pub.dev/packages/asset_helper''';

class _CliException implements Exception {
  _CliException(this.message, {this.usageError = false});
  final String message;
  final bool usageError;
}

/// State shared by the commands of one invocation.
class _Cli {
  _Cli(this.out, this.root, this.args, {ArgResults? root_}) : _rootArgs = root_;

  final Printer out;
  final String root;
  final ArgResults args;

  /// The top-level results, so `doctor --style nested` sees the option even
  /// though only `gen` and `watch` declare it.
  final ArgResults? _rootArgs;

  String rel(String absolute) => p.posix.joinAll(p.split(p.relative(absolute, from: root)));

  File fileAt(String relativePath) => File(p.join(root, p.joinAll(p.posix.split(relativePath))));

  bool _has(String option) => args.options.contains(option) && args[option] != null;

  /// The value of [option] from this command, or from the top-level results
  /// when the command does not declare it.
  Object? _option(String option) {
    if (_has(option)) return args[option];
    final rootArgs = _rootArgs;
    if (rootArgs != null && rootArgs.options.contains(option)) return rootArgs[option];
    return null;
  }

  Map<String, Object?> _overrides() => {
        'output': _option('output'),
        'class_name': _option('class-name'),
        'style': _option('style'),
        'pubspec': _option('pubspec'),
        'comments': _option('comments'),
        'tests': _option('tests'),
      };

  AssetHelperConfig loadConfig(Pubspec pubspec) {
    final config = AssetHelperConfig.load(root, pubspec: pubspec, overrides: _overrides());
    for (final w in config.warnings) {
      out.warn(w);
    }
    return config;
  }

  List<String> sourcesFor(AssetHelperConfig config, Pubspec pubspec) =>
      config.sources ?? AssetScanner.defaultSources(root, pubspec);

  ScanResult scan(AssetHelperConfig config, Pubspec pubspec, {bool metadata = true}) => AssetScanner(
        projectRoot: root,
        sources: sourcesFor(config, pubspec),
        include: config.include,
        exclude: config.exclude,
        declared: Doctor.declaredPaths(pubspec),
        readImageMetadata: metadata,
      ).scan();

  /// The paths of files asset_helper itself writes, which the usage scan and
  /// the reference rewriter must leave alone.
  List<String> generatedFiles(AssetHelperConfig config) =>
      [config.output, if (config.tests) 'test/assets_test.dart'];

  // ------------------------------------------------------------------ gen

  Future<int> gen({bool watch = false}) async {
    final code = _generateOnce(first: true);
    if (!watch) return code;

    final pubspec = Pubspec.load(root);
    final config = loadConfig(pubspec);
    final sources = sourcesFor(config, pubspec);
    out.line();
    out.info('Watching ${sources.join(', ')} and pubspec.yaml — press Ctrl+C to stop.');

    final watchers = <StreamSubscription<WatchEvent>>[];
    Timer? debounce;
    final ignored = {
      p.join(root, p.joinAll(p.posix.split(config.output))),
      p.join(root, 'test', 'assets_test.dart'),
    };
    void schedule(WatchEvent event) {
      if (ignored.any((path) => p.equals(event.path, path))) return;
      debounce?.cancel();
      debounce = Timer(const Duration(milliseconds: 300), () {
        out.line();
        out.detail('change: ${rel(event.path)}');
        try {
          _generateOnce(first: false);
        } catch (e) {
          out.error('$e');
        }
      });
    }

    for (final source in sources) {
      final abs = p.join(root, p.joinAll(p.posix.split(source)));
      if (Directory(abs).existsSync()) {
        watchers.add(DirectoryWatcher(abs).events.listen(schedule));
      } else if (File(abs).existsSync()) {
        watchers.add(FileWatcher(abs).events.listen(schedule));
      }
    }
    watchers.add(FileWatcher(p.join(root, 'pubspec.yaml')).events.listen(schedule));
    final done = Completer<int>();
    ProcessSignal.sigint.watch().first.then((_) {
      for (final w in watchers) {
        w.cancel();
      }
      done.complete(exitOk);
    });
    return done.future;
  }

  /// Scan → register folders → generate. Returns the exit code.
  int _generateOnce({required bool first}) {
    var pubspec = Pubspec.load(root);
    final config = loadConfig(pubspec);
    final result = scan(config, pubspec, metadata: config.comments);

    for (final missing in result.missingSources) {
      out.warn('Configured source "$missing" does not exist.');
    }
    if (result.assets.isEmpty) {
      out.warn('No asset files found${config.sources == null ? ' in assets/ or in the folders '
          'declared in pubspec.yaml' : ''}.');
      out.hint('Create an `assets/` folder next to pubspec.yaml, drop your images in it '
          'and run this again.');
      return exitOk;
    }

    // Register folders Flutter would otherwise not bundle.
    if (config.registerInPubspec) {
      final undeclared = undeclaredDirectories(pubspec.assets, result);
      if (undeclared.isNotEmpty) {
        final edit = pubspec.withAssetDirectories(undeclared);
        if (edit.source != pubspec.source) {
          pubspec.save(edit.source);
          pubspec = Pubspec.load(root);
          for (final d in edit.added) {
            out.ok('pubspec.yaml: added ${out.cyan('- $d')}');
          }
          for (final d in edit.slashFixed) {
            out.ok('pubspec.yaml: added the missing trailing slash to ${out.cyan('- $d')}');
          }
          out.hint('pubspec.yaml changed: do a hot restart (or stop and re-run the app), '
              'hot reload is not enough.');
        }
      }
    }
    if (config.package && pubspec.name == null) {
      out.warn('`package: true` needs a `name:` in pubspec.yaml; '
          'paths are generated without the `packages/` prefix.');
    }

    final generator = AssetCodeGenerator(config, fonts: pubspec.fonts, packageName: pubspec.name);
    final code = generator.generate(result.assets);
    final outputFile = fileAt(config.output);
    final existed = outputFile.existsSync();
    final changed = !existed || outputFile.readAsStringSync() != code.source;
    if (changed) {
      outputFile.parent.createSync(recursive: true);
      outputFile.writeAsStringSync(code.source);
    }

    if (config.tests) _writeExistenceTest(pubspec, result.assets);

    out.ok('${result.assets.length} assets (${formatBytes(result.totalBytes)}) '
        '${out.arrow} ${out.cyan(config.output)}${changed ? '' : out.dim(' (unchanged)')}');
    if (code.fontSymbols.isNotEmpty) {
      out.ok('${code.fontSymbols.length} font '
          'famil${code.fontSymbols.length == 1 ? 'y' : 'ies'} ${out.arrow} FontFamily');
    }
    if (!existed && first && code.example != null) {
      final import = _importLine(pubspec, config.output);
      out.line();
      out.line('  Use it:  ${import != null ? '$import\n           ' : ''}${code.example}');
    }
    for (final a in result.assets) {
      out.detail('${a.path} ${out.arrow} ${code.symbols[a]}');
    }

    _printQuickHints(result, pubspec);
    return exitOk;
  }

  void _printQuickHints(ScanResult result, Pubspec pubspec) {
    final hints = <String>[];
    if (result.junkFiles.isNotEmpty) {
      hints.add('${result.junkFiles.length} junk file${result.junkFiles.length == 1 ? '' : 's'} '
          '(${result.junkFiles.first}${result.junkFiles.length > 1 ? ', …' : ''}) would be bundled');
    }
    if (result.orphanVariants.isNotEmpty) {
      hints.add('${result.orphanVariants.length} resolution '
          'variant${result.orphanVariants.length == 1 ? '' : 's'} without a 1x file');
    }
    final duplicates = findDuplicates(result.assets);
    if (duplicates.isNotEmpty) {
      final wasted = duplicates.fold(0, (s, g) => s + g.wastedBytes);
      hints.add('${duplicates.length} duplicate file '
          'group${duplicates.length == 1 ? '' : 's'} wasting ${formatBytes(wasted)}');
    }
    final big = result.assets
        .where((a) =>
            a.isImage &&
            (a.size > largeFileBytes || (a.width ?? 0) > largeDimension || (a.height ?? 0) > largeDimension))
        .length;
    if (big > 0) {
      hints.add('$big large image${big == 1 ? '' : 's'} '
          '(> ${formatBytes(largeFileBytes)} or > ${largeDimension}px)');
    }
    if (hints.isEmpty) return;
    out.line();
    for (final h in hints) {
      out.warn(h);
    }
    out.hint('Details: dart run asset_helper doctor · Shrink: dart run asset_helper optimize');
  }

  String? _importLine(Pubspec pubspec, String output) {
    final posix = p.posix.joinAll(p.split(output));
    if (pubspec.name == null || !posix.startsWith('lib/')) return null;
    return "import 'package:${pubspec.name}/${posix.substring(4)}';";
  }

  void _writeExistenceTest(Pubspec pubspec, List<Asset> assets, {Backup? backup}) {
    final useFlutterTest = pubspec.dependsOn('flutter_test');
    final buffer = StringBuffer()
      ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND')
      ..writeln('// Generated by asset_helper $packageVersion. '
          'Fails when a bundled asset file is missing.')
      ..writeln('// dart format off')
      ..writeln()
      ..writeln("import 'dart:io';")
      ..writeln()
      ..writeln(useFlutterTest
          ? "import 'package:flutter_test/flutter_test.dart';"
          : "import 'package:test/test.dart';")
      ..writeln()
      ..writeln('void main() {')
      ..writeln("  group('assets exist', () {");
    for (final a in assets) {
      final path = dartString(a.path);
      buffer.writeln('    test($path, () => expect(File($path).existsSync(), isTrue));');
    }
    buffer
      ..writeln('  });')
      ..writeln('}');
    final file = File(p.join(root, 'test', 'assets_test.dart'))..parent.createSync(recursive: true);
    final content = buffer.toString();
    if (!file.existsSync() || file.readAsStringSync() != content) {
      backup?.save('test/assets_test.dart');
      file.writeAsStringSync(content);
      out.ok('test/assets_test.dart (${assets.length} checks)');
    }
  }

  // --------------------------------------------------------------- doctor

  int doctor() {
    final fix = args['fix'] as bool;
    final strict = args['strict'] as bool;
    final pubspec = _tryLoadPubspec();
    final config = pubspec == null ? AssetHelperConfig.load(root) : loadConfig(pubspec);

    var report = Doctor(projectRoot: root, config: config).run();
    if (fix) {
      final fixable = report.issues.where((i) => i.fixable).toList();
      var applied = 0;
      for (final issue in fixable) {
        try {
          if (issue.fix!()) {
            applied++;
            out.ok('fixed: ${issue.fixLabel ?? issue.code}');
          } else {
            out.info('nothing to change for ${issue.fixLabel ?? issue.code}');
          }
        } catch (e) {
          out.error('could not fix ${issue.code}: $e');
        }
      }
      if (applied > 0) {
        out.line();
        report = Doctor(projectRoot: root, config: config).run();
      }
    }

    _printIssues(report);
    final scan = report.scan;
    if (scan != null) {
      final files = report.usage?.scannedFiles ?? 0;
      out.line();
      out.line(out.dim('${scan.assets.length} assets · ${formatBytes(scan.totalBytes)} · '
          '$files Dart file${files == 1 ? '' : 's'} scanned'));
    }
    if (report.isHealthy) {
      out.always('${out.green(out.color ? '✓' : '')} ${out.bold('No problems found.')}'.trim());
      return exitOk;
    }
    final errors = report.count(Severity.error);
    final warnings = report.count(Severity.warning);
    final notes = report.count(Severity.info);
    final fixable = report.issues.where((i) => i.fixable).length;
    final summary = [
      if (errors > 0) out.red('$errors error${errors == 1 ? '' : 's'}'),
      if (warnings > 0) out.yellow('$warnings warning${warnings == 1 ? '' : 's'}'),
      if (notes > 0) '$notes note${notes == 1 ? '' : 's'}',
    ].join(', ');
    out.always('$summary${fixable > 0 && !fix ? ' · $fixable fixable with ${out.cyan('--fix')}' : ''}');
    return errors > 0 || (strict && warnings > 0) ? exitProblems : exitOk;
  }

  void _printIssues(DoctorReport report) {
    for (final issue in report.issues) {
      final badge = switch (issue.severity) {
        Severity.error => out.red('error  '),
        Severity.warning => out.yellow('warning'),
        Severity.info => out.cyan('note   '),
      };
      // Errors survive --quiet: a silent failure in CI is worse than noise.
      final text = '$badge ${issue.message}';
      if (issue.severity == Severity.error) {
        out.always(text);
      } else {
        out.line(text);
      }
      for (final loc in issue.locations.take(5)) {
        final snippet = loc.snippet.length > 90 ? '${loc.snippet.substring(0, 90)}…' : loc.snippet;
        out.line('        ${out.dim('${loc.file}:${loc.line}')}  $snippet');
      }
      if (issue.locations.length > 5) {
        out.line('        ${out.dim('… and ${issue.locations.length - 5} more')}');
      }
      if (issue.hint != null) out.hint(issue.hint!);
    }
  }

  Pubspec? _tryLoadPubspec() {
    try {
      return Pubspec.load(root);
    } on YamlException {
      return null;
    } on FormatException {
      return null;
    } on PubspecNotFound {
      return null;
    }
  }

  // ------------------------------------------------------------- optimize

  Future<int> optimize() async {
    final apply = args['apply'] as bool;
    final pubspec = Pubspec.load(root);
    final config = loadConfig(pubspec);
    final optConfig = config.optimize.copyWith(
      lossy: args['lossy'] == true ? true : null,
      webp: args['webp'] == true ? true : null,
      quality: _intOption('quality', min: 1, max: 100),
      maxDimension: _intOption('max-dimension', min: 16, max: 100000),
      backup: args['backup'] as bool,
    );
    final result = scan(config, pubspec, metadata: false);
    if (result.assets.isEmpty) {
      out.warn('No assets found.');
      return exitOk;
    }

    final assetPaths = result.assets.map((a) => a.path).toSet();
    final pinned = pubspec.referencedPaths.where(assetPaths.contains).toSet();
    final allGroups = args['dedupe'] == true
        ? findDuplicates(result.assets, prefer: Doctor.declaredFolderPaths(pubspec, result), pinned: pinned)
        : <DuplicateGroup>[];
    final duplicates = allGroups.where((g) => !g.mustKeepAll).toList();
    for (final blocked in allGroups.where((g) => g.mustKeepAll)) {
      out.warn('Keeping all copies of ${blocked.keep.fileName}: more than one is referenced '
          'from pubspec.yaml.');
    }
    final dupeBytes = duplicates.fold(0, (s, g) => s + g.wastedBytes);
    // Copies that will be deleted are not worth optimizing.
    final redundant = {
      for (final g in duplicates)
        for (final a in g.redundant) a.path
    };
    final toOptimize = result.assets.where((a) => !redundant.contains(a.path)).toList();

    final candidates = toOptimize.where((a) => optimizableExtensions.contains(a.extension)).length;
    out.line('Optimizing $candidates of ${result.assets.length} assets'
        '${optConfig.lossy ? ' · lossy' : ' · lossless'}${optConfig.webp ? ' · WebP' : ''}'
        '${optConfig.maxDimension != null ? ' · max ${optConfig.maxDimension}px' : ''} …');
    var done = 0;
    final plans = await planOptimizations(toOptimize, optConfig, projectRoot: root, onResult: (r) {
      done++;
      out.detail(r.hasGain
          ? '[$done/$candidates] ${r.path}: ${formatBytes(r.before)} ${out.arrow} '
              '${formatBytes(r.after)} (${r.action})'
          : '[$done/$candidates] ${r.path}: skipped (${r.note})');
    });

    final gains = plans.where((r) => r.hasGain).toList();
    final saved = gains.fold(0, (s, r) => s + r.saved);
    out.line();
    for (final r in gains.take(out.verbose ? gains.length : 25)) {
      final pct = (r.saved * 100 / r.before).round();
      out.line('  ${r.path.padRight(48)} ${formatBytes(r.before).padLeft(9)} ${out.arrow} '
          '${formatBytes(r.after).padLeft(9)}  ${out.green('-$pct%')}  '
          '${out.dim(r.action!)}${r.lossy ? out.yellow(' lossy') : ''}');
    }
    if (gains.length > 25 && !out.verbose) {
      out.line(out.dim('  … and ${gains.length - 25} more (use --verbose)'));
    }
    for (final g in duplicates) {
      out.line('  ${out.yellow('duplicate')} ${g.redundant.map((a) => a.path).join(', ')} '
          '${out.arrow} keeps ${out.cyan(g.keep.path)}  ${out.green('-${formatBytes(g.wastedBytes)}')}');
    }
    out.line();
    if (gains.isEmpty && duplicates.isEmpty) {
      out.always('${out.green(out.color ? '✓' : '')} '
              'Nothing to shrink${optConfig.lossy ? '' : ' losslessly'}.'
          .trim());
      if (!optConfig.lossy) {
        out.hint('Try --lossy (256-colour PNG, JPEG quality ${optConfig.quality}) '
            'or --webp for bigger savings.');
      }
      return exitOk;
    }
    final removable = duplicates.fold(0, (s, g) => s + g.redundant.length);
    final total = saved + dupeBytes;
    String summary(bool past) => '${gains.length} file${gains.length == 1 ? '' : 's'} smaller'
        '${removable > 0 ? ', $removable duplicate${removable == 1 ? '' : 's'} '
            '${past ? 'removed' : 'removable'}' : ''}'
        ' · ${past ? 'saved' : 'saves'} ${formatBytes(total)} '
        '(${(total * 100 / result.totalBytes).round()}% of ${formatBytes(result.totalBytes)})';
    if (!apply) {
      out.always(out.bold('Dry run: ${summary(false)}.'));
      out.hint('Add --apply to write the changes'
          '${optConfig.backup ? ' (originals are kept in ${Backup.relativeRoot}/)' : ''}.');
      return exitOk;
    }

    final backup = optConfig.backup ? Backup.create(root, label: 'optimize --apply') : null;
    final beforeSymbols = AssetCodeGenerator(config, fonts: pubspec.fonts, packageName: pubspec.name)
        .generate(result.assets)
        .symbols;
    final applied = applyOptimizations(root, gains, backup: backup);
    final replacements = <String, String>{...applied.renamed};

    // Duplicates: keep one copy, point everything else at it — at the path the
    // kept copy has *after* a possible WebP conversion.
    final removedFiles = <String>[];
    for (final g in duplicates) {
      final keepPath = applied.renamed[g.keep.path] ?? g.keep.path;
      for (final extra in g.redundant) {
        backup?.save(extra.path);
        final file = File(extra.absolutePath);
        if (file.existsSync()) file.deleteSync();
        removedFiles.add(extra.path);
        replacements[extra.path] = keepPath;
        for (final v in extra.variants) {
          backup?.save(v);
          final vf = fileAt(v);
          if (vf.existsSync()) vf.deleteSync();
        }
      }
    }
    _finishMutation(pubspec, config, replacements, removedFiles, beforeSymbols, backup: backup);

    out.always(out.bold('Applied: ${summary(true)}.'));
    if (backup != null && !backup.isEmpty) {
      out.hint('Originals saved in ${rel(backup.directory)} — '
          '`dart run asset_helper undo` restores them.');
    }
    return exitOk;
  }

  int? _intOption(String name, {required int min, required int max}) {
    if (!_has(name)) return null;
    final raw = args[name] as String?;
    if (raw == null) return null;
    final value = int.tryParse(raw);
    if (value == null || value < min || value > max) {
      throw _CliException('--$name must be a whole number between $min and $max (got "$raw").',
          usageError: true);
    }
    return value;
  }

  /// After files were renamed or deleted: update pubspec file entries,
  /// regenerate constants, and rewrite path strings and old constant names in
  /// code. Every file this touches goes into [backup] first, so `undo` puts the
  /// whole project back, not just the assets.
  void _finishMutation(
    Pubspec pubspec,
    AssetHelperConfig config,
    Map<String, String> pathReplacements,
    List<String> removedFiles,
    Map<Asset, String> beforeSymbols, {
    Backup? backup,
  }) {
    // pubspec: rename declared file entries, drop entries for deleted files.
    final declaredFiles = pubspec.assets.where((e) => !e.isDirectory).map((e) => e.path).toSet();
    var source = pubspec.source;
    var working = pubspec;
    for (final entry in pathReplacements.entries) {
      if (!declaredFiles.contains(entry.key) || removedFiles.contains(entry.key)) continue;
      source = working.withRenamedEntry(entry.key, entry.value);
      working = Pubspec.parse(source, filePath: pubspec.filePath);
    }
    final gone = removedFiles.where(declaredFiles.contains).toList();
    if (gone.isNotEmpty) {
      source = working.withoutAssetEntries(gone);
      working = Pubspec.parse(source, filePath: pubspec.filePath);
    }
    if (source != pubspec.source) {
      backup?.save('pubspec.yaml');
      pubspec.save(source);
    }

    // Register the folders of surviving copies, so a kept duplicate that lives
    // in an undeclared folder still ships.
    var freshPubspec = Pubspec.load(root);
    final fresh = scan(config, freshPubspec, metadata: config.comments);
    if (config.registerInPubspec) {
      final undeclared = undeclaredDirectories(freshPubspec.assets, fresh);
      if (undeclared.isNotEmpty) {
        final edit = freshPubspec.withAssetDirectories(undeclared);
        if (edit.source != freshPubspec.source) {
          backup?.save('pubspec.yaml');
          freshPubspec.save(edit.source);
          freshPubspec = Pubspec.load(root);
          for (final d in [...edit.added, ...edit.slashFixed]) {
            out.ok('pubspec.yaml: added ${out.cyan('- $d')}');
          }
        }
      }
    }

    // Regenerate, then map old constant names to new ones.
    final generator = AssetCodeGenerator(config, fonts: freshPubspec.fonts, packageName: freshPubspec.name);
    final code = generator.generate(fresh.assets);
    final outputFile = fileAt(config.output);
    final symbolReplacements = <String, String>{};
    if (outputFile.existsSync()) {
      backup?.save(config.output);
      outputFile.writeAsStringSync(code.source);
      final afterByPath = {for (final e in code.symbols.entries) e.key.path: e.value};
      for (final e in beforeSymbols.entries) {
        final newPath = pathReplacements[e.key.path] ?? e.key.path;
        final after = afterByPath[newPath];
        if (after != null && after != e.value) symbolReplacements[e.value] = after;
      }
      out.ok('Regenerated ${config.output}.');
    }
    if (config.tests) _writeExistenceTest(freshPubspec, fresh.assets, backup: backup);

    final changed = rewriteReferences(
      root,
      paths: pathReplacements,
      symbols: symbolReplacements,
      generatedFile: config.output,
      beforeWrite: (file) => backup?.save(file),
    );
    if (changed.isNotEmpty) {
      out.ok('Updated references in ${changed.length} Dart file${changed.length == 1 ? '' : 's'}.');
    }
  }

  // ---------------------------------------------------------------- clean

  int clean() {
    final delete = args['delete'] as bool;
    final pubspec = Pubspec.load(root);
    final config = loadConfig(pubspec);
    final result = scan(config, pubspec, metadata: false);
    if (result.assets.isEmpty) {
      out.warn('No assets found.');
      return exitOk;
    }
    final sources = sourcesFor(config, pubspec);
    final code =
        AssetCodeGenerator(config, fonts: pubspec.fonts, packageName: pubspec.name).generate(result.assets);
    final usage = scanUsage(
      projectRoot: root,
      assets: result.assets,
      symbols: code.symbols,
      generatedFile: config.output,
      sourceRoots: sources,
      keep: config.keep,
      pubspec: pubspec,
    );
    final unused = usage.unused(result.assets);
    final bytes = unused.fold(0, (s, a) => s + a.size);

    out.line('${result.assets.length} assets · ${usage.scannedFiles} '
        'Dart file${usage.scannedFiles == 1 ? '' : 's'} scanned'
        '${usage.kept.isNotEmpty ? ' · ${usage.kept.length} kept by config' : ''}'
        '${usage.dynamicPrefixes.isNotEmpty ? ' · dynamic paths under '
            '${usage.dynamicPrefixes.join(', ')}' : ''}');
    for (final pattern in usage.unusedKeepPatterns) {
      out.warn('The `keep` pattern "$pattern" protects no file.');
    }
    if (unused.isEmpty) {
      out.always('${out.green(out.color ? '✓' : '')} '
              '${out.bold('Every asset is referenced somewhere.')}'
          .trim());
      return exitOk;
    }
    out.line();
    for (final a in unused) {
      out.line('  ${a.path.padRight(56)} ${formatBytes(a.size).padLeft(9)}'
          '${a.variants.isNotEmpty ? out.dim('  +${a.variants.length} variants') : ''}');
    }
    out.line();
    final jsonCount = unused.where((a) => a.type == AssetType.json).length;
    if (!delete) {
      out.always(out.bold('${unused.length} unused asset${unused.length == 1 ? '' : 's'} '
          '(${formatBytes(bytes)}).'));
      out.hint('Nothing was deleted. Run `dart run asset_helper clean --delete` to remove them '
          '(backed up first).');
      if (jsonCount > 0) {
        out.hint('JSON files loaded by a path built at runtime look unused; protect them with '
            '`keep: [assets/translations]`.');
      }
      return exitOk;
    }

    final backup = args['backup'] == true ? Backup.create(root, label: 'clean --delete') : null;
    final removed = <String>[];
    for (final a in unused) {
      for (final path in [a.path, ...a.variants]) {
        backup?.save(path);
        final f = fileAt(path);
        if (f.existsSync()) f.deleteSync();
      }
      removed.add(a.path);
    }
    _finishMutation(pubspec, config, const {}, removed, code.symbols, backup: backup);
    out.always(out.bold('Deleted ${unused.length} unused asset${unused.length == 1 ? '' : 's'} '
        '(${formatBytes(bytes)}).'));
    if (backup != null && !backup.isEmpty) {
      out.hint('Copies are in ${rel(backup.directory)} — `dart run asset_helper undo` restores them.');
    }
    return exitOk;
  }

  // ----------------------------------------------------------------- undo

  int undo() {
    final backup = Backup.latest(root);
    if (backup == null || backup.isEmpty) {
      out.warn('Nothing to undo: no backups in ${Backup.relativeRoot}/.');
      return exitOk;
    }
    final created = backup.created.length;
    final restored = backup.restore();
    backup.delete();
    out.ok('Restored $restored file${restored == 1 ? '' : 's'}'
        '${created > 0 ? ' and removed $created converted file${created == 1 ? '' : 's'}' : ''}'
        '${backup.label.isEmpty ? '' : ' from `${backup.label}`'}.');
    // The generated file was restored with everything else; only regenerate
    // when it is missing, so undo really is an undo.
    final config = AssetHelperConfig.load(root);
    if (!fileAt(config.output).existsSync()) _generateOnce(first: false);
    return exitOk;
  }

  // -------------------------------------------------------------- migrate

  int migrate() {
    final apply = args['apply'] as bool;
    final pubspec = Pubspec.load(root);
    final config = loadConfig(pubspec);
    final result = scan(config, pubspec, metadata: false);
    final name = pubspec.name;
    if (name == null) throw _CliException('pubspec.yaml has no `name:`; cannot build the import line.');
    if (importForGenerated(config.output, name) == null) {
      throw _CliException('migrate needs `output` to be under lib/ so the generated class can be '
          'imported; it is currently ${config.output}.');
    }
    final code = AssetCodeGenerator(config, fonts: pubspec.fonts, packageName: name).generate(result.assets);
    final backup = apply ? Backup.create(root, label: 'migrate --apply') : null;
    var total = 0;
    final skipped = <String, int>{};
    final changed = migrateLiterals(
      root,
      symbols: code.symbols,
      generatedFile: config.output,
      packageName: name,
      dryRun: !apply,
      // Nested style emits getters, which a `const` expression cannot hold.
      symbolsAreConst: config.style != CodeStyle.nested,
      onSkipped: (_, reason) => skipped.update(reason, (n) => n + 1, ifAbsent: () => 1),
      onFile: (file, n) {
        total += n;
        out.line('  ${file.padRight(56)} ${out.green('$n literal${n == 1 ? '' : 's'}')}');
      },
      beforeWrite: (file) => backup?.save(file),
    );
    out.line();
    for (final entry in skipped.entries) {
      out.warn('${entry.value} literal${entry.value == 1 ? '' : 's'} left as '
          '${entry.value == 1 ? 'it is' : 'they are'}: ${entry.key}.');
    }
    if (changed.isEmpty) {
      out.always('${out.green(out.color ? '✓' : '')} '
              'No string literals to migrate; your code already uses constants.'
          .trim());
      return exitOk;
    }
    if (!apply) {
      out.always(out.bold('Dry run: $total literal${total == 1 ? '' : 's'} in '
          '${changed.length} file${changed.length == 1 ? '' : 's'} would become '
          '${config.className}.… constants.'));
      out.hint('Add --apply to rewrite the files.');
      return exitOk;
    }
    if (!fileAt(config.output).existsSync()) _generateOnce(first: false);
    out.always(out.bold('Rewrote $total literal${total == 1 ? '' : 's'} in '
        '${changed.length} file${changed.length == 1 ? '' : 's'}.'));
    out.hint('Run `dart analyze` once; the import was added where it was missing'
        '${backup != null && !backup.isEmpty ? ', and `dart run asset_helper undo` '
            'restores the originals' : ''}.');
    return exitOk;
  }

  // ----------------------------------------------------------------- init

  Future<int> init() async {
    // Generate first: registering `flutter: assets:` splices a key at the end of
    // the `flutter:` map, and that point would land inside the config block if
    // the block were already appended.
    final code = _generateOnce(first: true);
    out.line();

    final pubspec = Pubspec.load(root);
    if (pubspec.assetHelperSection != null && args['force'] != true) {
      out.warn('pubspec.yaml already has an asset_helper: section (use --force to overwrite).');
    } else if (pubspec.assetHelperSection != null) {
      pubspec.save(pubspec.withAssetHelperSection(_defaultsAsMap()));
      out.ok('Replaced the asset_helper: section in pubspec.yaml with the defaults.');
    } else {
      pubspec.save(pubspec.withAppendedBlock(AssetHelperConfig.defaultsAsYamlBlock()));
      out.ok('Added a commented asset_helper: section to pubspec.yaml — every key is optional.');
    }
    return code;
  }

  /// `--force` replaces an existing section, which yaml_edit can only do with a
  /// map, so the comments are dropped in that one case.
  Map<String, Object?> _defaultsAsMap() => {
        'output': AssetHelperConfig.defaultOutput,
        'class_name': 'Assets',
        'style': 'flat',
        'pubspec': true,
        'comments': true,
        'fonts': true,
        'tests': false,
        'package': false,
        'preview': false,
      };
}
