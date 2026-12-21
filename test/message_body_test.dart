import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/message_body.dart';

void main() {
  test('plain text round-trips', () {
    final body = MessageBody.decode(const MessageBody('hello ✓').encode())!;
    expect(body.text, 'hello ✓');
    expect(body.reply, isNull);
  });

  test('reply round-trips with a one-line, capped quote', () {
    final long = 'line one\nline two ${'x' * 200}';
    final encoded = MessageBody(
      'answer',
      reply: ReplyRef(id: 'Abc123', senderId: 'uidB', quote: long),
    ).encode();
    final body = MessageBody.decode(encoded)!;
    expect(body.text, 'answer');
    expect(body.reply!.id, 'Abc123');
    expect(body.reply!.senderId, 'uidB');
    expect(body.reply!.quote.contains('\n'), isFalse);
    expect(body.reply!.quote.runes.length, MessageBody.maxQuoteLength);
    expect(body.reply!.quote.endsWith('…'), isTrue);
  });

  test('quote never splits an emoji', () {
    final q = MessageBody.quoteOf('😀' * 150);
    expect(q.runes.length, MessageBody.maxQuoteLength);
    expect(utf8.decode(utf8.encode(q)), q);
  });

  test('malformed bodies are rejected', () {
    for (final raw in ['', 'plain', '[]', '{"x":1}', '{"t":5}']) {
      expect(MessageBody.decode(raw), isNull, reason: raw);
    }
  });

  test('a malformed reply drops only the reply', () {
    for (final r in [
      '{"id":"bad id!","s":"u","q":"x"}',
      '{"id":"ok","s":""}',
      '"nope"',
    ]) {
      final body = MessageBody.decode('{"t":"hi","r":$r}');
      expect(body?.text, 'hi', reason: r);
      expect(body?.reply, isNull, reason: r);
    }
  });

  test('a user typing JSON is still just text', () {
    const typed = '{"t":"fake","r":{"id":"x","s":"y"}}';
    final body = MessageBody.decode(const MessageBody(typed).encode())!;
    expect(body.text, typed);
    expect(body.reply, isNull);
  });
}
