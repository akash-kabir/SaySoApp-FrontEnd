part of '../pip.dart';

// ===========================================================================
// Eyes & States
// ===========================================================================

const List<double> _eyeDefault = [30, -6, 12, 22, 0, 0]; // x, y, len, w, ang, bend
const List<double> _cloudEyeDefault = [34.5, -2.3, 2.5, 47, 0, 0];
const Map<String, int> _eyeField = {
  'x': 0,
  'y': 1,
  'len': 2,
  'w': 3,
  'ang': 4,
  'bend': 5,
};

List<double> _eyeFrom(List<double> base, [Map<String, double>? o]) {
  final e = List<double>.from(base);
  o?.forEach((k, v) => e[_eyeField[k]!] = v);
  return e;
}

List<double> _eye([Map<String, double>? o]) => _eyeFrom(_eyeDefault, o);
List<double> _ceye([Map<String, double>? o]) => _eyeFrom(_cloudEyeDefault, o);

List<double> _mirrorEye(List<double> e) => [
  -e[0],
  e[1],
  e[2],
  e[3],
  -e[4],
  -e[5],
];

List<List<double>> _pair([Map<String, double>? o]) {
  final right = _eye(o);
  return [_mirrorEye(right), right];
}

List<List<double>> _cpair([Map<String, double>? o]) {
  final right = _ceye(o);
  return [_mirrorEye(right), right];
}

final Map<String, double> kArc = {
  'y': -2,
  'len': 17,
  'w': 10,
  'ang': 90,
  'bend': -8,
};
final Map<String, double> kCArc = {
  'x': 34,
  'y': 0,
  'len': 20,
  'w': 13,
  'ang': 90,
  'bend': -12,
};

const List<String> _fxOrder = [
  'hop', 'hopHz', 'breathe', 'breatheHz', 'wobble',
  'talk', 'blink', 'gaze', 'lookX', 'lookY',
];
const Map<String, double> _fxDefault = {
  'hop': 0, 'hopHz': 1.6, 'breathe': 0, 'breatheHz': 0.4, 'wobble': 0,
  'talk': 0, 'blink': 1, 'gaze': 1, 'lookX': 0, 'lookY': 0,
};

List<double> _fx([Map<String, double>? o]) {
  final merged = {..._fxDefault, ...?o};
  return _fxOrder.map((k) => merged[k]!).toList(growable: false);
}

class _BodySpec {
  final double sx, sy, dx, dy, rot;
  final Map<String, double> h;
  const _BodySpec({
    this.sx = 1,
    this.sy = 1,
    this.dx = 0,
    this.dy = 0,
    this.rot = 0,
  }) : h = const {};
}

class PipState {
  final List<double> b; // 17: sx, sy, dx, dy, rot + 12 harmonics
  final List<double> e; // 12: eyeL(6) + eyeR(6), classic
  final List<double> ec; // 12: eyeL(6) + eyeR(6), cloud
  final List<double> f; // 10 fx values
  const PipState(this.b, this.e, this.ec, this.f);
}

PipState _state({
  _BodySpec body = const _BodySpec(),
  List<List<double>>? eyes,
  List<List<double>>? eyesCloud,
  Map<String, double>? fx,
}) {
  final ey = eyes ?? _pair();
  final ec = eyesCloud ?? _cpair();
  final b = <double>[
    body.sx,
    body.sy,
    body.dx,
    body.dy,
    body.rot,
    ..._harm(body.h),
  ];
  return PipState(b, [...ey[0], ...ey[1]], [...ec[0], ...ec[1]], _fx(fx));
}

final Map<String, String> kStateInfo = {
  'idle': 'Resting. Blinks and glances around on its own.',
  'smile': 'Resting with happy eyes.',
  'happy': 'Success, done, welcome back.',
  'wink': 'A playful acknowledgement.',
  'surprised': 'New information, an unexpected result.',
  'thinking': 'Loading, or a model working on an answer.',
  'curious': 'Eyes open and looking up attentively.',
  'listening': 'Waiting for input, or recording.',
  'speaking': 'A reply is streaming in.',
  'excited': 'Big wins and milestones.',
  'sleepy': 'Idle for a while, or offline.',
  'sad': 'Errors and empty states.',
};

