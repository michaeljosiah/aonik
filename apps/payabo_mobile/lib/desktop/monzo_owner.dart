import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'bank_feeds.dart';
import 'statement.dart';
import 'workspace.dart';

typedef MonzoGet = Future<Json> Function(
    String route, Map<String, String> params);
const monzoProvider = 'Monzo Direct';

class MonzoRequestError implements Exception {
  const MonzoRequestError(this.status, this.route);
  final int status;
  final String route;
}

class MonzoOwner {
  MonzoOwner(this.get);
  final MonzoGet get;

  Future<List<({String id, String label})>> accounts() async {
    final response = await get('accounts', {});
    final found = <String, String>{};
    for (final a in (response['accounts'] as List).cast<Json>()) {
      if (a['closed'] == true ||
          (a['currency'] ?? 'GBP') != 'GBP' ||
          !const {'uk_retail', 'uk_retail_joint'}
              .contains(a['type'] ?? a['account_type'] ?? 'uk_retail')) {
        continue;
      }
      final id = a['id'] as String;
      if (id.isEmpty || found.containsKey(id)) {
        throw const FormatException();
      }
      final joint = (a['type'] ?? a['account_type']) == 'uk_retail_joint';
      found[id] =
          '${joint ? "Joint" : "Personal"} · ${_text(a["description"]) ?? "Monzo"}';
    }
    return [for (final e in found.entries) (id: e.key, label: e.value)];
  }

  static String? _text(Object? value) {
    if (value is! String) return null;
    final s = value
        .replaceAll(
            RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]'), ' ')
        .trim();
    if (s.isEmpty) return null;
    return String.fromCharCodes(s.runes.take(140));
  }

  Future<BankFeed> snapshot(String account, DateTime asOf) async {
    if (account.isEmpty) throw const FormatException();
    final response = await get('balance', {'account_id': account});
    final available = response['balance'];
    if (response['currency'] != 'GBP' ||
        (response['account_id'] ?? account) != account ||
        available is! int ||
        available < -999999999999 ||
        available > 999999999999) {
      throw const FormatException('Unexpected Monzo balance.');
    }
    // Monzo only supplies an available figure for the main account.
    // total_balance would fold separate Pots into this account.
    final at = asOf.toUtc();
    return BankFeed(monzoProvider,
        sha256.convert(utf8.encode(account)).toString(), 'Monzo', [], at,
        balance: BalancePoint(at, available, available, monzoProvider));
  }

  Future<BankFeed> activity(
      String account, DateTime from, DateTime until) async {
    final start = from.toUtc(), end = until.toUtc();
    if (account.isEmpty ||
        !end.isAfter(start) ||
        end.difference(start) > const Duration(days: 367)) {
      throw const FormatException();
    }
    final rows = <String, FeedRow>{};
    var requests = 0;
    Future<void> read(DateTime a, DateTime b) async {
      if (++requests > 512) {
        throw const FormatException('Too many pages. Try a shorter period.');
      }
      final result = await get('transactions', {
        'account_id': account,
        'limit': '100',
        'expand[]': 'merchant',
        'since': a.subtract(const Duration(seconds: 1)).toIso8601String(),
        'before': b.toIso8601String(),
      });
      final page = (result['transactions'] as List).cast<Json>();
      // Split a full window irrespective of the provider's sort order.
      if (page.length >= 100) {
        if (b.difference(a).inSeconds < 4) {
          throw const FormatException('Incomplete Monzo page.');
        }
        final mid = a.add(Duration(seconds: b.difference(a).inSeconds ~/ 2));
        await read(a, mid);
        await read(mid, b);
        return;
      }
      for (final item in page) {
        if (item['currency'] != 'GBP' ||
            (item['account_id'] ?? account) != account) {
          throw const FormatException('Unexpected currency or account.');
        }
        final created = DateTime.parse(item['created'] as String).toUtc();
        if (created.isBefore(start) || !created.isBefore(end)) {
          continue;
        }
        final id = item['id'] as String;
        if (id.isEmpty) {
          throw const FormatException();
        }
        final amount = item['amount'] as int;
        final settled = item['settled'];
        final reversed = item['decline_reason'] != null ||
            item['reversed'] == true ||
            item['is_reverted'] == true ||
            item['reverted'] == true;
        final status = reversed || amount == 0
            ? 'reversed'
            : settled == null || settled == ''
                ? 'pending'
                : 'settled';
        if (status == 'settled') {
          DateTime.parse(settled as String);
        }
        final merchant = item['merchant'], party = item['counterparty'];
        final name = (merchant is Json ? _text(merchant['name']) : null) ??
            (party is Json ? _text(party['name']) : null) ??
            _text(item['description']) ??
            'Unknown';
        final category =
            (_text(item['category']) ?? 'Uncategorised').replaceAll('_', ' ');
        final pot = item['scheme'] == 'uk_pot_transfer';
        final entry = StatementEntry(
            calendarDay(created), name, category, amount, pot,
            refund: amount > 0 && item['is_refund'] == true);
        final row = FeedRow(id, entry, status);
        if (rows.containsKey(id) && jsonEncode(rows[id]) != jsonEncode(row)) {
          throw const FormatException('Conflicting transaction records.');
        }
        rows[id] = row;
      }
    }

    await read(start, end);
    return BankFeed(
        monzoProvider,
        sha256.convert(utf8.encode(account)).toString(),
        'Monzo',
        rows.values.toList(),
        end);
  }
}

