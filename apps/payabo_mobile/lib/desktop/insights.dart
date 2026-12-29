import 'dart:math';

import 'statement.dart';
import 'workspace.dart';

int total(Iterable<int> amounts) => amounts.fold(0, (a, b) => a + b);
int median(Iterable<int> amounts) {
  final values = amounts.toList()..sort();
  final i = values.length ~/ 2;
  return values.length.isOdd ? values[i] : (values[i] + values[i - 1]) ~/ 2;
}

bool isIncome(StatementEntry e) =>
    e.pence > 0 && !e.transfer && !e.refund && !e.held;
bool isSpend(StatementEntry e) => e.pence < 0 && !e.transfer && !e.held;
String direction(StatementEntry e) => e.held
    ? 'held'
    : e.transfer
        ? 'transfer'
        : e.refund
            ? 'refund'
            : e.pence > 0
                ? 'income'
                : e.pence < 0
                    ? 'spending'
                    : 'zero';

Map<K, List<StatementEntry>> groupBy<K>(
    Iterable<StatementEntry> rows, K Function(StatementEntry) key) {
  final result = <K, List<StatementEntry>>{};
  for (final row in rows) {
    result.putIfAbsent(key(row), () => []).add(row);
  }
  return result;
}

bool matchesEntry(StatementEntry e, Json args, {String? alias}) {
  bool match(String field, String actual) =>
      args[field] == null ||
      normalise(args[field] as String) == normalise(actual);
  return match('direction', direction(e)) &&
      (match('category', e.category) ||
          e.parts.keys.any((k) => match('category', k))) &&
      (match('merchant', e.merchant) ||
          (alias != null && match('merchant', alias))) &&
      e.postedPence.abs() >= (args['minAmount'] as int? ?? 0) &&
      (args['maxAmount'] == null ||
          e.postedPence.abs() <= (args['maxAmount'] as int)) &&
      normalise(
              '${e.merchant} ${alias ?? ""} ${e.category} ${e.parts.keys.join(" ")}')
          .contains(normalise(args['query'] as String? ?? ''));
}

/// All calculations start with this account-constrained set of posted entries.
/// No caller can add accounts by passing transaction or merchant identifiers.
class Insights {
  Insights(this.workspace, this.accounts, this.today,
      {DateTime? start, DateTime? end})
      : from = start ?? today.subtract(const Duration(days: 364)),
        to = end ?? today;
  final Workspace workspace;
  final Set<String> accounts;
  final DateTime today, from, to;
  String accountOf(StatementEntry e) => workspace.postings[e.id]!.account;
  String? alias(StatementEntry e) =>
      workspace.aliasFor(workspace.postings[e.id]!);
  late final all = workspace
      .entries(null)
      .where((e) => accounts.contains(accountOf(e)))
      .toList();
  List<StatementEntry> range(DateTime a, DateTime b) =>
      all.where((e) => !e.day.isBefore(a) && !e.day.isAfter(b)).toList();
  late final rows = range(from, to);
  late final debits = rows.where(isSpend).toList();
  late final credits = rows.where(isIncome).toList();
  late final spend = Spending(rows);
  late final income = total(credits.map((e) => e.pence));
  late final _billsBatches = {
    for (final b in workspace.batches)
      if (accounts.contains(b['account']) &&
          (b['billsSpace'] == true || b['billsReview'] != null))
        b['id'] as String
  };
  Json transaction(StatementEntry e) => {
        'id': e.id,
        'accountId': accountOf(e),
        if (_billsBatches.contains(workspace.postings[e.id]!.batch))
          'space': 'Bills',
        'day': dateKey(e.day),
        'merchant': e.merchant,
        if (alias(e) != null) 'displayMerchant': alias(e),
        'category': e.category,
        'amount': e.pence,
        if (e.parts.isNotEmpty) 'expenseParts': e.parts,
        if (e.bankAmount != null)
          'bankAmount': workspace.postings[e.id]!.original.pence,
        'transfer': e.transfer,
        'refund': e.refund,
        'held': e.held,
        'direction': direction(e)
      };
  Json coverage(String id) {
    final entries = all.where((e) => accountOf(e) == id);
    return {
      'accountId': id,
      'records': entries.length,
      'firstRecorded': entries.isEmpty ? null : dateKey(entries.last.day),
      'lastRecorded': entries.isEmpty ? null : dateKey(entries.first.day),
      'lastSync': workspace.links[id]?['synced'],
      if (workspace.links[id]?['billsDebit']?['allPayments'] == true)
        'billsSpaceLastSync': workspace.links[id]!['billsDebit']['synced']
    };
  }

  Json get savings => {
        'income': income,
        'spending': spend.outgoing,
        'refunds': spend.refunds,
        'retained': spend.net,
        'ratePercent': income == 0 ? null : 100 * spend.net / income,
        'basis':
            'Personal net flow including identified refunds divided by estimated personal income. Excludes transfers and money held for others.'
      };
  Json get incomeReport => {
        'income': income,
        'records': credits.length,
        'refunds': spend.refunds,
        'sources': sources.length,
        'basis':
            'Credits excluding identified refunds, transfers and money held for others. May include other receipts.'
      };

