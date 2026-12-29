import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'statement.dart';

part 'barclays_pdf.dart';

const _invalid = FormatException(
    'Unable to read this PDF safely. Use an unlocked statement with selectable text or a bank CSV.');
const _layout = FormatException(
    'The PDF table could not be verified. Use a GBP statement with dates, descriptions and clear payment columns or export a CSV.');
const _limit = 20 * 1024 * 1024;

/// Start only the packaged reader. Send document bytes over a pipe, never
/// a statement filename or a password. No temporary text files are needed.
Future<BankStatement> readStatementPdf(File file, {String? reader}) async =>
    parsePdfPages(await readPdfWords(file, reader: reader));

Future<List<dynamic>> readPdfWords(File file, {String? reader}) async {
  if (await file.length() > _limit) {
    throw const FormatException('Choose a PDF of 20 MiB or less.');
  }
  final bytes = await file.readAsBytes();
  if (bytes.length > _limit ||
      bytes.length < 5 ||
      ascii.decode(bytes.sublist(0, 5), allowInvalid: true) != '%PDF-') {
    throw _invalid;
  }
  final exe = reader ??
      path.join(File(Platform.resolvedExecutable).parent.path, 'PayaboPdf.exe');
  if (!File(exe).existsSync()) {
    throw const FormatException(
        'The Payabo PDF reader is missing. Reinstall the desktop package or import CSV.');
  }
  Process? child;
  late List<dynamic> pages;
  try {
    final p = child = await Process.start(exe, const [], runInShell: false);
    Future<String> run() async {
      final output = p.stdout.transform(utf8.decoder).join();
      final errors = p.stderr.drain<void>();
      p.stdin.add(bytes);
      await p.stdin.close();
      final text = await output;
      await errors;
      if (await p.exitCode != 0) throw _invalid;
      return text;
    }

    pages = jsonDecode(await run().timeout(const Duration(seconds: 35)))
        as List<dynamic>;
  } catch (_) {
    throw _invalid;
  } finally {
    child?.kill();
  }
  return pages;
}

class _Word {
  _Word(List<dynamic> raw)
      : left = (raw[0] as num).toDouble(),
        right = (raw[1] as num).toDouble(),
        y = (raw[2] as num).toDouble(),
        text = (raw[3] as String).trim();
  final double left, right, y;
  final String text;
  double get x => (left + right) / 2;
  String get key => text.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
}

typedef _Line = List<_Word>;

List<_Line> _lines(List<dynamic> page) {
  final words = page
      .cast<List<dynamic>>()
      .map(_Word.new)
      .where((w) => w.text.isNotEmpty)
      .toList()
    ..sort((a, b) => a.y.compareTo(b.y));
  final lines = <_Line>[];
  for (final word in words) {
    if (lines.isEmpty || word.y - lines.last.first.y > 2.7) lines.add([]);
    lines.last.add(word);
  }
  for (final line in lines) {
    line.sort((a, b) => a.left.compareTo(b.left));
  }
  return lines;
}

String _text(Iterable<_Word> line) => line.map((w) => w.text).join(' ').trim();

class _Columns {
  _Columns(this.start, this.amounts);
  final double start;
  final Map<String, double> amounts;
  static _Columns? detect(_Line line) {
    if (line.length < 3 || line.first.key != 'date') return null;
    final names = <String, double>{};
    double? description;
    for (var i = 1; i < line.length; i++) {
      final word = line[i];
      var key = word.key;
      var center = word.x;
      if ({'money', 'paid', 'payments', 'payment', 'amount'}.contains(key) &&
          i + 1 < line.length &&
          {'in', 'out'}.contains(line[i + 1].key)) {
        key = line[++i].key;
        center = (word.left + line[i].right) / 2;
      }
      if ({
        'description',
        'details',
        'transaction',
        'transactions',
        'payee',
        'merchant',
        'narrative',
        'particulars'
      }.contains(key)) {
        description ??= word.left;
      }
      final field = switch (key) {
        'out' ||
        'moneyout' ||
        'debit' ||
        'debits' ||
        'withdrawal' ||
        'withdrawals' ||
        'paidout' =>
          'out',
        'in' ||
        'moneyin' ||
        'credit' ||
        'credits' ||
        'deposit' ||
        'deposits' ||
        'paidin' =>
          'in',
        'amount' || 'amountgbp' => 'amount',
        'balance' => 'balance',
        _ => null
      };
      if (field != null) {
        if (names.containsKey(field)) throw _layout;
        names[field] = center;
      }
    }
    if (description == null ||
        !(names.containsKey('amount') ||
            (names.containsKey('out') && names.containsKey('in')))) {
      return null;
    }
    if (names.containsKey('amount') &&
        (names.containsKey('in') || names.containsKey('out'))) {
      throw _layout;
    }
    if (names.values.any((x) => x <= description!)) throw _layout;
    return _Columns(description - 5, names);
  }

