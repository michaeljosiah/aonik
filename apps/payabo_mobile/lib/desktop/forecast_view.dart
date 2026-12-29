part of 'intelligence_view.dart';

class _ForecastView extends StatefulWidget {
  const _ForecastView(this.data, {super.key});
  final Insights data;
  @override
  State<_ForecastView> createState() => _ForecastState();
}

class _ForecastState extends State<_ForecastView> {
  int days = 30, reserve = 0, expense = 0;
  int? opening, daily;
  DateTime? when;

  Future<void> _change() async {
    final today = widget.data.today;
    final answer = await ask(
        context,
        'Model a scenario',
        [
          Field('Forecast days',
              initial: '$days',
              check: (s) => int.tryParse(s) != null &&
                      int.parse(s) >= 1 &&
                      int.parse(s) <= 365
                  ? null
                  : 'Use 1 to 365 days'),
          Field('Opening amount (£)',
              amount: true,
              allowZero: true,
              optional: true,
              signed: true,
              initial: opening == null ? '' : decimal(opening!)),
          Field('Everyday costs per day (£)',
              amount: true,
              allowZero: true,
              optional: true,
              initial: daily == null ? '' : decimal(daily!)),
          Field('Reserve (£)',
              amount: true, allowZero: true, initial: decimal(reserve)),
          Field('One-off expense (£)',
              amount: true, allowZero: true, initial: decimal(expense)),
          Field('Expense date',
              initial: dateKey(when ?? today.add(const Duration(days: 1))),
              check: validateDate),
        ],
        note:
            'Leave opening and daily costs blank to use recent available balances and estimated variable costs. Exclude recurring bills from daily costs. Nothing is saved or paid.',
        action: 'Calculate');
    if (answer == null || !mounted) return;
    final length = int.parse(answer.first);
    final date = DateTime.parse('${answer.last}T00:00:00Z');
    if (!date.isAfter(today) ||
        date.isAfter(today.add(Duration(days: length)))) {
      notice(context,
          'Choose an expense date within the forecast, starting tomorrow.');
      return;
    }
    setState(() {
      days = length;
      opening = parsePence(answer[1]);
      daily = parsePence(answer[2]);
      reserve = parsePence(answer[3])!;
      expense = parsePence(answer[4])!;
      when = date;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final result = Forecast(data,
            days: days,
            openingOverride: opening,
            dailyOverride: daily,
            reserve: reserve,
            expense: expense,
            expenseDay: when)
        .report;
    final base = expense == 0
        ? null
        : Forecast(data,
                days: days,
                openingOverride: opening,
                dailyOverride: daily,
                reserve: reserve)
            .report;
    final rows = result['timeline'] as List<Json>;
    final amounts = rows.map((r) => r['closing']).whereType<int>().toList();
    final valid = amounts.isNotEmpty;
    final assumptions = result['assumptions'] as List<String>;
    return ListView(children: [
      Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('$days days · Through ${result["through"]}',
                style: Theme.of(context).textTheme.titleSmall),
            Wrap(children: [
              if (expense != 0 ||
                  reserve != 0 ||
                  daily != null ||
                  opening != null ||
                  days != 30)
                TextButton(
                    onPressed: () => setState(() {
                          days = 30;
                          reserve = 0;
                          expense = 0;
                          daily = null;
                          opening = null;
                          when = null;
                        }),
                    child: const Text('Reset')),
              TextButton.icon(
                  onPressed: _change,
                  icon: const Icon(Icons.tune),
                  label: const Text('Model a scenario'))
            ])
          ]),
      const SizedBox(height: 12),
      _metrics(context, {
        'Estimated allowance': _money(result['safeToSpend']),
        'Lowest balance': _money(result['minimum']),
        'Closing balance': _money(result['closing'])
      }),
      _panel(context, 'Projected balance', [
        if (valid) ...[
          _line(context, 'Low on ${result["minimumDate"]}',
              _money(result['minimum']),
              note:
                  'Reserve ${pounds(reserve)} · Based on opening and daily closing amounts'),
          SizedBox(
              height: 150,
              child: Semantics(
                  label:
                      'Projected balance falls as low as ${_money(result["minimum"])} and ends at ${_money(result["closing"])}',
                  child: CustomPaint(
                      painter: _BalanceChart(
                          [result['opening'] as int, ...amounts], reserve)))),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Text('Today'),
            Text(_short(data.today.add(Duration(days: days))))
          ]),
          const SizedBox(height: 10),
          if ((result['shortfall'] as int) > 0)
            Text(
                'Projected reserve shortfall of ${_money(result["shortfall"])}.',
                style: Theme.of(context).textTheme.titleMedium),
          if (base != null)
            _line(
                context, 'Without the one-off expense', _money(base['closing']),
                note:
                    'Baseline closing balance · Minimum ${_money(base["minimum"])}'),
          const Text(
              'Orange shows projected cash. The horizontal line marks your reserve. The allowance is the lowest balance less that reserve, floored at zero.')
        ] else ...[
          const Text('A reliable projection needs more information.'),
          for (final note in assumptions.where((s) => s.startsWith('Enter')))
            Text(note),
          Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                  onPressed: _change, child: const Text('Enter assumptions')))
        ]
      ]),
      _pair(
          _panel(context, 'Expected movement', [
            _line(context, 'Opening amount', _money(result['opening'])),
            if ((result['heldReserve'] as int) > 0)
              _line(context, 'Already deducted for others',
                  _money(result['heldReserve'])),
            _line(context, 'Income', _money(result['recurringIncome'])),
            _line(context, 'Recurring bills', _money(result['bills'])),
            _line(
                context, 'Everyday costs per day', _money(result['dailyCost'])),
            if (expense > 0)
              _line(context, 'One-off · ${result["expenseDate"]}',
                  pounds(expense)),
            _line(context, 'Total spending', _money(result['estimatedSpend']))
          ]),
          _panel(context, 'How the estimate works', [
            for (final note in assumptions)
              Padding(
                  padding: const EdgeInsets.only(bottom: 10), child: Text(note))
          ])),
      ExpansionTile(title: const Text('Daily forecast'), children: [
        for (final r in rows)
          _line(context, r['day'] as String, _money(r['closing']),
              note:
                  'In ${_money(r["income"])} · Bills ${_money(r["bills"])} · Net ${_money(r["net"])}')
      ])
    ]);
  }
}

class _BalanceChart extends CustomPainter {
  const _BalanceChart(this.amounts, this.reserve);
  final List<int> amounts;
  final int reserve;
  @override
  void paint(Canvas canvas, Size size) {
    final hi = max(reserve, amounts.reduce(max)),
        lo = min(reserve, amounts.reduce(min));
    double y(int amount) =>
        size.height - 8 - (size.height - 16) * (amount - lo) / max(1, hi - lo);
    final graph = Path()..moveTo(0, y(amounts.first));
    for (var i = 1; i < amounts.length; i++) {
      graph.lineTo(size.width * i / (amounts.length - 1), y(amounts[i]));
    }
    final fill = Path.from(graph)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
        fill,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x45F37920), Color(0x02F37920)])
              .createShader(Offset.zero & size));
    canvas.drawLine(
        Offset(0, y(reserve)),
        Offset(size.width, y(reserve)),
        Paint()
          ..color = PayaboColors.textSubtleWarm
          ..strokeWidth = 1.5);
    canvas.drawPath(
        graph,
        Paint()
          ..color = PayaboColors.primary
          ..strokeWidth = 3
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_BalanceChart oldDelegate) =>
      oldDelegate.amounts != amounts || oldDelegate.reserve != reserve;
}
