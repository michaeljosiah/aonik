import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'statement.dart';
import 'windows_statement_store.dart';
import 'workspace.dart';

String _ref(String value) => sha256.convert(utf8.encode(value)).toString();

class FeedRow {
  const FeedRow(this.reference, this.entry, this.status);
  final String reference;
  final StatementEntry entry;
  final String status;
  Json toJson() =>
      {'ref': reference, 'entry': entry.toJson(), 'status': status};
  factory FeedRow.read(Json j) => FeedRow(
      j['ref'] as String,
      StatementEntry.fromJson(j['entry'] as List<dynamic>),
      j['status'] as String);
}

class BankFeed {
  BankFeed(this.provider, this.account, this.name, this.rows, this.asOf,
      {this.connection, this.balance});
  final BalancePoint? balance;
  final String provider, account, name;
  final List<FeedRow> rows;
  final DateTime asOf;
  final String? connection;
  String get key => _ref(jsonEncode([provider, account]));

  Json toJson() => {
        'provider': provider,
        if (balance != null) 'balance': balance!.toJson(),
        'account': account,
        'name': name,
        'rows': rows.map((r) => r.toJson()).toList(),
        'asOf': asOf.toIso8601String()
      };
  factory BankFeed.privateFile(Json j) {
    final source = j['provider'] as String;
    if (!{'Starling Direct', 'Starling Sandbox', 'Starling Demo'}
        .contains(source)) {
      throw const FormatException('Unknown source.');
    }
    return BankFeed(
        source,
        j['account'] as String,
        j['name'] as String,
        (j['rows'] as List<dynamic>).cast<Json>().map(FeedRow.read).toList(),
        DateTime.parse(j['asOf'] as String),
        balance: j['balance'] == null
            ? null
            : BalancePoint.read(j['balance'] as Json));
  }
}

Future<List<BankFeed>> readOwnerFeed(File file) async {
  try {
    final bytes = protectWindowsData(await file.readAsBytes(), protect: false);
    final data = jsonDecode(utf8.decode(bytes)) as Json;
    if (data['version'] != 1) throw const FormatException();
    return (data['accounts'] as List<dynamic>)
        .cast<Json>()
        .map(BankFeed.privateFile)
        .toList();
  } catch (_) {
    throw const FormatException(
        'Choose a Payabo owner feed produced under this Windows profile.');
  }
}

class FeedReview {
  FeedReview(this.next, this.added, this.changed, this.reversed, this.pending,
      this.excluded);
  final Workspace next;
  final int added, changed, reversed, pending, excluded;
}

