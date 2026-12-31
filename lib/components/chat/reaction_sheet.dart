import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart' show BuildContextColors;

class ReactionSheet extends StatefulWidget {
  const ReactionSheet({super.key});

  @override
  State<ReactionSheet> createState() => _ReactionSheetState();
}

class _ReactionSheetState extends State<ReactionSheet> {
  static final _emoji = RegExp(
    // Flutter supports Extended_Pictographic. The standalone analyzer rejects
    // that Unicode property even with unicode enabled. Covered by keyboard tests.
    // ignore: valid_regexps
    r'[\p{Extended_Pictographic}\p{Regional_Indicator}\u20e3]',
    unicode: true,
  );

  static const categories = [
    (
      'Faces',
      Icons.sentiment_satisfied_alt,
      '😀 😃 😄 😁 😆 😅 😂 🤣 🥹 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😋 😜 🤪 🤗 🫠 🤔 🫡 🤭 🫣 🤫 😎 🤓 🥳 🤩 🥺 😭 😮 😳 🤯 😬 🙄 😴 😤 😡 🤬 🤢 🤧 😵‍💫 😈 💀 🤡',
    ),
    (
      'Hands',
      Icons.waving_hand_outlined,
      '🙏 👏 🙌 🤝 👍 👎 👋 🤞 ✌️ 🤟 🤘 👌 🤌 🫶 💪 ✊ 👊 🤛 🤜 🫰 👇 👆 👉 👈 🤙 🖐️ ✋ 👀 👋🏽 👍🏼 👍🏽 👍🏾 👍🏿 🙏🏽 👏🏽',
    ),
    (
      'Hearts',
      Icons.favorite_border,
      '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🩷 🩵 🤎 🩶 💔 ❤️‍🔥 ❤️‍🩹 💕 💞 💓 💗 💖 💘 💝 💟 ❣️ 💋 💌 🫶 🥰',
    ),
    (
      'Nature',
      Icons.pets_outlined,
      '🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🐣 🦋 🐝 🐢 🐬 🐳 🌸 🌷 🌹 🌻 🌱 🍀 🌴 ☀️ 🌙 ⭐ 🌈 ⚡ 🌊 ❄️',
    ),
    (
      'Celebration',
      Icons.celebration_outlined,
      '🎉 🎊 🎂 🥂 🎁 🎈 🎀 ✨ 🔥 💯 💥 🌟 🏆 🥇 🎯 🚀 🎵 🎧 🎤 🎬 📸 🍕 🍔 🍿 ☕ 🍻 🥳 🪩 ✅ ❌ ❓ ❗ 💡 ⚽ 🏏',
    ),
  ];
  bool keyboard = false;

  void choose(String emoji) {
    if (ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, emoji);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: DefaultTabController(
          length: categories.length,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 9, bottom: 4),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Row(
                children: [
                  if (keyboard)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: TextField(
                          autofocus: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(
                            hintText: 'Choose one emoji',
                            border: InputBorder.none,
                          ),
                          onChanged: (value) {
                            if (value.characters.length == 1 &&
                                _emoji.hasMatch(value)) {
                              choose(value);
                            }
                          },
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: TabBar(
                        labelColor: colors.primary,
                        unselectedLabelColor: colors.textSecondary,
                        indicatorColor: colors.primary,
                        dividerColor: Colors.transparent,
                        labelPadding: EdgeInsets.zero,
                        tabs: [
                          for (final category in categories)
                            Tab(
                              icon: Tooltip(
                                message: category.$1,
                                child: Icon(category.$2, size: 22),
                              ),
                            ),
                        ],
                      ),
                    ),
                  IconButton(
                    tooltip: keyboard ? 'Emoji grid' : 'Use system keyboard',
                    color: colors.textSecondary,
                    onPressed: () => setState(() => keyboard = !keyboard),
                    icon: Icon(
                      keyboard ? Icons.grid_view : Icons.keyboard_outlined,
                    ),
                  ),
                ],
              ),
              if (!keyboard)
                Flexible(
                  child: SizedBox(
                    height: 218,
                    child: TabBarView(
                      children: [
                        for (final category in categories)
                          GridView.extent(
                            key: PageStorageKey(category.$1),
                            padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
                            maxCrossAxisExtent: 56,
                            children: [
                              for (final emoji in category.$3.split(' '))
                                InkResponse(
                                  onTap: () => choose(emoji),
                                  child: Center(
                                    child: Text(
                                      emoji,
                                      textScaler: TextScaler.noScaling,
                                      style: const TextStyle(fontSize: 27),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
