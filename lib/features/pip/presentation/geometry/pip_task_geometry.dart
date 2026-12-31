part of '../../pip.dart';

void _easeBody(_BodyPart c, _BodyPart t, double k) {
  c.kind += (t.kind - c.kind) * k;
  c.cx += (t.cx - c.cx) * k;
  c.cy += (t.cy - c.cy) * k;
  c.ax += (t.ax - c.ax) * k;
  c.ay += (t.ay - c.ay) * k;
  c.cr += (t.cr - c.cr) * k;
  c.rot += (t.rot - c.rot) * k;
  c.s += (t.s - c.s) * k;
  c.a += (t.a - c.a) * k;
  c.ring += (t.ring - c.ring) * k;
  c.ringW += (t.ringW - c.ringW) * k;
}

void _easeEye(_EyePart c, _EyePart t, double k) {
  c.x += (t.x - c.x) * k;
  c.y += (t.y - c.y) * k;
  c.len += (t.len - c.len) * k;
  c.w += (t.w - c.w) * k;
  c.ang += (t.ang - c.ang) * k;
  c.bend += (t.bend - c.bend) * k;
  c.a += (t.a - c.a) * k;
  c.on += (t.on - c.on) * k;
}

void _easeMark(PipMarkPart c, PipMarkPart t, double k) {
  c.x1 += (t.x1 - c.x1) * k;
  c.y1 += (t.y1 - c.y1) * k;
  c.x2 += (t.x2 - c.x2) * k;
  c.y2 += (t.y2 - c.y2) * k;
  c.bend += (t.bend - c.bend) * k;
  c.arch += (t.arch - c.arch) * k;
  c.w += (t.w - c.w) * k;
  c.a += (t.a - c.a) * k;
  c.on += (t.on - c.on) * k;
}

void _easeRing(_RingPart c, _RingPart t, double k) {
  c.x += (t.x - c.x) * k;
  c.y += (t.y - c.y) * k;
  c.r += (t.r - c.r) * k;
  c.w += (t.w - c.w) * k;
  c.a += (t.a - c.a) * k;
  c.progress += (t.progress - c.progress) * k;
  c.done += (t.done - c.done) * k;
}

void _easeForm(_Form c, _Form t, double k) {
  _easeBody(c.body, t.body, k);
  for (int i = 0; i < 2; i++) {
    _easeEye(c.eye[i], t.eye[i], k);
  }
  for (int i = 0; i < kMarks; i++) {
    _easeMark(c.mark[i], t.mark[i], k);
  }
  _easeRing(c.lens, t.lens, k);
}

void _disc(_Form f, double cx, double cy, double r, [double a = 1]) {
  final b = f.body;
  b.kind = 0;
  b.cx = cx;
  b.cy = cy;
  b.ax = b.ay = b.cr = r;
  b.rot = 0;
  b.a = a;
}

void _dotEye(
  _Form f,
  int k,
  double x,
  double y,
  double r,
  double a, [
  double on = 0,
]) {
  final e = f.eye[k];
  e.x = x;
  e.y = y;
  e.len = 0.01;
  e.w = r * 2;
  e.ang = 0;
  e.bend = 0;
  e.a = a;
  e.on = on;
}

void _strokeEye(
  _Form f,
  int k,
  double x,
  double y,
  double len,
  double w,
  double ang,
  double bend,
  double a,
  double on,
) {
  final e = f.eye[k];
  e.x = x;
  e.y = y;
  e.len = len;
  e.w = w;
  e.ang = ang;
  e.bend = bend;
  e.a = a;
  e.on = on;
}

const List<double> _kWinkEye = [-34, 0, 20, 13, -90, 12];
const List<List<double>> _kSadEyes = [
  [-34.5, 4, 6, 42, -14, 0],
  [34.5, 4, 6, 42, 14, 0],
];

