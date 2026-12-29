import 'bank_feeds.dart';
import 'vault.dart';
import 'workspace.dart';

typedef OwnerFetch = Future<List<BankFeed>> Function(
    Map<String, DateTime> since);

/// The workspace revision read before contacting the bank must still match
/// when committing. A disconnect during the request invalidates the write.
Future<int> syncOwner(Vault vault, String provider, OwnerFetch fetch) async {
  var w = vault.load();
  final revision = vault.revision;
  final mapped = {
    for (final e
        in w.links.entries.where((e) => e.value['provider'] == provider))
      e.value['remote'] as String: e.key
  };
  if (mapped.isEmpty) throw const FormatException('Map an owner feed first.');
  final since = <String, DateTime>{
    for (final e in mapped.entries)
      e.key: DateTime.parse(w.links[e.value]!['synced'] as String)
          .toUtc()
          .subtract(const Duration(days: 2))
  };
  final feeds = await fetch(since);
  if (vault.revision != revision) {
    throw const FormatException('The workspace changed during refresh.');
  }
  final seen = <String>{};
  for (final feed in feeds) {
    final id = mapped[feed.account];
    if (id == null ||
        feed.provider != provider ||
        !seen.add(feed.account) ||
        feed.connection != null) {
      throw const FormatException('Unexpected owner feed.');
    }
    final cutover = isoDay(w.links[id]!['cutover']);
    w = reviewFeed(w, id, feed, cutover).next;
  }
  if (seen.length != mapped.length) {
    throw const FormatException('Missing linked account.');
  }
  vault.save(w);
  return feeds.length;
}
