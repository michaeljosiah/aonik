part of 'intelligence_view.dart';

class _WorthView extends StatelessWidget {
  const _WorthView(this.c, this.data);
  final DesktopController c;
  final Insights data;

  String? _past(String value) =>
      validateDate(value) ??
      (value.compareTo(dateKey(data.today)) > 0
          ? 'Use today or an earlier date'
          : null);

  Future<void> _balance(BuildContext context, String id) async {
    final answers = await ask(
        context,
        'Record balance',
        [
          Field('Observation date', initial: dateKey(data.today), check: _past),
          const Field('Cleared amount (£)',
              amount: true, signed: true, allowZero: true),
          const Field('Available amount (£)',
              amount: true, signed: true, allowZero: true, optional: true),
        ],
        note:
            '${c.data.accounts[id]} · Enter the settled balance and what is available after pending debits. Use a minus for an overdraft. A blank available balance leaves forecasts incomplete.');
    if (answers == null) return;
    final day = DateTime.parse(answers.first);
    final date = calendarDay(day);
    final now = DateTime.now().toUtc();
    final at = date == data.today
        ? now
        : date.add(const Duration(hours: 23, minutes: 59, seconds: 59));
    final next = c.data.copy();
    next.observe(
        id,
        BalancePoint(
            at, parsePence(answers[1])!, parsePence(answers[2]), 'Manual'));
    c.commit(next);
  }

  Future<void> _edit(BuildContext context,
      {String? id, bool debt = false}) async {
    final old = c.data.valuations[id];
    final kind = debt ? 'debt' : 'asset';
    final answer = await ask(
        context,
        '${old == null ? 'Add' : 'Edit'} $kind',
        [
          Field('Name', initial: old?.label ?? ''),
          Field('Value (£)',
              amount: true,
              allowZero: true,
              initial: old == null ? '' : decimal(old.amount)),
          Field('Valuation date',
              initial: dateKey(old?.day ?? data.today), check: _past)
        ],
        note:
            'Use a positive value. Leave out any amounts already counted in your bank balances. Goal progress is tracked separately.');
    if (answer == null) return;
    final next = c.data.copy();
    next.valueItem(
        id ?? newId(),
        Valuation(
            answer.first, parsePence(answer[1])!, debt, isoDay(answer.last)));
    c.commit(next);
  }

