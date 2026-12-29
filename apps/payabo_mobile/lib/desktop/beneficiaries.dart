part of 'workspace.dart';

/// Category roles belong to an account. The opening and reserve belong to the person.
class BeneficiaryLink {
  BeneficiaryLink(Iterable<String> labels, Iterable<String> expenses)
      : labels = labels.map(normalise).toSet(),
        expenses = expenses.map(normalise).toSet();
  final Set<String> labels, expenses;
  Json toJson() => {'labels': labels.toList(), 'expenses': expenses.toList()};
  factory BeneficiaryLink.read(Json j) => BeneficiaryLink(
      (j['labels'] as List).cast<String>(),
      (j['expenses'] as List).cast<String>());
}

class Beneficiary {
  Beneficiary(this.id, this.account, this.name, Iterable<String> labels,
      {Iterable<String> expenses = const [],
      this.start,
      this.opening = 0,
      this.reserve = false,
      this.additional = const {}})
      : labels = labels.map(normalise).toSet(),
        expenses = expenses.map(normalise).toSet();

  final String id, account, name;
  final Set<String> labels, expenses;
  final DateTime? start;
  final int opening;
  final bool reserve;

  final Map<String, BeneficiaryLink> additional;
  Map<String, BeneficiaryLink> get links => {
        account: BeneficiaryLink(labels, expenses),
        ...additional,
      };
  Set<String> get accounts => {account, ...additional.keys};
  String sources(Workspace w) => accounts.map((a) => w.accounts[a]).join(' + ');

  bool canCombine(Beneficiary other) =>
      id != other.id &&
      accounts.intersection(other.accounts).isEmpty &&
      ((start == null && other.start == null) ||
          (start != null && start == other.start && reserve == other.reserve));

  /// Only combine like-for-like openings. Never infer a missing bank's opening.
  Beneficiary combine(Workspace w, Beneficiary other) {
    if (!identical(w.beneficiaries[id], this) ||
        !identical(w.beneficiaries[other.id], other) ||
        !canCombine(other)) {
      throw const FormatException(
          'Use separate accounts with matching opening dates and reserve settings, or clear both openings first.');
    }
    final merged = Beneficiary(id, account, name, labels,
        expenses: expenses,
        additional: {...additional, ...other.links},
        start: start,
        opening: opening + other.opening,
        reserve: reserve);
    w.beneficiaries.remove(other.id);
    try {
      merged.save(w);
    } catch (_) {
      w.beneficiaries[other.id] = other;
      rethrow;
    }
    return merged;
  }

  void save(Workspace w) {
    if (id.isEmpty ||
        additional.containsKey(account) ||
        links.entries.any((e) =>
            !w.accounts.containsKey(e.key) ||
            e.value.labels.isEmpty ||
            e.value.labels
                .any((v) => isPlaceholderCategory(v) || v.length > 160) ||
            !e.value.labels.containsAll(e.value.expenses)) ||
        name.trim().isEmpty ||
        name.length > 80 ||
        (start == null && (reserve || opening != 0)) ||
        (w.beneficiaries.containsKey(id) &&
            w.beneficiaries[id]!.account != account)) {
      throw const FormatException(
          'Check the beneficiary, held categories and opening date.');
    }
    for (final b in w.beneficiaries.values) {
      if (b.id == id) continue;
      final shared = accounts.intersection(b.accounts);
      if (shared.isNotEmpty &&
          (normalise(b.name) == normalise(name) ||
              shared.any((a) => b.links[a]!.labels
                  .intersection(links[a]!.labels)
                  .isNotEmpty))) {
        throw const FormatException(
            'Use a distinct name and categories for each beneficiary on this account.');
      }
    }
    w.beneficiaries[id] = this;
  }

  Json toJson() => {
        'id': id,
        'account': account,
        'name': name,
        'labels': labels.toList(),
        'expenses': expenses.toList(),
        if (additional.isNotEmpty)
          'additional': additional.map((k, v) => MapEntry(k, v.toJson())),
        'opening': opening,
        'reserve': reserve,
        if (start != null) 'start': dateKey(start!)
      };
  factory Beneficiary.read(Json j) => Beneficiary(
      j['id'] as String,
      j['account'] as String,
      j['name'] as String,
      (j['labels'] as List).cast<String>(),
      expenses: (j['expenses'] as List).cast<String>(),
      start: j['start'] == null ? null : isoDay(j['start']),
      opening: j['opening'] as int,
      reserve: j['reserve'] as bool,
      additional: (j['additional'] as Json? ?? {})
          .map((k, v) => MapEntry(k, BeneficiaryLink.read(v as Json))));
}

