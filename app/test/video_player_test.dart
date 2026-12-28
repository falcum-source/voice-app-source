import 'dart:async';
import 'dart:typed_data';

import 'package:destinova/ui/video_view.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kDoubleTapTimeout;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

class _Controller extends VideoPlayerController {
  _Controller() : super.networkUrl(Uri.parse('https://example.test/video')) {
    value = const VideoPlayerValue(
      duration: Duration(seconds: 100),
      size: Size(1280, 720),
      isInitialized: true,
      isPlaying: true,
    );
  }
  final seeks = <Duration>[];
  Completer<void>? seeking;
  @override
  Future<void> seekTo(Duration position) async {
    seeks.add(position);
    if (seeking != null) await seeking!.future;
    value = value.copyWith(position: position);
  }

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
}

void main() {
  test('movie metadata after a large media box ignores false track headers inside the video', () {
    final bytes = Uint8List(8192 + 120);
    final data = ByteData.sublistView(bytes);
    void box(int at, int length, String type) {
      data.setUint32(at, length);
      bytes.setRange(at + 4, at + 8, type.codeUnits);
    }

    void track(int at, int width, int height) {
      box(at, 92, 'tkhd');
      data.setInt32(at + 52, 1);
      data.setUint32(at + 84, width << 16);
      data.setUint32(at + 88, height << 16);
    }

    box(0, 16, 'ftyp');
    box(16, 8192 - 16, 'mdat');
    track(100, 33, 44);
    box(8192, 120, 'moov');
    track(8200, 1920, 1080);
    expect(videoSizeOf(bytes), (1080, 1920));
    expect(videoSizeOf(bytes.sublist(0, 8230)), isNull);
    expect(videoSizeOf(Uint8List(3)), isNull);
  });

  Widget view(_Controller player, double width, {VoidCallback? reply}) => MaterialApp(
    home: Material(
      child: Center(
        child: SizedBox(
          width: width,
          height: 190,
          child: GestureDetector(
            onDoubleTap: reply,
            child: ChatVideoPlayer(player, onFullScreen: () {}),
          ),
        ),
      ),
    ),
  );

  Future<void> doubleTap(WidgetTester tester, Offset at) async {
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('a playing clip takes side double taps before the message reply shortcut', (tester) async {
    final player = _Controller();
    addTearDown(player.dispose);
    var replies = 0;
    await tester.pumpWidget(view(player, 400, reply: () => replies++));
    final video = tester.getRect(find.byType(ChatVideoPlayer));
    // The displayed timestamp is only refreshed once a second.
    player.value = player.value.copyWith(position: const Duration(milliseconds: 750));
    await doubleTap(tester, video.centerRight - const Offset(50, 0));
    expect(player.seeks, [const Duration(milliseconds: 10750)]);
    expect(find.byIcon(Icons.forward_10_rounded), findsOneWidget);
    expect(player.value.isPlaying, isTrue);
    await doubleTap(tester, video.centerLeft + const Offset(50, 0));
    expect(player.seeks.last, const Duration(milliseconds: 750));
    expect(find.byIcon(Icons.replay_10_rounded), findsOneWidget);
    await tester.pump(kDoubleTapTimeout);
    expect(player.seeks, hasLength(2));
    expect(player.value.isPlaying, isTrue);
    expect(replies, 0);
    await doubleTap(tester, video.center);
    expect(replies, 1);
    expect(player.seeks, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('successive skips add up while the decoder is still seeking', (tester) async {
    final player = _Controller()..seeking = Completer<void>();
    addTearDown(player.dispose);
    await tester.pumpWidget(view(player, 400));
    final right = tester.getCenter(find.byType(ChatVideoPlayer)) + const Offset(130, 0);
    await doubleTap(tester, right);
    await doubleTap(tester, right);
    player.seeking!.complete();
    await tester.pump();
    expect(player.value.position, const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.forward_10_rounded), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('full-screen skips respect the ends, pause, controls and save menu', (tester) async {
    final player = _Controller();
    addTearDown(player.dispose);
    var saves = 0;
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    unawaited(showVideoFull(tester.element(find.byType(Scaffold)), player, save: (_) async => saves++));
    await tester.pumpAndSettle();
    final video = tester.getRect(find.byType(ChatVideoPlayer));
    final left = video.centerLeft + const Offset(48, 0);
    final right = video.centerRight - const Offset(48, 0);
    final bar = find.byKey(const ValueKey('video-position'));
    await tester.pump(const Duration(seconds: 3));
    expect(bar, findsNothing);
    player.value = player.value.copyWith(position: const Duration(seconds: 4));
    await doubleTap(tester, left);
    expect(player.seeks, [Duration.zero]);
    expect(player.value.isPlaying, isTrue);
    expect(bar, findsOneWidget);

    await tester.tapAt(video.center);
    await tester.pump();
    expect(player.value.isPlaying, isFalse);
    player.value = player.value.copyWith(position: const Duration(seconds: 96));
    await doubleTap(tester, right);
    expect(player.seeks.last, player.value.duration);
    await doubleTap(tester, left);
    expect(player.seeks.last, const Duration(seconds: 90));
    expect(player.value.isPlaying, isFalse);

    await tester.longPressAt(right);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save video'));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(player.seeks, hasLength(3));
    expect(player.value.isPlaying, isFalse);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatVideoPlayer), findsNothing);
    expect(player.value.position, const Duration(seconds: 90));
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('single taps on the sides still reveal controls and toggle playback', (tester) async {
    final player = _Controller();
    addTearDown(player.dispose);
    await tester.pumpWidget(view(player, 400));
    final side = tester.getCenter(find.byType(ChatVideoPlayer)) + const Offset(140, 0);
    await tester.pump(const Duration(seconds: 3));
    await tester.tapAt(side);
    await tester.pump(kDoubleTapTimeout);
    expect(find.byKey(const ValueKey('video-position')), findsOneWidget);
    expect(player.value.isPlaying, isTrue);
    await tester.tapAt(side);
    await tester.pump(kDoubleTapTimeout);
    expect(player.value.isPlaying, isFalse);
    expect(player.seeks, isEmpty);
    await tester.tapAt(side, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(player.value.isPlaying, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'a drag commits one seek and position ticks leave the video surface in place',
    (tester) async {
      final player = _Controller();
      addTearDown(player.dispose);
      await tester.pumpWidget(view(player, 400));
      final surface = tester.widget<VideoPlayer>(find.byType(VideoPlayer));
      player.value = player.value.copyWith(
        position: const Duration(milliseconds: 100),
      );
      await tester.pump();
      expect(
        tester.widget<VideoPlayer>(find.byType(VideoPlayer)),
        same(surface),
      );
      final scrubber = find.byKey(const ValueKey('video-position'));
      final bar = tester.getRect(scrubber);
      final drag = await tester.startGesture(
        bar.centerLeft + const Offset(4, 0),
      );
      for (final p in [.25, .5, .75]) {
        await drag.moveTo(bar.centerLeft + Offset(bar.width * p, 0));
        await tester.pump();
      }
      expect(player.seeks, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      expect(scrubber, findsOneWidget);
      await drag.up();
      await tester.pump();
      expect(player.seeks, hasLength(1));
      expect(player.seeks.first.inMilliseconds, closeTo(75000, 10));
      await tester.tapAt(bar.center);
      await tester.pump();
      expect(player.seeks.last.inMilliseconds, closeTo(50000, 10));
      player.value = player.value.copyWith(isBuffering: true);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Android keeps the screen on only during playback', (tester) async {
    const channel = MethodChannel('destinova/video');
    final events = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call.arguments);
      return null;
    });
    final player = _Controller();
    addTearDown(player.dispose);
    await tester.pumpWidget(view(player, 400));
    expect(tester.getSize(find.byTooltip('Pause')).width, greaterThanOrEqualTo(48));
    expect(find.byType(Slider), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.tapAt(tester.getCenter(find.byType(ChatVideoPlayer)));
    await tester.pump();
    expect(player.value.isPlaying, isTrue);
    await player.pause();
    await player.play();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(events, [true, false, true, false]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('compact controls fit album tiles and phones', (tester) async {
    final player = _Controller();
    addTearDown(player.dispose);
    for (final width in [
      72.0,
      98.0,
      120.0,
      140.0,
      180.0,
      215.0,
      280.0,
      400.0,
    ]) {
      await tester.pumpWidget(view(player, width));
      expect(tester.takeException(), isNull, reason: 'width $width');
      expect(find.byTooltip('Bigger'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(find.byTooltip('Play'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
