import 'package:flutter_test/flutter_test.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/group_service.dart';

/// Pure group helpers: no Firebase calls.
void main() {
  group('GroupService.validateTitle', () {
    test('rejects empty and whitespace-only names', () {
      expect(GroupService.validateTitle(''), isNotNull);
      expect(GroupService.validateTitle('   '), isNotNull);
    });

    test('accepts up to 50 characters, trimmed', () {
      expect(GroupService.validateTitle('  Weekend plans  '), isNull);
      expect(GroupService.validateTitle('a' * 50), isNull);
      expect(GroupService.validateTitle('a' * 51), isNotNull);
    });
  });

  group('GroupInfo.fromData', () {
    test('parses members and admin of a group document', () {
      final info = GroupInfo.fromData('g-abcdefghij0123456789', {
        'type': 'group',
        'participants': ['a', 'b', 7, null, 'c'],
        'admin': 'a',
      });
      expect(info, isNotNull);
      expect(info!.members, ['a', 'b', 'c']);
      expect(info.isAdmin('a'), isTrue);
      expect(info.isAdmin('b'), isFalse);
    });

    test('is null for direct chats and missing documents', () {
      expect(
        GroupInfo.fromData('a_b', {
          'participants': ['a', 'b'],
        }),
        isNull,
      );
      expect(GroupInfo.fromData('g-abcdefghij0123456789', null), isNull);
    });

    test('malformed admin is never anyone', () {
      final info = GroupInfo.fromData('g-abcdefghij0123456789', {
        'participants': ['a'],
        'admin': 42,
      });
      expect(info!.isAdmin('a'), isFalse);
    });
  });

  group('GroupService.staleTitleMembers', () {
    final oldKey = 'a' * 64;
    final newKey = 'b' * 64;
    final aliceKey = 'c' * 64;
    Map<String, dynamic> doc(Map<String, String> wrapKeys) => {
      'meta': {
        'wraps': {
          for (final e in wrapKeys.entries)
            e.key: {'k': '00', 'n': '00', 'pk': e.value},
        },
      },
    };

    test('flags a member whose wrap was sealed for an old key', () {
      final data = doc({'alice': aliceKey, 'carol': oldKey});
      expect(
        GroupService.staleTitleMembers(data, {
          'alice': aliceKey,
          'carol': newKey,
        }),
        ['carol'],
      );
    });

    test('nothing stale when every wrap matches the current key', () {
      final data = doc({'alice': aliceKey, 'carol': newKey});
      expect(
        GroupService.staleTitleMembers(data, {
          'alice': aliceKey,
          'carol': newKey,
        }),
        isEmpty,
      );
    });

    test('flags a member with no wrap at all', () {
      final data = doc({'alice': aliceKey});
      expect(GroupService.staleTitleMembers(data, {'carol': newKey}), [
        'carol',
      ]);
    });

    test('skips members without a usable key', () {
      final data = doc({'carol': oldKey});
      expect(
        GroupService.staleTitleMembers(data, {'carol': null, 'dan': 'xyz'}),
        isEmpty,
      );
    });

    test('a missing or malformed meta makes every keyed member stale', () {
      expect(GroupService.staleTitleMembers(null, {'carol': newKey}), [
        'carol',
      ]);
      expect(GroupService.staleTitleMembers({'meta': 'x'}, {'carol': newKey}), [
        'carol',
      ]);
    });
  });

  group('ChatService parsing', () {
    test('isGroupId only matches the g- prefix', () {
      expect(ChatService.isGroupId('g-abcdefghij0123456789'), isTrue);
      expect(ChatService.isGroupId('alice_bob'), isFalse);
    });

    test('unreadFor ignores non-numbers and negatives', () {
      final data = {
        'unread': {'a': 3, 'b': 'x', 'c': -2, 'd': 2.0},
      };
      expect(ChatService.unreadFor(data, 'a'), 3);
      expect(ChatService.unreadFor(data, 'b'), 0);
      expect(ChatService.unreadFor(data, 'c'), 0);
      expect(ChatService.unreadFor(data, 'd'), 2);
      expect(ChatService.unreadFor(data, 'missing'), 0);
      expect(ChatService.unreadFor({'unread': 'oops'}, 'a'), 0);
      expect(ChatService.unreadFor(null, 'a'), 0);
    });

    test('membersOf drops non-string entries', () {
      expect(ChatService.membersOf({'participants': 'a'}), isEmpty);
      expect(
        ChatService.membersOf({
          'participants': ['a', 1, 'b'],
        }),
        ['a', 'b'],
      );
    });
  });
}
