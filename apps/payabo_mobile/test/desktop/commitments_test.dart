import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/statement.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

DateTime day(String d) => isoDay(d);
BillCommitment bill(String id, String account,
        {String merchant = 'Synthetic rent',
        String scope = 'held',
        String method = 'manual',
        String policy = 'exact',
        int amount = 90000,
        int? maxAmount,
        String first = '2027-01-27',
        String frequency = 'monthly'}) =>
    BillCommitment(
        id: id,
        name: 'Bill $id',
        account: account,
        merchant: merchant,
        category: 'Synthetic',
        scope: scope,
        method: method,
        frequency: frequency,
        firstDue: day(first),
        minAmount: amount,
        maxAmount: maxAmount ?? amount,
        businessDay: policy,
        priority: 1,
        leadDays: 2,
        graceDays: 2);
void post(Workspace w, String a, String date, int amount,
    {String merchant = 'Synthetic rent',
    bool held = true,
    bool transfer = false,
    String status = 'settled',
    String? remote}) {
  final p = Posting(
      a,
      'Synthetic',
      StatementEntry(day(date), merchant, 'Synthetic', amount, transfer,
          held: held),
      status: status,
      remote: remote);
  w.postings[p.id] = p;
}

CommitmentOccurrence due(Workspace w, String a, String date, String now) =>
    w.commitmentOccurrences({a}, day(date), day(date), day(now)).single;