/// Pip's face while a task badge is up: the two big round eyes, or, as `k`
/// goes 0 -> 1, an expression in their place. Call after body.rot is set.
void _taskEyes(_Form f, String expr, double k, [double gx = 0, double gy = 0]) {
  final rest = [
    [-34.5 + gx, -2.3 + gy, 2.5, 47.0, 0.0, 0.0],
    [34.5 + gx, -2.3 + gy, 2.5, 47.0, 0.0, 0.0],
  ];
  List<List<double>> goal;
  if (expr == 'wink') {
    goal = [
      [
        _kWinkEye[0] + gx,
        _kWinkEye[1] + gy,
        _kWinkEye[2],
        _kWinkEye[3],
        _kWinkEye[4],
        _kWinkEye[5],
      ],
      rest[1],
    ];
  } else if (expr == 'sad') {
    goal = [
      [
        _kSadEyes[0][0] + gx,
        _kSadEyes[0][1] + gy,
        _kSadEyes[0][2],
        _kSadEyes[0][3],
        _kSadEyes[0][4],
        _kSadEyes[0][5],
      ],
      [
        _kSadEyes[1][0] + gx,
        _kSadEyes[1][1] + gy,
        _kSadEyes[1][2],
        _kSadEyes[1][3],
        _kSadEyes[1][4],
        _kSadEyes[1][5],
      ],
    ];
  } else {
    goal = rest;
  }
  if (expr == 'wink') f.body.rot += 4 * k;
  for (int i = 0; i < 2; i++) {
    final g = goal[i];
    final r = rest[i];
    final e = List<double>.generate(6, (j) => _lerp(r[j], g[j], k));
    _strokeEye(f, i, e[0], e[1], e[2], e[3], e[4], e[5], 1, 1);
  }
}

void _mark(
  _Form f,
  int i,
  double x1,
  double y1,
  double x2,
  double y2,
  double w,
  double a, [
  double on = 0,
  double bend = 0,
  double arch = 0,
]) {
  final m = f.mark[i];
  m.x1 = x1;
  m.y1 = y1;
  m.x2 = x2;
  m.y2 = y2;
  m.w = w;
  m.a = a;
  m.on = on;
  m.bend = bend;
  m.arch = arch;
}

void _markDot(
  _Form f,
  int i,
  double x,
  double y,
  double r,
  double a, [
  double on = 0,
]) => _mark(f, i, x, y, x + 0.01, y, r * 2, a, on);

void _resetForm(_Form f) {
  _disc(f, 0, 0, 12, 1);
  f.body.ring = 0;
  f.body.ringW = 0;
  f.body.s = 0.6;
  _dotEye(f, 0, -kSpacing.toDouble(), 0, 12, 0.5);
  _dotEye(f, 1, kSpacing.toDouble(), 0, 12, 0.5);
  for (int i = 0; i < kMarks; i++) {
    _mark(f, i, 0, 0, 0.01, 0, 8, 0);
  }
  f.lens
    ..x = 0
    ..y = 0
    ..r = 0
    ..w = 8
    ..a = 0
    ..done = 0;
}

// ===========================================================================
// The notification bell's timeline
// ===========================================================================
//
// One loop = `cycle` seconds: hidden BEHIND Pip -> pops up and clear of
// Pip's outline (black outline, empty fill) -> drops back down IN FRONT of
// Pip, bounces once as it lands, grows a bit and turns solid candy red ->
// holds -> fades, then repeats. Pip itself is never cut into; the bell just
// changes layer at the top of its jump, where it is fully clear of the
// body, so the swap can't be seen.

class _BellPose {
  final double y, s, a, colorT;
  final bool front;
  const _BellPose(this.y, this.s, this.a, this.colorT, this.front);
}

