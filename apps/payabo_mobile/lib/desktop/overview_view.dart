import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../shared/widgets/payabo_card.dart';
import 'desktop_controller.dart';
import 'insights.dart';
import 'position.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

class OverviewView extends StatelessWidget {
  const OverviewView(this.c, {super.key});
  final DesktopController c;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme, today = calendarDay(DateTime.now());
    final ids = c.account == null ? c.data.accounts.keys.toSet() : {c.account!};
    final d = Insights(c.data, ids, today);
    final pos = Position(d);
    final people =
        c.data.beneficiaries.values.where((b) => b.accounts.any(ids.contains));
    final end = c.month.isEmpty ? today : isoDay('${c.month}-01');
    final months = [
      for (var i = 5; i >= 0; i--) DateTime.utc(end.year, end.month - i)
    ];
    final values = [
      for (final m in months)
        Spending(d.range(
            m,
            DateTime.utc(m.year, m.month + 1, 0).isAfter(today)
                ? today
                : DateTime.utc(m.year, m.month + 1, 0)))
    ];
    final peak = values.fold(1, (v, m) => max(v, max(m.incoming, m.outgoing)));
    final unlinked = d.all
        .where((e) =>
            e.held &&
            !people.any((p) =>
                p.links[d.accountOf(e)]?.labels
                    .contains(normalise(e.category)) ==
                true))
        .length;
    final review = d.all
        .where((e) => isSpend(e) && isPlaceholderCategory(e.category))
        .length;
    final observed = ids
        .where((id) =>
            c.data.profile(id).type.cash && c.data.profile(id).share > 0)
        .map(pos.point)
        .nonNulls
        .map((p) => p.at.toLocal())
        .toList()
      ..sort();
    Widget amount(String label, String value, String note) =>
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: t.titleSmall),
          Text(value, style: t.displayMedium),
          Text(note, style: t.bodySmall)
        ]);
    final alerts = c.data
        .commitmentOccurrences(ids, today.subtract(const Duration(days: 90)),
            today.add(const Duration(days: 30)), today)
        .where((o) => c.data.commitmentNeedsAttention(o, today))
        .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (alerts.isNotEmpty)
        PayaboCard(
            child: ListTile(
                leading: const Icon(Icons.warning_amber),
                title: Text('${alerts.length} bill commitments need attention'),
                subtitle: Text(alerts
                    .take(3)
                    .map((o) => '${o.commitment.name} · ${dateKey(o.due)}')
                    .join('\n')),
                trailing: TextButton(
                    onPressed: () => c.select(page: 3),
                    child: const Text('Review')))),
      PayaboCard(
          child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 22,
              runSpacing: 12,
              children: [
            amount(
                'Bank available now',
                pos.opening == null ? 'Unknown' : pounds(pos.opening!),
                pos.opening == null
                    ? 'Missing or stale balance'
                    : 'Oldest reading · ${DateFormat("d MMM, HH:mm").format(observed.first)}'),
            if (pos.heldReserve > 0 && pos.opening != null)
              amount('After reserves', pounds(pos.opening! - pos.heldReserve),
                  '${pounds(pos.heldReserve)} reserved'),
            if (people.isNotEmpty || unlinked > 0)
              TextButton.icon(
                  onPressed: () => c.select(page: 14),
                  icon: const Icon(Icons.people_outline),
                  label: Text(
                      '${people.length} beneficiaries · $unlinked unlinked entries')),
            if (review > 0)
              TextButton.icon(
                  onPressed: () => c.select(page: 11),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text('Review $review purchases'))
          ])),
      const SizedBox(height: 12),
      if (people.isNotEmpty)
        PayaboCard(
            child: Column(children: [
          for (final person in people)
            Builder(builder: (_) {
              final s = BeneficiaryStatement(c.data, person, today);
              return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person_outline),
                  title: Text(person.additional.isEmpty
                      ? person.name
                      : '${person.name} · ${person.sources(c.data)}'),
                  subtitle: Text(
                      '${s.reconciled ? "Outstanding" : "Recorded movement · opening unknown"}  ${pounds(s.balance)}   ·   ${s.rows.length} entries through today'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    c.beneficiaryId = person.id;
                    c.select(page: 14);
                  });
            })
        ])),
      const SizedBox(height: 12),
      PayaboCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(alignment: WrapAlignment.spaceBetween, children: [
          Text('Personal income and spending', style: t.titleLarge),
          const Text('●  Money in', style: TextStyle(color: Color(0xff007869))),
          const Text('●  Spending', style: TextStyle(color: Color(0xffbe460b))),
          Text('Through ${DateFormat.yMMM().format(end)}')
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (i, m) in months.indexed)
            Expanded(
                child: Tooltip(
                    message:
                        '${DateFormat.yMMM().format(m)}\nMoney in ${pounds(values[i].incoming)}\nSpending ${pounds(values[i].outgoing)}\nNet ${pounds(values[i].net)}',
                    child: InkWell(
                        onTap: () => c.select(
                            period: dateKey(m).substring(0, 7), page: 1),
                        child: Column(children: [
                          Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                for (final (value, color) in [
                                  (values[i].incoming, const Color(0xff168778)),
                                  (values[i].outgoing, const Color(0xfffc6925))
                                ])
                                  Flexible(
                                      child: Container(
                                          margin: const EdgeInsets.symmetric(
                                              horizontal: 2),
                                          width: 22,
                                          height: 96 * value / peak,
                                          decoration: BoxDecoration(
                                              color: color,
                                              borderRadius:
                                                  const BorderRadius.vertical(
                                                      top:
                                                          Radius.circular(4)))))
                              ]),
                          const SizedBox(height: 6),
                          Text(DateFormat.MMM().format(m), style: t.bodySmall)
                        ]))))
        ]),
        const SizedBox(height: 8),
        Text(
            'Select a month to inspect it. Empty months may have missing data. The latest month may be partial.',
            style: t.bodySmall)
      ])),
      const SizedBox(height: 16)
    ]);
  }
}
