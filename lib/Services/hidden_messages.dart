import 'package:get_storage/get_storage.dart';

/// "Delete for me": message ids hidden on this device only (like WhatsApp).
/// Nothing is sent to the server. A reinstall or a restored chat backup
/// shows them again (documented in docs/security.md).
class HiddenMessages {
  HiddenMessages._();

  static const int maxPerChat = 1000;

  static String _key(String uid, String chatId) => 'hidden_msgs_${uid}_$chatId';

  static Set<String> forChat(String uid, String chatId) {
    final raw = GetStorage().read<List<dynamic>>(_key(uid, chatId));
    return raw == null ? <String>{} : raw.whereType<String>().toSet();
  }

  static Future<void> hide(String uid, String chatId, String messageId) async {
    final ids = forChat(uid, chatId).toList()..add(messageId);
    // Oldest drop off first: they are the least likely to still be loaded.
    final kept = ids.length > maxPerChat
        ? ids.sublist(ids.length - maxPerChat)
        : ids;
    await GetStorage().write(_key(uid, chatId), kept.toSet().toList());
  }

  /// Undo of [hide].
  static Future<void> unhide(
    String uid,
    String chatId,
    String messageId,
  ) async {
    final ids = forChat(uid, chatId)..remove(messageId);
    await GetStorage().write(_key(uid, chatId), ids.toList());
  }

  /// Account deletion: forget every hidden id of [uid].
  static Future<void> clearAll(String uid) async {
    final box = GetStorage();
    final prefix = 'hidden_msgs_${uid}_';
    final keys = box.getKeys<Iterable<dynamic>>().whereType<String>().where(
      (k) => k.startsWith(prefix),
    );
    for (final k in keys.toList()) {
      await box.remove(k);
    }
  }
}
