import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/desktop_app.dart';
import 'package:payabo_mobile/desktop/desktop_controller.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/monzo_owner.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  final start = DateTime.utc(2026, 1, 1), end = DateTime.utc(2026, 12, 24);
  Json item(String id, int amount, {int day = 14}) => {
        'id': id,
        'currency': 'GBP',
        'account_id': 'acc_demo',
        'amount': amount,
        'created': DateTime.utc(2026, 11, day, 13).toIso8601String(),
        'settled': DateTime.utc(2026, 11, day, 17).toIso8601String(),
        'merchant': {'name': 'Store'},
        'category': 'eating_out'
      };
  MonzoOwner example(List<Json> rows) =>
      MonzoOwner((route, q) async => {'transactions': rows});

  test('Monzo balance refresh is scoped, excludes Pots and retains activity',
      () async {
    final feed =
        await example([item('a', -300)]).activity('acc_demo', start, end);
    final first = reviewMonzo(Workspace(), feed, start);
    final w = first.review.next;
    final at = end.add(const Duration(hours: 1));
    final owner = MonzoOwner((route, q) async {
      expect(route, 'balance');
      expect(q.keys.single, 'account_id');
      return {'currency': 'GBP', 'balance': -1234, 'total_balance': 30000};
    });
    final balance = await owner.snapshot('acc_demo', at);
    final next = reviewMonzoBalance(w, balance).next;
    expect(next.balances[first.account]!.single.cleared, -1234);
    expect(next.balances[first.account]!.single.available, -1234);
    expect(next.links, w.links);
    expect(next.postings.keys, w.postings.keys);
    expect(w.balances, isEmpty);
    final other = await owner.snapshot('different', at);
    expect(() => reviewMonzoBalance(w, other), throwsFormatException);
    expect(reviewMonzoBalance(next, balance).next.balances[first.account],
        hasLength(1));
    expect(
        reviewMonzo(w, balance, start)
            .review
            .next
            .balances[first.account]!
            .single
            .cleared,
        -1234);
  });

  test('Validate Monzo balance currency, account, zero and integer pence',
      () async {
    for (final bad in <Json>[
      {'currency': 'EUR'},
      {'balance': 1.5},
      {'balance': null},
      {'account_id': 'other'}
    ]) {
      final owner =
          MonzoOwner((_, q) async => {'currency': 'GBP', 'balance': 1, ...bad});
      await expectLater(owner.snapshot('acc_demo', end), throwsFormatException);
    }
    final zero =
        await MonzoOwner((_, q) async => {'currency': 'GBP', 'balance': 0})
            .snapshot('acc_demo', end);
    expect(zero.balance!.cleared, 0);
  });

  test(
      'Only open UK accounts. A full page splits by time and overlapping transactions appear once',
      () async {
    var requests = 0;
    final owner = MonzoOwner((route, q) async {
      if (route == 'accounts') {
        return {
          'accounts': [
            {'id': 'old', 'closed': true},
            {
              'id': 'acc_demo',
              'type': 'uk_retail_joint',
              'description': 'House'
            },
            {'id': 'other', 'type': 'uk_business'},
            {'id': 'eur', 'currency': 'EUR'}
          ]
        };
      }
      expect(route, 'transactions');
      expect(q['account_id'], 'acc_demo');
      expect(q['limit'], '100');
      requests++;
      return {
        'transactions': requests == 1
            ? List.generate(100, (i) => item('$i', -500))
            : [item('a', -500), if (requests == 3) item('b', -800)]
      };
    });
    expect((await owner.accounts()).single.label, contains('Joint'));
    final feed = await owner.activity('acc_demo', start, end);
    expect(requests, 3);
    expect(feed.rows, hasLength(2));
    expect(feed.account, isNot('acc_demo'));
    expect(feed.rows.first.entry.category, 'eating out');
    expect(feed.rows.first.entry.merchant, 'Store');
    expect(feed.balance, isNull);
  });
  test('Pending, declined and pot movements stay out of personal spending',
      () async {
    final rows = [
      item('settled', -350),
      {...item('waiting', -750), 'settled': ''},
      {...item('failed', -1500), 'decline_reason': 'OTHER'},
      {...item('pot', -1300), 'scheme': 'uk_pot_transfer'},
      {
        ...item('credit', 650),
        'merchant': null,
        'counterparty': {'name': 'Example'}
      }
    ];
    final feed = await example(rows).activity('acc_demo', start, end);
    final original = Workspace()..addAccount('Bank');
    final first = reviewMonzo(original, feed, start);
    expect(original.accounts, hasLength(1));
    final w = first.review.next;
    final totals = Spending(w.entries(first.account));
    expect(totals.outgoing, 350);
    expect(totals.incoming, 650);
    expect(totals.transfers, 1);
    expect(
        w.entries(first.account).any((e) => e.merchant == 'Example'), isTrue);
    final second = reviewMonzo(w, feed, start);
    expect(second.review.added, 0);
    expect(second.review.changed, 0);
    expect(second.review.next.accounts, hasLength(2));
  });
  test(
      'Wrong account, unsupported currency, conflicts and denied history fail closed',
      () async {
    for (final rows in [
      [
        {...item('a', -100), 'currency': 'EUR'}
      ],
      [
        {...item('a', -100), 'account_id': 'wrong'}
      ],
      [item('a', -100), item('a', -200)]
    ]) {
      await expectLater(example(rows).activity('acc_demo', start, end),
          throwsFormatException);
    }
    final denied = MonzoOwner(
        (_, q) async => throw const MonzoRequestError(403, 'transactions'));
    await expectLater(denied.activity('acc_demo', start, end),
        throwsA(isA<MonzoRequestError>()));
  });
  test(
      'Full history extends a short import and a short replay preserves earlier entries',
      () async {
    final recent = DateTime.utc(2026, 10);
    final short =
        await example([item('a', -100)]).activity('acc_demo', recent, end);
    final full = await example([
      item('a', -100),
      {...item('b', -900), 'created': '2026-02-12T12:00:00Z'}
    ]).activity('acc_demo', start, end);
    final w = reviewMonzo(Workspace(), short, recent).review.next;
    final expanded = reviewMonzo(w, full, start);
    expect(expanded.review.added, 1);
    final next = reviewMonzo(expanded.review.next, short, recent).review.next;
    expect(next.entries(null), hasLength(2));
    expect(next.links.values.single['cutover'], '2026-01-01');
  });
  testWidgets('Sharing Monzo requires confirmation in Agent access',
      (tester) async {
    tester.view.physicalSize = const Size(1300, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('payabo-share-test-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final w = db.load(), primary = w.addAccount('Main');
    db.save(w);
    pairClient(db, 'Reviewer', primary,
        details: true, patterns: true, balances: true);
    final feed =
        await example([item('one', 1500)]).activity('acc_demo', start, end);
    final review = reviewMonzo(db.load(), feed, start);
    db.save(review.review.next);
    final c = DesktopController(Vault.openAt(dir), null, () async => null);
    await tester.pumpWidget(PayaboDesktop(open: () => c));
    await tester.pumpAndSettle();
    c.select(page: 5);
    await tester.pumpAndSettle();
    final share = find.text('Share Monzo with Reviewer');
    await tester.ensureVisible(share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(db.grants.single['accounts'], [primary]);
    await tester.tap(find.text('SHARE ACCOUNT'));
    await tester.pumpAndSettle();
    expect(db.grants.single['accounts'], [primary, review.account]);
    expect(share, findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isWindows);
  test(
      'A new account is private until shared. Transfer candidates are scoped, ambiguous and read only',
      () async {
    final dir = Directory.systemTemp.createTempSync('payabo-mon-test-');
    final db = Vault.openAt(dir);
    addTearDown(() {
      db.close();
      dir.deleteSync(recursive: true);
    });
    final w = db.load(), id = w.addAccount('Main');
    w.addManual(
        id,
        StatementEntry(
            DateTime.utc(2026, 11, 14), 'Own bank', 'Payments', -1500, false));
    db.save(w);
    final key = pairClient(db, 'Reviewer', id, details: true, patterns: true);
    final gid = db.grants.single['id'] as String;
    db.setCategorisation(gid, true);
    final agent = LocalAgent(db, key, clock: () => end);
    agent.handle({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize'});
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
    final feed = await example([
      item('one', 1500),
      item('two', 1500, day: 16),
      item('late', 1500, day: 17)
    ]).activity('acc_demo', start, end);
    final review = reviewMonzo(db.load(), feed, start);
    db.save(review.review.next);
    Json lookup() => agent.handle({
          'jsonrpc': '2.0',
          'method': 'tools/call',
          'id': 3,
          'params': {
            'name': 'payabo_find_transfer_matches',
            'arguments': {
              'from': '2026-11-14',
              'to': '2026-11-14',
              'sourceAccountId': id,
              'destinationAccountId': review.account
            }
          }
        })!;
    expect(lookup(), contains('error'));
    expect(() => db.includeMonzo(gid, id), throwsFormatException);
    db.includeMonzo(gid, review.account);
    expect(db.grants.single['planning'], isFalse);
    final answer =
        jsonDecode(lookup()['result']['content'][0]['text'] as String) as Json;
    expect(answer['records'], hasLength(2));
    expect(answer['records'][0]['ambiguous'], isTrue);
    expect(db.load().entries(id).single.transfer, isFalse);
    expect(db.pending, isEmpty);
    db.revoke(gid);
    expect(lookup(), contains('error'));
  }, skip: !Platform.isWindows);
}
