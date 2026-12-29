import 'package:flutter/material.dart';
import '../shared/widgets/payabo_card.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'insights.dart';
import 'recurrence.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'workspace.dart';

String commitmentTitle(CommitmentOccurrence o, DateTime today) =>
    switch (o.status(today)) {
      'paid' => 'Payment observed',
      'confirmed' => 'Owner confirmed',
      'partial' => 'Partial payment',
      'pending' => 'Pending bank entry',
      'overdue' => 'Expected payment not observed',
      'unverified' => 'Payment not verified',
      'due' => 'Due — no payment observed yet',
      _ => 'Upcoming',
    };

class CommitmentView extends StatefulWidget {
  const CommitmentView(this.c, {super.key});
  final DesktopController c;
  @override
  State<CommitmentView> createState() => _CommitmentViewState();
}

class _CommitmentViewState extends State<CommitmentView> {
  bool showYear = false;
  String? _date(String s) {
    try {
      isoDay(s);
      return null;
    } on FormatException {
      return 'Use YYYY-MM-DD';
    }
  }

  String? _number(String s, int low, int high) {
    final n = int.tryParse(s);
    return n != null && n >= low && n <= high ? null : 'Enter $low–$high';
  }

  Future<void> _add([Series? detected]) async {
    final c = widget.c;
    final workspace = c.data.copy();
    final accounts = <String, String>{
      for (final (i, e) in workspace.accounts.entries.indexed)
        '${e.value} (${i + 1})': e.key
    };
    if (accounts.isEmpty) throw const FormatException('Add an account first.');
    final label = detected == null
        ? accounts.keys.first
        : accounts.entries.where((e) => e.value == detected.account).first.key;
    final suggested = detected?.last;
    final today = calendarDay(DateTime.now());
    final amount = detected?.amount;
    final payee = suggested == null
        ? ''
        : workspace.postings[suggested.id]?.original.merchant ??
            suggested.merchant;
    final v = await ask(
        context,
        'New bill commitment',
        [
          Field('Name', initial: suggested?.merchant ?? ''),
          Field('Funding account',
              initial: label, options: accounts.keys.toList()),
          Field('Exact bank merchant', initial: payee),
          Field('Category (label only)', initial: suggested?.category ?? ''),
          const Field('Who owns this obligation?',
              initial: 'personal', options: ['personal', 'household', 'held']),
          const Field('Payment method',
              initial: 'manual',
              options: ['manual', 'directDebit', 'standingOrder']),
          Field('Frequency',
              initial: detected?.frequency.name == 'fortnightly'
                  ? 'monthly'
                  : detected?.frequency.name ?? 'monthly',
              options: ['once', 'weekly', 'monthly', 'quarterly', 'annual']),
          Field('First due (YYYY-MM-DD)',
              initial: dateKey(detected?.due(1) ?? today), check: _date),
          Field('Minimum expected (£)',
              amount: true, initial: amount == null ? '' : decimal(amount)),
          Field('Maximum expected (£)',
              amount: true, initial: amount == null ? '' : decimal(amount)),
          const Field('Due date policy (England/Wales)',
              initial: 'exact',
              options: ['exact', 'nextWorkingDay', 'previousWorkingDay']),
          Field('Priority (1 highest)',
              initial: '2', check: (v) => _number(v, 1, 5)),
          Field('Reminder days before',
              initial: '2', check: (v) => _number(v, 0, 30)),
          Field('Grace days after due',
              initial: '2', check: (v) => _number(v, 0, 14)),
        ],
        note:
            'Review every detail. Manual due dates must remain exact. Held obligations stay separate from personal spending; this never moves money.');
    if (v == null || !mounted) return;
    workspace.addBillCommitment(BillCommitment(
        id: newId(),
        name: v[0],
        account: accounts[v[1]]!,
        merchant: v[2],
        category: v[3],
        scope: v[4],
        method: v[5],
        frequency: v[6],
        firstDue: isoDay(v[7]),
        minAmount: parsePence(v[8])!,
        maxAmount: parsePence(v[9])!,
        businessDay: v[10],
        priority: int.parse(v[11]),
        leadDays: int.parse(v[12]),
        graceDays: int.parse(v[13]),
        lateDays: 14));
    c.commit(workspace);
  }

