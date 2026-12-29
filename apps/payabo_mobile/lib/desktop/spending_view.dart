import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../shared/theme/payabo_colors.dart';
import '../shared/theme/payabo_radii.dart';
import '../shared/theme/payabo_spacing.dart';
import '../shared/widgets/payabo_card.dart';
import 'dialogs.dart';
import 'insights.dart';
import 'statement.dart';
import 'workspace.dart';

final _whole = NumberFormat.decimalPattern('en_GB');
final _day = DateFormat('d MMM yyyy');

String pounds(int pence) =>
    "${pence < 0 ? '−' : ''}£${_whole.format(pence.abs() ~/ 100)}.${(pence.abs() % 100).toString().padLeft(2, '0')}";

String period(List<StatementEntry> entries) =>
    '${_day.format(entries.last.day)} – ${_day.format(entries.first.day)}';

class SpendingView extends StatefulWidget {
  const SpendingView(
      {super.key,
      this.alias,
      this.canSplit,
      this.onSplit,
      this.overview,
      required this.entries,
      required this.onEdit,
      required this.subtitle,
      required this.transactions,
      required this.onSeeAll});
  final List<StatementEntry> entries;
  final Widget? overview;
  final String? Function(StatementEntry)? alias;
  final ValueChanged<StatementEntry> onEdit;
  final bool Function(StatementEntry)? canSplit;
  final ValueChanged<StatementEntry>? onSplit;
  final String subtitle;
  final bool transactions;
  final VoidCallback onSeeAll;

  @override
  State<SpendingView> createState() => _SpendingViewState();
}

class _SpendingViewState extends State<SpendingView> {
  String _search = '';
  Json filters = {};

