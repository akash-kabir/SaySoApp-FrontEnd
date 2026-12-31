import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/imessage_bubble.dart';
import 'package:sayso_app/components/chat/chat_media.dart';
import 'package:sayso_app/components/chat/stacked_media_cards.dart';
import 'package:sayso_app/core/theme/app_colors.dart';
import 'package:sayso_app/core/theme/app_theme.dart';
import 'package:sayso_app/features/chat/presentation/providers/chat_provider.dart';
import 'package:sayso_app/features/chat/presentation/widgets/audio_bubble.dart';
import 'package:sayso_app/features/chat/presentation/widgets/rich_attachment_bubbles.dart';

void main() {
  ChatMessage message(String type, {String? name, List<double>? samples}) =>
      ChatMessage(
        id: 'test',
        isMe: false,
        senderId: 'peer',
        text: jsonEncode({
          'sayso_type': 'media',
          'media_type': type,
          'file_name': name,
          'file_size': 4194304,
          'waveforms': samples,
          'duration_ms': 800,
        }),
      );

  Widget frame(Widget child, {double width = 290, double scale = 1}) =>
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: width,
                child: Align(child: child),
              ),
            ),
          ),
        ),
      );

  test('media keeps chat-specific clipping, stable keys and hidden votes', () {
    final image = ChatMessage(
      id: 'a',
      senderId: 'peer',
      isMe: false,
      text: jsonEncode({
        'sayso_type': 'media',
        'media_type': 'image',
        'url': 'photo.jpg',
      }),
    );
    Widget? render(
      ChatMessage item, {
      bool group = false,
      List<ChatMessage>? stack,
    }) => buildChatMedia(
      item,
      isMe: false,
      isGroup: group,
      allMessages: [item],
      stack: stack,
    );
    expect((render(image) as ClipPath).child!.key, const ValueKey('img_a'));
    expect(
      (render(image, group: true) as ClipPath).child!.key,
      const ValueKey('img_photo.jpg'),
    );
    expect(render(image, stack: [image, image]), isA<StackedMediaCards>());
    expect(render(image.copyWith(isDeleted: true)), isNull);
    expect(render(message('video')), isA<ClipPath>());
    expect(render(message('audio')), isA<AudioBubble>());
    expect(render(message('file')), isA<FileBubble>());
    expect(render(message('location')), isA<LocationBubble>());
    expect(render(message('poll_vote')), isNull);
    expect(render(message('poll')), isA<PollBubble>());
  });

  testWidgets('single media has one tail and albums have one rounded outline', (
    tester,
  ) async {
    for (final group in [false, true]) {
      for (final outgoing in [false, true]) {
        final items = [
          message('image'),
          message('video').copyWith(id: 'video'),
        ];
        for (final item in items) {
          final single = buildChatMedia(
            item,
            isMe: outgoing,
            isGroup: group,
            allMessages: items,
          )!;
          await tester.pumpWidget(frame(single));
          final shape = (single as ClipPath).clipper as IMessageBubbleClipper;
          expect(shape.isMe, outgoing);
          expect(shape.showTail, isTrue);
          expect(
            find.descendant(
              of: find.byWidget(single),
              matching: find.byType(ClipRRect),
            ),
            findsNothing,
          );
        }
        final grid = buildChatMedia(
          items.first,
          isMe: outgoing,
          isGroup: group,
          allMessages: items,
          stack: items,
        )!;
        await tester.pumpWidget(frame(grid));
        expect(grid, isA<StackedMediaCards>());
        expect(
          find.descendant(
            of: find.byWidget(grid),
            matching: find.byType(ClipRRect),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byWidget(grid),
            matching: find.byType(ClipPath),
          ),
          findsNothing,
        );
      }
    }
  });

  testWidgets('old poll results stay readable without voting controls', (
    tester,
  ) async {
    final poll = message('poll').copyWith(
      text:
          '{"sayso_type":"media","media_type":"poll","poll_id":"p","question":"When?","options":["Today","Tomorrow"]}',
    );
    final vote = message('poll_vote').copyWith(
      text:
          '{"sayso_type":"media","media_type":"poll_vote","poll_id":"p","option_index":0}',
    );
    await tester.pumpWidget(
      frame(
        buildChatMedia(
          poll,
          isMe: false,
          isGroup: true,
          allMessages: [poll, vote],
        )!,
      ),
    );
    expect(find.text('When?'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('1 vote'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining('Tap to vote'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(PollBubble),
        matching: find.byType(GestureDetector),
      ),
      findsNothing,
    );
  });

  testWidgets('mounted file and voice bubbles update in both directions', (
    tester,
  ) async {
    final phone = tester.platformDispatcher;
    addTearDown(phone.clearPlatformBrightnessTestValue);
    for (final sent in [true, false]) {
      phone.platformBrightnessTestValue = Brightness.light;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          home: Scaffold(
            body: Column(
              children: [
                FileBubble(
                  msg: message('file', name: 'Notes.pdf'),
                  isMe: sent,
                ),
                FileBubble(
                  msg: message('file', name: 'Clip.caf'),
                  isMe: sent,
                ),
                AudioBubble(msg: message('audio'), isMe: sent),
              ],
            ),
          ),
        ),
      );
      final state = tester.state(find.byType(AudioBubble));
      for (final brightness in [Brightness.light, Brightness.dark]) {
        phone.platformBrightnessTestValue = brightness;
        await tester.pumpAndSettle();
        final colors = brightness == Brightness.light
            ? AppColors.light
            : AppColors.dark;
        final bubbles = tester.widgetList<IMessageBubble>(
          find.byType(IMessageBubble),
        );
        expect(bubbles, hasLength(3));
        expect(
          bubbles.map((bubble) => bubble.color),
          everyElement(colors.bubble(sent)),
        );
        expect(
          tester.widget<Text>(find.text('Clip.caf')).style!.color,
          colors.bubbleText(sent),
        );
        expect(tester.state(find.byType(AudioBubble)), same(state));
      }
    }
  });

  testWidgets('audio attachments use a document card with type and size', (
    tester,
  ) async {
    await tester.pumpWidget(
      frame(
        FileBubble(
          msg: message('file', name: 'Audio Message.caf'),
          isMe: false,
        ),
      ),
    );
    expect(find.text('Audio Message.caf'), findsOneWidget);
    expect(find.textContaining('Audio Recording · 4'), findsOneWidget);
    expect(find.byType(IMessageBubble), findsOneWidget);
    expect(
      tester.widget<IMessageBubble>(find.byType(IMessageBubble)).isMe,
      isFalse,
    );
    await tester.pumpWidget(
      frame(
        FileBubble(
          msg: message('file', name: 'Annual_report_long_name_2026.pdf'),
          isMe: true,
        ),
        width: 200,
        scale: 1.6,
      ),
    );
    expect(find.textContaining('PDF Document'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('voice notes keep the timer, control and a bounded waveform', (
    tester,
  ) async {
    for (final samples in <List<double>>[
      [],
      [0.6],
      [0.2, 1, 0.2],
      List.filled(120, 0.4),
    ]) {
      await tester.pumpWidget(
        frame(
          AudioBubble(msg: message('audio', samples: samples), isMe: true),
          width: 216,
          scale: 1.5,
        ),
      );
      expect(find.text('00:01'), findsOneWidget);
      expect(find.bySemanticsLabel('Play voice message'), findsOneWidget);
      final waveform = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is WaveformPainter,
      );
      expect(tester.getSize(waveform).width, greaterThan(50));
      expect(tester.takeException(), isNull);
    }
  });
}
