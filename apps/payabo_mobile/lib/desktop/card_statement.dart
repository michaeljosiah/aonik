import 'statement.dart';
import 'workspace.dart';

BankStatement cardStatement(Workspace w, String id, BankStatement csv,
    {required bool reverse,
    required DateTime start,
    required DateTime end,
    required int opening,
    required int closing,
    required Set<int> payments}) {
  if (w.profile(id).type != AccountType.card ||
      csv.bank != 'Bank' ||
      csv.rows.isEmpty ||
      end.isBefore(start) ||
      end.difference(start).inDays > 62 ||
      payments.any((i) => i < 0 || i >= csv.rows.length)) {
    throw const FormatException(
        'Use a mapped card CSV and a valid statement period.');
  }
  final rows = <StatementEntry>[];
  var owed = opening;
  for (final (i, e) in csv.rows.indexed) {
    final amount = reverse ? -e.pence : e.pence;
    final payment = payments.contains(i);
    if (e.day.isBefore(start) ||
        e.day.isAfter(end) ||
        amount == 0 ||
        payment && amount < 0) {
      throw const FormatException(
          'Check the statement dates, purchase signs and payment credits.');
    }
    owed -= amount;
    rows.add(StatementEntry(
        e.day,
        e.merchant,
        payment
            ? 'Card repayment'
            : amount > 0
                ? 'Card refund'
                : e.category,
        amount,
        payment,
        refund: amount > 0 && !payment));
  }
  if (owed != closing) {
    throw const FormatException(
        'Opening debt plus charges less credits must equal closing debt. Check the signs and totals.');
  }
  final key = statementAccountKey('Card', id);
  final prior = w.batches.where((b) => b['account'] == id);
  if (csv.accountKey != null &&
      prior.any((b) =>
          b['cardIdentity'] != null && b['cardIdentity'] != csv.accountKey)) {
    throw const FormatException(
        'The account column differs from the previous card statement.');
  }
  return BankStatement('Card', 'Card CSV', rows,
      accountKey: key,
      period: StatementPeriod(start, end, -opening, -closing),
      note:
          '${payments.length} payment credits. Other credits are refunds. Negative balances represent debt.');
}

void saveCardStatement(Workspace w, String id, BankStatement card,
    {String? identity}) {
  if (card.source != 'Card CSV' ||
      w.profile(id).type != AccountType.card ||
      card.accountKey != statementAccountKey('Card', id)) {
    throw const FormatException();
  }
  final review = w.preview(id, card.rows);
  if (review.repeat || review.overlap.isNotEmpty) {
    throw const FormatException(
        'Duplicate or overlapping card transactions. Check existing payments first.');
  }
  w.applyStatement(review, card);
  if (identity != null) w.batches.last['cardIdentity'] = identity;
  w.recordValue(id, card.period!.end, -card.period!.closing,
      source: 'Card statement');
}
