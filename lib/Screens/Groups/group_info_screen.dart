import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/Screens/Expenses/expense_widgets.dart';
import 'package:krushchat/Screens/Expenses/expenses_screen.dart';
import 'package:krushchat/Screens/Groups/member_picker_screen.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/Services/ledger.dart';
import 'package:krushchat/Services/ledger_service.dart';
import 'package:krushchat/Services/user_service.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/initials_avatar.dart';
import 'package:krushchat/widgets/krush_loader.dart';

/// Group name, members and admin actions. Everyone can leave.
class GroupInfoScreen extends StatefulWidget {
  final String chatId;

  const GroupInfoScreen({super.key, required this.chatId});

  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  final String _me = FirebaseAuth.instance.currentUser?.uid ?? '';
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  StreamSubscription<LedgerSnapshot>? _ledgerSub;

  /// Expense balances for the Expenses row and leave/remove warnings.
  LedgerSnapshot? _ledger;

  GroupInfo? _info;
  String? _title;
  String? _metaIv;
  bool _loading = true;
  bool _gone = false;
  bool _busy = false;
  Map<String, UserModel> _profiles = {};
  String _profilesFor = '';

  @override
  void initState() {
    super.initState();
    _sub = ChatService()
        .chatRef(widget.chatId)
        .snapshots()
        .listen(
          _onChat,
          onError: (Object e) {
            logDebug('Group info stream error (${e.runtimeType})');
            if (mounted) {
              setState(() {
                _gone = true;
                _loading = false;
              });
            }
          },
        );
    _ledgerSub = LedgerService(widget.chatId).watch().listen(
      (l) {
        if (mounted) setState(() => _ledger = l);
      },
      onError: (Object e) {
        logDebug('Group info ledger error (${e.runtimeType})');
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ledgerSub?.cancel();
    super.dispose();
  }

  /// Balance of [uid] in this group's expenses, if the ledger is loaded.
  int _balanceOf(String uid) {
    final l = _ledger;
    if (l == null || l.status != LedgerStatus.ready) return 0;
    return l.balances[uid] ?? 0;
  }

  /// Icon + words line for the leave/remove dialog when [uid] still has a
  /// balance; null when settled or unknown.
  Widget? _balanceWarning(AppColors colors, String uid, String name) {
    // Locked entries: the number would be wrong, so say nothing rather
    // than "settled". The Expenses screen explains why.
    if (_ledger?.balancesKnown == false) return null;
    final b = _balanceOf(uid);
    if (b == 0) return null;
    final cur = _ledger!.currency;
    final money = formatMoney(b.abs(), cur);
    final me = uid == _me;
    final text = me
        ? (b < 0
              ? 'You still owe $money in this chat.'
              : 'You\'re still owed $money in this chat.')
        : (b < 0 ? '$name owes $money.' : '$name is owed $money.');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.receipt_long_rounded, size: 18.r, color: colors.textPrimary),
        SizedBox(width: 8.w),
        Expanded(
          child: Text(
            '$text Expenses stay in the chat; they\'ll show as a former '
            'member.',
            style: TextStyle(color: colors.textPrimary, fontSize: 14.sp),
          ),
        ),
      ],
    );
  }

  void _openExpenses() {
    Get.to(
      () => ExpensesScreen(
        chatId: widget.chatId,
        chatTitle: _title ?? GroupService.fallbackTitle,
      ),
      transition: Transition.rightToLeft,
    );
  }

  Future<void> _onChat(DocumentSnapshot<Map<String, dynamic>> snap) async {
    final data = snap.data();
    final info = GroupInfo.fromData(widget.chatId, data);
    if (info == null || !info.members.contains(_me)) {
      if (mounted) {
        setState(() {
          _gone = true;
          _loading = false;
        });
      }
      return;
    }
    final meta = data?['meta'];
    final iv = meta is Map ? meta['iv'] as String? : null;
    if (iv != _metaIv) {
      _metaIv = iv;
      final title = await GroupService.titleOf(widget.chatId, data, _me);
      if (mounted) setState(() => _title = title);
    }
    final key = (List.of(info.members)..sort()).join(',');
    if (key != _profilesFor) {
      _profilesFor = key;
      try {
        final profiles = await UserService.fetchProfiles(
          info.members,
          allowCache: true,
        );
        if (mounted && _profilesFor == key) {
          setState(() => _profiles = profiles);
        }
      } catch (e) {
        logDebug('Group member load error (${e.runtimeType})');
      }
    }
    if (mounted) {
      setState(() {
        _info = info;
        _gone = false;
        _loading = false;
      });
    }
  }

  // ── Actions ─────────────────────────────────────────────────────────────────

  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      _snack(done);
    } on GroupException catch (e) {
      _snack(e.message);
    } catch (e) {
      logDebug('Group action error (${e.runtimeType})');
      _snack('Something went wrong. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: _title ?? ''),
    );
    if (name == null || name == _title) return;
    await _run(() => GroupService.rename(widget.chatId, name), 'Group renamed');
  }

  void _addPeople() {
    final info = _info;
    final title = _title;
    if (info == null) return;
    if (title == null) {
      _snack(
        'Can\'t read the group name on this phone. Rename the group first.',
      );
      return;
    }
    Get.to(
      () => MemberPickerScreen(
        title: 'Add people',
        actionLabel: 'Add',
        excluded: info.members.toSet(),
        maxSelected: GroupService.maxMembers - info.members.length,
        onDone: (users) async {
          await GroupService.addMembers(
            widget.chatId,
            users,
            currentTitle: title,
          );
          Get.back();
          _snack(
            users.length == 1
                ? 'Added ${users.first.username}'
                : 'Added ${users.length} people',
          );
        },
      ),
      transition: Transition.rightToLeft,
    );
  }

  Future<void> _remove(UserModel user) async {
    final ok = await _confirm(
      title: 'Remove ${user.username}?',
      body:
          '${user.username} won\'t get new messages from this group. Messages '
          'already on their phone stay there.',
      warning: _balanceWarning(
        Theme.of(context).extension<AppColors>()!,
        user.uid,
        user.username,
      ),
      action: 'Remove',
    );
    if (ok) {
      await _run(
        () => GroupService.removeMember(widget.chatId, user.uid),
        'Removed ${user.username}',
      );
    }
  }

  Future<void> _makeAdmin(UserModel user) async {
    final ok = await _confirm(
      title: 'Make ${user.username} the admin?',
      body:
          '${user.username} will be able to rename the group, add and remove '
          'people, and edit or delete anyone\'s expenses. You\'ll stay in the '
          'group as a member and can\'t undo this yourself.',
      action: 'Make admin',
      destructive: false,
    );
    if (ok) {
      await _run(
        () => GroupService.makeAdmin(widget.chatId, user.uid),
        '${user.username} is now the admin',
      );
    }
  }

  Future<void> _leave() async {
    final info = _info;
    if (info == null) return;
    final next = info.members.firstWhere((u) => u != _me, orElse: () => '');
    final handover = info.isAdmin(_me) && next.isNotEmpty
        ? ' ${_profiles[next]?.username ?? 'Another member'} becomes the admin.'
        : '';
    final ok = await _confirm(
      title: 'Leave group?',
      body:
          'You\'ll stop getting messages from this group and can\'t rejoin '
          'unless the admin adds you again.$handover',
      warning: _balanceWarning(
        Theme.of(context).extension<AppColors>()!,
        _me,
        'You',
      ),
      action: 'Leave',
    );
    if (!ok || _busy) return;
    setState(() => _busy = true);
    try {
      await GroupService.leave(widget.chatId);
      Get.until((route) => route.isFirst);
    } on GroupException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
    Widget? warning,
    bool destructive = true,
  }) async {
    final colors = Theme.of(context).extension<AppColors>()!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(body, style: TextStyle(color: colors.textSecondary)),
            if (warning != null) ...[SizedBox(height: 14.h), warning],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              action,
              style: TextStyle(
                color: destructive ? colors.error : colors.brandTeal,
                fontWeight: destructive ? null : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  // ── UI ──────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(title: const Text('Group info')),
        body: _loading
            ? const Center(child: KrushSpinner())
            : _gone || _info == null
            ? _goneState(colors)
            : _content(colors, _info!),
      ),
    );
  }

  Widget _goneState(AppColors colors) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 40.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.group_off_rounded, size: 44.r, color: colors.brandTeal),
            SizedBox(height: 12.h),
            Text(
              'You\'re no longer in this group',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17.sp,
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(AppColors colors, GroupInfo info) {
    final isAdmin = info.isAdmin(_me);
    // Admin first, then me, then everyone else by name.
    final members = [...info.members]
      ..sort((a, b) {
        int rank(String u) => u == info.admin ? 0 : (u == _me ? 1 : 2);
        final r = rank(a).compareTo(rank(b));
        if (r != 0) return r;
        return (_profiles[a]?.username ?? '').toLowerCase().compareTo(
          (_profiles[b]?.username ?? '').toLowerCase(),
        );
      });

    return ListView(
      padding: EdgeInsets.only(bottom: 24.h),
      children: [
        SizedBox(height: 24.h),
        Center(child: GroupAvatar(radius: 40.r)),
        SizedBox(height: 14.h),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 24.w),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  _title ?? GroupService.fallbackTitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20.sp,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              if (isAdmin)
                IconButton(
                  tooltip: 'Rename group',
                  onPressed: _busy ? null : _rename,
                  icon: Icon(Icons.edit_rounded, color: colors.brandTeal),
                ),
            ],
          ),
        ),
        Text(
          '${info.members.length} of ${GroupService.maxMembers} members',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.sp, color: colors.textSecondary),
        ),
        SizedBox(height: 12.h),
        _expensesRow(colors),
        SizedBox(height: 8.h),
        _section(colors, 'Members'),
        if (isAdmin && info.members.length < GroupService.maxMembers)
          ListTile(
            enabled: !_busy,
            onTap: _addPeople,
            leading: CircleAvatar(
              radius: 20.r,
              backgroundColor: colors.brandTeal,
              child: const Icon(
                Icons.person_add_alt_1_rounded,
                color: Colors.white,
              ),
            ),
            title: Text(
              'Add people',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: colors.brandTeal,
              ),
            ),
          ),
        for (final uid in members) _memberTile(colors, info, uid, isAdmin),
        SizedBox(height: 12.h),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 20.w),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_rounded, size: 14.r, color: colors.brandTeal),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  'Messages and the group name are end-to-end encrypted for '
                  'the people in the group. New members don\'t see earlier '
                  'messages.',
                  style: TextStyle(
                    fontSize: 12.sp,
                    height: 1.5,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 24.h),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 20.w),
          child: SizedBox(
            height: 52.h,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _leave,
              icon: Icon(Icons.logout_rounded, color: colors.error),
              label: Text(
                'Leave group',
                style: TextStyle(
                  color: colors.error,
                  fontWeight: FontWeight.w600,
                  fontSize: 15.sp,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: colors.error.withAlpha(120)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14.r),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _expensesRow(AppColors colors) {
    final l = _ledger;
    String subtitle;
    if (l == null || l.status == LedgerStatus.loading) {
      subtitle = 'Loading…';
    } else if (l.status == LedgerStatus.none) {
      subtitle = 'Split costs with the group';
    } else {
      subtitle = l.balancesKnown
          ? BalanceLook.of(_balanceOf(_me), l.currency, colors).mine
          : 'Balance not available on this phone yet';
    }
    return ListTile(
      minTileHeight: 56,
      onTap: _openExpenses,
      leading: CircleAvatar(
        radius: 20.r,
        backgroundColor: colors.brandTeal.withAlpha(30),
        child: Icon(Icons.receipt_long_rounded, color: colors.brandTeal),
      ),
      title: Text(
        'Expenses',
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: colors.textPrimary,
        ),
      ),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
    );
  }

  Widget _memberTile(
    AppColors colors,
    GroupInfo info,
    String uid,
    bool iAmAdmin,
  ) {
    final user = _profiles[uid];
    final name = uid == _me
        ? 'You'
        : user?.username ?? (_profiles.isEmpty ? '…' : 'Deleted account');
    final badges = [if (info.isAdmin(uid)) 'Admin'];
    return ListTile(
      leading: InitialsAvatar(
        photoUrl: user?.photoUrl,
        name: user?.username ?? name,
        radius: 20.r,
      ),
      title: Text(
        name,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: colors.textPrimary,
        ),
      ),
      subtitle: badges.isEmpty
          ? null
          : Text(
              badges.join(' · '),
              style: TextStyle(
                color: colors.brandTeal,
                fontSize: 12.sp,
                fontWeight: FontWeight.w600,
              ),
            ),
      trailing: iAmAdmin && uid != _me
          ? PopupMenuButton<_MemberAction>(
              tooltip: 'Options for $name',
              enabled: !_busy,
              icon: Icon(Icons.more_vert_rounded, color: colors.textSecondary),
              color: colors.surface,
              onSelected: (action) {
                final target = user ?? UserModel(uid: uid, username: name);
                switch (action) {
                  case _MemberAction.makeAdmin:
                    _makeAdmin(target);
                  case _MemberAction.remove:
                    _remove(target);
                }
              },
              itemBuilder: (_) => [
                // A deleted account could never use the role.
                if (user != null)
                  PopupMenuItem(
                    value: _MemberAction.makeAdmin,
                    child: _menuRow(
                      Icons.admin_panel_settings_outlined,
                      'Make admin',
                      colors.textPrimary,
                    ),
                  ),
                PopupMenuItem(
                  value: _MemberAction.remove,
                  child: _menuRow(
                    Icons.person_remove_alt_1_rounded,
                    'Remove from group',
                    colors.error,
                  ),
                ),
              ],
            )
          : null,
    );
  }

  Widget _menuRow(IconData icon, String label, Color color) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Text(label, style: TextStyle(color: color)),
      ],
    );
  }

  Widget _section(AppColors colors, String text) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 4.h),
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

enum _MemberAction { makeAdmin, remove }

/// Owns its text controller, so it is disposed with the dialog route (after
/// the exit animation), not while the dialog is still on screen.
class _RenameDialog extends StatefulWidget {
  final String initial;

  const _RenameDialog({required this.initial});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final e = GroupService.validateTitle(_controller.text);
    if (e != null) {
      setState(() => _error = e);
      return;
    }
    Navigator.pop(context, _controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return AlertDialog(
      backgroundColor: colors.surface,
      title: const Text('Group name'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: GroupService.maxTitleLength,
        inputFormatters: [
          LengthLimitingTextInputFormatter(GroupService.maxTitleLength),
        ],
        textCapitalization: TextCapitalization.sentences,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(labelText: 'Group name', errorText: _error),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}
