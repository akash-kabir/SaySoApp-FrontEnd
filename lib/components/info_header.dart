import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_colors.dart';
import 'user_avatar.dart' show avatarFlight;

/// Keep Back in place even during pull-to-refresh and loading.
class InfoScaffold extends StatelessWidget {
  const InfoScaffold({
    super.key,
    required this.onBack,
    required this.body,
    this.loadingTitle,
    this.chatId,
  });

  final VoidCallback? onBack;
  final Widget body;
  final String? loadingTitle;
  final String? chatId;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final inset = MediaQuery.paddingOf(context).top;
    final backdrop = colors.scaffoldBackground;
    final back = Material(
      color: colors.card,
      elevation: 2,
      shadowColor: Colors.black26,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: 'Back',
        onPressed: onBack,
        style: IconButton.styleFrom(
          foregroundColor: colors.primary,
          minimumSize: const Size.square(48),
        ),
        icon: const Icon(CupertinoIcons.back, size: 21),
      ),
    );
    return Scaffold(
      backgroundColor: colors.scaffoldBackground,
      body: SafeArea(
        top: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            body,
            if (inset > 0)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: inset + 26,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0, inset / (inset + 26), 1],
                        colors: [
                          backdrop.withValues(alpha: .94),
                          backdrop.withValues(alpha: .68),
                          backdrop.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (loadingTitle != null)
              Positioned(
                top: inset,
                left: 64,
                right: 64,
                height: 56,
                child: Center(
                  child: Text(
                    loadingTitle!,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
            if (onBack != null)
              PositionedDirectional(
                start: 14,
                top: inset + 4,
                child:
                    chatId?.isNotEmpty == true &&
                        !MediaQuery.disableAnimationsOf(context)
                    ? Hero(
                        tag: 'contact-back-$chatId',
                        transitionOnUserGestures: true,
                        child: back,
                      )
                    : back,
              ),
          ],
        ),
      ),
    );
  }
}

class InfoHeader extends StatelessWidget {
  static const accountAvatarTag = 'account-profile-photo';
  static const physics = AlwaysScrollableScrollPhysics(
    parent: BouncingScrollPhysics(),
  );

  const InfoHeader({
    super.key,
    required this.name,
    required this.avatar,
    this.chatId,
    this.subtitle = '',
    this.onSubtitleTap,
    this.onAvatarTap,
    this.avatarActionLabel = 'View profile photo',
    this.avatarTag,
  });

  final String avatarActionLabel;
  final String? avatarTag;
  final String name;
  final Widget avatar;
  final String? chatId;
  final String subtitle;
  final VoidCallback? onSubtitleTap;
  static double profileDiameter(BuildContext context) =>
      (MediaQuery.sizeOf(context).shortestSide * .59).clamp(0.0, 224.0);
  final ValueChanged<BuildContext>? onAvatarTap;

  Widget _avatarHero(BuildContext context, double progress) {
    if (avatarTag == null && chatId?.isNotEmpty != true) return avatar;
    return HeroMode(
      enabled: progress == 0 && !MediaQuery.disableAnimationsOf(context),
      child: Hero(
        tag: avatarTag ?? 'inbox-avatar-$chatId',
        transitionOnUserGestures: true,
        flightShuttleBuilder: avatarFlight,
        child: avatar,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (_, constraints) => SliverToBoxAdapter(
      child: Builder(
        builder: (context) {
          final colors = context.colors;
          final tap = onAvatarTap;
          return Padding(
            // The inset scrolls away with the photo, beneath the fixed fade.
            padding: EdgeInsets.fromLTRB(
              20,
              MediaQuery.paddingOf(context).top + 26,
              20,
              4,
            ),
            child: Column(
              children: [
                Builder(
                  builder: (source) => Semantics(
                    button: tap != null,
                    label: tap == null ? null : avatarActionLabel,
                    child: GestureDetector(
                      onTap: tap == null ? null : () => tap(source),
                      child: DecoratedBox(
                        // Keep the outline behind the account camera badge.
                        position: avatarTag == accountAvatarTag
                            ? DecorationPosition.background
                            : DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colors.textPrimary.withValues(alpha: .14),
                          ),
                        ),
                        child: _avatarHero(context, constraints.scrollOffset),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                Text(
                  name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 22,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.3,
                    color: colors.textPrimary,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Semantics(
                    button: onSubtitleTap != null,
                    hint: onSubtitleTap == null ? null : 'Copy username',
                    child: GestureDetector(
                      onTap: onSubtitleTap,
                      behavior: HitTestBehavior.opaque,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ),
                            if (onSubtitleTap != null) ...[
                              const SizedBox(width: 6),
                              Icon(
                                CupertinoIcons.doc_on_doc,
                                size: 14,
                                color: colors.textSecondary,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 14),
              ],
            ),
          );
        },
      ),
    ),
  );
}
