part of '../pip.dart';

// ===========================================================================
// Core constants
// ===========================================================================

const double kTau = math.pi * 2;
const double kBodyR = 100.0; // body radius in local units
const int kN = 72; // points on the outline
const int kHN = 6; // harmonics
const int kMarks = 6; // extra strokes a task can use
const int kSpacing = 48; // between the two resting "loading dot" eyes
const int kLoader3Segs = 10;

enum PipMotion {
  auto,
  reduced,
  full,
}

const Color kFetchBlue = Color(0xFF3B82F6);
const Color kSendGreen = Color(0xFF22C55E);
const Color kFailRed = Color(0xFFEF4444);
const Color kPasskeyIndigo = Color(0xFF6366F1);
const Color kLoaderGraphite = Color(0xFF3A3A3A);
const Color kCodeTeal = Color(0xFF14B8A6);
const Color kCodeAmber = Color(0xFFF59E0B);
const Color kAuthPurple = Color(0xFFA855F7);
const Color kBellRed = Color(0xFFFF1736); // Vibrant ruby red
const Color kBellBlack = Color(0xFF000000);

const double kCodeDotR = 2.6;
const double kCodeDotDx = 7.6;

// where the arrow's two strokes end up once the badge finishes, as
// [x1, y1, x2, y2] offsets from the badge centre.
const List<List<double>> kTickEnd = [
  [-9, 1, -3, 9],
  [-3, 9, 9, -6],
]; // success: a tick
const List<List<double>> kCrossEnd = [
  [-7, -7, 7, 7],
  [7, -7, -7, 7],
]; // failure: a cross

// the passkey's key, pointing right around the origin.
const List<double> kKeyShaft = [-4, 0, 9, 0, 3.4];
const List<double> kKeyTooth = [5, 0, 5, 4.6, 3];
const List<double> kKeyTooth2 = [9, 0, 9, 3.4, 3];
const List<double> kKeyHead = [-6.5, 0, 4];
const double kKeyS = 1.3;
final double kKeyAngle = (-38 * math.pi) / 180;

List<double> _keyPt(double x, double y, double a, double cx, double cy) {
  final c = math.cos(a), s = math.sin(a);
  return [cx + (x * c - y * s) * kKeyS, cy + (x * s + y * c) * kKeyS];
}

// the padlock: a bent stroke for the shackle [x1,y1,x2,y2,width,arch] and a
// short thick stroke for the body [x1,y1,x2,y2,width].
const List<double> kLockShackle = [-5.5, 0, 5.5, 0, 4.4, 16];
const List<double> kLockBody = [-3.5, 6, 3.5, 6, 14];
const double kLockDy = 0.6;
const double kLockLift = 4.5;
const double kLockOpenDeg = -75;
final double kTickLongLen = math.sqrt(12 * 12 + (-15) * (-15));
final double kTickLongAngle = math.atan2(-15, 12);

class _BellCfg {
  final double cycle = 3.4;
  final double x = 58;
  final double hideY = -30;
  final double apexY = -118;
  final double restY = -72;
  final double s0 = 1.5;
  final double s1 = 1.9;
  final double redDelay = 0.22;
  const _BellCfg();
}

const _BellCfg _kBell = _BellCfg();
