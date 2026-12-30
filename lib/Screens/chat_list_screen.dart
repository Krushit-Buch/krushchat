import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Groups/member_picker_screen.dart';
import 'package:krushchat/Screens/Groups/new_group_screen.dart';
import 'package:krushchat/Screens/Profile/profile_screen.dart';
import 'package:krushchat/Screens/chat_screen.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/initials_avatar.dart';
import 'package:krushchat/widgets/krush_loader.dart';
import '../models/user_model.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  final ChatService _chatService = ChatService();
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _showSearchResults = false;
  Timer? _searchDebounce;
  Future<List<UserModel>>? _searchFuture;

  // Chats removed locally before the server confirms (keeps Dismissible happy).
  final Set<String> _hiddenChatIds = {};

  // Last chat list the recent-chats stream delivered; search filters it
  // locally so existing chats match instantly and by any part of the name.
  List<ChatPreview> _latestChats = const [];

  // Created once so rebuilds (search typing, swipes) don't resubscribe and
  // re-decrypt every preview.
  late final Stream<List<ChatPreview>> _recentChats = _chatService.recentChats;
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _myProfile =
      UserService.publicDoc(
        FirebaseAuth.instance.currentUser?.uid ?? '_',
      ).snapshots();
  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;

    return Scaffold(
      backgroundColor: colors.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(colors),
            _buildSearchBar(colors),
            Expanded(
              child: AnimatedSwitcher(
                duration: AppTheme.durationFast,
                child: _showSearchResults
                    ? _buildSearchResults(colors)
                    : _buildRecentChats(colors),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Header ──────────────────────────────────────────────────────────────────
  // Large "Chats" title; my avatar opens Profile; one action, New group.
  Widget _buildHeader(AppColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                'Chats',
                style: AppTextStyles.displayLarge.copyWith(
                  color: colors.textPrimary,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'New group',
            icon: Icon(Icons.group_add_outlined, color: colors.textPrimary),
            onPressed: _openNewGroup,
          ),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: _myProfile,
            builder: (context, snapshot) {
              final data = snapshot.data?.data();
              final username = (data?['username'] as String?) ?? '';
              final photoUrl = data?['photoUrl'] as String?;
              // Label comes from Semantics only; the tooltip is visual, or
              // VoiceOver reads "Profile Profile".
              return Tooltip(
                message: 'Profile',
                excludeFromSemantics: true,
                child: Semantics(
                  button: true,
                  label: 'Profile',
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () {
                      FocusManager.instance.primaryFocus?.unfocus();
                      Get.to(() => const ProfileScreen());
                    },
                    radius: 24,
                    // 48 dp target around a 32 dp avatar.
                    child: SizedBox.square(
                      dimension: 48,
                      child: Center(
                        child: InitialsAvatar(
                          photoUrl: photoUrl,
                          name: username,
                          radius: 16,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // ── Search bar ───────────────────────────────────────────────────────────────
  Widget _buildSearchBar(AppColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        controller: _searchController,
        style: AppTextStyles.bodyLarge.copyWith(color: colors.textPrimary),
        textInputAction: TextInputAction.search,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          hintText: 'Search',
          isDense: true,
          filled: true,
          fillColor: colors.surfaceRaised,
          prefixIcon: Icon(
            Icons.search_rounded,
            color: colors.textMuted,
            size: 20,
          ),
          suffixIcon: _showSearchResults
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: Icon(
                    Icons.close_rounded,
                    color: colors.textMuted,
                    size: 20,
                  ),
                  onPressed: _clearSearch,
                )
              : null,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            borderSide: BorderSide(color: colors.primary, width: 1.5),
          ),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
        onChanged: (value) {
          final query = value.trim().toLowerCase();
          setState(() {
            _searchQuery = query;
            _showSearchResults = query.isNotEmpty;
            // Don't show the previous query's results under the new one.
            _searchFuture = null;
          });
          // Debounce so each keystroke doesn't hit Firestore.
          _searchDebounce?.cancel();
          _searchDebounce = Timer(const Duration(milliseconds: 350), () {
            if (!mounted) return;
            setState(() {
              _searchFuture = query.isEmpty
                  ? null
                  : _chatService.searchUsers(query);
            });
          });
        },
      ),
    );
  }

  // ── Search results ───────────────────────────────────────────────────────────
  Widget _buildSearchResults(AppColors colors) {
    // Existing chats: local, instant, matched anywhere in the name.
    final chatMatches = _latestChats
        .where((c) => c.title.toLowerCase().contains(_searchQuery))
        .toList();
    final chatUids = {
      for (final c in chatMatches)
        if (c.otherUser != null) c.otherUser!.uid,
    };

    return FutureBuilder<List<UserModel>>(
      key: ValueKey('search:$_searchQuery'),
      future: _searchFuture,
      builder: (context, snapshot) {
        final peopleLoading =
            _searchFuture == null ||
            snapshot.connectionState == ConnectionState.waiting;
        final peopleFailed = !peopleLoading && snapshot.hasError;
        if (peopleFailed) {
          logDebug('Search error (${snapshot.error.runtimeType})');
        }
        // People already in a chat are listed once, under Chats.
        final people = (peopleLoading || peopleFailed)
            ? const <UserModel>[]
            : (snapshot.data ?? const <UserModel>[])
                  .where((u) => !chatUids.contains(u.uid))
                  .toList();

        if (chatMatches.isEmpty && peopleLoading) {
          return const Center(child: KrushSpinner());
        }
        if (chatMatches.isEmpty && peopleFailed) {
          return _buildEmptyState(
            colors: colors,
            icon: Icons.cloud_off_rounded,
            title: 'Search failed',
            subtitle: 'Check your connection and try again.',
          );
        }
        if (chatMatches.isEmpty && people.isEmpty) {
          return _buildEmptyState(
            colors: colors,
            icon: Icons.search_off_rounded,
            title: 'Nobody found',
            subtitle:
                'Search by the start of a name, or type someone\'s full email address.',
          );
        }

        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (chatMatches.isNotEmpty) ...[
              _SearchSectionLabel(text: 'Chats', colors: colors),
              for (final chat in chatMatches)
                _SearchUserCard(
                  name: chat.title,
                  photoUrl: chat.photoUrl,
                  isGroup: chat.isGroup,
                  colors: colors,
                  actionLabel: 'Open',
                  onTap: () => _openChat(chat),
                ),
            ],
            if (peopleLoading || peopleFailed || people.isNotEmpty) ...[
              _SearchSectionLabel(text: 'People', colors: colors),
              if (peopleLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: KrushSpinner()),
                )
              else if (peopleFailed)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Text(
                    'Couldn\'t search for people. Check your connection.',
                    style: AppTextStyles.bodyMedium.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                )
              else
                for (final user in people)
                  _SearchUserCard(
                    name: user.username,
                    photoUrl: user.photoUrl,
                    colors: colors,
                    actionLabel: 'Message',
                    onTap: () => _startChat(user),
                  ),
            ],
          ],
        );
      },
    );
  }

  // ── Recent chats ─────────────────────────────────────────────────────────────
  Widget _buildRecentChats(AppColors colors) {
    return StreamBuilder<List<ChatPreview>>(
      key: const ValueKey('chats'),
      stream: _recentChats,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: KrushSpinner());
        }

        final chats = (snapshot.data ?? const <ChatPreview>[])
            .where((c) => !_hiddenChatIds.contains(c.chatId))
            .toList();
        _latestChats = chats;

        if (chats.isEmpty) {
          return _buildEmptyState(
            colors: colors,
            icon: Icons.chat_bubble_outline_rounded,
            title: 'No chats yet',
            subtitle:
                'Search for someone above to start a chat, or tap the group '
                'icon to create a group.',
          );
        }
        return ListView.separated(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.only(top: 4, bottom: 24),
          itemCount: chats.length,
          // Hairline inset to the text column (16 + 48 avatar + 16).
          separatorBuilder: (_, _) => const Divider(indent: 80),
          itemBuilder: (context, index) {
            final chat = chats[index];
            return _ChatTile(
              chat: chat,
              username: chat.title,
              photoUrl: chat.photoUrl,
              colors: colors,
              onTap: () => _openChat(chat),
              onClear: () => _clearChat(chat.chatId),
              onDelete: () async {
                final confirmed =
                    await _showDeleteDialog(context, chat) ?? false;
                if (confirmed) _deleteChat(chat.chatId);
                return confirmed;
              },
            );
          },
        );
      },
    );
  }

  // ── Empty state ──────────────────────────────────────────────────────────────
  Widget _buildEmptyState({
    required AppColors colors,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(40, 0, 40, 64),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: colors.textMuted),
            const SizedBox(height: 16),
            Text(
              title,
              style: AppTextStyles.headlineMedium.copyWith(
                fontSize: 20,
                color: colors.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: AppTextStyles.bodyMedium.copyWith(
                color: colors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // ── Helpers ──────────────────────────────────────────────────────────────────
  Future<bool?> _showDeleteDialog(
    BuildContext context,
    ChatPreview chat,
  ) async {
    final colors = Theme.of(context).extension<AppColors>()!;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete chat?'),
        content: Text(
          chat.isGroup
              ? 'This removes ${chat.title} from your list and hides its messages on your side. You stay in the group, and it comes back when someone sends a message. To stop getting messages, leave the group in Group info.'
              : 'This removes the chat with ${chat.title} from your list and hides its messages on your side. ${chat.title} keeps their copy. It comes back if they message you again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: TextButton.styleFrom(foregroundColor: colors.textSecondary),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete', style: TextStyle(color: colors.error)),
          ),
        ],
      ),
    );
  }

  /// Clear for me only — the other participant keeps their messages.
  Future<void> _clearChat(String chatId) async {
    try {
      await _chatService.clearChat(chatId);
    } catch (e) {
      logDebug('Clear chat error (${e.runtimeType})');
      _showError('Couldn\'t clear the chat. Try again.');
    }
  }

  /// Remove from my list until a new message arrives.
  Future<void> _deleteChat(String chatId) async {
    setState(() => _hiddenChatIds.add(chatId));
    try {
      await _chatService.deleteChat(chatId);
    } catch (e) {
      logDebug('Delete chat error (${e.runtimeType})');
      if (mounted) setState(() => _hiddenChatIds.remove(chatId));
      _showError('Couldn\'t delete the chat. Try again.');
    } finally {
      // Once the server confirms, the stream filters it out by itself, and a
      // future message must make it reappear.
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _hiddenChatIds.remove(chatId));
      });
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _openChat(ChatPreview chat) {
    if (!chat.isGroup) {
      _startChat(chat.otherUser!);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    Get.to(() => ChatScreen.group(chatId: chat.chatId, title: chat.title));
  }

  void _openNewGroup() {
    FocusManager.instance.primaryFocus?.unfocus();
    // Recent direct contacts as suggestions (deleted accounts left out).
    final suggestions = [
      for (final c in _latestChats)
        if (!c.isGroup && !c.peerDeleted && c.otherUser != null) c.otherUser!,
    ];
    Get.to(
      () => MemberPickerScreen(
        title: 'New group',
        actionLabel: 'Next',
        maxSelected: GroupService.maxMembers - 1,
        suggestions: suggestions,
        onDone: (members) async {
          await Get.to(() => NewGroupScreen(members: members));
        },
      ),
    );
  }

  void _startChat(UserModel otherUser) {
    // Otherwise the search field regains focus (and the keyboard) on return.
    FocusManager.instance.primaryFocus?.unfocus();
    Get.to(() => ChatScreen(otherUser: otherUser));
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _searchFuture = null;
      _showSearchResults = false;
    });
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Search results
// ─────────────────────────────────────────────────────────────────────────────
class _SearchSectionLabel extends StatelessWidget {
  final String text;
  final AppColors colors;

