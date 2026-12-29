import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'bank_feeds.dart';
import 'owner_sync.dart';
import 'starling_owner.dart';
import 'starling_spaces.dart';
import 'vault.dart';
import 'windows_statement_store.dart';
import 'workspace.dart';

/// Only the separately distributed owner helper handles bank credentials.
class DailySync {
  DailySync(this.directory);
  factory DailySync.local() =>
      DailySync(WindowsStatementStore.local().file.parent);
  final Directory directory;
  File get _key => File(path.join(directory.path, 'starling-daily.dpapi'));
  File get _status => File(path.join(directory.path, 'starling-daily.status'));
  bool get enabled => _key.existsSync();
  String get status {
    if (!enabled) return 'Off';
    try {
      return switch (_status.readAsStringSync()) {
        'ok' => 'Last refresh succeeded',
        'failed' =>
          'Refresh failed · check your connection or replace the token',
        _ => 'Check schedule'
      };
    } catch (_) {
      return 'Check schedule';
    }
  }

  static (String, String) mapping(Workspace w) {
    final link = w.links.entries
        .where((e) => e.value['provider'] == 'Starling Direct')
        .single;
    return (link.key, link.value['remote'] as String);
  }

  Future<void> configure(Vault db, String token, OwnerFetch fetch,
      Future<void> Function() register) async {
    if (token.isEmpty || token.contains(RegExp(r'\s'))) {
      throw const FormatException();
    }
    final (account, remote) = mapping(db.load());
    await syncOwner(db, 'Starling Direct', (since) {
      if (since.length != 1 || since.keys.single != remote) {
        throw const FormatException();
      }
      return fetch(since);
    });
    if (mapping(db.load()) != (account, remote)) throw const FormatException();
    final tmp = File('${_key.path}.${newId()}');
    try {
      final raw = utf8.encode(jsonEncode([account, remote, token]));
      try {
        tmp.writeAsBytesSync(protectWindowsData(raw, protect: true),
            flush: true);
      } finally {
        raw.fillRange(0, raw.length, 0);
      }
      await register();
      tmp.renameSync(_key.path);
      _status.writeAsStringSync('ok');
    } finally {
      if (tmp.existsSync()) tmp.deleteSync();
    }
  }

  void forget() {
    if (enabled) _key.deleteSync();
    if (_status.existsSync()) _status.deleteSync();
  }

  BillsQuery paymentsQuery(Vault db) {
    final w = db.load();
    final (account, _) = mapping(w);
    final config = w.links[account]!['billsDebit'] as Json?;
    return BillsQuery.all(
        payee: config?['payee'] as String? ?? '',
        series: config?['series'] as String?,
        space: config?['space'] as String?);
  }

  Future<FeedReview> reviewBills(
      Vault db, BillsQuery query, void Function(String) progress,
      {String? approvedDigest, bool recurring = false}) async {
    final w = db.load();
    final revision = db.revision;
    final (account, remote) = mapping(w);
    final result = await _linkedFetch(
            db,
            (token) => (since) => fetchOwnerFeed(token,
                sandbox: false,
                includeBalance: false,
                since: since,
                billsPayee: query,
                progress: progress))(
        {remote: DateTime.parse(w.links[account]!['synced'] as String)});
    if (result.length != 1 ||
        result.single.account != remote ||
        db.revision != revision ||
        db.needsRefresh) {
      throw const FormatException();
    }
    final feed = result.single;
    final review =
        reviewSpaceFeed(w, account, feed, allPayments: query.allPayments);
    final rows = feed.rows.toList()
      ..sort((a, b) => a.reference.compareTo(b.reference));
    final digest = sha256
        .convert(utf8.encode(jsonEncode([
          account,
          remote,
          revision,
          query.series,
          query.space,
          query.allPayments,
          recurring,
          rows.map((r) => r.toJson()).toList()
        ])))
        .toString();
    if (query.allPayments) {
      final settled =
          rows.where((r) => r.status == 'settled' && r.entry.pence < 0);
      final total = settled.fold<int>(0, (sum, r) => sum + r.entry.pence);
      final batches = {
        for (final b in review.next.batches)
          if (b['billsSpace'] == true || b['billsReview'] != null) b['id']
      };
      final posts = review.next.postings.values.where((p) =>
          p.account == account &&
          batches.contains(p.batch) &&
          p.active &&
          p.original.pence < 0);
      final held = posts.where((p) => review.next.view(p).held);
      final transfers = posts.where((p) => review.next.view(p).transfer);
      progress('Bank: ${settled.length} settled debits, $total pence. '
          'Payabo: ${posts.length} settled debits, ${posts.fold<int>(0, (sum, p) => sum + p.original.pence)} pence, '
          '${held.length} held, ${transfers.length} classified transfers. '
          '${query.matchingDebits.length} matched the selected direct debit. '
          '${review.changed} changed, ${review.reversed} reversed, ${review.pending} pending.');
    } else {
      for (final row in review.next.postings.values
          .where((p) => !w.postings.containsKey(p.id))) {
        progress(
            '${dateKey(row.original.day)} ${query.payee} ${row.original.pence} pence');
      }
    }
    progress('${review.added} new. Review ID $digest');
    if (approvedDigest != null) {
      if (digest != approvedDigest ||
          query.space == null ||
          (!query.allPayments &&
              (review.added == 0 ||
                  query.series == null ||
                  review.added != rows.length))) {
        throw const FormatException();
      }
      if (recurring) {
        review.next.links[account]!['billsDebit'] = {
          'allPayments': query.allPayments,
          'space': query.space,
          'payee': query.payee,
          'series': query.series,
          'synced': feed.asOf.toUtc().toIso8601String()
        };
      }
      if (review.next.batches.length > w.batches.length) {
        review.next.batches.last['billsReview'] = digest;
      }
      db.save(review.next);
      progress('Saved verified Bills Space transactions.');
    }
    return review;
  }

