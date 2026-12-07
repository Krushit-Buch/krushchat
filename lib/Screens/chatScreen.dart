import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/encryption_service.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/widgets/krush_loader.dart';
import '../models/user_model.dart';

class ChatScreen extends StatefulWidget {
  final UserModel otherUser;

  const ChatScreen({Key? key, required this.otherUser}) : super(key: key);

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
  late final AnimationController _sendBtnCtrl;
  late final Animation<double> _sendBtnScale;

  String get _currentUserUid => _auth.currentUser!.uid;
  String get _chatId {
    final uids = [_currentUserUid, widget.otherUser.uid]..sort();
    return '${uids[0]}_${uids[1]}';
  }

  @override
  void initState() {
    super.initState();
    _sendBtnCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _sendBtnScale = Tween<double>(begin: 1, end: 0.88).animate(
      CurvedAnimation(parent: _sendBtnCtrl, curve: Curves.easeInOut),
    );
    _messageController.addListener(() {
      final hasText = _messageController.text.trim().isNotEmpty;
      if (hasText != _isTyping) {
        setState(() => _isTyping = hasText);
      }
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    _sendBtnCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            _buildAppBar(colors),
            Expanded(child: _buildMessageList(colors)),
            _buildInputDock(colors),
          ],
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
      child: StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(widget.otherUser.uid)
            .snapshots(),
        builder: (context, snapshot) {
          final data =
              snapshot.data?.data() as Map<String, dynamic>?;
          final username =
              data?['username'] ?? widget.otherUser.username;
          final photoUrl = data?['photoUrl'] as String?;

          return Row(
            children: [
              // Back button
              IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded,
                    color: Colors.white, size: 20),
                onPressed: () => Get.back(),
              ),

              // Avatar
              _ChatAvatar(
                photoUrl: photoUrl,
                name: username,
                radius: 20.r,
              ),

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

              // Actions
              IconButton(
                icon: const Icon(Icons.videocam_outlined,
                    color: Colors.white, size: 22),
                onPressed: () {},
              ),
              IconButton(
                icon: const Icon(Icons.call_outlined,
                    color: Colors.white, size: 22),
                onPressed: () {},
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Message list ─────────────────────────────────────────────────────────────
  Widget _buildMessageList(AppColors colors) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('chats')
          .doc(_chatId)
          .collection('messages')
          .orderBy('timestamp', descending: true)
          .limit(100)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: KrushSpinner());
        }

        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return _buildEmptyConversation(colors);
        }

        final docs = snapshot.data!.docs;

        // Mark unread messages as read
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _chatService.markMessagesAsRead(chatId: _chatId);
        });

        return ListView.builder(
          controller: _scrollController,
          reverse: true,
          padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 16.h),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final data = docs[index].data() as Map<String, dynamic>;
            final isMe = data['senderId'] == _currentUserUid;

            // Show date separator if previous message was a different day
            bool showDate = false;
            if (index == docs.length - 1) {
              showDate = true;
            } else {
              final prev =
                  docs[index + 1].data() as Map<String, dynamic>;
              final currTs = (data['timestamp'] as Timestamp?)?.toDate();
              final prevTs = (prev['timestamp'] as Timestamp?)?.toDate();
              if (currTs != null && prevTs != null) {
                final currDay = DateTime(
                    currTs.year, currTs.month, currTs.day);
                final prevDay = DateTime(
                    prevTs.year, prevTs.month, prevTs.day);
                showDate = currDay != prevDay;
              }
            }

            final bool isOldestMessage = index == docs.length - 1;

            return Column(
              children: [
                if (isOldestMessage) ...[
                  _E2eeNoticeBanner(colors: colors),
                  SizedBox(height: 12.h),
                ],
                if (showDate) _DateDivider(data['timestamp'], colors),
                _MessageBubble(
                  data: data,
                  isMe: isMe,
                  colors: colors,
                  otherUser: widget.otherUser,
                ),
              ],
            );
          },
        );
      },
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
            style: TextStyle(
              fontSize: 13.sp,
              color: colors.textSecondary,
            ),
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
                border: Border.all(
                  color: colors.textSecondary.withAlpha(40),
                ),
              ),
              child: TextField(
                controller: _messageController,
                focusNode: _focusNode,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                style: TextStyle(
                  fontSize: 14.sp,
                  color: colors.textPrimary,
                ),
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
                          colors: [
                            colors.brandTeal,
                            colors.secondary,
                          ],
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
    if (text.isEmpty) return;

    final uids = [_currentUserUid, widget.otherUser.uid]..sort();
    final chatId = '${uids[0]}_${uids[1]}';

    HapticFeedback.lightImpact();
    _messageController.clear();

    try {
      await _chatService.sendMessage(
        chatId: chatId,
        receiverId: widget.otherUser.uid,
        content: text,
      );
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
      debugPrint('Send error: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send: $e')),
      );
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Message bubble
// ─────────────────────────────────────────────────────────────────────────────
class _MessageBubble extends StatelessWidget {
  final Map<String, dynamic> data;
  final bool isMe;
  final AppColors colors;
  final UserModel otherUser;

