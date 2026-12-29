part of 'statement.dart';

enum StatementFormat { starling, barclays, custom }

sealed class StatementInput {}

class BankStatement implements StatementInput {
  const BankStatement(this.bank, this.source, this.rows,
      {this.accountKey, this.suffix, this.note, this.period});
  final String bank, source;
  final List<StatementEntry> rows;
  final String? accountKey, suffix, note;
  final StatementPeriod? period;
}

class StatementPeriod {
  const StatementPeriod(this.start, this.end, this.opening, this.closing);
  final DateTime start, end;
  final int opening, closing;
}

String statementAccountKey(String bank, String identity) =>
    sha256.convert(utf8.encode('$bank:$identity')).toString();

class StatementColumns {
  const StatementColumns(this.date, this.merchant,
      {this.amount, this.debit, this.credit, this.category, this.type});
  final int date, merchant;
  final int? amount, debit, credit, category, type;
}

class StatementCsv implements StatementInput {
  StatementCsv._(this.headers, this._records, this.format);
  final List<String> headers;
  final List<List<String>> _records;
  final StatementFormat format;
  int index(String name) => headers.indexWhere((h) => h.toLowerCase() == name);
  int? optional(String name) => index(name) < 0 ? null : index(name);

  factory StatementCsv.bytes(List<int> data) {
    if (data.length > maxCsvBytes) {
      throw const FormatException('CSV files must be 5 MiB or smaller.');
    }
    String text;
    try {
      text = utf8.decode(data);
    } on FormatException {
      // Older UK bank downloads use Windows-1252, including the pound sign.
      const high = '€\uFFFD‚ƒ„…†‡ˆ‰Š‹Œ\uFFFDŽ\uFFFD\uFFFD‘’“”•–—˜™š›œ\uFFFDžŸ';
      text = String.fromCharCodes(
          data.map((b) => b >= 128 && b < 160 ? high.codeUnitAt(b - 128) : b));
    }
    return StatementCsv.parse(text);
  }

  factory StatementCsv.parse(String text) {
    if (text.contains('\x00') || text.contains('\uFFFD')) {
      throw const FormatException(
          'Please use a UTF-8 or Windows-1252 CSV file.');
    }
    final clean = text
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trimLeft();
    final first = clean.split('\n').first;
    final separator = first.contains('\t')
        ? '\t'
        : first.contains(';')
            ? ';'
            : ',';
    late List<List<String>> records;
    try {
      records = CsvToListConverter(
              fieldDelimiter: separator,
              shouldParseNumbers: false,
              allowInvalid: false,
              eol: '\n')
          .convert<String>(clean)
          .where((r) => r.length != 1 || r.single.trim().isNotEmpty)
          .toList();
    } catch (_) {
      throw const FormatException(
          'Check the CSV quotes and column separators.');
    }
    if (records.length < 2 || records.length > 25001) {
      throw const FormatException(
          'Choose a CSV with 1 to 25,000 transactions.');
    }
    final headers = records
        .removeAt(0)
        .map((h) => h.trim().replaceAll(RegExp(r'\s+'), ' '))
        .toList();
    final keys = headers.map((s) => s.toLowerCase()).toSet();
    if (headers.length < 3 ||
        headers.length > 128 ||
        keys.length != headers.length ||
        headers.any((s) => s.isEmpty || s.length > 100) ||
        records.any((r) => r.length != headers.length)) {
      throw const FormatException(
          'Use one header row with unique names and the same number of columns on each line.');
    }
    final starling =
        keys.containsAll(['date', 'counter party', 'amount (gbp)']);
    final barclays =
        keys.containsAll(['date', 'account', 'amount', 'subcategory', 'memo']);
    if (starling && barclays) {
      throw const FormatException('Ambiguous bank columns.');
    }
    return StatementCsv._(
        headers,
        records,
        starling
            ? StatementFormat.starling
            : barclays
                ? StatementFormat.barclays
                : StatementFormat.custom);
  }

