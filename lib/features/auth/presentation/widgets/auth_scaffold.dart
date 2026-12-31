import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Standard pure-OLED authentication scaffold preserving the exact Sayso
/// onboarding visual design (black background, Syne headline, back arrow, bottom actions).
class AuthScaffold extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget body;
  final Widget? bottom;
  final VoidCallback? onBack;
  final bool showBack;
  final bool canPop;
  final Widget? overlay;

  const AuthScaffold({
    super.key,
    required this.title,
    this.subtitle,
    required this.body,
    this.bottom,
    this.onBack,
    this.showBack = true,
    this.canPop = true,
    this.overlay,
  });

  @override
  Widget build(BuildContext context) {
    final hasOverlay = overlay != null;
    final scaffold = Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: !hasOverlay,
      body: Stack(
        children: [
          ExcludeFocus(
            excluding: hasOverlay,
            child: IgnorePointer(
              ignoring: hasOverlay,
              child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showBack)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 8.0,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(
                            LucideIcons.arrowLeft,
                            color: Colors.white,
                            size: 22,
                          ),
                          onPressed: () {
                            FocusScope.of(context).unfocus();
                            SystemChannels.textInput.invokeMethod('TextInput.hide');
                            if (onBack != null) {
                              onBack!();
                            } else {
                              Navigator.of(context).maybePop();
                            }
                          },
                        ),
                        const Spacer(),
                      ],
                    ),
                  )
                else
                  const SizedBox(height: 56),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 12),
                        if (title.contains('\n'))
                          Text(
                            title,
                            style: GoogleFonts.syne(
                              fontSize: 32,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              letterSpacing: -0.6,
                              height: 1.08,
                            ),
                          )
                        else
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              title,
                              maxLines: 1,
                              softWrap: false,
                              style: GoogleFonts.syne(
                                fontSize: 29,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                letterSpacing: -0.6,
                                height: 1.08,
                              ),
                            ),
                          ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            subtitle!,
                            style: const TextStyle(
                              fontSize: 15,
                              color: Color(0xFF8E8E93),
                              height: 1.35,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        Expanded(child: body),
                        if (bottom != null) ...[
                          const SizedBox(height: 12),
                          bottom!,
                          const SizedBox(height: 20),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
            ),
          ),
          ?overlay,
        ],
      ),
    );

    if (canPop) return scaffold;
    return PopScope(canPop: false, child: scaffold);
  }
}