  const _MessageBubble({
    required this.data,
    required this.isMe,
    required this.colors,
    required this.otherUser,
  });

  Future<String> _getDecryptedContent() async {
    final bool isEncrypted = data['encrypted'] == true;
    final String rawContent = data['content'] ?? '';
    final String? iv = data['iv'] as String?;

    if (!isEncrypted || iv == null) {
      return rawContent;
    }

    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    if (currentUid == null) return rawContent;

    final sharedSecret = await EncryptionService.instance
        .getSharedSecret(currentUid, otherUser.uid);
    if (sharedSecret == null) {
      return '[Unable to decrypt message]';
    }

    final decrypted = await EncryptionService.instance
        .decryptText(rawContent, iv, sharedSecret);
    return decrypted ?? '[Decryption Failed]';
  }

  @override
  Widget build(BuildContext context) {
    final ts = (data['timestamp'] as Timestamp?) ?? Timestamp.now();
    final timeStr = _formatTime(ts);
    final bool isEncrypted = data['encrypted'] == true;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 3.h),
      child: Row(
        mainAxisAlignment:
            isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Other user avatar (small)
          if (!isMe) ...[
            _ChatAvatar(
              photoUrl: otherUser.photoUrl,
              name: otherUser.username,
              radius: 14.r,
            ),
            SizedBox(width: 6.w),
          ],

          // Bubble
          Flexible(
            child: Container(
              constraints: BoxConstraints(
                maxWidth: 280.w,
              ),
              padding: EdgeInsets.symmetric(
                  horizontal: 14.w, vertical: 10.h),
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
                  // Message content
                  FutureBuilder<String>(
                    future: _getDecryptedContent(),
                    builder: (context, snapshot) {
                      final displayText = snapshot.data ?? 'Decrypting…';
                      return Text(
                        displayText,
                        style: TextStyle(
                          color: isMe ? Colors.white : colors.textPrimary,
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
                      if (isMe) ...[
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
          if (isMe) ...[
            SizedBox(width: 6.w),
            _SelfAvatar(colors: colors),
          ],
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
          Expanded(
            child: Divider(
              color: colors.textSecondary.withAlpha(40),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 10.w),
            child: Container(
              padding:
                  EdgeInsets.symmetric(horizontal: 12.w, vertical: 4.h),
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
          Expanded(
            child: Divider(
              color: colors.textSecondary.withAlpha(40),
            ),
          ),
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
    final bgColor =
        HSLColor.fromAHSL(1, hue.toDouble(), 0.55, 0.45).toColor();

    return CircleAvatar(
      radius: radius,
      backgroundColor: bgColor,
      backgroundImage: photoUrl != null ? NetworkImage(photoUrl!) : null,
      child: photoUrl == null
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
    final user = FirebaseAuth.instance.currentUser;
    final initial = (user?.displayName?.isNotEmpty == true
            ? user!.displayName!
            : (user?.email ?? 'Me'))[0]
        .toUpperCase();

    return CircleAvatar(
      radius: 14.r,
      backgroundColor: colors.primary.withAlpha(30),
      backgroundImage: user?.photoURL != null
          ? NetworkImage(user!.photoURL!)
          : null,
      child: user?.photoURL == null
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
        border: Border.all(
          color: colors.brandTeal.withAlpha(40),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.lock_rounded,
            size: 14.r,
            color: colors.brandTeal,
          ),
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

