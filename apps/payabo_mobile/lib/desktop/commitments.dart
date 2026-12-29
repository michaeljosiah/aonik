part of 'workspace.dart';

/// User-declared obligation. Recorded transactions remain unchanged.
class BillCommitment {
  BillCommitment({
    required this.id,
    required this.name,
    required this.account,
    required this.merchant,
    required this.category,
    required this.scope,
    required this.method,
    required this.frequency,
    required this.firstDue,
    required this.minAmount,
    required this.maxAmount,
    required this.businessDay,
    required this.priority,
    required this.leadDays,
    required this.graceDays,
    this.earlyDays = 3,
    this.lateDays = 7,
    this.retiredOn,
  }) {
    final strings = [id, name, account, merchant, category];
    if (strings.any((s) =>
            s.trim().isEmpty ||
            s.length > 160 ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(s)) ||
        !{'personal', 'household', 'held'}.contains(scope) ||
        !{'manual', 'directDebit', 'standingOrder'}.contains(method) ||
        !{'once', 'weekly', 'monthly', 'quarterly', 'annual'}
            .contains(frequency) ||
        !{'exact', 'nextWorkingDay', 'previousWorkingDay'}
            .contains(businessDay) ||
        (method == 'manual' && businessDay != 'exact') ||
        minAmount < 1 ||
        maxAmount < minAmount ||
        maxAmount > 999999999999 ||
        priority < 1 ||
        priority > 5 ||
        leadDays < 0 ||
        leadDays > 30 ||
        graceDays < 0 ||
        graceDays > 14 ||
        earlyDays < 0 ||
        earlyDays > 14 ||
        lateDays < graceDays ||
        lateDays > 14 ||
        calendarDay(firstDue) != firstDue ||
        (retiredOn != null &&
            (calendarDay(retiredOn!) != retiredOn ||
                retiredOn!.isBefore(firstDue)))) {
      throw const FormatException('Check commitment details and due date.');
    }
  }
  final String id,
      name,
      account,
      merchant,
      category,
      scope,
      method,
      frequency,
      businessDay;
  final DateTime firstDue;
  final DateTime? retiredOn;
  final int minAmount,
      maxAmount,
      priority,
      leadDays,
      graceDays,
      earlyDays,
      lateDays;
  Json toJson() => {
        'id': id,
        'name': name,
        'account': account,
        'merchant': merchant,
        'category': category,
        'scope': scope,
        'method': method,
        'frequency': frequency,
        'firstDue': dateKey(firstDue),
        'minAmount': minAmount,
        'maxAmount': maxAmount,
        'businessDay': businessDay,
        'priority': priority,
        'leadDays': leadDays,
        'graceDays': graceDays,
        'earlyDays': earlyDays,
        'lateDays': lateDays,
        if (retiredOn != null) 'retiredOn': dateKey(retiredOn!),
      };
  factory BillCommitment.read(Json j) => BillCommitment(
        id: j['id'] as String,
        name: j['name'] as String,
        account: j['account'] as String,
        merchant: j['merchant'] as String,
        category: j['category'] as String,
        scope: j['scope'] as String,
        method: j['method'] as String,
        frequency: j['frequency'] as String,
        firstDue: isoDay(j['firstDue']),
        minAmount: j['minAmount'] as int,
        maxAmount: j['maxAmount'] as int,
        businessDay: j['businessDay'] as String,
        priority: j['priority'] as int,
        leadDays: j['leadDays'] as int,
        graceDays: j['graceDays'] as int,
        earlyDays: j['earlyDays'] as int,
        lateDays: j['lateDays'] as int,
        retiredOn: j['retiredOn'] == null ? null : isoDay(j['retiredOn']),
      );
  DateTime nominal(int index) {
    if (frequency == 'weekly') return firstDue.add(Duration(days: index * 7));
    final stride =
        switch (frequency) { 'quarterly' => 3, 'annual' => 12, _ => 1 };
    final month = firstDue.month + index * stride;
    final last = DateTime.utc(firstDue.year, month + 1, 0).day;
    return DateTime.utc(firstDue.year, month, min(firstDue.day, last));
  }