_BellPose _bellPose(double t) {
  final b = _kBell;
  double y = b.hideY, s = b.s0, a = 1, colorT = 0;
  bool front = false;
  if (t < 0.3) {
    // tucked away behind Pip
  } else if (t < 0.95) {
    y = _lerp(
      b.hideY,
      b.apexY,
      _easeOut3((t - 0.3) / 0.65),
    ); // springs up from behind
  } else if (t < 1.55) {
    final u = (t - 0.95) / 0.6; // falls back down, now in front of Pip
    front = true;
    y = _lerp(b.apexY, b.restY, u * u);
    s = _lerp(b.s0, b.s1, _easeOutBack(u)); // magnifies, with a little pop
    colorT = u >= b.redDelay
        ? 1.0
        : 0.0; // snaps from black/empty to candy red, in one instant
  } else {
    front = true;
    colorT = 1.0;
    s = b.s1;
    if (t < 1.95) {
      final u = (t - 1.55) / 0.4; // one small rebound on landing
      y = b.restY - 14 * 4 * u * (1 - u) * (1 - u);
    } else {
      y = b.restY;
      if (t >= 2.9) {
        final u = _smoothstep((t - 2.9) / 0.5); // fade out, ready to loop
        a = 1 - u;
        s = b.s1 * (1 - 0.12 * u);
      }
    }
  }
  return _BellPose(y, s, a, colorT, front);
}

