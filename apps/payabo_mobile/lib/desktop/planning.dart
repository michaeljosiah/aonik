import 'statement.dart';
import 'workspace.dart';

class Commitment {
  const Commitment(this.merchant, this.pence, this.day, this.count);
  final String merchant;
  final int pence;
  final int day;
  final int count;

  DateTime dueIn(DateTime month) {
    final last = DateTime.utc(month.year, month.month + 1, 0).day;
    return DateTime.utc(month.year, month.month, day.clamp(1, last));
  }
}

/// Require three consecutive monthly observations with the same value.
/// Repeated same-month purchases are ambiguous and excluded from forecasts.
List<Commitment> commitments(List<StatementEntry> entries, DateTime asOf) {
  final groups = <String, List<StatementEntry>>{};
  for (final e in entries) {
    if (e.transfer ||
        e.held ||
        e.pence >= 0 ||
        e.day.isAfter(asOf) ||
        e.merchant == 'Unknown') {
      continue;
    }
    groups.putIfAbsent(normalise(e.merchant), () => []).add(e);
  }
  int index(DateTime d) => d.year * 12 + d.month;
  final result = <Commitment>[];
  for (final group in groups.values) {
    group.sort((a, b) => b.day.compareTo(a.day));
    final recent = group.first;
    if (index(asOf) - index(recent.day) > 1 ||
        asOf.difference(recent.day).inDays > 38) {
      continue;
    }
    var n = 0;
    for (final e in group) {
      if (e.pence != recent.pence ||
          index(recent.day) - index(e.day) != n ||
          (recent.day.day - e.day.day).abs() > 4) {
        break;
      }
      n++;
    }
    if (n >= 3) {
      result.add(Commitment(recent.merchant, -recent.pence, recent.day.day, n));
    }
  }
  result.sort((a, b) => a.day.compareTo(b.day));
  return result;
}

class Projection {
  Projection(
      this.opening, this.expectedCredits, this.otherCosts, this.commitments);
  final int opening;
  final int expectedCredits;
  final int otherCosts;
  final List<Commitment> commitments;
  int get recurring => commitments.fold(0, (n, c) => n + c.pence);
  int get closing => opening + expectedCredits - otherCosts - recurring;
}

int spentOn(List<StatementEntry> entries, String category, String month) =>
    entries
        .expand((e) => e.categoryRows)
        .where((e) =>
            e.month == month &&
            !e.transfer &&
            !e.held &&
            e.pence < 0 &&
            matchesBudget(e.category, category))
        .fold(0, (n, e) => n - e.pence);
