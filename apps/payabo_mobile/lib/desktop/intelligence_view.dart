import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../shared/theme/payabo_colors.dart';
import '../shared/theme/payabo_radii.dart';
import '../shared/widgets/payabo_card.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'forecast.dart';
import 'insight_center.dart';
import 'insights.dart';
import 'merchant_review.dart';
import 'moneybox_statement.dart';
import 'portfolio.dart';
import 'position.dart';
import 'recurrence.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

part 'forecast_view.dart';
part 'worth_view.dart';

String _money(Object? value) =>
    value == null ? 'Unknown' : pounds(value as int);
String _short(DateTime d) => DateFormat('d MMM').format(d);
String _month(String m) =>
    DateFormat('MMM yyyy').format(DateTime.parse('$m-01'));

Widget _panel(BuildContext context, String title, List<Widget> children,
    {Widget? action}) {
  return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: PayaboCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              if (action != null) action
            ]),
        const SizedBox(height: 12),
        ...children
      ])));
}

Widget _metrics(BuildContext context, Map<String, String> fields) {
  final t = Theme.of(context).textTheme;
  return Container(
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.only(bottom: 18),
      decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: PayaboRadii.radiusLg,
          border: Border.fromBorderSide(
              BorderSide(color: PayaboColors.spendingQuickActionBorder))),
      child: LayoutBuilder(builder: (_, box) {
        final cols =
            box.maxWidth < 620 * MediaQuery.textScalerOf(context).scale(1)
                ? 1
                : fields.length;
        return Wrap(runSpacing: 12, children: [
          for (final m in fields.entries)
            SizedBox(
                width: box.maxWidth / cols,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.key,
                          style: t.titleSmall?.copyWith(
                              color: PayaboColors.spendingInsightLabel)),
                      const SizedBox(height: 4),
                      Text(m.value, style: t.headlineMedium)
                    ]))
        ]);
      }));
}

Widget _pair(Widget a, Widget b) => LayoutBuilder(
    builder: (context, box) =>
        box.maxWidth < 820 || MediaQuery.textScalerOf(context).scale(14) > 17
            ? Column(children: [a, b])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: a),
                const SizedBox(width: 16),
                Expanded(child: b)
              ]));

Widget _line(BuildContext context, String label, String value,
    {String? note, VoidCallback? tap}) {
  final t = Theme.of(context).textTheme;
  final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(label, style: t.titleMedium),
              Text(value, style: t.titleSmall)
            ]),
        if (note != null)
          Text(note,
              style: t.bodySmall
                  ?.copyWith(color: PayaboColors.textSubtleWarm, fontSize: 13))
      ]));
  return tap == null ? content : InkWell(onTap: tap, child: content);
}

Widget _bar(BuildContext context, String name, int amount, int peak,
    {VoidCallback? tap}) {
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    _line(context, name, pounds(amount), tap: tap),
    LinearProgressIndicator(
        value: peak <= 0 ? 0 : amount / peak,
        semanticsLabel: name,
        backgroundColor: PayaboColors.spendingQuickActionSurface,
        color: PayaboColors.primary,
        minHeight: 7,
        borderRadius: PayaboRadii.radiusPill),
    const SizedBox(height: 6)
  ]);
}

class IntelligenceView extends StatefulWidget {
  const IntelligenceView(this.controller, {super.key});
  final DesktopController controller;
  @override
  State<IntelligenceView> createState() => _IntelligenceState();
}

