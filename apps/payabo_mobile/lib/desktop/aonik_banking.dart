import 'dart:convert';
import 'dart:io';

import 'bank_feeds.dart';
import 'statement.dart';
import 'workspace.dart';

typedef ApiCall = Future<Object?> Function(String route, Json? body);

class AonikSession {
  AonikSession(this.base, this.tenant, this.clientId) {
    if (!base.isScheme('https') ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        tenant.isEmpty ||
        clientId.isEmpty) {
      throw const FormatException(
          'Configure the AONIK HTTPS address, tenant and client first.');
    }
  }
  final Uri base;
  final String tenant, clientId;
  String? _token;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);
  void close() {
    _token = null;
    _http.close(force: true);
  }

  Future<void> login(String email, String password) async {
    final payload = await call('/auth/token', {
      'grantType': 'password',
      'clientId': clientId,
      'username': email,
      'password': password,
      'scope': 'openid profile email'
    }) as Json;
    _token = payload['accessToken'] as String?;
    if (_token == null || _token!.isEmpty) {
      throw const FormatException('Sign-in failed.');
    }
  }

  Future<Object?> call(String route, Json? body) async {
    final uri =
        Uri.parse('${base.toString().replaceFirst(RegExp(r"/$"), "")}$route');
    if (uri.origin != base.origin ||
        (_token == null && route != '/auth/token')) {
      throw const FormatException('Sign in again.');
    }
    final request = await _http.openUrl(body == null ? 'GET' : 'POST', uri);
    request.followRedirects = false;
    request.headers.set('X-Tenant-Id', tenant);
    request.headers.set('Accept', 'application/json');
    if (_token != null) request.headers.set('Authorization', 'Bearer $_token');
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close().timeout(const Duration(seconds: 60));
    final payload = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 30));
    if (response.statusCode == 429) {
      throw FormatException(
          'Rate limited. Retry after ${response.headers.value('retry-after') ?? 'a short wait'}.');
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const FormatException(
          'Access unavailable. Check sign-in and Personal Finance permissions.');
    }
    if (response.statusCode == 422) {
      throw const FormatException(
          'Finish the bank authorisation or reconnect before continuing.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const FormatException(
          'AONIK could not complete this request. Try again later.');
    }
    try {
      return payload.isEmpty ? null : jsonDecode(payload);
    } catch (_) {
      throw const FormatException('Invalid AONIK response.');
    }
  }
}

const _links = '/personal-finance/account-links';

class AonikBanking {
  AonikBanking(this.call);
  final ApiCall call;
  Future<List<Json>> providers() async =>
      ((await call('$_links/desktop-providers', null)) as List<dynamic>)
          .cast<Json>();
  Future<List<Json>> connections() async =>
      ((await call(_links, null)) as List<dynamic>)
          .cast<Json>()
          .where((r) => r['provider'] == 'Plaid')
          .toList();
  Future<({String id, Uri url})> start({String? connection}) async {
    final response = await call('$_links/sessions', {
      'provider': 'Plaid',
      'mode': connection == null ? 'connect' : 'update',
      if (connection != null) 'connectionId': connection,
      'countryCode': 'GB',
      'clientName': 'Payabo',
      'hostedLink': true
    }) as Json;
    final url = Uri.parse(response['launchToken'] as String);
    if (!url.isScheme('https') ||
        !url.host.endsWith('.plaid.com') ||
        url.userInfo.isNotEmpty ||
        url.port != 443) {
      throw const FormatException(
          'The server did not return a trusted Plaid link.');
    }
    return (id: response['accountLinkSessionId'] as String, url: url);
  }

  Future<void> finish(String session) async {
    await call('$_links/exchanges',
        {'accountLinkSessionId': session, 'temporaryCode': 'hosted-complete'});
  }

  Future<void> disconnect(String connection) async {
    await call('$_links/${Uri.encodeComponent(connection)}/disconnect', {});
  }

  Future<BankFeed> refresh(
      String connection, String account, String label) async {
    final id = Uri.encodeComponent(connection);
    final status = await call('$_links/$id/transactions/sync', {}) as Json;
    if (status['syncStatus'] != 'TransactionsSyncComplete' ||
        status['transactionsSkipped'] != 0) {
      throw const FormatException(
          'Incomplete bank sync. Check the link and reconnect if required.');
    }
    final rows = <FeedRow>[];
    for (var page = 1;; page++) {
      final list = await call(
          '/personal-finance/transactions?personalAccountId=${Uri.encodeComponent(account)}&page=$page&pageSize=200',
          null) as List<dynamic>;
      for (final row in list.cast<Json>()) {
        if (row['sourceType'] != 'linked_account_sync') continue;
        if (row['personalAccountId'] != account || row['currency'] != 'GBP') {
          throw const FormatException('Unexpected bank account or currency.');
        }
        final amount = parsePence(row['amount'].toString());
        if (amount == null) {
          throw const FormatException('Unsupported GBP amount.');
        }
        final day = DateTime.parse(row['occurredAt'] as String);
        final kind = (row['transactionType'] as String? ?? '').toLowerCase();
        final category = row['category'] as String? ?? 'Uncategorised';
        rows.add(FeedRow(
            row['personalTransactionId'] as String,
            StatementEntry(
                DateTime.utc(day.year, day.month, day.day),
                row['merchant'] as String? ?? 'Unknown',
                category,
                amount,
                kind == 'transfer' ||
                    category.toLowerCase() == 'internal transfer',
                refund: kind == 'refund' || category.toLowerCase() == 'refund'),
            'settled'));
      }
      if (list.length < 200) break;
      if (page >= 500) {
        throw const FormatException(
            'Too many transactions for one desktop refresh.');
      }
    }
    return BankFeed('Plaid', account, label, rows,
        DateTime.parse(status['syncedAt'] as String),
        connection: connection);
  }
}