  Future<void> _filter() async {
    final answer = await ask(
        context,
        'Filter transactions',
        [
          Field('Direction',
              initial: filters['direction'] as String? ?? 'Any',
              options: const [
                'Any',
                'income',
                'spending',
                'transfer',
                'held',
                'refund'
              ]),
          for (final item in [
            ('Minimum (£)', 'minAmount'),
            ('Maximum (£)', 'maxAmount')
          ])
            Field(item.$1,
                amount: true,
                allowZero: true,
                optional: true,
                initial: filters[item.$2] == null
                    ? ''
                    : decimal(filters[item.$2] as int)),
          for (final k in ['from', 'to'])
            Field(k == 'from' ? 'From' : 'To',
                optional: true,
                initial: filters[k] as String? ?? '',
                check: validateDate)
        ],
        note:
            'Use absolute values and YYYY-MM-DD. Filters apply within the selected month.');
    if (answer == null || !mounted) return;
    final low = parsePence(answer[1]), high = parsePence(answer[2]);
    if (low != null && high != null && low > high ||
        answer[4].isNotEmpty && answer[3].compareTo(answer[4]) > 0) {
      notice(context, 'Choose an increasing amount and date range.');
      return;
    }
    setState(() => filters = {
          if (answer.first != 'Any') 'direction': answer.first,
          if (low != null) 'minAmount': low,
          if (high != null) 'maxAmount': high,
          if (answer[3].isNotEmpty) 'from': answer[3],
          if (answer[4].isNotEmpty) 'to': answer[4]
        });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final entries = widget.entries;
    if (widget.transactions) {
      final args = {...filters, 'query': _search};
      final results = entries
          .where((e) =>
              matchesEntry(e, args, alias: widget.alias?.call(e)) &&
              (filters['from'] == null ||
                  dateKey(e.day).compareTo(filters['from'] as String) >= 0) &&
              (filters['to'] == null ||
                  dateKey(e.day).compareTo(filters['to'] as String) <= 0))
          .toList();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: TextField(
                  decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Search merchants and categories'),
                  onChanged: (s) =>
                      setState(() => _search = s.toLowerCase().trim()))),
          IconButton(
              tooltip: 'Filter transactions',
              icon: const Icon(Icons.tune),
              onPressed: _filter),
          if (filters.isNotEmpty)
            TextButton(
                onPressed: () => setState(() => filters = {}),
                child: const Text('Reset filters'))
        ]),
        const SizedBox(height: 16),
        Text(
            '${results.length} transactions  ·  In ${pounds(total(results.where((e) => e.postedPence > 0).map((e) => e.postedPence)))}  ·  Out ${pounds(total(results.where((e) => e.postedPence < 0).map((e) => -e.postedPence)))}  ·  Net ${pounds(total(results.map((e) => e.postedPence)))}  ·  All matching entries',
            style: t.titleMedium),
        const SizedBox(height: 12),
        Expanded(
            child: Material(
                color: Colors.white,
                child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: results.length,
                    itemBuilder: (_, i) => _entry(results[i]),
                    separatorBuilder: (_, i) => const Divider()))),
      ]);
    }
    final totals = Spending(entries);
    final groups = totals.categories.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final narrow = MediaQuery.sizeOf(context).width < 840;
    final categories = PayaboCard(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Spending by category', style: t.titleLarge),
      if (groups.isEmpty)
        const Padding(
            padding: EdgeInsets.only(top: 20),
            child: Text('No spending in this period.')),
      for (final group in groups) ...[
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
              child: Text(group.key,
                  maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(pounds(group.value), style: t.titleSmall)
        ]),
        const SizedBox(height: 7),
        LinearProgressIndicator(
            value: group.value / totals.outgoing,
            backgroundColor: PayaboColors.spendingQuickActionSurface,
            color: PayaboColors.primary,
            minHeight: 7,
            borderRadius: PayaboRadii.radiusPill),
      ],
    ]));
    final recent = PayaboCard(
        child: Column(children: [
      Row(children: [
        Expanded(child: Text('Recent transactions', style: t.titleLarge)),
        TextButton(onPressed: widget.onSeeAll, child: const Text('View all'))
      ]),
      for (final e in entries.take(6)) _entry(e),
    ]));
    return ListView(children: [
      Text('${widget.subtitle}  ·  GBP  ·  ${period(entries)}',
          style: t.titleSmall?.copyWith(color: PayaboColors.textSubtleWarm)),
      const SizedBox(height: 12),
      Container(
          padding: PayaboSpacing.card,
          decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: PayaboRadii.radiusLg,
              border: Border.fromBorderSide(
                  BorderSide(color: PayaboColors.spendingQuickActionBorder))),
          child: LayoutBuilder(builder: (_, box) {
            final count = box.maxWidth >= 580 ? 3 : 1;
            return Wrap(runSpacing: 14, children: [
              for (final metric in [
                ('Spending', totals.outgoing),
                ('Money in', totals.incoming),
                ('Net cash flow', totals.net)
              ])
                SizedBox(
                    width: box.maxWidth / count,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(metric.$1,
                              style: t.titleSmall?.copyWith(
                                  color: PayaboColors.spendingInsightLabel)),
                          const SizedBox(height: 6),
                          FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(pounds(metric.$2),
                                  style: t.displayMedium)),
                        ])),
            ]);
          })),
      const SizedBox(height: 10),
      Text(
          'Money in includes ${pounds(totals.refunds)} in identified refunds. Excluded ${totals.transfers} internal transfers and ${totals.held} entries held for others. Figures cover imported and manual entries only.',
          style: t.bodyMedium?.copyWith(color: PayaboColors.textSubtleWarm)),
      const SizedBox(height: 20),
      if (widget.overview != null) widget.overview!,
      if (narrow) ...[categories, const SizedBox(height: 18), recent] else
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: categories),
          const SizedBox(width: 20),
          Expanded(flex: 6, child: recent),
        ]),
    ]);
  }

  Widget _entry(StatementEntry e) {
    final t = Theme.of(context).textTheme;
    return Material(
        color: Colors.transparent,
        child: InkWell(
            onTap: () => widget.onEdit(e),
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Row(children: [
                  CircleAvatar(
                      radius: 18,
                      backgroundColor:
                          PayaboColors.spendingMerchantIconWarmSurface,
                      child: Icon(
                          e.transfer
                              ? Icons.swap_horiz
                              : e.pence < 0
                                  ? Icons.north_east
                                  : Icons.south_west,
                          color: PayaboColors.spendingMerchantIconWarmText,
                          size: 18)),
                  const SizedBox(width: 12),
                  Expanded(
                      flex: 2,
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.alias?.call(e) ?? e.merchant,
                                style: t.titleSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            Text(
                                '${_day.format(e.day)}  ·  ${e.parts.isNotEmpty ? "Split · ${pounds(-e.pence)} spending" : e.bankAmount != null ? e.transfer ? "Principal repayment" : "Interest & fees ${pounds(-e.pence)}" : e.transfer ? "Internal transfer" : e.category}${e.held ? " · Held for others" : ""}',
                                style: t.bodyMedium?.copyWith(
                                    color: PayaboColors.textSubtleWarm),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                          ])),
                  const SizedBox(width: 8),
                  Flexible(
                      child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(pounds(e.postedPence),
                                  style: t.titleMedium)))),
                  if (widget.transactions && widget.canSplit?.call(e) == true)
                    IconButton(
                        tooltip:
                            e.parts.isEmpty ? 'Split payment' : 'Edit split',
                        icon: Icon(
                            e.parts.isEmpty
                                ? Icons.call_split
                                : Icons.account_tree_outlined,
                            size: 19),
                        onPressed: () => widget.onSplit?.call(e)),
                ]))));
  }
}