  Iterable<DateTime> nominalDates(DateTime first, DateTime last) sync* {
    final months =
        (first.year - firstDue.year) * 12 + first.month - firstDue.month;
    final stride =
        switch (frequency) { 'quarterly' => 3, 'annual' => 12, _ => 1 };
    final offset = frequency == 'once'
        ? 0
        : frequency == 'weekly'
            ? max(0, first.difference(firstDue).inDays ~/ 7 - 1)
            : max(0, months ~/ stride - 1);
    for (var i = offset;; i++) {
      final d = nominal(i);
      if (d.isAfter(last) || (retiredOn != null && !d.isBefore(retiredOn!))) {
        break;
      }
      if (!d.isBefore(first)) yield d;
      if (frequency == 'once') break;
    }
  }

  String occurrenceId(DateTime nominal) => '$id/${dateKey(nominal)}';
  DateTime due(DateTime nominal) {
    if (businessDay == 'exact') return nominal;
    final delta = businessDay == 'nextWorkingDay' ? 1 : -1;
    var d = nominal;
    while (!englandWalesWorkingDay(d)) {
      d = d.add(Duration(days: delta));
    }
    return d;
  }
}

/// Standard England/Wales bank holidays (not bespoke future announcements).
bool englandWalesWorkingDay(DateTime d) {
  if (d.weekday >= DateTime.saturday) return false;
  final y = d.year;
  DateTime day(int m, int day) => DateTime.utc(y, m, day);
  DateTime mondayAfter(DateTime date) =>
      date.add(Duration(days: (8 - date.weekday) % 7));
  DateTime lastMonday(int month) {
    final end = DateTime.utc(y, month + 1, 0);
    return end.subtract(Duration(days: end.weekday - 1));
  }

  final a = y % 19,
      b = y ~/ 100,
      c = y % 100,
      h = (19 * a + b - b ~/ 4 - (b - (b + 8) ~/ 25 + 1) ~/ 3 + 15) % 30;
  final l = (32 + 2 * (b % 4) + 2 * (c ~/ 4) - h - c % 4) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final e = h + l - 7 * m + 114;
  final easter = day(e ~/ 31, e % 31 + 1);
  final newYear = day(1, 1), christmas = day(12, 25), boxing = day(12, 26);
  final holidays = <DateTime>{
    newYear,
    mondayAfter(newYear),
    easter.subtract(const Duration(days: 2)),
    easter.add(const Duration(days: 1)),
    mondayAfter(day(5, 1)),
    lastMonday(5),
    lastMonday(8),
    christmas,
    boxing,
  };
  // Do not treat the Monday after a weekday New Year as a holiday.
  if (newYear.weekday < DateTime.saturday &&
      newYear.weekday != DateTime.monday) {
    holidays.remove(mondayAfter(newYear));
  }
  // Move Christmas and Boxing Day weekend holidays, without collisions.
  for (final h
      in [christmas, boxing].where((h) => h.weekday >= DateTime.saturday)) {
    var substitute = h.add(const Duration(days: 1));
    while (substitute.weekday >= DateTime.saturday ||
        holidays.contains(substitute)) {
      substitute = substitute.add(const Duration(days: 1));
    }
    holidays.add(substitute);
  }
  if (y == 2022) {
    holidays.remove(lastMonday(5));
    holidays.addAll([day(6, 2), day(6, 3), day(9, 19)]);
  }
  if (y == 2023) holidays.add(day(5, 8));
  if (y == 2020) {
    holidays.remove(mondayAfter(day(5, 1)));
    holidays.add(day(5, 8));
  }
  return !holidays.contains(calendarDay(d));
}

class CommitmentOccurrence {
  CommitmentOccurrence(this.commitment, this.nominal)
      : due = commitment.due(nominal);
  final BillCommitment commitment;
  final DateTime nominal, due;
  String get id => commitment.occurrenceId(nominal);
  final matches = <Posting>[];
  bool pending = false, ambiguous = false;
  Json? confirmation;
  String? lastSync;
  bool coverage = false;
  int get paid => confirmation != null
      ? confirmation!['amount'] as int
      : matches.fold(0, (n, p) => n - p.original.postedPence);
  String alertKey(DateTime today) => '$id/${status(today)}';
  String status(DateTime today) {
    if (confirmation != null && paid >= commitment.minAmount) {
      return 'confirmed';
    }
    if (paid >= commitment.minAmount) return 'paid';
    if (paid > 0) return 'partial';
    if (pending) return 'pending';
    if (ambiguous) return 'unverified';
    if (today.isBefore(due)) return 'upcoming';
    if (!today.isAfter(due.add(Duration(days: commitment.graceDays)))) {
      return 'due';
    }
    return coverage ? 'overdue' : 'unverified';
  }

