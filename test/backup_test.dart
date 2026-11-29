import 'dart:convert';
import 'dart:io';

import 'package:asset_helper/src/backup.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  void write(String rel, String content) {
    File(p.join(tmp.path, rel))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  String read(String rel) => File(p.join(tmp.path, rel)).readAsStringSync();

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ah_backup_');
    write('assets/a.png', 'original a');
    write('assets/b.png', 'original b');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('save copies the file and restore puts it back', () {
    final backup = Backup.create(tmp.path, label: 'test');
    backup.save('assets/a.png');
    write('assets/a.png', 'changed');
    expect(backup.saved, ['assets/a.png']);
    expect(backup.restore(), 1);
    expect(read('assets/a.png'), 'original a');
  });

  test('two sets created in the same moment never share a directory', () {
    final first = Backup.create(tmp.path, label: 'one');
    first.save('assets/a.png');
    final second = Backup.create(tmp.path, label: 'two');
    second.save('assets/b.png');
    expect(first.directory, isNot(second.directory));

    // The newest set is the one undo finds, and it still knows its own files.
    final latest = Backup.latest(tmp.path)!;
    expect(latest.directory, second.directory);
    expect(latest.saved, ['assets/b.png']);
    expect(latest.label, 'two');
    // The older set is intact, so a second undo can reach it.
    expect(File(p.join(first.directory, 'assets/a.png')).readAsStringSync(), 'original a');
  });

  test('created files are deleted on restore, unless they were also saved', () {
    final backup = Backup.create(tmp.path);
    backup.save('assets/a.png');
    write('assets/a.webp', 'converted');
    backup.markCreated('assets/a.webp');
    backup.restore();
    expect(File(p.join(tmp.path, 'assets/a.webp')).existsSync(), isFalse);

    final other = Backup.create(tmp.path);
    other.save('assets/b.png');
    other.markCreated('assets/b.png'); // same path: the user's file wins
    other.restore();
    expect(read('assets/b.png'), 'original b');
  });

  test('saving twice keeps the first copy', () {
    final backup = Backup.create(tmp.path);
    backup.save('assets/a.png');
    write('assets/a.png', 'second version');
    backup.save('assets/a.png');
    backup.restore();
    expect(read('assets/a.png'), 'original a');
  });

  test('the manifest records the label and both lists', () {
    final backup = Backup.create(tmp.path, label: 'optimize --apply');
    backup.save('assets/a.png');
    backup.markCreated('assets/a.webp');
    final manifest = jsonDecode(File(p.join(backup.directory, 'manifest.json')).readAsStringSync());
    expect(manifest, {
      'label': 'optimize --apply',
      'saved': ['assets/a.png'],
      'created': ['assets/a.webp'],
    });
  });

  test('a stray directory in the backup root cannot hide the real sets', () {
    final backup = Backup.create(tmp.path, label: 'clean --delete');
    backup.save('assets/a.png');
    // Anything sorting after the timestamp would otherwise win: the names start
    // with the year, so a letter or a higher digit beats them.
    Directory(p.join(tmp.path, Backup.relativeRoot, 'zz-leftover')).createSync(recursive: true);
    final latest = Backup.latest(tmp.path);
    expect(latest, isNotNull);
    expect(latest!.directory, backup.directory);
    expect(latest.saved, ['assets/a.png']);
  });

  test('a path outside the project is refused rather than written somewhere else', () {
    final backup = Backup.create(tmp.path);
    backup.save('../outside.png');
    backup.save('/etc/hosts');
    expect(backup.saved, isEmpty);
    expect(backup.isEmpty, isTrue);
  });

  test('latest returns null when there is no backup, and delete removes the set', () {
    expect(Backup.latest(tmp.path), isNull);
    final backup = Backup.create(tmp.path);
    backup.save('assets/a.png');
    backup.delete();
    expect(Directory(backup.directory).existsSync(), isFalse);
  });

  test('backups live in a dot-directory, out of the analyzer\'s way', () {
    final backup = Backup.create(tmp.path);
    backup.save('assets/a.png');
    final relative = p.relative(backup.directory, from: tmp.path);
    expect(relative, startsWith('.dart_tool/asset_helper/backup'));
    // A backed-up lib/main.dart keeps its path inside the set, so the folder
    // has to be one the analyzer skips.
    expect(p.split(relative).first, startsWith('.'));
  });
}