void main() {
  test(
      'explicit manual held bill survives missing cycle, fresh/stale differentiated and no personal spending',
      () {
    final w = Workspace();
    final a = w.addAccount('Synthetic bank');
    post(w, a, '2027-01-01', -100, merchant: 'Other', held: false);
    post(w, a, '2027-01-27', -90000);
    w.addBillCommitment(bill('rent', a));
    w.links[a] = {
      'provider': 'Synthetic',
      'cutover': '2027-01-01',
      'synced': '2027-03-30T07:00:00Z'
    };
    expect(due(w, a, '2027-01-27', '2027-03-30').status(day('2027-03-30')),
        'paid');
    expect(
        due(w, a, '2027-03-27', '2027-03-27').status(day('2027-03-27')), 'due');
    expect(due(w, a, '2027-03-27', '2027-03-30').status(day('2027-03-30')),
        'overdue');
    expect(due(w, a, '2027-03-27', '2027-04-02').status(day('2027-04-02')),
        'unverified');
    expect(Spending(w.entries(null)).outgoing, 100);
    final copy = w.copy();
    expect(copy.toJson()['version'], 13);
    expect(copy.billCommitments['rent']!.scope, 'held');
    expect(Spending(copy.entries(null)).outgoing, 100);
  });
  test('wrong account, replay and stale Bills Space do not establish absence',
      () {
    final w = Workspace();
    final a = w.addAccount('Synthetic A');
    final b = w.addAccount('Synthetic B');
    w.addBillCommitment(
        bill('due', a, method: 'directDebit', scope: 'personal'));
    final now = day('2027-01-30');
    w.links[b] = {
      'provider': 'Synthetic',
      'cutover': '2027-01-01',
      'synced': '2027-01-30T07:00:00Z'
    };
    expect(due(w, a, '2027-01-27', '2027-01-30').status(now), 'unverified');
    w.links[a] = {
      'provider': 'Synthetic',
      'cutover': '2027-01-01',
      'synced': '2027-01-28T07:00:00Z'
    };
    expect(due(w, a, '2027-01-27', '2027-01-30').status(now), 'unverified');
    w.links[a]!['synced'] = '2027-01-30T07:00:00Z';
    w.links[a]!['billsDebit'] = {
      'allPayments': true,
      'synced': '2027-01-28T07:00:00Z'
    };
    expect(due(w, a, '2027-01-27', '2027-01-30').status(now), 'unverified');
    w.links[a]!['billsDebit']['synced'] = '2027-01-30T07:00:00Z';
    expect(due(w, a, '2027-01-27', '2027-01-30').status(now), 'overdue');
  });
  test(
      'manual due date unchanged; Easter March 2027 weekend adjusted only on policy',
      () {
    final w = Workspace();
    final a = w.addAccount('Synthetic');
    final x = bill('exact', a, first: '2027-03-27');
    final y = bill('shift', a,
        first: '2027-03-27', method: 'directDebit', policy: 'nextWorkingDay');
    expect(dateKey(x.due(x.firstDue)), '2027-03-27');
    expect(dateKey(y.due(y.firstDue)), '2027-03-30');
    expect(englandWalesWorkingDay(day('2027-01-04')), true);
    expect(englandWalesWorkingDay(day('2027-01-01')), false);
    final end = bill('monthEnd', a, first: '2027-01-31');
    expect(dateKey(end.nominal(1)), '2027-02-28');
    expect(dateKey(end.nominal(2)), '2027-03-31');
  });
  test(
      'settled transfer repays scheduled card bill independent of principal and incoming credit',
      () {
    final w = Workspace();
    final a = w.addAccount('Synthetic bank');
    final b = w.addAccount('Other bank');
    w.addBillCommitment(bill('dd', a,
        merchant: 'Synthetic card', scope: 'personal', amount: 20000));
    w.addBillCommitment(bill('extra', a,
        merchant: 'Synthetic card', scope: 'personal', amount: 100000));
    post(w, a, '2027-01-27', -100000,
        merchant: 'Synthetic card', held: false, transfer: true);
    post(w, b, '2027-01-27', -20000,
        merchant: 'Synthetic card', held: false, transfer: true);
    post(w, a, '2027-01-27', 20000,
        merchant: 'Synthetic card', held: false, transfer: true);
    post(w, a, '2027-01-27', -20000,
        merchant: 'Synthetic card', held: false, transfer: true);
    final rows = w.commitmentOccurrences(
        {a}, day('2027-01-27'), day('2027-01-27'), day('2027-01-27'));
    expect(rows.map((o) => o.paid).toSet(), {20000, 100000});
    expect(rows.expand((o) => o.matches).map((p) => p.id).toSet().length, 2);
    expect(Spending(w.entries(a)).outgoing, 0);
  });
  test(
      'partial, pending, duplicate, matched evidence, ambiguous and external confirmation',
      () {
    final w = Workspace();
    final a = w.addAccount('Synthetic');
    w.addBillCommitment(bill('rent', a));
    post(w, a, '2027-01-26', -30000, remote: 'sample1');
    post(w, a, '2027-01-26', -30000, remote: 'sample1');
    expect(due(w, a, '2027-01-27', '2027-01-27').paid, 30000);
    expect(due(w, a, '2027-01-27', '2027-01-27').status(day('2027-01-27')),
        'partial');
    post(w, a, '2027-01-29', -60000, remote: 'sample2', status: 'pending');
    expect(due(w, a, '2027-01-27', '2027-01-29').paid, 30000);
    post(w, a, '2027-01-29', -60000, remote: 'sample2');
    expect(due(w, a, '2027-01-27', '2027-01-29').status(day('2027-01-29')),
        'paid');
    w.confirmCommitment('rent/2027-02-27', 90000, day('2027-02-25'),
        'Synthetic evidence', day('2027-02-25'));
    expect(
        due(w.copy(), a, '2027-02-27', '2027-02-25').status(day('2027-02-25')),
        'confirmed');
    final other = bill('other', a, first: '2027-03-27');
    w.addBillCommitment(other);
    post(w, a, '2027-03-27', -90000);
    final rows = w.commitmentOccurrences(
        {a}, day('2027-03-27'), day('2027-03-27'), day('2027-03-27'));
    expect(rows.every((o) => o.ambiguous && o.paid == 0), true);
  });
  test(
      'alert acknowledgement does not suppress later status and retirement retains history',
      () {
    final w = Workspace();
    final a = w.addAccount('Synthetic');
    w.addBillCommitment(bill('rent', a));
    final o = due(w, a, '2027-01-27', '2027-01-25');
    expect(w.commitmentNeedsAttention(o, day('2027-01-25')), true);
    w.commitmentAlertAcknowledgements.add(o.alertKey(day('2027-01-25')));
    final reopened = w.copy();
    expect(reopened.commitmentNeedsAttention(o, day('2027-01-25')), false);
    expect(reopened.commitmentNeedsAttention(o, day('2027-01-27')), true);
    reopened.retireBillCommitment('rent', day('2027-02-01'));
    expect(
        reopened.commitmentOccurrences({a}, day('2027-01-01'),
            day('2027-03-01'), day('2027-02-01')).length,
        1);
  });
  if (!Platform.isWindows) return;
  test(
      'scoped agent tools create read retry revoke without revealing another account',
      () {
    final dir = Directory.systemTemp.createTempSync('payabo-commitment-agent-');
    final db = Vault.openAt(dir);
    try {
      final w = db.load();
      final a = w.addAccount('Synthetic shared');
      final b = w.addAccount('Synthetic private');
      w.addBillCommitment(bill('private', b));
      w.goals['Existing goal'] = (target: 12345, saved: 123);
      w.putBudget('Eating Out', 4567);
      db.save(w);
      final key = pairClient(db, 'Synthetic agent', a);
      final id = db.grants.single['id'] as String;
      final agent = LocalAgent(db, key, clock: () => day('2027-01-27'));
      agent.handle({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize'});
      agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
      Json call(String code, Json a) => agent.handle({
            'jsonrpc': '2.0',
            'id': 3,
            'method': 'tools/call',
            'params': {'name': 'payabo_$code', 'arguments': a}
          })!;
      Json data(Json reply) =>
          jsonDecode(reply['result']['content'][0]['text'] as String) as Json;
      final args = {
        'requestId': 'synthetic-001',
        'accountId': a,
        'commitmentName': 'Synthetic family',
        'merchant': 'Synthetic merchant',
        'category': 'Synthetic category',
        'commitmentScope': 'held',
        'commitmentMethod': 'manual',
        'commitmentFrequency': 'monthly',
        'commitmentFirstDue': '2027-01-27',
        'commitmentMinimum': 12345,
        'commitmentMaximum': 12345,
        'commitmentBusinessDay': 'exact',
        'commitmentPriority': 1,
        'commitmentLead': 2,
        'commitmentGrace': 2
      };
      expect(call('create_commitment', args), contains('error'));
      db.setCommitmentAccess(id, write: true, enabled: true);
      expect(call('create_commitment', {...args, 'accountId': b}),
          contains('error'));
      final created = data(call('create_commitment', args));
      expect(created['changed'], true);
      expect(data(call('create_commitment', args))['changed'], false);
      expect(call('create_commitment', {...args, 'commitmentMinimum': 12344}),
          contains('error'));
      expect(call('list_commitments', {}), contains('error'));
      db.setCommitmentAccess(id, write: false, enabled: true);
      expect((data(call('list_commitments', {}))['records'] as List).length, 1);
      expect(call('list_commitments', {'accountId': b}), contains('error'));
      expect(
          (data(call('get_commitment_occurrences', {
            'from': '2027-01-01',
            'to': '2027-02-28'
          }))['records'] as List)
              .length,
          2);
      final reopened = db.load();
      expect(reopened.budgets['Eating Out'], 4567);
      expect(reopened.goals['Existing goal'], (target: 12345, saved: 123));
      expect(reopened.billCommitments.length, 2);
      db.setCommitmentAccess(id, write: true, enabled: false);
      expect(call('create_commitment', args), contains('error'));
      db.revoke(id);
      expect(call('list_commitments', {}), contains('error'));
    } finally {
      db.close();
      dir.deleteSync(recursive: true);
    }
  });
}
