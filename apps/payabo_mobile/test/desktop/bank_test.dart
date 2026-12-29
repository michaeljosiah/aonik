import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/aonik_banking.dart';
import 'package:payabo_mobile/desktop/bank_feeds.dart';
import 'package:payabo_mobile/desktop/starling_owner.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/windows_statement_store.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  test('Bills Space selects one confirmed payee, reference and account only',
      () async {
    final time = DateTime.utc(2026, 11, 20);
    final since = {sha256.convert(utf8.encode('one')).toString(): time};
    final row = <String, dynamic>{
      'counterPartyName': 'Virgin Media',
      'reference': 'synthetic',
      'status': 'SETTLED',
      'direction': 'OUT',
      'source': 'DIRECT_DEBIT',
      'amount': {'currency': 'GBP', 'minorUnits': 2100},
      'feedItemUid': 'bill',
      'transactionTime': time.toIso8601String()
    };
    var otherReference = false;
    Future<List<BankFeed>> read(BillsQuery query) =>
        starlingChanges((route, params) async {
          if (route == 'accounts') {
            return {
              'accounts': [
                for (final id in ['one', 'two'])
                  {
                    'currency': 'GBP',
                    'accountUid': id,
                    'defaultCategory': 'main'
                  }
              ]
            };
          }
          if (route == 'account/one/spaces') {
            return {
              'savingsGoals': [
                {'name': 'Bills', 'savingsGoalUid': 'bills'},
                {'name': 'Other', 'savingsGoalUid': 'other'}
              ]
            };
          }
          expect(route, 'feed/account/one/category/bills');
          return {
            'feedItems': [
              row,
              {
                ...row,
                'counterPartyName': 'Virgin Money',
                'feedItemUid': 'card'
              },
              {...row, 'source': 'SPACE_TRANSFER'},
              {...row, 'status': 'PENDING', 'feedItemUid': 'pending'},
              {...row, 'direction': 'IN'},
              {
                ...row,
                'source': 'FASTER_PAYMENTS_OUT',
                'feedItemUid': 'payment'
              },
              {
                ...row,
                'source': 'INTERNAL_TRANSFER',
                'feedItemUid': 'internal'
              },
              {
                ...row,
                'source': 'CARD_REFUND',
                'direction': 'IN',
                'feedItemUid': 'refund'
              },
              if (otherReference)
                {...row, 'reference': 'different', 'feedItemUid': 'bill2'}
            ]
          };
        }, 'Starling Direct', time, since: since, billsPayee: query);
    final query = BillsQuery('Virgin Media');
    final result = (await read(query)).single;
    expect(result.rows.single.reference, 'bill');
    expect(result.rows.single.entry.pence, -2100);
    expect(query.series, hasLength(64));
    otherReference = true;
    expect((await read(query)).single.rows.single.reference, 'bill');
    final all = BillsQuery.all(
        payee: query.payee, series: query.series, space: query.space);
    final payments = (await read(all)).single.rows;
    expect(payments.map((r) => r.reference),
        ['bill', 'card', 'pending', 'payment', 'refund', 'bill2']);
    expect(all.matchingDebits, {'bill', 'pending'});
    expect(
        payments
            .where((r) => r.entry.category == 'Bills Space · Direct debit')
            .map((r) => r.reference),
        ['bill', 'pending']);
    expect(payments[4].entry.refund, isTrue);
    await expectLater(
        read(BillsQuery.all(space: 'new-space')), throwsFormatException);
    await expectLater(read(BillsQuery('Virgin Media')), throwsFormatException);
    row['reference'] = '';
    await expectLater(read(BillsQuery('Virgin Media')), throwsFormatException);
  });
  final day = DateTime.utc(2026, 11, 2);
  final entry = StatementEntry(day, 'Market', 'Food', -1700, false);
  BankFeed feed(String status, {DateTime? asOf}) => BankFeed('Starling Sandbox',
      'bank', 'GBP', [FeedRow('a', entry, status)], asOf ?? day);

  test(
      'Replay, pending settlement, reversal, cutover and owner mapping preserve manual activity',
      () {
    final start = Workspace();
    final owner = start.addAccount('Current'),
        other = start.addAccount('Other');
    start.apply(start.preview(owner, [entry]));
    start.addManual(owner, entry);
    final initial = reviewFeed(start, owner, feed('pending'), day);
    expect(initial.excluded, 1);
    expect(initial.pending, 1);
    expect(initial.next.entries(owner), hasLength(1));
    expect(start.entries(owner), hasLength(2));
    final posted = reviewFeed(initial.next, owner, feed('settled'), day);
    expect(posted.next.entries(owner), hasLength(2));
    expect(posted.changed, 1);
    posted.next.postings.values.last.override = 'Groceries';
    final replay = reviewFeed(posted.next, owner, feed('settled'), day);
    expect(replay.added + replay.changed + replay.excluded, 0);
    expect(replay.next.entries(owner).any((e) => e.category == 'Groceries'),
        isTrue);
    expect(() => reviewFeed(replay.next, other, feed('settled'), day),
        throwsFormatException);
    expect(
        () => reviewFeed(
            replay.next, owner, feed('settled', asOf: DateTime.utc(2020)), day),
        throwsFormatException);
    final reversed = reviewFeed(replay.next, owner, feed('reversed'), day);
    expect(reversed.reversed, 1);
    expect(reversed.next.entries(owner).single.reason, 'Manual');
  });

  test(
      '403 identifies missing scopes without exposing identity or other grants',
      () async {
    final error = await explainStarlingDenial('accounts', (route, query) async {
      expect(route, 'identity/token');
      expect(query, isEmpty);
      return {
        'accountHolderUid': 'private-id',
        'scopes': ['balance:read', 'metadata:edit', 'transaction:read']
      };
    }, includeBalance: true);
    expect(error.message, contains('Missing: account-list:read.'));
    expect(error.message, isNot(contains('private-id')));
    expect(error.message, isNot(contains('metadata:edit')));
  });

  test('403 preserves the failed operation when scope lookup fails', () async {
    final error = await explainStarlingDenial('accounts/private-id/balance',
        (_, __) async => throw const HttpException('private details'),
        includeBalance: true);
    expect(error.message, contains('balance:read'));
    expect(error.message, contains('Could not verify scopes'));
    expect(error.message, isNot(contains('private')));
  });

  test(
      'Initial Starling request stays inside a year and retries in contiguous ranges on 400',
      () async {
    final now = DateTime.utc(2026, 12, 24, 12, 15, 3, 123, 456);
    final end = DateTime.utc(2026, 12, 24, 12, 15, 3, 123);
    final start = end.subtract(const Duration(days: 364));
    final boundary = end.subtract(const Duration(days: 28));
    final calls = <String>[];
    var upper = end;
    final result = await starlingChanges((route, q) async {
      calls.add(route);
      if (route == 'accounts') {
        return {
          'accounts': [
            {
              'currency': 'GBP',
              'accountUid': 'sample',
              'defaultCategory': 'main'
            }
          ]
        };
      }
      if (route == 'feed/account/sample/category/main') {
        expect(q, {'changesSince': start.toIso8601String()});
        throw StarlingRequestFailed(400, route);
      }
      expect(route, 'feed/account/sample/category/main/transactions-between');
      final to = DateTime.parse(q['maxTransactionTimestamp']!);
      final from = DateTime.parse(q['minTransactionTimestamp']!);
      expect(to, upper);
      expect(to.difference(from), const Duration(days: 28));
      upper = from;
      return {
        'feedItems': [
          if (from == boundary || to == boundary)
            {
              'feedItemUid': 'boundary',
              'direction': 'OUT',
              'status': 'SETTLED',
              'amount': {'currency': 'GBP', 'minorUnits': 123},
              'transactionTime': boundary.toIso8601String()
            }
        ]
      };
    }, 'Starling Direct', now);
    expect(calls, hasLength(15));
    expect(upper, start);
    expect(result.single.rows.single.entry.pence, -123);
  });

  test('Balance rejection stops before activity and hides account identifiers',
      () async {
    final calls = <String>[];
    await expectLater(
        starlingChanges((route, query) async {
          calls.add(route);
          if (route == 'accounts') {
            return {
              'accounts': [
                {
                  'currency': 'GBP',
                  'accountUid': 'private',
                  'defaultCategory': 'main'
                }
              ]
            };
          }
          throw StarlingRequestFailed(400, route);
        }, 'Starling Direct', day, includeBalance: true),
        throwsA(isA<StarlingRequestFailed>().having((e) => e.message, 'message',
            'Starling returned HTTP 400 during balance retrieval.')));
    expect(calls, ['accounts', 'accounts/private/balance']);
  });

  test('Owner selection precedes requests for balances and activity', () async {
    final calls = <String>[];
    Future<Map<String, dynamic>> fetch(
        String route, Map<String, String> query) async {
      calls.add(route);
      if (route == 'accounts') {
        return {
          'accounts': [
            {'currency': 'EUR'},
            for (final name in ['one', 'two'])
              {
                'currency': 'GBP',
                'name': name,
                'accountUid': name,
                'defaultCategory': 'main'
              }
          ]
        };
      }
      if (route == 'accounts/two/balance') {
        return {
          'clearedBalance': {'currency': 'GBP', 'minorUnits': 123}
        };
      }
      if (route == 'feed/account/two/category/main') {
        return {'feedItems': <Map<String, dynamic>>[]};
      }
      throw StateError('Unexpected bank request');
    }

    final cancelled = await starlingChanges(fetch, 'Starling Direct', day,
        includeBalance: true, chooseAccount: (_) => null);
    expect(cancelled, isEmpty);
    expect(calls, ['accounts']);
    calls.clear();
    final selected = await starlingChanges(fetch, 'Starling Direct', day,
        includeBalance: true, chooseAccount: (names) {
      expect(names, ['one', 'two']);
      return 1;
    });
    expect(selected.single.name, 'two');
    expect(calls,
        ['accounts', 'accounts/two/balance', 'feed/account/two/category/main']);
  });

  test(
      'Starling sandbox contract filters currency and separates Spaces and refunds',
      () async {
    final data = await starlingChanges((route, query) async {
      if (route == 'accounts') {
        return {
          'accounts': [
            {
              'accountUid': 'private',
              'currency': 'GBP',
              'defaultCategory': 'main'
            },
            {'accountUid': 'skip', 'currency': 'EUR'},
          ]
        };
      }
      expect(route, 'feed/account/private/category/main');
      expect(query['changesSince'], isNotEmpty);
      return {
        'feedItems': [
          for (final type in [
            'CARD_PAYMENT',
            'INTERNAL_TRANSFER',
            'CARD_PAYMENT_REFUND'
          ])
            {
              'feedItemUid': type,
              'amount': {'currency': 'GBP', 'minorUnits': 105},
              'direction': type.endsWith('REFUND') ? 'IN' : 'OUT',
              'status': 'SETTLED',
              'transactionTime': day.toIso8601String(),
              'source': type,
              'counterPartyName': 'Market'
            }
        ]
      };
    }, 'Starling Sandbox', day);
    expect(data.single.account, isNot(contains('private')));
    final totals = Spending(data.single.rows.map((e) => e.entry));
    expect(totals.net, 0);
    expect(totals.transfers, 1);
    expect(totals.refunds, 105);
    if (Platform.isWindows) {
      final folder = await Directory.systemTemp.createTemp('bank-');
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/test.payabofeed');
      await file.writeAsBytes(protectWindowsData(
          utf8.encode(jsonEncode({'version': 1, 'accounts': data})),
          protect: true));
      expect((await readOwnerFeed(file)).single.rows, hasLength(3));
    }
  });

  test(
      'Plaid hosted sandbox contract covers complete, update, replay, missing rows and disconnect',
      () async {
    final calls = <String>[];
    var removed = false;
    final bank = AonikBanking((route, body) async {
      calls.add(route);
      if (route.endsWith('desktop-providers')) {
        return [
          {'provider': 'Plaid', 'sandbox': true, 'handoff': 'hosted'}
        ];
      }
      if (route.endsWith('sessions')) {
        expect(body?['hostedLink'], isTrue);
        expect(body?['mode'],
            body?.containsKey('connectionId') == true ? 'update' : 'connect');
        return {
          'launchToken': 'https://secure.plaid.com/link/session',
          'accountLinkSessionId': 'one'
        };
      }
      if (route.endsWith('exchanges')) {
        expect(body?['temporaryCode'], 'hosted-complete');
        return {};
      }
      if (route.endsWith('sync')) {
        return {
          'syncStatus': 'TransactionsSyncComplete',
          'transactionsSkipped': 0,
          'syncedAt': day.toIso8601String()
        };
      }
      if (route.contains('/transactions?')) {
        return [
          if (!removed)
            {
              'personalAccountId': 'acct',
              'sourceType': 'linked_account_sync',
              'personalTransactionId': 'remote',
              'amount': -17.05,
              'merchant': 'Market',
              'occurredAt': day.toIso8601String(),
              'currency': 'GBP',
              'category': 'Food'
            },
          {'sourceType': 'manual'},
        ];
      }
      if (route.endsWith('disconnect')) return {};
      return [
        {'provider': 'Plaid', 'connectionId': 'link'}
      ];
    });
    expect((await bank.providers()).single['sandbox'], isTrue);
    await bank.finish((await bank.start()).id);
    expect((await bank.connections()).single['connectionId'], 'link');
    await bank.finish((await bank.start(connection: 'link')).id);
    final start = Workspace();
    final id = start.addAccount('Plaid');
    Future<BankFeed> refresh() => bank.refresh('link', 'acct', 'Current');
    final fresh = reviewFeed(start, id, await refresh(), day);
    expect(fresh.next.entries(null).single.pence, -1705);
    expect(reviewFeed(fresh.next, id, await refresh(), day).added, 0);
    removed = true;
    expect(reviewFeed(fresh.next, id, await refresh(), day).reversed, 1);
    await bank.disconnect('link');
    expect(calls.last, endsWith('/link/disconnect'));
  });

  test(
      'Rejects unsafe redirect, failed consent, skipped rows and mismatched accounts',
      () async {
    for (final url in [
      'http://secure.plaid.com',
      'https://plaid.com.bad.example',
      'https://user@secure.plaid.com'
    ]) {
      await expectLater(
          AonikBanking((_, body) async => {'launchToken': url}).start(),
          throwsFormatException);
    }
    for (final value in ['ActionRequired', 'TransactionsSyncComplete']) {
      await expectLater(
          AonikBanking((_, body) async => {
                'syncStatus': value,
                'transactionsSkipped': 1
              }).refresh('a', 'b', 'c'),
          throwsFormatException);
    }
    final bad = AonikBanking((route, body) async => route.endsWith('sync')
        ? {'syncStatus': 'TransactionsSyncComplete', 'transactionsSkipped': 0}
        : [
            {'sourceType': 'linked_account_sync', 'personalAccountId': 'other'}
          ]);
    await expectLater(bad.refresh('a', 'b', 'c'), throwsFormatException);
  });
}
