// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0

/// What a server (people can sign in to any website) must not be able to
/// make this computer do: send files that aren't shared, or put a game's
/// folder outside the work folder.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:osb_core/osb_core.dart';
import 'package:test/test.dart';

void main() {
  group('sendShared', () {
    late Directory root, rec;
    late List<String> puts;

    setUp(() {
      root = Directory.systemTemp.createTempSync('osb_trust');
      rec = Directory('${root.path}/work/game')..createSync(recursive: true);
      File('${root.path}/secret.txt').writeAsStringSync('private');
      File('${rec.path}/engine/pitch.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      File('${rec.path}/engine/other.json').writeAsStringSync('{}');
      File('${rec.path}/engine/share/pitch.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'kind': 'pitch',
          'summary': {},
          'files': [
            {'path': 'engine/pitch.json'}
          ],
        }));
      puts = [];
    });
    tearDown(() => root.deleteSync(recursive: true));

    Future<List<String>> send(Map<String, Object?> upload) => sendShared(
          session: Session(
            config: const SiteConfig(
                siteUrl: 'https://x.test', apiUrl: 'https://api.x.test', cognitoDomain: 'https://l.x.test'),
            clientId: 'c',
            store: MemoryTokenStore(),
            tokens: Tokens(accessToken: 'a', expiresAt: DateTime(2100)),
            client: MockClient((req) async {
              if (req.method == 'PUT') puts.add('${req.url}');
              if (req.url.path == '/contributions') {
                return http.Response(
                    jsonEncode({
                      'contributionId': 'c1',
                      'uploads': [upload]
                    }),
                    201);
              }
              return http.Response('{}', 200);
            }),
          ),
          recording: rec,
          gameId: 'g1',
          recordingId: 'r1',
          names: ['pitch'],
        );

    test('sends what the engine listed', () async {
      expect(await send({'path': 'engine/pitch.json', 'url': 'https://s3.test/a'}), ['pitch']);
      expect(puts, ['https://s3.test/a']);
    });

    for (final path in ['../../secret.txt', 'engine/other.json', 'engine/../engine/pitch.json', null]) {
      test('refuses a file the engine did not list ($path)', () async {
        await expectLater(send({'path': path, 'url': 'https://s3.test/a'}), throwsA(isA<OsbException>()));
        expect(puts, isEmpty);
        expect(SentRecord.fileIn(rec).existsSync(), isFalse);
      });
    }

    for (final url in ['http://s3.test/a', 'file:///tmp/a', 'not a url', null]) {
      test('refuses an address that is not HTTPS ($url)', () async {
        await expectLater(send({'path': 'engine/pitch.json', 'url': url}), throwsA(isA<OsbException>()));
        expect(puts, isEmpty);
      });
    }
  });

  group('recordingFolder', () {
    final when = DateTime(2026, 11, 1, 10);
    String folder(String gameId, String recordingId, {required bool only}) => recordingFolder(
        '/work', GameSummary(gameId: gameId, createdAt: when), recordingId,
        onlyRecording: only);

    test('is unchanged for ordinary ids', () {
      const g = '0f8fad5b-d9cb-469f-a165-70867728950e', r = '7c9e6679-7425-40de-944b-e07fc1f90ae7';
      expect(folder(g, r, only: true), '/work/2026-11-01 10.00 0f8fad5b');
      expect(folder(g, r, only: false), '/work/2026-11-01 10.00 0f8fad5b/7c9e6679');
    });

    for (final (g, r) in [('/../../x', '../../..'), ('..', '..'), ('a/b\\c', '.'), ('', ''), ('ab', 'c')]) {
      test('stays inside the work folder ("$g", "$r")', () {
        for (final only in [true, false]) {
          final parts = folder(g, r, only: only).split('/');
          expect(parts.length, only ? 3 : 4);
          expect(parts.sublist(0, 2), ['', 'work']);
          for (final p in parts.sublist(2)) {
            expect(p, isNot(anyOf('', '.', '..')));
            expect(p, isNot(contains('\\')));
          }
        }
      });
    }
  });
}
