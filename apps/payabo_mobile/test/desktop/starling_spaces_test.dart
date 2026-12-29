import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/daily_sync.dart';
import 'package:payabo_mobile/desktop/insights.dart';
import 'package:payabo_mobile/desktop/position.dart';
import 'package:payabo_mobile/desktop/starling_spaces.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  final now = DateTime.utc(2026, 11, 22);
  final tomorrow = now.add(const Duration(days: 1));
  Json amount(int p) => {'minorUnits': p, 'currency': 'GBP'};
  Json mainBalance(int total) => {
        'clearedBalance': amount(8000),
        'effectiveBalance': amount(7500),
        'totalEffectiveBalance': amount(total + 7500)
      };
  Json goal(String uid, int value, {String title = 'Projects'}) =>
      {'savingsGoalUid': uid, 'name': title, 'totalSaved': amount(value)};
  StarlingSpaces snapshot(int saved,
          {DateTime? date, String title = 'Projects'}) =>
      StarlingSpaces.read(
          mainBalance(saved + 100),
          {
            'savingsGoals': [
              goal('a', saved, title: title),
              goal('b', 0, title: 'Empty')
            ],
            'spendingSpaces': [
              {'spaceUid': 'c', 'balance': amount(100), 'name': 'Bills'}
            ]
          },
          date ?? now);
  late Workspace w;
  late String bank;
  BankFeed feed(DateTime at) =>
      BankFeed('Starling Direct', 'mapped', 'UK', [], at,
          balance: BalancePoint(at, 8000, 7500, 'Starling Direct'));
  setUp(() {
    final original = Workspace();
    bank = original.addAccount('Main');
    w = reviewFeed(original, bank, feed(now), now).next;
  });
  String find(Workspace a) =>
      a.accounts.keys.firstWhere((id) => a.accounts[id]!.endsWith('Projects'));
  void split(Workspace x) => StarlingSpaces.split(x, bank, find(x),
      first: 'A', firstTarget: 60000, remainder: 'B', remainderTarget: 180000);

  test(
      'Reconcile all spaces once, preserve name changes, goals and history without inflating forecast cash',
      () {
    final a = snapshot(170000).apply(w, bank, enable: true);
    expect(w.accounts, hasLength(1));
    expect(a.accounts, hasLength(4));
    final id = find(a);
    split(a);
    final repeat = snapshot(170000).apply(a.copy(), bank);
    expect(repeat.balances[id], hasLength(1));
    expect(repeat.goals['B']!.saved, 110000);
    final pos = Position(Insights(repeat, repeat.accounts.keys.toSet(), now));
    expect(pos.report(includeItems: true)['assets'], 178100);
    expect(pos.opening, 7500);
    expect(repeat.postings, isEmpty);
    final updated = reviewFeed(repeat, bank, feed(tomorrow), now).next;
    final b =
        snapshot(50000, date: tomorrow, title: 'Renamed').apply(updated, bank);
    expect(b.accounts[id], endsWith('Renamed'));
    expect(b.balances[id], hasLength(2));
    expect(b.goals['A']!.saved, 50000);
    expect(b.goals['B']!.saved, 0);
    expect(() => snapshot(70000).apply(b, bank), throwsFormatException);
    final c = StarlingSpaces.read(
            mainBalance(0), {'savingsGoals': <Json>[]}, tomorrow)
        .apply(b, bank);
    expect(c.balances[id]!.first.cleared, 0);
    expect(c.goals['A']!.saved, 0);
    expect(c.balances[id]!.last.cleared, 170000);
  });
  test(
      'Reject an incomplete or foreign snapshot, duplicate identifiers and malformed money',
      () {
    for (final bad in <Json>[
      {},
      {
        'spaces': [goal('a', 0)]
      },
      {
        'savingsGoals': [goal('a', 100), goal('a', 0)]
      },
      {
        'savingsGoals': [goal('a', -10), goal('b', 110)]
      },
      {
        'savingsGoals': [
          {
            ...goal('a', 100),
            'totalSaved': {'currency': 'USD', 'minorUnits': 100}
          }
        ]
      },
      {
        'savingsGoals': [
          {...goal('a', 100), 'totalSaved': null}
        ]
      },
    ]) {
      expect(() => StarlingSpaces.read(mainBalance(100), bad, now),
          throwsFormatException);
    }
    expect(() => snapshot(20000).apply(w, bank), throwsFormatException);
  });
  test(
      'Manual goals are never overwritten and reserve does not reduce tax debt',
      () {
    final a = snapshot(70000).apply(w, bank, enable: true);
    split(a);
    a.goals['B'] = (target: 1000, saved: 10);
    final debt = a.addAccount('Tax');
    a.configure(debt, AccountProfile(AccountType.tax, funding: bank));
    a.recordValue(debt, now, 180000, source: 'Estimate');
    final b = snapshot(120000, date: tomorrow).apply(a.copy(), bank);
    expect(b.profile(debt).type, AccountType.tax);
    expect(b.balances[debt]!.first.cleared, -180000);
    expect(b.goals['B']!.saved, 10);
    expect(b.links[bank]!['spaceSync']['split']['paused'], true);
    expect(() => split(b), throwsFormatException);
  });
  if (!Platform.isWindows) return;
  test(
      'Daily sync refreshes enabled spaces and preserves last good snapshot on error',
      () async {
    final dir = Directory.systemTemp.createTempSync('payabo-spaces-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    db.load();
    db.save(w);
    final service = DailySync(dir);
    Future<List<BankFeed>> fetch(Map<String, DateTime> since) async =>
        [feed(now)];
    await service.configure(db, 'synthetic', fetch, () async {});
    await service.refreshSpaces(db,
        enable: true, fetchSpaces: () async => snapshot(3000));
    final id = find(db.load());
    await service.refresh(db, (_) => fetch,
        fetchSpaces: () async => snapshot(11000, date: tomorrow));
    expect(db.load().balances[id]!.first.cleared, 11000);
    await expectLater(
        service.refresh(db, (_) => fetch,
            fetchSpaces: () async => throw const FormatException()),
        throwsFormatException);
    expect(service.status, contains('failed'));
    expect(db.load().balances[id]!.first.cleared, 11000);
  });
}
