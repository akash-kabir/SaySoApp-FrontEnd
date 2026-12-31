part of '../../pip.dart';

/// The character's whole runtime state and per-frame simulation, ported
/// 1:1 from `createPip()` in pip.js. Drive it with [tick] (a [Pip] widget
/// does this for you via a [Ticker]) and draw from [snapshot].
class PipController extends ChangeNotifier {
  bool freezeTask = false;
  bool transparentEyes;

  PipController({
    String state = 'idle',
    this.eyeState,
    String shape = 'cloud',
    dynamic palette,
    this.flat = true,
    this.follow = true,
    this.wander = true,
    this.blink = true,
    this.transparentEyes = true,
    this.motion = PipMotion.auto,
  }) : name = pipStates.containsKey(state) ? state : 'idle',
       shapeName = pipShapes.containsKey(shape) ? shape : 'cloud' {
    final effectivePalette = palette ?? PipTheme.active.value;
    final st = pipStates[name]!;
    final isCloud = pipShapes[shapeName]!.style == 'cloud';
    curB = List<double>.from(st.b);
    final eyes = pipStates[eyeState] ?? st;
    curE = List<double>.from(isCloud ? eyes.ec : eyes.e);
    curF = List<double>.from(st.f);
    shapeCur = List<double>.from(pipShapes[shapeName]!.profile);
    shapeTgt = List<double>.from(shapeCur);
    cloudCur = isCloud ? 1.0 : 0.0;
    flatCur = flat ? 1.0 : 0.0;
    paletteName = effectivePalette is String ? effectivePalette : (effectivePalette is PipTheme ? effectivePalette.name : null);
    final pal = _resolvePalette(effectivePalette);
    palTgt = _colorToRgb(pal.body);
    eyeTgt = _colorToRgb(pal.eye);
    palCur = List<double>.from(palTgt);
    eyeCur = List<double>.from(eyeTgt);
    nextBlink = _rand(_rng, 1.5, 3.5);
    nextGaze = _rand(_rng, 1, 2.5);
    PipTheme.active.addListener(_onPipThemeChanged);
    tick(0); // paint a first frame synchronously, like pip.js's `frame(0)`
  }

  void _onPipThemeChanged() {
    setPalette(PipTheme.active.value);
  }

  // --- options ------------------------------------------------------------
  String? paletteName;
  bool flat;
  bool follow;
  bool wander;
  bool blink;
  PipMotion motion;

  /// Set by the hosting widget from `MediaQuery.disableAnimations` each
  /// build; used when [motion] is [PipMotion.auto].
  bool systemReducedMotion = false;
  bool calm() =>
      motion == PipMotion.reduced ||
      (motion == PipMotion.auto && systemReducedMotion);

  // --- mood / shape / palette state ---------------------------------------
  String name;
  /// Override just the eyes, keeping the current body and motion.
  String? eyeState;
  String shapeName;
  late List<double> curB; // 17
  late List<double> curE; // 12
  late List<double> curF; // 10
  late List<double> shapeCur; // 72
  late List<double> shapeTgt; // 72
  late double cloudCur;
  late double flatCur;
  late List<double> palTgt; // rgb
  late List<double> eyeTgt; // rgb
  late List<double> palCur; // rgb
  late List<double> eyeCur; // rgb

  // --- task transformation --------------------------------------------------
  bool taskActive = false;
  String? formName;
  double formT = 0;
  Color codeBase = kCodeAmber;
  double badgeSpin = 0;
  double badgeSpinRate = 0;
  double w = 0; // 0 = Pip, 1 = fully a loader
  bool _snapForm = false;
  double? progTgt;
  double progCur = 0;
  final _Form _targetForm = _Form();
  final _Form _curForm = _Form();

  // --- clock / springs / idle life -----------------------------------------
  double t = 0;
  double pop = 0;
  double popV = 0;
  double hopPhase = 0;
  double breathePhase = 0;
  double blinkAt = -1;
  double nextBlink = 2.5;
  double nextGaze = 1.5;
  double gazeTx = 0, gazeTy = 0;
  double gazeX = 0, gazeY = 0;
  double pointerX = 0, pointerY = 0, pointerAt = -99;
  final math.Random _rng = math.Random();

