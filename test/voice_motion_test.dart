import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/features/chat/presentation/widgets/audio_bubble.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets('voice control switches in place (reduced=$reduced)', (
      tester,
    ) async {
      Future<void> show({bool playing = false, bool loading = false}) =>
          tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: Center(
                  child: SizedBox.square(
                    dimension: 26,
                    child: VoicePlaybackIcon(
                      playing: playing,
                      loading: loading,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          );
      await show();
      expect(find.byIcon(CupertinoIcons.play_fill), findsOneWidget);
      final center = tester.getCenter(find.byType(VoicePlaybackIcon));
      await show(loading: true);
      expect(
        tester
            .widget<CupertinoActivityIndicator>(
              find.byType(CupertinoActivityIndicator),
            )
            .animating,
        !reduced,
      );
      await tester.pump(const Duration(milliseconds: 180));
      await show(playing: true);
      expect(find.byIcon(CupertinoIcons.pause_fill), findsOneWidget);
      expect(
        find.byType(CupertinoActivityIndicator),
        reduced ? findsNothing : findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActivityIndicator), findsNothing);
      expect(tester.getCenter(find.byType(VoicePlaybackIcon)), center);
      await show();
      await tester.pumpAndSettle();
      expect(find.byIcon(CupertinoIcons.play_fill), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.pause_fill), findsNothing);
    });
  }

  testWidgets('playback updates only the waveform and resets when complete', (
    tester,
  ) async {
    final position = ValueNotifier<double>(0);
    addTearDown(position.dispose);
    var builds = 0;
    final painter = WaveformPainter(
      waveforms: const [0.5, 1],
      progress: position,
      accent: true,
      activeColor: Colors.blue,
      inactiveColor: Colors.grey,
    );
    await tester.pumpWidget(
      Center(
        child: Builder(
          builder: (_) {
            builds++;
            return CustomPaint(size: const Size(5, 44), painter: painter);
          },
        ),
      ),
    );
    final canvas = find.byType(CustomPaint);
    expect(canvas, paints..line(color: Colors.grey));
    position.value = .5;
    await tester.pump();
    expect(
      canvas,
      paints
        ..line(color: Colors.blue)
        ..line(color: Colors.grey),
    );
    position.value = 1;
    await tester.pump();
    expect(
      canvas,
      paints
        ..line(color: Colors.blue)
        ..line(color: Colors.blue),
    );
    position.value = 0;
    await tester.pump();
    expect(canvas, paints..line(color: Colors.grey));
    expect(builds, 1);
  });
}