  @override
  Widget build(BuildContext context) {
    final position = Position(data);
    final report = position.report(includeItems: true);
    final w = c.data;
    Widget items(bool debt) {
      final values = w.valuations.entries.where((e) => e.value.debt == debt);
      return _panel(
          context,
          debt ? 'Other debts' : 'Other assets',
          [
            if (values.isEmpty)
              Text(debt
                  ? 'Add outstanding loan or card balances.'
                  : 'Add investments, property or other assets.'),
            for (final e in values)
              Row(children: [
                Expanded(
                    child: _line(context, e.value.label, pounds(e.value.amount),
                        note: 'Valued ${dateKey(e.value.day)} · Select to edit',
                        tap: () => c.run(context,
                            () => _edit(context, id: e.key, debt: debt)))),
                IconButton(
                    tooltip: 'Remove ${e.value.label}',
                    onPressed: () => c.run(context, () async {
                          if (await confirm(
                              context,
                              'Remove ${e.value.label}?',
                              'This valuation will be removed from your financial position.',
                              'Remove')) {
                            c.commit(w.copy()..valuations.remove(e.key));
                          }
                        }),
                    icon: const Icon(Icons.delete_outline))
              ])
          ],
          action: TextButton.icon(
              onPressed: () => c.run(context, () => _edit(context, debt: debt)),
              icon: const Icon(Icons.add),
              label: Text(debt ? 'Add debt' : 'Add asset')));
    }

    return ListView(children: [
      _metrics(context, {
        'Recorded assets': _money(report['assets']),
        'Liabilities': _money(report['liabilities']),
        if (position.heldReserve > 0)
          'Held for others': pounds(position.heldReserve),
        'Net worth': report['netWorth'] == null
            ? 'Incomplete'
            : _money(report['netWorth'])
      }),
      if (report['netWorth'] == null)
        Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
                'Recorded net ${_money(report["recordedNet"])}. Add missing balances or valuations for a fuller picture.')),
      _Investments(c, data, key: ObjectKey(w)),
      _panel(context, 'Bank balances', [
        const Text(
            'All accounts · Net worth uses the latest cleared balance. Starling main balances exclude Spaces. Add those separately if required.'),
        if (w.accounts.isEmpty)
          Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                  onPressed: () => c.select(page: 2),
                  child: const Text('Go to accounts'))),
        for (final a
            in w.accounts.entries.where((e) => w.profile(e.key).type.cash))
          Builder(builder: (ctx) {
            final point = position.point(a.key);
            final history = position.history(a.key).toList();
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(),
                  _line(ctx, a.value,
                      point == null ? 'Balance needed' : pounds(point.cleared),
                      note: point == null
                          ? 'No observation recorded.'
                          : 'Available ${_money(point.available)} · ${point.source} · ${dateKey(point.at)}${position.age(point) > 1 ? ' · Update needed' : ''}'),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                          onPressed: () =>
                              c.run(context, () => _balance(ctx, a.key)),
                          icon: const Icon(Icons.add),
                          label: const Text('Record balance'))),
                  if (history.isNotEmpty)
                    ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text('Balance history · ${history.length}'),
                        children: [
                          for (final p in history.take(90))
                            Row(children: [
                              Expanded(
                                  child: _line(
                                      ctx,
                                      '${dateKey(p.at)} · ${p.source}',
                                      pounds(p.cleared),
                                      note:
                                          'Available ${_money(p.available)}')),
                              if (p.source == 'Manual')
                                IconButton(
                                    tooltip: 'Remove observation',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () => c.run(context, () async {
                                          if (await confirm(
                                              ctx,
                                              'Remove observation?',
                                              'Remove only this manual balance. The previous observation may become current.',
                                              'Remove')) {
                                            final next = w.copy();
                                            next.balances[a.key]!.removeWhere(
                                                (b) => b.at == p.at);
                                            c.commit(next);
                                          }
                                        }))
                            ])
                        ])
                ]);
          })
      ]),
      _pair(items(false), items(true)),
      _panel(context, 'Net worth history', [
        const Text(
            'Month ends using the latest values known at each date and current ownership. Manage borrowing and other holdings in Accounts.'),
        for (final row in Portfolio(data).history().reversed)
          _line(context, row['day'] as String,
              row['netWorth'] == null ? 'Incomplete' : _money(row['netWorth']),
              note:
                  'Assets ${_money(row["assets"])} · Debts ${_money(row["liabilities"])} · ${(row["staleAccounts"] as List).length} stale'),
      ]),
      const Text(
          'Based on the last known values. Check dates and missing accounts before relying on the total.')
    ]);
  }
}

class _Investments extends StatefulWidget {
  const _Investments(this.c, this.data, {super.key});
  final DesktopController c;
  final Insights data;
  @override
  State<_Investments> createState() => _InvestmentsState();
}

class _InvestmentsState extends State<_Investments> {
  int? monthly;
  int years = 5, rate = 0, target = 0;

  Future<void> model(int opening) async {
    final values = await ask(
        context,
        'Compare investment scenarios',
        [
          Field('Monthly contribution (£)',
              amount: true, allowZero: true, initial: decimal(monthly ?? 0)),
          Field('Years', initial: '$years', check: (s) {
            final v = int.tryParse(s) ?? 0;
            return v >= 1 && v <= 30 ? null : 'Choose 1 to 30 years';
          }),
          Field('Illustrative annual rate (%)', initial: decimal(rate),
              check: (s) {
            final v = parsePence(s);
            return v != null && v.abs() <= 2000
                ? null
                : 'Choose −20 to 20 percent';
          }),
          Field('Target (£)',
              initial: decimal(target), amount: true, allowZero: true),
        ],
        note:
            'Starts at ${pounds(opening)}. Monthly compounding with month-end deposits. Excludes taxes, fees and inflation. No changes to your accounts.',
        action: 'Compare');
    if (values == null || !mounted) return;
    final m = parsePence(values[0])!,
        y = int.parse(values[1]),
        r = parsePence(values[2])!,
        t = parsePence(values[3])!;
    investmentScenario(
        opening: opening, monthly: m, months: 12 * y, annualBps: r, target: t);
    setState(() {
      monthly = m;
      years = y;
      rate = r;
      target = t;
    });
  }

