import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'workspace.dart';

/// Amounts are in GBP pence. Starling's total effective balance includes Spaces.
/// A partial list must never replace the previous snapshot.
class StarlingSpaces {
  StarlingSpaces._(this.at, this.main, this.entries);
  final DateTime at;
  final BalancePoint main;
  final Map<String, ({String name, int amount})> entries;

  factory StarlingSpaces.read(Json balance, Json response, DateTime at) {
    int gbp(Object? money) {
      if (money is! Json ||
          money['currency'] != 'GBP' ||
          money['minorUnits'] is! int) {
        throw const FormatException('Expected a GBP Space balance.');
      }
      return money['minorUnits'] as int;
    }

    final effective = gbp(balance['effectiveBalance']);
    final cleared = gbp(balance['clearedBalance']);
    final combined = gbp(balance['totalEffectiveBalance']);
    final entries = <String, ({String name, int amount})>{};
    var total = effective;
    var collections = 0;
    for (final key in ['savingsGoals', 'spendingSpaces', 'spaces']) {
      if (!response.containsKey(key)) continue;
      final rows = response[key];
      if (rows is! List) throw const FormatException('Invalid Space list.');
      collections++;
      for (final row in rows) {
        if (row is! Json) throw const FormatException();
        final uid =
            row['spaceUid'] ?? row['savingsGoalUid'] ?? row['spendingSpaceUid'];
        final label = row['name'];
        if (uid is! String ||
            uid.trim().isEmpty ||
            label is! String ||
            label.trim().isEmpty ||
            label.length > 140 ||
            RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]')
                .hasMatch(label)) {
          throw const FormatException('Check Space identity.');
        }
        final amount =
            gbp(row['totalSaved'] ?? row['balance'] ?? row['currentBalance']);
        if (amount < 0 || entries.containsKey(uid)) {
          throw const FormatException('Check Space balance or duplicate.');
        }
        entries[uid] = (name: label.trim(), amount: amount);
        total += amount;
      }
    }
    if (collections == 0 || total != combined) {
      throw const FormatException(
          'Space balances do not match Starling. Retry refresh.');
    }
    return StarlingSpaces._(
        at.toUtc(),
        BalancePoint(at.toUtc(), cleared, effective, 'Starling Direct'),
        entries);
  }

  /// A stable opaque ID survives a rename, disconnection and portable restore.
  String _id(String remote, String uid) => sha256
      .convert(utf8.encode(jsonEncode(['Starling Space', remote, uid])))
      .toString();

  Workspace apply(Workspace original, String account, {bool enable = false}) {
    final w = original.copy();
    final link = w.links[account];
    if (link == null ||
        link['provider'] != 'Starling Direct' ||
        !w.profile(account).type.cash ||
        (!enable && link['spaceSync']?['enabled'] != true)) {
      throw const FormatException('Check Starling sync settings.');
    }
    final remote = link['remote'] as String;
    final settings = (link['spaceSync'] as Json?) ?? <String, dynamic>{};
    final previous = (settings['active'] as List? ?? []).cast<String>().toSet();
    final active = <String>[];
    if (at.isBefore(DateTime.parse(link['synced'] as String)) ||
        (settings['asOf'] != null &&
            at.isBefore(DateTime.parse(settings['asOf'] as String)))) {
      throw const FormatException('Stale Space snapshot.');
    }
    void observe(String id, int amount, String source) {
      if (!w.isSpace(id) ||
          w.links.containsKey(id) ||
          (w.balances[id]?.firstOrNull?.at.isAfter(at) ?? false)) {
        throw const FormatException('Space mapping changed.');
      }
      final prior = w.balances[id]?.firstOrNull;
      if (prior != null &&
          prior.source == source &&
          prior.cleared == amount &&
          calendarDay(prior.at) == calendarDay(at)) {
        return;
      }
      w.observe(id, BalancePoint(at, amount, amount, source));
    }

    for (final e in entries.entries) {
      final id = _id(remote, e.key);
      final base = 'Starling · ${e.value.name}';
      var label = base;
      final used = w.accounts.entries
          .where((a) => a.key != id)
          .map((a) => normalise(a.value))
          .toSet();
      for (var suffix = 2; used.contains(normalise(label)); suffix++) {
        label = '$base ($suffix)';
      }
      if (!w.accounts.containsKey(id)) {
        w.accounts[id] = label;
        w.configure(
            id,
            AccountProfile(AccountType.savings,
                provider: spaceProvider, share: w.profile(account).share));
      } else {
        w.accounts[id] = label;
      }
      observe(id, e.value.amount, spaceProvider);
      previous.remove(id);
      active.add(id);
    }
    // Only retire missing accounts after the complete bank total reconciles.
    for (final id in previous) {
      observe(id, 0, 'Starling Space · no longer listed');
    }
    final latest = w.balances[account]?.firstOrNull;
    if (latest != null && latest.at.isAfter(at)) {
      throw const FormatException('Newer account observation exists.');
    }
    if (latest == null ||
        latest.cleared != main.cleared ||
        latest.available != main.available ||
        calendarDay(latest.at) != calendarDay(at)) {
      w.observe(account, main);
    }
    settings.addAll(
        {'enabled': true, 'asOf': at.toIso8601String(), 'active': active});
    link['spaceSync'] = settings;
    if (settings['split'] case final Json split) {
      _updateSplit(w, split);
    }
    return w;
  }

  /// Two tracking goals describe one cash balance. They add no account balances.
  static void split(Workspace w, String account, String space,
      {required String first,
      required int firstTarget,
      required String remainder,
      required int remainderTarget}) {
    final settings = w.links[account]?['spaceSync'] as Json?;
    final names = {normalise(first), normalise(remainder)};
    if (settings == null ||
        settings['enabled'] != true ||
        settings['split'] != null ||
        !(settings['active'] as List).contains(space) ||
        !w.isSpace(space) ||
        names.length != 2 ||
        names.contains('') ||
        firstTarget <= 0 ||
        remainderTarget <= 0 ||
        w.goals.keys.any((n) => names.contains(normalise(n)))) {
      throw const FormatException('Check Space and goal names.');
    }
    final split = <String, dynamic>{
      'space': space,
      'first': first,
      'firstTarget': firstTarget,
      'remainder': remainder,
      'remainderTarget': remainderTarget
    };
    _updateSplit(w, split);
    settings['split'] = split;
  }

  static void _updateSplit(Workspace w, Json split) {
    final first = split['first'] as String,
        remainder = split['remainder'] as String;
    final limit = split['firstTarget'] as int,
        target = split['remainderTarget'] as int;
    final old = split['last'] as int?;
    if (old != null &&
        (w.goals[first] != (target: limit, saved: min(old, limit)) ||
            w.goals[remainder] !=
                (target: target, saved: max(0, old - limit)))) {
      // An owner has edited a goal. Keep the manual values until explicitly relinked.
      split['paused'] = true;
      return;
    }
    if (split['paused'] == true) return;
    final amount = w.balances[split['space']]!.first.cleared;
    w.goals[first] = (target: limit, saved: min(amount, limit));
    w.goals[remainder] = (target: target, saved: max(0, amount - limit));
    split['last'] = amount;
  }
}