  const _SearchSectionLabel({required this.text, required this.colors});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: AppTextStyles.sectionLabel.copyWith(
            color: colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// One search hit: a plain row, the whole row is the target; the action word
/// on the right says what a tap does.
class _SearchUserCard extends StatelessWidget {
  final String name;
  final String? photoUrl;
  final bool isGroup;
  final AppColors colors;
  final String actionLabel;
  final VoidCallback onTap;

  const _SearchUserCard({
    required this.name,
    required this.photoUrl,
    required this.colors,
    required this.actionLabel,
    required this.onTap,
    this.isGroup = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$name, $actionLabel',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              isGroup
                  ? const GroupAvatar(radius: 20)
                  : InitialsAvatar(photoUrl: photoUrl, name: name, radius: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  name,
                  style: AppTextStyles.bodyLarge.copyWith(
                    color: colors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                actionLabel,
                style: AppTextStyles.labelMedium.copyWith(
                  fontSize: 14,
                  color: colors.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chat tile
// ─────────────────────────────────────────────────────────────────────────────
class _ChatTile extends StatelessWidget {
  final ChatPreview chat;
  final String username;
  final String? photoUrl;
  final AppColors colors;
  final VoidCallback onTap;
  final VoidCallback onClear;
  final Future<bool> Function() onDelete;

  const _ChatTile({
    required this.chat,
    required this.username,
    required this.photoUrl,
    required this.colors,
    required this.onTap,
    required this.onClear,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final unread = chat.unreadCount > 0;
    final onError = Theme.of(context).colorScheme.onError;
    return Dismissible(
      key: Key(chat.chatId),
      background: _swipeBg(
        color: colors.surfaceRaised,
        foreground: colors.textPrimary,
        icon: Icons.clear_all_rounded,
        label: 'Clear',
        alignment: Alignment.centerLeft,
      ),
      secondaryBackground: _swipeBg(
        color: colors.error,
        foreground: onError,
        icon: Icons.delete_outline_rounded,
        label: 'Delete',
        alignment: Alignment.centerRight,
      ),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.endToStart) {
          return await onDelete();
        } else {
          onClear();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Chat cleared on your side')),
          );
          return false;
        }
      },
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              chat.isGroup
                  ? const GroupAvatar(radius: 24)
                  : InitialsAvatar(
                      photoUrl: photoUrl,
                      name: username,
                      radius: 24,
                    ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(
                            username,
                            style: AppTextStyles.titleMedium.copyWith(
                              color: colors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (chat.lastTimestamp != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            _formatTimestamp(chat.lastTimestamp!),
                            style: AppTextStyles.labelSmall.copyWith(
                              color: unread ? colors.primary : colors.textMuted,
                              fontWeight: unread
                                  ? FontWeight.w500
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            chat.lastMessage ??
                                (chat.peerDeleted
                                    ? 'Account deleted'
                                    : 'No messages yet'),
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: unread
                                  ? colors.textPrimary
                                  : colors.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (unread) ...[
                          const SizedBox(width: 8),
                          _UnreadBadge(count: chat.unreadCount, colors: colors),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _swipeBg({
    required Color color,
    required Color foreground,
    required IconData icon,
    required String label,
    required AlignmentGeometry alignment,
  }) {
    return Container(
      color: color,
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: foreground, size: 24),
          const SizedBox(height: 4),
          Text(
            label,
            style: AppTextStyles.labelSmall.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }

  String _formatTimestamp(Timestamp ts) {
    final dt = ts.toDate();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final msgDay = DateTime(dt.year, dt.month, dt.day);

    if (msgDay == today) {
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } else if (msgDay == yesterday) {
      return 'Yesterday';
    } else {
      return '${dt.day}/${dt.month}';
    }
  }
}

/// Unread count: the one accent badge in the list.
class _UnreadBadge extends StatelessWidget {
  final int count;
  final AppColors colors;

  const _UnreadBadge({required this.count, required this.colors});

  @override
  Widget build(BuildContext context) {
    final text = count > 99 ? '99+' : '$count';
    return Semantics(
      label: '$count unread',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 20),
        height: 20,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          text,
          style: AppTextStyles.labelSmall.copyWith(
            color: colors.onPrimary,
            fontWeight: FontWeight.w500,
            height: 1,
          ),
        ),
      ),
    );
  }
}