  List<Json> _rank(Iterable<StatementEntry> entries) {
    final grouped = groupBy(entries, (e) => normalise(alias(e) ?? e.merchant));
    return [
      for (final list in grouped.values)
        {
          'merchant': alias(list.first) ?? list.first.merchant,
          'amount': total(list.map((e) => e.pence.abs())),
          'count': list.length,
          'last': dateKey(list.first.day),
          'first': dateKey(list.last.day),
          'typical': median(list.map((e) => e.pence.abs()))
        }
    ]..sort((a, b) => (b['amount'] as int).compareTo(a['amount'] as int));
  }

  late final merchants = _rank(debits);
  late final sources = _rank(credits);
  Json merchant(String name) {
    final matches = rows
        .where((e) =>
            normalise(e.merchant) == normalise(name) ||
            normalise(alias(e) ?? '') == normalise(name))
        .toList();
    if (matches.isEmpty) throw const FormatException('No merchant found.');
    final totals = Spending(matches);
    return {
      'merchant': matches.first.merchant,
      'count': matches.length,
      'first': dateKey(matches.last.day),
      'last': dateKey(matches.first.day),
      'spending': totals.outgoing,
      'moneyIn': totals.incoming,
      'refunds': totals.refunds,
      'categories': totals.categories
    };
  }

  late final trends = groupBy(rows, (e) => e.month).entries.map((group) {
    final s = Spending(group.value);
    return <String, dynamic>{
      'month': group.key,
      'spending': s.outgoing,
      'income': total(group.value.where(isIncome).map((e) => e.pence)),
      'net': s.net,
      'records': group.value.length
    };
  }).toList();
  Json get patterns {
    List<Json> bins(int Function(StatementEntry) bucket) => [
          for (final g in groupBy(debits, bucket).entries)
            {
              'index': g.key,
              'count': g.value.length,
              'spending': -total(g.value.map((e) => e.pence)),
              'observedMonths': g.value.map((e) => e.month).toSet().length
            }
        ]..sort(
            (a, b) => (b['spending'] as int).compareTo(a['spending'] as int));
    return {
      'weekday': bins((e) => e.day.weekday),
      'calendarMonth': bins((e) => e.day.month),
      'basis':
          'Monday is 1. Totals cover observed dates only. Missing periods are unknown.'
    };
  }

  late final duplicates = groupBy(rows.where((e) => !e.transfer),
          (e) => (accountOf(e), dateKey(e.day), normalise(e.merchant), e.pence))
      .values
      .where((g) => g.length > 1)
      .map((g) => <String, dynamic>{
            ...transaction(g.first),
            'matches': g.length,
            'ids': g.take(50).map((e) => e.id).toList(),
            'reason':
                'Equal date, merchant, account and amount. Review before acting.'
          })
      .toList();

  List<Json> get unusual {
    final history = <(String, String), List<int>>{};
    final flagged = <Json>[];
    for (final e in debits.reversed) {
      final key = (accountOf(e), normalise(e.merchant));
      final samples = history.putIfAbsent(key, () => []);
      final amount = -e.pence;
      if (samples.length >= 3) {
        final typical = median(samples);
        if (amount >= max(2 * typical, typical + 1000)) {
          flagged.add({
            ...transaction(e),
            'typical': typical,
            'sample': samples.length,
            'excess': amount - typical,
            'reason': 'At least twice the prior median and at least £10 higher.'
          });
        }
      }
      samples.add(amount);
      if (samples.length > 12) samples.removeAt(0);
    }
    return flagged.reversed.toList();
  }

  Json get stability {
    final complete = groupBy(credits, (e) => e.month)
        .entries
        .where((g) {
          final d = g.value.first.day;
          return !DateTime.utc(d.year, d.month).isBefore(from) &&
              !DateTime.utc(d.year, d.month + 1, 0).isAfter(to) &&
              DateTime.utc(d.year, d.month + 1).compareTo(today) <= 0;
        })
        .map((g) => total(g.value.map((e) => e.pence)))
        .toList();
    final avg = complete.isEmpty ? null : total(complete) ~/ complete.length;
    return {
      'observedMonths': complete.length,
      'average': avg,
      'lowest': complete.isEmpty ? null : complete.reduce(min),
      'highest': complete.isEmpty ? null : complete.reduce(max),
      'meanDeviationPercent': complete.length < 3 || avg == null || avg == 0
          ? null
          : 100 *
              total(complete.map((v) => (v - avg).abs())) /
              complete.length /
              avg,
      'basis':
          'Completed months with observed income only. Missing months may overstate stability.'
    };
  }

  List<Json> get opportunities {
    final result = <Json>[];
    for (final g in groupBy(
            debits.expand((e) => e.categoryRows), (e) => normalise(e.category))
        .values) {
      final months = groupBy(g, (e) => e.month).values.where((m) {
        final d = m.first.day;
        return !DateTime.utc(d.year, d.month).isBefore(from) &&
            !DateTime.utc(d.year, d.month + 1, 0).isAfter(to) &&
            DateTime.utc(d.year, d.month + 1).compareTo(today) <= 0;
      }).toList();
      if (months.length < 3) continue;
      int cost(List<StatementEntry> m) => -total(m.map((e) => e.pence));
      final recent = cost(months.first);
      final typical = median(months.skip(1).take(6).map(cost));
      if (recent > typical) {
        result.add({
          'category': g.first.category,
          'month': months.first.first.month,
          'recent': recent,
          'typical': typical,
          'potential': recent - typical,
          'basis':
              'Difference from previous observed monthly median. Review essential costs first.'
        });
      }
    }
    return result
      ..sort(
          (a, b) => (b['potential'] as int).compareTo(a['potential'] as int));
  }
}
