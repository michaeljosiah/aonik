import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'insights.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

enum Topic { spending, income, refunds, cashFlow }

/// A small, explicit question vocabulary. Unknown questions never fall back
/// to an unrelated total. Follow-ups inherit the period and subject.
class MoneyQuestion {
  const MoneyQuestion(this.topic, this.month, [this.filter = '']);
  final Topic topic;
  final String month, filter;

  MoneyQuestion? follow(String input, DateTime today) {
    final q = normalise(input).replaceFirst(RegExp(r'[?!.]$'), '');
    final date = isoDay('$month-01');
    if (const {'previous month', 'and the previous month', 'month before'}
        .contains(q)) {
      return MoneyQuestion(
          topic,
          dateKey(DateTime.utc(date.year, date.month - 1)).substring(0, 7),
          filter);
    }
    if (q == 'last month' || q == 'this month') {
      return MoneyQuestion(
          topic,
          dateKey(DateTime.utc(
                  today.year, today.month - (q == 'last month' ? 1 : 0)))
              .substring(0, 7),
          filter);
    }
    for (final period in ['last month', 'this month', 'previous month']) {
      if (q.endsWith(' $period')) {
        final subject =
            follow(q.substring(0, q.length - period.length - 1), today);
        return subject?.follow(period, today);
      }
    }
    final term = RegExp(
            r'^(?:spending on|how much did i spend (?:on|at)|show spending on) (.+)$')
        .firstMatch(q);
    if (term != null) return MoneyQuestion(Topic.spending, month, term[1]!);
    return switch (q) {
      'spending' ||
      'where did my money go' ||
      'how much did i spend' =>
        MoneyQuestion(Topic.spending, month),
      'income' ||
      'what came in' ||
      'how much did i earn' =>
        MoneyQuestion(Topic.income, month),
      'refunds' || 'what was refunded' => MoneyQuestion(Topic.refunds, month),
      'cash flow' ||
      'what was left' ||
      'net cash flow' =>
        MoneyQuestion(Topic.cashFlow, month),
      _ => null
    };
  }

  List<StatementEntry> answer(Workspace w, String? account, DateTime today) {
    final start = isoDay('$month-01');
    final end = DateTime.utc(start.year, start.month + 1, 0);
    final data = Insights(
        w, account == null ? w.accounts.keys.toSet() : {account}, today,
        start: start, end: end.isAfter(today) ? today : end);
    return [
      if (topic == Topic.income || topic == Topic.cashFlow) ...data.credits,
      if (topic == Topic.refunds || topic == Topic.cashFlow)
        ...data.rows
            .where((e) => e.refund && e.pence > 0 && !e.transfer && !e.held),
      if (topic == Topic.spending || topic == Topic.cashFlow)
        for (final e in data.debits)
          for (final line in e.categoryRows)
            if (filter.isEmpty ||
                matchesEntry(line, {'query': filter}, alias: data.alias(e)))
              line
    ];
  }
}

class AskPayabo extends StatefulWidget {
  const AskPayabo(this.workspace, this.account, this.month, this.today,
      {super.key});
  final Workspace workspace;
  final String? account;
  final String month;
  final DateTime today;
  @override
  State<AskPayabo> createState() => _AskState();
}

class _AskState extends State<AskPayabo> {
  final input = TextEditingController();
  final turns = <(String, MoneyQuestion)>[];
  bool unsupported = false;
  late final start = MoneyQuestion(Topic.spending, widget.month);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void ask(String value) {
    final q = (turns.lastOrNull?.$2 ?? start).follow(value, widget.today);
    setState(() {
      unsupported = q == null;
      if (q == null) return;
      turns.add((value, q));
      if (turns.length > 8) turns.removeAt(0);
      input.clear();
    });
  }