// ===========================================================================
// Tasks: where every part wants to be `ft` seconds into a task
// ===========================================================================
//
// Units are the body's. `prog` is 0..1, or null when the amount is unknown.
// This mirrors pip.js's `bloubTaskTargets`, the only target generator the
// public API actually reaches (pip.js keeps two earlier, unreachable
// generators around as historical scaffolding; they are intentionally not
// ported here since no task name ever selects them).
bool _taskTargets(
  String task,
  double ft,
  _Form f,
  double? prog,
  double gx,
  double gy,
) {
  final body = f.body;
  body.kind = 1;
  body.s = 0.62;
  body.cx = 0;
  body.cy = 0;
  body.a = 1;

  if (task == 'loading2') {
    final progress = prog ?? math.min(1.0, ft / 2.4);
    final complete = progress >= 0.999;
    final breath = complete ? 0.0 : math.sin(ft * 2.4) * 0.025;
    final gazeAngle = -math.pi / 2 + progress * kTau;
    final gazeX = math.cos(gazeAngle) * 4;
    final gazeY = math.sin(gazeAngle) * 4;
    body.kind = 1;
    body.s = 1 + breath;
    body.rot = complete ? 0.0 : math.sin(ft * 1.2) * 1.8;
    body.cx = 0;
    body.cy = complete ? 0.0 : math.sin(ft * 2.4) * 1.5;
    _strokeEye(f, 0, -34.5 + gazeX, -2.3 + gazeY, 2.5, 47, 0, 0, 1, 1);
    _strokeEye(f, 1, 34.5 + gazeX, -2.3 + gazeY, 2.5, 47, 0, 0, 1, 1);
    return true;
  }

  if (task == 'searching') {
    final breathe = math.sin(ft * 2.4) * 0.025;
    final lensAngle = -math.pi / 2 + ft * 1.1;
    const lensR = 96.0;
    final ux = math.cos(lensAngle), uy = math.sin(lensAngle);
    final lensX = lensR * ux, lensY = lensR * uy;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = 0;
    body.cy = math.sin(ft * 1.6) * 1.5;
    body.rot = math.sin(ft * 1.2) * 1.8;
    final gazeX = ux * 4, gazeY = uy * 3;
    _strokeEye(f, 0, -34.5 + gazeX, -2.3 + gazeY, 2.5, 47, 0, 0, 1, 1);
    _strokeEye(f, 1, 34.5 + gazeX, -2.3 + gazeY, 2.5, 47, 0, 0, 1, 1);
    f.lens
      ..x = lensX
      ..y = lensY
      ..r = 15
      ..w = 6.5
      ..a = 1;
    const hx = 0.62, hy = 0.79;
    _mark(
      f,
      0,
      lensX + hx * 20,
      lensY + hy * 20,
      lensX + hx * 33,
      lensY + hy * 33,
      7,
      1,
      0,
    );
    _mark(f, 1, lensX - 5, lensY - 6, lensX - 2, lensY - 3, 2.2, 0.55, 0);
    return true;
  }

  if (task == 'sending' || task == 'sending_failure') {
    final e = task == 'sending_failure' ? kCrossEnd : kTickEnd;
    final breathe = math.sin(ft * 2.4) * 0.025;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = 0;
    body.cy = math.sin(ft * 1.6) * 1.5;
    body.rot = math.sin(ft * 1.2) * 1.8;
    const bx = 58.0, by = -64.0;
    final cyc = _frac(ft / 2.3);
    final sendProgress = prog == null
        ? _clampD(cyc / 0.6, 0, 1)
        : _clampD(prog, 0, 1);
    final doneT = _smoothstep(_clampD((sendProgress - 0.85) / 0.15, 0, 1));
    _taskEyes(
      f,
      task == 'sending_failure' ? 'sad' : 'wink',
      doneT,
      gx * 5,
      gy * 5,
    );
    f.lens
      ..x = bx
      ..y = by
      ..r = 20
      ..w = 4
      ..a = 1
      ..progress = sendProgress
      ..done = doneT;
    _mark(
      f,
      3,
      _lerp(bx, bx + e[0][0], doneT),
      _lerp(by + 8, by + e[0][1], doneT),
      _lerp(bx, bx + e[0][2], doneT),
      _lerp(by - 4, by + e[0][3], doneT),
      4.5,
      1,
      1,
    );
    _mark(
      f,
      4,
      _lerp(bx - 7, bx + e[1][0], doneT),
      _lerp(by + 1, by + e[1][1], doneT),
      _lerp(bx, bx + e[1][2], doneT),
      _lerp(by - 8, by + e[1][3], doneT),
      4.5,
      1,
      1,
    );
    _mark(f, 5, bx + 7, by + 1, bx, by - 8, 4, 1 - doneT, 1);
    return true;
  }

  if (task == 'fetching' || task == 'fetching_failure') {
    final e = task == 'fetching_failure' ? kCrossEnd : kTickEnd;
    final breathe = math.sin(ft * 2.4) * 0.025;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = 0;
    body.cy = math.sin(ft * 1.6) * 1.5;
    body.rot = math.sin(ft * 1.2) * 1.8;
    const bx = 58.0, by = -64.0;
    final cyc = _frac(ft / 2.3);
    final progress = prog == null
        ? _clampD(cyc / 0.6, 0, 1)
        : _clampD(prog, 0, 1);
    final doneT = _smoothstep(_clampD((progress - 0.85) / 0.15, 0, 1));
    _taskEyes(
      f,
      task == 'fetching_failure' ? 'sad' : 'wink',
      doneT,
      gx * 5,
      gy * 5,
    );
    f.lens
      ..x = bx
      ..y = by
      ..r = 20
      ..w = 4
      ..a = 1
      ..progress = progress
      ..done = doneT;
    _mark(
      f,
      0,
      _lerp(bx, bx + e[0][0], doneT),
      _lerp(by - 8, by + e[0][1], doneT),
      _lerp(bx, bx + e[0][2], doneT),
      _lerp(by + 4, by + e[0][3], doneT),
      4.5,
      1,
      1,
    );
    _mark(
      f,
      1,
      _lerp(bx - 7, bx + e[1][0], doneT),
      _lerp(by - 1, by + e[1][1], doneT),
      _lerp(bx, bx + e[1][2], doneT),
      _lerp(by + 8, by + e[1][3], doneT),
      4.5,
      1,
      1,
    );
    _mark(f, 2, bx + 7, by - 1, bx, by + 8, 4, 1 - doneT, 1);
    return true;
  }

  if (task == 'loading3') {
    final t = prog == null
        ? ft % 3.6
        : ft; // no reported progress: preview on a loop
    final progress = prog == null
        ? _clampD(t / 2.3, 0, 1)
        : _clampD(prog, 0, 1);
    final doneT = _smoothstep(_clampD((progress - 0.85) / 0.15, 0, 1));
    final glance = math.sin(
      math.pi * _clampD(t / 1.0, 0, 1),
    ); // a quick look toward the badge as it starts
    final hop = -5.5 * math.sin(math.pi * doneT); // a small hop as it finishes
    final breathe = math.sin(ft * 2.4) * 0.025;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = 0;
    body.cy = math.sin(ft * 1.6) * 1.5 + hop;
    body.rot = math.sin(ft * 1.2) * 1.8;
    _taskEyes(f, 'wink', doneT, glance * 4.5, -glance * 3.5);
    final kx = 58.0, ky = -64.0 + hop; // the badge rides along with Pip's hop
    f.lens
      ..x = kx
      ..y = ky
      ..r = 20
      ..w = 4
      ..a = 1
      ..progress = progress
      ..done = doneT;
    _markDot(
      f,
      0,
      kx,
      ky,
      (2.4 + 0.6 * math.sin(ft * 5)) * (1 - doneT),
      1 - doneT,
      1,
    ); // pulsing dot: still working
    _mark(
      f,
      1,
      _lerp(kx, kx + kTickEnd[0][0], doneT),
      _lerp(ky, ky + kTickEnd[0][1], doneT),
      _lerp(kx, kx + kTickEnd[0][2], doneT),
      _lerp(ky, ky + kTickEnd[0][3], doneT),
      4.5,
      doneT,
      1,
    );
    _mark(
      f,
      2,
      _lerp(kx, kx + kTickEnd[1][0], doneT),
      _lerp(ky, ky + kTickEnd[1][1], doneT),
      _lerp(kx, kx + kTickEnd[1][2], doneT),
      _lerp(ky, ky + kTickEnd[1][3], doneT),
      4.5,
      doneT,
      1,
    );
    return true;
  }

  if (task == 'code_sending' ||
      task == 'code_verifying' ||
      task == 'code_done' ||
      task == 'code_failed') {
    final working = task == 'code_sending' || task == 'code_verifying';
    final failed = task == 'code_failed';
    final e = failed ? kCrossEnd : kTickEnd;
    final t = working ? ft : ft % 3.4;
    final doneT = working ? 0.0 : _smoothstep(_clampD((t - 0.25) / 0.4, 0, 1));
    final hop = working || failed
        ? 0.0
        : -6 * math.sin(math.pi * _clampD((t - 0.5) / 0.5, 0, 1));
    final shake = failed && t > 0.5
        ? 3.2 * math.sin((t - 0.5) * 42) * (1 - _clampD((t - 0.5) / 0.6, 0, 1))
        : 0.0;
    final glance = working ? math.sin(math.pi * _clampD(ft / 1.0, 0, 1)) : 0.0;
    final breathe = math.sin(ft * 2.4) * 0.025;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = shake;
    body.cy = math.sin(ft * 1.6) * 1.5 + hop;
    body.rot = math.sin(ft * 1.2) * 1.8;
    _taskEyes(f, failed ? 'sad' : 'wink', doneT, glance * 4.5, -glance * 3.5);
    final kx = 58 + shake, ky = -64.0 + hop;
    f.lens
      ..x = kx
      ..y = ky
      ..r = 20
      ..w = 4
      ..a = 1
      ..progress = working ? 0.3 : 1.0
      ..done = doneT;
    final sag = failed ? 3 * _smoothstep(_clampD(t / 0.22, 0, 1)) : 0.0;
    for (int i = 0; i < 4; i++) {
      double ox = 0, oy = 0, rr = kCodeDotR, al = 1;
      if (task == 'code_sending') {
        final q = _frac(
          (ft - i * 0.13) / 1.5,
        ); // each dot runs the loop a beat behind its neighbour
        if (q < 0.75) {
          final e2 = _easeIn3(
            _clampD((q - 0.35) / 0.4, 0, 1),
          ); // launch toward the upper right and fade
          ox = e2 * 10;
          oy = -e2 * 10;
          al = 1 - e2;
          rr = kCodeDotR * (1 - 0.4 * e2);
        } else {
          rr =
              kCodeDotR *
              _easeOut3(
                _clampD((q - 0.88) / 0.12, 0, 1),
              ); // a fresh dot grows back in its place
        }
      } else if (task == 'code_verifying') {
        final sweep =
            -1 +
            _frac(ft / 1.4) *
                6; // the highlight travels left to right, off both ends
        final h = math.exp(-math.pow(sweep - i, 2) / 0.6);
        rr = kCodeDotR * (0.72 + 0.5 * h);
        al = 0.5 + 0.5 * h;
        oy = -2.2 * h;
      }
      final gx = kx + (i - 1.5) * kCodeDotDx + ox;
      final gy = ky + oy + sag;
      if (working) {
        _markDot(f, i, gx, gy, rr, al, 1);
      } else if (i == 1 || i == 2) {
        final ee =
            e[i -
                1]; // the two middle dots stretch into the tick's (or cross's) two strokes
        _mark(
          f,
          i,
          _lerp(gx, kx + ee[0], doneT),
          _lerp(gy, ky + ee[1], doneT),
          _lerp(gx + 0.01, kx + ee[2], doneT),
          _lerp(gy, ky + ee[3], doneT),
          _lerp(2 * rr, 4.5, doneT),
          1,
          1,
        );
      } else {
        _markDot(
          f,
          i,
          _lerp(gx, kx, doneT),
          gy,
          rr * (1 - doneT),
          1 - doneT,
          1,
        ); // the outer two pull in and vanish
      }
    }
    return true;
  }

  if (task == 'passkey_adding' ||
      task == 'passkey_added' ||
      task == 'passkey_failed') {
    final adding = task == 'passkey_adding';
    final failed = task == 'passkey_failed';
    final e = failed ? kCrossEnd : kTickEnd;
    final t = adding ? ft : ft % 3.4;
    final twist = adding
        ? math.sin(ft * 3.4) * 0.28
        : (failed ? 0.0 : 0.45 * math.sin(math.pi * _clampD(t / 0.4, 0, 1)));
    final shudder = failed
        ? math.sin(t * 70) * 1.8 * (1 - _clampD(t / 0.4, 0, 1))
        : 0.0;
    final doneT = adding ? 0.0 : _smoothstep(_clampD((t - 0.38) / 0.4, 0, 1));
    final hop = adding || failed
        ? 0.0
        : -6 * math.sin(math.pi * _clampD((t - 0.6) / 0.5, 0, 1));
    final shake = failed && t > 0.6
        ? 3.2 * math.sin((t - 0.6) * 42) * (1 - _clampD((t - 0.6) / 0.6, 0, 1))
        : 0.0;
    final breathe = math.sin(ft * 2.4) * 0.025;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = shake;
    body.cy = math.sin(ft * 1.6) * 1.5 + hop;
    body.rot = math.sin(ft * 1.2) * 1.8;
    _taskEyes(f, failed ? 'sad' : 'wink', doneT, gx * 5, gy * 5);
    final kx = 58 + shake, ky = -64.0 + hop;
    final cx = kx + shudder;
    final ang = kKeyAngle + twist;
    f.lens
      ..x = kx
      ..y = ky
      ..r = 20
      ..w = 4
      ..a = 1
      ..progress = adding ? 0.3 : 1.0
      ..done = doneT;
    final head = _keyPt(kKeyHead[0], kKeyHead[1], ang, cx, ky);
    _markDot(
      f,
      0,
      head[0],
      head[1],
      kKeyHead[2] * kKeyS * (1 - doneT),
      1 - doneT,
      1,
    ); // the key's bow
    final s1 = _keyPt(kKeyShaft[0], kKeyShaft[1], ang, cx, ky);
    final s2 = _keyPt(kKeyShaft[2], kKeyShaft[3], ang, cx, ky);
    _mark(
      f,
      1,
      _lerp(s1[0], cx + e[1][0], doneT),
      _lerp(s1[1], ky + e[1][1], doneT),
      _lerp(s2[0], cx + e[1][2], doneT),
      _lerp(s2[1], ky + e[1][3], doneT),
      _lerp(kKeyShaft[4] * kKeyS, 4.5, doneT),
      1,
      1,
    );
    final t1 = _keyPt(kKeyTooth[0], kKeyTooth[1], ang, cx, ky);
    final t2 = _keyPt(kKeyTooth[2], kKeyTooth[3], ang, cx, ky);
    _mark(
      f,
      2,
      _lerp(t1[0], cx + e[0][0], doneT),
      _lerp(t1[1], ky + e[0][1], doneT),
      _lerp(t2[0], cx + e[0][2], doneT),
      _lerp(t2[1], ky + e[0][3], doneT),
      _lerp(kKeyTooth[4] * kKeyS, 4.5, doneT),
      1,
      1,
    );
    final u1 = _keyPt(kKeyTooth2[0], kKeyTooth2[1], ang, cx, ky);
    final u2 = _keyPt(kKeyTooth2[2], kKeyTooth2[3], ang, cx, ky);
    _mark(
      f,
      3,
      u1[0],
      u1[1],
      u2[0],
      u2[1],
      kKeyTooth2[4] * kKeyS,
      1 - doneT,
      1,
    ); // second tooth fades
    return true;
  }

  if (task == 'authenticating' ||
      task == 'authenticated' ||
      task == 'authentication_failed') {
    final working = task == 'authenticating';
    final failed = task == 'authentication_failed';
    final opened = task == 'authenticated';
    final t = working ? ft : ft % 3.4;
    final doneT = working ? 0.0 : _smoothstep(_clampD((t - 0.5) / 0.4, 0, 1));
    final flatT = working ? 0.0 : _smoothstep(_clampD((t - 0.36) / 0.3, 0, 1));
    final lift = opened ? kLockLift * _easeOut3(_clampD(t / 0.2, 0, 1)) : 0.0;
    final swing = opened
        ? (kLockOpenDeg * math.pi / 180) *
              _easeOut3(_clampD((t - 0.16) / 0.36, 0, 1))
        : 0.0;
    final decay = failed ? 1 - _clampD(t / 0.55, 0, 1) : 0.0;
    final shudder = math.sin(t * 58) * 2.6 * decay;
    final rattle = -(math.sin(t * 29)).abs() * 1.4 * decay;
    final hop = working || failed
        ? 0.0
        : -6 * math.sin(math.pi * _clampD((t - 0.75) / 0.5, 0, 1));
    final shake = failed && t > 0.75
        ? 3.2 *
              math.sin((t - 0.75) * 42) *
              (1 - _clampD((t - 0.75) / 0.6, 0, 1))
        : 0.0;
    final breathe = math.sin(ft * 2.4) * 0.025;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = shake;
    body.cy = math.sin(ft * 1.6) * 1.5 + hop;
    body.rot = math.sin(ft * 1.2) * 1.8;
    _taskEyes(f, failed ? 'sad' : 'wink', doneT, gx * 5, gy * 5);
    final kx = 58 + shake, ky = -64.0 + hop;
    final cx = kx + shudder;
    final oy = ky + kLockDy * (1 - doneT);
    f.lens
      ..x = kx
      ..y = ky
      ..r = 20
      ..w = 4
      ..a = 1
      ..progress = working ? 0.3 : 1.0
      ..done = doneT;
    final s = kLockShackle, b2 = kLockBody;
    if (failed) {
      final x =
          kCrossEnd[0]; // the shackle becomes one diagonal, the body the other
      _mark(
        f,
        0,
        _lerp(cx + s[0], kx + x[0], doneT),
        _lerp(oy + s[1] + rattle, ky + x[1], doneT),
        _lerp(cx + s[2], kx + x[2], doneT),
        _lerp(oy + s[3] + rattle, ky + x[3], doneT),
        _lerp(s[4], 4.5, flatT),
        1,
        1,
        0,
        _lerp(s[5], 0, flatT),
      );
      _mark(
        f,
        1,
        _lerp(cx + b2[0], kx - 7, doneT),
        _lerp(oy + b2[1], ky + 7, doneT),
        _lerp(cx + b2[2], kx + 7, doneT),
        _lerp(oy + b2[3], ky - 7, doneT),
        _lerp(b2[4], 4.5, flatT),
        1,
        1,
      );
    } else {
      final l = kTickEnd[1]; // the tick's long stroke
      final th = _lerp(swing, kTickLongAngle, doneT);
      final len = _lerp(s[2] - s[0], kTickLongLen, doneT);
      final px = _lerp(cx + s[0], kx + l[0], doneT);
      final py = _lerp(oy + s[1] - lift, ky + l[1], doneT);
      _mark(
        f,
        0,
        px,
        py,
        px + len * math.cos(th),
        py + len * math.sin(th),
        _lerp(s[4], 4.5, flatT),
        1,
        1,
        0,
        _lerp(s[5], 0, flatT),
      );
      final tk = kTickEnd[0]; // the tick's short stroke
      _mark(
        f,
        1,
        _lerp(cx + b2[0], kx + tk[0], doneT),
        _lerp(oy + b2[1], ky + tk[1], doneT),
        _lerp(cx + b2[2], kx + tk[2], doneT),
        _lerp(oy + b2[3], ky + tk[3], doneT),
        _lerp(b2[4], 4.5, flatT),
        1,
        1,
      );
    }
    return true;
  }

  if (task == 'notification') {
    final breathe = math.sin(ft * 2.4) * 0.025;
    body.kind = 1;
    body.s = 1 + breathe;
    body.cx = 0;
    body.cy = math.sin(ft * 1.6) * 1.5;
    body.rot = math.sin(ft * 1.2) * 1.8;
    final nc =
        _frac(ft / _kBell.cycle) *
        _kBell.cycle; // where the bell is in its loop
    _taskEyes(
      f,
      'wink',
      _smoothstep(_clampD((nc - 1.35) / 0.3, 0, 1)) *
          (1 - _smoothstep(_clampD((nc - 2.9) / 0.4, 0, 1))),
      gx * 5,
      gy * 5,
    );
    return true;
  }

  return false;
}

