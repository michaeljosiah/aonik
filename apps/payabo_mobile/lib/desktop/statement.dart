import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';

part 'statement_csv.dart';

/// One settled entry in a GBP transaction summary. All maths uses pence.
class StatementEntry {
  const StatementEntry(
      this.day, this.merchant, this.category, this.pence, this.transfer,
      {this.bankAmount,
      this.parts = const {},
      this.refund = false,
      this.held = false,
      this.id = '',
      this.reason = 'Statement category'});

  final String id;
  final String reason;
  final bool refund;
  final bool held;

  final DateTime day;
  final String merchant;
  final String category;
  final int pence;
  // Populated on the analysis view only. Original postings are never split in storage.
  final int? bankAmount;

  /// Positive spending by category, only on itemised analysis rows.
  final Map<String, int> parts;
  Iterable<StatementEntry> get categoryRows sync* {
    if (parts.isEmpty) {
      yield this;
      return;
    }
    for (final line in parts.entries) {
      yield StatementEntry(day, merchant, line.key, -line.value, false,
          id: id, reason: reason, bankAmount: postedPence);
    }
  }

  int get postedPence => bankAmount ?? pence;
  final bool transfer;

  String get month => day.toIso8601String().substring(0, 7);
  List<Object> toJson() => [
        day.toIso8601String(),
        merchant,
        category,
        pence,
        transfer,
        refund,
        if (held) true
      ];

  factory StatementEntry.fromJson(List<dynamic> fields) => StatementEntry(
        DateTime.parse(fields[0] as String),
        fields[1] as String,
        fields[2] as String,
        fields[3] as int,
        fields[4] as bool,
        refund: fields.length > 5 && fields[5] == true,
        held: fields.length > 6 && fields[6] == true,
      );
}

class Spending {
  Spending(Iterable<StatementEntry> entries) {
    for (final entry in entries) {
      if (entry.held) {
        held++;
      } else if (entry.transfer) {
        transfers++;
      } else if (entry.pence < 0) {
        outgoing -= entry.pence;
        for (final line in entry.categoryRows) {
          categories.update(line.category, (value) => value - line.pence,
              ifAbsent: () => -line.pence);
        }
      } else {
        incoming += entry.pence;
        if (entry.refund) refunds += entry.pence;
      }
    }
  }

  int outgoing = 0;
  int incoming = 0;
  int refunds = 0;
  int transfers = 0;
  int held = 0;
  final categories = <String, int>{};
  int get net => incoming - outgoing;
}

const maxCsvBytes = 5 * 1024 * 1024;

List<StatementEntry> parseStarlingCsv(String csv) {
  final input = StatementCsv.parse(csv);
  if (input.format != StatementFormat.starling) {
    throw const FormatException('Choose a Starling GBP transaction summary.');
  }
  return input.read().rows;
}

DateTime? _date(String value) {
  final uk = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(value);
  final iso = RegExp(r'^(\d{4})-(\d\d)-(\d\d)$').firstMatch(value);
  if (uk == null && iso == null) return null;
  final y = int.parse(uk?[3] ?? iso![1]!);
  final m = int.parse((uk ?? iso!)[2]!);
  final d = int.parse(uk?[1] ?? iso![3]!);
  final date = DateTime.utc(y, m, d);
  return date.year == y && date.month == m && date.day == d ? date : null;
}

int? parsePence(String value) {
  final match =
      RegExp(r'^([+-]?)£?(\d{1,10}|\d{1,3}(?:,\d{3}){1,2})(?:\.(\d{1,2}))?$')
          .firstMatch(value);
  if (match == null) return null;
  final pounds = int.parse(match[2]!.replaceAll(',', ''));
  final pence = int.parse((match[3] ?? '').padRight(2, '0'));
  return (match[1] == '-' ? -1 : 1) * (pounds * 100 + pence);
}