  Widget answer(MoneyQuestion q) {
    final rows = q.answer(widget.workspace, widget.account, widget.today);
    final sum = total(rows.map((e) => e.pence));
    final groups = groupBy(
        rows,
        (e) => q.topic == Topic.spending
            ? e.category
            : q.topic == Topic.cashFlow
                ? (e.refund
                    ? 'Refunds'
                    : e.pence > 0
                        ? 'Income'
                        : 'Spending')
                : e.merchant);
    final amounts =
        groups.map((k, v) => MapEntry(k, total(v.map((e) => e.pence))));
    final entries = amounts.entries.toList()
      ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    final peak = entries.firstOrNull?.value.abs() ?? 0;
    final period = DateFormat('MMMM yyyy').format(isoDay('${q.month}-01'));
    final label = switch (q.topic) {
      Topic.spending => 'Spent',
      Topic.income => 'Income',
      Topic.refunds => 'Refunds',
      Topic.cashFlow => 'Net cash flow'
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          '$period · ${widget.workspace.accounts[widget.account] ?? "All accounts"}',
          style: Theme.of(context).textTheme.labelLarge),
      if (rows.isEmpty)
        const Text('No matching posted transactions in this period.')
      else ...[
        Text(
            '$label${q.filter.isEmpty ? "" : " matching “${q.filter}”"} · ${pounds(q.topic == Topic.spending ? -sum : sum)}',
            style: Theme.of(context).textTheme.titleLarge),
        const Text('Select a bar to inspect the transactions behind it.'),
        for (final item in entries)
          ExpansionTile(
              key: ValueKey((q, item.key)),
              tilePadding: EdgeInsets.zero,
              title: Text(
                  '${item.key} · ${pounds(q.topic == Topic.spending ? -item.value : item.value)}'),
              subtitle: LinearProgressIndicator(
                  value: peak == 0 ? 0 : item.value.abs() / peak, minHeight: 6),
              children: [
                for (final e in groups[item.key]!)
                  ListTile(
                      dense: true,
                      title: Text(e.merchant),
                      subtitle: Text(
                          '${dateKey(e.day)} · ${e.category} · ${widget.workspace.accounts[widget.workspace.postings[e.id]!.account]}'),
                      trailing: Text(pounds(e.pence)))
              ])
      ]
    ]);
  }

  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(18),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Ask about your money',
                style: Theme.of(context).textTheme.titleLarge),
            Text(
                'Local calculations through ${dateKey(widget.today)}. Coverage depends on imports. Transfers and money held for others are excluded. Spending is before refunds.'),
            const SizedBox(height: 12),
            TextField(
                controller: input,
                onSubmitted: ask,
                onChanged: (_) {
                  if (unsupported) setState(() => unsupported = false);
                },
                decoration: InputDecoration(
                    hintText:
                        'Try “Spending on groceries” or “How much did I spend at Tesco?”',
                    suffixIcon: IconButton(
                        tooltip: 'Ask',
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: () => ask(input.text)))),
            Wrap(spacing: 8, children: [
              for (final text in [
                'Where did my money go?',
                'Income',
                'Refunds',
                'Cash flow',
                'Previous month',
                'This month'
              ])
                ActionChip(label: Text(text), onPressed: () => ask(text)),
              if (turns.isNotEmpty)
                TextButton(
                    onPressed: () => setState(() {
                          turns.clear();
                          unsupported = false;
                          input.clear();
                        }),
                    child: const Text('Clear conversation'))
            ]),
            if (unsupported) ...[
              const Text(
                  'Try a suggested question, or copy your question for a paired agent. Nothing is sent automatically.'),
              TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: input.text));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Question copied')));
                    }
                  },
                  child: const Text('Copy question'))
            ],
            const Divider(),
            if (turns.isEmpty)
              answer(start)
            else ...[
              Text(turns.last.$1,
                  style: Theme.of(context).textTheme.titleMedium),
              answer(turns.last.$2),
              for (final turn in turns.reversed.skip(1))
                ExpansionTile(
                    key: ObjectKey(turn),
                    title: Text(turn.$1),
                    subtitle: Text(turn.$2.month),
                    children: [answer(turn.$2)])
            ]
          ])));
}
