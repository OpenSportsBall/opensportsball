// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0

import 'package:osb_desktop/src/ui/settings_dialog.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:osb_core/osb_core.dart';
import 'package:osb_desktop/src/game_controller.dart';
import 'package:osb_desktop/src/regenerate.dart';
import 'package:osb_desktop/src/services.dart';
import 'package:osb_desktop/src/ui/ball_views.dart';
import 'package:osb_desktop/src/ui/game_pane.dart';
import 'package:osb_desktop/src/ui/regenerate_dialog.dart';
import 'package:osb_desktop/src/ui/share_views.dart';

GameController _controller(Directory dir) => GameController(
  summary: GameSummary(gameId: '11111111-2222-3333-4444-555555555555', createdAt: DateTime(2026, 10, 15)),
  session: Session(
    config: const SiteConfig(
      siteUrl: 'https://x.test',
      apiUrl: 'https://api.x.test',
      cognitoDomain: 'https://l.x.test',
    ),
    clientId: 'c',
    client: MockClient((_) async => http.Response('{}', 404)),
    store: MemoryTokenStore(),
    tokens: Tokens(accessToken: 'a', expiresAt: DateTime(2100)),
  ),
  settings: Settings.inMemory(File('${dir.path}/settings.json')),
  onSignedOut: () {},
);

