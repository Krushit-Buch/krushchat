import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Groups/group_info_screen.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/avatar_image.dart';
import 'package:krushchat/widgets/initials_avatar.dart';
import 'package:krushchat/widgets/krush_loader.dart';
import '../models/user_model.dart';

class ChatScreen extends StatefulWidget {
  /// The other person (direct chats only).
  final UserModel? otherUser;

  /// Group chat id (group chats only).
  final String? groupId;

  /// Title to show until the encrypted one is read.
  final String? groupTitle;

  const ChatScreen({super.key, required UserModel this.otherUser})
    : groupId = null,
      groupTitle = null;

  const ChatScreen.group({super.key, required String chatId, String? title})
    : otherUser = null,
      groupId = chatId,
      groupTitle = title;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen>
    with SingleTickerProviderStateMixin {
  final ChatService _chatService = ChatService();
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FocusNode _focusNode = FocusNode();

  bool _isTyping = false;
  bool _isSending = false;
  late final AnimationController _sendBtnCtrl;
  late final Animation<double> _sendBtnScale;

  // Peer key-change warning (trust on first use).
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _peerSub;
  String? _changedPeerKey;

  // Group state.
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _groupSub;
  List<String> _members = const [];
  String? _groupTitle;
  String? _metaIv;
  bool _removed = false;
  final Map<String, UserModel> _profiles = {};
  final Set<String> _profilesRequested = {};
  String _keysCheckedFor = '';
  List<UserModel> _changedMembers = const [];

  bool get _isGroup => widget.groupId != null;

  // Captured once: the screen may still rebuild for a frame after sign-out.
  late final String _currentUserUid = _auth.currentUser?.uid ?? '';
  late final String _chatId =
      widget.groupId ??
      ChatService.chatIdFor(_currentUserUid, widget.otherUser!.uid);

  // Created once (not in build) so rebuilds don't resubscribe.
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _peerDocStream =
      UserService.publicDoc(widget.otherUser!.uid).snapshots();
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _chatDocStream =
      _chatService.chatRef(_chatId).snapshots();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _messagesStream =
      _chatService
          .chatRef(_chatId)
          .collection('messages')
          .orderBy('timestamp', descending: true)
          .limit(100)
          .snapshots();

  @override
  void initState() {
    super.initState();
    if (_isGroup) {
      _groupTitle = widget.groupTitle;
      _groupSub = _chatService
          .chatRef(_chatId)
          .snapshots()
          .listen(
            _onGroupDoc,
            onError: (Object e) {
              // Rules deny reads once I'm no longer a member.
              logDebug('Group listener error (${e.runtimeType})');
              if (mounted) setState(() => _removed = true);
            },
          );
    } else {
      final peer = widget.otherUser!;
      _peerSub = UserService.publicDoc(peer.uid).snapshots().listen(
        (snap) {
          final key = snap.data()?['publicKey'] as String?;
          final changed = EncryptionService.instance.hasPeerKeyChanged(
            peer.uid,
            key,
          );
          final next = changed ? key : null;
          if (mounted && next != _changedPeerKey) {
            setState(() => _changedPeerKey = next);
          }
        },
        onError: (Object e) =>
            logDebug('Peer key listener error (${e.runtimeType})'),
      );
      // Reset my unread counter when the chat is opened.
      _chatService.markMessagesAsRead(chatId: _chatId, otherUid: peer.uid);
    }
    _sendBtnCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _sendBtnScale = Tween<double>(
      begin: 1,
      end: 0.88,
    ).animate(CurvedAnimation(parent: _sendBtnCtrl, curve: Curves.easeInOut));
    _messageController.addListener(() {
      final hasText = _messageController.text.trim().isNotEmpty;
      if (hasText != _isTyping) {
        setState(() => _isTyping = hasText);
      }
    });
  }

  Future<void> _onGroupDoc(DocumentSnapshot<Map<String, dynamic>> snap) async {
    final data = snap.data();
    final members = ChatService.membersOf(data);
    final removed = !snap.exists || !members.contains(_currentUserUid);
    if (mounted) {
      setState(() {
        _members = members;
        _removed = removed;
      });
    }
    if (removed) return;

    if (ChatService.unreadFor(data, _currentUserUid) > 0) {
      _chatService.markMessagesAsRead(chatId: _chatId);
    }

    final meta = data?['meta'];
    final iv = meta is Map ? meta['iv'] as String? : null;
    if (iv != _metaIv) {
      _metaIv = iv;
      final title = await GroupService.titleOf(_chatId, data, _currentUserUid);
      if (mounted && title != null) setState(() => _groupTitle = title);
    }

    final key = (List.of(members)..sort()).join(',');
    if (key != _keysCheckedFor) {
      _keysCheckedFor = key;
      await _refreshMemberKeys();
    }
  }

  /// Reloads member profiles (fresh keys) and the key-change banner.
  Future<void> _refreshMemberKeys() async {
    final others = _members.where((u) => u != _currentUserUid).toList();
    try {
      final profiles = await UserService.fetchProfiles(others);
      if (!mounted) return;
      setState(() {
        _profiles.addAll(profiles);
        _profilesRequested.addAll(others);
        _changedMembers = [
          for (final u in profiles.values)
            if (EncryptionService.instance.hasPeerKeyChanged(
              u.uid,
              u.publicKey,
            ))
              u,
        ];
      });
    } catch (e) {
      logDebug('Member profile load error (${e.runtimeType})');
    }
  }

  /// Names for senders who aren't (or are no longer) known here.
  void _loadSenders(Iterable<String> uids) {
    final missing = uids
        .where((u) => u != _currentUserUid && _profilesRequested.add(u))
        .toList();
    if (missing.isEmpty) return;
    UserService.fetchProfiles(missing, allowCache: true)
        .then((profiles) {
          if (mounted) setState(() => _profiles.addAll(profiles));
        })
        .catchError((Object e) {
          logDebug('Sender profile load error (${e.runtimeType})');
        });
  }

  void _openGroupInfo() {
    FocusManager.instance.primaryFocus?.unfocus();
    Get.to(
      () => GroupInfoScreen(chatId: _chatId),
      transition: Transition.rightToLeft,
    );
  }

  @override
  void dispose() {
    _peerSub?.cancel();
    _groupSub?.cancel();
    _messageController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    _sendBtnCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;

    // Light status-bar icons over the teal app bar, in both themes.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              _isGroup ? _buildGroupAppBar(colors) : _buildAppBar(colors),
              if (!_isGroup && _changedPeerKey != null)
                _KeyChangedBanner(
                  colors: colors,
                  names: [widget.otherUser!.username],
                  onAcknowledge: () {
                    EncryptionService.instance.acceptPeerKey(
                      widget.otherUser!.uid,
                      _changedPeerKey!,
                    );
                    setState(() => _changedPeerKey = null);
                  },
                ),
              if (_isGroup && !_removed && _changedMembers.isNotEmpty)
                _KeyChangedBanner(
                  colors: colors,
                  names: [for (final u in _changedMembers) u.username],
                  onAcknowledge: () {
                    for (final u in _changedMembers) {
                      final key = u.publicKey;
                      if (key != null) {
                        EncryptionService.instance.acceptPeerKey(u.uid, key);
                      }
                    }
                    setState(() => _changedMembers = const []);
                  },
                ),
              Expanded(child: _buildMessageList(colors)),
              _isGroup && _removed
                  ? _buildRemovedNotice(colors)
                  : _buildInputDock(colors),
            ],
          ),
        ),
      ),
    );
  }

  // ── App bar ──────────────────────────────────────────────────────────────────
  Widget _buildAppBar(AppColors colors) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 10.h),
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
      // The teal bar runs under the status bar; its content stays below it.
      child: SafeArea(
        bottom: false,
        child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _peerDocStream,
          builder: (context, snapshot) {
            final data = snapshot.data?.data();
            final username = data?['username'] ?? widget.otherUser!.username;
            final photoUrl = data?['photoUrl'] as String?;

            return Row(
              children: [
                // Back button
                IconButton(
                  tooltip: 'Back',
                  icon: const Icon(
                    Icons.arrow_back_ios_new_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  onPressed: () => Get.back(),
                ),

                // Avatar
                _ChatAvatar(photoUrl: photoUrl, name: username, radius: 20.r),

                SizedBox(width: 10.w),

                // Name & status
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
                          fontSize: 16.sp,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 8.w),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildGroupAppBar(AppColors colors) {
    final title = _groupTitle ?? GroupService.fallbackTitle;
    final subtitle = _removed
        ? 'You\'re not in this group'
        : _members.isEmpty
        ? 'Tap for group info'
        : '${_members.length} members · tap for info';
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 10.h),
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
        child: Row(
          children: [
            IconButton(
              tooltip: 'Back',
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: Colors.white,
                size: 20,
              ),
              onPressed: () => Get.back(),
            ),
            Expanded(
              child: Semantics(
                button: true,
                label: '$title, group info',
                excludeSemantics: true,
                child: InkWell(
                  onTap: _removed ? null : _openGroupInfo,
                  borderRadius: BorderRadius.circular(12.r),
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 4.h),
                    child: Row(
                      children: [
                        GroupAvatar(radius: 20.r, onBrand: true),
                        SizedBox(width: 10.w),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16.sp,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                subtitle,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(215),
                                  fontSize: 12.sp,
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
              ),
            ),
            SizedBox(width: 8.w),
          ],
        ),
      ),
    );
  }

  Widget _buildRemovedNotice(AppColors colors) {
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(20.w, 16.h, 20.w, 16.h),
        color: colors.surface,
        child: Row(
          children: [
            Icon(Icons.group_off_rounded, color: colors.textSecondary),
            SizedBox(width: 12.w),
            Expanded(
              child: Text(
                'You\'re no longer in this group, so you can\'t send messages.',
                style: TextStyle(
                  fontSize: 13.sp,
                  height: 1.4,
                  color: colors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Message list ─────────────────────────────────────────────────────────────
  Widget _buildMessageList(AppColors colors) {
    // Outer stream: chat doc, for my "clear chat" timestamp.
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _chatDocStream,
      builder: (context, chatSnap) {
        final clearedAt = ChatService.timestampFor(
          chatSnap.data?.data()?['clearedAt'],
          _currentUserUid,
        );
        return _buildMessages(colors, clearedAt);
      },
    );
  }

  Widget _buildMessages(AppColors colors, Timestamp? clearedAt) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _messagesStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: KrushSpinner());
        }

        if (snapshot.hasError && !snapshot.hasData) {
          logDebug('Messages stream error (${snapshot.error.runtimeType})');
          return _buildLoadError(colors);
        }

        // "Clear chat" is per user: hide messages at or before my clearedAt.
        // Pending local writes have a null timestamp and are always shown.
        // v3 messages with no key for me were sent before I joined: hidden.
        final docs = (snapshot.data?.docs ?? const []).where((d) {
          final m = d.data();
          final wraps = m['wraps'];
          if (m['v'] == 3 &&
              (wraps is! Map || !wraps.containsKey(_currentUserUid))) {
            return false;
          }
          if (clearedAt == null) return true;
          final ts = m['timestamp'] as Timestamp?;
          return ts == null || ts.compareTo(clearedAt) > 0;
        }).toList();

        if (docs.isEmpty) {
          return _buildEmptyConversation(colors);
        }

        if (_isGroup) {
          _loadSenders(
            docs.map((d) => d.data()['senderId']).whereType<String>(),
          );
        } else {
          // Only hit Firestore when there is something to mark as read.
          final hasUnreadIncoming = docs.any((d) {
            final m = d.data();
            return m['senderId'] != _currentUserUid &&
                (m['status'] as Map?)?['read'] != true;
          });
          if (hasUnreadIncoming) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _chatService.markMessagesAsRead(
                chatId: _chatId,
                otherUid: widget.otherUser!.uid,
              );
            });
          }
        }

        return ListView.builder(
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          reverse: true,
          padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 16.h),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data();
            final isMe = data['senderId'] == _currentUserUid;

            // Show date separator if previous message was a different day
            bool showDate = false;
            if (index == docs.length - 1) {
              showDate = true;
            } else {
              final prev = docs[index + 1].data();
              final currTs = (data['timestamp'] as Timestamp?)?.toDate();
              final prevTs = (prev['timestamp'] as Timestamp?)?.toDate();
              if (currTs != null && prevTs != null) {
                final currDay = DateTime(currTs.year, currTs.month, currTs.day);
                final prevDay = DateTime(prevTs.year, prevTs.month, prevTs.day);
                showDate = currDay != prevDay;
              }
            }

            final bool isOldestMessage = index == docs.length - 1;
            final senderId = data['senderId'] as String?;
            // Groups: name above the first of a run from the same sender.
            final showSender =
                _isGroup &&
                !isMe &&
                (showDate ||
                    isOldestMessage ||
                    docs[index + 1].data()['senderId'] != senderId);
            final sender = _isGroup
                ? (_profiles[senderId] ??
                      UserModel(
                        uid: senderId ?? '',
                        username: _profilesRequested.contains(senderId)
                            ? 'Former member'
                            : '…',
                      ))
                : widget.otherUser!;

            return Column(
              children: [
                if (isOldestMessage) ...[
                  _E2eeNoticeBanner(colors: colors),
                  SizedBox(height: 12.h),
                ],
                if (showDate) _DateDivider(data['timestamp'], colors),
                _MessageBubble(
                  key: ValueKey(docs[index].id),
                  data: data,
                  isMe: isMe,
                  colors: colors,
                  sender: sender,
                  isGroup: _isGroup,
                  showSenderName: showSender,
                  chatId: _chatId,
                  messageId: docs[index].id,
                  cacheId: docs[index].reference.path,
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildLoadError(AppColors colors) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 40.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _isGroup ? Icons.group_off_rounded : Icons.cloud_off_rounded,
              size: 40.r,
              color: colors.brandTeal,
            ),
            SizedBox(height: 12.h),
            Text(
              _isGroup
                  ? 'You can\'t see this group\'s messages because you\'re '
                        'no longer in it.'
                  : 'Couldn\'t load messages. Check your connection.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.sp,
                height: 1.5,
                color: colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyConversation(AppColors colors) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: EdgeInsets.all(24.r),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  colors.brandTeal.withAlpha(18),
                  colors.primary.withAlpha(18),
                ],
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.waving_hand_rounded,
              size: 42.r,
              color: colors.brandTeal,
            ),
          ),
          SizedBox(height: 16.h),
          Text(
            'Say hello! 👋',
            style: TextStyle(
              fontSize: 20.sp,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          SizedBox(height: 8.h),
          Text(
            'Be the first to send a message.',
            style: TextStyle(fontSize: 13.sp, color: colors.textSecondary),
          ),
          SizedBox(height: 24.h),
          _E2eeNoticeBanner(colors: colors),
        ],
      ),
    );
  }

  // ── Input dock ───────────────────────────────────────────────────────────────
  Widget _buildInputDock(AppColors colors) {
    return Container(
      padding: EdgeInsets.fromLTRB(12.w, 10.h, 12.w, 10.h),
      decoration: BoxDecoration(
        color: colors.surface,
        boxShadow: [
          BoxShadow(
            color: colors.textSecondary.withAlpha(20),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Text field
          Expanded(
            child: Container(
              constraints: BoxConstraints(maxHeight: 120.h),
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(24.r),
                border: Border.all(color: colors.textSecondary.withAlpha(40)),
              ),
              child: TextField(
                controller: _messageController,
                focusNode: _focusNode,
                maxLines: null,
                // Keyboard must not learn from private message text.
                enableIMEPersonalizedLearning: false,
                inputFormatters: [
                  LengthLimitingTextInputFormatter(
                    ChatService.maxMessageLength,
                  ),
                ],
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                style: TextStyle(fontSize: 14.sp, color: colors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Type a message…',
                  hintStyle: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 14.sp,
                  ),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 16.w,
                    vertical: 12.h,
                  ),
                ),
              ),
            ),
          ),

          SizedBox(width: 8.w),

          // Send button
          ScaleTransition(
            scale: _sendBtnScale,
            child: GestureDetector(
              onTapDown: (_) => _sendBtnCtrl.forward(),
              onTapUp: (_) {
                _sendBtnCtrl.reverse();
                _sendMessage();
              },
              onTapCancel: () => _sendBtnCtrl.reverse(),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 48.r,
                height: 48.r,
                decoration: BoxDecoration(
                  gradient: _isTyping
                      ? LinearGradient(
                          colors: [colors.brandTeal, colors.secondary],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : LinearGradient(
                          colors: [
                            colors.textSecondary.withAlpha(80),
                            colors.textSecondary.withAlpha(60),
                          ],
                        ),
                  shape: BoxShape.circle,
                  boxShadow: _isTyping
                      ? [
                          BoxShadow(
                            color: colors.brandTeal.withAlpha(80),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : [],
                ),
                child: Icon(
                  Icons.send_rounded,
                  color: Colors.white,
                  size: 20.r,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _isSending) return;
    _messageController.clear();
    await _send(text);
  }

  /// Sends [text]. On failure the text is put back in the input and the
  /// snackbar's Retry re-sends this exact text (not whatever is typed later).
  Future<void> _send(String text, {bool isRetry = false}) async {
    if (_isSending) return;
    HapticFeedback.lightImpact();
    _isSending = true;

    try {
      if (_isGroup) {
        await _chatService.sendGroupMessage(chatId: _chatId, content: text);
      } else {
        await _chatService.sendDirectMessage(
          receiverId: widget.otherUser!.uid,
          content: text,
        );
      }
      // A successful retry: drop the restored copy so it isn't sent twice.
      if (isRetry && _messageController.text.trim() == text) {
        _messageController.clear();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          );
        }
      });
    } catch (e) {
      logDebug('Send error (${e.runtimeType})');
      if (!mounted) return;
      // Give the user their text back so nothing is lost.
      if (_messageController.text.isEmpty) {
        _messageController.text = text;
        _messageController.selection = TextSelection.collapsed(
          offset: text.length,
        );
      }
      final reason = e is ChatSendException
          ? e.message
          : 'Check your connection and try again.';
      // A member's key may have changed since the banner was last checked.
      if (_isGroup) _refreshMemberKeys();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Message not sent. $reason'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () => _send(text, isRetry: true),
          ),
        ),
      );
    } finally {
      _isSending = false;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Message bubble
// ─────────────────────────────────────────────────────────────────────────────
class _MessageBubble extends StatefulWidget {
  final Map<String, dynamic> data;
  final bool isMe;
  final AppColors colors;

  /// Who sent it (the other person in a direct chat).
  final UserModel sender;
  final bool isGroup;
  final bool showSenderName;
  final String chatId;
  final String messageId;
  final String cacheId;

  const _MessageBubble({
    super.key,
    required this.data,
    required this.isMe,
    required this.colors,
    required this.sender,
    required this.isGroup,
    required this.showSenderName,
    required this.chatId,
    required this.messageId,
    required this.cacheId,
  });

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  late Future<DecryptResult> _decrypted;

  @override
  void initState() {
    super.initState();
    _decrypted = _decrypt();
  }

  Future<DecryptResult> _decrypt() {
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    if (myUid == null) {
      return Future.value(const DecryptResult.fail(DecryptError.failed));
    }
    return EncryptionService.instance.decryptMessage(
      data: widget.data,
      chatId: widget.chatId,
      myUid: myUid,
      peerUid: widget.isGroup ? null : widget.sender.uid,
      messageId: widget.messageId,
      cacheId: widget.cacheId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final isMe = widget.isMe;
    final colors = widget.colors;
    final sender = widget.sender;
    final ts = (data['timestamp'] as Timestamp?) ?? Timestamp.now();
    final timeStr = _formatTime(ts);
    final bool isEncrypted = data['encrypted'] == true;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 3.h),
      child: Row(
        mainAxisAlignment: isMe
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Other user avatar (small)
          if (!isMe) ...[
            // Groups: avatar only on the first of a run, space otherwise.
            if (!widget.isGroup || widget.showSenderName)
              _ChatAvatar(
                photoUrl: sender.photoUrl,
                name: sender.username,
                radius: 14.r,
              )
            else
              SizedBox(width: 28.r),
            SizedBox(width: 6.w),
          ],

          // Bubble
          Flexible(
            child: Container(
              constraints: BoxConstraints(maxWidth: 280.w),
              padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
              decoration: BoxDecoration(
                gradient: isMe
                    ? LinearGradient(
                        colors: [colors.brandTeal, colors.secondary],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: isMe ? null : colors.surface,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(18.r),
                  topRight: Radius.circular(18.r),
                  bottomLeft: isMe
                      ? Radius.circular(18.r)
                      : Radius.circular(4.r),
                  bottomRight: isMe
                      ? Radius.circular(4.r)
                      : Radius.circular(18.r),
                ),
                boxShadow: [
                  BoxShadow(
                    color: (isMe ? colors.brandTeal : colors.textSecondary)
                        .withAlpha(25),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: isMe
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  if (widget.showSenderName) ...[
                    Text(
                      sender.username,
                      style: TextStyle(
                        color: InitialsAvatar.colorFor(sender.username),
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2.h),
                  ],
                  // Message content
                  FutureBuilder<DecryptResult>(
                    future: _decrypted,
                    initialData: EncryptionService.instance.cachedResult(
                      widget.cacheId,
                    ),
                    builder: (context, snapshot) {
                      final result = snapshot.data;
                      final baseColor = isMe
                          ? Colors.white
                          : colors.textPrimary;
                      if (result == null) {
                        return Text(
                          'Decrypting…',
                          style: TextStyle(
                            color: baseColor.withAlpha(180),
                            fontSize: 14.sp,
                            height: 1.4,
                          ),
                        );
                      }
                      if (!result.isOk) {
                        // Icon + text, not colour alone.
                        return Semantics(
                          label: result.displayText,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 14.r,
                                color: baseColor.withAlpha(200),
                              ),
                              SizedBox(width: 6.w),
                              Flexible(
                                child: Text(
                                  result.displayText,
                                  style: TextStyle(
                                    color: baseColor.withAlpha(220),
                                    fontSize: 13.sp,
                                    fontStyle: FontStyle.italic,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }
                      return Text(
                        result.text ?? '',
                        style: TextStyle(
                          color: baseColor,
                          fontSize: 14.sp,
                          height: 1.4,
                        ),
                      );
                    },
                  ),
                  SizedBox(height: 4.h),
                  // Time + status
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isEncrypted) ...[
                        Icon(
                          Icons.lock_rounded,
                          size: 10.r,
                          color: isMe
                              ? Colors.white.withAlpha(170)
                              : colors.brandTeal,
                        ),
                        SizedBox(width: 3.w),
                      ],
                      Text(
                        timeStr,
                        style: TextStyle(
                          color: isMe
                              ? Colors.white.withAlpha(170)
                              : colors.textSecondary,
                          fontSize: 10.sp,
                        ),
                      ),
                      // Read receipts are direct-chat only (for now).
                      if (isMe && !widget.isGroup) ...[
                        SizedBox(width: 4.w),
                        Icon(
                          _statusIcon(data['status']),
                          size: 13.r,
                          color: Colors.white.withAlpha(170),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),

          // My avatar (small)
          if (isMe) ...[SizedBox(width: 6.w), _SelfAvatar(colors: colors)],
        ],
      ),
    );
  }

  IconData _statusIcon(Map? status) {
    if (status == null) return Icons.check_rounded;
    if (status['read'] == true) return Icons.done_all_rounded;
    return Icons.done_rounded;
  }

  String _formatTime(Timestamp ts) {
    final dt = ts.toDate();
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Date divider
// ─────────────────────────────────────────────────────────────────────────────
class _DateDivider extends StatelessWidget {
  final dynamic timestamp;
  final AppColors colors;

  const _DateDivider(this.timestamp, this.colors);

  @override
  Widget build(BuildContext context) {
    String label = 'Today';
    if (timestamp is Timestamp) {
      final dt = (timestamp as Timestamp).toDate();
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterday = today.subtract(const Duration(days: 1));
      final day = DateTime(dt.year, dt.month, dt.day);
      if (day == today) {
        label = 'Today';
      } else if (day == yesterday) {
        label = 'Yesterday';
      } else {
        label = '${dt.day}/${dt.month}/${dt.year}';
      }
    }

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 12.h),
      child: Row(
        children: [
          Expanded(child: Divider(color: colors.textSecondary.withAlpha(40))),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 10.w),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 4.h),
              decoration: BoxDecoration(
                color: colors.textSecondary.withAlpha(20),
                borderRadius: BorderRadius.circular(20.r),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.sp,
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          Expanded(child: Divider(color: colors.textSecondary.withAlpha(40))),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Avatar helpers
// ─────────────────────────────────────────────────────────────────────────────
class _ChatAvatar extends StatelessWidget {
  final String? photoUrl;
  final String name;
  final double radius;

  const _ChatAvatar({
    required this.photoUrl,
    required this.name,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final initials = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final hue = (initials.codeUnitAt(0) * 47) % 360;
    final bgColor = HSLColor.fromAHSL(1, hue.toDouble(), 0.55, 0.45).toColor();

    final image = avatarImageProvider(photoUrl);
    return CircleAvatar(
      radius: radius,
      backgroundColor: bgColor,
      backgroundImage: image,
      child: image == null
          ? Text(
              initials,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: (radius * 0.7).sp,
              ),
            )
          : null,
    );
  }
}

class _SelfAvatar extends StatelessWidget {
  final AppColors colors;

  const _SelfAvatar({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final auth = AuthController.to;
      final name = auth.myUsername.value;
      final initial = name.isNotEmpty ? name[0].toUpperCase() : 'M';
      final image = avatarImageProvider(auth.myPhotoUrl.value);

      return CircleAvatar(
        radius: 14.r,
        backgroundColor: colors.primary.withAlpha(30),
        backgroundImage: image,
        child: image == null
            ? Text(
                initial,
                style: TextStyle(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                  fontSize: 12.sp,
                ),
              )
            : null,
      );
    });
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Security key changed banner
// ─────────────────────────────────────────────────────────────────────────────
class _KeyChangedBanner extends StatelessWidget {
  final AppColors colors;
  final List<String> names;
  final VoidCallback onAcknowledge;

  const _KeyChangedBanner({
    required this.colors,
    required this.names,
    required this.onAcknowledge,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        width: double.infinity,
        margin: EdgeInsets.fromLTRB(12.w, 10.h, 12.w, 0),
        padding: EdgeInsets.fromLTRB(14.w, 10.h, 6.w, 10.h),
        decoration: BoxDecoration(
          color: colors.error.withAlpha(22),
          borderRadius: BorderRadius.circular(12.r),
          border: Border.all(color: colors.error.withAlpha(90)),
        ),
        child: Row(
          children: [
            Icon(Icons.gpp_maybe_rounded, size: 20.r, color: colors.error),
            SizedBox(width: 10.w),
            Expanded(
              child: Text(
                names.length == 1
                    ? '${names.first}\'s security key changed. This happens '
                          'when they reinstall KrushChat or sign in on a new '
                          'phone. If you didn\'t expect this, confirm with them '
                          'before sharing anything sensitive.'
                    : 'Security keys changed for ${names.join(', ')}. This '
                          'happens when someone reinstalls KrushChat or signs '
                          'in on a new phone. Sending is paused until you tap '
                          'OK.',
                style: TextStyle(
                  fontSize: 12.sp,
                  height: 1.4,
                  color: colors.textPrimary,
                ),
              ),
            ),
            SizedBox(width: 4.w),
            // TextButton keeps a 48dp minimum touch target.
            TextButton(
              onPressed: onAcknowledge,
              child: Text(
                'OK',
                style: TextStyle(
                  color: colors.error,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.sp,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// E2EE Notice Banner
// ─────────────────────────────────────────────────────────────────────────────
class _E2eeNoticeBanner extends StatelessWidget {
  final AppColors colors;

  const _E2eeNoticeBanner({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.symmetric(horizontal: 20.w, vertical: 4.h),
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 8.h),
      decoration: BoxDecoration(
        color: colors.brandTeal.withAlpha(15),
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(color: colors.brandTeal.withAlpha(40), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_rounded, size: 14.r, color: colors.brandTeal),
          SizedBox(width: 8.w),
          Flexible(
            child: Text(
              'Messages are end-to-end encrypted. Nobody outside of this chat can read them.',
              style: TextStyle(
                fontSize: 11.sp,
                color: colors.textSecondary,
                height: 1.3,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
