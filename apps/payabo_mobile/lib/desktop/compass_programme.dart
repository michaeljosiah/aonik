import 'compass_goal.dart';

/// Optional planning metadata for an existing local savings goal.
/// The existing goal map remains the only source of target and saved values.
/// No currency conversion, balance linkage, payment or automatic contribution
/// inference is performed in this first desktop slice.
class GoalProgramme {
  GoalProgramme({
    required this.id,
    required DateTime start,
    required DateTime deadline,
    required this.monthlyContribution,
    required this.priority,
    required this.confirmedProgress,
  })  : start = _day(start),
        deadline = _day(deadline) {
    if (id.isEmpty || id.length > 100 || priority < 1 || priority > 20) {
      throw const FormatException(
          'Invalid goal programme identity or priority.');
    }
    // Reuse the exact planner validation; target is verified when bound.
    MonthlyGoalPlan(
        target: 1,
        contribution: monthlyContribution,
        start: this.start,
        deadline: this.deadline);
  }

  final String id;
  final DateTime start, deadline;
  final int monthlyContribution, priority;

  /// True only if the owner explicitly confirms that the goal's recorded
  /// saved value represents progress since this goal began.
  final bool confirmedProgress;

  static DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  static String date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static DateTime parseDay(Object? raw) {
    if (raw is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      throw const FormatException('Use a calendar date YYYY-MM-DD.');
    }
    final d = DateTime.tryParse(raw);
    if (d == null || date(d) != raw) {
      throw const FormatException('Invalid calendar date.');
    }
    return _day(d);
  }

  MonthlyGoalPlan plan(int target) => MonthlyGoalPlan(
      target: target,
      contribution: monthlyContribution,
      start: start,
      deadline: deadline);
  GoalProgress review(int target, int saved, DateTime asOf) => plan(target)
      .review(asOf: asOf, confirmedSaved: confirmedProgress ? saved : null);

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': 'savings',
        'currency': 'GBP',
        'status': 'active',
        'startDate': date(start),
        'targetDate': date(deadline),
        'monthlyContribution': monthlyContribution,
        'priority': priority,
        'confirmedProgress': confirmedProgress,
      };

  factory GoalProgramme.read(Map<String, dynamic> json) {
    if (json['kind'] != 'savings' ||
        json['currency'] != 'GBP' ||
        json['status'] != 'active' ||
        json['id'] is! String ||
        json['monthlyContribution'] is! int ||
        json['priority'] is! int ||
        json['confirmedProgress'] is! bool) {
      throw const FormatException('Invalid or unsupported goal programme.');
    }
    return GoalProgramme(
        id: json['id'] as String,
        start: parseDay(json['startDate']),
        deadline: parseDay(json['targetDate']),
        monthlyContribution: json['monthlyContribution'] as int,
        priority: json['priority'] as int,
        confirmedProgress: json['confirmedProgress'] as bool);
  }
}