  Json report(DateTime today) => {
        'occurrenceId': id,
        'commitmentId': commitment.id,
        'name': commitment.name,
        'accountId': commitment.account,
        'scope': commitment.scope,
        'nominalDue': dateKey(nominal),
        'due': dateKey(due),
        'minimum': commitment.minAmount,
        'maximum': commitment.maxAmount,
        'paidAmount': paid,
        'status': status(today),
        'lastSync': lastSync,
        'coverage': coverage,
        'ambiguous': ambiguous,
        'pending': pending,
        'evidence': [
          for (final p in matches)
            {
              'transactionId': p.id,
              'day': dateKey(p.original.day),
              'merchant': p.original.merchant,
              'amount': -p.original.postedPence,
            },
        ],
        if (confirmation != null) 'ownerConfirmation': confirmation,
      };
}

extension CommitmentLedger on Workspace {
  bool commitmentNeedsAttention(CommitmentOccurrence o, DateTime today) {
    final state = o.status(today);
    return !commitmentAlertAcknowledgements.contains(o.alertKey(today)) &&
        (state == 'overdue' ||
            state == 'due' ||
            (state == 'unverified' && !today.isBefore(o.due)) ||
            (state == 'partial' && !today.isBefore(o.due)) ||
            (state == 'upcoming' &&
                o.commitment.method == 'manual' &&
                !today.isBefore(
                    o.due.subtract(Duration(days: o.commitment.leadDays)))));
  }

  void addBillCommitment(BillCommitment item) {
    if (!accounts.containsKey(item.account) ||
        billCommitments.containsKey(item.id) ||
        billCommitments.values.any((c) =>
            c.retiredOn == null &&
            c.account == item.account &&
            normalise(c.name) == normalise(item.name))) {
      throw const FormatException(
          'Choose a shared account and unique commitment name.');
    }
    billCommitments[item.id] = item;
  }

  void retireBillCommitment(String id, DateTime effective) {
    final item = billCommitments[id];
    if (item == null ||
        item.retiredOn != null ||
        effective.isBefore(item.firstDue)) {
      throw const FormatException(
          'Choose an active commitment and effective date.');
    }
    billCommitments[id] = BillCommitment.read(
        {...item.toJson(), 'retiredOn': dateKey(effective)});
  }

  void confirmCommitment(String occurrenceId, int amount, DateTime paidOn,
      String note, DateTime today) {
    final parts = occurrenceId.split('/');
    if (parts.length != 2) throw const FormatException('Choose an occurrence.');
    final c = billCommitments[parts.first];
    final nominal = isoDay(parts.last);
    if (c == null ||
        amount < 1 ||
        amount > 999999999999 ||
        paidOn.isAfter(today) ||
        !c.nominalDates(nominal, nominal).contains(nominal) ||
        note.trim().isEmpty ||
        note.length > 160 ||
        commitmentConfirmations.containsKey(occurrenceId)) {
      throw const FormatException(
          'Check the occurrence and external payment evidence.');
    }
    commitmentConfirmations[occurrenceId] = {
      'amount': amount,
      'paidOn': dateKey(paidOn),
      'note': note.trim(),
      'recorded': stamp(),
      'source': 'owner reported',
    };
  }

