import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'bank_feeds.dart';
import 'statement.dart';
import 'workspace.dart';

typedef FetchStarling = Future<Json> Function(
    String route, Map<String, String> query);
typedef ChooseStarlingAccount = int? Function(List<String> names);

String _timestamp(DateTime time) =>
    DateTime.fromMillisecondsSinceEpoch(time.millisecondsSinceEpoch,
            isUtc: true)
        .toIso8601String();

class StarlingRequestFailed extends HttpException {
  StarlingRequestFailed(this.status, String route)
      : super('Starling returned HTTP $status during ${_stage(route)}.');
  final int status;

  static String _stage(String route) {
    if (route.endsWith('/spaces')) return 'Space retrieval';
    if (route == 'accounts') return 'account listing';
    if (route.endsWith('/balance')) return 'balance retrieval';
    if (route.endsWith('/transactions-between')) {
      return 'dated transaction retrieval';
    }
    if (route.startsWith('feed/')) return 'transaction changes retrieval';
    return 'permission verification';
  }
}

Future<List<Json>> _activity(FetchStarling fetch, String route, DateTime now,
    DateTime? cursor, void Function(String)? progress) async {
  // Keep the initial cursor inside a year, including account selection time.
  final start = cursor ?? now.subtract(const Duration(days: 364));
  try {
    final data = await fetch(route, {'changesSince': _timestamp(start)});
    return (data['feedItems'] as List<dynamic>).cast<Json>();
  } on StarlingRequestFailed catch (e) {
    // A transaction-date query cannot replace a saved change cursor.
    if (e.status != 400 || cursor != null) rethrow;
  }
  progress?.call(
      'Starling declined the initial date query (HTTP 400). Reading 28-day transaction ranges...');
  final items = <String, Json>{};
  var end = now;
  while (end.isAfter(start)) {
    final earlier = end.subtract(const Duration(days: 28));
    final from = earlier.isBefore(start) ? start : earlier;
    final data = await fetch('$route/transactions-between', {
      'minTransactionTimestamp': _timestamp(from),
      'maxTransactionTimestamp': _timestamp(end)
    });
    for (final item in (data['feedItems'] as List<dynamic>).cast<Json>()) {
      final id = item['feedItemUid'] as String;
      // Adjacent ranges can both include an item on the boundary.
      if (items.containsKey(id) && jsonEncode(items[id]) != jsonEncode(item)) {
        throw const FormatException('Inconsistent Starling activity.');
      }
      items[id] = item;
    }
    end = from;
  }
  return items.values.toList();
}

class BillsQuery {
  BillsQuery(this.payee, {this.series, this.cursor}) : allPayments = false;
  BillsQuery.all({this.payee = '', this.series, this.cursor, this.space})
      : allPayments = true;
  final bool allPayments;
  String? space;
  final matchingDebits = <String>{};
  final String payee;
  final DateTime? cursor;
  String? series;

  String fingerprint(String uid, String space, String reference) => sha256
      .convert(utf8.encode(jsonEncode([uid, space, payee, reference])))
      .toString();
}

bool _internal(Json item) =>
    const {'INTERNAL_TRANSFER', 'SPACE_TRANSFER', 'SAVINGS_SPACE_TRANSFER'}
        .contains(item['source']) ||
    item['counterPartyType'] == 'SPACE' ||
    item['spendingCategory'] == 'INTERNAL_TRANSFER';

