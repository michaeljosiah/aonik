/// Pure goal calculations. All monetary values are integer GBP pence.
/// Calendar dates are interpreted as dates, not instant conversions.
enum GoalTrack { unknown, onTrack, behind, complete, overdue }

class GoalMilestone {
  const GoalMilestone(this.due, this.expectedSaved);
  final DateTime due;
  final int expectedSaved;
}

class GoalProgress {
  const GoalProgress({
    required this.expectedByToday,
    required this.confirmedSaved,
    required this.remainingPayments,
    required this.remainingTarget,
    required this.requiredMonthly,
    required this.projectedAtDeadline,
    required this.track,
  });

  final int expectedByToday, remainingPayments;
  final int? confirmedSaved,
      remainingTarget,
      requiredMonthly,
      projectedAtDeadline;
  final GoalTrack track;
}

/// A plan is a forecast, not evidence of a transfer or current balance.
/// Each month has one due date, normally month-end; the final one is the
/// exact target date. Never invent progress when the actual is unavailable.
class MonthlyGoalPlan {
  MonthlyGoalPlan({
    required this.target,
    required this.contribution,
    required DateTime start,
    required DateTime deadline,
  })  : start = _date(start),
        deadline = _date(deadline) {
    if (target <= 0 ||
        target > 1000000000 ||
        contribution <= 0 ||
        contribution > 1000000000 ||
        this.deadline.isBefore(this.start) ||
        _months > 600) {
      throw const FormatException(
          'Choose positive amounts and a valid goal horizon.');
    }
  }

  final int target, contribution;
  final DateTime start, deadline;
  static DateTime _date(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);
  int get _months =>
      (deadline.year - start.year) * 12 + deadline.month - start.month + 1;

  List<GoalMilestone> get milestones => List.unmodifiable([
        for (var index = 0; index < _months; index++)
          GoalMilestone(
            index == _months - 1
                ? deadline
                : DateTime.utc(start.year, start.month + index + 1, 0),
            ((index + 1) * contribution).clamp(0, target),
          )
      ]);

  GoalProgress review({required DateTime asOf, required int? confirmedSaved}) {
    if (confirmedSaved != null && confirmedSaved < 0) {
      throw const FormatException(
          'Confirmed saved amount must not be negative.');
    }
    final today = _date(asOf);
    final schedule = milestones;
    final due = schedule.where((m) => !m.due.isAfter(today)).toList();
    final expected = due.isEmpty ? 0 : due.last.expectedSaved;
    final future = schedule.length - due.length;
    final actual = confirmedSaved;
    if (actual == null) {
      return GoalProgress(
          expectedByToday: expected,
          confirmedSaved: null,
          remainingPayments: future,
          remainingTarget: null,
          requiredMonthly: null,
          projectedAtDeadline: null,
          track: GoalTrack.unknown);
    }
    final gap = (target - actual).clamp(0, target);
    final int? needed = gap == 0
        ? 0
        : future == 0
            ? null
            : (gap + future - 1) ~/ future;
    final track = actual >= target
        ? GoalTrack.complete
        : !today.isBefore(deadline)
            ? GoalTrack.overdue
            : actual < expected
                ? GoalTrack.behind
                : GoalTrack.onTrack;
    return GoalProgress(
        expectedByToday: expected,
        confirmedSaved: actual,
        remainingPayments: future,
        remainingTarget: gap,
        requiredMonthly: needed,
        projectedAtDeadline: actual + future * contribution,
        track: track);
  }
}
