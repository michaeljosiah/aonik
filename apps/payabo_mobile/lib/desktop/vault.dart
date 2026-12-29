import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as path;
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

import 'compass_programme.dart';
import 'insight_snapshot.dart';
import 'windows_statement_store.dart';
import 'workspace.dart';

part 'insight_store.dart';

Uint8List _seal(Object value) =>
    protectWindowsData(utf8.encode(jsonEncode(value)), protect: true);
Json _read(Object? bytes) => jsonDecode(
        utf8.decode(protectWindowsData(bytes as Uint8List, protect: false)))
    as Json;

/// SQLite only sees version numbers, opaque keys and protected payloads.
/// Writes are serialised across processes. A stale window must reload.
class Vault {
  Vault._(this._db);
  final Database _db;
  int _revision = -1;
  bool _batchInsights = false;

  Future<void> withInsightRefresh(Future<void> Function() sync) async {
    if (_batchInsights) {
      throw const FormatException('Refresh already in progress.');
    }
    _batchInsights = true;
    try {
      await sync();
    } finally {
      _batchInsights = false;
      if (!needsRefresh) refreshInsights(load(observeOnly: true));
    }
  }

  int get revision => _revision;
  bool get needsRefresh =>
      (_db
              .select('SELECT revision FROM workspace WHERE id=1')
              .firstOrNull?['revision'] ??
          0) !=
      _revision;
  int get changeVersion =>
      _db.select('PRAGMA data_version').single.values.first as int;
  List<(Json, Json)> get pending => [
        for (final grant in grants)
          for (final proposal
              in (grant['proposals'] as List? ?? []).cast<Json>())
            (grant, proposal)
      ];

  static Vault local({bool create = true}) =>
      Vault.openAt(WindowsStatementStore.local().file.parent, create: create);

