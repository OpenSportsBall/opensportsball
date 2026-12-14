// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:osb_core/osb_core.dart';
import 'package:test/test.dart';

// A camera 3 m up, [back] m behind the middle of the near touchline of a 100 x 60 m pitch, turned
// 4 degrees and tipped 2: where it sees a point on the ground, and back again.
const _h = 3.0, _turn = 4 * math.pi / 180, _tip = 2 * math.pi / 180;

Deg _see(double x, double z, double back) {
  final v = [x, _h, z + back];
  final a = [v[0] * math.cos(_turn) - v[2] * math.sin(_turn), v[1], v[0] * math.sin(_turn) + v[2] * math.cos(_turn)];
  final b = [a[0], a[1] * math.cos(_tip) - a[2] * math.sin(_tip), a[1] * math.sin(_tip) + a[2] * math.cos(_tip)];
  final n = math.sqrt(b[0] * b[0] + b[1] * b[1] + b[2] * b[2]);
  return (yaw: math.atan2(b[0], b[2]) * 180 / math.pi, pitch: math.asin(b[1] / n) * 180 / math.pi);
}

(double, double) _ground(Deg d, double back) {
  final y = d.yaw * math.pi / 180, t = d.pitch * math.pi / 180;
  final b = [math.sin(y) * math.cos(t), math.sin(t), math.cos(y) * math.cos(t)];
  final a = [b[0], b[1] * math.cos(_tip) + b[2] * math.sin(_tip), -b[1] * math.sin(_tip) + b[2] * math.cos(_tip)];
  final v = [a[0] * math.cos(_turn) + a[2] * math.sin(_turn), a[1], -a[0] * math.sin(_turn) + a[2] * math.cos(_turn)];
  final k = _h / v[1];
  return (v[0] * k, v[2] * k - back);
}

Map<String, Deg> _marked(double back) => {
      'left corner flag': _see(-50, 0, back),
      'right corner flag': _see(50, 0, back),
      'far left corner flag': _see(-50, 60, back),
      'far right corner flag': _see(50, 60, back),
      'halfway line near the camera': _see(0, 4, back),
    };

void main() {
  test('the outline runs along the goal lines, far touchline and halfway line the points were marked on', () {
    final lines = [
      for (final l in pitchOutline(_marked(3))) [for (final p in l) _ground(p, 3)]
    ];
    // The near flags are 173 degrees apart from 3 m behind the touchline: that side is left out.
    expect(lines, hasLength(4));
    for (final p in lines[0]) {
      expect(p.$1, closeTo(-50, 1e-6));
    }
    for (final p in lines[1]) {
      expect(p.$2, closeTo(60, 1e-6));
    }
    for (final p in lines[2]) {
      expect(p.$1, closeTo(50, 1e-6));
    }
    for (final p in lines[3]) {
      expect(p.$1, closeTo(0, 1e-6));
    }
    expect(lines[3].first.$2, closeTo(4, 1e-6));
    expect(lines[3].last.$2, closeTo(60, 1e-6));
  });

  test('the near touchline is drawn when its flags are not nearly opposite each other', () {
    final lines = [
      for (final l in pitchOutline(_marked(40))) [for (final p in l) _ground(p, 40)]
    ];
    expect(lines, hasLength(5));
    for (final p in lines[3]) {
      expect(p.$2, closeTo(0, 1e-6));
    }
  });

  test('a point that is left out takes its lines with it', () {
    final pts = _marked(3)..remove('far right corner flag');
    expect(pitchOutline(pts), hasLength(1));
  });
}
