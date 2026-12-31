import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../components/info_header.dart';
import '../core/theme/app_colors.dart';
import '../features/pip/pip.dart';
import '../shared/legal_text.dart';
import '../shared/widgets/chat_prompts.dart';

class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});
  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  late final _version = PackageInfo.fromPlatform();

  void _show(String title, String summary) {
    showInfoSheet<void>(
      context: context,
      builder: (sheet) => ChatPreferenceSheet(
        title: title,
        children: [
          Text(
            summary,
            style: TextStyle(
              color: sheet.colors.textPrimary,
              fontSize: 16,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final iconSize = (MediaQuery.sizeOf(context).shortestSide * .46).clamp(
      0.0,
      192.0,
    );
    return InfoScaffold(
      onBack: () => Navigator.maybePop(context),
      body: CustomScrollView(
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                MediaQuery.paddingOf(context).top + 60,
                20,
                24,
              ),
              child: Column(
                children: [
                  const Spacer(),
                  Container(
                    width: iconSize,
                    height: iconSize,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(iconSize * .23),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF38ACFF),
                          Color(0xFF087FFE),
                          Color(0xFF174DE0),
                        ],
                      ),
                    ),
                    child: const Pip(palette: 'white', follow: false),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'SaySo',
                    style: TextStyle(
                      fontSize: 32,
                      letterSpacing: -.8,
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  FutureBuilder<PackageInfo>(
                    future: _version,
                    builder: (_, snapshot) {
                      final info = snapshot.data;
                      return Text(
                        info == null
                            ? ''
                            : 'Version ${info.version} (${info.buildNumber})',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 14,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    children: [
                      TextButton(
                        onPressed: () =>
                            _show('Privacy Policy', privacySummary),
                        child: const Text('Privacy'),
                      ),
                      TextButton(
                        onPressed: () =>
                            _show('Terms of Service', termsSummary),
                        child: const Text('Terms'),
                      ),
                    ],
                  ),
                  const Spacer(),
                  const SizedBox(height: 24),
                  Text(
                    'by Kiazzen Studio',
                    style: TextStyle(
                      fontSize: 14,
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