  String field(double x) {
    final keys = amounts.keys.toList()
      ..sort(
          (a, b) => (x - amounts[a]!).abs().compareTo((x - amounts[b]!).abs()));
    final distance = (x - amounts[keys.first]!).abs();
    if (distance > 47 ||
        (keys.length > 1 && (x - amounts[keys[1]]!).abs() - distance < 5)) {
      throw _layout;
    }
    return keys.first;
  }
}

final _numeric = RegExp(r'^[-+−]?£?-?(?:\d+|\d{1,3}(?:,\d{3})+)\.\d{2}$');
final _datePrefix = RegExp(
    r'^(\d{1,2}[/.-]\d{1,2}[/.-]\d{4}|\d{4}-\d{2}-\d{2}|\d{1,2} [A-Za-z]{3,9}(?: \d{4})?)(?= |$)');
DateTime _day(String value, int? inferredYear) {
  final parts = value.toLowerCase().split(RegExp(r'[/ .-]'));
  const months = [
    'jan',
    'feb',
    'mar',
    'apr',
    'may',
    'jun',
    'jul',
    'aug',
    'sep',
    'oct',
    'nov',
    'dec'
  ];
  final iso = parts.first.length == 4;
  final year = iso
      ? int.tryParse(parts.first)
      : parts.length == 3
          ? int.tryParse(parts.last)
          : inferredYear;
  final day = int.tryParse(iso ? parts.last : parts.first);
  final month =
      int.tryParse(parts[1]) ?? months.indexOf(parts[1].substring(0, 3)) + 1;
  if (year == null || year < 1900 || day == null || month < 1 || month > 12) {
    throw _layout;
  }
  final result = DateTime.utc(year, month, day);
  if (result.month != month || result.day != day) throw _layout;
  return result;
}