Future<BankFeed?> fetchMonzoOwner(
    String token, DateTime now, int? Function(List<String>) select,
    {int days = 365, bool balanceOnly = false}) async {
  if (token.isEmpty ||
      token.contains(RegExp(r'\s')) ||
      !const {365, 89}.contains(days)) {
    throw const FormatException();
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final owner = MonzoOwner((route, params) async {
      if (!const {'accounts', 'transactions', 'balance'}.contains(route)) {
        throw const FormatException();
      }
      final request =
          await client.getUrl(Uri.https('api.monzo.com', '/$route', params));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw MonzoRequestError(response.statusCode, route);
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        if (bytes.length + chunk.length > 16000000) {
          throw const FormatException();
        }
        bytes.add(chunk);
      }
      return jsonDecode(utf8.decode(bytes.takeBytes())) as Json;
    });
    final accounts = await owner.accounts();
    if (accounts.isEmpty) {
      throw const FormatException('No open GBP accounts.');
    }
    final selected = select(accounts.map((a) => a.label).toList());
    if (selected == null) return null;
    final from = calendarDay(now.toUtc()).subtract(Duration(days: days - 1));
    final id = accounts[selected].id;
    final snapshot = await owner.snapshot(id, DateTime.now().toUtc());
    if (balanceOnly) return snapshot;
    final activity = await owner.activity(id, from, now.toUtc());
    return BankFeed(snapshot.provider, snapshot.account, snapshot.name,
        activity.rows, snapshot.asOf,
        balance: snapshot.balance);
  } finally {
    client.close(force: true);
  }
}

({Workspace next, String account}) reviewMonzoBalance(
    Workspace original, BankFeed feed) {
  final point = feed.balance;
  final linked = original.links.entries.where((l) =>
      l.value['provider'] == monzoProvider && l.value['key'] == feed.key);
  if (linked.length != 1 ||
      feed.provider != monzoProvider ||
      !original.profile(linked.single.key).type.cash ||
      feed.connection != null ||
      feed.rows.isNotEmpty ||
      point == null ||
      point.source != monzoProvider ||
      point.available != point.cleared ||
      !point.at.isAtSameMomentAs(feed.asOf)) {
    throw const FormatException('Select the previously linked Monzo account.');
  }
  final id = linked.single.key;
  final next = original.copy()..observe(id, point);
  return (next: next, account: id);
}

({FeedReview review, String account}) reviewMonzo(
    Workspace original, BankFeed feed, DateTime start) {
  if (feed.provider != monzoProvider ||
      feed.connection != null ||
      (feed.rows.isEmpty && feed.balance == null)) {
    throw const FormatException('No Monzo activity to import.');
  }
  final w = original.copy();
  final linked =
      w.links.entries.where((e) => e.value['key'] == feed.key).firstOrNull;
  final existing = w.postings.values
      .where((p) => p.remote?.startsWith('${feed.key}:') == true)
      .firstOrNull;
  String? id = linked?.key ?? existing?.account;
  if (id == null) {
    var name = 'Monzo';
    for (var n = 2;
        w.accounts.values.any((v) => normalise(v) == normalise(name));
        n++) {
      name = 'Monzo $n';
    }
    id = w.addAccount(name);
  }
  final previous = linked == null ? null : isoDay(linked.value['cutover']);
  var cutover = previous != null && previous.isBefore(start) ? previous : start;
  if (existing != null && linked == null) {
    for (final p in w.postings.values.where((p) =>
        p.account == id && p.remote?.startsWith('${feed.key}:') == true)) {
      if (p.original.day.isBefore(cutover)) cutover = p.original.day;
    }
  }
  // A later full history import can extend a previously short Monzo window.
  if (linked != null) {
    w.links[id]!['cutover'] = dateKey(cutover);
  }
  final review = reviewFeed(w, id, feed, cutover);
  if (review.excluded != 0) {
    throw const FormatException('Review an existing account mapping first.');
  }
  return (review: review, account: id);
}