  OwnerFetch _linkedFetch(Vault db, OwnerFetch Function(String) fetch) {
    if (!enabled) throw const FormatException();
    final encrypted = _key.readAsBytesSync();
    final raw = protectWindowsData(encrypted, protect: false);
    late List<String> saved;
    try {
      saved = (jsonDecode(utf8.decode(raw)) as List).cast<String>();
    } finally {
      raw.fillRange(0, raw.length, 0);
    }
    if (mapping(db.load()) != (saved[0], saved[1])) {
      throw const FormatException();
    }
    return (since) async {
      if (since.length != 1 || since.keys.single != saved[1]) {
        throw const FormatException();
      }
      final result = await fetch(saved[2])(since);
      if (!enabled ||
          base64Encode(encrypted) != base64Encode(_key.readAsBytesSync())) {
        throw const FormatException();
      }
      return result;
    };
  }

  Future<T> readSpaces<T>(
      Vault db, T Function(Json balance, Json spaces) parse) async {
    final (account, remote) = mapping(db.load());
    final revision = db.revision;
    late T value;
    await _linkedFetch(
        db,
        (token) => (since) async {
              value = await withStarling(token,
                  sandbox: false, includeBalance: true, read: (fetch) async {
                final response = await fetch('accounts', {});
                final uid = (response['accounts'] as List)
                    .cast<Json>()
                    .where((a) => a['currency'] == 'GBP')
                    .map((a) => Uri.encodeComponent(a['accountUid'] as String))
                    .singleWhere((id) =>
                        sha256.convert(utf8.encode(id)).toString() == remote);
                return parse(await fetch('accounts/$uid/balance', {}),
                    await fetch('account/$uid/spaces', {}));
              });
              return <BankFeed>[];
            })({remote: DateTime.now().toUtc()});
    if (db.revision != revision ||
        db.needsRefresh ||
        mapping(db.load()) != (account, remote)) {
      throw const FormatException();
    }
    return value;
  }

  Future<void> refreshSpaces(Vault db,
      {bool enable = false,
      Future<StarlingSpaces> Function()? fetchSpaces}) async {
    final w = db.load();
    final (account, _) = mapping(w);
    if (!enable && w.links[account]?['spaceSync']?['enabled'] != true) return;
    final revision = db.revision;
    final snapshot = await (fetchSpaces?.call() ??
        readSpaces(
            db,
            (balance, spaces) =>
                StarlingSpaces.read(balance, spaces, DateTime.now().toUtc())));
    if (db.revision != revision || db.needsRefresh) {
      throw const FormatException('Workspace changed.');
    }
    db.save(snapshot.apply(w, account, enable: enable));
  }

  void stopBills(Vault db) {
    final w = db.load();
    final (account, _) = mapping(w);
    final link = w.links[account]!;
    if (link.remove('billsDebit') != null) db.save(w);
  }

  Future<void> refresh(Vault db, OwnerFetch Function(String) fetch,
          {OwnerFetch Function(String, BillsQuery)? fetchBills,
          Future<StarlingSpaces> Function()? fetchSpaces}) =>
      db.withInsightRefresh(() async {
        try {
          await syncOwner(db, 'Starling Direct', _linkedFetch(db, fetch));
          final w = db.load();
          final (account, remote) = mapping(w);
          final config = w.links[account]!['billsDebit'] as Json?;
          try {
            if (config != null) {
              final revision = db.revision;
              final series = config['series'] as String?;
              final all = config['allPayments'] == true;
              final hash = RegExp(r'^[a-f0-9]{64}$');
              if ((all && !hash.hasMatch(config['space'] as String? ?? '')) ||
                  ((!all || series != null) && !hash.hasMatch(series ?? ''))) {
                throw const FormatException();
              }
              final cursor = DateTime.parse(config['synced'] as String);
              final from = cursor.subtract(const Duration(days: 2));
              final query = all
                  ? BillsQuery.all(
                      payee: config['payee'] as String,
                      series: series,
                      space: config['space'] as String,
                      cursor: from)
                  : BillsQuery(config['payee'] as String,
                      series: series, cursor: from);
              final feeds = await _linkedFetch(
                  db,
                  (token) =>
                      fetchBills?.call(token, query) ??
                      (since) => fetchOwnerFeed(token,
                          sandbox: false,
                          includeBalance: false,
                          billsPayee: query,
                          since: since))({remote: cursor});
              if (feeds.length != 1 ||
                  feeds.single.account != remote ||
                  feeds.single.asOf.isBefore(cursor) ||
                  db.revision != revision ||
                  db.needsRefresh) {
                throw const FormatException();
              }
              final review =
                  reviewSpaceFeed(w, account, feeds.single, allPayments: all);
              review.next.links[account]!['billsDebit'] = {
                ...config,
                'synced': feeds.single.asOf.toUtc().toIso8601String()
              };
              db.save(review.next);
            }
          } finally {
            await refreshSpaces(db, fetchSpaces: fetchSpaces);
          }
          _status.writeAsStringSync('ok');
        } catch (_) {
          if (enabled) _status.writeAsStringSync('failed');
          rethrow;
        }
      });
}
