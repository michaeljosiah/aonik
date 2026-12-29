part of 'workspace.dart';

/// The bank entry remains intact. A split is only applied to the analysis view.
class ExpenseSplit {
  const ExpenseSplit(this.entry, this.amount, this.on, this.payee,
      {this.parts = const {}});
  final String entry, payee;
  final int amount;
  final DateTime on;
  final Map<String, int> parts;
  int get spending => parts.values.fold(0, (a, b) => a + b);

  static Map<String, int> readParts(Json j) {
    if (!j.containsKey('parts')) return const {};
    final raw = j['parts'];
    if (raw is! Json || raw.isEmpty || raw.values.any((v) => v is! int)) {
      throw const FormatException('Invalid split lines.');
    }
    return Map.unmodifiable(raw.cast<String, int>());
  }

  static DateTime readDay(Json j) {
    final day = isoDay(j['day']);
    if (!j.containsKey('postedAt')) return day;
    final time = DateTime.parse(j['postedAt'] as String);
    if (calendarDay(time) != day) {
      throw const FormatException('Invalid payment date.');
    }
    return time;
  }

  factory ExpenseSplit.read(Json j) => ExpenseSplit(j['entry'] as String,
      j['amount'] as int, readDay(j), j['payee'] as String,
      parts: readParts(j));
  Json toJson() => {
        'entry': entry,
        'amount': amount,
        'day': dateKey(on),
        if (parts.isNotEmpty && on != calendarDay(on))
          'postedAt': on.toIso8601String(),
        'payee': payee,
        if (parts.isNotEmpty) 'parts': parts
      };

  bool current(Workspace w) {
    final p = w.postings[entry];
    return p != null &&
        p.active &&
        p.original.day == on &&
        p.original.merchant == payee &&
        p.original.pence == -amount;
  }

  String get splitReason => 'Reviewed split';
  StatementEntry analyse(Posting p) => StatementEntry(on, payee,
      parts.length == 1 ? parts.keys.single : 'Split payment', -spending, false,
      id: entry,
      bankAmount: p.original.pence,
      parts: parts,
      reason: splitReason);
}

class Repayment extends ExpenseSplit {
  const Repayment(
      this.account, super.entry, super.amount, super.on, super.payee,
      {super.parts,
      this.automatic = false,
      this.credit,
      this.interest = 0,
      this.fees = 0,
      this.estimated = false});
  final String account;
  final bool automatic;
  @override
  String get splitReason =>
      automatic ? 'Automatic mobile split' : super.splitReason;
  final int interest, fees;
  final bool estimated;
  final String? credit;
  int get principal => amount - interest - fees - spending;
  @override
  Json toJson() => {
        ...super.toJson(),
        if (automatic) 'automatic': true,
        if (parts.isNotEmpty) 'principal': principal,
        'account': account,
        'credit': credit,
        'interest': interest,
        'fees': fees,
        'estimated': estimated
      };
  factory Repayment.read(Json j) => Repayment(
      j['account'] as String,
      j['entry'] as String,
      j['amount'] as int,
      ExpenseSplit.readDay(j),
      j['payee'] as String,
      parts: ExpenseSplit.readParts(j),
      automatic: j['automatic'] == true,
      credit: j['credit'] as String?,
      interest: j['interest'] as int,
      fees: j['fees'] as int,
      estimated: j['estimated'] as bool);

  @override
  bool current(Workspace w) {
    final p = w.postings[entry];
    final rec = w.profile(account).type == AccountType.receivable;
    if (p == null ||
        !p.active ||
        p.original.day != on ||
        p.original.merchant != payee ||
        p.original.pence != (rec ? amount : -amount)) {
      return false;
    }
    if (credit == null) return true;
    final c = w.postings[credit];
    return c != null &&
        c.active &&
        c.account == account &&
        c.original.pence == amount &&
        c.original.transfer &&
        c.original.day.difference(on).inDays.abs() <= 2;
  }

  @override
  StatementEntry analyse(Posting p) {
    if (parts.isNotEmpty) return super.analyse(p);
    final costs = interest + fees;
    return StatementEntry(
        on,
        payee,
        costs == 0 ? 'Principal repayment' : 'Interest & fees',
        costs == 0 ? p.original.pence : -costs,
        costs == 0,
        id: entry,
        bankAmount: p.original.pence,
        reason:
            'Repayment · bank amount ${p.original.pence}p · principal ${principal}p · interest ${interest}p · fees ${fees}p${estimated ? " · estimated" : ""}');
  }
}

extension RepaymentBook on Workspace {
  void validateParts(Map<String, int> parts, int amount, int principal) {
    if (parts.length < (principal > 0 ? 1 : 2) ||
        parts.length > 12 ||
        principal < 0 ||
        principal > 999999999999 ||
        amount <= 0 ||
        parts.keys.map(normalise).toSet().length != parts.length) {
      throw const FormatException(
          'Use distinct expense categories and at least two allocations.');
    }
    var remaining = amount - principal;
    for (final e in parts.entries) {
      if (e.value <= 0 ||
          e.value > remaining ||
          e.value > 999999999999 ||
          !expenseCategory(e.key)) {
        throw const FormatException(
            'Choose spending categories and positive amounts within the debit.');
      }
      remaining -= e.value;
    }
    if (remaining != 0) {
      throw const FormatException(
          'Allocations must match the bank debit exactly.');
    }
  }

