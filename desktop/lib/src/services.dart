// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0

/// The Mac's side of things: settings, the Keychain, where the engine and
/// the games' folders are, and the pre-flight checks.
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:osb_core/osb_core.dart';
import 'package:path_provider/path_provider.dart';

/// The signed-in session, in the login Keychain.
class KeychainTokenStore implements TokenStore {
  static const _key = 'osb.session';
  // The file-based login Keychain: works for an app signed without a
  // provisioning profile (the data-protection Keychain needs one).
  final _storage = const FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));

  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> delete() => _storage.delete(key: _key);
}

/// What people can change, kept in Application Support/settings.json.
class Settings extends ChangeNotifier {
  Settings._(this.file, this._values);

  final File file;
  final Map<String, Object?> _values;

  static Future<Settings> load() async {
    final dir = await getApplicationSupportDirectory();
    final f = File('${dir.path}/settings.json');
    Map<String, Object?> v = {};
    try {
      v = (jsonDecode(await f.readAsString()) as Map).cast();
    } on Object {
      // first launch
    }
    return Settings._(f, v);
  }

  /// For tests.
  @visibleForTesting
  factory Settings.inMemory(File file, [Map<String, Object?>? values]) => Settings._(file, values ?? {});

  String get siteUrl => _values['siteUrl'] as String? ?? defaultSiteUrl;

  /// Where each game's footage and results go (~100 GB a game).
  String get workFolder => _values['workFolder'] as String? ?? defaultWorkFolder();

  /// The engine's launcher. Unset: the one inside the app, or $OSB_ENGINE.
  String? get enginePath => _values['enginePath'] as String?;

  /// Signed out in the app: the next sign-in shows the login form even if
  /// the browser is still signed in.
  bool get chooseAccount => _values['chooseAccount'] == true;

  /// Agreed to the sharing wording the app shows (shared/consent/share-v1.md):
  /// what each game's share switches allow is then sent, and ball marking
  /// is unlocked. A new wording is a new version, to be agreed again.
  bool get sharingAgreed => _values['shareConsent'] == shareConsentVersion;

  Future<void> setSharingAgreed(bool agreed) => set('shareConsent', agreed ? shareConsentVersion : null);

  int get outputHeight => (_values['outputHeight'] as num?)?.toInt() ?? 1080;

  /// Beside a 1080p game.mp4, also a 1440p game-youtube.mp4: YouTube shows
  /// a 1440p upload with a better codec and bitrate than a 1080p one.
  bool get youtubeCopy => _values['youtubeCopy'] == true && outputHeight < 1440;

  /// Beside game.mp4, also game-panorama.mp4: the whole field, everything
  /// both phones see, to pan and zoom in a player.
  bool get panorama => _values['panorama'] == true;

  /// For development: process only this many chunks of a game (the job's
  /// maxChunks); null for the whole game.
  /// For development: download only the first this many segments of each
  /// phone (and process just those); null for the whole recording.
  int? get maxSegments =>
      (_values['maxSegments'] as num?)?.toInt() ?? int.tryParse(Platform.environment['OSB_MAX_SEGMENTS'] ?? '');

  int? get maxChunks =>
      (_values['maxChunks'] as num?)?.toInt() ?? int.tryParse(Platform.environment['OSB_MAX_CHUNKS'] ?? '');

