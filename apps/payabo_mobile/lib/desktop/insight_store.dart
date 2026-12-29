part of 'vault.dart';

/// Protected local journal, independent of bank imports and portable grants.
class InsightBook {
  InsightBook(this.raw) {
    if (raw['version'] != 1) {
      throw const FormatException('Unsupported insight history.');
    }
  }
  factory InsightBook.empty() => InsightBook({
        'version': 1,
        'generation': 0,
        'settings': <String, dynamic>{},
        'snapshots': <Json>[],
        'events': <Json>[],
        'drafts': <Json>[],
        'shares': <Json>[]
      });
  final Json raw;
  Json get portable => {
        'version': 1,
        'generation': 0,
        'settings': {
          for (final key in ['auto', 'monthly', 'percent', 'minimum'])
            if (settings.containsKey(key)) key: settings[key]
        },
        'snapshots': snapshots,
        'events': events,
        'shares': <Json>[],
        'drafts': [
          for (final d in drafts)
            if (d['status'] == 'Kept' || d['status'] == 'Earlier version')
              {...d}..remove('grant')
        ]
      };
  Json get settings => raw['settings'] as Json;
  List<Json> get snapshots => records(raw['snapshots']);
  List<Json> get events => records(raw['events']);
  List<Json> get drafts => records(raw['drafts']);
  List<Json> get shares => records(raw['shares']);
  Json? latest(String? scope, String month) => snapshots.reversed
      .where((s) => s['scope'] == scope && s['month'] == month)
      .firstOrNull;
  bool current(Json snapshot) =>
      latest(
          snapshot['scope'] as String?, snapshot['month'] as String)?['id'] ==
      snapshot['id'];
  String status(Json s, Json f) {
    final event = events.reversed
        .where((e) =>
            e['id'] == s['id'] &&
            e['key'] == f['key'] &&
            ['Reviewed', 'Resolved'].contains(e['action']))
        .firstOrNull;
    if (event?['action'] == 'Resolved') return 'Resolved';
    if (!current(s)) return 'Earlier version';
    return event?['action'] as String? ??
        ((f['rank'] as int) > 2 ? 'Recorded' : 'Open');
  }

  void event(Json s, Json f, String action, {String actor = 'Owner'}) {
    events.add({
      'id': s['id'],
      'key': f['key'],
      'action': action,
      'at': stamp(),
      'actor': actor
    });
  }

  void configure(Json input) {
    final min = input['minimum'], pct = input['percent'];
    if (min is! int ||
        min < 1 ||
        min > 999999999 ||
        pct is! int ||
        pct < 1 ||
        pct > 1000 ||
        (input['drafts'] == true && input['agent'] is! String)) {
      throw const FormatException(
          'Use 1–1000%, a positive minimum and a paired agent for drafts.');
    }
    settings
      ..clear()
      ..addAll(input);
    shares.clear();
    raw.remove('checked');
  }

  void append(InsightSnapshot snapshot, int revision) {
    final values = snapshot.data;
    final previous =
        latest(values['scope'] as String?, values['month'] as String);
    final hash = snapshot.hash;
    if (previous?['hash'] == hash) return;
    final next = <String, dynamic>{
      ...values,
      'id': newId(),
      'at': stamp(),
      'revision': revision,
      'hash': hash,
      'prior': previous?['id']
    };
    if (previous != null) {
      shares.removeWhere((s) => s['snapshot'] == previous['id']);
      for (final f in records(previous['findings'])) {
        final revised =
            snapshot.findings.where((n) => n['key'] == f['key']).firstOrNull;
        if (values['partial'] == false &&
            (values['warnings'] as List).isEmpty &&
            (f['rank'] as int) < 3 &&
            ((revised == null && ['over', 'each'].contains(f['primary'])) ||
                (revised != null &&
                    revised['primary'] == 'gap' &&
                    revised['metrics']['gap'] == 0))) {
          event(previous, f, 'Resolved', actor: 'Payabo');
        }
        if (revised != null &&
            digestOf(revised) == digestOf(f) &&
            status(previous, f) == 'Reviewed') {
          event(next, revised, 'Reviewed', actor: 'Payabo');
        }
      }
    }
    snapshots.add(next);
  }
}