class BeneficiaryStatement {
  BeneficiaryStatement(Workspace w, this.person, this.through) {
    final b = person;
    if (b.start != null && b.start!.isAfter(through)) return;
    balance = b.opening;
    final links = b.links;
    final entries = w
        .entries(links.length == 1 ? b.account : null)
        .where((e) =>
            e.held &&
            !e.transfer &&
            links[w.postings[e.id]!.account]
                    ?.labels
                    .contains(normalise(e.category)) ==
                true &&
            !e.day.isAfter(through) &&
            (b.start == null || !e.day.isBefore(b.start!)))
        .toList()
      ..sort((a, b) {
        final day = a.day.compareTo(b.day);
        if (day != 0) return day;
        // Only calendar dates are available. Group same-day credits first.
        if (a.pence.isNegative != b.pence.isNegative) {
          return a.pence.isNegative ? 1 : -1;
        }
        return a.id.compareTo(b.id);
      });
    StatementEntry? receipt;
    for (final e in entries) {
      final source = w.postings[e.id]!.account;
      String role;
      if (e.pence > 0) {
        role = 'receipt';
        received += e.pence;
        receipt = e;
      } else if (links[source]!.expenses.contains(normalise(e.category))) {
        role = 'expense';
        expenses -= e.pence;
      } else {
        role = 'payout';
        paid -= e.pence;
      }
      balance += e.pence;
      final lag = receipt == null ? null : e.day.difference(receipt.day).inDays;
      rows.add({
        'id': e.id,
        'accountId': source,
        'day': dateKey(e.day),
        'merchant': e.merchant,
        'category': e.category,
        'role': role,
        'amount': e.pence,
        'balance': balance,
        if (e.pence < 0 && lag != null && lag <= 35) ...{
          'nearbyReceiptId': receipt!.id,
          'receiptDate': dateKey(receipt.day),
          'daysAfterReceipt': lag
        }
      });
    }
  }
  final Beneficiary person;
  final DateTime through;
  final rows = <Json>[];
  List<Json> get months {
    final groups = <String, Json>{};
    for (final r in rows) {
      final key = (r['day'] as String).substring(0, 7);
      final amount = r['amount'] as int;
      final m = groups.putIfAbsent(
          key,
          () => <String, dynamic>{
                'month': key,
                'opening': reconciled ? (r['balance'] as int) - amount : null,
                'receipt': 0,
                'payout': 0,
                'expense': 0,
                'movement': 0,
                'routes': <String, int>{}
              });
      final role = r['role'] as String;
      m[role] = (m[role] as int) + amount.abs();
      m['movement'] = (m['movement'] as int) + amount;
      m['closing'] = reconciled ? r['balance'] : null;
      final routes = m['routes'] as Map<String, int>;
      routes.update(r['category'] as String, (v) => v + amount,
          ifAbsent: () => amount);
    }
    return groups.values.toList().reversed.toList();
  }

  List<Json> breakdown([String? month]) {
    final result = {
      for (final id in person.accounts)
        id: <String, dynamic>{
          'accountId': id,
          'receipt': 0,
          'payout': 0,
          'expense': 0,
          'movement': 0
        }
    };
    for (final row in rows) {
      if (month != null && !(row['day'] as String).startsWith(month)) continue;
      final group = result[row['accountId']]!;
      final amount = row['amount'] as int;
      group[row['role'] as String] += amount.abs();
      group['movement'] += amount;
    }
    return result.values.toList();
  }

  int balance = 0, received = 0, paid = 0, expenses = 0;
  String get description {
    String money(int p) =>
        '${p < 0 ? "−" : ""}£${p.abs() ~/ 100}.${(p.abs() % 100).toString().padLeft(2, "0")}';
    return 'Received ${money(received)} · Paid out ${money(paid)} · Expenses ${money(expenses)}\n'
        '${reconciled ? "Outstanding" : "Recorded movement (opening unknown)"} ${money(balance)}';
  }

  bool get reconciled =>
      person.start != null && !person.start!.isAfter(through);
  int get reserved => person.reserve && reconciled && balance > 0 ? balance : 0;
  Json get summary => {
        'beneficiaryId': person.id,
        'accountId': person.account,
        'accountIds': person.accounts.toList(),
        'byAccount': breakdown(),
        'name': person.name,
        'through': dateKey(through),
        'start': person.start == null ? null : dateKey(person.start!),
        'opening': reconciled ? person.opening : null,
        'received': received,
        'paid': paid,
        'expenses': expenses,
        'movement': received - paid - expenses,
        'outstanding': reconciled ? balance : null,
        'reserved': reserved,
        'count': rows.length,
        'basis': reconciled
            ? 'Opening plus recorded activity. Check for missing payments.'
            : 'No confirmed opening. Recorded movement only.',
      };
}
