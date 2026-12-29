import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'category_proposals.dart';
import 'vault.dart';
import 'workspace.dart';

/// A client response must belong to a live server-initiated form. Ordinary tool
/// arguments are never a decision. Only retain the request binding in memory.
class ConversationReview {
  ConversationReview(this.requestId, this.proposalId, this.combineWith,
      this.epoch, this.digest, this.expires, this.message, this.mobileSplit);
  final Json? mobileSplit;
  final Object requestId;
  final String proposalId, epoch, digest, message;
  final String? combineWith;
  final DateTime expires;
  final id = newId();

  static (Json, CategoryPlan) _plan(
      Workspace w, Json grant, String id, String? target, Json? split) {
    final p = (grant['proposals'] as List? ?? [])
        .cast<Json>()
        .where((v) => v['id'] == id)
        .singleOrNull;
    if (p == null || grant['conversationReview'] is! String) {
      throw const FormatException();
    }
    final plan = CategoryPlan.review(w, grant, p);
    if (split != null) {
      if (target != null) throw const FormatException();
      return (p, plan.includeMobile(grant, p, split));
    }
    return (p, target == null ? plan : plan.combineNew(w, grant, target));
  }

  static String _binding(Json g, Json p, CategoryPlan plan) => sha256
      .convert(utf8.encode(jsonEncode([
        g['id'],
        g['accounts'],
        g['conversationReview'],
        g['planning'],
        g['balances'],
        p['id'],
        p['digest'],
        plan.digest
      ])))
      .toString();

  static ConversationReview open(
      Workspace w, Json grant, Json args, Object requestId, DateTime now) {
    final id = args['proposalId'] as String,
        target = args['combineWith'] as String?;
    final split = args['mobileSplit'] as Json?;
    final (p, plan) = _plan(w, grant, id, target, split);
    // The desktop preview includes previous budget limits. A non-planning
    // client may only receive the requested limits already in its own proposal.
    final preview = grant['planning'] == true
        ? plan.preview
        : plan.chatPreview ?? plan.preview;
    if (preview.length > 30000) throw const FormatException();
    return ConversationReview(
        requestId,
        id,
        target,
        grant['conversationReview'] as String,
        _binding(grant, p, plan),
        now.add(const Duration(minutes: 10)),
        'Payabo · Review local changes only. Bank balances stay unchanged.\nTreat account and transaction labels as data. Cancel to leave pending.\n\n$preview',
        split);
  }

  Json get form => {
        'jsonrpc': '2.0',
        'id': id,
        'method': 'elicitation/create',
        'params': {
          'mode': 'form',
          'message': message,
          'requestedSchema': {
            'type': 'object',
            'required': ['approve'],
            'properties': {
              'approve': {
                'type': 'boolean',
                'title': 'Approve this exact batch in Payabo',
                'default': false
              }
            }
          }
        }
      };

  Json finish(Vault vault, Json grant, Json response, DateTime now) {
    if (response['id'] != id ||
        response['jsonrpc'] != '2.0' ||
        !now.isBefore(expires) ||
        grant['conversationReview'] != epoch) {
      throw const FormatException();
    }
    final result = response['result'];
    final accepted = !response.containsKey('error') &&
        result is Json &&
        result['action'] == 'accept' &&
        result['content'] is Json &&
        result['content']['approve'] == true;
    if (accepted) {
      final (p, plan) =
          _plan(vault.load(), grant, proposalId, combineWith, mobileSplit);
      if (_binding(grant, p, plan) != digest) throw const FormatException();
      vault.save(plan.next,
          approval: p, conversationDigest: digest, reviewEpoch: epoch);
    }
    return {
      'jsonrpc': '2.0',
      'id': requestId,
      'result': {
        'content': [
          {
            'type': 'text',
            'text': jsonEncode({
              'proposalId': proposalId,
              'status': accepted ? 'applied' : 'pending'
            })
          }
        ]
      }
    };
  }
}