  Future<void> importMoneybox(BuildContext context) async {
    final pick = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['pdf'], allowMultiple: true);
    if (pick == null || !context.mounted) return;
    if (pick.files.length > 10)
      throw const FormatException('Choose at most ten statements.');
    final next = widget.c.data.copy();
    final parsed = <MoneyboxStatement>[];
    for (final f in pick.files) {
      if (f.path == null) throw const FormatException('Select a local PDF.');
      final s = await readMoneyboxStatement(File(f.path!));
      parsed.add(s);
      next.importMoneybox(s);
    }
    if (!context.mounted) return;
    final lines = parsed
        .map((s) =>
            '${s.kind}: ${s.from} – ${s.to}, closing ${pounds(s.closing)}')
        .join('\n');
    final yes = await confirm(
        context,
        'Import Moneybox statements?',
        '$lines\n\nVerified statement totals and running cash balances. No bank transactions will be changed. The 95 Day Notice statement has no account reference; confirm it is your existing account of that type. Transaction descriptions are for review.',
        'Import statements');
    if (yes && context.mounted) widget.c.commit(next);
  }

  Future<void> browseMoneybox(
      BuildContext context, MoneyboxStatement statement) async {
    var page = 0;
    final rows = statement.transactions.reversed.toList();
    const size = 30;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, setPage) => AlertDialog(
                    title: Text('${statement.kind} · statement cash history'),
                    content: SizedBox(
                        width: 680,
                        height: 480,
                        child: Column(children: [
                          const Text(
                              'Source descriptions may be incomplete at page breaks; verify against the original PDF. Cash rows are separate from the bank spending ledger.'),
                          Expanded(
                              child: ListView(children: [
                            for (final r in rows.skip(page * size).take(size))
                              ListTile(
                                title: Text(
                                    '${r['day']} · ${pounds((r['moneyIn'] as int) - (r['moneyOut'] as int))}'),
                                subtitle: Text(
                                    '${r['description'].toString().isEmpty ? 'Description unresolved' : r['description']} · cash balance ${pounds(r['cashBalance'] as int)} · source page ${r['sourcePage'] ?? 'unknown'}'),
                              )
                          ])),
                          Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                TextButton(
                                    onPressed: page == 0
                                        ? null
                                        : () => setPage(() => page--),
                                    child: const Text('Previous')),
                                Text(
                                    '${page + 1} / ${(rows.length / size).ceil()}'),
                                TextButton(
                                    onPressed: (page + 1) * size >= rows.length
                                        ? null
                                        : () => setPage(() => page++),
                                    child: const Text('Next')),
                              ])
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Close'))
                    ])));
  }

  Widget moneyboxCard(BuildContext context, String id, MoneyboxStatement s) {
    final t = s.totals;
    return ExpansionTile(
        title: Text(widget.c.data.accounts[id]!),
        subtitle: Text(
            '${pounds(s.closing)} · valued ${s.to} · statement from ${s.from}'),
        children: [
          _line(context, 'Opening valuation', pounds(s.opening)),
          _line(context, 'Closing valuation', pounds(s.closing)),
          const Text(
              'Observed valuation comparison — not a continuous market return series.'),
          _bar(
              context, 'Opening', s.opening, max(1, max(s.opening, s.closing))),
          _bar(
              context, 'Closing', s.closing, max(1, max(s.opening, s.closing))),
          for (final (key, label) in [
            ('contributions', 'Provider-recorded contributions'),
            ('transfersIn', 'Transfers in'),
            ('withdrawals', 'Withdrawals'),
            ('drawdown', 'Drawdown transfers'),
            ('earnings', 'After-charge earnings (provider figure)'),
            ('bonus', 'LISA bonus (included in earnings)'),
            ('taxRelief', 'Tax relief (provider figure)'),
            ('penalties', 'LISA penalties (included in earnings)'),
            ('fees', 'Fees paid'),
            ('pendingInterest', 'Pending interest')
          ])
            if (t.containsKey(key))
              _line(context, label, pounds(t[key] as int)),
          if (s.kind == '95 Day Notice')
            const Text('Notice savings are not instant-access cash.'),
          if (s.kind == 'Personal Pension')
            const Text('Retirement asset, not available to spend.'),
          const Divider(),
          if (s.holdings.isNotEmpty) const Text('Holdings at statement close'),
          for (final h in s.holdings)
            _line(context, h['name'] as String, pounds(h['value'] as int),
                note: 'Allocation ${h['allocation']} · Units ${h['units']}'),
          Text(
              '${s.transactions.length} dated cash rows; verified running cash balances. Descriptions need review before classification.'),
          const Text(
              'Latest 10 statement cash rows (cash balances do not include invested holdings).'),
          for (final row in s.transactions.reversed.take(10))
            _line(context, row['day'] as String,
                pounds((row['moneyIn'] as int) - (row['moneyOut'] as int)),
                note: (row['description'] as String).isEmpty
                    ? 'Description unresolved'
                    : row['description'] as String),
          TextButton(
              onPressed: () => browseMoneybox(context, s),
              child: const Text('Browse all statement transactions')),
          const Text(
              'Only observed valuations are shown. Market growth between valuation dates is unknown. Overlapping periods are not added.'),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    final book = InvestmentTrack(widget.data);
    final w = widget.data.workspace;
    final example = monthly == null
        ? null
        : investmentScenario(
            opening: book.recorded,
            monthly: monthly!,
            months: years * 12,
            annualBps: rate,
            target: target);
    return _panel(context, 'Investments & pensions', [
      TextButton.icon(
          onPressed: () => widget.c.run(context, () => importMoneybox(context)),
          icon: const Icon(Icons.file_open),
          label: const Text('Import Moneybox PDF statements')),
      for (final id in widget.data.accounts)
        if (w.latestMoneybox(id) case final s?) moneyboxCard(context, id, s),
      const Text(
          'Your share of recorded values. Add or update dated valuations in Accounts. Changes include deposits and withdrawals.'),
      for (final id in book.missing)
        Text('${w.accounts[id]} · valuation missing'),
      for (final entry in book.holdings.entries)
        _line(context, w.accounts[entry.key]!, pounds(entry.value.value),
            note: [
              entry.value.day,
              if (entry.value.stale) 'Stale',
              if (entry.value.change != null)
                'Change since prior value ${pounds(entry.value.change!)}'
            ].join(' · ')),
      _line(context, 'Recorded holdings',
          book.holdings.isEmpty ? 'No values' : pounds(book.recorded)),
      if (book.holdings.isEmpty || book.missing.isNotEmpty)
        TextButton(
            onPressed: () => widget.c.select(page: 2),
            child: const Text('Manage investment accounts')),
      if (book.missing.isEmpty)
        TextButton.icon(
            icon: const Icon(Icons.compare_arrows),
            onPressed: () => widget.c.run(context, () => model(book.recorded)),
            label: Text(book.holdings.isEmpty
                ? 'Model from £0'
                : 'Compare contributions and growth')),
      if (example != null) ...[
        const Divider(),
        Text(
            '$years years · ${pounds(monthly!)} per month · illustrative only'),
        _bar(context, 'With no growth', book.recorded + example.deposits,
            max(example.balance, book.recorded + example.deposits)),
        _bar(context, 'At ${decimal(rate)}% a year', example.balance,
            max(example.balance, book.recorded + example.deposits)),
        _line(context, 'Contributions', pounds(example.deposits)),
        _line(context, 'Modelled gain or loss', pounds(example.growth)),
        if (target > 0)
          _line(
              context, 'Gap to ${pounds(target)} target', pounds(example.gap)),
        const Text(
            'Monthly compounding. Excludes fees, taxes and inflation. Values can fall.'),
        TextButton(
            onPressed: () => setState(() => monthly = null),
            child: const Text('Clear scenario'))
      ]
    ]);
  }
}
