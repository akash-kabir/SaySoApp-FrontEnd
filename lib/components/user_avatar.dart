import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart' show BuildContextColors;
import '../core/theme/app_palette.dart';
import '../core/utils/ui_helpers.dart';
import 'avatar_palette.dart';

// Scale the whole avatar, including initials, between the inbox, chat bar and profile.
// Fading between the two also handles the group icon and online dot.
Widget avatarFlight(
  BuildContext context,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext from,
  BuildContext to,
) {
  final push = direction == HeroFlightDirection.push;
  Widget fitted(BuildContext hero) =>
      FittedBox(child: (hero.widget as Hero).child);
  return Material(
    type: MaterialType.transparency,
    child: Stack(
      fit: StackFit.expand,
      children: [
        FadeTransition(
          opacity: ReverseAnimation(animation),
          child: fitted(push ? from : to),
        ),
        FadeTransition(opacity: animation, child: fitted(push ? to : from)),
      ],
    ),
  );
}

/// Reusable user avatar with optional online dot or indicator badge.
class UserAvatar extends StatelessWidget {
  final String imageUrl;
  final String? name;
  final String? identity;
  final double size;
  final bool isOnline;
  final VoidCallback? onTap;

  const UserAvatar({
    super.key,
    required this.imageUrl,
    this.name,
    this.identity,
    this.size = 52.0,
    this.isOnline = false,
    this.onTap,
  });

  Widget _buildFallback(BuildContext context) {
    final raw = (name ?? '').trim();
    final letter = extractInitialAlphanumeric(raw);
    final id = identity?.trim() ?? '';
    if (letter.isNotEmpty || id.isNotEmpty) {
      final colors = avatarGradient(id.isEmpty ? raw : id);
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colors.$1, colors.$2],
          ),
        ),
        alignment: Alignment.center,
        child: letter.isEmpty
            ? Icon(Icons.person, color: Colors.white, size: size * .58)
            : Text(
                letter,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size * 0.44,
                  fontWeight: FontWeight.w700,
                ),
              ),
      );
    }
    return Container(
      width: size,
      height: size,
      color: context.colors.border,
      child: Icon(
        Icons.person,
        color: context.colors.textSecondary,
        size: size * 0.62,
      ),
    );
  }

  Widget _buildImage(BuildContext context) {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) {
      return _buildFallback(context);
    }
    // Reuse a few decode sizes across lists. Leave large profile views native.
    final pixels = size * MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = switch (pixels) {
      <= 128 => 128,
      <= 256 => 256,
      <= 512 => 512,
      _ => null,
    };
    if (!trimmed.startsWith('https://') && !trimmed.startsWith('http://')) {
      Widget render(ImageProvider? provider) {
        if (provider == null) return _buildFallback(context);
        return Image(
          image: ResizeImage.resizeIfNeeded(cacheWidth, null, provider),
          width: size,
          height: size,
          fit: BoxFit.cover,
          frameBuilder: (_, child, frame, _) =>
              frame == null ? _buildFallback(context) : child,
          errorBuilder: (_, _, _) => _buildFallback(context),
        );
      }

      final provider = getAvatarProvider(trimmed);
      if (provider is Future<ImageProvider?>) {
        return FutureBuilder<ImageProvider?>(
          key: ValueKey(trimmed),
          future: provider,
          builder: (_, snapshot) => render(snapshot.data),
        );
      }
      return render(provider);
    }
    return CachedNetworkImage(
      imageUrl: trimmed,
      memCacheWidth: cacheWidth,
      width: size,
      height: size,
      fit: BoxFit.cover,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (_, _) => _buildFallback(context),
      errorWidget: (context, url, error) => _buildFallback(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget avatar = ClipRRect(
      borderRadius: BorderRadius.circular(size / 2),
      child: _buildImage(context),
    );

    if (isOnline) {
      avatar = Stack(
        clipBehavior: Clip.none,
        children: [
          avatar,
          Positioned(
            bottom: 0,
            right: 0,
            child: Container(
              width: size * 0.25,
              height: size * 0.25,
              decoration: BoxDecoration(
                color: AppPalette.online,
                shape: BoxShape.circle,
                border: Border.all(
                  color: context.colors.scaffoldBackground,
                  width: 2,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (onTap != null) {
      avatar = GestureDetector(onTap: onTap, child: avatar);
    }

    return avatar;
  }
}
