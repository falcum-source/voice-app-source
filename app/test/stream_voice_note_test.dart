import 'package:destinova/api.dart';
import 'package:destinova/l10n/generated/app_localizations.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/stream_out.dart';
import 'package:destinova/ui/stream_out_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

// On an iPhone or iPad the microphone is turned on in iOS's own Start Broadcast sheet. Missed there, nobody hears you:
// the page says so while you stream without a voice, and before you start.
void main() {
  testWidgets('the stream page says when your voice isn’t on the stream', (tester) async {
    tester.view.physicalSize = const Size(390, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    String? voice;
    var live = true;
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop',
      'destinova/mic']) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/device'), (_) async => 'iPad13,8');
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/stream'), (call) async {
      if (call.method != 'status') return null;
      return {'state': live ? 'live' : 'off', 'at': DateTime.now().millisecondsSinceEpoch / 1000, 'voice': ?voice};
    });
    final api = Api('https://destinova.test', alternateClient: () => MockClient((_) async => http.Response('{}', 200)));
    final state = AppState(await SharedPreferences.getInstance(), api);
    addTearDown(state.dispose);
    final out = StreamOut.instance;
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const StreamOutScreen(),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    final sheet = find.textContaining('before you start.');
    final none = find.textContaining('Stop, start again and turn it on there first.');
    final silent = find.textContaining('only silence comes from it');
    expect(out.state, 'live');
    for (final (source, note) in [(null, null), ('mic', null), ('none', none), ('silent', silent), ('call', null)]) {
      voice = source;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(none, note == none ? findsOneWidget : findsNothing);
      expect(silent, note == silent ? findsOneWidget : findsNothing);
      expect(sheet, findsNothing);
    }

    live = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(out.on, isFalse);
    expect(sheet, findsOneWidget);
    await out.setMic(false);
    await tester.pump();
    expect(sheet, findsNothing);
    await out.setMic(true);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
