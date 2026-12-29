part of 'statement_pdf.dart';

/// Barclays prints the posting dates without years. The statement dates,
/// rather than the years in legal notices, determine the posting period.
class _BarclaysHeader {
  const _BarclaysHeader(this.accountKey, this.suffix, this.period, this.moneyIn,
      this.moneyOut, this.right);
  final String accountKey, suffix;
  final StatementPeriod period;
  final int moneyIn, moneyOut;
  final double right;

  DateTime day(String value) {
    final candidates = <DateTime>{};
    for (var year = period.start.year; year <= period.end.year; year++) {
      try {
        final parsed = _day(value, year);
        if (!parsed.isBefore(period.start) && !parsed.isAfter(period.end)) {
          candidates.add(parsed);
        }
      } on FormatException {
        // A leap day may belong to only one of the years in the period.
      }
    }
    if (candidates.length != 1) throw _layout;
    return candidates.single;
  }

  static _BarclaysHeader? detect(List<_Line> page) {
    final header = page
        .takeWhile(
            (l) => !_text(l).toLowerCase().startsWith('your transactions'))
        .toList();
    final text = header.map(_text).join('\n');
    if (!RegExp(r'\bBarclays\b', caseSensitive: false).hasMatch(text) ||
        !RegExp('Statement date', caseSensitive: false).hasMatch(text)) {
      return null;
    }
    String field(String pattern) {
      final match =
          RegExp(pattern, caseSensitive: false).allMatches(text).toList();
      if (match.length != 1) throw _layout;
      return match.single[1]!;
    }

    const date = r'(\d{1,2} [A-Za-z]{3,9} \d{4})';
    final end = _day(field('Statement date $date'), null);
    final start =
        _day(field('Last statement $date'), null).add(const Duration(days: 1));
    if (end.isBefore(start) || end.difference(start).inDays > 93) throw _layout;
    final sort = field(r'Sort Code (\d\d-\d\d-\d\d)\b').replaceAll('-', '');
    final account = field(r'Account no\.? (\d{8})\b');
    final summary = header.singleWhere(
        (l) => _text(l).toLowerCase().contains('at a glance'),
        orElse: () => throw _layout);
    final right = summary
            .lastWhere((w) => w.key == 'at', orElse: () => throw _layout)
            .left -
        4;
    final summaryText =
        header.map((l) => _text(l.where((w) => w.left >= right))).join('\n');
    int amount(String name) {
      final result = RegExp('^$name ' r'([−+-]?£[\d,]+\.\d{2})$',
              multiLine: true, caseSensitive: false)
          .allMatches(summaryText)
          .toList();
      if (result.length != 1) throw _layout;
      return parsePence(result.single[1]!.replaceFirst('−', '-')) ??
          (throw _layout);
    }

    final opening = amount('Start balance'), closing = amount('End balance');
    final moneyIn = amount('Money in'), moneyOut = amount('Money out');
    if (moneyIn < 0 ||
        moneyOut < 0 ||
        opening + moneyIn - moneyOut != closing) {
      throw _layout;
    }
    return _BarclaysHeader(
        statementAccountKey('Barclays', '$sort$account'),
        account.substring(4),
        StatementPeriod(start, end, opening, closing),
        moneyIn,
        moneyOut,
        right);
  }
}
