import 'dart:math';

import 'insights.dart';
import 'recurrence.dart';
import 'statement.dart';
import 'workspace.dart';

typedef MerchantIdentity = ({String name, String basis, String? hint});
final _processor = RegExp(
    r'^(?:paypal|pp|sq|sumup|izettle|stripe|tst)\s*[*:/-]\s*',
    caseSensitive: false);
final _reference = RegExp(r'\s+(?:ref[: #]*|#)\d{5,}$', caseSensitive: false);
final _services = <(RegExp, String, String?)>[
  for (final (prefix, name, category) in <(String, String, String?)>[
    (r'netflix', 'Netflix', 'Subscriptions › Streaming'),
    (r'spotify', 'Spotify', 'Subscriptions › Music'),
    (r'disney\s*(?:plus|\+)', 'Disney+', 'Subscriptions › Streaming'),
    (
      r'(?:google\s*\*?\s*)?youtube\s*premium',
      'YouTube Premium',
      'Subscriptions › Streaming'
    ),
    (
      r'(?:google\s*\*?\s*)?youtube\s*music',
      'YouTube Music',
      'Subscriptions › Music'
    ),
    (r'(?:amazon|amzn)\s*prime|prime video', 'Amazon Prime', 'Subscriptions'),
    (r'apple\.com/bill|itunes\.com/bill', 'Apple billing', null),
    (r'amazon|amzn', 'Amazon', null),
    (r'uber\s*\*?\s*one', 'Uber One', 'Subscriptions'),
    (r'uber\s*\*?\s*eats', 'Uber Eats', 'Eating Out › Food Delivery'),
    (r'uber', 'Uber', 'Transport'),
    (r'tfl(?:\.gov\.uk)?', 'Transport for London', 'Transport'),
    (r'openai|chatgpt', 'OpenAI', 'Subscriptions › Software'),
    (r'anthropic|claude\.ai', 'Anthropic', 'Subscriptions › Software'),
    (r'microsoft\s*\*?\s*365', 'Microsoft 365', 'Subscriptions › Software'),
    (r'microsoft\s*\*?\s*xbox', 'Xbox', 'Entertainment › Gaming'),
    (r'adobe', 'Adobe', 'Subscriptions › Software'),
    (r'tesco|sainsbury.?s|waitrose|aldi|lidl|morrisons|asda', '', 'Groceries'),
  ])
    (
      RegExp('^(?:$prefix)' r'(?=$|[\s.*+/#:_-])', caseSensitive: false),
      name,
      category
    )
];

MerchantIdentity identifyMerchant(String raw, {String? alias}) {
  if (alias != null) return (name: alias, basis: 'approved alias', hint: null);
  final text = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  final cleaned =
      text.replaceFirst(_processor, '').replaceFirst(_reference, '').trim();
  if (!identifiablePayee(cleaned) ||
      RegExp(r'^(paypal|stripe|sumup|square|sq|pp|izettle)[* ]*$',
              caseSensitive: false)
          .hasMatch(cleaned)) {
    return (name: text, basis: 'unresolved', hint: null);
  }
  for (final (re, name, hint) in _services) {
    final match = re.firstMatch(cleaned);
    if (match != null) {
      return (
        name: name.isEmpty ? match[0]! : name,
        basis: 'service name in statement',
        hint: hint
      );
    }
  }
  return (
    name: cleaned,
    basis: cleaned == text ? 'statement label' : 'cleaned descriptor',
    hint: null
  );
}

/// These are review candidates only. Never add inferred aliases, missed cycles
/// or historical subscriptions to the forecast without stronger evidence.
class MerchantReview {
  MerchantReview(this.data) {
    for (final e in data.rows.where(isSpend)) {
      if (e.day.isAfter(data.today)) continue;
      final identity = identifyMerchant(e.merchant, alias: data.alias(e));
      final key = (data.accountOf(e), normalise(identity.name));
      (groups[key] ??= []).add(e);
    }
  }
  final Insights data;
  final groups = <(String, String), List<StatementEntry>>{};
  late final forecast = detectSeries(data).where((s) => !s.incoming).toList();
  late final forecastIds = forecast.map((s) => s.id).toSet();
  late final List<Series> candidates = _review();
  List<Series> _review() {
    final results = [
      for (final g in groups.entries)
        if (g.value.length >= 3 &&
            _identity(g.value.first).basis != 'unresolved')
          ..._detect(g.key.$1, g.value)
    ];
    final used = results.expand((s) => s.history.map((e) => e.id)).toSet();
    for (final s in forecast) {
      if (_identity(s.last).basis == 'unresolved') continue;
      final visible = s.history
          .where((e) =>
              !e.day.isBefore(data.from) &&
              !e.day.isAfter(data.to) &&
              !used.contains(e.id))
          .toList();
      if (visible.length >= 3 && visible.first.id == s.id) {
        results.add(Series(s.account, s.frequency, visible, s.anchor));
      }
    }
    return results..sort((a, b) => b.last.day.compareTo(a.last.day));
  }

  MerchantIdentity _identity(StatementEntry e) =>
      identifyMerchant(e.merchant, alias: data.alias(e));

