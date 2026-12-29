import 'insights.dart';
import 'workspace.dart';

class Position {
  Position(this.data);
  final Insights data;
  late final heldReserve = data.workspace.beneficiaries.values
      .where((b) => b.reserve && data.accounts.containsAll(b.accounts))
      .fold<int>(
          0,
          (n, b) =>
              n + BeneficiaryStatement(data.workspace, b, data.today).reserved);
  Iterable<BalancePoint> history(String id) {
    final points = data.workspace.observations(id, data.today).toList();
    if (data.workspace.profile(id).type.cash) {
      final seen = points.map((p) => dateKey(p.at)).toSet();
      for (final batch in data.workspace.batches) {
        if (batch['account'] != id ||
            batch['periodEnd'] == null ||
            batch['closingPence'] == null) {
          continue;
        }
        final day = isoDay(batch['periodEnd']);
        if (!day.isAfter(data.today) && seen.add(dateKey(day))) {
          points.add(BalancePoint(day, batch['closingPence'] as int, null,
              'Statement closing balance'));
        }
      }
      points.sort((a, b) => b.at.compareTo(a.at));
    }
    return points;
  }

  BalancePoint? point(String id) => history(id).firstOrNull;
  int age(BalancePoint p) => data.today.difference(calendarDay(p.at)).inDays;
  Json balance(String id) {
    final p = point(id);
    return {
      'accountId': id,
      'type': data.workspace.profile(id).type.name,
      'shareBps': data.workspace.profile(id).share,
      'cleared': p?.cleared,
      'available': p?.available,
      if (data.workspace.isSpace(id)) 'reservedSpace': true,
      'observedAt': p?.at.toIso8601String(),
      'source': p?.source,
      'ageDays': p == null ? null : age(p),
      'stale':
          p == null || age(p) > (data.workspace.profile(id).type.cash ? 1 : 35)
    };
  }

  int? get opening {
    final cash = data.accounts.where((id) =>
        !data.workspace.isSpace(id) &&
        data.workspace.profile(id).type.cash &&
        data.workspace.profile(id).share > 0);
    if (cash.isEmpty) return null;
    var sum = 0;
    for (final id in cash) {
      final p = point(id);
      if (p == null || p.available == null || age(p) > 1) return null;
      sum += data.workspace.profile(id).owned(p.available!);
    }
    return sum;
  }

  Json report({required bool includeItems}) {
    final missing = <String>[], stale = <String>[];
    var assets = 0, debts = 0;
    for (final id in data.accounts) {
      final profile = data.workspace.profile(id);
      if (profile.share == 0) continue;
      final p = point(id);
      if (p == null) {
        missing.add(id);
        continue;
      }
      if (age(p) > (profile.type.cash ? 1 : 35)) stale.add(id);
      if (p.cleared < 0) {
        debts -= profile.owned(p.cleared);
      } else {
        assets += profile.owned(p.cleared);
      }
    }
    final items = <Json>[];
    if (includeItems) {
      for (final item in data.workspace.valuations.values
          .where((v) => !v.day.isAfter(data.today))) {
        items.add({
          ...item.toJson(),
          'ageDays': data.today.difference(item.day).inDays
        });
        if (item.debt) {
          debts += item.amount;
        } else {
          assets += item.amount;
        }
      }
    }
    return {
      'assets': assets,
      'liabilities': debts,
      'recordedNet': assets - debts,
      'missingAccounts': missing,
      'staleAccounts': stale,
      'available': opening,
      'heldReserve': heldReserve,
      'personalAvailable': opening == null ? null : opening! - heldReserve,
      'balances': data.accounts.map(balance).toList(),
      if (includeItems) ...{
        'items': items,
        'netWorth':
            missing.isEmpty && (data.accounts.isNotEmpty || items.isNotEmpty)
                ? assets - debts - heldReserve
                : null
      },
      'basis': includeItems
          ? 'Owned balances plus dated assets less debts and enabled beneficiary reserves. Missing items and stale values can change the result.'
          : 'Selected cleared balances only. Excludes manual assets and debts.'
    };
  }
}
