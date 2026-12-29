part of 'workspace.dart';

/// A mobile plan covers one carrier bill per calendar month. The original
/// bank label is used, never a display alias or a learned category.
class MobileRule {
  const MobileRule(this.account, this.merchant, this.target, this.principal,
      this.airtime, this.start,
      {this.enabled = true});
  final String account, merchant, target;
  final int principal, airtime;
  final DateTime start;
  final bool enabled;

  Json toJson() => {
        'account': account,
        'merchant': merchant,
        'target': target,
        'principal': principal,
        'airtime': airtime,
        'start': dateKey(start),
        'enabled': enabled
      };
  factory MobileRule.read(Json j) => MobileRule(
      j['account'] as String,
      j['merchant'] as String,
      j['target'] as String,
      j['principal'] as int,
      j['airtime'] as int,
      isoDay(j['start']),
      enabled: j['enabled'] as bool);

  MobileRule change({int? principal, int? airtime, bool? enabled}) =>
      MobileRule(account, merchant, target, principal ?? this.principal,
          airtime ?? this.airtime, start,
          enabled: enabled ?? this.enabled);

  bool accepts(AccountProfile loan) =>
      (loan.type == AccountType.loan || loan.type == AccountType.instalments) &&
      (loan.funding == null || loan.funding == account);

  void save(Workspace w, {bool replace = false}) {
    final existing = w.mobileRules[target];
    if (!w.accounts.containsKey(account) ||
        !w.accounts.containsKey(target) ||
        !w.profile(account).type.cash ||
        !accepts(w.profile(target)) ||
        !identifiablePayee(merchant) ||
        merchant.length > 160 ||
        RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]')
            .hasMatch(merchant) ||
        principal <= 0 ||
        airtime <= 0 ||
        principal > 999999999999 ||
        airtime > 999999999999 ||
        (existing != null && !replace) ||
        w.mobileRules.values.any((r) =>
            r.target != target &&
            r.account == account &&
            normalise(r.merchant) == normalise(merchant))) {
      throw const FormatException(
          'Check the mobile plan, loan funding account and existing rules.');
    }
    w.mobileRules[target] = this;
  }

  bool _matches(Posting p) =>
      p.account == account &&
      p.active &&
      !p.original.day.isBefore(start) &&
      normalise(p.original.merchant) == normalise(merchant) &&
      !p.original.transfer &&
      !p.original.held &&
      !p.original.refund &&
      p.original.pence < 0;

  void apply(Workspace w, Iterable<Posting> settled) {
    if (!enabled) return;
    final candidates = settled.where(_matches).toList()
      ..sort((a, b) => a.original.day.compareTo(b.original.day));
    for (final p in candidates) {
      if (!w.canSplit(p) ||
          (p.autoRule == null && (p.override != null || p.kind != null))) {
        continue;
      }
      final day = calendarDay(p.original.day);
      final point = w.observations(target, day).firstOrNull;
      if (point == null || !day.isAfter(calendarDay(point.at))) continue;
      final bills =
          w.repayments.values.where((r) => r.account == target && r.current(w));
      if (bills.any((r) => r.on.year == day.year && r.on.month == day.month)) {
        continue;
      }
      final paid = bills
          .where((r) => r.on.isAfter(calendarDay(point.at)))
          .fold<int>(0, (n, r) => n + r.principal);
      final owed = -point.cleared - paid;
      if (owed <= 0) continue;
      final device = owed < principal ? owed : principal;
      final minimum = device + airtime;
      final amount = -p.original.pence;
      if (amount < minimum || amount > 999999999999) continue;
      // Multiple eligible debits in one feed need human reconciliation.
      if (w.postings.values.any((other) =>
          other.id != p.id &&
          _matches(other) &&
          other.original.month == p.original.month &&
          -other.original.pence >= minimum)) {
        continue;
      }
      w.reconcile(target, p.id, principal: device, automatic: true, parts: {
        'Bills › Mobile airtime': airtime,
        if (amount > minimum) 'Bills › Mobile extras': amount - minimum
      });
    }
  }
}

extension MobileBills on Workspace {
  void applyMobileRules(Iterable<Posting> settled) {
    for (final r in mobileRules.values) {
      r.apply(this, settled);
    }
  }
}
