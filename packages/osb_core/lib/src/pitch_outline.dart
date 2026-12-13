// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0

/// The pitch's outline as the five marked points alone give it, in panorama
/// degrees, so the pitch check can draw it while a point is moved.
///
/// A straight line on the ground is, seen from the camera, a great circle:
/// two marked points give the whole line with no fit. The halfway line is
/// the one through its marked point that meets the two goal lines where they
/// meet each other (parallel lines on the ground share a vanishing point).
///
/// The same sums as web/src/lib/pitchOutline.ts.
library;

import 'dart:math' as math;

import 'engine.dart';

typedef _V = (double, double, double);

const _rad = math.pi / 180;

_V _dir(Deg p) {
  final y = p.yaw * _rad, t = p.pitch * _rad;
  return (math.sin(y) * math.cos(t), math.sin(t), math.cos(y) * math.cos(t));
}

Deg _deg(_V v) => (yaw: math.atan2(v.$1, v.$3) / _rad, pitch: math.asin(v.$2.clamp(-1.0, 1.0)) / _rad);
_V _cross(_V a, _V b) => (a.$2 * b.$3 - a.$3 * b.$2, a.$3 * b.$1 - a.$1 * b.$3, a.$1 * b.$2 - a.$2 * b.$1);
double _norm(_V a) => math.sqrt(a.$1 * a.$1 + a.$2 * a.$2 + a.$3 * a.$3);
double _angle(_V a, _V b) => math.acos((a.$1 * b.$1 + a.$2 * b.$2 + a.$3 * b.$3).clamp(-1.0, 1.0));

/// Two corner flags this far apart as the camera sees them (degrees) don't
/// give their line: they are nearly opposite each other, and a pixel at
/// either swings the line between them by degrees in front of the camera.
/// The near touchline's flags usually are.
const pitchOutlineTooFarApart = 150.0;

List<Deg> _arc(_V a, _V b, int steps) {
  final w = _angle(a, b);
  if (w < 1e-9) return [_deg(a), _deg(b)];
  return [
    for (var i = 0; i <= steps; i++)
      () {
        final f = i / steps;
        final ka = math.sin((1 - f) * w) / math.sin(w), kb = math.sin(f * w) / math.sin(w);
        return _deg((ka * a.$1 + kb * b.$1, ka * a.$2 + kb * b.$2, ka * a.$3 + kb * b.$3));
      }(),
  ];
}

/// The lines the marked points give: each side whose two corners are marked
/// (and not too far apart to say), and the halfway line once all five are.
/// Points left out of [points] (can't be seen) leave their lines out.
List<List<Deg>> pitchOutline(Map<String, Deg> points, {int steps = 64}) {
  final nl = points['left corner flag'], nr = points['right corner flag'];
  final fl = points['far left corner flag'], fr = points['far right corner flag'];
  final h = points['halfway line near the camera'];
  final out = <List<Deg>>[];
  for (final (a, b) in [(nl, fl), (fl, fr), (fr, nr), (nl, nr)]) {
    if (a == null || b == null) continue;
    final va = _dir(a), vb = _dir(b);
    if (_angle(va, vb) / _rad < pitchOutlineTooFarApart) out.add(_arc(va, vb, steps));
  }
  if (nl != null && nr != null && fl != null && fr != null && h != null) {
    final hv = _dir(h);
    final vanish = _cross(_cross(_dir(nl), _dir(fl)), _cross(_dir(nr), _dir(fr)));
    final far = _cross(_cross(hv, vanish), _cross(_dir(fl), _dir(fr)));
    final n = _norm(far);
    if (n > 1e-9) {
      // Of the two opposite directions the lines meet in, the one on the ground.
      final s = (far.$2 < 0 ? -1 : 1) / n;
      out.add(_arc(hv, (far.$1 * s, far.$2 * s, far.$3 * s), steps));
    }
  }
  return out;
}