class _IntelligenceState extends State<IntelligenceView> {
  int days = 365;
  String merchantQuery = '';
  String repeatFilter = 'Current';
  bool unresolved = false;
  int merchantLimit = 30;
  DesktopController get c => widget.controller;
  @override
  Widget build(BuildContext context) {
    final today = calendarDay(DateTime.now());
    final ids = c.account == null || c.tab == 10
        ? c.data.accounts.keys.toSet()
        : {c.account!};
    final data = Insights(c.data, ids, today,
        start: today.subtract(Duration(days: days - 1)));
    if (c.tab == 10) return _WorthView(c, data);
    if (c.tab == 7) {
      return InsightCenter(c,
          key: ValueKey(c.account),
          analysis: () => [
                DropdownButton<int>(
                    value: days,
                    items: [
                      for (final n in [30, 90, 180, 365, 730])
                        DropdownMenuItem(value: n, child: Text('Last $n days'))
                    ],
                    onChanged: (v) => setState(() => days = v!)),
                if (data.rows.isEmpty)
                  const Text('No activity in this period.')
                else
                  ..._insights(data)
              ]);
    }
    if (c.tab == 9) {
      return _ForecastView(data, key: ValueKey((c.account, today)));
    }
    return ListView(children: [
      Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
                '${dateKey(data.from)} – ${dateKey(today)}  ·  ${data.rows.length} posted',
                style: Theme.of(context).textTheme.titleSmall),
            DropdownButton<int>(
                value: days,
                items: [
                  for (final n in [30, 90, 180, 365, 730])
                    DropdownMenuItem(value: n, child: Text('Last $n days'))
                ],
                onChanged: (v) => setState(() => days = v!))
          ]),
      const SizedBox(height: 12),
      if (data.rows.isEmpty)
        _panel(context, 'No activity in this period', [
          const Text(
              'Choose a wider range or import a statement for this account.'),
          Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                  onPressed: () => c.select(page: 0),
                  child: const Text('Go to overview')))
        ]),
      if (c.tab == 8) ..._bills(data),
      if (c.tab == 15) ..._merchants(data),
    ]);
  }

  Future<void> _evidence(
      String label, Iterable<StatementEntry> evidence) async {
    final rows = evidence.toList();
    final chosen = await showDialog<StatementEntry>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(label),
                content: SizedBox(
                    width: 510,
                    height: 360,
                    child: ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, i) {
                          final e = rows[i];
                          return _line(ctx, e.merchant, pounds(e.pence),
                              note:
                                  '${dateKey(e.day)} · ${e.category} · ${e.reason}',
                              tap: () => Navigator.pop(ctx, e));
                        })),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'))
                ]));
    if (chosen != null && mounted) {
      await c.run(context, () => c.correct(context, chosen));
    }
  }

  List<Widget> _insights(Insights d) {
    final trends = d.trends.take(6).toList();
    final peak = trends.map((m) => m['spending'] as int).reduce(max);
    final unusual = d.unusual;
    final review = d.opportunities;
    final patterns = (d.patterns['weekday'] as List).cast<Json>();
    const names = [
      '',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday'
    ];
    final rate = d.savings['ratePercent'] as double?;
    return [
      _metrics(context, {
        'Gross spending': pounds(d.spend.outgoing),
        'Net cash flow': pounds(d.spend.net),
        'Savings rate':
            rate == null ? 'No income' : '${rate.toStringAsFixed(1)}%'
      }),
      _pair(
          _panel(context, 'Monthly spending', [
            for (final m in trends.reversed)
              _bar(context, _month(m['month'] as String), m['spending'] as int,
                  peak,
                  tap: () => _evidence(_month(m['month'] as String),
                      d.debits.where((e) => e.month == m['month']))),
            const Text(
                'Latest observed months. Incomplete imports may understate spending.')
          ]),
          _panel(context, 'Top merchants', [
            if (d.merchants.isEmpty) const Text('No recorded purchases.'),
            for (final m in d.merchants.take(6))
              _bar(context, '${m["merchant"]} · ${m["count"]}',
                  m['amount'] as int, d.merchants.first['amount'] as int,
                  tap: () => _evidence(
                      m['merchant'] as String,
                      d.debits.where((e) =>
                          normalise(e.merchant) ==
                          normalise(m['merchant'] as String)))),
            const Text('Select a merchant to review its purchases.')
          ])),
      _panel(context, 'Worth reviewing', [
        if (unusual.isEmpty && d.duplicates.isEmpty)
          const Text('No unusually large or repeated purchases detected.'),
        for (final m in unusual.take(12))
          _line(context, m['merchant'] as String, pounds(-(m['amount'] as int)),
              note:
                  '${m["day"]} · Usually ${_money(m["typical"])} across ${m["sample"]} earlier payments',
              tap: () => _evidence(
                  'Payment history',
                  d.debits.where((e) =>
                      normalise(e.merchant) ==
                          normalise(m['merchant'] as String) &&
                      d.accountOf(e) == m['accountId']))),
        for (final m in d.duplicates.take(12))
          _line(context, '${m["merchant"]} · ${m["matches"]} matches',
              _money(m['amount']),
              note: '${m["day"]} · Possible repeat. Check each entry.',
              tap: () => _evidence('Possible repeats',
                  d.rows.where((e) => (m['ids'] as List).contains(e.id)))),
      ]),
      _pair(
          _panel(context, 'Spending by weekday', [
            for (final p in patterns)
              _bar(context, names[p['index'] as int], p['spending'] as int,
                  patterns.first['spending'] as int),
            if (patterns.isEmpty) const Text('No recorded purchases.')
          ]),
          _panel(context, 'Where costs rose', [
            for (final r in review.take(8))
              _line(context, r['category'] as String,
                  '+${_money(r["potential"])}',
                  note:
                      '${r["month"]} · ${_money(r["recent"])} compared with a previous median of ${_money(r["typical"])}'),
            if (review.isEmpty)
              const Text(
                  'No increase found across three or more completed months with activity.'),
            const Text(
                'Compare essential costs before treating any increase as potential savings.')
          ]))
    ];
  }

  List<Widget> _merchants(Insights d) {
    final review = MerchantReview(d);
    final items = review
        .profiles(merchantQuery)
        .where((m) =>
            !unresolved ||
            m['conflictingCategories'] == true ||
            (m['needsCategory'] as int) > 0)
        .toList();
    final periods = <(String, String), Set<String>>{};
    for (final s in review.candidates) {
      final key =
          (s.account, normalise(review.describe(s)['merchant'] as String));
      (periods[key] ??= {}).add(s.frequency.name);
    }
    return [
      _metrics(context, {
        'Merchant groups': '${items.length}',
        'Personal spending': pounds(total(items.map((e) => e['total'] as int))),
        'Uncategorised': '${total(items.map((e) => e["needsCategory"] as int))}'
      }),
      TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search merchants and original names'),
          onChanged: (v) => setState(() {
                merchantQuery = v;
                merchantLimit = 30;
              })),
      Wrap(
          spacing: 14,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
                label: const Text('Needs review'),
                selected: unresolved,
                onSelected: (v) => setState(() => unresolved = v)),
            TextButton(
                onPressed: () => c.select(page: 11),
                child: const Text('Bulk categorise')),
            TextButton(
                onPressed: () => c.select(page: 8),
                child: const Text('View recurring payments'))
          ]),
      _panel(context, 'Merchant directory', [
        const Text(
            'Suggestions use statement names and past categories. Select a group, then a transaction to edit its display name or category.'),
        if (items.isEmpty) const Text('No matching purchases.'),
        for (final m in items.take(merchantLimit))
          Builder(builder: (_) {
            final name = m['merchant'] as String;
            final key = (m['accountId'] as String, normalise(name));
            final repeat = periods[key]?.join(', ');
            return Column(children: [
              _line(context, '$name  ·  ${m["count"]} purchases',
                  pounds(m['total'] as int),
                  note:
                      '${d.workspace.accounts[key.$1]} · ${m["identityBasis"]} · ${(m["statementLabels"] as List).take(3).join(" / ")}\n${m["conflictingCategories"] == true ? "Mixed categories" : m["suggestedCategory"] ?? "Uncategorised"} · ${m["categoryBasis"]}${repeat == null ? "" : " · Possible $repeat"} · Last ${m["last"]}',
                  tap: () => _evidence(name, review.groups[key]!)),
              const Divider(height: 1)
            ]);
          }),
        if (items.length > merchantLimit)
          TextButton(
              onPressed: () => setState(() => merchantLimit += 30),
              child: const Text('Show more merchants'))
      ])
    ];
  }

  Widget _repeatReview(Insights d) {
    final review = MerchantReview(d);
    final buckets = <String, List<Series>>{
      'Current': [],
      'Possible': [],
      'Historical': []
    };
    for (final s in review.candidates) {
      final info = review.describe(s);
      buckets[info['inForecast'] == true
              ? 'Current'
              : info['status'] == 'current'
                  ? 'Possible'
                  : 'Historical']!
          .add(s);
    }
    return _panel(context, 'Recurring payment review', [
      Wrap(spacing: 8, children: [
        for (final b in buckets.entries)
          ChoiceChip(
              label: Text('${b.key} (${b.value.length})'),
              selected: repeatFilter == b.key,
              onSelected: (_) => setState(() => repeatFilter = b.key))
      ]),
      Text(switch (repeatFilter) {
        'Current' =>
          'Also included in the forecast. Select a row to inspect the original statement entries.',
        'Possible' =>
          'Recent patterns with variable dates, amounts or missing cycles. Excluded from the forecast.',
        _ =>
          'The next expected date has passed. A gap may mean missing data or a stopped payment.'
      }),
      if (buckets[repeatFilter]!.isEmpty)
        const Text('No matches in this window. Try a longer period.'),
      for (final s in buckets[repeatFilter]!)
        Builder(builder: (_) {
          final info = review.describe(s);
          return _line(context, '${info["merchant"]} · ${s.frequency.name}',
              pounds(s.amount),
              note:
                  '${s.history.length} payments · ${info["first"]} – ${info["last"]} · ${info["suggestedCategory"] ?? "Check category"}${info["possibleGap"] == true ? " · Possible gap" : ""}\nTypical ${pounds(info["typical"] as int)}${info["nextEstimate"] == null ? "" : " · Next estimate ${info["nextEstimate"]}"}',
              tap: () => _evidence(info['merchant'] as String, s.history));
        })
    ]);
  }

  List<Widget> _bills(Insights d) {
    final series = detectSeries(d);
    final bills = series.where((s) => !s.incoming).toList();
    final salaries = series.where((s) => s.incoming).toList();
    final end = d.today.add(const Duration(days: 29));
    final due = Portfolio(d).upcoming(end);
    final money = schedule(salaries, d.today.add(const Duration(days: 1)),
        end.add(const Duration(days: 1)));
    final stability = d.stability;
    Widget stream(Series s) => _line(context, s.last.merchant, pounds(s.amount),
        note:
            '${s.frequency.name} · ${s.history.length} records · ${s.confidence} confidence${s.subscription ? ' · Likely subscription' : ''}\nNext ${dateKey(s.due(1))}${s.amount == s.previous ? '' : ' · Previously ${pounds(s.previous)}'}',
        tap: () => _evidence(s.last.merchant, s.history));
    return [
      _metrics(context, {
        'Income in period': pounds(d.income),
        'Bills · next 30 days':
            pounds(total(due.map((e) => e['amount'] as int))),
        'Expected income · 30 days':
            pounds(total(money.map((e) => e.series.amount)))
      }),
      _repeatReview(d),
      _panel(context, 'Upcoming payments', [
        const Text(
            'Estimates use all available history and the latest amount. Select a payment for its history.'),
        if (due.isEmpty)
          const Text(
              'No upcoming bills identified. At least three similar payments are needed.'),
        for (final event in due.take(30))
          _line(
              context,
              '${_short(isoDay(event["day"]))}  ·  ${event["merchant"]}',
              _money(event['amount']),
              note:
                  '${event["frequency"]} · ${d.workspace.accounts[event["accountId"]]}',
              tap: event['source'] == 'configured'
                  ? () => c.select(page: 2)
                  : () {
                      final s =
                          series.firstWhere((s) => s.id == event['seriesId']);
                      _evidence(s.last.merchant, s.history);
                    })
      ]),
      _pair(
          _panel(context, 'Recurring payments', [
            if (bills.isEmpty) const Text('No recent patterns found.'),
            for (final s in bills) stream(s)
          ]),
          _panel(context, 'Recurring income', [
            if (salaries.isEmpty)
              const Text('No regular incoming payments identified.'),
            for (final s in salaries) stream(s)
          ])),
      _panel(context, 'Income sources', [
        const Text(
            'The selected period excludes identified transfers, refunds and money held for others. Other receipts can still appear as income.'),
        for (final m in d.sources.take(12))
          _line(context, m['merchant'] as String, _money(m['amount']),
              note: '${m["count"]} credits · Last ${m["last"]}',
              tap: () => _evidence(
                  m['merchant'] as String,
                  d.credits.where((e) =>
                      normalise(e.merchant) ==
                      normalise(m['merchant'] as String)))),
        if (stability['average'] != null)
          _line(context, 'Average monthly income', _money(stability['average']),
              note:
                  '${stability["observedMonths"]} completed months with income · ${_money(stability["lowest"])} to ${_money(stability["highest"])}')
      ])
    ];
  }
}
