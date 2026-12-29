import 'insight_snapshot.dart';
import 'tool_catalog.dart';
import 'tool_reports.dart';
import 'vault.dart';
import 'workspace.dart';

String _policy(Json g) => digestOf([
      g['id'],
      g['accounts'],
      g['patterns'],
      g['balances'],
      g['planning'],
      g['details']
    ]);

const reportKey = 'monthlyReport';

// This projection references an existing calculation. It adds no posting
// identifiers and never changes the saved calculation or its source hash.
Json? reportFinding(Json snapshot) {
  if (snapshot['scope'] != null) return null;
  final flow = snapshot['flow'] as Json;
  if (flow['count'] == 0) return null;
  final pos = snapshot['position'] as Json;
  final missing = (pos['missingAccounts'] as List).length;
  final stale = (pos['staleAccounts'] as List).length;
  final categories = (flow['categories'] as Json).entries.toList()
    ..sort((a, b) {
      final cmp = (b.value as int).compareTo(a.value as int);
      return cmp == 0 ? a.key.compareTo(b.key) : cmp;
    });
  final tax = records(snapshot['findings'])
      .where((f) => f['title'] == 'Tax reserve' && f['primary'] == 'gap')
      .firstOrNull;
  final over = records(snapshot['budgets'])
      .where((b) => (b['spent'] as int) > (b['limit'] as int))
      .toList()
    ..sort((a, b) => ((b['spent'] as int) - (b['limit'] as int))
        .compareTo((a['spent'] as int) - (a['limit'] as int)));
  final basis = [
    'Posted personal income plus refunds less included outflows. Transfers and money held for others are excluded.',
    '${flow['unknown']} entries need categorisation. ${(flow['gaps'] as List).length} activity coverage gaps. $missing missing and $stale stale balances.',
    if (missing != 0 || stale != 0)
      'Recorded assets and liabilities are partial or stale. Do not infer current net worth.',
    for (var i = 0; i < categories.length && i < 3; i++)
      'category${i + 1} is ${categories[i].key}.',
    if (over.isNotEmpty)
      'Largest overrun against current budgets is ${over.first['name']}.',
    if (tax != null) tax['basis'] as String,
  ].join(' ');
  return <String, dynamic>{
    'key': reportKey,
    'title': 'Monthly report',
    'primary': 'net',
    'rank': 4,
    'accounts': snapshot['ids'],
    'planning': true,
    'balances': true,
    'refs': <String>[],
    'basis': basis,
    'metrics': <String, dynamic>{
      for (final k in ['income', 'refunds', 'outflows', 'net']) k: flow[k],
      for (var i = 0; i < categories.length && i < 3; i++)
        'category${i + 1}': categories[i].value,
      if (over.isNotEmpty) ...{
        'budget': over.first['limit'],
        'spent': over.first['spent'],
        'over': (over.first['spent'] as int) - (over.first['limit'] as int)
      },
      'recordedAssets': pos['assets'],
      'recordedLiabilities': pos['liabilities'],
      if (missing == 0 && stale == 0 && pos['netWorth'] != null)
        'netWorth': pos['netWorth'],
      if (tax != null) ...{
        'taxReserve': tax['metrics']['reserved'],
        'taxEstimate': tax['metrics']['target'],
        'taxGap': tax['metrics']['gap']
      },
    },
  };
}

Json? findingFor(Json s, Object? key) => key == reportKey
    ? reportFinding(s)
    : records(s['findings']).where((f) => f['key'] == key).firstOrNull;

// Approval pins this pairing and this exact account set. It never grants
// access to account tools, planning tools or individual source entries.
Json summaryScope(Json grant, Workspace w) =>
    {'grant': grant['id'], 'accounts': w.accounts.keys.toList()..sort()};

bool summaryAllowed(ToolReports reports, Json settings) {
  final scope = settings['summaryScope'];
  if (scope is! Json ||
      scope['grant'] != reports.grant['id'] ||
      settings['agent'] != reports.grant['id'] ||
      scope['accounts'] is! List) {
    return false;
  }
  final allowed = (scope['accounts'] as List).toSet();
  return allowed.isNotEmpty &&
      allowed.length == reports.workspace.accounts.length &&
      allowed.containsAll(reports.workspace.accounts.keys);
}

