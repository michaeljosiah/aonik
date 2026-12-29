import 'dart:math';
import 'insights.dart';
import 'position.dart';
import 'recurrence.dart';
import 'workspace.dart';

class Portfolio {
  Portfolio(this.data);
  final Insights data;
  Workspace get w => data.workspace;
  DateTime get today => data.today;
  late final position = Position(data);
  AccountProfile _account(String id) {
    if (!data.accounts.contains(id) || !w.accounts.containsKey(id)) {
      throw const FormatException('Unknown account.');
    }
    return w.profile(id);
  }

  List<Json> history({int months = 12}) {
    if (months < 1 || months > 120) throw const FormatException();
    return [
      for (var i = months - 1; i >= 0; i--)
        _month(
            i == 0 ? today : DateTime.utc(today.year, today.month - i + 1, 0))
    ];
  }

  Json _month(DateTime date) {
    final report =
        Position(Insights(w, data.accounts, date)).report(includeItems: true);
    return {
      'day': dateKey(date),
      for (final k in [
        'assets',
        'liabilities',
        'recordedNet',
        'netWorth',
        'heldReserve',
        'missingAccounts',
        'staleAccounts'
      ])
        k: report[k]
    };
  }

  int? estimatedOutstanding(String id) {
    final p = _account(id);
    final point = position.point(id);
    if (point == null) return null;
    if (p.type == AccountType.card && point.cleared >= 0) return 0;
    if (!p.type.debt && p.type != AccountType.receivable) return null;
    final paid = total(w.repayments.values
        .where((r) =>
            r.account == id &&
            r.current(w) &&
            data.accounts.contains(w.postings[r.entry]?.account) &&
            r.on.isAfter(calendarDay(point.at)) &&
            (r.credit == null ||
                w.postings[r.credit]!.original.day
                    .isAfter(calendarDay(point.at))) &&
            !r.on.isAfter(today))
        .map((r) => r.principal));
    return max(0, point.cleared.abs() - paid);
  }

  Json details(String id) {
    final p = _account(id);
    final value = position.point(id)?.cleared;
    final outstanding = estimatedOutstanding(id);
    final property = p.property;
    final collateral = property != null && data.accounts.contains(property)
        ? position.point(property)?.cleared
        : null;
    final mortgages =
        data.accounts.where((k) => w.profile(k).property == id).toList();
    final secured =
        mortgages.isEmpty || !mortgages.every((k) => position.point(k) != null)
            ? null
            : total(mortgages.map((k) => -position.point(k)!.cleared));
    final terms = p.toJson()
      ..remove('property')
      ..remove('funding');
    return {
      'accountId': id,
      'label': w.accounts[id],
      ...terms,
      if (data.accounts.contains(p.property)) 'property': p.property,
      if (data.accounts.contains(p.funding)) 'funding': p.funding,
      'balance': position.balance(id),
      'ownedBalance': value == null ? null : p.owned(value),
      'estimatedOutstanding': outstanding,
      if (p.type == AccountType.card && value != null && p.limit != null) ...{
        'availableCredit': max(0, p.limit! + value),
        'utilisationBps': (max(0, -value) * 10000 / p.limit!).round()
      },
      if (secured != null && value != null) ...{
        'securedDebt': secured,
        'equity': value - secured,
        if (value > 0) 'ltvBps': (secured * 10000 / value).round()
      },
      if (collateral != null && collateral > 0 && value != null)
        'loanToValueBps': (-value * 10000 / collateral).round(),
      if (p.payment != null && p.minimum != null && p.payment! < p.minimum!)
        'belowMinimum': true,
      if (p.due != null) 'nextPayment': dateKey(_next(id)),
    };
  }

  DateTime _next(String id) {
    final due = w.profile(id).due!;
    var offset = 0;
    final payments = w.repayments.values.where((r) =>
        r.account == id &&
        data.accounts.contains(w.postings[r.entry]?.account) &&
        r.current(w) &&
        !r.on.isAfter(today));
    var next = due;
    while (next.isBefore(today.subtract(const Duration(days: 7))) ||
        payments.any((r) => r.on.difference(next).inDays.abs() <= 7)) {
      next = Frequency.monthly.shift(due, ++offset, due.day);
    }
    return next;
  }

  // Replace a known repayment stream once its explicit schedule takes over.
  List<Series> cashSeries({bool includeDebt = true}) {
    final linked = {
      for (final r in w.repayments.values)
        if (r.parts.isEmpty &&
            r.current(w) &&
            data.accounts.contains(r.account) &&
            !r.on.isAfter(today) &&
            includeDebt &&
            w.profile(r.account).funding == w.postings[r.entry]?.account &&
            w.profile(r.account).payment != null)
          (w.postings[r.entry]!.account, normalise(r.payee), r.amount)
    };
    return detectSeries(data)
        .where((s) =>
            w.profile(s.account).type.cash &&
            w.profile(s.account).share > 0 &&
            !s.history.any(
                (e) => e.parts.isEmpty && w.repayments.containsKey(e.id)) &&
            !linked.contains((s.account, normalise(s.last.merchant), s.amount)))
        .toList();
  }

  List<Json> upcoming(DateTime end, {bool includeDebt = true}) {
    final rows = <Json>[
      for (final event in schedule(
          cashSeries(includeDebt: includeDebt).where((s) => !s.incoming),
          today,
          end))
        event.report(),
      if (includeDebt)
        for (final r in commitments(end, includeToday: true))
          {
            ...r,
            'merchant': w.accounts[r['accountId']],
            'frequency': 'monthly',
            'source': 'configured'
          }
    ];
    return rows
      ..sort((a, b) => (a['day'] as String).compareTo(b['day'] as String));
  }

