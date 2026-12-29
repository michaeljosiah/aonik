import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

import 'statement_pdf.dart';

typedef InvestmentJson = Map<String, dynamic>;

const _invalidMoneybox = FormatException(
    'Moneybox statement could not be reconciled. No financial data was changed.');

const _kinds = <String, List<String>>{
  'Lifetime ISA': [
    'opening',
    'contributions',
    'pendingInterest',
    'withdrawals',
    'earnings',
    'bonus',
    'penalties',
    'fees',
    'closing'
  ],
  'Stocks & Shares ISA': [
    'opening',
    'contributions',
    'withdrawals',
    'earnings',
    'fees',
    'closing'
  ],
  'Personal Pension': [
    'opening',
    'contributions',
    'transfersIn',
    'taxRelief',
    'drawdown',
    'withdrawals',
    'earnings',
    'fees',
    'closing'
  ],
  '95 Day Notice': [
    'opening',
    'contributions',
    'pendingInterest',
    'withdrawals',
    'earnings',
    'fees',
    'closing'
  ]
};

class MoneyboxStatement {
  MoneyboxStatement(this.raw);
  final InvestmentJson raw;
  String get key => raw['providerKey'] as String;
  String get kind => raw['kind'] as String;
  String get from => raw['from'] as String;
  String get to => raw['to'] as String;
  InvestmentJson get totals => raw['totals'] as InvestmentJson;
  List<InvestmentJson> get holdings =>
      (raw['holdings'] as List).cast<InvestmentJson>();
  List<InvestmentJson> get transactions =>
      (raw['transactions'] as List).cast<InvestmentJson>();
  int get closing => totals['closing'] as int;
  int get opening => totals['opening'] as int;
  InvestmentJson toJson() => raw;
}

class _W {
  _W(List<dynamic> v)
      : x = (v[0] as num).toDouble(),
        y = (v[2] as num).toDouble(),
        s = (v[3] as String).trim();
  final double x, y;
  final String s;
}

typedef _L = List<_W>;
List<_L> _rows(dynamic page) {
  final words = (page as List)
      .cast<List<dynamic>>()
      .map(_W.new)
      .where((w) => w.s.isNotEmpty)
      .toList()
    ..sort((a, b) => a.y.compareTo(b.y));
  final rows = <_L>[];
  for (final w in words) {
    if (rows.isEmpty || w.y - rows.last.first.y > 2.7) rows.add([]);
    rows.last.add(w);
  }
  for (final row in rows) {
    row.sort((a, b) => a.x.compareTo(b.x));
  }
  return rows;
}

