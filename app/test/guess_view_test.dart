import 'dart:async';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/guess.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/guess_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/video_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Api {
  _Api() : super('http://test', token: 'me');
  int clips = 0;
  List<String> ranks = ['Iron', 'Bronze', 'Silver'];
  Map<String, Object>? video;
  String intro = '';
  final guesses = <String, int>{};
  final posted = <(String, int)>[];

  /// The sizes of what was uploaded; with [uploading], once that's done.
  final uploads = <int>[];
  Completer<void>? uploading;

  @override
  Future<ChatPicture> uploadPicture(String channelId, OutgoingPicture picture) async {
    uploads.add(picture.bytes.length);
    await uploading?.future;
    return ChatPicture(picture.type, picture.width, picture.height, video: picture.video);
  }

  @override
  Future<GuessClip> postGuessClip(
    String channelId, {
    required String videoId,
    required int rank,
    String note = '',
    String? ign,
  }) async {
    posted.add((videoId, rank));
    return GuessClip.fromJson({
      'id': 'new',
      'number': 1,
      'author': {'id': 'me', 'username': 'me#0001'},
      'createdAt': 0,
      'mine': true,
    });
  }

  @override
  Future<GuessClip> guessRank(String clipId, int rank) async {
    guesses[clipId] = rank;
    return (await guessClips('guess')).clips.firstWhere((clip) => clip.id == clipId);
  }

  @override
  Future<GuessList> guessClips(String channelId) async => GuessList.fromJson({
    'canPost': true,
    'settings': {'ranks': ranks, 'intro': intro},
    'clips': [
      for (var n = clips; n > 0; n--)
        {
          'id': 'clip-$n',
          'number': n,
          'author': {'id': 'other', 'username': 'Ari#0001'},
          'createdAt': 0,
          'video': ?video,
          if (guesses['clip-$n'] case final rank?) ...{
            'rank': 3,
            'myGuess': rank,
            'guesses': 4,
            'spread': [0, 0, 1, 3, 0, 0, 0, 0, 0],
          },
        },
    ],
  });
}

class _State extends Fake implements AppState {
  _State(this.api);
  @override
  final Api api;
}

class _Chat extends Fake with ChangeNotifier implements ChannelChat {
  @override
  String get channelId => 'guess';
  @override
  String get myId => 'me';
  void changed() => notifyListeners();
}