  Future<void> _promote() async {
    final w = widget.c.data;
    final series = detectSeries(
            Insights(w, w.accounts.keys.toSet(), calendarDay(DateTime.now())))
        .where((s) => !s.incoming && s.frequency != Frequency.fortnightly)
        .toList();
    if (series.isEmpty) {
      notice(context,
          'No current recurring estimates. Add a commitment manually.');
      return;
    }
    final selected = await showDialog<Series>(
        context: context,
        builder: (d) => AlertDialog(
              title: const Text('Review a detected recurring payment'),
              content: SizedBox(
                  width: 500,
                  height: 400,
                  child: ListView(children: [
                    for (final s in series)
                      ListTile(
                          title: Text(s.last.merchant),
                          subtitle: Text(
                              '${pounds(s.amount)} · ${s.frequency.name} · estimate ${dateKey(s.due(1))}'),
                          onTap: () => Navigator.pop(d, s))
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(d),
                    child: const Text('Cancel'))
              ],
            ));
    if (selected != null && mounted) await _add(selected);
  }

  Future<void> _confirm(CommitmentOccurrence o, DateTime today) async {
    final v = await ask(
        context,
        'Record payment confirmed by you',
        [
          Field('Amount (£)',
              amount: true, initial: decimal(o.commitment.minAmount)),
          Field('Actual payment date', initial: dateKey(today), check: _date),
          const Field('Evidence / reference')
        ],
        note:
            'Only confirm if you have checked actual payment. This will be marked owner reported, not bank matched.');
    if (v == null || !mounted) return;
    final w = widget.c.data.copy();
    w.confirmCommitment(o.id, parsePence(v[0])!, isoDay(v[1]), v[2], today);
    widget.c.commit(w);
  }

  Future<void> _retire(BillCommitment item, DateTime today) async {
    final v = await ask(
        context,
        'Stop future occurrences',
        [
          Field('Effective nominal date',
              initial: dateKey(today.isBefore(item.firstDue)
                  ? item.firstDue
                  : today.add(const Duration(days: 1))),
              check: _date)
        ],
        note:
            'Historical occurrences will remain. This does not cancel a direct debit or payee.');
    if (v == null || !mounted) return;
    final date = isoDay(v[0]);
    if (date.isBefore(today)) {
      throw const FormatException('Choose today or later.');
    }
    final w = widget.c.data.copy();
    w.retireBillCommitment(item.id, date);
    widget.c.commit(w);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c, w = c.data, today = calendarDay(DateTime.now());
    final occurrences = w.commitmentOccurrences(
        w.accounts.keys.toSet(),
        today.subtract(Duration(days: showYear ? 365 : 90)),
        today.add(const Duration(days: 60)),
        today);
    final alerts =
        occurrences.where((o) => w.commitmentNeedsAttention(o, today)).toList();
    return PayaboCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Bill commitments',
                style: Theme.of(context).textTheme.titleLarge),
            TextButton.icon(
                onPressed: () => c.run(context, _add),
                icon: const Icon(Icons.add),
                label: const Text('Add commitment')),
            TextButton(
                onPressed: () => c.run(context, _promote),
                child: const Text('Review recurring estimate')),
          ]),
      const Text(
          'Declared obligations and actual outgoing evidence; not spending categories or payment instructions. Check the bank before paying again.'),
      if (alerts.isNotEmpty)
        Text('${alerts.length} need attention',
            style: Theme.of(context).textTheme.titleMedium),
      for (final o in alerts)
        ListTile(
          leading: const Icon(Icons.warning_amber),
          title: Text('${o.commitment.name}: ${commitmentTitle(o, today)}'),
          subtitle: Text(
              'Due ${dateKey(o.due)} · ${pounds(o.commitment.minAmount)} · ${o.lastSync == null ? 'No bank sync recorded' : 'Last sync ${o.lastSync}'}'),
          trailing: TextButton(
              onPressed: () => c.run(context, () async {
                    final next = w.copy();
                    next.commitmentAlertAcknowledgements.add(o.alertKey(today));
                    c.commit(next);
                  }),
              child: const Text('Acknowledge')),
        ),
      if (w.billCommitments.isEmpty) const Text('No declared commitments yet.'),
      for (final item in w.billCommitments.values)
        ExpansionTile(
            title: Text(item.name),
            subtitle: Text(
                '${item.frequency} · ${item.method} · ${item.scope}${item.retiredOn == null ? '' : ' · retired'}'),
            children: [
              Text(
                  '${w.accounts[item.account]} · ${item.merchant} · ${item.category} · priority ${item.priority}'),
              Text(
                  '${pounds(item.minAmount)}–${pounds(item.maxAmount)} · date policy ${item.businessDay}'),
              if (item.retiredOn == null)
                TextButton(
                    onPressed: () => c.run(context, () => _retire(item, today)),
                    child: const Text('Retire future occurrences')),
              for (final o
                  in occurrences.where((o) => o.commitment.id == item.id))
                ListTile(
                    title: Text(
                        '${dateKey(o.due)} · ${commitmentTitle(o, today)}'),
                    subtitle: Text(
                        '${pounds(o.paid)} observed/confirmed of ${pounds(item.minAmount)} expected'
                        '${o.ambiguous ? ' · ambiguous evidence' : ''}'
                        '${o.confirmation != null ? '\nOwner: ${o.confirmation!['note']}' : ''}'
                        '${o.matches.map((p) => '\n${dateKey(p.original.day)} · ${p.original.merchant} · ${pounds(-p.original.postedPence)}').join()}'),
                    trailing: o.confirmation == null &&
                            o.paid == 0 &&
                            !o.due.isAfter(
                                today.add(Duration(days: item.earlyDays)))
                        ? TextButton(
                            onPressed: () =>
                                c.run(context, () => _confirm(o, today)),
                            child: const Text('Confirm external payment'))
                        : null),
            ]),
      if (w.billCommitments.isNotEmpty)
        TextButton(
            onPressed: () => setState(() => showYear = !showYear),
            child: Text(showYear ? 'Show last 90 days' : 'Show last year')),
    ]));
  }
}
