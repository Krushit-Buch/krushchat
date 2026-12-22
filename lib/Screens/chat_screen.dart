import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Expenses/expenses_screen.dart';
import 'package:krushchat/Screens/Groups/group_info_screen.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/Services/hidden_messages.dart';
import 'package:krushchat/Services/message_body.dart';
import 'package:krushchat/Services/receipts.dart';
import 'package:krushchat/Services/typing_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/controllers/auth_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/utils/message_format.dart';
import 'package:krushchat/widgets/avatar_image.dart';
import 'package:krushchat/widgets/chat/format_menu.dart';
import 'package:krushchat/widgets/chat/formatted_text.dart';
import 'package:krushchat/widgets/chat/message_actions_sheet.dart';
import 'package:krushchat/widgets/chat/message_ticks.dart';
import 'package:krushchat/widgets/chat/reaction_chips.dart';
import 'package:krushchat/widgets/chat/reply_quote.dart';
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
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
  Map<String, dynamic>? _groupData;
  // Name decrypted here from `meta` (never the list's fallback text).
  String? _decryptedTitle;
  // Admin title re-seal: tried at most once per `meta` version.
  String? _resealTriedFor;

  // Ticks, typing, reply/edit, delete for me (v0.2 step 4).
  StreamSubscription<Map<String, Receipt>>? _receiptSub;
  Map<String, Receipt> _receipts = const {};
  StreamSubscription<Map<String, DateTime>>? _typingSub;
  Map<String, DateTime> _typingRaw = const {};
  Timer? _typingTick;
  Set<String> _hidden = {};
  Timestamp? _readUpTo;
  _ReplyDraft? _replyTo;
  _EditDraft? _editing;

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
      _chatService.markMessagesAsRead(chatId: _chatId);
    }
    WidgetsBinding.instance.addObserver(this);
    _hidden = HiddenMessages.forChat(_currentUserUid, _chatId);
    _receiptSub = ReceiptService.instance.watch(_chatId).listen(
      (r) {
        if (mounted) setState(() => _receipts = r);
      },
      onError: (Object e) =>
          logDebug('Receipts listener error (${e.runtimeType})'),
    );
    _typingSub = TypingService.instance
        .watch(_chatId, _currentUserUid)
        .listen(
          _onTyping,
          onError: (Object e) =>
              logDebug('Typing listener error (${e.runtimeType})'),
        );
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
      // Edits aren't announced as typing.
      if (_editing != null || _removed) return;
      if (hasText) {
        TypingService.instance.ping(_chatId);
      } else {
        TypingService.instance.stop(_chatId);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Rebuild: messages that arrived in the background are read now.
      if (mounted) setState(() {});
    } else {
      TypingService.instance.stop(_chatId);
    }
  }

  void _onTyping(Map<String, DateTime> raw) {
    if (!mounted) return;
    setState(() => _typingRaw = raw);
    // Re-check freshness while someone is shown typing (their doc may never
    // be deleted if their app was killed).
    _typingTick ??= Timer.periodic(const Duration(seconds: 2), (t) {
      if (!mounted ||
          TypingService.activeTypers(_typingRaw, DateTime.now()).isEmpty) {
        t.cancel();
        _typingTick = null;
      }
      if (mounted) setState(() {});
    });
  }

  /// App bar text for whoever is typing, or null.
  String? get _typingLabel {
    final active = TypingService.activeTypers(_typingRaw, DateTime.now());
    final names = [
      for (final uid in active)
        if (_isGroup ? _members.contains(uid) : uid == widget.otherUser!.uid)
          _isGroup
              ? (_profiles[uid]?.username ?? 'Someone')
              : widget.otherUser!.username,
    ];
    return TypingService.label(names, isGroup: _isGroup);
  }

  /// Display name of [uid] in this chat ("You" for me).
  String _nameFor(String? uid) {
    if (uid == _currentUserUid) return 'You';
    if (!_isGroup) return widget.otherUser!.username;
    return _profiles[uid]?.username ?? 'Former member';
  }

  Future<void> _onGroupDoc(DocumentSnapshot<Map<String, dynamic>> snap) async {
    final data = snap.data();
    _groupData = data;
    final members = ChatService.membersOf(data);
    final removed = !snap.exists || !members.contains(_currentUserUid);
    if (mounted) {
      setState(() {
        _members = members;
        _removed = removed;
      });
    }
    if (removed) return;

    if (ChatService.unreadFor(data, _currentUserUid) > 0 &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
      _chatService.markMessagesAsRead(chatId: _chatId);
    }

    final meta = data?['meta'];
    final iv = meta is Map ? meta['iv'] as String? : null;
    if (iv != _metaIv) {
      _metaIv = iv;
      final title = await GroupService.titleOf(_chatId, data, _currentUserUid);
      _decryptedTitle = title;
      if (mounted && title != null) setState(() => _groupTitle = title);
    }

    final key = (List.of(members)..sort()).join(',');
    if (key != _keysCheckedFor) {
      _keysCheckedFor = key;
      await _refreshMemberKeys();
    }
    await _maybeResealTitle();
  }

  /// Admin only: a member on a new key (new device, no backup) sees
  /// "Group" until the name is re-encrypted for that key. Runs in the
  /// background once every key change here is acknowledged (TOFU holds),
  /// at most once per `meta` version, so a failure can't loop.
  Future<void> _maybeResealTitle() async {
    final data = _groupData;
    final title = _decryptedTitle;
    if (data == null ||
        title == null ||
        _removed ||
        _changedMembers.isNotEmpty ||
        data['admin'] != _currentUserUid) {
      return;
    }
    final meta = data['meta'];
    final version = meta is Map ? meta['iv'] as String? : null;
    if (version == null || version == _resealTriedFor) return;
    final stale = GroupService.staleTitleMembers(data, {
      for (final uid in _members)
        if (uid != _currentUserUid && _profiles.containsKey(uid))
          uid: _profiles[uid]!.publicKey,
    });
    if (stale.isEmpty) return;
    _resealTriedFor = version;
    try {
      await GroupService.resealTitleIfStale(_chatId, title);
    } catch (e) {
      logDebug('Group title re-seal skipped (${e.runtimeType})');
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

  String get _chatTitle => _isGroup
      ? (_groupTitle ?? GroupService.fallbackTitle)
      : widget.otherUser!.username;

  void _openExpenses({String? entryId}) {
    if (_removed) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Get.to(
      () => ExpensesScreen(
        chatId: _chatId,
        chatTitle: _chatTitle,
        openEntryId: entryId,
      ),
      transition: Transition.rightToLeft,
    );
  }

  Widget _expensesAction() => IconButton(
    tooltip: 'Expenses',
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    icon: const Icon(Icons.receipt_long_rounded, color: Colors.white),
    onPressed: () => _openExpenses(),
  );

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
    _receiptSub?.cancel();
    _typingSub?.cancel();
    _typingTick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    TypingService.instance.stop(_chatId);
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
                    _maybeResealTitle();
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
                      if (_typingLabel != null)
                        Text(
                          _typingLabel!,
                          style: TextStyle(
                            color: Colors.white.withAlpha(215),
                            fontSize: 12.sp,
                            fontStyle: FontStyle.italic,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                _expensesAction(),
                SizedBox(width: 4.w),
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
        : _typingLabel ??
              (_members.isEmpty
                  ? 'Tap for group info'
                  : '${_members.length} members · tap for info');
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
            if (!_removed) _expensesAction(),
            SizedBox(width: _removed ? 8.w : 4.w),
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
        // Tombstones (deleted for everyone) have no keys left, so in a group
        // they're hidden only if no newer than the last message I can't
        // read (no join time is stored); in a direct chat they always show.
        final all = snapshot.data?.docs ?? const [];
        _markReadUpTo(all);
        bool noKeyForMe(Map<String, dynamic> m) {
          final wraps = m['wraps'];
          return m['v'] == 3 &&
              m['deleted'] != true &&
              (wraps is! Map || !wraps.containsKey(_currentUserUid));
        }

        Timestamp? beforeJoin;
        if (_isGroup) {
          for (final d in all) {
            final m = d.data();
            final ts = m['timestamp'];
            if (ts is Timestamp && noKeyForMe(m)) {
              if (beforeJoin == null || ts.compareTo(beforeJoin) > 0) {
                beforeJoin = ts;
              }
            }
          }
        }
        final docs = all.where((d) {
          if (_hidden.contains(d.id)) return false;
          final m = d.data();
          if (noKeyForMe(m)) return false;
          if (m['deleted'] == true && beforeJoin != null) {
            final ts = m['timestamp'];
            if (ts is Timestamp && ts.compareTo(beforeJoin) <= 0) return false;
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
        }
        final byId = {for (final d in docs) d.id: d.data()};
        final members = _isGroup
            ? _members
            : [_currentUserUid, widget.otherUser!.uid];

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
                  // The iv changes on every edit: a new cache entry.
                  cacheId: '${docs[index].reference.path}:${data['iv']}',
                  tick: isMe
                      ? Receipts.tickFor(
                          message: data,
                          pending: docs[index].metadata.hasPendingWrites,
                          members: members,
                          receipts: _receipts,
                        )
                      : null,
                  nameFor: _nameFor,
                  originalOf: (id) => byId[id],
                  canInteract: !_removed,
                  onActions: (result, reactions) => _onMessageActions(
                    docs[index].id,
                    data,
                    result,
                    reactions,
                  ),
                  onReply: (result) =>
                      _startReply(docs[index].id, data, result),
                  onRemoveReaction: () => _react(docs[index].id, data, null),
                  onShowReactions: _showReactions,
                  onOpenExpense: _removed
                      ? null
                      : (id) => _openExpenses(entryId: id),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Advances my read receipt to the newest message from someone else.
  void _markReadUpTo(List<QueryDocumentSnapshot<Map<String, dynamic>>> all) {
    Timestamp? newest;
    for (final d in all) {
      final m = d.data();
      final ts = m['timestamp'];
      if (m['senderId'] == _currentUserUid || ts is! Timestamp) continue;
      newest = ts;
      break; // newest first
    }
    if (newest == null || _removed) return;
    // Only while the chat is on screen: no blue ticks from a backgrounded
    // app that still receives snapshots.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    if (_readUpTo != null && _readUpTo!.compareTo(newest) >= 0) return;
    _readUpTo = newest;
    final upTo = newest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _chatService.markMessagesAsRead(chatId: _chatId, upTo: upTo);
    });
  }

  Future<void> _onMessageActions(
    String messageId,
    Map<String, dynamic> data,
    DecryptResult? result,
    Map<String, String> reactions,
  ) async {
    final colors = Theme.of(context).extension<AppColors>()!;
    FocusManager.instance.primaryFocus?.unfocus();
    final deleted = data['deleted'] == true;
    final notice = result?.expense != null;
    final readable = !deleted && result != null && result.isOk && !notice;
    final active = !_removed;
    final isMe = data['senderId'] == _currentUserUid;
    final choice = await showMessageActions(
      context,
      colors: colors,
      reactions: readable && active && data['v'] == 3
          ? ChatService.reactionChoices
          : null,
      myReaction: reactions[_currentUserUid],
      canReply: readable && active,
      canCopy: readable,
      canEdit: readable && active && ChatService.canEdit(data, _currentUserUid),
      canInfo:
          _isGroup && isMe && !deleted && !notice && data['timestamp'] != null,
    );
    if (choice == null || !mounted) return;
    switch (choice.action) {
      case MessageAction.react:
        await _react(messageId, data, choice.reaction);
      case MessageAction.reply:
        _startReply(messageId, data, result!);
      case MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: result!.text ?? ''));
        _toast('Message copied');
      case MessageAction.edit:
        _startEdit(messageId, result!.text ?? '');
      case MessageAction.info:
        _showInfo(data);
      case MessageAction.delete:
        await _delete(messageId, data, forMeOnly: notice);
    }
  }

  void _toast(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          behavior: SnackBarBehavior.floating,
          action: action,
        ),
      );
  }

  String _reason(Object e) => e is ChatSendException
      ? e.message
      : 'Check your connection and try again.';

  Future<void> _react(
    String messageId,
    Map<String, dynamic> data,
    String? reaction,
  ) async {
    HapticFeedback.selectionClick();
    try {
      await _chatService.setReaction(
        chatId: _chatId,
        messageId: messageId,
        data: data,
        reaction: reaction,
      );
    } catch (e) {
      logDebug('Reaction error (${e.runtimeType})');
      _toast('Reaction not saved. ${_reason(e)}');
    }
  }

  void _startReply(
    String messageId,
    Map<String, dynamic> data,
    DecryptResult result,
  ) {
    if (_removed || !result.isOk) return;
    HapticFeedback.selectionClick();
    final senderId = data['senderId'] as String? ?? '';
    setState(() {
      _editing = null;
      _replyTo = _ReplyDraft(
        id: messageId,
        senderId: senderId,
        name: _nameFor(senderId),
        text: MessageBody.quoteOf(MessageFormat.plain(result.text ?? '')),
      );
    });
    _focusNode.requestFocus();
  }

  void _startEdit(String messageId, String text) {
    TypingService.instance.stop(_chatId);
    setState(() {
      _replyTo = null;
      _editing = _EditDraft(id: messageId, text: text);
    });
    _messageController.text = text;
    _messageController.selection = TextSelection.collapsed(offset: text.length);
    _focusNode.requestFocus();
  }

  void _cancelEdit() {
    setState(() => _editing = null);
    _messageController.clear();
  }

  Future<void> _delete(
    String messageId,
    Map<String, dynamic> data, {
    bool forMeOnly = false,
  }) async {
    final colors = Theme.of(context).extension<AppColors>()!;
    final choice = await confirmDelete(
      context,
      colors: colors,
      canForEveryone:
          !forMeOnly &&
          !_removed &&
          ChatService.canDeleteForEveryone(data, _currentUserUid),
    );
    if (choice == null || !mounted) return;
    if (_editing?.id == messageId) _cancelEdit();
    if (_replyTo?.id == messageId) setState(() => _replyTo = null);

    if (choice == DeleteChoice.forMe) {
      await HiddenMessages.hide(_currentUserUid, _chatId, messageId);
      if (!mounted) return;
      setState(() => _hidden = {..._hidden, messageId});
      _toast(
        'Message deleted for you',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await HiddenMessages.unhide(_currentUserUid, _chatId, messageId);
            if (mounted) {
              setState(() => _hidden = {..._hidden}..remove(messageId));
            }
          },
        ),
      );
      return;
    }
    try {
      await _chatService.deleteForEveryone(
        chatId: _chatId,
        messageId: messageId,
      );
    } catch (e) {
      logDebug('Delete for everyone error (${e.runtimeType})');
      _toast('Message not deleted. ${_reason(e)}');
    }
  }

  /// Per-member delivery and read state of my group message.
  void _showInfo(Map<String, dynamic> data) {
    final colors = Theme.of(context).extension<AppColors>()!;
    final ts = data['timestamp'];
    if (ts is! Timestamp) return;
    final recipients = Receipts.recipientsOf(data, _members);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: 0.6.sh),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20.w, 0, 20.w, 8.h),
                child: Text(
                  'Message info',
                  style: TextStyle(
                    fontSize: 16.sp,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              if (recipients.isEmpty)
                Padding(
                  padding: EdgeInsets.all(20.r),
                  child: Text(
                    'Nobody else in the group can read this message.',
                    style: TextStyle(color: colors.textSecondary),
                  ),
                ),
              for (final uid in recipients)
                Builder(
                  builder: (context) {
                    // Not "read" if their device couldn't decrypt it.
                    final state = (_receipts[uid] ?? const Receipt()).stateFor(
                      ts,
                      Receipts.wrappedKeyFor(data, uid),
                    );
                    return MessageInfoRow(
                      name: _nameFor(uid),
                      state: state,
                      color: colors.textSecondary,
                      nameColor: colors.textPrimary,
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Who reacted with what.
  void _showReactions(Map<String, String> reactions) {
    final colors = Theme.of(context).extension<AppColors>()!;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: 0.6.sh),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final e in reactions.entries)
                ListTile(
                  title: Text(
                    _nameFor(e.key),
                    style: TextStyle(color: colors.textPrimary),
                  ),
                  trailing: Text(e.value, style: TextStyle(fontSize: 20.sp)),
                ),
            ],
          ),
        ),
      ),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_replyTo != null)
            ComposerBanner(
              icon: Icons.reply_rounded,
              title: 'Replying to ${_replyTo!.name}',
              text: _replyTo!.text,
              closeLabel: 'Cancel reply',
              colors: colors,
              onClose: () => setState(() => _replyTo = null),
            ),
          if (_editing != null)
            ComposerBanner(
              icon: Icons.edit_rounded,
              title: 'Editing message',
              text: MessageFormat.plain(_editing!.text),
              closeLabel: 'Cancel edit',
              colors: colors,
              onClose: _cancelEdit,
            ),
          _buildInputRow(colors),
        ],
      ),
    );
  }

  /// Stable callbacks: the iOS system menu re-opens when an item changes.
  late final Map<InlineStyle, VoidCallback> _styleActions = {
    for (final s in InlineStyle.values) s: () => _applyStyle(s),
  };

  void _applyStyle(InlineStyle style) {
    ContextMenuController.removeAny();
    final value = MessageFormat.toggle(_messageController.value, style);
    if (value == null) return;
    if (value.text.length > ChatService.maxMessageLength) {
      _toast('No room for formatting. The message is at its maximum length.');
      return;
    }
    _messageController.value = value;
  }

  Widget _buildInputRow(AppColors colors) {
    final editing = _editing != null;
    return Row(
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
              contextMenuBuilder: (_, field) =>
                  FormatMenu(field: field, actions: _styleActions),
              inputFormatters: [
                ListContinuationFormatter(),
                LengthLimitingTextInputFormatter(ChatService.maxMessageLength),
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
        Semantics(
          button: true,
          label: editing ? 'Save edit' : 'Send message',
          excludeSemantics: true,
          child: ScaleTransition(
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
                  editing ? Icons.check_rounded : Icons.send_rounded,
                  color: Colors.white,
                  size: 20.r,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _isSending) return;
    if (_editing != null) return _saveEdit(text);
    final reply = _replyTo;
    _messageController.clear();
    setState(() => _replyTo = null);
    TypingService.instance.stop(_chatId);
    await _send(text, reply: reply);
  }

  Future<void> _saveEdit(String text) async {
    final editing = _editing!;
    _isSending = true;
    try {
      await _chatService.editMessage(
        chatId: _chatId,
        messageId: editing.id,
        content: text,
      );
      if (!mounted) return;
      if (_editing?.id == editing.id) _cancelEdit();
    } catch (e) {
      logDebug('Edit error (${e.runtimeType})');
      _toast('Message not edited. ${_reason(e)}');
    } finally {
      _isSending = false;
    }
  }

  /// Sends [text]. On failure the text is put back in the input and the
  /// snackbar's Retry re-sends this exact text (not whatever is typed later).
  Future<void> _send(
    String text, {
    _ReplyDraft? reply,
    bool isRetry = false,
  }) async {
    if (_isSending) return;
    HapticFeedback.lightImpact();
    _isSending = true;
    final ref = reply == null
        ? null
        : ReplyRef(id: reply.id, senderId: reply.senderId, quote: reply.text);

    try {
      if (_isGroup) {
        await _chatService.sendGroupMessage(
          chatId: _chatId,
          content: text,
          replyTo: ref,
        );
      } else {
        await _chatService.sendDirectMessage(
          receiverId: widget.otherUser!.uid,
          content: text,
          replyTo: ref,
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
      if (_messageController.text.isEmpty && _editing == null) {
        _messageController.text = text;
        _messageController.selection = TextSelection.collapsed(
          offset: text.length,
        );
        if (reply != null && _replyTo == null) {
          setState(() => _replyTo = reply);
        }
      }
      final reason = _reason(e);
      // A member's key may have changed since the banner was last checked.
      if (_isGroup) _refreshMemberKeys();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Message not sent. $reason'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () => _send(text, reply: reply, isRetry: true),
          ),
        ),
      );
    } finally {
      _isSending = false;
    }
  }
}

/// Message being replied to, shown above the input.
class _ReplyDraft {
  final String id;
  final String senderId;
  final String name;
  final String text;
  const _ReplyDraft({
    required this.id,
    required this.senderId,
    required this.name,
    required this.text,
  });
}

/// My message being edited.
class _EditDraft {
  final String id;
  final String text;
  const _EditDraft({required this.id, required this.text});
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

  /// Tick for my messages; null for others'.
  final TickState? tick;
  final String Function(String? uid) nameFor;

  /// Loaded message by id (to tell whether a quoted original was deleted).
  final Map<String, dynamic>? Function(String id) originalOf;

  /// False once I've left the group: read-only.
  final bool canInteract;
  final void Function(DecryptResult? result, Map<String, String> reactions)
  onActions;
  final void Function(DecryptResult result) onReply;
  final VoidCallback onRemoveReaction;
  final void Function(Map<String, String> reactions) onShowReactions;

  /// Opens an expense from its chat notice; null when read-only.
  final void Function(String entryId)? onOpenExpense;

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
    required this.tick,
    required this.nameFor,
    required this.originalOf,
    required this.canInteract,
    required this.onActions,
    required this.onReply,
    required this.onRemoveReaction,
    required this.onShowReactions,
    this.onOpenExpense,
  });

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  static const double _replyAt = 56;

  late Future<DecryptResult> _decrypted;
  DecryptResult? _result;
  Future<Map<String, String>> _reactions = Future.value(const {});
  Map<String, String> _reactionsOpen = const {};
  String _reactionSig = '';
  double _drag = 0;
  bool _dragging = false;
  String? _quoteKey;
  String? _quoteText;

  bool get _deleted => widget.data['deleted'] == true;

  @override
  void initState() {
    super.initState();
    _decrypted = _decrypt();
    _loadReactions();
  }

  @override
  void didUpdateWidget(covariant _MessageBubble old) {
    super.didUpdateWidget(old);
    // Edited (new iv) or deleted for everyone: decrypt again.
    if (old.cacheId != widget.cacheId ||
        old.data['deleted'] != widget.data['deleted']) {
      _result = null;
      _decrypted = _decrypt();
    }
    _loadReactions();
  }

  Future<DecryptResult> _decrypt() {
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    if (myUid == null || _deleted) {
      return Future.value(const DecryptResult.fail(DecryptError.failed));
    }
    return EncryptionService.instance
        .decryptMessage(
          data: widget.data,
          chatId: widget.chatId,
          myUid: myUid,
          peerUid: widget.isGroup ? null : widget.sender.uid,
          messageId: widget.messageId,
          cacheId: widget.cacheId,
        )
        .then((r) {
          _result = r;
          // Expense notices render as a card, not a bubble.
          if (r.expense != null && mounted) setState(() {});
          return r;
        });
  }

  /// A reply's sender and quote are the replier's claim and can be forged.
  /// When the original is loaded, show its real sender and its own text.
  void _resolveQuote(ReplyRef reply, Map<String, dynamic> original) {
    final key = 'chats/${widget.chatId}/messages/${reply.id}:${original['iv']}';
    if (_quoteKey == key) return;
    _quoteKey = key;
    _quoteText = null;
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    if (myUid == null || original['deleted'] == true || original['v'] != 3) {
      return;
    }
    final cached = EncryptionService.instance.cachedResult(key);
    if (cached != null) {
      if (cached.text != null) {
        _quoteText = MessageBody.quoteOf(MessageFormat.plain(cached.text!));
      }
      return;
    }
    EncryptionService.instance
        .decryptMessage(
          data: original,
          chatId: widget.chatId,
          myUid: myUid,
          messageId: reply.id,
          cacheId: key,
        )
        .then((r) {
          if (!mounted || _quoteKey != key || r.text == null) return;
          setState(
            () =>
                _quoteText = MessageBody.quoteOf(MessageFormat.plain(r.text!)),
          );
        });
  }

  /// Re-opens reactions only when they changed (new nonce or uid).
  void _loadReactions() {
    final raw = widget.data['reactions'];
    final sig = _deleted || raw is! Map
        ? ''
        : (raw.entries
                  .map((e) => '${e.key}:${(e.value as Map?)?['n']}')
                  .toList()
                ..sort())
              .join(',');
    if (sig == _reactionSig) return;
    _reactionSig = sig;
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    if (sig.isEmpty || myUid == null) {
      _reactions = Future.value(const {});
      _reactionsOpen = const {};
      return;
    }
    _reactions = EncryptionService.instance
        .openReactions(
          data: widget.data,
          chatId: widget.chatId,
          messageId: widget.messageId,
          myUid: myUid,
        )
        .then((r) {
          // Rules can't check the emoji (it's encrypted): show only the
          // offered set, never arbitrary text or control characters.
          final shown = {
            for (final e in r.entries)
              if (ChatService.reactionChoices.contains(e.value)) e.key: e.value,
          };
          _reactionsOpen = shown;
          return shown;
        });
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final next = (_drag + d.delta.dx).clamp(0.0, 72.0);
    if (_drag < _replyAt && next >= _replyAt) HapticFeedback.selectionClick();
    setState(() {
      _dragging = true;
      _drag = next;
    });
  }

  void _onDragEnd(DragEndDetails _) {
    final result = _result;
    if (_drag >= _replyAt && result != null && result.isOk) {
      widget.onReply(result);
    }
    setState(() {
      _dragging = false;
      _drag = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final isMe = widget.isMe;
    final colors = widget.colors;
    final sender = widget.sender;
    final ts = (data['timestamp'] as Timestamp?) ?? Timestamp.now();
    final timeStr = _formatTime(ts);
    final known =
        _result ?? EncryptionService.instance.cachedResult(widget.cacheId);
    if (!_deleted && known != null && known.isOk && known.expense != null) {
      return _noticeCard(known, colors, timeStr);
    }
    final bool isEncrypted = data['encrypted'] == true && !_deleted;
    final edited = data['editedAt'] != null && !_deleted;
    final metaColor = isMe ? Colors.white.withAlpha(170) : colors.textSecondary;
    final canSwipe = widget.canInteract && !_deleted;

    final bubble = Container(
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
          bottomLeft: isMe ? Radius.circular(18.r) : Radius.circular(4.r),
          bottomRight: isMe ? Radius.circular(4.r) : Radius.circular(18.r),
        ),
        boxShadow: [
          BoxShadow(
            color: (isMe ? colors.brandTeal : colors.textSecondary).withAlpha(
              25,
            ),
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
          _deleted ? _tombstone(isMe, colors) : _content(isMe, colors),
          SizedBox(height: 4.h),
          // Time + status
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isEncrypted) ...[
                Icon(
                  Icons.lock_rounded,
                  size: 10.r,
                  color: isMe ? metaColor : colors.brandTeal,
                ),
                SizedBox(width: 3.w),
              ],
              if (edited) ...[
                Text(
                  'edited',
                  style: TextStyle(
                    color: metaColor,
                    fontSize: 10.sp,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                SizedBox(width: 4.w),
              ],
              Text(
                timeStr,
                style: TextStyle(color: metaColor, fontSize: 10.sp),
              ),
              if (widget.tick != null && !_deleted) ...[
                SizedBox(width: 4.w),
                MessageTicks(state: widget.tick!, color: metaColor),
              ],
            ],
          ),
        ],
      ),
    );

    final reactions = FutureBuilder<Map<String, String>>(
      future: _reactions,
      initialData: _reactionsOpen,
      builder: (context, snap) {
        final r = snap.data ?? const {};
        if (r.isEmpty || _deleted) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.only(top: 4.h),
          child: ReactionChips(
            reactions: r,
            myUid: FirebaseAuth.instance.currentUser?.uid ?? '',
            colors: colors,
            onRemoveMine: widget.canInteract
                ? widget.onRemoveReaction
                : () => widget.onShowReactions(r),
            onShowAll: () => widget.onShowReactions(r),
          ),
        );
      },
    );

    final row = Row(
      mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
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
        Flexible(
          child: Column(
            crossAxisAlignment: isMe
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Semantics(
                onLongPressHint: 'Message options',
                child: GestureDetector(
                  onLongPress: () => widget.onActions(_result, _reactionsOpen),
                  child: bubble,
                ),
              ),
              reactions,
            ],
          ),
        ),
        // My avatar (small)
        if (isMe) ...[SizedBox(width: 6.w), _SelfAvatar(colors: colors)],
      ],
    );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 3.h),
      child: !canSwipe
          ? row
          : GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onHorizontalDragCancel: () => setState(() {
                _dragging = false;
                _drag = 0;
              }),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  // Swipe-to-reply hint, revealed as the bubble moves.
                  Opacity(
                    opacity: (_drag / _replyAt).clamp(0.0, 1.0),
                    child: Padding(
                      padding: EdgeInsets.only(left: 4.w),
                      child: Icon(
                        Icons.reply_rounded,
                        color: colors.brandTeal,
                        size: 22.r,
                      ),
                    ),
                  ),
                  AnimatedContainer(
                    duration: _dragging
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    transform: Matrix4.translationValues(_drag, 0, 0),
                    child: row,
                  ),
                ],
              ),
            ),
    );
  }

  Widget _tombstone(bool isMe, AppColors colors) {
    final color = (isMe ? Colors.white : colors.textPrimary).withAlpha(200);
    final text = isMe ? 'You deleted this message' : 'This message was deleted';
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.block_rounded, size: 14.r, color: color),
          SizedBox(width: 6.w),
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                color: color,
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

  Widget _content(bool isMe, AppColors colors) {
    return FutureBuilder<DecryptResult>(
      future: _decrypted,
      initialData: EncryptionService.instance.cachedResult(widget.cacheId),
      builder: (context, snapshot) {
        final result = snapshot.data;
        if (result != null) _result = result;
        final baseColor = isMe ? Colors.white : colors.textPrimary;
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
        final reply = result.reply;
        final original = reply == null ? null : widget.originalOf(reply.id);
        if (reply != null && original != null) _resolveQuote(reply, original);
        final realSender = original?['senderId'];
        return Column(
          crossAxisAlignment: isMe
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reply != null)
              ReplyQuote(
                // Not loaded: can't be checked, so no name is claimed.
                name: realSender is String
                    ? widget.nameFor(realSender)
                    : 'Earlier message',
                text: original?['deleted'] == true
                    ? 'Message deleted'
                    : (_quoteText ?? reply.quote),
                onSent: isMe,
                colors: colors,
              ),
            FormattedText(
              result.text ?? '',
              style: TextStyle(color: baseColor, fontSize: 14.sp, height: 1.4),
            ),
          ],
        );
      },
    );
  }

  /// Expense notice: a centred system card that opens the expense. No
  /// reply/edit/reactions; long-press offers only "Delete for me".
  Widget _noticeCard(DecryptResult r, AppColors colors, String time) {
    final who = widget.isMe ? 'You' : widget.sender.username;
    final t = (r.text ?? '').trim();
    final text = t.isEmpty
        ? '$who changed an expense'
        : '$who ${t[0].toLowerCase()}${t.substring(1)}';
    final open = widget.onOpenExpense;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 6.h),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.85,
          ),
          child: Semantics(
            button: open != null,
            label:
                'Expense update: $text, $time.'
                '${open != null ? ' Opens the expense.' : ''}',
            excludeSemantics: true,
            child: Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12.r),
                side: BorderSide(color: colors.brandTeal.withAlpha(60)),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12.r),
                onTap: open == null ? null : () => open(r.expense!.id),
                onLongPress: () => widget.onActions(r, const {}),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 12.w,
                      vertical: 8.h,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.receipt_long_rounded,
                          size: 18.r,
                          color: colors.brandTeal,
                        ),
                        SizedBox(width: 8.w),
                        Flexible(
                          child: Text(
                            text,
                            style: TextStyle(
                              fontSize: 13.sp,
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        SizedBox(width: 8.w),
                        Text(
                          time,
                          style: TextStyle(
                            fontSize: 10.sp,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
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