/// Feed records are identified independently of their posting date or amount.
/// A cutover replaces the old source for a suffix of an account, never manual rows.
FeedReview reviewFeed(
    Workspace current, String account, BankFeed feed, DateTime cutover,
    {bool billsSpace = false}) {
  if (!current.accounts.containsKey(account) ||
      !current.profile(account).type.cash ||
      current.isSpace(account)) {
    throw const FormatException('Choose a local account.');
  }
  final active = current.links[account];
  if (active != null && active['key'] != feed.key) {
    throw const FormatException(
        'Disconnect the current bank feed before switching.');
  }
  if (active != null &&
      (DateTime.parse(active['synced'] as String).isAfter(feed.asOf) ||
          active['cutover'] != dateKey(cutover))) {
    throw const FormatException(
        'This feed is older than the current import or uses another cutover.');
  }
  if (current.links.entries
          .any((l) => l.key != account && l.value['key'] == feed.key) ||
      current.postings.values.any((p) =>
          p.account != account &&
          p.remote?.startsWith('${feed.key}:') == true)) {
    throw const FormatException(
        'This feed is already mapped to another local account.');
  }
  final w = current.copy();
  if (feed.balance case final point?) {
    if (point.source != feed.provider ||
        !point.at.isAtSameMomentAs(feed.asOf)) {
      throw const FormatException('Unexpected balance observation.');
    }
    w.observe(account, point);
  }
  final known = <String, Posting>{};
  var added = 0, changed = 0, reversed = 0, pending = 0, excluded = 0;
  for (final p in w.postings.values.where((p) => p.account == account)) {
    if (p.remote?.startsWith('${feed.key}:') == true) known[p.remote!] = p;
    if (!p.original.day.isBefore(cutover) &&
        p.source != 'Manual' &&
        !p.excluded &&
        p.remote?.startsWith('${feed.key}:') != true) {
      p.excluded = true;
      excluded++;
    }
  }
  final ids = <String>{};
  final batch = newId();
  final source = billsSpace ? 'Starling Direct · Bills Space' : feed.provider;
  final book = CategoryRuleBook(w);
  final settled = <Posting>[];
  for (final r in feed.rows) {
    if (r.reference.isEmpty ||
        !ids.add(r.reference) ||
        !{'pending', 'settled', 'reversed'}.contains(r.status)) {
      throw const FormatException(
          'The bank returned inconsistent activity. Refresh the feed.');
    }
    final key = '${feed.key}:${_ref(r.reference)}';
    final old = known[key];
    if (r.entry.day.isBefore(cutover) && old == null) continue;
    if (r.status == 'pending') pending++;
    if (old == null) {
      final post = Posting(account, source, r.entry,
          remote: key, status: r.status, batch: batch);
      book.apply(post);
      w.postings[post.id] = post;
      if (post.active) settled.add(post);
      added++;
    } else {
      final hide = r.entry.day.isBefore(cutover);
      if (old.status != r.status ||
          old.excluded != hide ||
          jsonEncode(old.original) != jsonEncode(r.entry)) {
        if (r.status == 'reversed') {
          reversed++;
        } else {
          changed++;
        }
        final settling = old.status == 'pending' && r.status == 'settled';
        final reconsider = old.autoRule != null &&
            (!CategoryRule.sameInputs(old.original, r.entry) ||
                (old.autoRule!.startsWith('context:') &&
                    old.original.day != r.entry.day));
        if (reconsider) {
          old.autoRule = null;
          old.prediction = null;
          old.predictedKind = null;
          old.kind = null;
          old.override = null;
        }
        old.status = r.status;
        old.original = r.entry;
        old.excluded = hide;
        if (settling || reconsider) book.apply(old);
        if (settling) settled.add(old);
      }
    }
    known.remove(key);
  }
  // Plaid desktop fetches the full authoritative AONIK account, while
  // Starling sends changes including explicit reversal events.
  if (feed.connection != null) {
    for (final p in known.values
        .where((p) => p.active && !p.original.day.isBefore(cutover))) {
      p.status = 'reversed';
      reversed++;
    }
  }
  w.applyMobileRules(settled);
  if (added + changed + reversed + excluded > 0) {
    w.batches.add({
      'id': batch,
      'account': account,
      'date': stamp(),
      'source': source,
      if (billsSpace) 'billsSpace': true,
      'count': added,
      'skipped': 0,
      'changed': changed,
      'reversed': reversed,
      'excluded': excluded
    });
  }
  w.links[account] = {
    if (active?['spaceSync'] != null) 'spaceSync': active!['spaceSync'],
    if (active?['billsDebit'] != null) 'billsDebit': active!['billsDebit'],
    'provider': feed.provider,
    'name': feed.name,
    'key': feed.key,
    'remote': feed.account,
    'connection': feed.connection,
    'cutover': dateKey(cutover),
    'synced': feed.asOf.toUtc().toIso8601String()
  };
  return FeedReview(w, added, changed, reversed, pending, excluded);
}

/// Only a known Space item can change status here. Never advance the main
/// account cursor, replace its balance, or edit another source's postings.
FeedReview reviewSpaceFeed(Workspace w, String account, BankFeed feed,
    {bool allPayments = false}) {
  final link = w.links[account];
  if (link == null ||
      feed.provider != 'Starling Direct' ||
      link['key'] != feed.key ||
      feed.connection != null ||
      feed.balance != null ||
      feed.rows.any((r) =>
          r.entry.transfer ||
          (r.entry.pence >= 0 && !r.entry.refund) ||
          (!allPayments && (r.status != 'settled' || r.entry.refund)))) {
    throw const FormatException();
  }
  final scoped = BankFeed(feed.provider, feed.account, link['name'] as String,
      feed.rows, DateTime.parse(link['synced'] as String));
  final review =
      reviewFeed(w, account, scoped, isoDay(link['cutover']), billsSpace: true);
  if (review.excluded != 0 ||
      (!allPayments && review.changed + review.reversed != 0)) {
    throw const FormatException();
  }
  final batches = {
    for (final b in w.batches)
      if (b['account'] == account &&
          (b['billsReview'] != null || b['billsSpace'] == true))
        b['id'] as String
  };
  String identity(Posting p) => jsonEncode([
        dateKey(p.original.day),
        normalise(p.original.merchant),
        p.original.pence
      ]);
  final others = <String>{};
  for (final p in w.postings.values.where((p) => p.account == account)) {
    if (allPayments && batches.contains(p.batch)) continue;
    final next = review.next.postings[p.id]!;
    if (next.status != p.status ||
        next.excluded != p.excluded ||
        jsonEncode(next.original) != jsonEncode(p.original)) {
      throw const FormatException('Unexpected change outside the Bills Space.');
    }
    if (p.active) others.add(identity(p));
  }
  for (final p in review.next.postings.values
      .where((p) => p.account == account && p.active)) {
    final isNew = !w.postings.containsKey(p.id);
    if ((isNew || (allPayments && batches.contains(p.batch))) &&
        others.contains(identity(p))) {
      throw const FormatException('Possible duplicate bill.');
    }
    if (!allPayments && isNew) others.add(identity(p));
  }
  review.next.links[account] = Map.of(link);
  return review;
}