void main() {
  test('the steps of a round of pitch points are named as the step', () {
    expect(stepName('cameras-joint'), 'Fitting the lenses with the pitch');
    expect(stepName('cameras-joint-2'), 'Fitting the lenses with the pitch');
    expect(stepName('pitch-refit-1'), 'Fitting the pitch to your points');
    expect(stepName('goals-3'), 'Finding the goals');
    expect(stepName('something_new'), 'something new');
    expect(stepName(null), 'Working');
  });

  test('before the engine can estimate, the app does, from the chunk count; then the engine\'s', () {
    final dir = Directory.systemTemp.createTempSync('osb_eta');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ctl = _controller(dir)
      ..phase = Phase.running
      ..chunks = 10
      ..runElapsedS = 30 * 60;
    expect(ctl.etaIsEstimate, isTrue);
    expect(ctl.shownEtaS, 10 * usualChunkSeconds - 30 * 60);
    expect(ctl.shownFraction, closeTo(1800 / (10 * usualChunkSeconds), 1e-9));
    expect(runDetail(ctl), startsWith('30 min so far · about 8 h '));
    expect(runDetail(ctl), endsWith('an estimate until the first 10 minutes of video are done'));
    expect(runDetail(ctl), isNot(contains('0%')));

    // A slow Mac: the bar stops short of the end, the estimate at a minute.
    ctl.runElapsedS = 20 * 3600;
    expect(ctl.shownFraction, 0.95);
    expect(ctl.shownEtaS, 60);

    // Once the engine has one chunk done, its own figures.
    ctl
      ..fraction = 0.1
      ..etaS = 3.4 * 3600
      ..runElapsedS = 52 * 60;
    expect(ctl.etaIsEstimate, isFalse);
    expect(ctl.shownFraction, 0.1);
    expect(runDetail(ctl), '10% · 52 min so far · about 3 h 24 min left');
  });

  testWidgets('Settings: the panorama switch is saved', (tester) async {
    final dir = Directory.systemTemp.createTempSync('osb-settings');
    addTearDown(() => dir.deleteSync(recursive: true));
    final settings = Settings.inMemory(File('${dir.path}/settings.json'), {'workFolder': dir.path});
    expect(settings.panorama, isFalse);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsDialog(settings: settings)),
      ),
    );
    expect(find.text('Also make a panorama video of the whole field'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('panorama')));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    expect(settings.panorama, isTrue);
  });

  testWidgets('Regenerate video: each stage switched on or off, with what follows from it', (tester) async {
    Set<RegenPart>? picked;
    Future<void> open({required bool hasVideo, required bool youtubeCopy}) async {
      picked = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => picked = await showDialog<Set<RegenPart>>(
                  context: context,
                  builder: (_) => RegenerateDialog(hasVideo: hasVideo, youtubeCopy: youtubeCopy),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    CheckboxListTile tile(RegenPart p) => tester.widget(find.byKey(ValueKey(p)));
    Future<void> toggle(RegenPart p) async {
      await tester.ensureVisible(find.byKey(ValueKey(p)));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey(p)));
      await tester.pump();
    }

    // As it opens: the video (and the copy made from it), from the ball and the players found before.
    await open(hasVideo: true, youtubeCopy: true);
    expect(tile(RegenPart.ball).value, isFalse);
    expect(tile(RegenPart.players).value, isFalse);
    expect(tile(RegenPart.video).value, isTrue);
    expect(tile(RegenPart.youtube).value, isTrue);
    expect(tile(RegenPart.youtube).onChanged, isNull); // follows the video
    expect(find.textContaining('is deleted before the new one is made'), findsOneWidget);

    // The ball again: the video can't be switched off.
    await toggle(RegenPart.ball);
    expect(tile(RegenPart.video).onChanged, isNull);
    await toggle(RegenPart.ball);

    // The video off: the copy is the user's to choose; with nothing chosen there is nothing to do.
    await toggle(RegenPart.video);
    expect(tile(RegenPart.youtube).value, isFalse);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Regenerate')).onPressed, isNull);
    await toggle(RegenPart.youtube);
    expect(find.textContaining('the game video stays'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Regenerate'));
    await tester.pumpAndSettle();
    expect(picked, {RegenPart.youtube});

    // No video yet (stopped part-way, or moved away): it is always made; no copy unless Settings ask.
    await open(hasVideo: false, youtubeCopy: false);
    expect(tile(RegenPart.video).value, isTrue);
    expect(tile(RegenPart.video).onChanged, isNull);
    expect(find.byKey(const ValueKey(RegenPart.youtube)), findsNothing);
    await toggle(RegenPart.players);
    await tester.tap(find.widgetWithText(FilledButton, 'Regenerate'));
    await tester.pumpAndSettle();
    expect(picked, {RegenPart.players, RegenPart.video});
  });

  testWidgets('"Show in Finder" only once the game has a folder', (tester) async {
    final dir = Directory.systemTemp.createTempSync('osb_pane');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ctl = _controller(dir)
      ..phase = Phase.needsDownload
      ..folder = Directory('${dir.path}/game');

    Future<void> show() => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GamePane(controller: ctl)),
      ),
    );
    await show();
    expect(find.text('Show in Finder'), findsNothing);

    ctl.folder!.createSync();
    await show();
    expect(find.text('Show in Finder'), findsOneWidget);

    // Working on a step: how long so far, how long it usually takes, its log.
    ctl
      ..phase = Phase.preparing
      ..activity = stepName('kit-sample')
      ..step = 'kit-sample'
      ..stepStartedAt = DateTime.now().subtract(const Duration(minutes: 1, seconds: 5))
      ..stepLog = '${ctl.folder!.path}/engine/logs/kit-sample.log';
    await show();
    expect(find.text('Finding people on the pitch'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^1 min 0\d s so far · usually about 1 min$')), findsOneWidget);
    expect(find.text('Show the log'), findsOneWidget);
    ctl.stepStartedAt = DateTime.now().subtract(const Duration(minutes: 20));
    await show();
    expect(find.textContaining('slower than usual, still working'), findsOneWidget);
    await tester.pumpWidget(const SizedBox()); // stops the clock's timer
  });

  Widget app(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('"Delete from this Mac" asks first, and only shows when the game has files and nothing is working', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('osb_delete');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ctl = _controller(dir)
      ..phase = Phase.done
      ..folder = (Directory('${dir.path}/game')..createSync())
      ..output = '${dir.path}/game/fullgame/game.mp4';
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    expect(find.text('Delete from this Mac…'), findsNothing); // an empty folder

    File(ctl.output!).createSync(recursive: true);
    ctl.phase = Phase.running;
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    expect(find.text('Delete from this Mac…'), findsNothing); // the engine is using it

    ctl.phase = Phase.done;
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    await tester.tap(find.text('Delete from this Mac…'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this game from this Mac?'), findsOneWidget);
    expect(find.textContaining('The game video is only on this Mac.'), findsOneWidget);
    expect(find.textContaining('the footage, the game video and everything'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(File(ctl.output!).existsSync(), isTrue);

    // A finished game can be made again: the button opens the choice of stages, and Cancel changes nothing.
    await tester.tap(find.text('Regenerate video'));
    await tester.pumpAndSettle();
    expect(find.text('Regenerate the video'), findsOneWidget);
    expect(find.text('Find the ball'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(File(ctl.output!).existsSync(), isTrue);
    expect(ctl.phase, Phase.done);
    // Not while the engine is working on it.
    ctl.phase = Phase.running;
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    expect(find.text('Regenerate video'), findsNothing);
  });

  testWidgets('the disk space line has a refresh that looks again', (tester) async {
    final dir = Directory.systemTemp.createTempSync('osb_refresh');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ctl = _controller(dir)
      ..phase = Phase.readyToRun
      ..folder = Directory('${dir.path}/game')
      ..checks = const [
        Check(true, 'Memory', '32 GB'),
        Check(
          false,
          'Disk space',
          '32 GB free; this game needs about 39 GB. Free 7 GB more.',
          blocking: true,
          refreshable: true,
        ),
      ];
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    expect(find.byTooltip('Check the disk space again'), findsOneWidget);
    expect(find.byTooltip('Check the memory again'), findsNothing);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull); // no room: not started
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Check the disk space again'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    // Asked again: the checks are this Mac's now, not the ones put there.
    expect(find.textContaining('Free 7 GB more'), findsNothing);
    expect(find.textContaining('this game needs about'), findsOneWidget);
  });

  testWidgets('a ball the engine doesn\'t know is said from the second segment, with the segments to look at', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('osb_ball');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ctl = _controller(dir)
      ..phase = Phase.running
      ..folder = Directory('${dir.path}/game')
      ..chunks = 10
      ..ball = const BallCheck(aimShare: 0.31, byChunk: [31]);
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    expect(find.textContaining('doesn’t know this ball'), findsNothing); // one segment can't tell

    ctl
      ..ball = const BallCheck(aimShare: 0.165, byChunk: [31, 2], low: true)
      ..chunkDetails = [
        const ChunkDetail(
          chunk: 0,
          startS: 0,
          seconds: 600,
          ball: ChunkStage(status: 'done', seconds: 3000, log: '/x/ball_00.log'),
          follow: ChunkStage(status: 'done', seconds: 2700),
          ballAimPct: 31,
          ballDetectedPct: 12,
        ),
        const ChunkDetail(
          chunk: 1,
          startS: 600,
          seconds: 600,
          ball: ChunkStage(status: 'done', kept: true), // found by an earlier run
          follow: ChunkStage(status: 'done', seconds: 2500),
          ballAimPct: 2,
        ),
        ChunkDetail(
          chunk: 2,
          startS: 1200,
          seconds: 600,
          ball: ChunkStage(status: 'running', startedAt: DateTime.now().subtract(const Duration(minutes: 12))),
          follow: const ChunkStage(status: 'waiting'),
        ),
      ];
    await tester.pumpWidget(app(GamePane(controller: ctl)));
    expect(find.text('The engine doesn’t know this ball yet'), findsOneWidget);
    expect(find.textContaining('17% of the 2 segments done so far (31%, 2%)'), findsOneWidget);
    expect(find.textContaining('Processing carries on as usual'), findsOneWidget);
    expect(find.text('Mark the ball'), findsOneWidget);

    await tester.tap(find.text('Segments'));
    await tester.pump();
    expect(find.text('0:00 – 10:00'), findsOneWidget);
    expect(find.text('20:00 – 30:00'), findsOneWidget);
    expect(find.text('Done in 50 min'), findsOneWidget);
    expect(find.text('Kept from last time'), findsOneWidget);
    expect(ChunkStage.fromJson({'status': 'done', 'kept': true}).kept, isTrue);
    expect(ChunkStage.fromJson({'status': 'done', 'seconds': 0.0}).kept, isFalse); // an engine that doesn't say
    expect(find.text('Working, 12 min so far'), findsOneWidget);
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text('31%'), findsOneWidget);
    expect(find.text('2%'), findsOneWidget);
    expect(find.byTooltip('Show the log'), findsOneWidget);
    // Not processing any more: the stage it was in was stopped there.
    ctl.phase = Phase.readyToRun;
    ctl.notifyListeners();
    await tester.pump();
    expect(find.text('Stopped part-way'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpWidget(const SizedBox()); // stops the dialog's timer
  });

  testWidgets('marking the ball: locked until sharing is agreed, then a click per picture', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('osb_label');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ctl = _controller(dir)
      ..phase = Phase.done
      ..folder = Directory('${dir.path}/game');
    // A set the engine made earlier (unfinished sets are carried on with).
    final sd = Directory('${ctl.folder!.path}/engine/labels/ball-1')..createSync(recursive: true);
    File('${sd.path}/set.json').writeAsStringSync(
      jsonEncode({
        'schemaVersion': 1,
        'set': 'ball-1',
        'kind': 'ball',
        'labelled': 0,
        'items': [
          for (var i = 0; i < 2; i++)
            {
              'id': 'b$i',
              'image': 'images/b$i.jpg',
              'videoT': 125.0 + 600 * i,
              'width': 3840,
              'height': 2160,
              'suggestions': [
                {'x': 1920.0, 'y': 1080.0, 'conf': i == 0 ? 0.7 : 0.0, 'fromPath': i == 1},
              ],
            },
        ],
      }),
    );

    await tester.pumpWidget(app(BallLabelScreen(controller: ctl)));
    expect(find.text('Marking the ball is for sharing'), findsOneWidget);
    expect(find.textContaining('they show the players, who are often'), findsOneWidget);
    expect(find.textContaining('Picture 1 of 2'), findsNothing);

    await tester.ensureVisible(find.text('I agree')); // below the wording
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.text('I agree'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(ctl.settings.sharingAgreed, isTrue);
    expect(find.text('Picture 1 of 2'), findsOneWidget);
    expect(find.text('2:05 into the game'), findsOneWidget);
    expect(find.text('0 of 2 marked'), findsOneWidget);
    expect(find.text('Ring: detected'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Next')).onPressed, isNull);

    // Whole picture, then a click just beside the engine's ring takes the ring.
    await tester.tap(find.text('Whole picture'));
    await tester.pump();
    final box = tester.getRect(find.byType(InteractiveViewer));
    await tester.tapAt(box.center + const Offset(3, -2));
    await tester.pump();
    expect(find.text('Ball marked'), findsOneWidget);
    expect(find.text('1 of 2 marked'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(find.text('Picture 2 of 2'), findsOneWidget);
    expect(find.text('Dashed ring: guessed'), findsOneWidget);
    await tester.tap(find.text('The ball isn’t in the picture'));
    await tester.pump();
    expect(find.text('2 of 2 marked'), findsOneWidget);
    expect(find.text('Save and close'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Finish')).onPressed, isNotNull);
  });

  test('the sharing wording in the app is the approved one, word for word', () {
    final file = File('../shared/consent/share-v1.md').readAsStringSync();
    final approved = file.substring(file.indexOf('-->') + 3).trim();
    expect(shareConsentText.trim(), approved);
    expect(shareConsentVersion, 'share-v1');
    final blocks = consentBlocks(shareConsentText);
    expect(blocks.first, (kind: 'heading', text: 'Share this to improve OpenSportsBall', url: null));
    expect(blocks.where((b) => b.kind == 'bullet'), hasLength(8));
    expect(blocks.last, (kind: 'link', text: 'Read the privacy policy', url: 'https://opensportsball.com/privacy'));
    // Nothing of the wording is dropped by the layout.
    final words = blocks.map((b) => b.text).join(' ').replaceAll(RegExp(r'\s+'), ' ');
    for (final line in approved.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith('['))) {
      expect(words, contains(line.replaceFirst(RegExp(r'^(# |- )'), '').trim()));
    }
  });

  testWidgets('the share card: asks first, then says what went and lets it be withdrawn', (tester) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('osb_share_card');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ctl = _controller(dir)
      ..phase = Phase.done
      ..folder = Directory('${dir.path}/game');
    Future<void> show() => tester.pumpWidget(app(SingleChildScrollView(child: ShareCard(controller: ctl))));

    await show();
    expect(find.text('Help OpenSportsBall get better'), findsOneWidget);
    expect(find.textContaining('Nothing is sent until you agree'), findsOneWidget);
    await tester.tap(find.text('Read what is shared'));
    await tester.pump();
    expect(find.text('Share this to improve OpenSportsBall'), findsOneWidget);
    expect(find.textContaining('it is not deleted when you delete the game'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pump();
    expect(ctl.settings.sharingAgreed, isFalse);

    await tester.runAsync(() async {
      await ctl.settings.setSharingAgreed(true);
      await Directory('${ctl.folder!.path}/engine/share').create(recursive: true);
      await File('${ctl.folder!.path}/engine/share/sent.json').writeAsString(
        jsonEncode({
          'stopped': false,
          'sent': {
            'pitch': {'contributionId': 'c1', 'digest': 'x'},
            'ball-1': {'contributionId': 'c2', 'digest': 'y'},
            'ball-2': {'contributionId': 'c3', 'digest': 'z'},
          },
        }),
      );
      ctl.sent = await SentRecord.read(ctl.folder!);
    });
    await show();
    expect(find.text('Shared to improve OpenSportsBall'), findsOneWidget);
    expect(find.text('From this game: ball marks and the pitch map. Thank you.'), findsOneWidget);
    expect(find.text('Withdraw'), findsOneWidget);

    ctl.sending = (name: 'kits', filesDone: 120, files: 417);
    await show();
    expect(find.text('Sharing the kit groups'), findsOneWidget);
    expect(find.text('120 of 417 files'), findsOneWidget);

    ctl
      ..sending = null
      ..shareError = 'Could not reach the server. Check the internet connection.';
    await show();
    expect(find.text('Not shared yet'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    ctl
      ..shareError = null
      ..sent!.stopped = true;
    await show();
    expect(find.text('Withdrawn'), findsOneWidget);
    expect(find.text('Share this game again'), findsOneWidget);
  });
}
