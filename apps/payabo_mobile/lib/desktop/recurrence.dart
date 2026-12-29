import 'dart:math';

import 'insights.dart';
import 'statement.dart';
import 'workspace.dart';

enum Frequency {
  weekly(7, 0, 1),
  fortnightly(14, 0, 2),
  monthly(0, 1, 4),
  quarterly(0, 3, 5),
  annual(0, 12, 7);

  const Frequency(this.days, this.months, this.tolerance);
  final int days, months, tolerance;
  DateTime shift(DateTime date, int periods, int anchor) {
    if (days > 0) return date.add(Duration(days: days * periods));
    final month = date.month + months * periods;
    return DateTime.utc(date.year, month,
        min(anchor, DateTime.utc(date.year, month + 1, 0).day));
  }
}

class Series {
  Series(this.account, this.frequency, this.history, this.anchor);
  final String account;
  final Frequency frequency;
  final List<StatementEntry> history;
  final int anchor;
  StatementEntry get last => history.first;
  bool get incoming => last.pence > 0;
  int get amount => last.pence.abs();
  int get previous => history[1].pence.abs();
  String get id => last.id;
  bool get fixed => history.take(3).every((e) => e.pence == last.pence);
  String get confidence => history.length >= 4 && fixed ? 'higher' : 'moderate';
  bool get subscription =>
      !incoming &&
      RegExp(r'\b(subscription|subscriptions|streaming|membership|netflix|spotify|disney|prime video|youtube premium|apple music|gym)\b',
              caseSensitive: false)
          .hasMatch('${last.category} ${last.merchant}');
  DateTime due(int i) => frequency.shift(last.day, i, anchor);
  Json report() => {
        'seriesId': id,
        'accountId': account,
        'merchant': last.merchant,
        'category': last.category,
        'frequency': frequency.name,
        'amount': amount,
        'previous': previous,
        'change': amount - previous,
        'next': dateKey(due(1)),
        'latest': dateKey(last.day),
        'observations': history.length,
        'confidence': confidence,
        'fixed': fixed,
        'subscription': subscription,
        'direction': incoming ? 'income' : 'spending'
      };
}

List<Series> detectSeries(Insights data) {
  final groups = groupBy(
      data.all.where((e) =>
          !e.day.isAfter(data.today) &&
          (isIncome(e) || isSpend(e)) &&
          !{'', 'unknown'}.contains(normalise(e.merchant))),
      (e) => (data.accountOf(e), normalise(e.merchant), isIncome(e)));
  final result = <Series>[];
  for (final g in groups.entries) {
    final rows = g.value;
    if (rows.length < 3) continue;
    final latest = rows.first;
    for (final frequency in Frequency.values) {
      final anchor = rows.take(3).map((e) => e.day.day).reduce(max);
      final observations = <StatementEntry>[latest];
      for (var n = 1; n < rows.length; n++) {
        final prior = rows[n];
        final expected = frequency.shift(latest.day, -n, anchor);
        if (prior.day.difference(expected).inDays.abs() > frequency.tolerance ||
            (prior.pence - latest.pence).abs() * 2 > latest.pence.abs()) {
          break;
        }
        observations.add(prior);
      }
      if (observations.length < 3) continue;
      final series = Series(g.key.$1, frequency, observations, anchor);
      if (!series
          .due(1)
          .isBefore(data.today.subtract(Duration(days: frequency.tolerance)))) {
        result.add(series);
      }
      break;
    }
  }
  return result..sort((a, b) => a.due(1).compareTo(b.due(1)));
}

class Due {
  const Due(this.series, this.day);
  final Series series;
  final DateTime day;
  Json report() => {
        'day': dateKey(day),
        'seriesId': series.id,
        'merchant': series.last.merchant,
        'accountId': series.account,
        'amount': series.amount,
        'confidence': series.confidence,
        'frequency': series.frequency.name
      };
}

List<Due> schedule(Iterable<Series> series, DateTime start, DateTime end) {
  final events = <Due>[];
  for (final item in series) {
    for (var i = 1;; i++) {
      final day = item.due(i);
      if (day.isAfter(end)) break;
      if (!day.isBefore(start)) events.add(Due(item, day));
    }
  }
  return events..sort((a, b) => a.day.compareTo(b.day));
}