  Future<void> set(String key, Object? value) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
    await _save();
    notifyListeners();
  }

  Future<void> _save() async {
    await file.parent.create(recursive: true);
    await file.writeAsString(const JsonEncoder.withIndent(' ').convert(_values));
  }

  /// The games already on this Mac, by recording id: where each one's
  /// folder is and how it was shortened. A game stays found (and as far
  /// along as it was) when the work folder is changed afterwards, or the
  /// app is next opened without the `OSB_*` variables it was started with.
  KnownGame? knownGame(String recordingId) {
    final g = (_values['games'] as Map?)?[recordingId];
    final folder = g is Map ? g['folder'] : null;
    return folder is String
        ? KnownGame(
            folder,
            maxChunks: (g['maxChunks'] as num?)?.toInt(),
            sources: [for (final s in (g['sources'] as List? ?? [])) '$s'],
          )
        : null;
  }

  Future<void> rememberGame(String recordingId, KnownGame game) async {
    final was = knownGame(recordingId);
    // The folders its video was added from stay known unless new ones are given.
    final sources = game.sources.isEmpty ? (was?.sources ?? const <String>[]) : game.sources;
    if (was != null && was.folder == game.folder && was.maxChunks == game.maxChunks && _same(was.sources, sources)) {
      return;
    }
    _values['games'] = {
      ...?(_values['games'] as Map?),
      recordingId: {
        'folder': game.folder,
        if (game.maxChunks != null) 'maxChunks': game.maxChunks,
        if (sources.isNotEmpty) 'sources': sources,
      },
    };
    await _save();
  }

  static bool _same(List<String> a, List<String> b) => a.length == b.length && a.join('\n') == b.join('\n');

  /// The games added from video on this Mac, which the account doesn't
  /// have: they are listed beside the account's.
  List<LocalGame> get localGames => [
    for (final g in (_values['localGames'] as List? ?? []))
      if (g is Map && g['gameId'] is String && g['recordingId'] is String && g['folder'] is String)
        LocalGame(
          gameId: g['gameId'] as String,
          recordingId: g['recordingId'] as String,
          when: DateTime.tryParse('${g['when']}') ?? DateTime.fromMillisecondsSinceEpoch(0),
          folder: g['folder'] as String,
          sources: [for (final s in (g['sources'] as List? ?? [])) '$s'],
        ),
  ];

  /// Adds [game], or replaces the one with its game id.
  Future<void> saveLocalGame(LocalGame game) async {
    _values['localGames'] = [
      for (final g in localGames)
        if (g.gameId != game.gameId) g.toJson(),
      game.toJson(),
    ];
    await _save();
    notifyListeners();
  }

  Future<void> removeLocalGame(String gameId) async {
    final games = localGames;
    if (!games.any((g) => g.gameId == gameId)) return;
    _values['localGames'] = [
      for (final g in games)
        if (g.gameId != gameId) g.toJson(),
    ];
    await _save();
    notifyListeners();
  }

  /// The game's folder was deleted from this Mac.
  Future<void> forgetGame(String recordingId) async {
    final games = {...?(_values['games'] as Map?)};
    if (games.remove(recordingId) == null) return;
    _values['games'] = games;
    await _save();
  }

  /// The engine to run, or null when there is none.
  String? findEngine() {
    final candidates = [
      enginePath,
      // Inside the app bundle: OpenSportsBall.app/Contents/Resources/osb-engine/osb-engine
      '${File(Platform.resolvedExecutable).parent.parent.path}/Resources/osb-engine/osb-engine',
      Platform.environment['OSB_ENGINE'],
    ];
    for (final c in candidates) {
      if (c != null && c.isNotEmpty && File(c).existsSync()) return c;
    }
    return null;
  }
}

/// A game's folder on this Mac ([Settings.knownGame]).
class KnownGame {
  const KnownGame(this.folder, {this.maxChunks, this.sources = const []});
  final String folder;

  /// The folders on this Mac that video the account doesn't have was added
  /// from, so a stopped copy carries on without asking again.
  final List<String> sources;

  /// The job's maxChunks it was processed with (development), if any.
  final int? maxChunks;
}

/// A game added from video on this Mac ([Settings.localGames]): the account
/// has none of it, so it is only ever on this Mac.
class LocalGame {
  const LocalGame({
    required this.gameId,
    required this.recordingId,
    required this.when,
    required this.folder,
    required this.sources,
  });
  final String gameId;
  final String recordingId;
  final DateTime when;

  /// The game's folder (the engine job's recording).
  final String folder;

  /// The folders copied off the phones that it was added from.
  final List<String> sources;

  GameSummary get summary =>
      GameSummary(gameId: gameId, createdAt: when, recordedAt: when, recordingCount: 1, status: 'ready');

  Map<String, Object?> toJson() => {
    'gameId': gameId,
    'recordingId': recordingId,
    'when': when.toUtc().toIso8601String(),
    'folder': folder,
    'sources': sources,
  };
}

/// Asks for folders with the Mac's own panel. Tests put their own here.
Future<List<String>> Function() pickFolders = () async =>
    (await getDirectoryPaths(confirmButtonText: 'Choose')).whereType<String>().toList();

/// One finding of the pre-flight checks.
class Check {
  const Check(this.ok, this.title, this.detail, {this.blocking = false, this.refreshable = false});
  final bool ok;
  final String title;
  final String detail;

  /// Processing can't start until it's fixed.
  final bool blocking;

  /// Worth asking again after the user did something about it (freed space).
  final bool refreshable;
}

Future<String> _sh(String exe, List<String> args) async {
  try {
    final r = await Process.run(exe, args);
    return (r.stdout as String).trim();
  } on Object {
    return '';
  }
}

