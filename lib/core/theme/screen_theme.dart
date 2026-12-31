import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'auth_theme.dart';

class ScreenTheme extends StatelessWidget {
  const ScreenTheme({super.key, required this.child}) : authentication = false;
  const ScreenTheme.auth({super.key, required this.child})
    : authentication = true;

  final Widget child;
  final bool authentication;

  @override
  Widget build(BuildContext context) {
    final dark =
        authentication || Theme.of(context).brightness == Brightness.dark;
    final style = dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;
    final surface = authentication
        ? Colors.black
        : context.colors.scaffoldBackground;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: style.copyWith(
        statusBarColor: Colors.transparent,
        // Edge-to-edge Android draws the screen behind the three-button bar.
        // Older releases use the explicit colour instead.
        systemNavigationBarColor: surface,
        systemNavigationBarDividerColor: surface,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
      ),
      child: ColoredBox(
        color: surface,
        child: authentication
            ? Theme(data: AuthTheme.darkTheme, child: child)
            : child,
      ),
    );
  }
}
