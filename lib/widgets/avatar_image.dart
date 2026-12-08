import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:krushchat/Services/user_service.dart';

final Map<String, ImageProvider> _cache = {};

/// Image provider for a profile `photoUrl`.
///
/// Supports Google profile photo URLs and inline `data:image/...;base64,`
/// avatars (see `UserService.savePhoto`). Anything else (other hosts,
/// cleartext `http://`) returns null so callers fall back to initials; this
/// stops a profile from making viewers fetch an arbitrary URL.
ImageProvider? avatarImageProvider(String? url) {
  if (url == null || url.isEmpty) return null;

  final cached = _cache[url];
  if (cached != null) return cached;

  ImageProvider? provider;
  if (UserService.isSafePhotoUrl(url)) {
    provider = NetworkImage(url);
  } else if (url.startsWith('data:image/')) {
    final comma = url.indexOf(',');
    if (comma > 0 && url.substring(0, comma).endsWith(';base64')) {
      try {
        provider = MemoryImage(base64Decode(url.substring(comma + 1)));
      } catch (_) {
        provider = null;
      }
    }
  }

  if (provider != null) {
    if (_cache.length > 200) _cache.clear();
    _cache[url] = provider;
  }
  return provider;
}