String _words(Iterable<_W> words) => words.map((w) => w.s).join(' ');
String _clean(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();
String _date(String s) {
  final bits = s.split('/');
  if (bits.length != 3) throw _invalidMoneybox;
  final d = int.parse(bits[0]);
  final m = int.parse(bits[1]);
  final y = int.parse(bits[2]);
  final date = DateTime.utc(y, m, d);
  if (date.day != d || date.month != m || y < 1900 || y > 9998) {
    throw _invalidMoneybox;
  }
  return date.toIso8601String().substring(0, 10);
}

final _datePattern = RegExp(r'^\d{2}/\d{2}/\d{4}$');
final _cashPattern = RegExp(r'^(-?)(?:£)(-?)(\d[\d,]*)\.(\d\d)$');
int _money(String text, {bool emptyZero = false}) {
  final s = text.replaceAll(' ', '');
  if (emptyZero && (s == '-' || s == '–' || s == '—')) return 0;
  final m = _cashPattern.firstMatch(s);
  if (m == null || (m[1]!.isNotEmpty && m[2]!.isNotEmpty)) {
    throw _invalidMoneybox;
  }
  final n = int.parse(m[3]!.replaceAll(',', '')) * 100 + int.parse(m[4]!);
  return m[1]!.isNotEmpty || m[2]!.isNotEmpty ? -n : n;
}

Future<MoneyboxStatement> readMoneyboxStatement(File file,
    {String? reader}) async {
  final pages = await readPdfWords(file, reader: reader);
  return parseMoneyboxPages(pages);
}

MoneyboxStatement parseMoneyboxPages(List<dynamic> pages) {
  if (pages.length < 2 || pages.length > 100) throw _invalidMoneybox;
  final cover = _rows(pages.first);
  final coverText = cover.map(_words).join('\n');
  if (!coverText.contains('Digital Moneybox Limited') ||
      !coverText.contains('Statement period')) {
    throw _invalidMoneybox;
  }
  final kind =
      _kinds.keys.where((k) => cover.any((r) => _words(r) == k)).singleOrNull;
  if (kind == null) throw _invalidMoneybox;
  final period =
      cover.where((r) => _words(r).contains('Statement period')).single;
  final dates = period.where((w) => _datePattern.hasMatch(w.s)).toList();
  if (dates.length != 2) throw _invalidMoneybox;
  final from = _date(dates.first.s), to = _date(dates.last.s);
  if (from.compareTo(to) > 0) throw _invalidMoneybox;
  final ref =
      cover.where((r) => _words(r).contains('Account Reference')).singleOrNull;
  if (ref == null && kind != '95 Day Notice') throw _invalidMoneybox;
  final accountRef = ref == null
      ? 'owner-confirmed-single-account'
      : _words(ref.where((w) => w.x > 215 && w.x < 400));
  if (ref != null && !RegExp(r'^[A-Za-z0-9]{5,50}$').hasMatch(accountRef)) {
    throw _invalidMoneybox;
  }
  final key =
      sha256.convert(utf8.encode('moneybox:$kind:$accountRef')).toString();
  final amounts = cover
      .expand((r) => r)
      .where((w) => w.x > 215 && w.x < 270 && _cashPattern.hasMatch(w.s))
      .toList();
  final fields = _kinds[kind]!;
  if (amounts.length != fields.length) throw _invalidMoneybox;
  final totals = <String, int>{
    for (var i = 0; i < fields.length; i++) fields[i]: _money(amounts[i].s)
  };
  if (totals['opening']! < 0 || totals['closing']! < 0) throw _invalidMoneybox;
  int total(String key) => totals[key] ?? 0;
  // Moneybox's after-charge earnings already contain any stated bonuses,
  // penalties, and tax relief. Never count them twice.
  if (total('opening') +
          total('contributions') +
          total('transfersIn') -
          total('withdrawals') -
          total('drawdown') +
          total('earnings') !=
      total('closing')) {
    throw _invalidMoneybox;
  }
  final holdings = <InvestmentJson>[];
  final transactions = <InvestmentJson>[];
  int? cash;
  for (var i = 1; i < pages.length; i++) {
    final lines = _rows(pages[i]);
    final holdingHeader = lines.indexWhere((r) =>
        _words(r).contains('Fund name') && _words(r).contains('Units held'));
    if (holdingHeader >= 0) {
      final body = lines
          .skip(holdingHeader + 1)
          .takeWhile((r) =>
              r.first.y < 790 &&
              !_words(r).contains('Digital Moneybox Limited'))
          .toList();
      final values = body
          .where((r) => r
              .any((w) => w.x > 460 && w.x < 510 && _cashPattern.hasMatch(w.s)))
          .toList();
      for (var j = 0; j < values.length; j++) {
        final row = values[j];
        final low = j == 0
            ? lines[holdingHeader].first.y + 3
            : (values[j - 1].first.y + row.first.y) / 2;
        final high = j + 1 == values.length
            ? row.first.y + 17
            : (values[j + 1].first.y + row.first.y) / 2;
        final name = _clean(_words(body
            .where((r) => r.first.y > low && r.first.y <= high)
            .expand((r) => r)
            .where((w) => w.x < 175)));
        final val = _money(row
            .singleWhere(
                (w) => w.x > 460 && w.x < 510 && _cashPattern.hasMatch(w.s))
            .s);
        if (name.isEmpty || val < 0) throw _invalidMoneybox;
        holdings.add({
          'name': name,
          'value': val,
          'allocation': _words(row.where((w) => w.x >= 175 && w.x < 270)),
          'units': _words(row.where((w) => w.x >= 270 && w.x < 365)),
          'unitPrice': _words(row.where((w) => w.x >= 365 && w.x < 460))
        });
      }
      continue;
    }
    final header = lines.indexWhere((r) =>
        _words(r).contains('Money out') &&
        _words(r).contains('Money in') &&
        _words(r).contains('Cash balance'));
    if (header < 0) throw _invalidMoneybox;
    final body = lines
        .skip(header + 1)
        .takeWhile((r) =>
            !_words(r).startsWith('Note:') &&
            !_words(r).contains('Digital Moneybox Limited'))
        .toList();
    final dated = body
        .where((r) => r.any((w) => w.x < 85 && _datePattern.hasMatch(w.s)))
        .toList();
    for (var j = 0; j < dated.length; j++) {
      final row = dated[j];
      final day = _date(
          row.singleWhere((w) => w.x < 85 && _datePattern.hasMatch(w.s)).s);
      if (day.compareTo(from) < 0 || day.compareTo(to) > 0) {
        throw _invalidMoneybox;
      }
      String field(double min, double max) =>
          _words(row.where((w) => w.x >= min && w.x < max));
      final out = _money(field(315, 397), emptyZero: true);
      final inc = _money(field(397, 480), emptyZero: true);
      final balance = _money(field(480, 545));
      if (out < 0 || inc < 0 || (out != 0 && inc != 0)) throw _invalidMoneybox;
      final low = j == 0
          ? lines[header].first.y + 3
          : (dated[j - 1].first.y + row.first.y) / 2;
      final high = j + 1 == dated.length
          ? row.first.y + 22
          : (dated[j + 1].first.y + row.first.y) / 2;
      final desc = _clean(_words(body
          .where((r) => r.first.y > low && r.first.y <= high)
          .expand((r) => r)
          .where((w) => w.x >= 115 && w.x < 315)));
      if (cash != null && cash + inc - out != balance) throw _invalidMoneybox;
      cash = balance;
      transactions.add({
        'day': day,
        'description': desc,
        'moneyIn': inc,
        'moneyOut': out,
        'cashBalance': balance,
        'sourcePage': i + 1,
        'descriptionVerified': false
      });
    }
  }
  if (transactions.isEmpty || cash == null) throw _invalidMoneybox;
  if (kind != '95 Day Notice' &&
      (holdings.isEmpty ||
          holdings.fold<int>(0, (a, b) => a + (b['value'] as int)) !=
              total('closing'))) {
    throw _invalidMoneybox;
  }
  return MoneyboxStatement({
    'provider': 'Moneybox',
    'providerKey': key,
    'referencePresent': ref != null,
    'kind': kind,
    'from': from,
    'to': to,
    'totals': totals,
    'holdings': holdings,
    'transactions': transactions,
    'cashReconciled': true,
    'coverReconciled': true,
    'descriptionReviewRequired': true
  });
}
