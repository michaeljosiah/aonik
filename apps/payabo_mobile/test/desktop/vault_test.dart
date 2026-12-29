import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';
import 'package:payabo_mobile/desktop/workspace.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  final sample = parseStarlingCsv(
      File('docs/desktop/starling-example.csv').readAsStringSync());
  test('Multiset import keeps equal purchases and scopes overlap to an account',
      () {
    final w = Workspace();
    final a = w.addAccount('Main'), b = w.addAccount('Second');
    w.apply(w.preview(a, [sample.first, sample.first]));
    expect(w.preview(a, [sample.first, sample.first]).repeat, isTrue);
    final overlap =
        w.preview(a, [sample.first, sample.first, sample.first, sample.last]);
    expect(overlap.overlap, hasLength(2));
    expect(overlap.additions, hasLength(2));
    w.apply(overlap, keep: {0});
    expect(w.entries(a), hasLength(5));
    expect(w.preview(b, [sample.first]).overlap, isEmpty);
    expect(w.batches.last['skipped'], 1);
  });

  test(
      'Portable backup restores to an independent store, rejects a wrong key and tampering',
      () async {
    final w = Workspace();
    w.apply(w.preview(w.addAccount('Current'), sample));
    w.links['x'] = {'provider': 'Private'};
    final first = await PortableBackup.create(w);
    final other = await PortableBackup.create(w);
    expect(first.key, isNot(other.key));
    await expectLater(
        PortableBackup.read(first.bytes, other.key), throwsFormatException);
    final restored = await PortableBackup.read(first.bytes, first.key);
    expect(Spending(restored.entries(null)).net, 257005);
    expect(restored.links, isEmpty);
    if (Platform.isWindows) {
      final target = await Directory.systemTemp.createTemp('restore-');
      addTearDown(() => target.delete(recursive: true));
      final db = Vault.openAt(target);
      addTearDown(db.close);
      db.load();
      db.save(restored);
      expect(db.load().entries(null), hasLength(13));
    }
    first.bytes.last ^= 1;
    await expectLater(
        PortableBackup.read(first.bytes, first.key), throwsFormatException);
  });

  test(
      'M1 migration, protection, optimistic concurrency and interrupted import rollback',
      () async {
    final dir = await Directory.systemTemp.createTemp('vault-');
    addTearDown(() => dir.delete(recursive: true));
    final v1 = WindowsStatementStore(File('${dir.path}/statement.v1'));
    await v1.save(sample);
    final db = Vault.openAt(dir);
    addTearDown(db.close);
    final second = Vault.openAt(dir);
    addTearDown(second.close);
    final stale = second.load();
    final w = db.load();
    w.apply(
        w.preview(w.addAccount('My test current account'), await v1.read()));
    db.save(w);
    expect(() => second.save(stale), throwsFormatException);
    final file = File('${dir.path}/payabo.db');
    expect(String.fromCharCodes(await file.readAsBytes()),
        isNot(contains('My test current account')));
    final fault = sqlite3.open(file.path);
    addTearDown(fault.dispose);
    fault.execute(
        "CREATE TRIGGER interrupt BEFORE INSERT ON history BEGIN SELECT RAISE(ABORT,'disk full'); END;");
    w.addManual(w.accounts.keys.first, sample.first);
    expect(() => db.save(w), throwsA(isA<SqliteException>()));
    expect(second.load().entries(null), hasLength(13));
    expect(await v1.read(), hasLength(13));
  }, skip: !Platform.isWindows);
}