  // --- output: the last computed frame -------------------------------------
  PipFrameSnapshot snapshot = PipFrameSnapshot();

  // --- pointer input (fed by the Pip widget) --------------------------------
  void updatePointer(Offset normalized) {
    if (!follow) return;
    pointerX = _clampD(normalized.dx, -1, 1);
    pointerY = _clampD(normalized.dy, -1, 1);
    pointerAt = t;
  }

  void clearPointer() => pointerAt = -99;

  // --- the simulation step, once per frame ----------------------------------
  void tick(double dt) {
    t += dt;
    final still = calm();
    final amp = still ? 0.0 : 1.0;

    final kb = 1 - math.exp(-dt * 9);
    final ke = 1 - math.exp(-dt * 14);
    final kf = 1 - math.exp(-dt * 6);
    final ks = 1 - math.exp(-dt * 7);
    final kc = 1 - math.exp(-dt * 8);
    final st = pipStates[name]!;
    final isCloud = pipShapes[shapeName]!.style == 'cloud';
    final eyes = pipStates[eyeState] ?? st;
    final tgtE = isCloud ? eyes.ec : eyes.e;
    for (int i = 0; i < curB.length; i++) {
      curB[i] += (st.b[i] - curB[i]) * kb;
    }
    for (int i = 0; i < curE.length; i++) {
      curE[i] += (tgtE[i] - curE[i]) * ke;
    }
    for (int i = 0; i < curF.length; i++) {
      curF[i] += (st.f[i] - curF[i]) * kf;
    }
    for (int i = 0; i < kN; i++) {
      shapeCur[i] += (shapeTgt[i] - shapeCur[i]) * ks;
    }
    cloudCur += ((isCloud ? 1 : 0) - cloudCur) * ks;
    flatCur += ((flat ? 1 : 0) - flatCur) * kc;
    for (int i = 0; i < 3; i++) {
      palCur[i] += (palTgt[i] - palCur[i]) * kc;
      eyeCur[i] += (eyeTgt[i] - eyeCur[i]) * kc;
    }

    // squash spring (fires on a state or task change)
    popV += (-170 * pop - 12 * popV) * dt;
    pop += popV * dt;

    // task: how far along the transformation is, and where its parts want to be
    w +=
        ((taskActive ? 1 : 0) - w) *
        (1 - math.exp(-dt * (taskActive ? 6.5 : 7.5)));
    if (!taskActive && w < 0.003) {
      w = 0;
      formName = null;
    }
    final we = w * w * (3 - 2 * w); // smoothstep
    if (formName != null) {
      if (!freezeTask) formT += dt;
      _formTargets(
        formName!,
        formT,
        progTgt == null ? null : progCur,
        _targetForm,
        gazeX,
        gazeY,
      );
      progCur += ((progTgt ?? 0) - progCur) * (1 - math.exp(-dt * 8));
      _easeForm(
        _curForm,
        _targetForm,
        _snapForm ? 1.0 : 1 - math.exp(-dt * 22),
      );
      _snapForm = false;
    }

    // Follow the pointer briefly, then resume wandering.
    final fx = curF;
    double gtx = 0, gty = 0;
    if (follow && t - pointerAt < 4) {
      gtx = pointerX;
      gty = pointerY;
    } else if (wander && !still) {
      if (t > nextGaze) {
        if (_rng.nextDouble() < 0.35) {
          gazeTx = 0;
          gazeTy = 0;
        } else {
          gazeTx = _rand(_rng, -0.7, 0.7);
          gazeTy = _rand(_rng, -0.45, 0.35);
        }
        nextGaze = t + _rand(_rng, 1.2, 3.4);
      }
      gtx = gazeTx;
      gty = gazeTy;
    }
    final kg = 1 - math.exp(-dt * 7);
    gazeX += (gtx - gazeX) * kg;
    gazeY += (gty - gazeY) * kg;
    final gx = _clampD(fx[8] + gazeX * fx[7], -1, 1);
    final gy = _clampD(fx[9] + gazeY * fx[7], -1, 1);

    // blink
    if (blink && !still && blinkAt < 0 && t > nextBlink) {
      blinkAt = t;
      nextBlink = t + (_rng.nextDouble() < 0.18 ? 0.28 : _rand(_rng, 2, 5.5));
    }
    double blinkV = 0;
    if (blinkAt >= 0) {
      final p = (t - blinkAt) / 0.16;
      if (p >= 1) {
        blinkAt = -1;
      } else {
        blinkV = math.sin(p * math.pi);
      }
    }

    // motion phases
    hopPhase += fx[1] * math.pi * dt;
    breathePhase += fx[3] * kTau * dt;

    // --- body ---------------------------------------------------------------
    final b = curB;
    double sx = b[0];
    double sy = b[1];
    final dx = b[2] + gx * 2.5;
    double dy = b[3] + gy * 1.5;
    final rot = b[4];

    final groundSy = sy;
    sy *= 1 + 0.3 * pop;
    sx *= 1 - 0.18 * pop;

    final br = math.sin(breathePhase) * fx[2] * amp;
    sy *= 1 + br * 0.006;
    sx *= 1 - br * 0.004;

    final hopAmp = fx[0] * amp;
    final hp = math.sin(hopPhase).abs();
    final land = math.cos(hopPhase).abs();
    dy -= hopAmp * hp;
    sy *= 1 - 0.0045 * hopAmp * land + 0.002 * hopAmp * hp;
    sx *= 1 + 0.003 * hopAmp * land;

    final tk =
        (math.sin(t * 11) * 0.5 +
            math.sin(t * 17.3 + 1) * 0.3 +
            math.sin(t * 6.1) * 0.4) *
        fx[5] *
        amp;
    sy *= 1 + 0.03 * tk;
    sx *= 1 - 0.02 * tk;

    // harmonics = state (+ a slow wobble for "thinking")
    final hh = List<double>.generate(kHN * 2, (i) => b[5 + i]);
    final wob = fx[4] * amp;
    if (wob != 0) {
      hh[4] += wob * math.cos(t * 1.1);
      hh[5] += wob * math.sin(t * 1.1);
      hh[2] += wob * 0.7 * math.cos(-t * 0.8);
      hh[3] += wob * 0.7 * math.sin(-t * 0.8);
    }

    // the cloud's five puffs slowly breathe in and out of phase
    final shimmer = cloudCur * amp * 0.011;
    final pts = List<Offset>.filled(kN, Offset.zero);
    for (int i = 0; i < kN; i++) {
      double r = 1 + shapeCur[i];
      for (int k = 1; k <= kHN; k++) {
        r +=
            hh[(k - 1) * 2] * _cosTable[k][i] +
            hh[(k - 1) * 2 + 1] * _sinTable[k][i];
      }
      if (shimmer != 0) r += shimmer * math.sin(5 * i * kTau / kN + t * 0.9);
      double px = kBodyR * r * _cosTable[1][i] * sx;
      double py = kBodyR * r * _sinTable[1][i] * sy;
      if (we > 0) {
        final cb = _curForm.body;
        final ux = _cosTable[1][i], uy = _sinTable[1][i];
        double? tx, ty;
        if (cb.kind < 0.999) {
          final rb = boxRadius(ux, uy, cb.ax, cb.ay, cb.cr, cb.rot);
          tx = cb.cx + rb * ux;
          ty = cb.cy + rb * uy;
        }
        if (cb.kind > 0.001) {
          final rs = cb.s * kBodyR * (1 + shapeCur[i]);
          final sxp = cb.cx + rs * ux;
          final syp = cb.cy + rs * uy;
          tx = tx == null ? sxp : _lerp(tx, sxp, cb.kind);
          ty = ty == null ? syp : _lerp(ty, syp, cb.kind);
        }
        px = _lerp(px, tx ?? px, we);
        py = _lerp(py, ty ?? py, we);
      }
      pts[i] = Offset(px, py);
    }

    final out = PipFrameSnapshot();
    out.bodyPoints = pts;
    out.gTranslate = Offset(dx * (1 - we), dy * (1 - we));
    out.gRotate = rot * (1 - we) * math.pi / 180;
    out.bodyOpacity = _lerp(1.0, _curForm.body.a, we);
    out.bodyFillOpacity = 1 - _curForm.body.ring * we;
    out.shineOpacity = (1 - flatCur) * (1 - we);

    // --- eyes -----------------------------------------------------------------
    final blinkFactor = blinkV * fx[6];
    final e = curE;
    final eyesOut = <PipEyeDraw>[];
    for (int n = 0; n < 2; n++) {
      final o6 = n * 6;
      final ce = _curForm.eye[n];
      final ex = _lerp(e[o6] * sx + gx * 11, ce.x, we);
      final ey = _lerp(e[o6 + 1] * sy + gy * 8 + tk, ce.y, we);
      final len = _lerp(math.max(0.01, e[o6 + 2]), math.max(0.01, ce.len), we);
      final ang = _lerp(e[o6 + 4], ce.ang, we);
      final bend = _lerp(e[o6 + 5], ce.bend, we);
      final sw = _lerp(e[o6 + 3], ce.w, we);
      final scy = _lerp(1 - 0.85 * blinkFactor, 1.0, we);
      final mixK = _clampD(_lerp(1.0, ce.on, we), 0, 1);
      final col = _rgbToColor(_lerpRgb(palCur, eyeCur, mixK));
      final op = _clampD(_lerp(1.0, ce.a, we), 0, 1);
      eyesOut.add(
        PipEyeDraw(ex, ey, len, ang, bend, math.max(0.0, sw), scy, col, op),
      );
    }
    out.eyes = eyesOut;

    // --- badge bookkeeping ------------------------------------------------------
    final lens = _curForm.lens;
    final isFetch = formName == 'fetching' || formName == 'fetching_failure';
    final isPasskey =
        formName == 'passkey_adding' ||
        formName == 'passkey_added' ||
        formName == 'passkey_failed';
    final isLoader3 = formName == 'loading3';
    final isCode =
        formName == 'code_sending' ||
        formName == 'code_verifying' ||
        formName == 'code_done' ||
        formName == 'code_failed';
    if (formName == 'code_sending') {
      codeBase = kCodeTeal;
    } else if (formName == 'code_verifying') {
      codeBase = kCodeAmber;
    }
    final isAuth =
        formName == 'authenticating' ||
        formName == 'authenticated' ||
        formName == 'authentication_failed';
    final isBadge =
        isFetch ||
        isPasskey ||
        isLoader3 ||
        isCode ||
        isAuth ||
        formName == 'sending' ||
        formName == 'sending_failure';
    final badgeFailed =
        formName == 'sending_failure' ||
        formName == 'fetching_failure' ||
        formName == 'passkey_failed' ||
        formName == 'code_failed' ||
        formName == 'authentication_failed';
    final Color? badgeEnd = badgeFailed
        ? kFailRed
        : (formName == 'passkey_added' ||
                  formName == 'code_done' ||
                  formName == 'authenticated' ||
                  isLoader3
              ? kSendGreen
              : null);
    final Color? badgeBase = isBadge
        ? (isLoader3
              ? kLoaderGraphite
              : (isCode
                    ? codeBase
                    : (isPasskey
                          ? kPasskeyIndigo
                          : (isAuth
                                ? kAuthPurple
                                : (isFetch ? kFetchBlue : kSendGreen)))))
        : null;
    final badgeDone = _clampD(lens.done, 0, 1);
    final Color? badgeColor = (badgeBase != null && badgeEnd != null)
        ? _lerpColor(
            badgeBase,
            badgeEnd,
            _smoothstep(_clampD((badgeDone - 0.15) / 0.45, 0, 1)),
          )
        : badgeBase;
    final spinTarget =
        (formName == 'passkey_adding' ||
            formName == 'code_sending' ||
            formName == 'code_verifying' ||
            formName == 'authenticating')
        ? 320.0
        : 0.0;
    badgeSpinRate += (spinTarget - badgeSpinRate) * (1 - math.exp(-dt * 7));
    badgeSpin = (badgeSpin + badgeSpinRate * dt) % 360;

    // --- notification bell ------------------------------------------------------
    if (formName == 'notification') {
      final bp = _bellPose(formT % _kBell.cycle);
      final bAlpha = bp.a * we;
      out.bellVisible = true;
      out.bellFront = bp.front;
      out.bellTranslate = Offset(_kBell.x, bp.y);
      out.bellScale = bp.s;
      out.bellFillOpacity = bAlpha * bp.colorT;
      out.bellStrokeOpacity = bAlpha;
      out.bellStrokeColor = bp.colorT > 0.5 ? kBellRed : kBellBlack;
      final redRgb = _colorToRgb(kBellRed);
      final redGap = _hypot3(palCur, redRgb);
      out.bellHaloColor = _rgbToColor(eyeCur);
      out.bellHaloOpacity =
          bAlpha *
          bp.colorT *
          (1 - _smoothstep(_clampD((redGap - 60) / 90, 0, 1)));
    }

    // --- extra strokes (arrow shafts, handles, key teeth, lock strokes...) -----
    final marksOut = <PipMarkDraw>[];
    for (int i = 0; i < kMarks; i++) {
      final m = _curForm.mark[i];
      final col = _rgbToColor(_lerpRgb(palCur, eyeCur, _clampD(m.on, 0, 1)));
      final op = _clampD(m.a, 0, 1) * we;
      marksOut.add(PipMarkDraw(m, col, op));
    }
    if (formName == 'searching') {
      marksOut[0] = PipMarkDraw(
        _curForm.mark[0],
        kLoaderGraphite,
        marksOut[0].opacity,
      ); // the handle
      marksOut[1] = PipMarkDraw(
        _curForm.mark[1],
        marksOut[1].color,
        0,
      ); // drop the little shine line
    } else if (isBadge) {
      final strokeCol = badgeDone > 0.9
          ? Colors.white
          : _lerpColor(badgeBase!, Colors.white, badgeDone / 0.9);
      final idx = (isPasskey || isCode || isAuth)
          ? [0, 1, 2, 3]
          : (isFetch || isLoader3)
          ? [0, 1, 2]
          : [3, 4, 5];
      for (final i in idx) {
        marksOut[i] = PipMarkDraw(
          _curForm.mark[i],
          strokeCol,
          marksOut[i].opacity,
        );
      }
    }
    out.marks = marksOut;

    // --- the magnifier's lens / the badges' progress ring -----------------------
    final lensR = math.max(0.0, lens.r);
    out.lensCenter = Offset(lens.x, lens.y);
    out.lensR = lensR;
    if (badgeColor != null) {
      out.lensFillColor = badgeEnd ?? badgeColor;
      out.lensFillOpacity = badgeDone * we;
    } else {
      out.lensFillOpacity = 0;
    }
    if (isBadge) {
      out.lensHaloWidth = math.max(0.0, lens.w);
      out.lensHaloOpacity = 0.28 * we;
      out.lensHaloColor = badgeColor!;
      out.lensRingWidth = math.max(0.0, lens.w);
      out.lensRingOpacity = isLoader3
          ? 0.0
          : _clampD(lens.a, 0, 1) * we; // loading3 draws its own segments
      out.lensRingColor = badgeColor;
      out.lensRingDashed = true;
      out.lensRingProgress = _clampD(lens.progress, 0, 1);
      out.lensRingRotationDeg =
          -90 + ((isPasskey || isCode || isAuth) ? badgeSpin : 0.0);
    } else {
      out.lensHaloWidth = math.max(0.0, lens.w + 5);
      out.lensHaloOpacity = 0;
      out.lensRingWidth = math.max(0.0, lens.w);
      out.lensRingOpacity = _clampD(lens.a, 0, 1) * we;
      out.lensRingColor = kLoaderGraphite;
      out.lensRingDashed = false;
      out.lensRingProgress = 1;
      out.lensRingRotationDeg = 0;
    }

    // --- loading3: ten separate round-capped segments ---------------------------
    final loader3Fill = List<double>.filled(kLoader3Segs, 0);
    for (int i = 0; i < kLoader3Segs; i++) {
      loader3Fill[i] = isLoader3
          ? _clampD(lens.progress * kLoader3Segs - i, 0, 1)
          : 0.0;
    }
    out.loader3Fill = loader3Fill;
    out.loader3Done = _clampD(lens.done, 0, 1);
    out.loader3Color = badgeColor ?? kLoaderGraphite;
    out.loader3Opacity = _clampD(lens.a, 0, 1) * we;

    // --- cut the badge out of the body itself ------------------------------------
    out.cutoutCenter = Offset(lens.x, lens.y);
    out.cutoutR = isBadge
        ? we * (lensR + (math.max(0.0, lens.w) + 5) / 2 + 2)
        : 0.0;

    // --- shadow (stays on the ground while the body hops) -------------------------
    final bottom = radiusAt(math.pi / 2, hh) + shapeCur[kN ~/ 4];
    final ground = b[3] + kBodyR * bottom * groundSy + 6;
    final hgt = hopAmp * hp;
    out.shadowCenter = Offset(dx * 0.6, ground);
    out.shadowRx = 60 * b[0] * (1 - hgt / 70);
    out.shadowRy = 7 * (1 - hgt / 90);
    out.shadowOpacity = 0.2 * (1 - hgt / 40) * (1 - flatCur) * (1 - we);

    // --- colour --------------------------------------------------------------------
    final bodyColor = _rgbToColor(palCur);
    out.bodyColor = bodyColor;
    out.shadowColor = bodyColor;

    // --- the loading2 halo ring (ten segments, drawn in absolute space) -----------
    out.loader2On = formName == 'loading2' ? w : 0.0;
    out.loader2Indeterminate = formName == 'loading2' && progTgt == null;
    out.loader2Progress = (formName == 'loading2' && !out.loader2Indeterminate)
        ? progCur
        : 0.0;
    out.loader2ChaseHead = _frac(formT / 1.3) * 10;
    out.loader2Color = bodyColor;
    out.loader2FormT = formT;

    snapshot = out;
    notifyListeners();
  }

