import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/compass_goal.dart';
import 'package:payabo_mobile/desktop/compass_programme.dart';
import 'package:payabo_mobile/desktop/workspace.dart';

void main() {
  test('old workspace stays old, explicit programme persists as v10', () {
    final original = Workspace();
    original.goals['Legacy'] = (target: 600000, saved: 10000);
    original.goals['Other'] = (target: 15000, saved: 5000);
    original.budgets['Eating Out'] = 35000;
    final legacy = original.toJson();
    expect(legacy['version'], lessThan(10));
    final w = Workspace.read(legacy);
    expect(w.goalProgrammes, isEmpty);
    expect(w.toJson(), legacy);
    w.setGoalProgramme('Legacy',
        start: DateTime(2027, 1, 1),
        deadline: DateTime(2027, 12, 31),
        monthlyContribution: 50000,
        priority: 1,
        confirmedProgress: false);
    final data = w.toJson();
    expect(data['version'], 10);
    final back = Workspace.read(jsonDecode(jsonEncode(data)) as Json);
    expect(back.goals, w.goals);
    expect(back.budgets, w.budgets);
    expect(back.goalProgrammes['Legacy']!.id, w.goalProgrammes['Legacy']!.id);
    expect(
        back.goalProgrammes['Legacy']!
            .review(600000, 10000, DateTime(2027, 1, 31))
            .track,
        GoalTrack.unknown);
    expect(back.goalProgrammes['Legacy']!.plan(600000).milestones.length, 12);
  });

  test(
      'renaming preserves ID; editing progress invalidates confirmation; deleting removes metadata',
      () {
    final w = Workspace();
    w.goals['Annual'] = (target: 600000, saved: 50000);
    w.setGoalProgramme('Annual',
        start: DateTime(2027, 1, 1),
        deadline: DateTime(2027, 12, 31),
        monthlyContribution: 50000,
        priority: 1,
        confirmedProgress: true);
    final id = w.goalProgrammes['Annual']!.id;
    w.replaceSavingsGoal('Annual', '2027 goal', 600000, 60000);
    expect(w.goalProgrammes['2027 goal']!.id, id);
    expect(w.goalProgrammes['2027 goal']!.confirmedProgress, false);
    expect(w.goals.containsKey('Annual'), false);
    expect(w.copy().goalProgrammes['2027 goal']!.id, id);
    w.removeSavingsGoal('2027 goal');
    expect(w.goalProgrammes, isEmpty);
    expect(w.toJson()['version'], lessThan(10));
  });

  test('invalid date, duplicate identity or orphaned metadata fails closed',
      () {
    expect(() => GoalProgramme.parseDay('2027-02-31'), throwsFormatException);
    final w = Workspace();
    for (final n in ['One', 'Two']) {
      w.goals[n] = (target: 600000, saved: 0);
      w.setGoalProgramme(n,
          start: DateTime(2027, 1, 1),
          deadline: DateTime(2027, 12, 31),
          monthlyContribution: 50000,
          priority: 1,
          confirmedProgress: false);
    }
    final data = w.toJson();
    final meta = data['goalProgrammes'] as Json;
    (meta['Two'] as Json)['id'] = (meta['One'] as Json)['id'];
    expect(() => Workspace.read(data), throwsFormatException);
    final orphan = w.toJson();
    (orphan['goals'] as Json).remove('One');
    expect(() => Workspace.read(orphan), throwsFormatException);
  });
}
