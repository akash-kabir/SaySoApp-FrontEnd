import 'dart:async';

/// Short edits that are sent immediately never need a typing event.
class TypingSignal {
  TypingSignal(this._send);

  final void Function(bool) _send;
  Timer? _pulse;
  Timer? _idle;
  bool _announced = false;

  void changed(String text) {
    if (text.trim().isEmpty) return stop();
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 2), stop);
    _pulse ??= Timer(const Duration(milliseconds: 400), () {
      _announced = true;
      _send(true);
      _pulse = Timer.periodic(const Duration(seconds: 3), (_) => _send(true));
    });
  }

  void stop() {
    _idle?.cancel();
    _pulse?.cancel();
    _pulse = null;
    if (_announced) _send(false);
    _announced = false;
  }
}
