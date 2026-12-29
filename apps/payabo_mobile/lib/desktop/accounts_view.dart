import 'package:flutter/material.dart';

import '../shared/widgets/payabo_card.dart';
import 'card_statement.dart';
import 'desktop_controller.dart';
import 'dialogs.dart';
import 'insights.dart';
import 'portfolio.dart';
import 'spending_view.dart';
import 'statement.dart';
import 'statement_review.dart';
import 'workspace.dart';

String _money(dynamic n) => n == null ? 'Incomplete' : pounds(n as int);
String _percent(int n) => '${decimal(n)}%';
String _date(DateTime? day) => day == null ? '' : dateKey(day);
Field _amount(String name, int? value,
        {bool signed = false, bool optional = true}) =>
    Field(name,
        initial: value == null ? '' : decimal(value),
        optional: optional,
        amount: true,
        signed: signed,
        allowZero: true);

class AccountsView extends StatelessWidget {
  const AccountsView(this.c, {super.key});
  final DesktopController c;
  Workspace get w => c.data;
  DateTime get today => calendarDay(DateTime.now());
  Portfolio get portfolio =>
      Portfolio(Insights(w, w.accounts.keys.toSet(), today));

  @override
  Widget build(BuildContext context) {
    final book = portfolio;
    final totals = book.position.report(includeItems: true);
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PayaboCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 38, runSpacing: 12, children: [
          for (final e in {
            'Personal assets': 'assets',
            'Liabilities': 'liabilities',
            'Held for others': 'heldReserve',
            'Net worth': 'netWorth'
          }.entries)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.key, style: theme.textTheme.labelMedium),
              Text(_money(totals[e.value]),
                  style: theme.textTheme.headlineSmall)
            ])
        ]),
        const SizedBox(height: 10),
        Text(
            'Ownership applies to balances. Transactions show full amounts. Check missing balances and avoid duplicating manual items in Net worth.',
            style: theme.textTheme.bodySmall),
      ])),
      if (w.accounts.isEmpty)
        const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
                'Add a cash account, credit card, loan or asset to begin.')),
      for (final group
          in w.accounts.keys.map((id) => w.profile(id).type.group).toSet()) ...[
        Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 8),
            child: Text(group, style: theme.textTheme.titleLarge)),
        for (final id
            in w.accounts.keys.where((id) => w.profile(id).type.group == group))
          _tile(context, id, book)
      ],
    ]);
  }

  Widget _tile(BuildContext context, String id, Portfolio book) {
    final p = w.profile(id), t = p.type;
    final info = book.details(id);
    final point = book.position.point(id);
    final balance = point?.cleared;
    final card = t == AccountType.card;
    final history = book.position.history(id);
    final links = w.repayments.values.where((r) => r.account == id);
    final entries = w.entries(id);
    Widget action(String label, Future<void> Function() fn) =>
        TextButton(onPressed: () => c.run(context, fn), child: Text(label));
    return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: PayaboCard(
            child: ExpansionTile(
                key: PageStorageKey('profile-$id'),
                tilePadding: EdgeInsets.zero,
                leading: Icon(t.cash
                    ? Icons.account_balance_outlined
                    : card
                        ? Icons.credit_card
                        : t.debt
                            ? Icons.payments_outlined
                            : t == AccountType.property
                                ? Icons.house_outlined
                                : Icons.trending_up),
                title: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 10,
                    children: [
                      Text(w.accounts[id]!),
                      Text(balance == null
                          ? 'Balance needed'
                          : t.debt && balance < 0
                              ? '${pounds(-balance)} owed'
                              : pounds(balance))
                    ]),
                subtitle: Text([
                  t.label,
                  if (p.provider.isNotEmpty) p.provider,
                  p.share == 0
                      ? 'Managed for others'
                      : '${_percent(p.share)} owned',
                  if (point != null) dateKey(point.at),
                  if (info['balance']['stale'] == true && point != null)
                    'Update due',
                  if (p.due != null)
                    '${pounds(p.payment!)} due ${info["nextPayment"]}'
                ].join(' · ')),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Wrap(spacing: 20, runSpacing: 8, children: [
                Text('Personal value  ${_money(info["ownedBalance"])}'),
                if (t.cash) Text('Available  ${_money(point?.available)}'),
                if (p.limit != null) Text('Limit  ${pounds(p.limit!)}'),
                if (info['utilisationBps'] != null)
                  Text('Used  ${_percent(info["utilisationBps"] as int)}'),
                if (info['availableCredit'] != null)
                  Text('Available credit  ${_money(info["availableCredit"])}'),
                if (p.minimum != null) Text('Minimum  ${pounds(p.minimum!)}'),
                if (info['belowMinimum'] == true)
                  const Text('Planned payment below minimum'),
                if (p.original != null)
                  Text('Original  ${pounds(p.original!)}'),
                if (p.rate != null) Text('APR  ${_percent(p.rate!)}'),
                if (p.promoEnd != null)
                  Text(
                      '${_percent(p.promoRate!)} through ${dateKey(p.promoEnd!)}'),
                if (p.months != null) Text('Term  ${p.months} months'),
                if (p.property != null)
                  Text('Secured on ${w.accounts[p.property]}'),
                if (p.funding != null)
                  Text('Payments · ${w.accounts[p.funding]}'),
                if (info['equity'] != null)
                  Text('Property equity  ${_money(info["equity"])}'),
                if (info['ltvBps'] != null)
                  Text('Loan to value  ${_percent(info["ltvBps"] as int)}'),
                if (!card && info['estimatedOutstanding'] != null)
                  Text(
                      'Estimated outstanding  ${_money(info["estimatedOutstanding"])}'),
                if (entries.isNotEmpty)
                  Text('${entries.length} posted · ${period(entries)}'),
              ]),
              if (w.isSpace(id))
                const Text(
                    'Starling reports this Space separately. It counts towards assets and is excluded from everyday cash forecasts.')
              else
                Wrap(spacing: 6, children: [
                  action(t.debt ? 'Edit terms' : 'Ownership & details',
                      () => _terms(context, id)),
                  action(t.cash ? 'Record balance' : 'Record value',
                      () => _value(context, id)),
                  if (card) action('Import card CSV', () => _card(context, id)),
                  if (t.debt || t == AccountType.receivable)
                    action('Match repayment', () => _payment(context, id)),
                  if (t.debt)
                    action('Simulate payoff', () => _scenario(context, id)),
                  if (t.cash || card)
                    TextButton(
                        onPressed: () {
                          c.switchTo(id);
                          c.select(page: 1);
                        },
                        child: const Text('Transactions'))
                ]),
              if (card)
                const Text(
                    'Card purchases count as spending. Repayments require a link to the bank debit. Unmatched credits and missing statements can distort totals.'),
              if (p.due != null && p.funding == null)
                const Text(
                    'Select a funding account to include payments in cashflow.'),
              if (links.isNotEmpty)
                ExpansionTile(
                    title: Text('Repayments · ${links.length}'),
                    children: [
                      for (final r in links)
                        ListTile(
                            title: Text(
                                '${dateKey(r.on)} · ${r.payee} · ${pounds(r.amount)}'),
                            subtitle: Text(!r.current(w)
                                ? 'Evidence changed · review required'
                                : card
                                    ? r.credit == null
                                        ? 'Missing statement match'
                                        : 'Matched card payment'
                                    : r.parts.isNotEmpty
                                        ? 'Principal ${pounds(r.principal)} · Spending ${pounds(r.spending)}'
                                        : 'Principal ${pounds(r.principal)} · Interest ${pounds(r.interest)} · Fees ${pounds(r.fees)}${r.estimated ? " · estimated" : ""}'),
                            trailing: Wrap(children: [
                              if (r.parts.isNotEmpty)
                                action('Edit split',
                                    () => c.split(context, r.entry)),
                              if (card && r.credit == null && r.current(w))
                                action('Link credit',
                                    () => _payment(context, id, existing: r)),
                              action('Undo', () async {
                                if (await confirm(
                                    context,
                                    'Undo repayment?',
                                    'Restore the original classification. Bank entries are preserved.',
                                    'Undo')) {
                                  c.commit(w.copy()..undoRepayment(r.entry));
                                }
                              })
                            ]))
                    ]),
              if (history.isNotEmpty)
                ExpansionTile(
                    title: Text('Value history · ${history.length}'),
                    children: [
                      for (final h in history.take(120))
                        ListTile(
                            title: Text('${dateKey(h.at)} · ${h.source}'),
                            trailing: Text(pounds(h.cleared)))
                    ]),
            ])));
  }

  Future<void> _terms(BuildContext context, String id) async {
    final p = w.profile(id), t = p.type;
    final cash =
        w.accounts.keys.where((k) => w.profile(k).type.cash && k != id);
    final properties =
        w.accounts.keys.where((k) => w.profile(k).type == AccountType.property);
    Field link(String name, String? value, Iterable<String> ids) => Field(name,
        initial: value == null ? 'None' : 'Use · ${w.accounts[value]}',
        options: ['None', for (final k in ids) 'Use · ${w.accounts[k]}']);
    String? lookup(String? label) => w.accounts.keys
        .where((k) => 'Use · ${w.accounts[k]}' == label)
        .firstOrNull;
    final fields = <String, Field>{
      'provider': Field('Institution or description',
          optional: true, initial: p.provider),
      'share': _amount('Your share (%)', p.share, optional: false),
      if (t.debt || t == AccountType.receivable)
        'funding': link('Payment account', p.funding, cash),
      if (t.secured)
        'property': link('Linked property', p.property, properties),
      if (t == AccountType.card) ...{
        'limit': _amount('Credit limit (£)', p.limit),
        'minimum': _amount('Minimum due (£)', p.minimum)
      },
      if (t.debt) ...{
        if (t != AccountType.card)
          'original': _amount('Original balance (£)', p.original),
        'rate': _amount('Standard APR (%)', p.rate),
        'payment': _amount('Planned monthly payment (£)', p.payment),
        'due': Field('Next due (YYYY-MM-DD)',
            optional: true, initial: _date(p.due), check: validateDate),
        'months': Field('Remaining months',
            optional: true,
            initial: p.months?.toString() ?? '',
            check: (s) => int.tryParse(s) == null ? 'Use whole months' : null),
        'promo': _amount('Promotional APR (%)', p.promoRate),
        'end': Field('Promotion ends (YYYY-MM-DD)',
            optional: true, initial: _date(p.promoEnd), check: validateDate),
      }
    };
    final a = await ask(context, w.accounts[id]!, fields.values.toList(),
        note:
            'Use 0% for an account managed for others. Ownership applies to all dates. Pair a payment with its next due date. Forecasts assume the full payment leaves the selected account.');
    if (a == null) return;
    final v = Map.fromIterables(fields.keys, a);
    int? amount(String key) => parsePence(v[key] ?? '');
    DateTime? day(String k) => (v[k] ?? '').isEmpty ? null : isoDay(v[k]);
    final next = w.copy();
    next.configure(
        id,
        AccountProfile(t,
            provider: v['provider']!,
            share: amount('share')!,
            funding: lookup(v['funding']),
            property: lookup(v['property']),
            limit: amount('limit'),
            minimum: amount('minimum'),
            payment: amount('payment'),
            due: day('due'),
            months: int.tryParse(v['months'] ?? ''),
            original: amount('original'),
            rate: amount('rate'),
            promoRate: amount('promo'),
            promoEnd: day('end')));
    c.commit(next);
  }

  String? _past(String s) =>
      validateDate(s) ??
      (s.compareTo(dateKey(today)) > 0 ? 'Use today or earlier' : null);
  Future<void> _value(BuildContext context, String id) async {
    final t = w.profile(id).type;
    final a = await ask(
        context,
        w.accounts[id]!,
        [
          Field('As of', initial: dateKey(today), check: _past),
          _amount(
              t.debt
                  ? 'Outstanding (£)'
                  : t.cash
                      ? 'Cleared (£)'
                      : 'Value (£)',
              null,
              signed: t.cash || t == AccountType.card,
              optional: false),
          if (t.cash) _amount('Available (£)', null, signed: true)
        ],
        note: t.debt
            ? 'Enter the total owed as a positive amount. A negative card debt indicates a credit balance.'
            : 'Use the full value before ownership adjustments.');
    if (a == null) return;
    final n = w.copy();
    final day = isoDay(a.first), value = parsePence(a[1])!;
    if (t.cash) {
      n.observe(
          id,
          BalancePoint(
              day == today
                  ? DateTime.now().toUtc()
                  : day.add(const Duration(hours: 23, minutes: 59)),
              value,
              parsePence(a.last),
              'Manual'));
    } else {
      n.recordValue(id, day, value);
    }
    c.commit(n);
  }

  Future<void> _card(BuildContext context, String id) async {
    final input = await c.pick();
    if (input == null || !context.mounted) return;
    if (input is! StatementCsv || input.format != StatementFormat.custom) {
      throw const FormatException(
          'Choose a GBP credit card CSV with date, merchant and signed amount or debit and credit columns.');
    }
    final csv = await prepareStatement(context, input);
    if (csv == null || !context.mounted) return;
    final a = await ask(
        context,
        'Check statement totals',
        [
          const Field('Purchase amounts',
              initial: 'Negative or debit column',
              options: ['Negative or debit column', 'Positive signed amounts']),
          Field('Statement start',
              initial: dateKey(csv.rows.last.day), check: _past),
          Field('Statement end',
              initial: dateKey(csv.rows.first.day), check: _past),
          _amount('Opening debt (£)', null, optional: false, signed: true),
          _amount('Closing debt (£)', null, optional: false, signed: true)
        ],
        note:
            'Use the exact dates printed on the statement. Enter debt as positive and a credit balance as negative.',
        action: 'Check credits');
    if (a == null || !context.mounted) return;
    final reverse = a.first.startsWith('Positive');
    final credits = csv.rows.indexed
        .where((e) => reverse ? e.$2.pence < 0 : e.$2.pence > 0)
        .toList();
    final payments = <int>{};
    if (credits.isNotEmpty) {
      final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => StatefulBuilder(
              builder: (ctx, refresh) => AlertDialog(
                      title: const Text('Which credits were card payments?'),
                      content: SizedBox(
                          width: 480,
                          height: 350,
                          child: Column(children: [
                            const Text(
                                'Select repayments from your bank. All other credits will be recorded as refunds.'),
                            Expanded(
                                child: ListView.builder(
                                    itemCount: credits.length,
                                    itemBuilder: (_, index) {
                                      final (i, e) = credits[index];
                                      return CheckboxListTile(
                                          title: Text(
                                              '${e.merchant} · ${pounds(e.pence.abs())}'),
                                          subtitle: Text(dateKey(e.day)),
                                          value: payments.contains(i),
                                          onChanged: (v) => refresh(() {
                                                if (v == true) {
                                                  payments.add(i);
                                                } else {
                                                  payments.remove(i);
                                                }
                                              }));
                                    }))
                          ])),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel')),
                        FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Preview'))
                      ])));
      if (yes != true || !context.mounted) return;
    }
    final next = w.copy();
    final card = cardStatement(next, id, csv,
        reverse: reverse,
        start: isoDay(a[1]),
        end: isoDay(a[2]),
        opening: parsePence(a[3])!,
        closing: parsePence(a[4])!,
        payments: payments);
    final continuity = next.statementContinuity(id, card);
    saveCardStatement(next, id, card, identity: csv.accountKey);
    final batch = next.batches.last;
    final rows = next.postings.values
        .where((p) => p.batch == batch['id'])
        .map(next.view)
        .toList();
    if (await reviewStatement(context, card, next.accounts[id]!, rows, 0,
        continuity: continuity)) {
      c.commit(next);
    }
  }

  Future<void> _payment(BuildContext context, String id,
      {Repayment? existing}) async {
    final profile = w.profile(id);
    final card = profile.type == AccountType.card;
    final loan = profile.type.debt && !card;
    final entries = existing == null
        ? w.paymentCandidates(id).toList()
        : [w.postings[existing.entry]!.original];
    if (entries.isEmpty) {
      throw const FormatException(
          'No eligible settled entries. Check the funding account and transactions.');
    }
    String query = '';
    bool itemise = false;
    final chosen = existing != null
        ? existing.entry
        : await showDialog<String>(
            context: context,
            builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
                  final filtered = entries
                      .where((e) => normalise(
                              '${dateKey(e.day)} ${e.merchant} ${pounds(e.pence)}')
                          .contains(query))
                      .toList();
                  return AlertDialog(
                      title: Text('Select payment · ${w.accounts[id]}'),
                      content: SizedBox(
                          width: 530,
                          height: 410,
                          child: Column(children: [
                            TextField(
                                decoration: const InputDecoration(
                                    labelText:
                                        'Search merchant, date or amount'),
                                onChanged: (s) =>
                                    refresh(() => query = normalise(s))),
                            Expanded(
                                child: ListView.builder(
                                    itemCount: filtered.length,
                                    itemBuilder: (_, i) {
                                      final e = filtered[i],
                                          matches = card
                                              ? w.cardMatches(id, e).length
                                              : 0;
                                      return ListTile(
                                          trailing: loan
                                              ? TextButton(
                                                  onPressed: () {
                                                    itemise = true;
                                                    Navigator.pop(ctx, e.id);
                                                  },
                                                  child: const Text(
                                                      'Split payment'))
                                              : null,
                                          title: Text(
                                              '${e.merchant} · ${pounds(e.pence)}'),
                                          subtitle: Text(
                                              '${w.accounts[w.postings[e.id]!.account]} · ${dateKey(e.day)}${card ? " · $matches card matches" : ""}'),
                                          onTap: () =>
                                              Navigator.pop(ctx, e.id));
                                    }))
                          ])),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel'))
                      ]);
                }));
    if (chosen == null || !context.mounted) return;
    if (itemise) return c.split(context, chosen, loan: id);
    final e = w.postings[chosen]!.original;
    final matches = w.cardMatches(id, e);
    final options = [
      for (final (i, m) in matches.indexed)
        '${i + 1} · ${dateKey(m.original.day)} · ${m.original.merchant}'
    ];
    if (existing != null && matches.isEmpty) {
      throw const FormatException('No matching statement credit yet.');
    }
    final prior =
        w.observations(id, e.day.subtract(const Duration(days: 1))).firstOrNull;
    final rate = profile.rateOn(e.day);
    final estimate = loan && prior != null && rate != null
        ? monthlyInterest(prior.cleared.abs(), rate)
        : null;
    final a = await ask(
        context,
        'Review repayment',
        [
          if (options.isNotEmpty)
            Field('Card credit', options: options, initial: options.first),
          if (loan) ...[
            _amount('Interest (£)', estimate, optional: false),
            _amount('Fees (£)', 0, optional: false),
            Field('Basis',
                initial: estimate == null ? 'Statement' : 'Estimated',
                options: const ['Estimated', 'Statement'])
          ],
          if (!loan && options.isEmpty)
            const Field('Treatment',
                initial: 'Principal repayment',
                options: ['Principal repayment'])
        ],
        note:
            '${dateKey(e.day)} · ${e.merchant} · ${pounds(e.pence)} → ${w.accounts[id]}\n${card && options.isEmpty ? "No matching credit. Purchases may be missing until you import the statement." : loan ? "Only interest and fees count as spending. Check estimated monthly interest against lender evidence." : "The repayment is excluded from personal income and spending."}',
        action: 'Continue');
    if (a == null || !context.mounted) return;
    final next = w.copy();
    final r = next.reconcile(id, chosen,
        credit: options.isEmpty ? null : matches[options.indexOf(a.first)].id,
        interest: loan ? parsePence(a.first)! : 0,
        fees: loan ? parsePence(a[1])! : 0,
        estimated: loan && a.last == 'Estimated');
    if (await confirm(
        context,
        'Save repayment?',
        '${w.accounts[id]} · principal ${pounds(r.principal)} · interest ${pounds(r.interest)} · fees ${pounds(r.fees)}. Recorded balances stay unchanged.',
        'Save')) {
      c.commit(next);
    }
  }

  Future<void> _scenario(BuildContext context, String id) async {
    final p = w.profile(id);
    final a = await ask(
        context,
        'Compare monthly payments',
        [
          _amount('Monthly payment (£)', p.payment, optional: false),
          _amount('Extra each month (£)', 0, optional: false)
        ],
        note: 'Uses the latest recorded debt and APR. No changes are saved.',
        action: 'Compare');
    if (a == null || !context.mounted) return;
    final s = portfolio.simulate(id,
        payment: parsePence(a.first), extra: parsePence(a.last)!);
    final rows = s['scenario']['schedule'] as List;
    await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text('Estimated payoff · ${w.accounts[id]}'),
                content: SizedBox(
                    width: 560,
                    height: 450,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s['basis'] as String),
                          for (final key in ['baseline', 'scenario'])
                            ListTile(
                                title: Text(
                                    '${key == "baseline" ? "Current" : "With extra"} · ${s[key]["finish"] ?? (s[key]["status"] == "horizon" ? "Beyond 600 months" : "Payment too low")}'),
                                subtitle: Text(
                                    '${s[key]["months"]} months · ${_money(s[key]["interest"])} interest · ${_money(s[key]["remaining"])} left${s[key]["beyondTerm"] == true ? " · Beyond term" : ""}')),
                          if (s['interestSaved'] != null)
                            Text(
                                'Save ${_money(s["interestSaved"])} in interest · ${s["monthsSaved"]} months earlier'),
                          const Divider(),
                          Expanded(
                              child: ListView.builder(
                                  itemCount: rows.length,
                                  itemBuilder: (_, i) {
                                    final row = rows[i] as Json;
                                    return ListTile(
                                        title: Text(
                                            '${row["day"]} · ${_money(row["amount"])}'),
                                        subtitle: Text(
                                            'Principal ${_money(row["principal"])} · Interest ${_money(row["interest"])} · Left ${_money(row["balance"])}'));
                                  }))
                        ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'))
                ]));
  }
}