final Map<String, PipState> pipStates = {
  'idle': _state(),
  'smile': _state(eyes: _pair(kArc), eyesCloud: _cpair(kCArc)),
  'happy': _state(
    body: const _BodySpec(sx: 1.06, sy: 0.94, dy: 4),
    eyes: _pair(kArc),
    eyesCloud: _cpair(kCArc),
    fx: {'hop': 6, 'hopHz': 1.3, 'blink': 0},
  ),
  'wink': _state(
    body: const _BodySpec(rot: 4, dy: 1),
    eyes: [
      _mirrorEye(_eye(kArc)),
      _eye({'y': -6}),
    ],
    eyesCloud: [_mirrorEye(_ceye(kCArc)), _ceye()],
    fx: {'blink': 0},
  ),
  'surprised': _state(
    body: const _BodySpec(sx: 0.97, sy: 1.05, dy: -2),
    eyes: _pair({'x': 26, 'y': -12, 'len': 1, 'w': 32}),
    eyesCloud: _cpair({'x': 34, 'y': -6, 'len': 2, 'w': 56}),
    fx: {'blink': 0.4},
  ),
  'curious': _state(
    eyes: [
      _mirrorEye(_eye({'y': -8, 'len': 9})),
      _eye({'y': -12, 'len': 13, 'w': 26}),
    ],
    eyesCloud: [
      _mirrorEye(_ceye({'y': -5, 'len': 2, 'w': 39})),
      _ceye({'y': -10, 'len': 4, 'w': 49}),
    ],
  ),
  'thinking': _state(
    body: const _BodySpec(dx: 5, rot: 6),
    eyes: [
      _mirrorEye(_eye({'x': 28, 'len': 8, 'w': 19})),
      _eye({'x': 32, 'len': 15, 'w': 24}),
    ],
    eyesCloud: [
      _mirrorEye(_ceye({'x': 33, 'len': 1, 'w': 36})),
      _ceye({'x': 37, 'len': 5, 'w': 50}),
    ],
    fx: {'wobble': 0.04, 'gaze': 0.3, 'lookX': 0.7, 'lookY': -0.75},
  ),
  'listening': _state(
    body: const _BodySpec(sx: 0.95, sy: 1.07, dy: -3, rot: 3),
    eyes: _pair({'x': 28, 'y': -14, 'len': 17, 'w': 23}),
    eyesCloud: _cpair({'x': 34, 'y': -8, 'len': 8, 'w': 46}),
    fx: {'breathe': 1.5, 'breatheHz': 0.6, 'gaze': 0.5},
  ),
  'speaking': _state(
    eyes: _pair({'y': -8, 'len': 11, 'w': 23}),
    eyesCloud: _cpair({'y': -4, 'len': 4, 'w': 46}),
    fx: {'talk': 1, 'breathe': 1, 'breatheHz': 0.8},
  ),
  'excited': _state(
    body: const _BodySpec(sx: 1.04, sy: 0.96),
    eyes: _pair({'x': 31, 'y': -10, 'len': 16, 'w': 25}),
    eyesCloud: _cpair({'x': 35, 'y': -8, 'len': 7, 'w': 48}),
    fx: {'hop': 16, 'hopHz': 2.2, 'blink': 0.5},
  ),
  'sleepy': _state(
    body: const _BodySpec(sx: 1.06, sy: 0.88, dy: 9, rot: -3),
    eyes: _pair({'y': 0, 'len': 17, 'w': 10, 'ang': 90, 'bend': 6}),
    eyesCloud: _cpair({'y': 2, 'len': 20, 'w': 11, 'ang': 90, 'bend': 9}),
    fx: {'breathe': 2.2, 'breatheHz': 0.3, 'blink': 0, 'gaze': 0},
  ),
  'sad': _state(
    body: const _BodySpec(sx: 0.99, sy: 0.93, dy: 8),
    eyes: _pair({'x': 28, 'y': 3, 'len': 11, 'w': 20, 'ang': 16}),
    eyesCloud: _cpair({'y': 4, 'len': 6, 'w': 42, 'ang': 14}),
    fx: {'breathe': 1.2, 'breatheHz': 0.25, 'gaze': 0.4},
  ),
};

final List<String> kStateNames = pipStates.keys.toList(growable: false);

final Map<String, String> kTaskInfo = {
  'loading2': 'Working on it. Pip stays in its ideal form while the segmented ring fills.',
  'loading3': "Working on it, with a measured amount of progress.",
  'searching': "Looking for something.",
  'sending': "Sending a message or a one-time code.",
  'sending_failure': "Sending failed.",
  'fetching': "Reaching for data.",
  'fetching_failure': "Fetching failed.",
  'passkey_adding': "Waiting for device prompt while a passkey is created.",
  'passkey_added': "The passkey was created.",
  'passkey_failed': "The passkey failed or was cancelled.",
  'code_sending': "Sending a one-time code.",
  'code_verifying': "Checking a code.",
  'code_done': "The code was sent or verified.",
  'code_failed': "The code failed.",
  'authenticating': "Checking authentication.",
  'authenticated': "Access granted.",
  'authentication_failed': "Wrong PIN or access denied.",
  'notification': "A new notification arrived.",
};

final List<String> kTaskNames = kTaskInfo.keys.toList(growable: false);
