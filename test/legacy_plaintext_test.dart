import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/encryption_service.dart';

/// Legacy plaintext messages (`encrypted == false`, pre-E2EE builds) must
/// never show their stored text. See docs/security.md (2026-12-09).
void main() {
  test(
    'encrypted == false returns legacyPlaintext, never the content',
    () async {
      final result = await EncryptionService.instance.decryptMessage(
        data: {'encrypted': false, 'content': 'top secret message'},
        chatId: 'a_b',
        myUid: 'a',
        peerUid: 'b',
      );

      expect(result.isOk, isFalse);
      expect(result.error, DecryptError.legacyPlaintext);
      expect(result.text, isNull);
      expect(result.displayText, isNot(contains('top secret')));
    },
  );
}