  // --- public API -------------------------------------------------------------

  /// Morph to a mood. Names: see [kStateNames].
  PipController setState(String next) {
    if (!pipStates.containsKey(next) || next == name) return this;
    name = next;
    if (!calm()) popV -= 3.2;
    return this;
  }

  /// A name from [PipTheme.presets], or a custom [PipPalette].
  PipController setPalette(dynamic palette) {
    paletteName = palette is String ? palette : null;
    final pal = _resolvePalette(palette);
    palTgt = _colorToRgb(pal.body);
    eyeTgt = _colorToRgb(pal.eye);
    palCur = List<double>.from(palTgt);
    eyeCur = List<double>.from(eyeTgt);
    return this;
  }

  /// Turn into a loader/pictogram. See [kTaskNames]. `setTask(null)` turns
  /// back into Pip.
  PipController setTask(String? task, {double? progress}) {
    if (task == null) {
      if (taskActive) {
        taskActive = false;
        if (!calm()) popV -= 2;
      }
      return this;
    }
    if (!kTaskNames.contains(task)) return this;
    if (progress != null) setProgress(progress);
    if (taskActive && formName == task) return this;
    if (progress == null) {
      progTgt = null;
      progCur = 0;
    }
    _snapForm =
        !taskActive && w < 0.05; // starting fresh: no glide from an old form
    if (!taskActive && !calm()) popV -= 2;
    taskActive = true;
    formName = task;
    formT = 0;
    return this;
  }

  /// 0..1 progress through a task, or null when the amount is unknown.
  PipController setProgress(double? p) {
    progTgt = p == null ? null : _clampD(p, 0, 1);
    return this;
  }

  @override
  void dispose() {
    PipTheme.active.removeListener(_onPipThemeChanged);
    super.dispose();
  }
}

