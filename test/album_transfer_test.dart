import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/services/media/album_transfer.dart';

void main() {
  test('two photo uploads overlap and publish in selection order', () async {
    final started = <int>[];
    final sent = <int>[];
    final releaseFirst = Completer<void>();
    final run = transferAlbum(
      [1, 2, 3, 4, 5],
      isPhoto: (_) => true,
      transfer: (item, previous) async {
        started.add(item);
        if (item == 1) await releaseFirst.future;
        if (previous != null) await previous;
        sent.add(item);
      },
    );
    await Future<void>.delayed(Duration.zero);
    expect(started, [1, 2]);
    expect(sent, isEmpty);
    releaseFirst.complete();
    await run;
    expect(sent, [1, 2, 3, 4, 5]);
  });

  test('download pair can finish out of order, videos run alone', () async {
    var active = 0;
    var peak = 0;
    final done = <String>[];
    final gate = Completer<void>();
    await transferAlbum(
      ['a', 'b', 'video', 'c'],
      isPhoto: (m) => m != 'video',
      transfer: (m, _) async {
        active++;
        if (active > peak) peak = active;
        if (m == 'a') await gate.future;
        if (m == 'b') gate.complete();
        if (m == 'video') expect(active, 1);
        done.add(m);
        active--;
      },
    );
    expect(peak, 2);
    expect(done, ['b', 'a', 'video', 'c']);
  });

  test('one handled upload failure does not block later photos', () async {
    final sent = <int>[];
    await transferAlbum(
      [1, 2, 3],
      isPhoto: (_) => true,
      transfer: (m, previous) async {
        if (m == 1) return;
        if (previous != null) await previous;
        sent.add(m);
      },
    );
    expect(sent, [2, 3]);
  });
}