/// Where every part wants to be `ft` seconds into a task.
void _formTargets(
  String task,
  double ft,
  double? prog,
  _Form f,
  double gx,
  double gy,
) {
  _resetForm(f);
  _taskTargets(task, ft, f, prog, gx, gy);
}


// ===========================================================================
// Drawing
// ===========================================================================

/// A mark/stroke's path: a quadratic curve bowed by `bend`, or — when
/// `arch` is set (used by the padlock's shackle) — both handles rising off
/// the ends on the same side the bend would have bowed to, like a staple.
Path markPath(PipMarkPart m) {
  final dxm = m.x2 - m.x1;
  final dym = m.y2 - m.y1;
  final lenRaw = math.sqrt(dxm * dxm + dym * dym);
  final l = lenRaw == 0 ? 1.0 : lenRaw; // JS: `Math.hypot(...) || 1`
  final path = Path()..moveTo(m.x1, m.y1);
  if (m.arch > 0.02) {
    final ax = (dym / l) * m.arch;
    final ay = (-dxm / l) * m.arch;
    path.cubicTo(m.x1 + ax, m.y1 + ay, m.x2 + ax, m.y2 + ay, m.x2, m.y2);
  } else {
    final qx = (m.x1 + m.x2) / 2 + (dym / l) * m.bend * 2;
    final qy = (m.y1 + m.y2) / 2 + (-dxm / l) * m.bend * 2;
    path.quadraticBezierTo(qx, qy, m.x2, m.y2);
  }
  return path;
}