  Json profile(List<StatementEntry> entries) {
    final latest = entries.first, identity = _identity(latest);
    final manual = <String, String>{}, known = <String, String>{};
    var unresolved = 0;
    for (final e in entries) {
      final p = data.workspace.postings[e.id]!;
      if (e.parts.isNotEmpty) {
        for (final label in e.parts.keys) {
          known[normalise(label)] = label;
        }
        continue;
      }
      if (isPlaceholderCategory(e.category) ||
          normalise(e.category) == 'general') {
        unresolved++;
      } else {
        known[normalise(e.category)] = e.category;
        if (p.override != null && p.autoRule == null) {
          manual[normalise(e.category)] = e.category;
        }
      }
    }
    final conflict = manual.length > 1 || (manual.isEmpty && known.length > 1);
    final hint = conflict
        ? null
        : manual.values.firstOrNull ??
            known.values.firstOrNull ??
            identity.hint;
    return {
      'accountId': data.accountOf(latest),
      'merchant': identity.name,
      'identityBasis': identity.basis,
      'statementLabels':
          entries.map((e) => e.merchant).toSet().take(12).toList(),
      'count': entries.length,
      'total': total(entries.map((e) => -e.pence)),
      'first': dateKey(entries.last.day),
      'last': dateKey(latest.day),
      'typical': median(entries.map((e) => -e.pence)),
      'categories': known.values.take(12).toList(),
      'needsCategory': unresolved,
      'suggestedCategory': hint,
      'conflictingCategories': conflict,
      'categoryBasis': hint == null
          ? 'needs review'
          : manual.isNotEmpty
              ? 'prior correction'
              : known.isNotEmpty
                  ? 'recorded category'
                  : 'service heuristic',
      'exampleId': latest.id,
    };
  }

  Iterable<Json> profiles(String query) {
    final items = groups.values
        .where((g) => g.any((e) =>
            normalise('${e.merchant} ${_identity(e).name}')
                .contains(normalise(query))))
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return items.map(profile);
  }

  Json describe(Series series) {
    final rows = series.history;
    final next = series.due(1);
    final active = !next
        .add(Duration(days: series.frequency.tolerance))
        .isBefore(data.today);
    final missed = series.frequency.days > 0
        ? series.last.day.difference(rows.last.day).inDays /
            series.frequency.days
        : ((series.last.day.year - rows.last.day.year) * 12 +
                series.last.day.month -
                rows.last.day.month) /
            series.frequency.months;
    return {
      ...profile(rows),
      'seriesId': series.id,
      'frequency': series.frequency.name,
      'lastAmount': series.amount,
      'change': series.amount - series.previous,
      'inForecast': forecastIds.contains(series.id),
      'confidence':
          rows.length >= 4 && missed.round() == rows.length - 1 && series.fixed
              ? 'higher'
              : 'review',
      'possibleGap': missed.round() > rows.length - 1,
      'status': active ? 'current' : 'historical',
      if (active) 'nextEstimate': dateKey(next),
      'evidenceIds': rows.take(12).map((e) => e.id).toList()
    };
  }

  Iterable<Series> _detect(String account, List<StatementEntry> rows) sync* {
    final used = <String>{};
    if (rows.first.day.difference(rows.last.day).inDays < 12) return;
    // Bound the search for exceptionally busy merchants. Repeated amounts
    // remain candidates, daily high-volume activity is too noisy to infer.
    if (rows.length > 800) {
      for (final group in groupBy(rows, (e) => e.pence).values) {
        if (group.length >= 3 && group.length <= 800) {
          yield* _detect(account, group);
        }
      }
      return;
    }
    for (var index = 0; index < rows.length - 2; index++) {
      final head = rows[index];
      if (used.contains(head.id)) continue;
      Series? best;
      for (final frequency in Frequency.values) {
        final matched = [head];
        var cursor = index + 1, gap = false;
        for (var n = 1; cursor < rows.length; n++) {
          final due = frequency.shift(head.day, -n, head.day.day);
          final tolerance =
              frequency == Frequency.monthly ? 6 : frequency.tolerance;
          while (cursor < rows.length &&
              rows[cursor].day.difference(due).inDays > tolerance) {
            cursor++;
          }
          StatementEntry? choice;
          var bestCost = double.infinity;
          for (var i = cursor; i < rows.length; i++) {
            final e = rows[i];
            final lag = e.day.difference(due).inDays;
            if (lag < -tolerance) break;
            if (used.contains(e.id)) continue;
            final delta = (e.pence - head.pence).abs() / head.pence.abs();
            if (delta > 0.15 &&
                !(frequency == Frequency.monthly &&
                    lag.abs() <= 3 &&
                    delta <= 0.5 &&
                    rows.length <= 16)) {
              continue;
            }
            final cost = lag.abs() + delta * 40;
            if (cost < bestCost) {
              choice = e;
              bestCost = cost;
            }
          }
          if (choice == null) {
            if (gap) break;
            gap = true;
          } else {
            matched.add(choice);
          }
        }
        if (matched.length < 3 ||
            (best != null && best.history.length >= matched.length)) {
          continue;
        }
        // Ignore coincidental spacing in frequent day-to-day purchases.
        final inPeriod = rows
            .skip(index)
            .takeWhile((e) => !e.day.isBefore(matched.last.day))
            .where((e) =>
                (e.pence - head.pence).abs() * 100 <= head.pence.abs() * 15)
            .length;
        if (inPeriod > matched.length + max(1, matched.length ~/ 4)) continue;
        if (rows.length > 20 &&
            matched.length < 4 &&
            matched.any((e) => e.pence != head.pence)) {
          continue;
        }
        best = Series(account, frequency, matched, head.day.day);
      }
      if (best != null) {
        used.addAll(best.history.map((e) => e.id));
        yield best;
      }
    }
  }
}