bool eligibleFinding(ToolReports reports, Json finding,
    {Json settings = const {}}) {
  final grant = reports.grant;
  if (grant['version'] != 2 || !reports.valid || grant['patterns'] != true) {
    return false;
  }
  if (summaryAllowed(reports, settings) &&
      (finding['accounts'] as List)
          .every(reports.workspace.accounts.containsKey) &&
      !finding['key'].toString().startsWith('repeat:')) {
    return true;
  }
  return reports.accounts
          .containsAll((finding['accounts'] as List).cast<String>()) &&
      (finding['balances'] != true || grant['balances'] == true) &&
      (finding['planning'] != true ||
          grant['planning'] == true && reports.complete);
}

extension InsightReview on InsightBook {
  Json share(Vault db, ToolReports reports, Json snapshot, Json finding,
      DateTime now) {
    final grant = reports.grant;
    final day = isoDay(snapshot['through']);
    if (settings['agent'] != grant['id'] ||
        !current(snapshot) ||
        !eligibleFinding(reports, finding, settings: settings) ||
        (finding['key'] == reportKey
            ? digestOf(finding) != digestOf(reportFinding(snapshot) ?? {})
            : !records(snapshot['findings']).contains(finding)) ||
        (snapshot['partial'] == true && day != reports.today) ||
        InsightCalculator(reports.workspace, snapshot['scope'] as String?,
                    reports.today, settings)
                .calculate(day)
                .hash !=
            snapshot['hash']) {
      throw const FormatException(
          'Refresh this finding and check the selected agent’s permissions.');
    }
    final item = <String, dynamic>{
      'id': newId(),
      'token': newId(),
      'policy': _policy(grant),
      'grant': grant['id'],
      'snapshot': snapshot['id'],
      'key': finding['key'],
      'revision': db.revision,
      'until': now.toUtc().add(const Duration(hours: 24)).toIso8601String()
    };
    shares.removeWhere((s) =>
        s['revision'] != db.revision ||
        s['snapshot'] == snapshot['id'] && s['key'] == finding['key']);
    shares.add(item);
    event(snapshot, finding, 'Shared for 24 hours');
    db.storeInsights(this, 'Shared finding', grant: grant);
    return item;
  }

  void decide(Vault db, Json draft, bool keep) {
    final snapshot =
        snapshots.where((s) => s['id'] == draft['snapshot']).firstOrNull;
    if (snapshot == null ||
        !drafts.contains(draft) ||
        draft['status'] != 'Draft' ||
        keep && (!current(snapshot) || draft['revision'] != db.revision)) {
      throw const FormatException('This draft is no longer current.');
    }
    final f = findingFor(snapshot, draft['key']);
    if (f == null) {
      throw const FormatException('The cited finding is unavailable.');
    }
    if (keep) {
      for (final d in drafts.where((d) =>
          d['snapshot'] == snapshot['id'] &&
          d['key'] == f['key'] &&
          d['status'] == 'Kept')) {
        d['status'] = 'Earlier version';
      }
    }
    draft['status'] = keep ? 'Kept' : 'Dismissed';
    draft['decided'] = stamp();
    event(snapshot, f, keep ? 'Commentary kept' : 'Draft dismissed');
    db.storeInsights(this, keep ? 'Commentary kept' : 'Draft dismissed',
        run: draft['run'] as String);
  }
}

class InsightTools {
  InsightTools(this.db, this.reports, this.now);
  final Vault db;
  final ToolReports reports;
  final DateTime now;
  late final book = db.insights;
  late final grant = reports.grant;
  late final allowed = book.shares
      .where((s) =>
          s['grant'] == grant['id'] &&
          s['policy'] == _policy(grant) &&
          s['revision'] == db.revision &&
          now.isBefore(DateTime.parse(s['until'] as String)))
      .toList();
  bool enabled(ToolSpec tool) =>
      reports.canUse(tool) &&
      book.settings['agent'] == grant['id'] &&
      allowed.isNotEmpty &&
      (tool.code != 'submit_insight_commentary' ||
          book.settings['drafts'] == true);
  (Json, Json) _lookup(Json share) {
    final snap =
        book.snapshots.where((s) => s['id'] == share['snapshot']).firstOrNull;
    if (snap == null || !book.current(snap)) throw const FormatException();
    final finding = findingFor(snap, share['key']);
    if (finding == null ||
        !eligibleFinding(reports, finding, settings: book.settings)) {
      throw const FormatException();
    }
    return (snap, finding);
  }