  static Vault openAt(Directory directory, {bool create = true}) {
    if (create) directory.createSync(recursive: true);
    open.overrideFor(
        OperatingSystem.windows, () => DynamicLibrary.open('winsqlite3.dll'));
    final db = sqlite3.open(path.join(directory.path, 'payabo.db'),
        mode: create ? OpenMode.readWriteCreate : OpenMode.readWrite);
    try {
      db.execute(
          'PRAGMA busy_timeout=3000; PRAGMA temp_store=MEMORY; PRAGMA synchronous=FULL; PRAGMA trusted_schema=OFF');
      final version = db.userVersion;
      if (version == 0 && create) {
        db.execute('''BEGIN IMMEDIATE;
        CREATE TABLE IF NOT EXISTS workspace (id INTEGER PRIMARY KEY, revision INTEGER NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS history (part INTEGER PRIMARY KEY, payload BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS grants (id TEXT PRIMARY KEY, payload BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS audit (seq INTEGER PRIMARY KEY, payload BLOB NOT NULL);
        PRAGMA user_version=2;
        COMMIT;''');
      } else if (version != 2) {
        throw const FormatException('Unknown data version.');
      }
      return Vault._(db);
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  T _atomic<T>(T Function() action, {bool write = true}) {
    _db.execute(write ? 'BEGIN IMMEDIATE' : 'BEGIN');
    try {
      final value = action();
      _db.execute('COMMIT');
      return value;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  bool get empty => _db.select('SELECT id FROM workspace').isEmpty;

  Workspace load({bool observeOnly = false}) => _atomic(() {
        final rows =
            _db.select('SELECT revision,payload FROM workspace WHERE id=1');
        if (rows.isEmpty) {
          if (!observeOnly) _revision = 0;
          return Workspace();
        }
        final revision = rows.single['revision'] as int;
        final data = _read(rows.single['payload']);
        final all = <dynamic>[];
        for (final part
            in _db.select('SELECT payload FROM history ORDER BY part')) {
          final chunk = _read(part['payload']);
          if (chunk['generation'] != data['generation'] ||
              chunk['offset'] != all.length) {
            throw const FormatException('Invalid history.');
          }
          all.addAll(chunk['rows'] as List<dynamic>);
        }
        if (all.length != data['count']) {
          throw const FormatException('Incomplete history.');
        }
        data['postings'] = all;
        final result = Workspace.read(data);
        if (!observeOnly) _revision = revision;
        return result;
      }, write: false);

  void save(Workspace next,
      {bool revokeAll = false,
      InsightBook? restoreInsights,
      Json? approval,
      (Json, Json, Json)? localEdit,
      Json? undoEdit,
      String? conversationDigest,
      String? reviewEpoch,
      String? combinedDigest}) {
    next.updated = stamp();
    final data = next.toJson();
    final rows = data.remove('postings') as List<dynamic>;
    final generation = newId();
    final header =
        _seal({...data, 'count': rows.length, 'generation': generation});
    final parts = <Uint8List>[];
    for (var i = 0; i < rows.length; i += 1000) {
      parts.add(_seal({
        'generation': generation,
        'offset': i,
        'rows': rows.skip(i).take(1000).toList()
      }));
    }
    _atomic(() {
      final current = _db.select('SELECT revision FROM workspace WHERE id=1');
      if (_revision != (current.isEmpty ? 0 : current.single['revision'])) {
        throw const FormatException(
            'Another window changed this workspace. Reopen Payabo before editing.');
      }
      if (localEdit != null) {
        final (expected, event, undo) = localEdit;
        final g = _categoryGrant(event['grant'] as String);
        if (g['localEdits'] != true || jsonEncode(g) != jsonEncode(expected)) {
          throw const FormatException('Agent permissions changed.');
        }
        _updateGrant(g, 'Local edits applied', event);
        _db.execute(
            'CREATE TABLE IF NOT EXISTS local_undo (id INTEGER PRIMARY KEY, payload BLOB NOT NULL)');
        _db.execute('INSERT OR REPLACE INTO local_undo VALUES(1,?)', [
          _seal({
            ...undo,
            'revision': _revision + 1,
            'event': event,
            'client': g['client']
          })
        ]);
      } else {
        if (undoEdit != null) {
          _record({
            'time': stamp(),
            'correlation': undoEdit['event']['id'],
            'version': 3,
            'client': undoEdit['client'],
            'tool': 'payabo_apply_local_edits',
            'decision': 'Undone',
            'count': undoEdit['event']['count']
          });
        }
        _db.execute('DROP TABLE IF EXISTS local_undo');
      }
      if (approval != null) {
        _finish(
            approval,
            conversationDigest != null
                ? 'Approved in conversation'
                : 'Approved',
            reviewEpoch: reviewEpoch,
            decisionDigest: conversationDigest ?? combinedDigest);
      }
      _db.execute('INSERT OR REPLACE INTO workspace VALUES(1,?,?)',
          [_revision + 1, header]);
      _db.execute('DELETE FROM history');
      for (var i = 0; i < parts.length; i++) {
        _db.execute('INSERT INTO history VALUES (?,?)', [i, parts[i]]);
      }
      if (revokeAll) {
        _db.execute('DELETE FROM grants');
        if (_hasInsights) _db.execute('DELETE FROM insight_state');
        if (restoreInsights != null) {
          _db.execute(
              'CREATE TABLE IF NOT EXISTS insight_state (id INTEGER PRIMARY KEY, payload BLOB NOT NULL)');
          _db.execute('INSERT INTO insight_state VALUES(1,?)', [
            protectWindowsData(
                Uint8List.fromList(gzip
                    .encode(utf8.encode(jsonEncode(restoreInsights.portable)))),
                protect: true)
          ]);
        }
      }
    });
    _revision++;
    if (!_batchInsights) refreshInsights(next);
  }

  List<Json> get grants => _db
      .select('SELECT payload FROM grants')
      .map((r) => _read(r['payload']))
      .toList();
  List<Json> get audit => _db
      .select('SELECT payload FROM audit ORDER BY seq DESC LIMIT 30')
      .map((r) => _read(r['payload']))
      .toList();
  void grant(String id, Json data) => _atomic(() {
        final current = _db.select('SELECT revision FROM workspace WHERE id=1');
        if (current.isEmpty || current.single['revision'] != _revision) {
          throw const FormatException(
              'Your workspace changed. Reload before pairing an agent.');
        }
        _db.execute('INSERT INTO grants VALUES (?,?)', [id, _seal(data)]);
      });
  void revoke(String id) => _db.execute('DELETE FROM grants WHERE id=?', [id]);
  void record(Json event) => _atomic(() => _record(event));
  void _record(Json event) {
    _db.execute('INSERT INTO audit(payload) VALUES (?)', [_seal(event)]);
    _db.execute(
        'DELETE FROM audit WHERE seq <= (SELECT MAX(seq) FROM audit)-1000');
  }

  // Pending proposals live in the protected grant. Revoking the grant or
  // restoring a backup therefore also invalidates all outstanding proposals.
  Json _categoryGrant(String id, {bool requireEnabled = true}) {
    final g = grants.where((g) => g['id'] == id).firstOrNull;
    if (g == null ||
        g['version'] != 2 ||
        g['details'] != true ||
        g['patterns'] != true ||
        (requireEnabled && g['categorisation'] != true)) {
      throw const FormatException('Category access is no longer active.');
    }
    return g;
  }

  void _updateGrant(Json g, String decision, [Json? proposal]) {
    _db.execute('UPDATE grants SET payload=? WHERE id=?', [_seal(g), g['id']]);
    _record({
      'time': stamp(),
      'correlation': proposal?['id'] ?? newId(),
      'version': 3,
      'client': g['client'],
      'scope': g['accounts'],
      'tool': proposal?['tool'] ?? 'categorisation',
      'decision': decision,
      'count': proposal?['count'] ?? 0,
      if (proposal != null) 'digest': proposal['digest'],
      if (proposal?['decisionDigest'] != null)
        'decisionDigest': proposal!['decisionDigest']
    });
  }

  /// Desktop-only expansion after an explicit confirmation. Keep the same
  /// capabilities and never include another account through a wildcard.
  void includeMonzo(String grantId, String account) => _includeAccounts(
      grantId,
      {account},
      'Added Monzo account',
      (w, id) => w.links[id]?['provider'] == 'Monzo Direct');

  void includeCreditCard(String grantId, String account) => _includeAccounts(
      grantId,
      {account},
      'Added credit card',
      (w, id) => w.profile(id).type == AccountType.card);

  void includeLoans(String grantId, Set<String> accounts) => _includeAccounts(
      grantId,
      accounts,
      'Added borrowing accounts',
      (w, id) =>
          w.profile(id).type.debt && w.profile(id).type != AccountType.card);

  void includeProperties(String grantId, Set<String> accounts) =>
      _includeAccounts(grantId, accounts, 'Added property accounts',
          (w, id) => w.profile(id).type == AccountType.property);

  void includeSpaces(String grantId, Set<String> accounts) => _includeAccounts(
      grantId, accounts, 'Added Starling Spaces', (w, id) => w.isSpace(id));

  static bool isStatementAccount(Workspace w, String id) =>
      w.profile(id).type.cash &&
      !w.links.containsKey(id) &&
      w.batches.any((b) =>
          b['account'] == id &&
          b['statementAccount'] is String &&
          b['periodEnd'] != null &&
          b['closingPence'] is int);

  void includeStatementAccount(String grantId, String account) =>
      _includeAccounts(
          grantId, {account}, 'Added statement account', isStatementAccount);

  void _includeAccounts(String grantId, Set<String> accounts, String decision,
      bool Function(Workspace, String) eligible) {
    final w = load(observeOnly: true);
    _atomic(() {
      final current = _db.select('SELECT revision FROM workspace WHERE id=1');
      final g = _categoryGrant(grantId, requireEnabled: false);
      final ids = (g['accounts'] as List).cast<String>();
      if (current.isEmpty ||
          current.single['revision'] != _revision ||
          accounts.isEmpty ||
          accounts.any((id) =>
              !w.accounts.containsKey(id) ||
              !eligible(w, id) ||
              ids.contains(id)) ||
          g['planning'] != false ||
          ids.any((id) => !w.accounts.containsKey(id))) {
        throw const FormatException(
            'Check the selected account and current permissions.');
      }
      g['accounts'] = [...ids, ...accounts];
      _updateGrant(g, decision);
    });
  }

  void setLocalEdits(String id, bool enabled) => _atomic(() {
        final g = _categoryGrant(id);
        g['localEdits'] = enabled;
        _updateGrant(
            g, enabled ? 'Local edits enabled' : 'Local edits disabled');
      });

  Json? get lastLocalEdit {
    if (_db
        .select("SELECT name FROM sqlite_master WHERE name='local_undo'")
        .isEmpty) {
      return null;
    }
    final row =
        _db.select('SELECT payload FROM local_undo WHERE id=1').firstOrNull;
    if (row == null) return null;
    final saved = _read(row['payload']);
    return saved['revision'] == _revision && !needsRefresh ? saved : null;
  }

  void undoLocalEdit(String id) {
    final w = load(observeOnly: true);
    final undo = lastLocalEdit;
    if (undo == null || undo['event']['id'] != id) {
      throw const FormatException('A later edit or sync prevents undo.');
    }
    for (final row in (undo['rows'] as Json).entries) {
      final p = w.postings[row.key]!;
      p.override = row.value[0] as String?;
      p.autoRule = row.value[1] as String?;
      p.kind = row.value[2] as String?;
    }
    final data = w.toJson();
    for (final key in [
      'categoryRules',
      'ignoredRules',
      'customCategories',
      'budgets'
    ]) {
      data[key] = undo[key];
    }
    save(Workspace.read(data), undoEdit: undo);
  }

  void setCategorisation(String id, bool enabled) => _atomic(() {
        final g = _categoryGrant(id, requireEnabled: false);
        g['categorisation'] = enabled;
        if (!enabled) {
          g.remove('proposals');
          g.remove('conversationReview');
          g.remove('localEdits');
        }
        _updateGrant(g, enabled ? 'Enabled' : 'Disabled');
      });

  /// Owner-only preference: grants only the direct stock-category budget tool,
  /// not planning reads, account expansion, category changes or bank actions.
  void setBudgetWriteAccess(String id, bool enabled) => _atomic(() {
        final g = grants.where((g) => g['id'] == id).firstOrNull;
        if (g == null || g['version'] != 2) {
          throw const FormatException('Pair a current local agent first.');
        }
        g['budgetWrite'] = enabled;
        _db.execute('UPDATE grants SET payload=? WHERE id=?', [_seal(g), id]);
        _record({
          'time': stamp(),
          'correlation': newId(),
          'version': 3,
          'client': g['client'],
          'scope': g['accounts'],
          'tool': 'budgetWrite',
          'decision': enabled ? 'Enabled' : 'Disabled',
          'count': 0
        });
      });

  /// Update only budget metadata in the encrypted workspace header. Preserve
  /// existing history generation, transactions, rules, balances and grants.
  /// The latest grant and account coverage are checked in the same immediate
  /// transaction as the audited write, including after revocation.
  Json setAgentBudget(String id, String hash, String category, int limit) {
    final result = _atomic(() {
      final g = grants.where((g) => g['id'] == id).firstOrNull;
      final current =
          _db.select('SELECT revision,payload FROM workspace WHERE id=1');
      if (g == null ||
          g['version'] != 2 ||
          g['hash'] != hash ||
          g['budgetWrite'] != true ||
          current.isEmpty) {
        throw const FormatException('Budget access is not active.');
      }
      final row = current.single;
      final data = _read(row['payload']);
      final ids = (g['accounts'] as List? ?? []).cast<String>();
      final accounts = data['accounts'] as Json;
      if (ids.isEmpty || ids.any((id) => !accounts.containsKey(id))) {
        throw const FormatException('Budget access is not active.');
      }
      // Restricted clients may set public stock categories without discovering
      // custom categories or prior values from accounts not shared with them.
      final book = Workspace();
      final label = book.categoryNamed(category);
      if (label == null ||
          const {
            'income',
            'transfer in',
            'transfer out',
            'uncategorized',
            'uncategorised'
          }.contains(normalise(categoryRoot(label)))) {
        throw const FormatException('Use an existing stock spending category.');
      }
      book.budgets.addAll((data['budgets'] as Json).cast<String, int>());
      final previous = book.budgets.entries
          .where((v) => normalise(v.key) == normalise(label))
          .firstOrNull
          ?.value;
      book.putBudget(label, limit);
      final changed = previous != limit;
      var revision = row['revision'] as int;
      if (changed) {
        data['budgets'] = book.budgets;
        data['updated'] = stamp();
        revision++;
        _db.execute('UPDATE workspace SET revision=?,payload=? WHERE id=1',
            [revision, _seal(data)]);
      }
      _record({
        'time': stamp(),
        'correlation': newId(),
        'version': 3,
        'client': g['client'],
        'scope': g['accounts'],
        'tool': 'payabo_set_budget',
        'decision': changed ? 'Budget set' : 'Budget unchanged',
        'category': label,
        'monthlyLimit': limit,
        'count': changed ? 1 : 0
      });
      return (
        revision,
        <String, dynamic>{
          'status': 'saved',
          'category': label,
          'monthlyLimit': limit,
          'currency': 'GBP',
          'unit': 'pence',
          'changed': changed,
          'period': 'calendar month',
          'includesSubcategories': !label.contains(categorySeparator)
        }
      );
    });
    _revision = result.$1;
    return result.$2;
  }

  /// Separate permissions for explicit bill bookkeeping. No bank authority.
  void setCommitmentAccess(String id,
          {required bool write, required bool enabled}) =>
      _atomic(() {
        final grant = grants.where((g) => g['id'] == id).firstOrNull;
        if (grant == null || grant['version'] != 2) {
          throw const FormatException('Pair a current local agent first.');
        }
        final key = write ? 'commitmentWrite' : 'commitmentRead';
        if ((grant[key] == true) == enabled) return;
        grant[key] = enabled;
        _db.execute(
            'UPDATE grants SET payload=? WHERE id=?', [_seal(grant), id]);
        _record({
          'time': stamp(),
          'correlation': newId(),
          'version': 3,
          'client': grant['client'],
          'scope': grant['accounts'],
          'tool': key,
          'decision': enabled ? 'Enabled' : 'Disabled',
          'count': 0
        });
      });

  /// Only updates explicit commitment metadata inside the encrypted header.
  /// Live pairing/scope checked in the same transaction as the write.
  Json writeAgentCommitment(String id, String hash, String code, Json args) {
    final result = _atomic(() {
      final g = grants.where((g) => g['id'] == id).firstOrNull;
      final rows =
          _db.select('SELECT revision,payload FROM workspace WHERE id=1');
      if (g == null ||
          g['version'] != 2 ||
          g['hash'] != hash ||
          g['commitmentWrite'] != true ||
          rows.isEmpty) {
        throw const FormatException('Commitment write access is not active.');
      }
      final row = rows.single;
      final header = _read(row['payload']);
      if (!const {2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13}
          .contains(header['version'])) {
        throw const FormatException('Unsupported workspace version.');
      }
      final permitted = (g['accounts'] as List? ?? []).cast<String>().toSet();
      final accountList = (header['accounts'] as Json).cast<String, String>();
      if (permitted.isEmpty || !permitted.every(accountList.containsKey)) {
        throw const FormatException('Commitment write access is not active.');
      }
      final book = Workspace();
      book.accounts.addAll(accountList);
      for (final r in (header['billCommitments'] as List? ?? []).cast<Json>()) {
        final c = BillCommitment.read(r);
        book.billCommitments[c.id] = c;
      }
      late final BillCommitment saved;
      bool changed = false;
      if (code == 'create_commitment') {
        if (!permitted.contains(args['accountId'])) {
          throw const FormatException();
        }
        final key = crypto.sha256
            .convert(utf8.encode('$id/${args['requestId']}'))
            .toString();
        saved = BillCommitment(
          id: key,
          name: args['commitmentName'] as String,
          account: args['accountId'] as String,
          merchant: args['merchant'] as String,
          category: args['category'] as String,
          scope: args['commitmentScope'] as String,
          method: args['commitmentMethod'] as String,
          frequency: args['commitmentFrequency'] as String,
          firstDue: isoDay(args['commitmentFirstDue']),
          minAmount: args['commitmentMinimum'] as int,
          maxAmount: args['commitmentMaximum'] as int,
          businessDay: args['commitmentBusinessDay'] as String,
          priority: args['commitmentPriority'] as int,
          leadDays: args['commitmentLead'] as int,
          graceDays: args['commitmentGrace'] as int,
          lateDays: 14,
        );
        final existing = book.billCommitments[key];
        if (existing == null) {
          // Reject duplicate active names in this shared account.
          book.addBillCommitment(saved);
          changed = true;
        } else if (jsonEncode(existing.toJson()) !=
            jsonEncode(saved.toJson())) {
          throw const FormatException(
              'Request ID already used; choose a new ID.');
        }
      } else if (code == 'retire_commitment') {
        final key = args['commitmentId'] as String;
        final existing = book.billCommitments[key];
        final effective = isoDay(args['commitmentRetiredOn']);
        if (existing == null || !permitted.contains(existing.account)) {
          throw const FormatException('Choose a shared commitment.');
        }
        if (existing.retiredOn == effective) {
          saved = existing;
        } else {
          if (effective.isBefore(calendarDay(DateTime.now()))) {
            throw const FormatException('Retire future occurrences only.');
          }
          book.retireBillCommitment(key, effective);
          saved = book.billCommitments[key]!;
          changed = true;
        }
      } else {
        throw const FormatException();
      }
      var revision = row['revision'] as int;
      if (changed) {
        header['version'] = 13;
        header['billCommitments'] =
            book.billCommitments.values.map((c) => c.toJson()).toList();
        header['commitmentConfirmations'] ??= <String, dynamic>{};
        header['commitmentAlertAcknowledgements'] ??= <String>[];
        header['updated'] = stamp();
        _db.execute('UPDATE workspace SET revision=?,payload=? WHERE id=1',
            [++revision, _seal(header)]);
        _record({
          'time': stamp(),
          'correlation': newId(),
          'version': 3,
          'client': g['client'],
          'scope': g['accounts'],
          'tool': 'payabo_$code',
          'decision': 'Commitment updated',
          'commitmentId': saved.id,
          'count': 1
        });
      }
      return (
        revision,
        <String, dynamic>{
          'status': 'saved',
          'changed': changed,
          'commitmentId': saved.id,
          'accountId': saved.account
        }
      );
    });
    _revision = result.$1;
    return result.$2;
  }

  /// Separate goal metadata scopes, never general financial account access.
  void setGoalAccess(String id, {required bool write, required bool enabled}) =>
      _atomic(() {
        final grant = grants.where((g) => g['id'] == id).firstOrNull;
        if (grant == null || grant['version'] != 2) {
          throw const FormatException('Pair a current local agent first.');
        }
        final key = write ? 'goalWrite' : 'goalRead';
        if ((grant[key] == true) == enabled) return;
        grant[key] = enabled;
        _db.execute(
            'UPDATE grants SET payload=? WHERE id=?', [_seal(grant), id]);
        _record({
          'time': stamp(),
          'correlation': newId(),
          'version': 3,
          'client': grant['client'],
          'scope': grant['accounts'],
          'tool': key,
          'decision': enabled ? 'Enabled' : 'Disabled',
          'count': 0
        });
      });

  Json _authorisedGoalWriter(String id, String hash, Json header) {
    final grant = grants.where((g) => g['id'] == id).firstOrNull;
    final ids = (grant?['accounts'] as List? ?? []).cast<String>();
    final accounts = header['accounts'] as Json;
    if (grant == null ||
        grant['version'] != 2 ||
        grant['hash'] != hash ||
        grant['goalWrite'] != true ||
        ids.isEmpty ||
        ids.any((a) => !accounts.containsKey(a))) {
      throw const FormatException('Goal write access is not active.');
    }
    return grant;
  }

  /// Configure dates and contribution for a named manual goal. Deliberately
  /// does not read or change saved progress, funding, balances or transactions.
  Json setAgentGoalProgramme(String id, String hash, String name,
      DateTime start, DateTime deadline, int contribution, int priority) {
    final result = _atomic(() {
      final current =
          _db.select('SELECT revision,payload FROM workspace WHERE id=1');
      if (current.isEmpty) throw const FormatException('Open Payabo first.');
      final row = current.single;
      final header = _read(row['payload']);
      if (!const {2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13}
          .contains(header['version'])) {
        throw const FormatException('Unsupported workspace version.');
      }
      final grant = _authorisedGoalWriter(id, hash, header);
      final goals = header['goals'] as Json;
      final key =
          goals.keys.where((n) => normalise(n) == normalise(name)).firstOrNull;
      if (key == null) {
        throw const FormatException('Use an existing manual savings goal.');
      }
      final book = Workspace();
      final values = (goals[key] as List).cast<int>();
      book.goals[key] = (target: values.first, saved: values.last);
      book.links.addAll((header['links'] as Json).cast<String, Json>());
      final programmes =
          (header['goalProgrammes'] as Json?) ?? <String, dynamic>{};
      final old = programmes[key] == null
          ? null
          : GoalProgramme.read(programmes[key] as Json);
      if (old != null) book.goalProgrammes[key] = old;
      // An agent configuring a plan cannot attest that money was saved.
      // Retain the owner's confirmation only when its start date is unchanged.
      book.setGoalProgramme(key,
          start: start,
          deadline: deadline,
          monthlyContribution: contribution,
          priority: priority,
          confirmedProgress: old?.confirmedProgress == true &&
              GoalProgramme.date(old!.start) == GoalProgramme.date(start));
      final next = book.goalProgrammes[key]!;
      final changed =
          old == null || jsonEncode(old.toJson()) != jsonEncode(next.toJson());
      var rev = row['revision'] as int;
      if (changed) {
        programmes[key] = next.toJson();
        header['goalProgrammes'] = programmes;
        if ((header['version'] as int) < 11) header['version'] = 10;
        header['updated'] = stamp();
        _db.execute('UPDATE workspace SET revision=?,payload=? WHERE id=1',
            [++rev, _seal(header)]);
        _record({
          'time': stamp(),
          'correlation': newId(),
          'version': 3,
          'client': grant['client'],
          'scope': grant['accounts'],
          'tool': 'payabo_configure_goal_programme',
          'decision': 'Configured',
          'goal': key,
          'count': 1
        });
      }
      return (
        rev,
        <String, dynamic>{
          'status': 'saved',
          'goal': key,
          'changed': changed,
          'startDate': GoalProgramme.date(start),
          'targetDate': GoalProgramme.date(deadline),
          'monthlyContribution': contribution,
          'priority': priority,
          'currency': 'GBP',
          'unit': 'pence'
        }
      );
    });
    _revision = result.$1;
    return result.$2;
  }

  Json createAgentSavingsGoal(
          String id, String hash, String name, int target) =>
      _createSavingsGoal(name, target, agentId: id, agentHash: hash);

  /// Owner-only create-if-absent: goal metadata, never money movement.
  /// An existing name is never overwritten, including its saved progress.
  Json createOwnerSavingsGoal(String name, int target) =>
      _createSavingsGoal(name, target);
  Json _createSavingsGoal(String name, int target,
      {String? agentId, String? agentHash}) {
    final label = name.trim();
    if (label.isEmpty ||
        label.length > 80 ||
        target <= 0 ||
        target > 1000000000) {
      throw const FormatException('Check goal name and target.');
    }
    final result = _atomic(() {
      final rows =
          _db.select('SELECT revision,payload FROM workspace WHERE id=1');
      if (rows.isEmpty) throw const FormatException('Open Payabo first.');
      final row = rows.single;
      final data = _read(row['payload']);
      final grant = agentId == null
          ? null
          : _authorisedGoalWriter(agentId, agentHash!, data);
      final goals = data['goals'] as Json;
      final existing = goals.keys
          .where((key) => normalise(key) == normalise(label))
          .firstOrNull;
      final changed = existing == null;
      var revision = row['revision'] as int;
      final key = existing ?? label;
      final values = changed ? [target, 0] : (goals[key] as List).cast<int>();
      if (values.first != target) {
        throw const FormatException(
            'A goal with this name and a different target exists.');
      }
      if (changed) {
        goals[key] = values;
        data['updated'] = stamp();
        _db.execute('UPDATE workspace SET revision=?,payload=? WHERE id=1',
            [++revision, _seal(data)]);
        _record({
          'time': stamp(),
          'correlation': newId(),
          'version': 3,
          'client': grant?['client'] ?? 'Local owner',
          'scope': grant?['accounts'] ?? <String>[],
          'tool': agentId == null
              ? 'owner_create_savings_goal'
              : 'payabo_create_savings_goal',
          'decision': 'Goal created',
          'goal': key,
          'target': target,
          'count': 1
        });
      }
      return (
        revision,
        <String, dynamic>{
          'status': 'saved',
          'goal': key,
          'target': values.first,
          if (agentId == null) 'saved': values.last,
          'currency': 'GBP',
          'unit': 'pence',
          'changed': changed
        }
      );
    });
    _revision = result.$1;
    return result.$2;
  }

  void enqueue(Json proposal) => _atomic(() {
        final g = _categoryGrant(proposal['grant'] as String);
        final pending = [...(g['proposals'] as List? ?? [])];
        if (pending.length >= 30 ||
            pending.any((p) => p['digest'] == proposal['digest'])) {
          throw const FormatException('Check your pending category proposals.');
        }
        g['proposals'] = [...pending, proposal];
        _updateGrant(g, 'Proposed', proposal);
      });

  void reject(Json proposal) => _atomic(() => _finish(proposal, 'Rejected'));
  void setConversationReview(String id, bool enabled) => _atomic(() {
        final g = _categoryGrant(id);
        if (enabled) {
          g['conversationReview'] = newId();
        } else {
          g.remove('conversationReview');
        }
        _updateGrant(
            g,
            enabled
                ? 'Conversation review enabled'
                : 'Desktop review required');
      });

  void _finish(Json proposal, String decision,
      {String? reviewEpoch, String? decisionDigest}) {
    final g = _categoryGrant(proposal['grant'] as String);
    if (decision == 'Approved in conversation' &&
        (reviewEpoch == null || g['conversationReview'] != reviewEpoch)) {
      throw const FormatException('Conversation review disabled.');
    }
    final pending = (g['proposals'] as List? ?? []).cast<Json>();
    final index = pending.indexWhere(
        (p) => p['id'] == proposal['id'] && p['digest'] == proposal['digest']);
    if (index < 0) {
      throw const FormatException('This suggestion is no longer pending.');
    }
    pending.removeAt(index);
    _updateGrant(g, decision, {
      ...proposal,
      if (decisionDigest != null) 'decisionDigest': decisionDigest
    });
  }

  void close() => _db.dispose();
}

class PortableBackup {
  static final _cipher = AesGcm.with256bits();
  static final _header = utf8.encode('Payabo portable v2\n');

  static Future<({Uint8List bytes, String key})> create(Workspace workspace,
      {InsightBook? insights}) async {
    final key = await _cipher.newSecretKey();
    final data = workspace.toJson()..['links'] = <String, dynamic>{};
    if (insights != null) data['insightArchive'] = insights.portable;
    final box = await _cipher.encrypt(utf8.encode(jsonEncode(data)),
        secretKey: key, aad: _header);
    return (
      bytes: Uint8List.fromList([..._header, ...box.concatenation()]),
      key: base64Url.encode(await key.extractBytes())
    );
  }

  static Future<Workspace> read(Uint8List bytes, String recoveryKey,
      {void Function(InsightBook)? onInsights}) async {
    try {
      if (utf8.decode(bytes.sublist(0, _header.length)) !=
          utf8.decode(_header)) {
        throw const FormatException();
      }
      final box = SecretBox.fromConcatenation(bytes.sublist(_header.length),
          nonceLength: 12, macLength: 16);
      final raw = await _cipher.decrypt(box,
          secretKey: SecretKey(base64Url.decode(recoveryKey.trim())),
          aad: _header);
      final data = jsonDecode(utf8.decode(raw)) as Json;
      final workspace = Workspace.read(data)..links.clear();
      if (data['insightArchive'] case final Json archive) {
        onInsights?.call(InsightBook(archive));
      }
      return workspace;
    } catch (_) {
      throw const FormatException(
          'Check the backup and recovery key. Your local data has not changed.');
    }
  }
}
