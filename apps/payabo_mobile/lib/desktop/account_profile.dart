part of 'workspace.dart';

const spaceProvider = 'Starling Space';

enum AccountType {
  current('Current account'),
  savings('Savings'),
  card('Credit card'),
  mortgage('Mortgage'),
  rentalMortgage('Buy-to-let mortgage'),
  loan('Personal loan'),
  tax('Tax liability'),
  vehicle('Vehicle finance'),
  instalments('Buy now, pay later'),
  property('Property'),
  investment('Investment'),
  pension('Pension'),
  receivable('Money owed to you');

  const AccountType(this.label);
  final String label;
  bool get cash => this == current || this == savings;
  bool get secured => this == mortgage || this == rentalMortgage;
  bool get debt =>
      secured ||
      this == card ||
      this == loan ||
      this == tax ||
      this == vehicle ||
      this == instalments;
  String get group => cash
      ? 'Cash & savings'
      : debt
          ? 'Borrowing'
          : 'Other assets';
}

class AccountProfile {
  const AccountProfile(this.type,
      {this.share = 10000,
      this.provider = '',
      this.funding,
      this.property,
      this.original,
      this.limit,
      this.minimum,
      this.payment,
      this.rate,
      this.promoRate,
      this.promoEnd,
      this.due,
      this.months});
  final AccountType type;
  final String provider;
  final int share;
  final String? funding, property;
  final int? original, limit, minimum, payment, rate, promoRate, months;
  final DateTime? due, promoEnd;
  int owned(int amount) => (amount * share / 10000).round();
  int? rateOn(DateTime date) =>
      promoEnd != null && !date.isAfter(promoEnd!) ? promoRate : rate;

  Json toJson() => {
        'type': type.name,
        'share': share,
        'provider': provider,
        'funding': funding,
        'property': property,
        'original': original,
        'limit': limit,
        'minimum': minimum,
        'payment': payment,
        'rate': rate,
        'promoRate': promoRate,
        'months': months,
        'due': due == null ? null : dateKey(due!),
        'promoEnd': promoEnd == null ? null : dateKey(promoEnd!)
      };
  factory AccountProfile.read(Json j) => AccountProfile(
      j['type'] == 'loan' && j['liabilityKind'] == 'tax'
          ? AccountType.tax
          : AccountType.values.byName(j['type'] as String),
      share: j['share'] as int,
      provider: j['provider'] as String,
      funding: j['funding'] as String?,
      property: j['property'] as String?,
      original: j['original'] as int?,
      limit: j['limit'] as int?,
      minimum: j['minimum'] as int?,
      payment: j['payment'] as int?,
      rate: j['rate'] as int?,
      promoRate: j['promoRate'] as int?,
      months: j['months'] as int?,
      due: j['due'] == null ? null : isoDay(j['due']),
      promoEnd: j['promoEnd'] == null ? null : isoDay(j['promoEnd']));

  void validate(Workspace w, String id) {
    if (!w.accounts.containsKey(id) ||
        share < 0 ||
        share > 10000 ||
        provider.length > 160 ||
        (!type.cash && w.links.containsKey(id))) {
      throw const FormatException(
          'Check ownership and account type. Connected accounts must stay cash accounts.');
    }
    if ([original, limit, minimum, payment]
            .nonNulls
            .any((n) => n < 0 || n > 999999999999) ||
        limit == 0 ||
        payment == 0 ||
        [rate, promoRate].nonNulls.any((r) => r < 0 || r > 100000) ||
        (months != null && (months! < 1 || months! > 600)) ||
        (promoRate == null) != (promoEnd == null) ||
        (promoRate != null && rate == null) ||
        ((due == null) != (payment == null)) ||
        (type != AccountType.card && (limit != null || minimum != null)) ||
        (!type.debt &&
            [rate, payment, months, original, promoRate].nonNulls.isNotEmpty)) {
      throw const FormatException(
          'Check borrowing terms. Pair the payment with a due date and the promotional rate with its expiry and standard rate.');
    }
    if (funding != null &&
        ((!type.debt && type != AccountType.receivable) ||
            funding == id ||
            !w.accounts.containsKey(funding) ||
            !w.profile(funding!).type.cash)) {
      throw const FormatException('Select a cash account for repayments.');
    }
    if (property != null &&
        (!type.secured ||
            property == id ||
            w.profile(property!).type != AccountType.property)) {
      throw const FormatException('Select a property for this mortgage.');
    }
  }
}

extension AccountBook on Workspace {
  bool isSpace(String id) =>
      profile(id).type == AccountType.savings &&
      profile(id).provider == spaceProvider;

  AccountProfile profile(String id) =>
      profiles[id] ?? const AccountProfile(AccountType.current);
  void configure(String id, AccountProfile p) {
    final old = profile(id);
    if (mobileRules[id]?.accepts(p) == false ||
        (!p.type.cash && mobileRules.values.any((r) => r.account == id))) {
      throw const FormatException(
          'Remove the linked mobile rule before changing the account.');
    }
    if (p.type != old.type &&
        !(p.type.cash && old.type.cash) &&
        !(p.type.debt &&
            old.type.debt &&
            p.type != AccountType.card &&
            old.type != AccountType.card) &&
        (postings.values.any((v) => v.account == id) ||
            balances[id]?.isNotEmpty == true ||
            beneficiaries.values.any((b) => b.accounts.contains(id)) ||
            repayments.values.any((r) => r.account == id))) {
      throw const FormatException(
          'Create a separate account for this type to preserve existing history.');
    }
    if (repayments.values.any((r) =>
        r.account == id &&
        p.funding != null &&
        postings[r.entry]?.account != p.funding)) {
      throw const FormatException(
          'Undo conflicting repayment links before changing the funding account.');
    }
    final before = profiles[id];
    profiles[id] = p;
    try {
      for (final e in profiles.entries) {
        e.value.validate(this, e.key);
      }
    } catch (_) {
      if (before == null) {
        profiles.remove(id);
      } else {
        profiles[id] = before;
      }
      rethrow;
    }
  }

  void recordValue(String id, DateTime day, int value,
      {String source = 'Manual'}) {
    final p = profile(id);
    if (source == 'Manual' &&
        (balances[id] ?? const <BalancePoint>[]).any((b) =>
            b.source == 'Card statement' &&
            calendarDay(b.at) == calendarDay(day))) {
      throw const FormatException(
          'This date already has a reconciled card statement. Use a different observation date.');
    }
    if (p.type.cash ||
        (value < 0 && p.type != AccountType.card) ||
        value.abs() > 999999999999) {
      throw const FormatException('Check the valuation or amount owed.');
    }
    observe(
        id,
        BalancePoint(
            calendarDay(day), p.type.debt ? -value : value, null, source));
  }

  Iterable<BalancePoint> observations(String id, DateTime day) sync* {
    for (final point in balances[id] ?? const <BalancePoint>[]) {
      if (!calendarDay(point.at).isAfter(day)) yield point;
    }
  }
}
