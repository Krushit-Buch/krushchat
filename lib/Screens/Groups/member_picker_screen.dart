import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:krushchat/Services/chat_service.dart';
import 'package:krushchat/Services/group_service.dart';
import 'package:krushchat/Services/message_crypto.dart';
import 'package:krushchat/models/user_model.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/utils/log.dart';
import 'package:krushchat/widgets/initials_avatar.dart';
import 'package:krushchat/widgets/krush_loader.dart';

/// Pick people for a group: recent chats first, server search on demand.
/// Used for "New group" (then the name step) and "Add people".
class MemberPickerScreen extends StatefulWidget {
  final String title;
  final String actionLabel;

  /// Shown but not selectable ("Already in this group").
  final Set<String> excluded;

  /// How many more people fit.
  final int maxSelected;

  /// Recent direct-chat contacts, shown before any search.
  final List<UserModel> suggestions;

  /// Runs on the action button. Throw [GroupException] to show its message.
  final Future<void> Function(List<UserModel> selected) onDone;

  const MemberPickerScreen({
    super.key,
    required this.title,
    required this.actionLabel,
    required this.maxSelected,
    required this.onDone,
    this.excluded = const {},
    this.suggestions = const [],
  });

  @override
  State<MemberPickerScreen> createState() => _MemberPickerScreenState();
}

class _MemberPickerScreenState extends State<MemberPickerScreen> {
  final ChatService _chatService = ChatService();
  final TextEditingController _search = TextEditingController();
  final Map<String, UserModel> _selected = {};
  Timer? _debounce;
  String _query = '';
  Future<List<UserModel>>? _results;
  bool _busy = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onQuery(String value) {
    final q = value.trim().toLowerCase();
    setState(() {
      _query = q;
      _results = null;
    });
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      // Block body: an arrow would return the Future, which setState rejects.
      setState(() {
        _results = q.isEmpty ? null : _chatService.searchUsers(q);
      });
    });
  }

  void _toggle(UserModel user) {
    setState(() {
      if (_selected.remove(user.uid) != null) return;
      if (_selected.length >= widget.maxSelected) {
        _snack('Groups can have up to ${GroupService.maxMembers} people.');
        return;
      }
      _selected[user.uid] = user;
    });
  }

  Future<void> _done() async {
    if (_selected.isEmpty || _busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      await widget.onDone(_selected.values.toList());
    } on GroupException catch (e) {
      _snack(e.message);
    } catch (e) {
      logDebug('Member picker error (${e.runtimeType})');
      _snack('Something went wrong. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.title),
              Text(
                _selected.isEmpty
                    ? 'Choose people'
                    : '${_selected.length} of ${widget.maxSelected} selected',
                style: TextStyle(
                  fontSize: 12.sp,
                  fontWeight: FontWeight.w400,
                  color: Colors.white.withAlpha(220),
                ),
              ),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_selected.isNotEmpty) _buildSelectedChips(colors),
            Padding(
              padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 4.h),
              child: TextField(
                controller: _search,
                onChanged: _onQuery,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Search people',
                  hintText: 'Name, or full email address',
                  prefixIcon: const Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: colors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14.r),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _query.isEmpty
                  ? _buildList(
                      colors,
                      'Recent chats',
                      widget.suggestions,
                      emptyText:
                          'Search for people to add by name or email address.',
                    )
                  : _buildSearch(colors),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: EdgeInsets.fromLTRB(16.w, 8.h, 16.w, 12.h),
          child: SizedBox(
            height: 52.h,
            child: FilledButton(
              onPressed: _selected.isEmpty || _busy ? null : _done,
              style: FilledButton.styleFrom(
                backgroundColor: colors.brandTeal,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14.r),
                ),
              ),
              child: _busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      _selected.isEmpty
                          ? widget.actionLabel
                          : '${widget.actionLabel} (${_selected.length})',
                      style: TextStyle(
                        fontSize: 15.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedChips(AppColors colors) {
    return SizedBox(
      height: 56.h,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(12.w, 10.h, 12.w, 0),
        children: [
          for (final u in _selected.values)
            Padding(
              padding: EdgeInsets.only(right: 8.w),
              child: InputChip(
                avatar: InitialsAvatar(
                  photoUrl: u.photoUrl,
                  name: u.username,
                  radius: 12,
                ),
                label: Text(u.username),
                deleteButtonTooltipMessage: 'Remove ${u.username}',
                onDeleted: _busy ? null : () => _toggle(u),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSearch(AppColors colors) {
    return FutureBuilder<List<UserModel>>(
      key: ValueKey('pick:$_query'),
      future: _results,
      builder: (context, snap) {
        if (_results == null ||
            snap.connectionState == ConnectionState.waiting) {
          return const Center(child: KrushSpinner());
        }
        if (snap.hasError) {
          logDebug('Picker search error (${snap.error.runtimeType})');
          return _message(
            colors,
            Icons.cloud_off_rounded,
            'Couldn\'t search. Check your connection and try again.',
          );
        }
        return _buildList(
          colors,
          'People',
          snap.data ?? const [],
          emptyText:
              'Nobody found. Search by the start of a name, or type the full email address.',
        );
      },
    );
  }

  Widget _buildList(
    AppColors colors,
    String label,
    List<UserModel> users, {
    required String emptyText,
  }) {
    if (users.isEmpty) {
      return _message(colors, Icons.person_search_rounded, emptyText);
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(bottom: 12.h),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 4.h),
          child: Semantics(
            header: true,
            child: Text(
              label.toUpperCase(),
              style: TextStyle(
                fontSize: 12.sp,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
                color: colors.textSecondary,
              ),
            ),
          ),
        ),
        for (final u in users) _row(colors, u),
      ],
    );
  }

  Widget _row(AppColors colors, UserModel u) {
    final inGroup = widget.excluded.contains(u.uid);
    final noKey = !MessageCrypto.isValidPublicKey(u.publicKey);
    final enabled = !inGroup && !noKey && !_busy;
    final subtitle = inGroup
        ? 'Already in this group'
        : noKey
        ? 'Can\'t be added until they open KrushChat once'
        : null;
    return CheckboxListTile(
      value: inGroup || _selected.containsKey(u.uid),
      onChanged: enabled ? (_) => _toggle(u) : null,
      activeColor: colors.brandTeal,
      contentPadding: EdgeInsets.symmetric(horizontal: 16.w),
      secondary: InitialsAvatar(
        photoUrl: u.photoUrl,
        name: u.username,
        radius: 20.r,
      ),
      title: Text(
        u.username,
        style: TextStyle(
          fontSize: 15.sp,
          fontWeight: FontWeight.w500,
          color: enabled || inGroup ? colors.textPrimary : colors.textSecondary,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: TextStyle(fontSize: 12.sp, color: colors.textSecondary),
            ),
    );
  }

  Widget _message(AppColors colors, IconData icon, String text) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 40.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40.r, color: colors.brandTeal),
            SizedBox(height: 12.h),
            Text(
              text,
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
}