void main() {
  // The app's own font: the tests' stand-in is far wider.
  setUpAll(
    () => (FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf')))
        .load(),
  );

  testWidgets('clips are played oldest first, and a new one doesn’t take the place of the one on screen', (tester) async {
    final api = _Api()..clips = 40;
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    expect(find.text('#1'), findsOneWidget);

    api.clips = 41;
    chat.changed();
    await tester.pumpAndSettle();
    expect(find.text('Play (41)'), findsOneWidget);
    expect(find.text('#1'), findsOneWidget);

    await tester.ensureVisible(find.text('Skip for now'));
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(find.text('#2'), findsOneWidget);
    chat.dispose();
  });

  testWidgets('skipping and locking in a rank with a long name fit on phones', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view.devicePixelRatio = 1;
    final api = _Api()
      ..clips = 1
      ..ranks = ['Newcomer', 'Professional contender'];
    for (final (width, text) in [(320.0, 1.0), (360.0, 1.0), (390.0, 1.5)]) {
      tester.view.physicalSize = Size(width, 900);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      final chat = _Chat();
      await tester.pumpWidget(
        MaterialApp(theme: buildTheme(), home: Scaffold(body: GuessView(_State(api), chat, key: UniqueKey()))),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Professional contender').first);
      await tester.tap(find.text('Professional contender').first);
      await tester.pumpAndSettle();
      expect(find.text('Lock in Professional contender'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$width wide, text × $text');
      chat.dispose();
    }
  });

  testWidgets('the clip grows with the window, and the rank picker stays in view under it', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    final api = _Api()
      ..clips = 2
      ..ranks = ['Iron', 'Bronze', 'Silver', 'Gold', 'Platinum', 'Diamond', 'Master', 'Spec Ops', 'Elite Ops']
      ..video = {'id': 'v', 'type': 'video/mp4', 'width': 1280, 'height': 720};
    final sizes = <Size>[];
    for (final window in const [Size(390, 800), Size(1000, 800), Size(1350, 1390), Size(2200, 1300)]) {
      tester.view.physicalSize = window;
      final chat = _Chat();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: GuessView(_State(api), chat, key: UniqueKey())),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: '$window');
      sizes.add(tester.getSize(find.byType(ChatVideo)));
      if (window.width > 600) {
        expect(tester.getBottomLeft(find.text('Skip for now')).dy, lessThan(window.height), reason: '$window');
      }
      await tester.pumpWidget(const SizedBox());
      chat.dispose();
    }
    expect(sizes[2].width, greaterThan(1250));
    expect(sizes[3].height, greaterThan(850));
    for (final size in sizes) {
      expect(size.width / size.height, closeTo(16 / 9, .02));
    }
  });

  for (final fromGrid in [false, true]) {
    testWidgets('the whole answer fits after guessing from ${fromGrid ? 'Clips' : 'Play'}', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(2048, 1152);
      final api = _Api()
        ..clips = 2
        ..ranks = ['Iron', 'Bronze', 'Silver', 'Gold', 'Platinum', 'Diamond', 'Master', 'Spec Ops', 'Elite Ops']
        ..intro = 'Watch the clip and pick a rank.'
        ..video = {'id': 'v', 'type': 'video/mp4', 'width': 2340, 'height': 1080};
      final chat = _Chat();
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: GuessView(_State(api), chat)),
        ),
      );
      await tester.pumpAndSettle();
      if (fromGrid) {
        await tester.tap(find.text('Clips (2)'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tile:clip-1')));
        await tester.pumpAndSettle();
      }
      final video = find.byType(ChatVideo);
      final player = tester.state(video);
      await tester.tap(find.text('Gold'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lock in Gold'));
      await tester.pumpAndSettle();

      expect(find.text('They were Gold').hitTestable(), findsOneWidget);
      for (final window in const [Size(2048, 1152), Size(1366, 768), Size(1000, 800)]) {
        tester.view.physicalSize = window;
        await tester.pumpAndSettle();
        expect(tester.state(video), same(player));
        expect(tester.getSize(video).aspectRatio, closeTo(2340 / 1080, .01));
        expect(Scrollable.of(tester.element(video)).position.maxScrollExtent, closeTo(0, .01), reason: '$window');
        expect(find.textContaining('75% got it exactly').hitTestable(), findsOneWidget);
        if (!fromGrid) expect(find.text('Next clip').hitTestable(), findsOneWidget, reason: '$window');
      }
      if (!fromGrid) {
        tester.view.physicalSize = const Size(1000, 420);
        await tester.pumpAndSettle();
        expect(tester.getSize(video).height, greaterThan(0));
        await tester.ensureVisible(find.text('Next clip'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Next clip'));
        await tester.pumpAndSettle();
        expect(find.text('#2'), findsOneWidget);
        expect(find.text('What rank was this?'), findsOneWidget);
      }
    });
  }

  // Taps [what], which picks files, and waits until they're there: they're really read and copied, which takes longer
  // on a busy computer, and a wheel turns until it's done.
  Future<void> pickWith(WidgetTester tester, String what) async {
    await tester.runAsync(() async {
      await tester.tap(find.text(what));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    for (var i = 0; i < 400 && tester.binding.hasScheduledFrame; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 25));
    }
    await tester.pumpAndSettle();
  }

  // Opens "Post clip" and picks [files] for it.
  Future<void> pickFor(WidgetTester tester, List<String> files) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (call) async => files,
    );
    await tester.tap(find.text('Post clip').first);
    await tester.pumpAndSettle();
    await pickWith(tester, 'Drop a clip here, or click to choose');
  }

  final folder = Directory.systemTemp.createTempSync('guess_view_test');
  tearDownAll(() => folder.deleteSync(recursive: true));
  final video = File('${folder.path}/clip.mp4')
    ..writeAsBytesSync(Uint8List(64)..setAll(4, 'ftypisom'.codeUnits));

  testWidgets('a photo picked along with the clip doesn’t keep it from being posted', (tester) async {
    final api = _Api();
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    await pickFor(tester, ['assets/ranks/gold.png', video.path]);
    expect(find.text('Clip ready'), findsOneWidget);
    await tester.ensureVisible(find.text('Bronze').last);
    await tester.tap(find.text('Bronze').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post clip').last);
    await tester.pumpAndSettle();
    expect(api.posted, [('video/mp4', 1)]);
    chat.dispose();
  });

  testWidgets('a picked clip and what to do with it fit on phones', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final width in [320.0, 360.0, 412.0, 800.0]) {
      tester.view.physicalSize = Size(width, 900);
      final chat = _Chat();
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: buildTheme(),
          home: Scaffold(body: GuessView(_State(_Api()), chat)),
        ),
      );
      await tester.pumpAndSettle();
      await pickFor(tester, [video.path]);
      expect(find.text('Clip ready'), findsOneWidget);
      expect(find.text('Remove').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$width wide');
      chat.dispose();
    }
  });

  testWidgets('Replace keeps the clip when no other is picked, and posts the other one', (tester) async {
    final api = _Api();
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    await pickFor(tester, [video.path]);
    final other = File('${folder.path}/other.mp4')..writeAsBytesSync(Uint8List(80)..setAll(4, 'ftypisom'.codeUnits));
    for (final files in [<String>[], [other.path]]) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/image_picker'),
        (call) async => files,
      );
      await pickWith(tester, 'Replace');
      expect(find.text('Clip ready'), findsOneWidget);
      expect(find.text('Add one video clip.'), findsNothing);
    }
    await tester.ensureVisible(find.text('Bronze').last);
    await tester.tap(find.text('Bronze').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post clip').last);
    await tester.pumpAndSettle();
    expect(api.uploads, [80]);
    chat.dispose();
  });

  testWidgets('a clip being posted isn’t left by a click beside it', (tester) async {
    final api = _Api()..uploading = Completer();
    final chat = _Chat();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: GuessView(_State(api), chat))));
    await tester.pumpAndSettle();
    await pickFor(tester, [video.path]);
    await tester.ensureVisible(find.text('Bronze').last);
    await tester.tap(find.text('Bronze').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post clip').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(const Offset(4, 4));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your rank stays hidden until someone guesses.'), findsOneWidget);
    api.uploading!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Your rank stays hidden until someone guesses.'), findsNothing);
    expect(api.posted, hasLength(1));
    // Not being posted, it closes as any.
    await tester.tap(find.text('Post clip').first);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('Your rank stays hidden until someone guesses.'), findsNothing);
    chat.dispose();
  });
}
