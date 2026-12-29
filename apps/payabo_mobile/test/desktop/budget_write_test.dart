import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  if (!Platform.isWindows) return;
  late Directory dir;
  late Vault db;
  late LocalAgent agent;
  late String grantId;
  late String visible;
  late String hidden;
  late String postingId;
  final budget = {'budgetCategory': 'Eating Out', 'monthlyLimit': 35000};

  Json request(String code, [Json args = const {}]) => agent.handle({
        'jsonrpc': '2.0',
        'method': 'tools/call',
        'id': 3,
        'params': {'name': 'payabo_$code', 'arguments': args}
      })!;
  Json data(Json response) =>
      jsonDecode(response['result']['content'][0]['text'] as String) as Json;
  List<String> visibleTools() => (agent.handle(
              {'jsonrpc': '2.0', 'method': 'tools/list', 'id': 4})!['result']
          ['tools'] as List)
      .map((t) => t['name'] as String)
      .toList();

  setUp(() {
    dir = Directory.systemTemp.createTempSync('payabo-budget-write-');
    db = Vault.openAt(dir);
    final w = db.load();
    visible = w.addAccount('Visible');
    hidden = w.addAccount('Hidden');
    final p = Posting(
        hidden,
        'Synthetic',
        StatementEntry(DateTime.utc(2026, 12, 20), 'Private test merchant',
            'Eating Out', -2500, false));
    postingId = p.id;
    w.postings[p.id] = p;
    w.putBudget('Groceries', 10000);
    db.save(w);
    final key = pairClient(db, 'Test client', visible);
    grantId = db.grants.single['id'] as String;
    agent = LocalAgent(db, key);
    agent.handle({'jsonrpc': '2.0', 'method': 'initialize', 'id': 1});
    agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
  });
  tearDown(() {
    db.close();
    dir.deleteSync(recursive: true);
  });

  test('owner opt-in is off by default and does not expand account access', () {
    expect(visibleTools(), isNot(contains('payabo_set_budget')));
    expect(request('set_budget', budget), contains('error'));
    expect(db.load().budgets, {'Groceries': 10000});
    db.setBudgetWriteAccess(grantId, true);
    final tools = visibleTools();
    expect(tools, contains('payabo_set_budget'));
    expect(tools, isNot(contains('payabo_get_budget_status')));
    expect(tools, isNot(contains('payabo_search_transactions')));
    expect(tools, isNot(contains('payabo_propose_transaction_categories')));
    expect(db.grants.single['accounts'], [visible]);
    expect(db.grants.single['planning'], false);
    final saved = data(request('set_budget', budget));
    expect(saved, {
      'status': 'saved',
      'category': 'Eating Out',
      'monthlyLimit': 35000,
      'currency': 'GBP',
      'unit': 'pence',
      'changed': true,
      'period': 'calendar month',
      'includesSubcategories': true
    });
    final w = db.load();
    expect(w.budgets, {'Groceries': 10000, 'Eating Out': 35000});
    expect(w.postings[postingId]!.original.pence, -2500);
    expect(w.postings[postingId]!.account, hidden);
    expect(db.pending, isEmpty);
    expect(db.audit.first['tool'], 'payabo_set_budget');
    expect(db.audit.first['monthlyLimit'], 35000);
    final rev = db.revision;
    expect(data(request('set_budget', budget))['changed'], false);
    expect(db.load().budgets['Eating Out'], 35000);
    expect(db.revision, rev);
    final changed = data(request(
        'set_budget', {'budgetCategory': 'EATING OUT', 'monthlyLimit': 32000}));
    expect(changed['changed'], true);
    expect(changed.containsKey('previous'), false);
    expect(db.load().budgets['Eating Out'], 32000);
  });

  test(
      'disable and revoke stop writes; invalid and overlapping limits fail closed',
      () {
    db.setBudgetWriteAccess(grantId, true);
    data(request('set_budget', budget));
    for (final bad in [
      {'budgetCategory': 'Eating Out', 'monthlyLimit': 0},
      {'budgetCategory': 'Income', 'monthlyLimit': 200},
      {'budgetCategory': 'Private non-stock', 'monthlyLimit': 200},
      {'budgetCategory': 'Eating Out > Fast Food', 'monthlyLimit': 200},
      {...budget, 'accountId': hidden},
    ]) {
      expect(request('set_budget', bad), contains('error'));
    }
    expect(db.load().budgets, {'Groceries': 10000, 'Eating Out': 35000});
    db.setBudgetWriteAccess(grantId, false);
    expect(visibleTools(), isNot(contains('payabo_set_budget')));
    expect(request('set_budget', {...budget, 'monthlyLimit': 30000}),
        contains('error'));
    db.setBudgetWriteAccess(grantId, true);
    db.revoke(grantId);
    expect(request('set_budget', {...budget, 'monthlyLimit': 30000}),
        contains('error'));
    expect(db.load().budgets['Eating Out'], 35000);
  });
}