BankStatement parsePdfPages(List<dynamic> pages) {
  if (pages.isEmpty || pages.length > 100) throw _invalid;
  final entries = <StatementEntry>[];
  final tables = pages.cast<List<dynamic>>().map(_lines).toList();
  final barclays = _BarclaysHeader.detect(tables.first);
  final text = (barclays == null ? tables.expand((p) => p) : tables.first)
      .map(_text)
      .join('\n');
  if (text.isEmpty || tables.any((page) => page.isEmpty)) throw _invalid;
  if (RegExp(r'[€$]|\b(USD|EUR|AUD|CAD|JPY|CHF|NGN|INR)\b',
              caseSensitive: false)
          .hasMatch(text) ||
      !RegExp(r'£|\bGBP\b', caseSensitive: false).hasMatch(text)) {
    throw _layout;
  }
  final years = RegExp(r'\b(?:19|20)\d\d\b')
      .allMatches(text)
      .map((m) => int.parse(m[0]!))
      .toSet();
  final inferredYear = years.length == 1 ? years.single : null;
  final bank = barclays != null ||
          RegExp(r'\bBarclays\b', caseSensitive: false)
              .hasMatch(_text(tables.first.take(5).expand((e) => e)))
      ? 'Barclays'
      : 'Bank';
  int? balance;
  var started = false, finished = false;
  int delta = 0, checks = 0;
  DateTime? last;
  for (final page in tables) {
    if (barclays != null && finished) {
      // Barclays puts notices of future charges after the end balance.
      if (page.any((l) =>
          _Columns.detect(l) != null ||
          _text(l).startsWith('Statement date '))) {
        throw _layout;
      }
      continue;
    }
    _Columns? cols;
    var found = false;
    var pendingPaypal = false;
    for (final original in page) {
      final line = barclays == null
          ? original
          : original.where((w) => w.left < barclays.right).toList();
      if (line.isEmpty) continue;
      final raw = _text(line);
      final header = _Columns.detect(line);
      if (header != null) {
        cols = header;
        found = true;
        continue;
      }
      if (cols == null) {
        if (_datePrefix.hasMatch(raw) &&
            line.any((word) => _numeric.hasMatch(word.text))) {
          throw _layout;
        }
        continue;
      }
      final date = _datePrefix.firstMatch(raw)?[0];
      final label = raw.toLowerCase();
      if (barclays != null && label == 'continued') {
        // The legal footer contains company numbers in the money columns.
        // Keep the running balance and require a fresh table header.
        cols = null;
        continue;
      }
      final opening = RegExp(
              r'\b(opening balance|start balance|balance brought forward|balance b/f)\b')
          .hasMatch(label);
      final closing = RegExp(
              r'\b(closing balance|end balance|balance carried forward|balance c/f)\b')
          .hasMatch(label);
      if (RegExp(
              r'^(total[s]? |subtotal |page \d+|continued |your transactions)')
          .hasMatch(label)) {
        continue;
      }
      final left = cols.amounts.values.reduce((a, b) => a < b ? a : b) - 47;
      final values = <String, int>{};
      final description = <String>[];
      var dateWords = 0;
      if (date != null) {
        while (dateWords < line.length &&
            _text(line.take(dateWords)).length < date.length) {
          dateWords++;
        }
        if (_text(line.take(dateWords)) != date) throw _layout;
      }
      for (var i = dateWords; i < line.length; i++) {
        final word = line[i];
        if (word.x >= left && _numeric.hasMatch(word.text)) {
          final field = cols.field(word.x);
          final amount = parsePence(
              word.text.replaceFirst('−', '-').replaceFirst('£-', '-£'));
          if (amount == null || values.containsKey(field)) throw _layout;
          values[field] = amount;
        } else if (word.x >= left &&
            const {'-', '−', '+', 'CR', 'DR', '(', ')'}
                .contains(word.text.toUpperCase())) {
          throw _layout;
        } else if (word.text != '£') {
          if (word.left >= left &&
              RegExp(r'[\d£]').hasMatch(word.text) &&
              !opening &&
              !closing) {
            throw _layout;
          }
          description.add(word.text);
        }
      }
      if (opening || closing) {
        if (values.length != 1 || !values.containsKey('balance')) throw _layout;
        if (barclays != null && label.contains('start balance')) {
          if (started ||
              entries.isNotEmpty ||
              date == null ||
              barclays.day(date) != barclays.period.start ||
              values['balance'] != barclays.period.opening) {
            throw _layout;
          }
          started = true;
        }
        if (barclays != null && label.contains('end balance')) {
          if (!started ||
              finished ||
              date == null ||
              barclays.day(date) != barclays.period.end ||
              values['balance'] != barclays.period.closing) {
            throw _layout;
          }
          finished = true;
        }
        if (balance != null && balance + delta != values['balance']) {
          throw _layout;
        }
        if (balance != null) checks++;
        balance = values['balance'];
        delta = 0;
        if (closing) cols = null;
        continue;
      }
      if (values.isEmpty) {
        if (pendingPaypal &&
            raw.startsWith('*') &&
            line.first.left >= cols.start) {
          final merchant =
              raw.split(RegExp(r'\s+On \d{1,2} [A-Za-z]{3}\b')).first;
          final originalEntry = entries.last;
          entries.last = StatementEntry(
              originalEntry.day,
              '${originalEntry.merchant} $merchant',
              originalEntry.category,
              originalEntry.pence,
              false);
        }
        pendingPaypal = false;
        if (date != null ||
            (line.first.left < cols.start && RegExp(r'^\d').hasMatch(raw))) {
          throw _layout;
        }
        continue;
      }
      if (barclays != null && (!started || finished)) throw _layout;
      if (date != null) {
        last = barclays?.day(date) ?? _day(date, inferredYear);
      } else if (last == null || line.first.left < cols.start) {
        throw _layout;
      }
      final payments = values.entries
          .where((e) => e.key != 'balance' && e.value != 0)
          .toList();
      if (payments.length != 1 || description.isEmpty) throw _layout;
      final payment = payments.single;
      if (payment.key == 'in' && payment.value < 0) throw _layout;
      final pence = payment.key == 'out' ? -payment.value.abs() : payment.value;
      delta += pence;
      if (values.containsKey('balance')) {
        if (balance != null && balance + delta != values['balance']) {
          throw const FormatException(
              'The running balances do not reconcile. Check the original statement or use CSV.');
        }
        if (balance != null) checks++;
        balance = values['balance'];
        delta = 0;
      }
      entries.add(StatementEntry(
          last, description.join(' '), 'Uncategorised', pence, false));
      pendingPaypal = barclays != null &&
          entries.last.merchant.toLowerCase() == 'card payment to paypal';
    }
    if (!found &&
        page.any((line) => line.any((w) => _numeric.hasMatch(w.text)))) {
      throw _layout;
    }
  }
  if (entries.isEmpty || entries.length > 25000) throw _layout;
  if (barclays != null) {
    final totals = Spending(entries);
    if (!finished ||
        totals.incoming != barclays.moneyIn ||
        totals.outgoing != barclays.moneyOut) {
      throw const FormatException(
          'Barclays statement totals did not reconcile. No transactions saved.');
    }
  }
  entries.sort((a, b) => b.day.compareTo(a.day));
  return BankStatement(bank, '$bank PDF', entries,
      accountKey: barclays?.accountKey,
      suffix: barclays?.suffix,
      period: barclays?.period,
      note: '${pages.length} pages · $checks balance checks.');
}
