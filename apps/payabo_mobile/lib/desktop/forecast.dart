import 'dart:math';

import 'insights.dart';
import 'portfolio.dart';
import 'position.dart';
import 'recurrence.dart';
import 'workspace.dart';

class Forecast {
  Forecast(this.data,
      {required this.days,
      this.reserve = 0,
      this.openingOverride,
      this.dailyOverride,
      this.expense = 0,
      DateTime? expenseDay,
      this.includeDebt = true,
      this.cashOnly = false})
      : expenseDay = expenseDay ?? data.today.add(const Duration(days: 1)) {
    if (days < 1 ||
        days > 365 ||
        reserve < 0 ||
        expense < 0 ||
        (dailyOverride ?? 0) < 0 ||
        !this.expenseDay.isAfter(data.today) ||
        this.expenseDay.isAfter(end)) {
      throw const FormatException(
          'Choose a valid future date and non-negative costs.');
    }
  }
  final Insights data;
  final bool cashOnly, includeDebt;
  final int days, reserve, expense;
  final int? openingOverride, dailyOverride;
  final DateTime expenseDay;
  DateTime get end => data.today.add(Duration(days: days));
  bool _cash(String id) =>
      !data.workspace.isSpace(id) &&
      data.workspace.profile(id).type.cash &&
      data.workspace.profile(id).share > 0;
  late final series = Portfolio(data).cashSeries(includeDebt: includeDebt);
  late final recurringIds =
      series.expand((s) => s.history.map((e) => e.id)).toSet();
  late final _position = Position(data);
  late final heldReserve =
      cashOnly || openingOverride != null ? 0 : _position.heldReserve;
  late final opening = cashOnly
      ? null
      : openingOverride ??
          (_position.opening == null ? null : _position.opening! - heldReserve);
  late final daily = dailyOverride ?? _everyday();

  // Require recent observations and at least four weeks of history per account.
  // Sparse histories may still omit costs. Explicit assumptions stay visible.
  int? _everyday() {
    if (data.accounts.isEmpty) return null;
    var result = 0;
    for (final id in data.accounts.where(_cash)) {
      final rows = data.all
          .where((e) =>
              data.accountOf(e) == id &&
              !e.day.isAfter(data.today) &&
              (e.parts.isNotEmpty ||
                  !data.workspace.repayments.containsKey(e.id)) &&
              !e.transfer &&
              !e.held)
          .toList();
      if (rows.isEmpty || data.today.difference(rows.first.day).inDays > 7) {
        return null;
      }
      final span = min(90, data.today.difference(rows.last.day).inDays + 1);
      if (span < 28) return null;
      if (!rows.any(
          (e) => isSpend(e) && data.today.difference(e.day).inDays < span)) {
        return null;
      }
      final cost = -total(rows
          .where((e) =>
              isSpend(e) &&
              !recurringIds.contains(e.id) &&
              data.today.difference(e.day).inDays < span)
          .map((e) => e.pence));
      result += (cost + span - 1) ~/ span;
    }
    return result;
  }

  late final events =
      schedule(series, data.today.subtract(const Duration(days: 7)), end);
  late final report = _project();
  Json _project() {
    final flows = <DateTime, ({int bills, int credits})>{};
    final tomorrow = data.today.add(const Duration(days: 1));
    for (final event in events) {
      final s = event.series;
      if (s.incoming && event.day.isBefore(tomorrow)) continue;
      final day = event.day.isBefore(tomorrow) ? tomorrow : event.day;
      final old = flows[day] ?? (bills: 0, credits: 0);
      flows[day] = (
        bills: old.bills + (s.incoming ? 0 : s.amount),
        credits: old.credits + (s.incoming ? s.amount : 0)
      );
    }
    final commitments =
        includeDebt ? Portfolio(data).commitments(end) : <Json>[];
    for (final item in commitments) {
      final day = isoDay(item['day']);
      final old = flows[day] ?? (bills: 0, credits: 0);
      flows[day] =
          (bills: old.bills + (item['amount'] as int), credits: old.credits);
    }
    var bills = 0, credits = 0;
    int? balance = daily == null ? null : opening, low = balance;
    String? lowDay = low == null ? null : dateKey(data.today);
    final timeline = <Json>[];
    for (var i = 1; i <= days; i++) {
      final day = data.today.add(Duration(days: i));
      final b = flows[day]?.bills ?? 0, c = flows[day]?.credits ?? 0;
      final extra = day == expenseDay ? expense : 0;
      bills += b;
      credits += c;
      final net = daily == null ? null : c - b - extra - daily!;
      if (balance != null && net != null) {
        balance += net;
        if (low == null || balance < low) {
          low = balance;
          lowDay = dateKey(day);
        }
      }
      timeline.add({
        'day': dateKey(day),
        'income': c,
        'bills': b,
        'everyday': daily,
        'expense': extra,
        'net': net,
        'closing': balance
      });
    }
    return {
      'days': days,
      'through': dateKey(end),
      'opening': opening,
      'heldReserve': heldReserve,
      'reserve': reserve,
      'recurringIncome': credits,
      'bills': bills,
      'dailyCost': daily,
      'expense': expense,
      if (expense != 0) 'expenseDate': dateKey(expenseDay),
      'estimatedSpend': daily == null ? null : bills + daily! * days + expense,
      'closing': balance,
      'minimum': low,
      'minimumDate': lowDay,
      'safeToSpend': low == null ? null : max(0, low - reserve),
      'shortfall': low == null ? null : max(0, reserve - low),
      'assumptions': [
        if (commitments.isNotEmpty)
          'Includes configured debt payments from selected cash accounts. Check unmatched payments before relying on estimates.',
        if (heldReserve > 0)
          'Enabled beneficiary reserves deducted once from the available opening.',
        if (opening == null && !cashOnly)
          'Enter an opening balance or update all available balances.',
        if (daily == null)
          'Enter daily costs or supply four weeks of history and recent activity per account.',
        if (opening != null)
          openingOverride == null
              ? 'Available balances observed today or yesterday.'
              : 'Opening balance supplied for this simulation.',
        if (daily != null)
          dailyOverride == null
              ? 'Average non-recurring daily debits over up to 90 days, rounded up.'
              : 'Daily non-recurring cost supplied for this simulation.',
        'Last observed amounts repeat. Due or recently overdue bills are included tomorrow. Unconfirmed past income is ignored.',
        'Estimate using daily closing amounts. Missing costs, pending payments and timing may change the result.'
      ],
      'timeline': timeline
    };
  }
}