  List<CommitmentOccurrence> commitmentOccurrences(
      Set<String> ids, DateTime from, DateTime to, DateTime today) {
    if (from.isAfter(to) || to.difference(from).inDays > 3660) {
      throw const FormatException('Choose a bounded occurrence range.');
    }
    final expandedStart = from.subtract(const Duration(days: 35));
    final expandedEnd = to.add(const Duration(days: 35));
    final occurrences = [
      for (final c
          in billCommitments.values.where((c) => ids.contains(c.account)))
        for (final nominal in c.nominalDates(expandedStart, expandedEnd))
          CommitmentOccurrence(c, nominal),
    ];
    for (final o in occurrences) {
      o.confirmation = commitmentConfirmations[o.id];
      final link = links[o.commitment.account];
      final sync = link?['synced'];
      o.lastSync = sync is String ? sync : null;
      final syncDate = sync is String ? DateTime.tryParse(sync) : null;
      final coverageStart =
          o.due.subtract(Duration(days: o.commitment.earlyDays));
      final cutover = link?['cutover'];
      final cutoverDate = cutover is String ? DateTime.tryParse(cutover) : null;
      final threshold = o.due.add(Duration(days: o.commitment.graceDays));
      bool fresh(DateTime? at) =>
          at != null &&
          !calendarDay(at).isAfter(today) &&
          !calendarDay(at).isBefore(threshold) &&
          !calendarDay(at).isBefore(today.subtract(const Duration(days: 1)));
      // Separate Starling Bills Space can lag the main-account sync. A
      // targeted subset must not be used to conclude all bills are covered.
      final space = link?['billsDebit'];
      bool spaceCovered = true;
      if (o.commitment.method != 'manual' && space is Json) {
        final raw = space['synced'];
        final at = raw is String ? DateTime.tryParse(raw) : null;
        spaceCovered = space['allPayments'] == true && fresh(at);
        if (at != null && syncDate != null && at.isBefore(syncDate)) {
          o.lastSync = raw as String;
        }
      }
      o.coverage = link?['provider'] is String &&
          cutoverDate != null &&
          !calendarDay(cutoverDate).isAfter(coverageStart) &&
          fresh(syncDate) &&
          spaceCovered;
    }
    final candidates = postings.values
        .where((p) =>
            ids.contains(p.account) &&
            !p.excluded &&
            (p.status == 'settled' || p.status == 'pending') &&
            p.original.postedPence < 0 &&
            !p.original.refund &&
            !calendarDay(p.original.day).isAfter(today))
        .toList()
      ..sort((a, b) => a.status != b.status
          ? (a.status == 'settled' ? -1 : 1)
          : a.original.day.compareTo(b.original.day) != 0
              ? a.original.day.compareTo(b.original.day)
              : a.id.compareTo(b.id));
    // Stable one-to-one allocation across all visible account commitments. When
    // evidence cannot discriminate two occurrences, refuse to guess.
    final seen = <String>{};
    for (final p in candidates) {
      final day = calendarDay(p.original.day);
      final amount = -p.original.postedPence;
      final entry = view(p);
      final options = occurrences.where((o) {
        final c = o.commitment;
        return o.confirmation == null &&
            c.account == p.account &&
            normalise(c.merchant) == normalise(p.original.merchant) &&
            (c.scope == 'held') == entry.held &&
            !entry.refund &&
            day.difference(o.due).inDays >= -c.earlyDays &&
            day.difference(o.due).inDays <= c.lateDays &&
            o.paid < c.minAmount &&
            amount + o.paid <= c.maxAmount;
      }).toList();
      if (options.isEmpty) continue;
      final key =
          '${p.account}/${p.remote ?? '${dateKey(day)}/${normalise(p.original.merchant)}/$amount'}';
      if (p.status == 'settled' && !seen.add(key)) {
        for (final o in options) {
          o.ambiguous = true;
        }
        continue;
      }
      int rank(CommitmentOccurrence o) =>
          (amount + o.paid >= o.commitment.minAmount ? 0 : 100) +
          day.difference(o.due).inDays.abs();
      options.sort((a, b) => rank(a).compareTo(rank(b)));
      if (options.length > 1 &&
          (rank(options[0]) == rank(options[1]) || rank(options[0]) >= 100)) {
        for (final o in options) {
          o.ambiguous = true;
        }
      } else if (p.status == 'pending') {
        options.first.pending = true;
      } else {
        options.first.matches.add(p);
      }
    }
    final result = occurrences
        .where((o) => !o.due.isBefore(from) && !o.due.isAfter(to))
        .toList();
    result.sort((a, b) => a.due.compareTo(b.due) != 0
        ? a.due.compareTo(b.due)
        : a.commitment.priority.compareTo(b.commitment.priority) != 0
            ? a.commitment.priority.compareTo(b.commitment.priority)
            : a.id.compareTo(b.id));
    return result;
  }
}
