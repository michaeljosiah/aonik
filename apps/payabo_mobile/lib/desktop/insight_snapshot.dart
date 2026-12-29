import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'forecast.dart';
import 'insights.dart';
import 'portfolio.dart';
import 'position.dart';
import 'statement.dart';
import 'workspace.dart';

String monthOf(DateTime day) => dateKey(day).substring(0, 7);
String digestOf(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();
List<Json> records(Object? rows) => (rows as List? ?? []).cast<Json>();

Object? _freeze(Object? item) {
  if (item is Map) {
    final keys = item.keys.cast<String>().toList()..sort();
    return Map<String, dynamic>.unmodifiable(
        {for (final k in keys) k: _freeze(item[k])});
  }
  if (item is List) return List<dynamic>.unmodifiable(item.map(_freeze));
  return item;
}

class InsightSnapshot {
  InsightSnapshot(Json value) : data = _freeze(value) as Json;
  final Json data;
  String get hash => digestOf(data);
  List<Json> get findings => records(data['findings']);
}

/// A calculation has no clock, persistence, access to a model or network.
class InsightCalculator {
  InsightCalculator(this.w, this.scope, this.today, this.preferences)
      : ids = scope == null ? (w.accounts.keys.toList()..sort()) : [scope] {
    if (!ids.every(w.accounts.containsKey)) {
      throw const FormatException('Unknown scope.');
    }
  }
  final Workspace w;
  final DateTime today;
  final String? scope;
  final List<String> ids;
  final Json preferences;
  late final rows = w
      .entries(null)
      .where((e) =>
          ids.contains(w.postings[e.id]!.account) &&
          w.profile(w.postings[e.id]!.account).share > 0 &&
          !calendarDay(e.day).isAfter(today))
      .toList();
  late final months = groupBy(rows, (e) => e.month);
  late final byAccount = groupBy(rows, (e) => w.postings[e.id]!.account);
  final _coverage = <String, List<String>>{};
  final _flows = <String, Json>{};

  // Statement periods must be contiguous. A connected feed has no explicit
  // lower boundary, so use the first recorded posting as a conservative bound.
  List<String> gaps(String month) => _coverage.putIfAbsent(month, () {
        final start = isoDay('$month-01');
        final last = DateTime.utc(start.year, start.month + 1, 0);
        final end = last.isAfter(today) ? today : last;
        final missing = <String>[];
        for (final id in ids) {
          final p = w.profile(id);
          if (p.share == 0 ||
              w.isSpace(id) ||
              (!p.type.cash && p.type != AccountType.card)) {
            continue;
          }
          final feed = w.links[id];
          final observed = byAccount[id];
          if (feed != null) {
            final time = DateTime.tryParse(feed['synced']?.toString() ?? '');
            final bills = feed['billsDebit'];
            final billTime =
                DateTime.tryParse(bills?['synced']?.toString() ?? '');
            if (observed == null ||
                calendarDay(observed.last.day).isAfter(start) ||
                time == null ||
                calendarDay(time).isBefore(end) ||
                (bills?['allPayments'] == true &&
                    (billTime == null ||
                        calendarDay(billTime).isBefore(end)))) {
              missing.add(id);
            }
            continue;
          }
          final spans = w.batches
              .where((b) =>
                  b['account'] == id &&
                  b['periodStart'] != null &&
                  b['periodEnd'] != null)
              .toList()
            ..sort((a, b) => a['periodStart']
                .toString()
                .compareTo(b['periodStart'].toString()));
          var next = start;
          for (final b in spans) {
            if (isoDay(b['periodStart']).isAfter(next)) break;
            final until = isoDay(b['periodEnd']);
            if (!until.isBefore(next)) {
              next = until.add(const Duration(days: 1));
            }
          }
          if (!next.isAfter(end)) missing.add(id);
        }
        return missing;
      });

  String? _exclude(StatementEntry e) {
    if (e.held) return 'Held for others';
    if (e.transfer) return 'Transfers and principal';
    final root = normalise(categoryRoot(e.category));
    if ({
      'savings',
      'investments',
      'investment withdrawal',
      'remortgage',
      'loan proceeds',
      'financing'
    }.contains(root)) {
      return 'Capital movements';
    }
    if (root == 'loan payments' ||
        root == 'credit card repayment' ||
        root == 'debt repayment') {
      return 'Unallocated repayments';
    }
    return null;
  }

  Json flow(String month) => _flows.putIfAbsent(month, () {
        final entries = months[month] ?? [];
        final excluded = <String, int>{};
        var posted = 0, uncertain = 0;
        final personal = <StatementEntry>[];
        for (final e in entries) {
          posted += e.postedPence;
          final reason = _exclude(e);
          final adjustment = e.postedPence - (reason == null ? e.pence : 0);
          if (adjustment != 0) {
            excluded.update(
                reason ?? 'Transfers and principal', (n) => n + adjustment,
                ifAbsent: () => adjustment);
          }
          if (reason == null) {
            personal.add(e);
            if (isPlaceholderCategory(e.category)) uncertain++;
          }
        }
        final s = Spending(personal);
        return {
          'month': month,
          'count': entries.length,
          'income': s.incoming - s.refunds,
          'refunds': s.refunds,
          'outflows': s.outgoing,
          'net': s.net,
          'posted': posted,
          'excluded': excluded,
          'unknown': uncertain,
          'categories': s.categories,
          'gaps': gaps(month)
        };
      });

  InsightSnapshot calculate(DateTime through) {
    if (through.isAfter(today) ||
        through != today &&
            through != DateTime.utc(through.year, through.month + 1, 0)) {
      throw const FormatException('Choose today or a closed month.');
    }
    final month = monthOf(through);
    final start = DateTime.utc(through.year, through.month);
    final partial =
        through.day != DateTime.utc(through.year, through.month + 1, 0).day;
    final data = Insights(w, ids.toSet(), through, start: start);
    final position = Position(data);
    final pos = position.report(includeItems: scope == null);
    final entries = months[month] ?? [];
    final current = flow(month);
    final previous = [
      for (var i = 1; i <= 5; i++)
        flow(monthOf(DateTime.utc(through.year, through.month - i)))
    ];
    final findings = <Json>[];
    final warnings = <String>[];
    final budgets = <Json>[];
    final minimum = preferences['minimum'] as int? ?? 2500;
    final percent = preferences['percent'] as int? ?? 20;
    void add(String key, String title, String basis, Map<String, int> metrics,
        String primary, int rank,
        {Iterable<StatementEntry> evidence = const [],
        List<String>? accounts,
        bool planning = false,
        bool balances = false}) {
      final refs = evidence.map((e) => e.id).toSet().toList()..sort();
      final depends = <String>{
        ...accounts ?? ids,
        for (final id in refs)
          if (w.repayments.containsKey(id)) w.repayments[id]!.account
      }.toList()
        ..sort();
      findings.add({
        'key': key,
        'title': title,
        'basis': basis,
        'metrics': metrics,
        'primary': primary,
        'rank': rank,
        'refs': refs,
        'accounts': depends,
        'balances': balances,
        'planning': planning
      });
    }

    for (final id in ids) {
      final label = w.accounts[id];
      if ((pos['missingAccounts'] as List).contains(id)) {
        warnings.add('$label · balance missing');
      }
      if ((pos['staleAccounts'] as List).contains(id)) {
        warnings.add('$label · stale balance');
      }
      if (gaps(month).contains(id)) {
        warnings.add('$label · activity coverage unconfirmed');
      }
    }
    if (current['unknown'] != 0) {
      warnings.add("${current['unknown']} entries need categorisation");
    }
    if (current['excluded']['Unallocated repayments'] != null) {
      warnings.add('Check unallocated debt payments.');
    }
    if (entries.isNotEmpty) {
      add(
          'flow',
          'Personal cash flow',
          'Income plus identified refunds less personal outflows. Transfers, capital and third-party activity are excluded.',
          {
            for (final k in ['income', 'refunds', 'outflows', 'net'])
              k: current[k] as int
          },
          'net',
          4,
          evidence: entries);
    }
    final debits =
        entries.where((e) => isSpend(e) && _exclude(e) == null).toList();
    if (!partial &&
        gaps(month).isEmpty &&
        previous.take(3).every((m) => (m['gaps'] as List).isEmpty)) {
      for (final item in (current['categories'] as Json).entries) {
        final comparison = previous
            .take(3)
            .map((m) => m['categories'][item.key] as int? ?? 0)
            .toList();
        final typical = median(comparison);
        final amount = item.value as int, diff = amount - typical;
        if (diff < minimum || diff * 100 < percent * typical) continue;
        add(
            'increase:${item.key}',
            item.key,
            typical == 0
                ? 'New spending against a zero three-month median.'
                : 'Above the median of the three previous complete months.',
            {
              'increase': diff,
              'spending': amount,
              'median': typical,
              for (var i = 0; i < 3; i++) 'prior${i + 1}': comparison[i]
            },
            'increase',
            2,
            evidence: [
              ...debits,
              ...previous
                  .take(3)
                  .expand((m) => months[m['month']] ?? <StatementEntry>[])
            ].where((e) =>
                isSpend(e) &&
                _exclude(e) == null &&
                (e.category == item.key || e.parts.containsKey(item.key))));
      }
    }
    if (scope == null) {
      for (final name in w.budgets.keys.toList()..sort()) {
        final items = debits
            .expand((e) => e.categoryRows)
            .where((e) => matchesBudget(e.category, name));
        final amount = -total(items.map((e) => e.pence)),
            limit = w.budgets[name]!;
        budgets.add({'name': name, 'limit': limit, 'spent': amount});
        if (amount > limit) {
          add(
              'budget:$name',
              name,
              'Recorded spending over the current monthly budget.',
              {'over': amount - limit, 'spent': amount, 'budget': limit},
              'over',
              2,
              evidence: items,
              planning: true);
        }
      }
    }
    final groups = groupBy(
        debits,
        (e) => (
              data.accountOf(e),
              normalise(data.alias(e) ?? e.merchant),
              e.postedPence
            ));
    for (final group in groups.values) {
      final matches = <StatementEntry>{};
      for (var i = 1; i < group.length; i++) {
        final a = group[i - 1], b = group[i];
        final precise =
            a.day != calendarDay(a.day) && b.day != calendarDay(b.day);
        if (dateKey(a.day) == dateKey(b.day) ||
            precise &&
                a.day.difference(b.day).abs() <= const Duration(hours: 48)) {
          matches.addAll([a, b]);
        }
      }
      if (matches.isEmpty) continue;
      final first = matches.first;
      add(
          'repeat:${first.id}',
          '${matches.length} similar charges',
          'Same account, merchant and amount on the same date or within 48 hours with timed records. Check for legitimate repeats.',
          {
            'each': -first.postedPence,
            'total': -first.postedPence * matches.length
          },
          'each',
          2,
          evidence: matches,
          accounts: [data.accountOf(first)]);
    }

    if (scope == null) {
      for (final b in w.beneficiaries.values) {
        final statement = BeneficiaryStatement(w, b, through);
        if (!statement.reconciled) {
          warnings.add('${b.name} · opening balance unknown');
        }
        add(
            'beneficiary:${b.id}',
            b.name,
            statement.reconciled
                ? 'Opening plus all attributed receipts less payments and expenses to date.'
                : 'Cumulative movement only. Opening balance unknown.',
            {
              'received': statement.received,
              'paid': statement.paid,
              'expenses': statement.expenses,
              if (statement.reconciled) 'opening': b.opening,
              statement.reconciled ? 'outstanding' : 'movement':
                  statement.balance
            },
            statement.reconciled ? 'outstanding' : 'movement',
            3,
            accounts: b.accounts.toList(),
            planning: true,
            balances: true);
      }
      final tax = ids
          .where((id) =>
              w.profile(id).type == AccountType.tax && w.profile(id).share > 0)
          .toList();
      final splits = w.links.values
          .map((l) => l['spaceSync'])
          .whereType<Json>()
          .where((s) => s['split'] is Json)
          .toList();
      for (final settings in splits) {
        final split = settings['split'] as Json;
        final id = split['space'] as String;
        final point = position.point(id);
        final target = split['remainder'] as String;
        final isTax =
            RegExp(r'\b(tax|self assessment|hmrc)\b', caseSensitive: false)
                .hasMatch(target);
        final limit = split['firstTarget'] as int;
        final taxPoint =
            isTax && tax.length == 1 ? position.point(tax.single) : null;
        if (settings['enabled'] != true ||
            split['paused'] == true ||
            point == null ||
            !(settings['active'] as List).contains(id) ||
            w.profile(id).share != 10000 ||
            (isTax &&
                (taxPoint == null ||
                    splits
                            .where((s) => RegExp(
                                    r'\b(tax|self assessment|hmrc)\b',
                                    caseSensitive: false)
                                .hasMatch(s['split']['remainder'] as String))
                            .length !=
                        1)) ||
            w.goals[split['first']] !=
                (target: limit, saved: min(split['last'] as int, limit)) ||
            w.goals[target] !=
                (
                  target: split['remainderTarget'] as int,
                  saved: max(0, (split['last'] as int) - limit)
                )) {
          warnings.add('$target · check reserve allocation and balance');
          continue;
        }
        final owed = isTax
            ? max(0, -w.profile(tax.single).owned(taxPoint!.cleared))
            : split['remainderTarget'] as int;
        final reserved = max(0, point.cleared - limit);
        add(
            'reserve:$id',
            isTax ? 'Tax reserve' : target,
            'Space balance on ${dateKey(point.at)} less the first allocation. ${isTax ? "Tax estimate dated ${dateKey(taxPoint!.at)}." : "Current goal target."} Current allocation policy applied.',
            {
              'space': point.cleared,
              'allocated': min(limit, point.cleared),
              'reserved': reserved,
              'target': owed,
              'gap': max(0, owed - reserved),
              'excess': max(0, reserved - owed)
            },
            'gap',
            reserved < owed ? 1 : 3,
            accounts: [id, if (isTax) tax.single],
            planning: true,
            balances: true);
      }
    }
    Json? outlook;
    if (through == today && ids.isNotEmpty) {
      final estimate = Forecast(data, days: 30).report;
      outlook = {...estimate}..remove('timeline');
      if ((estimate['shortfall'] as int? ?? 0) > 0) {
        add(
            'outlook',
            'Projected shortfall',
            'Lowest estimated closing balance within 30 days using recurring payments and recent daily costs. Timing can change.',
            {
              for (final k in [
                'shortfall',
                'opening',
                'bills',
                'dailyCost',
                'recurringIncome',
                'closing'
              ])
                k: estimate[k] as int
            },
            'shortfall',
            1,
            balances: true,
            planning: true);
      }
    }
    findings.sort((a, b) {
      final rank = (a['rank'] as int).compareTo(b['rank'] as int);
      if (rank != 0) return rank;
      final impact = (b['metrics'][b['primary']] as int)
          .abs()
          .compareTo((a['metrics'][a['primary']] as int).abs());
      return impact != 0
          ? impact
          : (a['key'] as String).compareTo(b['key'] as String);
    });
    final cited =
        findings.expand((f) => (f['refs'] as List).cast<String>()).toSet();
    return InsightSnapshot({
      'version': 1,
      'currency': 'GBP',
      'scope': scope,
      'ids': ids,
      'through': dateKey(through),
      'month': month,
      'partial': partial,
      'minimum': minimum,
      'percent': percent,
      'warnings': warnings..sort(),
      'findings': findings,
      'budgets': budgets,
      'flow': current,
      'trend': [...previous.reversed, current],
      'position': pos..remove('items'),
      'forecast': outlook,
      'sources': {
        for (final e in rows)
          if (cited.contains(e.id))
            e.id: [
              dateKey(e.day),
              e.postedPence,
              e.pence,
              e.category,
              if (e.parts.isNotEmpty) e.parts,
              direction(e),
              digestOf(e.merchant)
            ]
      },
      'history': Portfolio(data)
          .history(months: 6)
          .map((m) => {
                'day': m['day'],
                'value': scope == null && (m['staleAccounts'] as List).isEmpty
                    ? m['netWorth']
                    : null
              })
          .toList()
    });
  }
}