  List<Json> commitments(DateTime end, {bool includeToday = false}) {
    final result = <Json>[];
    for (final id in data.accounts) {
      final p = w.profile(id);
      if (!p.type.debt ||
          p.due == null ||
          p.payment == null ||
          !data.accounts.contains(p.funding) ||
          w.profile(p.funding!).share == 0) {
        continue;
      }
      final first = _next(id);
      var remaining = estimatedOutstanding(id);
      for (var i = 0; i < min(14, p.months ?? 14); i++) {
        final due = Frequency.monthly.shift(first, i, p.due!.day);
        if (due.isAfter(end) || remaining == 0) break;
        final date = due.isAfter(today)
            ? due
            : includeToday
                ? today
                : today.add(const Duration(days: 1));
        var payment = p.payment!;
        if (remaining != null) {
          final rate = p.rateOn(date);
          remaining += rate == null ? 0 : monthlyInterest(remaining, rate);
          payment = min(payment, remaining);
          remaining -= payment;
        }
        result.add({'accountId': id, 'day': dateKey(date), 'amount': payment});
      }
    }
    return result
      ..sort((a, b) => (a['day'] as String).compareTo(b['day'] as String));
  }

  Json simulate(String id, {int extra = 0, int? payment}) {
    final p = _account(id);
    final amount = estimatedOutstanding(id);
    final regular = payment ?? p.payment;
    if (!p.type.debt ||
        amount == null ||
        p.rate == null ||
        regular == null ||
        regular < 1 ||
        regular > 999999999999 ||
        extra < 0 ||
        extra > 999999999999) {
      throw const FormatException(
          'Enter a dated debt balance, standard APR and positive monthly payment.');
    }
    final first = p.due == null
        ? Frequency.monthly.shift(today, 1, today.day)
        : _next(id);
    Json run(int pay) {
      var balance = amount, interest = 0;
      final rows = <Json>[];
      var status = 'horizon';
      for (var i = 0; i < 600 && balance > 0; i++) {
        final due = Frequency.monthly.shift(first, i, p.due?.day ?? today.day);
        final day = due.isAfter(today) ? due : today;
        final rate = p.rateOn(day)!;
        final cost = monthlyInterest(balance, rate);
        if (cost >= pay) {
          status = 'insufficientPayment';
          break;
        }
        final paid = min(pay, balance + cost);
        interest += cost;
        balance -= paid - cost;
        rows.add({
          'day': dateKey(day),
          'amount': paid,
          'interest': cost,
          'principal': paid - cost,
          'balance': balance,
          'rateBps': rate
        });
      }
      return {
        'status': balance == 0 ? 'paidOff' : status,
        'months': rows.length,
        'interest': interest,
        'remaining': balance,
        'finish': balance == 0 && rows.isNotEmpty ? rows.last['day'] : null,
        'beyondTerm':
            p.months != null && (balance > 0 || rows.length > p.months!),
        'schedule': rows
      };
    }

    final base = run(regular), alternative = run(regular + extra);
    return {
      'estimated': true,
      'opening': amount,
      'payment': regular,
      'extra': extra,
      'baseline': base,
      'scenario': alternative,
      if (base['remaining'] == 0 && alternative['remaining'] == 0) ...{
        'interestSaved':
            (base['interest'] as int) - (alternative['interest'] as int),
        'monthsSaved': (base['months'] as int) - (alternative['months'] as int)
      },
      'basis':
          'APR divided by 12, rounded monthly. No new charges, penalties or rate changes beyond the recorded promotion.'
    };
  }
}

int monthlyInterest(int amount, int rateBps) =>
    (amount * rateBps + 60000) ~/ 120000;

/// Uses existing dated valuations. Value change includes deposits/withdrawals.
class InvestmentTrack {
  InvestmentTrack(Insights data) {
    final position = Position(data);
    for (final id in data.accounts) {
      final profile = data.workspace.profile(id);
      if (!const {AccountType.investment, AccountType.pension}
              .contains(profile.type) ||
          profile.share == 0) {
        continue;
      }
      final points = position.history(id).toList()
        ..sort((a, b) => b.at.compareTo(a.at));
      if (points.isEmpty) {
        missing.add(id);
        continue;
      }
      final latest = points.first;
      final value = profile.owned(latest.cleared);
      final previous =
          points.length < 2 ? null : profile.owned(points[1].cleared);
      final stale = position.age(latest) > 35;
      holdings[id] = (
        value: value,
        day: dateKey(latest.at),
        change: previous == null ? null : value - previous,
        stale: stale
      );
      recorded += value;
    }
  }
  final holdings =
      <String, ({int value, String day, int? change, bool stale})>{};
  final missing = <String>[];
  int recorded = 0;
}

/// End-of-month contributions. Nominal annual rate in basis points, compounded
/// monthly. Round interest each month to the nearest penny.
({int balance, int deposits, int growth, int gap}) investmentScenario(
    {required int opening,
    required int monthly,
    required int months,
    required int annualBps,
    required int target}) {
  if (opening < 0 ||
      monthly < 0 ||
      target < 0 ||
      months < 1 ||
      months > 360 ||
      annualBps < -2000 ||
      annualBps > 2000 ||
      [opening, monthly, target].any((v) => v > 9999999999999)) {
    throw const FormatException('Check the amounts and time horizon.');
  }
  var balance = opening;
  for (var i = 0; i < months; i++) {
    final interest = (balance * annualBps / 120000).round();
    balance += interest + monthly;
    if (balance > 99999999999999) {
      throw const FormatException('Reduce the amounts, rate or time horizon.');
    }
  }
  final deposits = months * monthly;
  return (
    balance: balance,
    deposits: deposits,
    growth: balance - opening - deposits,
    gap: max(0, target - balance)
  );
}