  BankStatement read([StatementColumns? mapping]) {
    final bank = switch (format) {
      StatementFormat.barclays => 'Barclays',
      StatementFormat.starling => 'Starling',
      StatementFormat.custom => 'Bank'
    };
    final fields = switch (format) {
      StatementFormat.starling => StatementColumns(
          index('date'), index('counter party'),
          amount: index('amount (gbp)'),
          category: optional('spending category'),
          type: optional('type')),
      StatementFormat.barclays => StatementColumns(index('date'), index('memo'),
          amount: index('amount'), type: index('subcategory')),
      StatementFormat.custom => mapping ??
          (throw const FormatException('Map your date, payee and amounts.'))
    };
    final chosen = [
      fields.date,
      fields.merchant,
      fields.amount,
      fields.debit,
      fields.credit,
      fields.category,
      fields.type
    ].whereType<int>().toList();
    if (chosen.any((i) => i < 0 || i >= headers.length) ||
        chosen.toSet().length != chosen.length ||
        (fields.amount == null
            ? fields.debit == null || fields.credit == null
            : fields.debit != null || fields.credit != null)) {
      throw const FormatException(
          'Use different columns for each field. Choose a signed amount or separate debit and credit columns.');
    }
    final foreign = RegExp(
        r'\b(USD|EUR|AUD|CAD|JPY|CHF|NZD|NGN|ZAR|INR)\b|[€$]',
        caseSensitive: false);
    if ([fields.amount, fields.debit, fields.credit]
        .whereType<int>()
        .any((i) => foreign.hasMatch(headers[i]))) {
      throw const FormatException('Only GBP statements are supported.');
    }
    final account = optional('account') ?? optional('account number');
    final currency = optional('currency') ?? optional('currency code');
    String? identity;
    final entries = <StatementEntry>[];
    for (final (n, row) in _records.indexed) {
      String cell(int? col) =>
          col == null ? '' : row[col].trim().replaceAll(RegExp(r'\s+'), ' ');
      final error = FormatException(
          'Check the date and GBP amounts in record ${n + 2}. Nothing was saved.');
      if (currency != null &&
          !{'GBP', '£'}.contains(cell(currency).toUpperCase())) {
        throw const FormatException('Import a single GBP account at a time.');
      }
      if (account != null) {
        final key =
            cell(account).replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
        if (key.isEmpty || (identity != null && identity != key)) {
          throw const FormatException(
              'Choose a file for one account with a consistent account column.');
        }
        identity = key;
      }
      final day = _date(cell(fields.date));
      if (day == null || day.year < 1900 || day.year > 9998) throw error;
      int money(int? col, {bool blank = false}) {
        final raw = cell(col);
        if (blank && raw.isEmpty) return 0;
        final result = parsePence(raw);
        if (result == null) throw error;
        return result;
      }

      final int pence;
      if (fields.amount != null) {
        pence = money(fields.amount);
      } else {
        final debit = money(fields.debit, blank: true),
            credit = money(fields.credit, blank: true);
        if (credit < 0 || (debit == 0) == (credit == 0)) throw error;
        pence = credit - debit.abs();
      }
      final type = cell(fields.type).toUpperCase().replaceAll('_', ' ');
      final label = cell(fields.category).replaceAll('_', ' ');
      final name = cell(fields.merchant);
      const internal = {
        'INTERNAL TRANSFER',
        'SPACE TRANSFER',
        'SAVINGS SPACE TRANSFER'
      };
      entries.add(StatementEntry(
          day,
          name.isEmpty ? 'Unknown' : name,
          label.isEmpty ? 'Uncategorised' : label,
          pence,
          format == StatementFormat.starling &&
              (internal.contains(type) ||
                  internal.contains(label.toUpperCase())),
          refund: pence > 0 &&
              (type.contains('REFUND') || label.toUpperCase() == 'REFUND')));
    }
    entries.sort((a, b) => b.day.compareTo(a.day));
    return BankStatement(bank, '$bank CSV', List.unmodifiable(entries),
        accountKey:
            identity == null ? null : statementAccountKey(bank, identity),
        suffix: identity != null && identity.length > 4
            ? identity.substring(identity.length - 4)
            : null);
  }
}
