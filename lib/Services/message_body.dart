import 'dart:convert';

/// What a message replies to. Lives inside the encrypted body, so the server
/// never learns which message is being answered.
class ReplyRef {
  /// Message id of the original.
  final String id;

  /// Sender uid of the original.
  final String senderId;

  /// Short excerpt of the original, shown when it isn't loaded (or was
  /// edited/deleted since; the live copy wins when it is loaded).
  final String quote;

  const ReplyRef({
    required this.id,
    required this.senderId,
    required this.quote,
  });
}

/// Expense ledger notice (v0.2 step 5): this message announces that a ledger
/// entry was added, edited or deleted. Inside the encrypted body.
class ExpenseRef {
  static const String added = 'a';
  static const String edited = 'e';
  static const String deleted = 'd';

  /// Entry id in `chats/{chatId}/expenses`.
  final String id;

  /// [added], [edited] or [deleted].
  final String op;

  const ExpenseRef({required this.id, required this.op});
}

/// Plaintext of a message with `f: 1` (v0.2 step 4): a JSON envelope
///   {"t": text, "r"?: {"id": messageId, "s": senderUid, "q": quote},
///    "x"?: {"id": entryId, "o": "a"|"e"|"d"}}
/// Messages without `f` carry the bare text. Pure; unit-tested in
/// `test/message_body_test.dart`.
class MessageBody {
  /// Value of the message document's `f` field for this format.
  static const int format = 1;

  static const int maxQuoteLength = 100;

  /// Ceiling for the encoded body in UTF-8 bytes. Rules cap message content
  /// at 40000 hex (20000 bytes) including the 48-byte commitment and tag.
  static const int maxEncodedBytes = 19000;

  static final RegExp _messageId = RegExp(r'^[A-Za-z0-9]{1,40}$');

  final String text;
  final ReplyRef? reply;

  /// Set on expense notices (shown as a card, not a bubble). `text` is the
  /// readable fallback for builds that don't know notices.
  final ExpenseRef? expense;

  const MessageBody(this.text, {this.reply, this.expense});

  String encode() => jsonEncode({
    't': text,
    if (reply != null)
      'r': {'id': reply!.id, 's': reply!.senderId, 'q': quoteOf(reply!.quote)},
    if (expense != null) 'x': {'id': expense!.id, 'o': expense!.op},
  });

  /// Parses [raw] (the decrypted plaintext of an `f: 1` message). Returns
  /// null for anything malformed. A malformed reply drops only the reply.
  static MessageBody? decode(String raw) {
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final text = map['t'];
      if (text is! String) return null;
      return MessageBody(
        text,
        reply: _reply(map['r']),
        expense: _expense(map['x']),
      );
    } catch (_) {
      return null;
    }
  }

  static ExpenseRef? _expense(Object? x) {
    if (x is! Map) return null;
    final id = x['id'];
    final op = x['o'];
    if (id is! String || !_messageId.hasMatch(id)) return null;
    if (op != ExpenseRef.added &&
        op != ExpenseRef.edited &&
        op != ExpenseRef.deleted) {
      return null;
    }
    return ExpenseRef(id: id, op: op as String);
  }

  static ReplyRef? _reply(Object? r) {
    if (r is! Map) return null;
    final id = r['id'];
    final s = r['s'];
    final q = r['q'];
    if (id is! String || !_messageId.hasMatch(id)) return null;
    if (s is! String || s.isEmpty || s.length > 128) return null;
    return ReplyRef(id: id, senderId: s, quote: q is String ? quoteOf(q) : '');
  }

  /// One line, at most [maxQuoteLength] characters (grapheme-safe enough:
  /// never splits a surrogate pair).
  static String quoteOf(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final runes = line.runes.toList();
    if (runes.length <= maxQuoteLength) return line;
    return '${String.fromCharCodes(runes.take(maxQuoteLength - 1))}…';
  }

  /// UTF-8 size of the encoded body.
  int get encodedBytes => utf8.encode(encode()).length;
}
