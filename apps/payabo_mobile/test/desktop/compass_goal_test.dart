import 'package:flutter_test/flutter_test.dart';
import 'package:payabo_mobile/desktop/compass_goal.dart';

void main() {
  final plan = MonthlyGoalPlan(
      target: 600000,
      contribution: 50000,
      start: DateTime(2027, 1, 1),
      deadline: DateTime(2027, 12, 31));

  test('annual 500 monthly plan generates exactly twelve dated milestones', () {
    expect(plan.milestones.length, 12);
    expect(plan.milestones.first.due, DateTime.utc(2027, 1, 31));
    expect(plan.milestones.first.expectedSaved, 50000);
    expect(plan.milestones.last.due, DateTime.utc(2027, 12, 31));
    expect(plan.milestones.last.expectedSaved, 600000);
    final start = plan.review(asOf: DateTime(2026, 12, 27), confirmedSaved: 0);
    expect(start.expectedByToday, 0);
    expect(start.requiredMonthly, 50000);
    expect(start.remainingPayments, 12);
  });

  test(
      'actual contributions distinguish on-track, missed milestone, and unknown',
      () {
    final on = plan.review(asOf: DateTime(2027, 1, 31), confirmedSaved: 50000);
    expect(on.track, GoalTrack.onTrack);
    expect(on.requiredMonthly, 50000);
    expect(on.projectedAtDeadline, 600000);
    final behind =
        plan.review(asOf: DateTime(2027, 1, 31), confirmedSaved: 30000);
    expect(behind.track, GoalTrack.behind);
    expect(behind.remainingTarget, 570000);
    expect(behind.requiredMonthly, 51819);
    expect(behind.projectedAtDeadline, 580000);
    final unknown =
        plan.review(asOf: DateTime(2027, 1, 31), confirmedSaved: null);
    expect(unknown.track, GoalTrack.unknown);
    expect(unknown.expectedByToday, 50000);
    expect(unknown.confirmedSaved, isNull);
    expect(unknown.requiredMonthly, isNull);
    expect(unknown.projectedAtDeadline, isNull);
  });

  test('leap February, exact final date and target cap', () {
    final short = MonthlyGoalPlan(
        target: 10000,
        contribution: 6000,
        start: DateTime(2028, 2, 15),
        deadline: DateTime(2028, 4, 12));
    expect(short.milestones.map((m) => m.due), [
      DateTime.utc(2028, 2, 29),
      DateTime.utc(2028, 3, 31),
      DateTime.utc(2028, 4, 12)
    ]);
    expect(short.milestones.map((m) => m.expectedSaved), [6000, 10000, 10000]);
    final before = short.review(asOf: DateTime(2028, 2, 28), confirmedSaved: 0);
    expect(before.expectedByToday, 0);
  });

  test('completion, missed deadline, and invalid inputs', () {
    final finished =
        plan.review(asOf: DateTime(2027, 12, 31), confirmedSaved: 600000);
    expect(finished.track, GoalTrack.complete);
    expect(finished.requiredMonthly, 0);
    final late =
        plan.review(asOf: DateTime(2027, 12, 31), confirmedSaved: 590000);
    expect(late.track, GoalTrack.overdue);
    expect(late.remainingTarget, 10000);
    expect(late.requiredMonthly, isNull);
    expect(() => plan.review(asOf: DateTime(2027, 1, 1), confirmedSaved: -1),
        throwsFormatException);
    expect(
        () => MonthlyGoalPlan(
            target: 0,
            contribution: 100,
            start: DateTime(2027, 1, 1),
            deadline: DateTime(2027, 12, 31)),
        throwsFormatException);
    expect(
        () => MonthlyGoalPlan(
            target: 100,
            contribution: 1,
            start: DateTime(2027, 1, 2),
            deadline: DateTime(2027, 1, 1)),
        throwsFormatException);
  });
}
