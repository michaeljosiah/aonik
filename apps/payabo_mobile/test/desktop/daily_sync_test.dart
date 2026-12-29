import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/daily_sync.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/owner_sync.dart';
import 'package:payabo_mobile/desktop/starling_owner.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  if (!Platform.isWindows) return;
  late Directory dir;
  late Vault db;
  late DailySync service;
  final start = DateTime.utc(2026, 8, 1);
  const dummy = 'synthetic-local-credential';
  var n = 0;
  BankFeed feed() => BankFeed(
      'Starling Direct',
      'mapped',
      'Demo',
      [
        FeedRow(
            'one',
            StatementEntry(start, 'Example', 'Shopping', -500, false),
            'settled')
      ],
      start.add(Duration(hours: n++)));
  Future<List<BankFeed>> fetch(Map<String, DateTime> since) async {
    expect(since.keys.single, 'mapped');
    return [feed()];
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('payabo-test-daily-');
    db = Vault.openAt(dir);
    final w = db.load(), id = w.addAccount('Local');
    db.save(reviewFeed(w, id, feed(), start).next);
    service = DailySync(dir);
  });
  tearDown(() {
    db.close();
    dir.deleteSync(recursive: true);
  });
  test(
      'Daily consent validates the account, protects the token, deduplicates and stops on removal',
      () async {
    var registrations = 0;
    await service.configure(db, dummy, fetch, () async {
      registrations++;
    });
    expect(registrations, 1);
    expect(service.enabled, isTrue);
    expect(
        dir
            .listSync()
            .whereType<File>()
            .firstWhere((f) => f.path.endsWith('.dpapi'))
            .readAsBytesSync()
            .toString(),
        isNot(contains(dummy.codeUnits.join(', '))));
    final second = Vault.openAt(dir)..load();
    await service.refresh(db, (token) {
      expect(token, dummy);
      return fetch;
    });
    expect(second.needsRefresh, isTrue);
    expect(second.load().postings, hasLength(1));
    second.close();
    service.forget();
    expect(service.enabled, isFalse);
    await expectLater(
        service.refresh(db, (_) => throw StateError('no request')),
        throwsFormatException);
  });
  test(
      'Selected direct debits keep a separate cursor, deduplicate and honour stop',
      () async {
    await service.configure(db, dummy, fetch, () async {});
    final w = db.load();
    final id = w.accounts.keys.single;
    final synced = w.links[id]!['synced'];
    final first = StatementEntry(
        start, 'Media', 'Bills Space · Direct debit', -2200, false);
    BankFeed bills(String reference) => BankFeed(
        'Starling Direct',
        'mapped',
        'GBP',
        [FeedRow(reference, first, 'settled')],
        start.add(const Duration(days: 1)));
    final plan = reviewSpaceFeed(w, id, bills('a'));
    expect(plan.next.links[id]!['synced'], synced);
    expect(plan.added, 1);
    expect(reviewSpaceFeed(plan.next, id, bills('a')).added, 0);
    expect(() => reviewSpaceFeed(plan.next, id, bills('b')),
        throwsFormatException);
    plan.next.links[id]!['billsDebit'] = {
      'payee': 'Media',
      'series': 'a' * 64,
      'synced': start.toIso8601String()
    };
    final rule = CategoryRule(
        id, 'Media', false, first.category, null, 'Family bills', 'held');
    plan.next.categoryRules[rule.key] = rule;
    db.save(plan.next);
    var calls = 0;
    OwnerFetch readBills(String token, BillsQuery query) => (since) async {
          calls++;
          expect(token, dummy);
          expect(query.series, 'a' * 64);
          expect(query.cursor,
              since.values.single.subtract(const Duration(days: 2)));
          return [
            BankFeed(
                'Starling Direct',
                'mapped',
                'GBP',
                [
                  FeedRow(
                      'next',
                      StatementEntry(start.add(const Duration(days: 31)),
                          'Media', first.category, -2300, false),
                      'settled'),
                ],
                start.add(const Duration(days: 32)))
          ];
        };
    for (var i = 0; i < 2; i++) {
      await service.refresh(db, (_) => fetch, fetchBills: readBills);
    }
    expect(db.load().postings, hasLength(3));
    expect(db.load().postings.values.last.kind, 'held');
    expect(db.load().postings.values.last.override, 'Family bills');
    service.stopBills(db);
    await service.refresh(db, (_) => fetch, fetchBills: readBills);
    expect(calls, 2);
  });
  test('Full Bills sync replays, settles and reverses only Space payments',
      () async {
    await service.configure(db, dummy, fetch, () async {});
    final w = db.load();
    final id = w.accounts.keys.single;
    final bill = StatementEntry(start, 'Energy', 'Bills', -4500, false);
    final day = start.add(const Duration(days: 1));
    w.links[id]!['billsDebit'] = {
      'allPayments': true,
      'payee': '',
      'series': null,
      'space': 'b' * 64,
      'synced': start.toIso8601String()
    };
    db.save(w);
    var status = 'pending';
    Future<void> run() => service.refresh(db, (_) => fetch,
        fetchBills: (token, query) => (since) async {
              expect(query.allPayments, isTrue);
              expect(query.space, 'b' * 64);
              return [
                BankFeed(
                    'Starling Direct',
                    'mapped',
                    'GBP',
                    [
                      FeedRow('a', bill, status),
                      FeedRow('b', bill, 'settled'),
                      FeedRow('c', bill, 'reversed'),
                    ],
                    day)
              ];
            });
    await run();
    expect(db.load().entries(id), hasLength(2));
    status = 'settled';
    await run();
    await run();
    expect(db.load().entries(id), hasLength(3));
    expect(db.load().postings, hasLength(4));
    status = 'reversed';
    await run();
    final updated = db.load();
    expect(updated.entries(id), hasLength(2));
    final report = Insights(updated, {id}, day);
    final entries = report.all.map(report.transaction).toList();
    expect(entries.singleWhere((e) => e['space'] == 'Bills')['merchant'],
        'Energy');
    expect(
        entries
            .singleWhere((e) => e['merchant'] == 'Example')
            .containsKey('space'),
        isFalse);
    expect(report.coverage(id)['billsSpaceLastSync'], day.toIso8601String());
    expect(updated.batches.last['source'], 'Starling Direct · Bills Space');
    expect(updated.links[id]!['billsDebit']['synced'], day.toIso8601String());
    expect(
        () => reviewSpaceFeed(
            updated,
            id,
            BankFeed('Starling Direct', 'mapped', 'GBP',
                [FeedRow('one', bill, 'reversed')], day),
            allPayments: true),
        throwsFormatException);
    expect(
        () => reviewSpaceFeed(
            updated,
            id,
            BankFeed(
                'Starling Direct',
                'mapped',
                'GBP',
                [FeedRow('new', w.postings.values.first.original, 'settled')],
                day),
            allPayments: true),
        throwsFormatException);
  });
  test('Failed verification or scheduling does not leave a stored key',
      () async {
    await expectLater(
        service.configure(
            db, dummy, (_) async => [], () async => fail('no task')),
        throwsFormatException);
    expect(service.enabled, isFalse);
    await expectLater(
        service.configure(
            db, dummy, fetch, () async => throw const FormatException()),
        throwsFormatException);
    expect(service.enabled, isFalse);
  });
  test('Disconnect, changed mapping and cancellation cannot update the vault',
      () async {
    await service.configure(db, dummy, fetch, () async {});
    final revision = db.revision;
    await expectLater(
        service.refresh(
            db, (_) => (_) async => throw const HttpException('offline')),
        throwsA(isA<HttpException>()));
    expect(db.revision, revision);
    expect(service.status, contains('failed'));
    final w = db.load();
    w.links.values.single['remote'] = 'other';
    db.save(w);
    await expectLater(
        service.refresh(db, (_) => throw StateError('no request')),
        throwsFormatException);
    w.links.values.single['remote'] = 'mapped';
    db.save(w);
    await expectLater(
        service.refresh(
            db,
            (_) => (since) async {
                  service.forget();
                  return fetch(since);
                }),
        throwsFormatException);
    expect(service.status, 'Off');
  });
}
