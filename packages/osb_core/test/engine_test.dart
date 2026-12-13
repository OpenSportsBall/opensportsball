// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:osb_core/osb_core.dart';
import 'package:test/test.dart';

/// A questions file shaped like `engine.py prepare`'s.
Map<String, Object?> questions() => {
      'schemaVersion': 1,
      'recording': '.',
      'pending': ['pitch'],
      'pitch': {
        'round': 2,
        'status': 'pending',
        'background': 'pitch/background.png',
        'overlay': 'pitch/overlay.jpg',
        'panorama': {
          'image': 'background.png',
          'degPerPx': 0.03,
          'yawRange': [-100.0, 100.0],
          'pitchRange': [-2.0, 38.0]
        },
        'fit': {'lengthM': 110.25},
        'lines': [
          [
            [-83.9, 2.7],
            [-83.8, 2.75]
          ]
        ],
        'goals': [
          {
            'side': 'left',
            'valid': true,
            'deg': [
              [-58.8, 1.9],
              [-58.8, -0.3],
              [-53.1, -0.4],
              [-53.1, 1.7]
            ]
          }
        ],
        'points': {
          'left corner flag': {'yaw': -83.908, 'pitch': 2.702}
        },
        'approveAllowed': false,
        'problem': 'mark the pitch first',
      },
      'futureField': {'ignored': true},
    };

void main() {
  test('reads questions, and maps panorama degrees to pixels and back', () {
    final q = EngineQuestions.fromJson(questions());
    expect(q.pending, ['pitch']);
    final p = q.pitch!;
    expect(p.pending, isTrue);
    expect(p.approveAllowed, isFalse);
    expect(p.points['left corner flag']!.yaw, -83.908);
    expect(p.goals.single, hasLength(4));
    final px = p.panorama!.toPx((yaw: -100.0, pitch: 38.0));
    expect(px.x, closeTo(0, 1e-9));
    expect(px.y, closeTo(p.panorama!.height, 1e-9));
    final back = p.panorama!.toDeg(3000, 600);
    expect(back.yaw, closeTo(-10, 1e-9));
    expect(back.pitch, closeTo(16, 1e-9));
  });

  test('a game prepared when the kit groups were still checked is not left waiting for them', () {
    final q = EngineQuestions.fromJson({
      ...questions(),
      'pending': ['kits'],
      'kits': {'round': 1, 'status': 'pending', 'groups': []},
    });
    expect(q.pending, isEmpty);
  });

  test('the game format is read from the question and sent only when given', () {
    final q = PitchQuestion.fromJson({
      'round': 1,
      'status': 'pending',
      'background': 'pitch/background.png',
      'points': <String, Object?>{},
      'format': {
        'format': '9v9',
        'chosenBy': 'user',
        'options': ['11v11', '9v9', '7v7']
      },
    });
    expect(q.format, '9v9');
    expect(q.formats, ['11v11', '9v9', '7v7']);
    // An engine that doesn't ask: 11v11, and no choice to show.
    final old = PitchQuestion.fromJson(
        {'round': 1, 'status': 'pending', 'background': 'b.png', 'points': <String, Object?>{}});
    expect(old.format, '11v11');
    expect(old.formats, isEmpty);
    final a = EngineAnswers()..markPitch(1, {'x': const FromFitPoint()}, share: false, format: '7v7');
    expect((a.toJson()['pitch'] as Map)['format'], '7v7');
    final b = EngineAnswers()..markPitch(1, {'x': const FromFitPoint()}, share: false);
    expect((b.toJson()['pitch'] as Map).containsKey('format'), isFalse);
  });

  test('writes answers the engine schema accepts', () async {
    final dir = await Directory.systemTemp.createTemp('osb_ans');
    addTearDown(() => dir.delete(recursive: true));
    final a = EngineAnswers()
      ..markPitch(
          2,
          {
            'left corner flag': const MovedPoint((yaw: -83.12345, pitch: 2.5)),
            'centre spot': const SkippedPoint(),
            'x': const FromFitPoint()
          },
          share: true)
      ..answerCameras(1, mainLeft: false);
    await a.write(dir);
    final j = jsonDecode(await EngineAnswers.fileIn(dir).readAsString()) as Map;
    expect(j['pitch'], {
      'round': 2,
      'points': {
        'left corner flag': {'yaw': -83.123, 'pitch': 2.5},
        'centre spot': {'skipped': true},
        'x': {'fromFit': true},
      },
      'share': true,
    });
    expect(j['cameras'], {'round': 1, 'leftPhone': 'secondary'});
    // Read back and changed: the other answers stay.
    final again = await EngineAnswers.read(dir);
    again.approvePitch(3, share: true);
    expect(again.toJson()['cameras'], j['cameras']);
    expect(again.toJson()['pitch'], {'round': 3, 'approve': true, 'share': true});
  });

  test('runs the engine, reads its events, and stops it with SIGINT', () async {
    final dir = await Directory.systemTemp.createTemp('osb_eng');
    addTearDown(() => dir.delete(recursive: true));
    final fake = File('${dir.path}/fake-engine')..writeAsStringSync('''#!/bin/sh
trap 'echo "{\\"event\\":\\"stopped\\",\\"message\\":\\"stopped\\"}"; exit 130' INT
echo '{"event":"step","step":"sync","status":"started"}'
echo 'a stray print'
echo "args: \$*" >&2
echo '{"event":"progress","stage":"ball","fraction":0.25,"etaS":3600,"newField":1}'
[ "\$1" = run ] && { while true; do sleep 0.1; done; }
echo '{"event":"needs_answers","pending":["pitch"],"questions":"engine/questions.json"}'
exit 3
''');
    await Process.run('chmod', ['+x', fake.path]);
    final cmd = EngineCommand.packaged(fake.path);

    final prep = await EngineRun.start(cmd, ['prepare', 'job.json']);
    final events = await prep.events.toList();
    expect(events.map((e) => e.event), ['step', 'progress', 'needs_answers']);
    expect(events[1].fraction, 0.25);
    expect(events[1].etaS, 3600);
    expect(events[2].pending, ['pitch']);
    expect(await prep.exitCode, EngineExit.needsAnswers);
    expect(prep.stderrTail, ['args: prepare job.json']);

    final run = await EngineRun.start(cmd, ['run', 'job.json']);
    final got = <String>[];
    final done = run.events.listen((e) => got.add(e.event)).asFuture<void>();
    while (!got.contains('progress')) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    run.stop();
    expect(await run.exitCode, EngineExit.stopped);
    await done;
    expect(got.last, 'stopped');
  });

  test('a job names the recording folder and the output height', () {
    expect(engineJob('/x/rec', height: 1440, maxChunks: 1), {
      'schemaVersion': 1,
      'recording': '/x/rec',
      'output': {'height': 1440},
      'options': {'maxChunks': 1},
    });
  });

  test('a job asks for the YouTube copy only beside a 1080p video', () {
    expect(engineJob('/x/rec', youtubeCopy: true)['output'], {'height': 1080, 'youtubeCopy': true});
    expect(engineJob('/x/rec', height: 1440, youtubeCopy: true)['output'], {'height': 1440});
    expect(engineJob('/x/rec', height: 1440, panorama: true)['output'], {'height': 1440, 'panorama': true});
  });
}