  Json run(ToolSpec tool, Json args) {
    if (!enabled(tool)) throw const FormatException();
    final cursor = args['cursor'] as int? ?? 0,
        limit = args['limit'] as int? ?? 25;
    Json page(List<Json> rows) => {
          'records': rows.skip(cursor).take(limit).toList(),
          if (rows.length > cursor + limit) 'nextCursor': cursor + limit
        };
    Json output;
    if (tool.code == 'list_insight_snapshots') {
      final list = <Json>[];
      for (final item in allowed.reversed) {
        final (s, f) = _lookup(item);
        if (args['month'] != null && args['month'] != s['month'] ||
            args['topic'] != null && args['topic'] != f['title']) {
          continue;
        }
        list.add({
          'shareId': item['id'],
          'topic': f['title'],
          'through': s['through'],
          'expires': item['until']
        });
      }
      output = page(list);
    } else {
      final item = allowed.where((i) => i['id'] == args['shareId']).firstOrNull;
      if (item == null) throw const FormatException();
      final (s, f) = _lookup(item);
      output = {
        'topic': f['title'],
        'basis': f['basis'],
        'through': s['through'],
        'partial': s['partial'],
        'metrics': f['metrics'],
        'unit': 'pence',
        'currency': 'GBP',
        'coverage':
            'Selected finding only. Recorded inputs may be incomplete or stale.'
      };
      if (tool.code == 'get_insight_snapshot') {
        output['revisionToken'] = item['token'];
      } else {
        if (args['revisionToken'] != item['token']) {
          throw const FormatException();
        }
        if (tool.code == 'submit_insight_commentary') {
          return _submit(s, f, args);
        }
        final details = f['key'] != reportKey &&
            eligibleFinding(reports, f) &&
            book.settings['details'] == true &&
            grant['details'] == true;
        final refs = <Json>[];
        if (details) {
          for (final id in (f['refs'] as List).cast<String>()) {
            final p = reports.workspace.postings[id];
            if (p == null || !reports.accounts.contains(p.account)) {
              throw const FormatException();
            }
            final e = reports.workspace.view(p);
            refs.add({
              'day': dateKey(e.day),
              'merchant': e.merchant,
              'amount': e.postedPence,
              if (e.parts.isNotEmpty) 'expenseParts': e.parts,
              'category': e.category
            });
          }
        }
        output.addAll({'transactionDetails': details, ...page(refs)});
      }
    }
    if (!db.validInsightRead(grant, book)) throw const FormatException();
    return output;
  }

  Json _submit(Json s, Json f, Json args) {
    final body = (args['commentary'] as String).trim();
    final keys = (args['citations'] as List).cast<String>().toSet();
    final pattern = RegExp(r'\{([A-Za-z][A-Za-z0-9]*)\}');
    final used = pattern.allMatches(body).map((m) => m.group(1)!).toSet();
    final plain = body.replaceAll(pattern, ' ');
    if (keys.isEmpty ||
        keys.length > 12 ||
        keys.length != used.length ||
        !keys.containsAll(used) ||
        !keys.every((f['metrics'] as Json).containsKey) ||
        !RegExp(r"^[a-zA-Z .,!?‘’'()–—\n-]+$").hasMatch(plain) ||
        RegExp(r'[A-Za-z]\.[A-Za-z]|www\.|https?', caseSensitive: false)
            .hasMatch(plain)) {
      throw const FormatException(
          'Use cited metric placeholders and plain text.');
    }
    final request = digestOf([grant['id'], args['requestId']]);
    final digest =
        digestOf([s['hash'], args['shareId'], body, keys.toList()..sort()]);
    final previous =
        book.drafts.where((d) => d['request'] == request).firstOrNull;
    if (previous != null) {
      if (previous['digest'] != digest || !db.validInsightRead(grant, book)) {
        throw const FormatException();
      }
      return {'run': previous['run'], 'status': 'received'};
    }
    if (book.drafts
            .where((d) => d['status'] == 'Draft' && d['grant'] == grant['id'])
            .length >=
        30) {
      throw const FormatException();
    }
    final run = newId();
    book.drafts.add({
      'version': 1,
      'snapshot': s['id'],
      'key': f['key'],
      'author': grant['client'],
      'grant': grant['id'],
      'revision': db.revision,
      'at': now.toIso8601String(),
      'status': 'Draft',
      'body': body,
      'keys': keys.toList(),
      'request': request,
      'digest': digest,
      'run': run
    });
    book.event(s, f, 'Draft received', actor: grant['client'] as String);
    db.storeInsights(book, 'Commentary proposed', grant: grant, run: run);
    return {'run': run, 'status': 'received'};
  }
}