/// Free bytes on the volume holding [path] (or its nearest existing parent).
Future<int?> freeBytes(String path) async {
  var dir = Directory(path);
  while (!dir.existsSync() && dir.parent.path != dir.path) {
    dir = dir.parent;
  }
  final out = await _sh('/bin/df', ['-k', dir.path]);
  final lines = out.split('\n');
  if (lines.length < 2) return null;
  final cols = lines.last.split(RegExp(r'\s+'));
  final kb = cols.length > 3 ? int.tryParse(cols[3]) : null;
  return kb == null ? null : kb * 1024;
}

/// Whether the Mac runs on its power adapter (null: can't tell).
Future<bool?> onMains() async {
  final out = await _sh('/usr/bin/pmset', ['-g', 'batt']);
  if (out.contains("'AC Power'")) return true;
  if (out.contains("'Battery Power'")) return false;
  return null;
}

const gb = 1000 * 1000 * 1000;

/// What `run` writes, in bytes a second of game, as the engine counts it
/// (engine.py: PIECE_BPS, GAME_BPS, DISK_MARGIN): the pieces, their join
/// and game.mp4 are on disk together at the end.
const _pieceBps = 16e6 / 8, _game1440Bps = 33e6 / 8, _runMargin = 3 * gb;

/// The panorama, as the engine counts it (PANO_BPS): its pieces and their
/// join are on disk together too.
const _panoBps = 40e6 / 8;

/// Two phones' footage, in bytes a second of game (38 GB for 100 minutes).
const footageBps = 6.3e6;

/// The app's own estimate of the free space `run` asks for a game of
/// [seconds], for before the engine can say (its status's diskNeededBytes).
int estimateRunBytes(double seconds, {int height = 1080, bool youtubeCopy = false, bool panorama = false}) {
  final game = height >= 1440 ? _game1440Bps : _pieceBps;
  final copy = youtubeCopy && height < 1440 ? _game1440Bps : 0;
  final pano = panorama ? 2 * _panoBps : 0;
  return (seconds * (2 * _pieceBps + game + copy + pano)).round() + _runMargin;
}

/// docs/MAC-APP-PLAN.md, "Pre-flight": Apple Silicon, 16 GB, room for the
/// footage and the output, on mains power. The room is asked for on the
/// disk holding [folder] (the game's own folder): [footageBytes] still to
/// arrive, then [runBytes] for the engine's work.
Future<List<Check>> preflight({required String folder, required int footageBytes, required int runBytes}) async {
  final arm = await _sh('/usr/sbin/sysctl', ['-n', 'hw.optional.arm64']);
  final mem = int.tryParse(await _sh('/usr/sbin/sysctl', ['-n', 'hw.memsize'])) ?? 0;
  final free = await freeBytes(folder);
  final mains = await onMains();
  final need = footageBytes + runBytes;
  // As the engine words its own refusal: whole GB, so the two agree.
  String whole(int bytes) => (bytes / gb).toStringAsFixed(0);
  return [
    Check(
      arm == '1',
      'Apple Silicon',
      arm == '1' ? 'This Mac has an Apple chip.' : 'Processing needs a Mac with an Apple chip (M1 or newer).',
      blocking: arm != '1',
    ),
    Check(
      mem >= 16 * 1024 * 1024 * 1024,
      'Memory',
      mem >= 16 * 1024 * 1024 * 1024
          ? '${(mem / (1 << 30)).round()} GB'
          : '${(mem / (1 << 30)).round()} GB: 16 GB is recommended; processing may be slow or fail.',
    ),
    Check(
      free != null && free >= need,
      'Disk space',
      free == null
          ? "Couldn't check the free space."
          : free >= need
          ? '${whole(free)} GB free; this game needs about ${whole(need)} GB.'
          : '${whole(free)} GB free; this game needs about ${whole(need)} GB. '
                'Free ${((need - free) / gb).ceil()} GB more.',
      blocking: free != null && free < need,
      refreshable: true,
    ),
    Check(
      mains != false,
      'Power',
      mains == false ? 'On battery: plug in. Processing pauses on battery.' : 'On the power adapter.',
    ),
  ];
}

/// Shows [path] in the Finder.
Future<void> revealInFinder(String path) => Process.run('/usr/bin/open', ['-R', path]);

/// Opens [path] with its default app.
Future<void> openFile(String path) => Process.run('/usr/bin/open', [path]);