extension InsightStorage on Vault {
  bool get _hasInsights => _db
      .select(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='insight_state'")
      .isNotEmpty;
  InsightBook get insights {
    if (!_hasInsights) return InsightBook.empty();
    final row =
        _db.select('SELECT payload FROM insight_state WHERE id=1').firstOrNull;
    if (row == null) return InsightBook.empty();
    final bytes =
        protectWindowsData(row['payload'] as Uint8List, protect: false);
    return InsightBook(jsonDecode(utf8.decode(gzip.decode(bytes))) as Json);
  }

  void storeInsights(InsightBook book, String action,
      {Json? grant, String? run}) {
    final generation = book.raw['generation'] as int;
    final payload = protectWindowsData(
        Uint8List.fromList(gzip.encode(utf8
            .encode(jsonEncode({...book.raw, 'generation': generation + 1})))),
        protect: true);
    _atomic(() {
      if (needsRefresh ||
          insights.raw['generation'] != generation ||
          (grant != null &&
              !grants.any((g) => jsonEncode(g) == jsonEncode(grant)))) {
        throw const FormatException(
            'The report or access changed. Refresh and try again.');
      }
      _db.execute(
          'CREATE TABLE IF NOT EXISTS insight_state (id INTEGER PRIMARY KEY, payload BLOB NOT NULL)');
      _db.execute(
          'INSERT OR REPLACE INTO insight_state VALUES(1,?)', [payload]);
      if (action != 'Calculated') {
        _record({
          'time': stamp(),
          'correlation': run ?? newId(),
          'version': 4,
          'client': grant?['client'] ?? 'Payabo',
          'scope': <String>[],
          'tool': 'insights',
          'decision': action,
          'count': 1
        });
      }
    });
    book.raw['generation'] = generation + 1;
  }

  bool validInsightRead(Json grant, InsightBook book) => _atomic(
      () =>
          !needsRefresh &&
          insights.raw['generation'] == book.raw['generation'] &&
          grants.any((g) => jsonEncode(g) == jsonEncode(grant)),
      write: false);

  // Only refresh after a committed save. A failed derived calculation must
  // never cause the user to retry a successful import.
  bool refreshInsights(Workspace workspace,
      {String? scope, String? month, bool manual = false, DateTime? now}) {
    if (workspace.accounts.isEmpty) return true;
    try {
      final day = calendarDay(now ?? DateTime.now());
      final book = insights;
      final check = '$revision/${dateKey(day)}';
      if (!manual &&
          (book.settings['auto'] == false || book.raw['checked'] == check)) {
        return true;
      }
      final thisMonth = monthOf(day);
      final last = monthOf(DateTime.utc(day.year, day.month, 0));
      final scopes = manual
          ? {scope}
          : <String?>{
              null,
              ...book.snapshots
                  .map((s) => s['scope'] as String?)
                  .where(workspace.accounts.containsKey)
            };
      for (final selected in scopes) {
        final calc = InsightCalculator(workspace, selected, day, book.settings);
        final periods = <String>{
          if (!manual)
            ...book.snapshots
                .where((s) => s['scope'] == selected)
                .map((s) => s['month'] as String),
          if (!manual && book.settings['monthly'] != false) last,
          if (!manual) thisMonth,
          if (manual) month ?? thisMonth
        }.toList()
          ..sort();
        for (final m in periods) {
          final start = isoDay('$m-01');
          if (start.isAfter(day)) continue;
          final end = m == thisMonth
              ? day
              : DateTime.utc(start.year, start.month + 1, 0);
          book.append(calc.calculate(end), revision);
          final saved = book.latest(selected, m)!;
          saved['verifiedRevision'] = revision;
          saved['verifiedDate'] = dateKey(day);
        }
      }
      if (!manual) book.raw['checked'] = check;
      book.raw['revision'] = revision;
      storeInsights(book, 'Calculated');
      return true;
    } catch (_) {
      return false;
    }
  }
}