/// Keep the Bills cursor independent and bind subsequent reads to the same Space.
Future<List<Json>> _billDebits(FetchStarling fetch, String uid, DateTime now,
    BillsQuery query, void Function(String)? progress) async {
  final data = await fetch('account/$uid/spaces', {});
  final spaces = [
    for (final key in ['savingsGoals', 'spendingSpaces', 'spaces'])
      ...((data[key] as List?) ?? []).cast<Json>()
  ];
  final bills = spaces
      .where((s) => (s['name'] as String?)?.trim().toLowerCase() == 'bills')
      .toList();
  if (bills.length != 1) {
    progress?.call(
        'Expected one Bills Space. Found ${bills.length} in ${spaces.length} Spaces.');
    throw const FormatException();
  }
  final space = bills.single;
  final id =
      space['spaceUid'] ?? space['savingsGoalUid'] ?? space['spendingSpaceUid'];
  if (id is! String || id.isEmpty) throw const FormatException();
  final spaceKey =
      sha256.convert(utf8.encode(jsonEncode([uid, id]))).toString();
  if (query.space != null && query.space != spaceKey) {
    throw const FormatException('Bills Space mapping changed.');
  }
  query.space = spaceKey;
  query.matchingDebits.clear();
  final activity = await _activity(
      fetch,
      'feed/account/$uid/category/${Uri.encodeComponent(id)}',
      now,
      query.cursor,
      progress);
  String normalize(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (query.allPayments) {
    final selected = <Json>[];
    final counts = <String, int>{};
    for (final item in activity) {
      final source = item['source'] as String? ?? 'UNKNOWN';
      final direction = item['direction'];
      final internal = _internal(item);
      final key =
          '$direction $source ${item["status"]}${internal ? " (transfer)" : ""}';
      counts[key] = (counts[key] ?? 0) + 1;
      if (internal || (direction == 'IN' && !source.contains('REFUND'))) {
        continue;
      }
      final ref = item['reference'];
      if (source == 'DIRECT_DEBIT' &&
          direction == 'OUT' &&
          query.series != null &&
          ref is String &&
          ref.trim().isNotEmpty &&
          normalize(item['counterPartyName'] as String? ?? '') ==
              normalize(query.payee) &&
          query.fingerprint(uid, id, ref) == query.series) {
        query.matchingDebits.add(item['feedItemUid'] as String);
      }
      selected.add(item);
    }
    progress?.call('Bills activity counts: $counts');
    return selected;
  }
  final rows = activity
      .where((item) =>
          normalize(item['counterPartyName'] as String? ?? '') ==
              normalize(query.payee) &&
          item['source'] == 'DIRECT_DEBIT' &&
          item['direction'] == 'OUT' &&
          item['status'] == 'SETTLED')
      .toList();
  final selected = <Json>[];
  final requested = query.series;
  final found = <String>{};
  for (final row in rows) {
    final ref = row['reference'];
    if (ref is! String || ref.trim().isEmpty) throw const FormatException();
    final key = query.fingerprint(uid, id, ref);
    if (requested != null && requested != key) continue;
    found.add(key);
    selected.add(row);
  }
  progress?.call(
      'Bills Space matched ${selected.length} settled direct debits across ${found.length} references.');
  if (requested == null) {
    if (found.length != 1) throw const FormatException();
    query.series = found.single;
  }
  return selected;
}

Future<List<BankFeed>> starlingChanges(
    FetchStarling fetch, String provider, DateTime now,
    {bool includeBalance = false,
    BillsQuery? billsPayee,
    ChooseStarlingAccount? chooseAccount,
    void Function(String)? progress,
    Map<String, DateTime> since = const {}}) async {
  if (billsPayee != null &&
      ((!billsPayee.allPayments && billsPayee.payee.trim().isEmpty) ||
          since.length != 1 ||
          chooseAccount != null ||
          includeBalance)) {
    throw const FormatException();
  }
  final response = await fetch('accounts', {});
  final feeds = <BankFeed>[];
  var accounts = (response['accounts'] as List<dynamic>)
      .cast<Json>()
      .where((a) => a['currency'] == 'GBP')
      .toList();
  if (chooseAccount != null && accounts.isNotEmpty) {
    final selected = chooseAccount(
        accounts.map((a) => a['name'] as String? ?? 'Starling GBP').toList());
    if (selected == null) return feeds;
    accounts = [accounts[selected]];
  }
  for (final a in accounts) {
    final uid = Uri.encodeComponent(a['accountUid'] as String);
    final fingerprint = sha256.convert(utf8.encode(uid)).toString();
    if (since.isNotEmpty && !since.containsKey(fingerprint)) continue;
    final category = Uri.encodeComponent(
        (a['defaultCategory'] ?? a['defaultCategoryUid']) as String);
    BalancePoint? balance;
    if (includeBalance) {
      progress?.call('Requesting the selected account balance...');
      final raw = await fetch('accounts/$uid/balance', {});
      int amount(String key) {
        final item = raw[key];
        if (item is! Json ||
            item['currency'] != 'GBP' ||
            item['minorUnits'] is! int) {
          throw const FormatException('Expected a GBP balance.');
        }
        return item['minorUnits'] as int;
      }

      balance = BalancePoint(
          now,
          amount('clearedBalance'),
          raw['effectiveBalance'] == null ? null : amount('effectiveBalance'),
          provider);
    }
    final route = 'feed/account/$uid/category/$category';
    progress?.call('Requesting transaction history...');
    final activity = billsPayee == null
        ? await _activity(
            fetch, route, now.toUtc(), since[fingerprint], progress)
        : await _billDebits(fetch, uid, now.toUtc(), billsPayee, progress);
    final rows = <FeedRow>[];
    for (final item in activity) {
      final value = item['amount'] as Json;
      if (value['currency'] != 'GBP' ||
          !{'IN', 'OUT'}.contains(item['direction'])) {
        throw const FormatException('Unexpected currency or direction.');
      }
      final amount = (value['minorUnits'] as int).abs() *
          (item['direction'] == 'IN' ? 1 : -1);
      final status = switch (item['status']) {
        'SETTLED' => 'settled',
        'UPCOMING' || 'PENDING' || 'RETRYING' => 'pending',
        'REVERSED' ||
        'DECLINED' ||
        'CANCELLED' ||
        'UPCOMING_CANCELLED' ||
        'ACCOUNT_CHECK' ||
        'REFUNDED' =>
          'reversed',
        _ => throw const FormatException('Unsupported Starling status.'),
      };
      final source = item['source'] as String? ?? '';
      final category = (item['spendingCategory'] as String? ?? 'Uncategorised')
          .replaceAll('_', ' ');
      final date = DateTime.parse(item['transactionTime'] as String).toUtc();
      rows.add(FeedRow(
          item['feedItemUid'] as String,
          StatementEntry(
              DateTime.utc(date.year, date.month, date.day),
              item['counterPartyName'] as String? ?? 'Unknown',
              billsPayee != null &&
                      (!billsPayee.allPayments ||
                          billsPayee.matchingDebits
                              .contains(item['feedItemUid']))
                  ? 'Bills Space · Direct debit'
                  : category,
              amount,
              _internal(item) || category == 'INTERNAL TRANSFER',
              refund: amount > 0 && source.contains('REFUND')),
          status));
    }
    feeds.add(BankFeed(provider, fingerprint,
        a['name'] as String? ?? 'Starling GBP', rows, now,
        balance: balance));
  }
  return feeds;
}

class StarlingAccessDenied extends HttpException {
  StarlingAccessDenied(super.message);
}

Future<StarlingAccessDenied> explainStarlingDenial(
    String route, FetchStarling fetch,
    {required bool includeBalance}) async {
  final requiredScope = route.endsWith('/spaces')
      ? 'space:read'
      : route == 'accounts'
          ? 'account-list:read'
          : route.endsWith('/balance')
              ? 'balance:read'
              : 'transaction:read';
  final expected = {
    if (route.endsWith('/spaces')) 'space:read',
    'account-list:read',
    if (includeBalance) 'balance:read',
    'transaction:read'
  };
  final reason =
      'Starling returned HTTP 403 on the request requiring $requiredScope.';
  try {
    final scopes = (await fetch('identity/token', {}))['scopes'];
    if (scopes is List && scopes.every((s) => s is String)) {
      final missing = expected.where((s) => !scopes.contains(s)).toList();
      if (missing.isEmpty) {
        return StarlingAccessDenied(
            '$reason The required read scopes are present. Check the linked account in Starling.');
      }
      return StarlingAccessDenied(
          '$reason Missing: ${missing.join(', ')}. Create a new token with only ${expected.join(', ')}.');
    }
  } catch (_) {
    // Preserve the original denial. Never include identity data or bank error text.
  }
  return StarlingAccessDenied(
      '$reason Could not verify scopes. Check the token and linked account in Starling.');
}

Future<List<BankFeed>> fetchOwnerFeed(String token,
        {required bool sandbox,
        BillsQuery? billsPayee,
        bool includeBalance = true,
        ChooseStarlingAccount? chooseAccount,
        void Function(String)? progress,
        Map<String, DateTime> since = const {}}) =>
    withStarling(token,
        sandbox: sandbox,
        includeBalance: includeBalance,
        read: (fetch) => starlingChanges(
            fetch,
            sandbox ? 'Starling Sandbox' : 'Starling Direct',
            DateTime.now().toUtc(),
            billsPayee: billsPayee,
            includeBalance: includeBalance,
            progress: progress,
            chooseAccount: chooseAccount,
            since: since));

Future<T> withStarling<T>(String token,
    {required bool sandbox,
    required bool includeBalance,
    required Future<T> Function(FetchStarling) read}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  final host =
      sandbox ? 'api-sandbox.starlingbank.com' : 'api.starlingbank.com';
  try {
    Future<Json> fetch(String route, Map<String, String> query) async {
      if (route.endsWith('/transactions-between')) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      final request = await client.getUrl(
          Uri.https(host, '/api/v2/$route', query.isEmpty ? null : query));
      request.followRedirects = false;
      request.headers.set('Authorization', 'Bearer $token');
      request.headers.set('User-Agent', 'PayaboOwner/1.0');
      request.headers.set('Accept', 'application/json');
      final result = await request.close().timeout(const Duration(seconds: 30));
      if (result.statusCode == 403 && route != 'identity/token') {
        await result.drain<void>().timeout(const Duration(seconds: 10));
        throw await explainStarlingDenial(route, fetch,
            includeBalance: includeBalance);
      }
      if (result.statusCode != 200) {
        await result.drain<void>().timeout(const Duration(seconds: 10));
        throw StarlingRequestFailed(result.statusCode, route);
      }
      return jsonDecode(await result
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30))) as Json;
    }

    return await read(fetch);
  } finally {
    client.close(force: true);
  }
}