  bool expenseCategory(String label) =>
      categoryNamed(label) == label &&
      !isPlaceholderCategory(label) &&
      !const {
        'income',
        'transfer in',
        'transfer out',
        'loan payments',
        'savings',
        'investments',
        'investment withdrawal',
        'remortgage',
        'loan proceeds',
        'financing',
        'credit card repayment',
        'debt repayment'
      }.contains(normalise(categoryRoot(label)));

  bool canSplit(Posting p) {
    if (!p.active || !profile(p.account).type.cash || allocated(p.id)) {
      return false;
    }
    final e = view(p);
    return e.pence < 0 && !e.held && !e.transfer && !e.refund;
  }

  ExpenseSplit splitPayment(String entry, Map<String, int> parts,
      {String? target, int principal = 0}) {
    final p = postings[entry];
    if (p == null ||
        !canSplit(p) ||
        (target == null ? principal != 0 : principal <= 0)) {
      throw const FormatException(
          'Choose an unlinked cash debit and check the loan amount.');
    }
    final e = p.original;
    validateParts(parts, -e.pence, principal);
    if (target != null) {
      return reconcile(target, entry, parts: parts, principal: principal);
    }
    return purchases[entry] = ExpenseSplit(entry, -e.pence, e.day, e.merchant,
        parts: Map.unmodifiable(parts));
  }

  Iterable<StatementEntry> paymentCandidates(String id,
      {Set<String>? scope}) sync* {
    final profileData = profile(id);
    final rec = profileData.type == AccountType.receivable;
    if (!rec && !profileData.type.debt) return;
    for (final e in entries(profileData.funding)) {
      final bank = postings[e.id]!.account;
      if (!(scope?.contains(bank) ?? true) ||
          !profile(bank).type.cash ||
          e.held ||
          e.refund ||
          e.transfer ||
          e.pence == 0 ||
          (e.pence > 0) != rec ||
          allocated(e.id)) {
        continue;
      }
      yield e;
    }
  }

  List<Posting> cardMatches(String id, StatementEntry e) {
    if (profile(id).type != AccountType.card) return [];
    final used = repayments.values
        .where((r) => r.entry != e.id)
        .map((r) => r.credit)
        .toSet();
    return postings.values
        .where((p) =>
            p.active &&
            p.account == id &&
            p.original.transfer &&
            p.original.pence == -e.pence &&
            p.original.day.difference(e.day).inDays.abs() <= 2 &&
            !used.contains(p.id))
        .toList();
  }

  Repayment reconcile(String id, String entry,
      {String? credit,
      bool automatic = false,
      Map<String, int> parts = const {},
      int? principal,
      int interest = 0,
      int fees = 0,
      bool estimated = false}) {
    final t = profile(id).type;
    final bank = postings[entry]?.account;
    final old = repayments[entry];
    if (bank == null ||
        purchases.containsKey(entry) ||
        !accounts.containsKey(id) ||
        (!t.debt && t != AccountType.receivable) ||
        !profile(bank).type.cash ||
        (profile(id).funding != null && profile(id).funding != bank) ||
        (old != null &&
            !(old.account == id &&
                old.current(this) &&
                old.credit == null &&
                credit != null))) {
      throw const FormatException(
          'Check payment ownership and previous links.');
    }
    final p = postings[entry]!;
    final e = old == null ? view(p) : p.original;
    final card = t == AccountType.card;
    final rec = t == AccountType.receivable;
    if (parts.isNotEmpty || principal != null || automatic) {
      if (card ||
          rec ||
          principal == null ||
          principal <= 0 ||
          estimated ||
          interest != 0 ||
          fees != 0 ||
          parts.isEmpty) {
        throw const FormatException('Check loan principal and spending lines.');
      }
      validateParts(parts, -e.pence, principal);
    }
    if (!p.active ||
        e.held ||
        e.transfer ||
        e.refund ||
        (e.pence > 0) != rec ||
        e.pence == 0 ||
        interest < 0 ||
        fees < 0 ||
        interest + fees > e.pence.abs() ||
        ((card || rec) && (interest + fees != 0 || estimated)) ||
        (credit != null && !cardMatches(id, e).any((c) => c.id == credit)) ||
        (card && credit == null && cardMatches(id, e).isNotEmpty)) {
      throw const FormatException(
          'Select a unique eligible payment and check the split or matching credit.');
    }
    final r = Repayment(id, entry, e.pence.abs(), e.day, e.merchant,
        automatic: automatic,
        parts: Map.unmodifiable(parts),
        credit: credit,
        interest: interest,
        fees: fees,
        estimated: estimated);
    repayments[entry] = r;
    return r;
  }

  void undoRepayment(String entry) {
    repayments.remove(entry);
  }
}
