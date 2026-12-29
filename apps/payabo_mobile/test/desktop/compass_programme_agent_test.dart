import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/local_agent.dart';
import 'package:payabo_mobile/desktop/vault.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  if (!Platform.isWindows) return;
  test('paired goal read/write are separate, audited, idempotent and revocable',
      () {
    final dir = Directory.systemTemp.createTempSync('payabo-programme-agent-');
    final db = Vault.openAt(dir);
    try {
      final book = db.load();
      final a = book.addAccount('Synthetic shared');
      final b = book.addAccount('Synthetic private');
      book.goals['Private original'] = (target: 10000, saved: 4000);
      book.putBudget('Eating Out', 35000);
      db.save(book);
      final key = pairClient(db, 'Agent A', a);
      pairClient(db, 'Agent B', b);
      final id = db.grants.singleWhere((g) => g['client'] == 'Agent A')['id']
          as String;
      String other() =>
          jsonEncode(db.grants.singleWhere((g) => g['client'] == 'Agent B'));
      final otherBefore = other();
      final agent = LocalAgent(db, key);
      agent.handle({'jsonrpc': '2.0', 'method': 'initialize', 'id': 1});
      agent.handle({'jsonrpc': '2.0', 'method': 'notifications/initialized'});
      List<String> tools() =>
          ((agent.handle({'jsonrpc': '2.0', 'method': 'tools/list', 'id': 2})![
                  'result']['tools']) as List)
              .map((t) => t['name'] as String)
              .toList();
      Json call(String name, Json args) => agent.handle({
            'jsonrpc': '2.0',
            'method': 'tools/call',
            'id': 3,
            'params': {'name': 'payabo_$name', 'arguments': args}
          })!;
      Json data(Json response) =>
          jsonDecode(response['result']['content'][0]['text'] as String)
              as Json;
      final create = {'goalName': 'Synthetic annual', 'goalTarget': 600000};
      final config = {
        'goalName': 'Synthetic annual',
        'goalStart': '2027-01-01',
        'goalDeadline': '2027-12-31',
        'monthlyContribution': 50000,
        'goalPriority': 1
      };
      expect(tools(), isNot(contains('payabo_create_savings_goal')));
      expect(tools(), isNot(contains('payabo_get_goal_programmes')));
      expect(call('create_savings_goal', create), contains('error'));
      db.setGoalAccess(id, write: true, enabled: true);
      expect(tools(), contains('payabo_create_savings_goal'));
      expect(tools(), contains('payabo_configure_goal_programme'));
      expect(tools(), isNot(contains('payabo_get_goal_programmes')));
      expect(tools(), isNot(contains('payabo_get_savings_goals')));
      final created = data(call('create_savings_goal', create));
      expect(created['changed'], true);
      expect(created.containsKey('saved'), false);
      expect(call('create_savings_goal', {...create, 'goalTarget': 700000}),
          contains('error'));
      expect(data(call('configure_goal_programme', config))['changed'], true);
      final w = db.load();
      expect(w.toJson()['version'], 10);
      expect(w.goals['Synthetic annual'], (target: 600000, saved: 0));
      expect(w.goals['Private original'], (target: 10000, saved: 4000));
      expect(w.budgets['Eating Out'], 35000);
      expect(w.goalProgrammes['Synthetic annual']!.confirmedProgress, false);
      expect(
          w.goalProgrammes['Synthetic annual']!.plan(600000).milestones.length,
          12);
      expect(db.audit.first['tool'], 'payabo_configure_goal_programme');
      final rev = db.revision;
      expect(data(call('configure_goal_programme', config))['changed'], false);
      expect(db.revision, rev);
      expect(
          call('configure_goal_programme',
              {...config, 'goalStart': '2027-02-31'}),
          contains('error'));
      expect(
          call(
              'configure_goal_programme', {...config, 'confirmedSaved': 50000}),
          contains('error'));
      expect(other(), otherBefore);
      db.setGoalAccess(id, write: false, enabled: true);
      expect(tools(), contains('payabo_get_goal_programmes'));
      final rows = data(call('get_goal_programmes', {}));
      expect(rows.containsKey('accountCount'), false);
      final annual = (rows['goals'] as List)
          .singleWhere((g) => g['goal'] == 'Synthetic annual');
      expect(annual['confirmedSaved'], isNull);
      expect(annual['track'], 'unknown');
      db.setGoalAccess(id, write: true, enabled: false);
      expect(
          call('create_savings_goal', {'goalName': 'Denied', 'goalTarget': 1}),
          contains('error'));
      expect(call('configure_goal_programme', config), contains('error'));
      expect(tools(), contains('payabo_get_goal_programmes'));
      db.revoke(id);
      expect(call('get_goal_programmes', {}), contains('error'));
      expect(other(), otherBefore);
    } finally {
      db.close();
      dir.deleteSync(recursive: true);
    }
  });
}
