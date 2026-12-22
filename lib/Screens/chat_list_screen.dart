import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Groups/member_picker_screen.dart';
import 'package:krushchat/Screens/Groups/new_group_screen.dart';
import 'package:krushchat/Screens/Profile/profile_screen.dart';
import 'package:krushchat/Screens/chat_screen.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/avatar_image.dart';
import 'package:krushchat/widgets/initials_avatar.dart';
import 'package:krushchat/widgets/krush_loader.dart';
import '../models/user_model.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen>
    with SingleTickerProviderStateMixin {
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
  late final AnimationController _fabAnim;

  @override
  void initState() {
    super.initState();
    _fabAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..forward();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _fabAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: colors.background,
        body: Column(
          children: [
            _buildHeader(colors, isDark),
            _buildSearchBar(colors),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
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
  Widget _buildHeader(AppColors colors, bool isDark) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 14.h),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [colors.brandTeal, colors.brandTeal.withAlpha(210)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.brandTeal.withAlpha(60),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SafeArea(
        bottom: false,
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _myProfile,
          builder: (context, snapshot) {
            final data = snapshot.data?.data();
            final username = data?['username'] ?? 'KrushChat';
            final photoUrl = data?['photoUrl'] as String?;

            return Row(
              children: [
                // User avatar
                GestureDetector(
                  onTap: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    Get.to(
                      () => const ProfileScreen(),
                      transition: Transition.rightToLeft,
                    );
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withAlpha(180),
                        width: 2.5,
                      ),
                    ),
                    child: CircleAvatar(
                      radius: 16.r,
                      backgroundColor: Colors.white.withAlpha(40),
                      backgroundImage: avatarImageProvider(photoUrl),
                      child: avatarImageProvider(photoUrl) == null
                          ? Text(
                              username.isNotEmpty
                                  ? username[0].toUpperCase()
                                  : '?',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 16.sp,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),

                SizedBox(width: 12.w),

                // Username + subtitle
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        username,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 17.sp,
                          letterSpacing: 0.2,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),

                _HeaderAction(
                  tooltip: 'New group',
                  icon: const Icon(
                    Icons.group_add_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                  onTap: _openNewGroup,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ── Search bar ───────────────────────────────────────────────────────────────
  Widget _buildSearchBar(AppColors colors) {
    return Container(
      margin: EdgeInsets.fromLTRB(16.w, 14.h, 16.w, 0),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18.r),
        boxShadow: [
          BoxShadow(
            color: colors.textSecondary.withAlpha(20),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        controller: _searchController,
        style: TextStyle(color: colors.textPrimary, fontSize: 14.sp),
        decoration: InputDecoration(
          hintText: 'Search people or chats…',
          hintStyle: TextStyle(color: colors.textSecondary, fontSize: 14.sp),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: colors.textSecondary,
            size: 20,
          ),
          suffixIcon: _showSearchResults
              ? IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    color: colors.textSecondary,
                    size: 20,
                  ),
                  onPressed: _clearSearch,
                )
              : null,
          border: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(
            horizontal: 16.w,
            vertical: 14.h,
          ),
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
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 12.h),
          children: [
            if (chatMatches.isNotEmpty) ...[
              _SearchSectionLabel(text: 'Chats', colors: colors),
              for (final chat in chatMatches) ...[
                _SearchUserCard(
                  name: chat.title,
                  photoUrl: chat.photoUrl,
                  isGroup: chat.isGroup,
                  colors: colors,
                  actionLabel: 'Open',
                  onTap: () => _openChat(chat),
                ),
                SizedBox(height: 8.h),
              ],
            ],
            if (peopleLoading || peopleFailed || people.isNotEmpty) ...[
              if (chatMatches.isNotEmpty) SizedBox(height: 8.h),
              _SearchSectionLabel(text: 'People', colors: colors),
              if (peopleLoading)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 16.h),
                  child: const Center(child: KrushSpinner()),
                )
              else if (peopleFailed)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 12.h),
                  child: Text(
                    'Couldn\'t search for people. Check your connection.',
                    style: TextStyle(
                      fontSize: 13.sp,
                      color: colors.textSecondary,
                    ),
                  ),
                )
              else
                for (final user in people) ...[
                  _SearchUserCard(
                    name: user.username,
                    photoUrl: user.photoUrl,
                    colors: colors,
                    actionLabel: 'Message',
                    onTap: () => _startChat(user),
                  ),
                  SizedBox(height: 8.h),
                ],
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
        return ListView.builder(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.symmetric(horizontal: 0, vertical: 10.h),
          itemCount: chats.length,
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
        padding: EdgeInsets.symmetric(horizontal: 40.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88.r,
              height: 88.r,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    colors.brandTeal.withAlpha(20),
                    colors.primary.withAlpha(20),
                  ],
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 40.r, color: colors.brandTeal),
            ),
            SizedBox(height: 20.h),
            Text(
              title,
              style: TextStyle(
                fontSize: 18.sp,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            SizedBox(height: 8.h),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 13.sp,
                color: colors.textSecondary,
                height: 1.5,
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
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20.r),
        ),
        title: Text(
          'Delete chat?',
          style: TextStyle(
            color: colors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          chat.isGroup
              ? 'This removes ${chat.title} from your list and hides its messages on your side. You stay in the group, and it comes back when someone sends a message. To stop getting messages, leave the group in Group info.'
              : 'This removes the chat with ${chat.title} from your list and hides its messages on your side. ${chat.title} keeps their copy. It comes back if they message you again.',
          style: TextStyle(color: colors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: colors.textSecondary),
            ),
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  void _openChat(ChatPreview chat) {
    if (!chat.isGroup) {
      _startChat(chat.otherUser!);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    Get.to(
      () => ChatScreen.group(chatId: chat.chatId, title: chat.title),
      transition: Transition.rightToLeft,
      duration: const Duration(milliseconds: 300),
    );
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
          await Get.to(
            () => NewGroupScreen(members: members),
            transition: Transition.rightToLeft,
          );
        },
      ),
      transition: Transition.rightToLeft,
      duration: const Duration(milliseconds: 300),
    );
  }

  void _startChat(UserModel otherUser) {
    // Otherwise the search field regains focus (and the keyboard) on return.
    FocusManager.instance.primaryFocus?.unfocus();
    Get.to(
      () => ChatScreen(otherUser: otherUser),
      transition: Transition.rightToLeft,
      duration: const Duration(milliseconds: 300),
    );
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
// Header icon button
// ─────────────────────────────────────────────────────────────────────────────
class _HeaderAction extends StatelessWidget {
  final Widget icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HeaderAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: Material(
          color: Colors.white.withAlpha(20),
          borderRadius: BorderRadius.circular(12.r),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12.r),
            // 48dp touch target.
            child: SizedBox(width: 48, height: 48, child: Center(child: icon)),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Search user card
// ─────────────────────────────────────────────────────────────────────────────
class _SearchSectionLabel extends StatelessWidget {
  final String text;
  final AppColors colors;

  const _SearchSectionLabel({required this.text, required this.colors});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(4.w, 4.h, 4.w, 8.h),
      child: Semantics(
        header: true,
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            fontSize: 12.sp,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
            color: colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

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
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(16.r),
      elevation: 0,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16.r),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
          child: Row(
            children: [
              isGroup
                  ? GroupAvatar(radius: 16.r)
                  : _Avatar(
                      photoUrl: photoUrl,
                      name: name,
                      colors: colors,
                      radius: 16.r,
                    ),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Container(
                padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [colors.brandTeal, colors.secondary],
                  ),
                  borderRadius: BorderRadius.circular(20.r),
                ),
                child: Text(
                  actionLabel,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w600,
                  ),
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
    return Dismissible(
      key: Key(chat.chatId),
      background: _swipeBg(
        color: colors.primary,
        icon: Icons.clear_all_rounded,
        alignment: Alignment.centerLeft,
      ),
      secondaryBackground: _swipeBg(
        color: colors.error,
        icon: Icons.delete_rounded,
        alignment: Alignment.centerRight,
      ),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.endToStart) {
          return await onDelete();
        } else {
          onClear();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Chat cleared on your side'),
              backgroundColor: colors.brandTeal,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12.r),
              ),
            ),
          );
          return false;
        }
      },
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 10.h),
          child: Row(
            children: [
              // Avatar with unread badge
              Stack(
                clipBehavior: Clip.none,
                children: [
                  chat.isGroup
                      ? GroupAvatar(radius: 22.r)
                      : _Avatar(
                          photoUrl: photoUrl,
                          name: username,
                          colors: colors,
                          radius: 22.r,
                        ),
                  if (chat.unreadCount > 0)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Container(
                        padding: EdgeInsets.all(4.r),
                        constraints: BoxConstraints(
                          minWidth: 20.r,
                          minHeight: 20.r,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [colors.brandTeal, colors.secondary],
                          ),
                          borderRadius: BorderRadius.circular(12.r),
                          border: Border.all(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            width: 2,
                          ),
                        ),
                        child: Center(
                          child: Text(
                            chat.unreadCount > 99
                                ? '99+'
                                : '${chat.unreadCount}',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 10.sp,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),

              SizedBox(width: 14.w),

              // Content
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            username,
                            style: TextStyle(
                              fontSize: 15.sp,
                              fontWeight: chat.unreadCount > 0
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: colors.textPrimary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (chat.lastTimestamp != null)
                          Text(
                            _formatTimestamp(chat.lastTimestamp!),
                            style: TextStyle(
                              fontSize: 11.sp,
                              color: chat.unreadCount > 0
                                  ? colors.brandTeal
                                  : colors.textSecondary,
                              fontWeight: chat.unreadCount > 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                    SizedBox(height: 3.h),
                    Text(
                      chat.lastMessage ??
                          (chat.peerDeleted
                              ? 'Account deleted'
                              : 'No messages yet'),
                      style: TextStyle(
                        fontSize: 13.sp,
                        color: colors.textSecondary,
                        fontWeight: chat.unreadCount > 0
                            ? FontWeight.w500
                            : FontWeight.w400,
                      ),
                      overflow: TextOverflow.ellipsis,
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
    required IconData icon,
    required AlignmentGeometry alignment,
  }) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [color, color.withAlpha(200)]),
      ),
      alignment: alignment,
      padding: EdgeInsets.symmetric(horizontal: 24.w),
      child: Icon(icon, color: Colors.white, size: 26),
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

// ─────────────────────────────────────────────────────────────────────────────
// Reusable Avatar widget
// ─────────────────────────────────────────────────────────────────────────────
class _Avatar extends StatelessWidget {
  final String? photoUrl;
  final String name;
  final AppColors colors;
  final double radius;

  const _Avatar({
    required this.photoUrl,
    required this.name,
    required this.colors,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final initials = name.isNotEmpty ? name[0].toUpperCase() : '?';

    // Generate a stable color per initial
    final hue = (initials.codeUnitAt(0) * 47) % 360;
    final bgColor = HSLColor.fromAHSL(1, hue.toDouble(), 0.55, 0.45).toColor();

    return CircleAvatar(
      radius: radius,
      backgroundColor: bgColor,
      backgroundImage: avatarImageProvider(photoUrl),
      child: avatarImageProvider(photoUrl) == null
          ? Text(
              initials,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: (radius * 0.65).sp,
              ),
            )
          : null,
    );
  }
}
