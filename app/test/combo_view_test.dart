import 'dart:async';
import 'dart:ui' as ui;

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/ui/combo_view.dart';
import 'package:destinova/ui/combo_cutout_editor.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

typedef _Row = Map<String, dynamic>;

class _Api extends Api {
  _Api() : super('http://test', token: 'me');
  bool manager = true;
  _Row? saved;
  Map<String, String>? filters;
  @override
  Future<_Row> combos(String channel, Map<String, String> filters) async {
    this.filters = filters;
    return {
      'count': filters['pairs'] == '1' ? 40401 : 1,
      'canPost': manager,
      'manager': manager,
      'sections': [
        {'id': 'one', 'name': 'Flames', 'color': '#f25561', 'field': 'model', 'value': 'Remix'},
      ],
      'entries': [
        {
          'id': 'posted',
          'glove': 'Lime Light',
          'model': 'Remix',
          'knife': 'Hot Rod',
          'color': '#f25561',
          'price': 2275,
          'canEdit': manager,
        },
      ],
    };
  }

  @override
  Future<List<_Row>> comboItems(String channel, String field, String query) async => [
    {'model': '', 'skin': 'Full Combo'},
  ];
  @override
  Future<void> saveCombo(String channel, String? id, _Row body) async {
    saved = body;
  }
}

class _Chat extends Fake with ChangeNotifier implements ChannelChat {
  @override
  String get channelId => 'combos';
}

void main() {
  setUpAll(() async {
    // The browser test runner doesn't serve the app's font assets.
    if (kIsWeb) return;
    await (FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf')))
        .load();
  });

  test('cutout uploads preserve market detail while bounding dimensions and pixel count', () async {
    for (final (width, height, expected) in [
      (2048, 1149, (2048, 1149)),
      (2400, 300, (2048, 256)),
      (180, 1600, (180, 1600)),
      (1600, 1600, (1536, 1536)),
      (105, 87, (105, 87)),
    ]) {
      // Let the engine encode large fixtures. A per-pixel Dart PNG encoder
      // takes longer than the browser test timeout in debug mode.
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff97a5b6), BlendMode.src);
      final picture = recorder.endRecording();
      final source = await picture.toImage(width, height);
      picture.dispose();
      final png = await source.toByteData(format: ui.ImageByteFormat.png);
      source.dispose();
      final image = await decodeComboImage(png!.buffer.asUint8List());
      try {
        expect((image.width, image.height), expected);
      } finally {
        image.dispose();
      }
    }
  });

  testWidgets('a phone fits a read-only gallery and filters without showing posting controls', (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _Api()..manager = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: ComboView(api, _Chat())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('New section'), findsNothing);
    expect(find.byTooltip('Add combo'), findsNothing);
    expect(find.text('2275 credits'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Flames'));
    await tester.pumpAndSettle();
    expect(api.filters!['section'], 'one');
    await tester.tap(find.text('Lime Light'));
    await tester.pumpAndSettle();
    expect(find.text('Combo details'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Display options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All possible pairs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(api.filters!['pairs'], '1');
    await tester.tap(find.byTooltip('Go to page'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '1684');
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(api.filters!['offset'], '40392');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new post uses a shared item, color and total price, without resending art', (tester) async {
    final api = _Api();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: ComboView(api, _Chat())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flames'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add combo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose an existing item').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full Combo'));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(2), 'Wrapped');
    await tester.enterText(fields.at(3), '4937');
    await tester.ensureVisible(find.byTooltip('Gold'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Gold'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.saved, {'model': 'Remix', 'glove': 'Full Combo', 'knife': 'Wrapped', 'price': 4937, 'color': '#e9b738'});
    expect(tester.takeException(), isNull);
  });

  for (final grid in [false, true]) {
    testWidgets('trimmed transparent PNG export from ${grid ? "a selected market card" : "a single item"}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final source = img.Image(width: 160, height: 140);
      final background = grid ? img.ColorRgb8(29, 36, 41) : img.ColorRgb8(125, 132, 147);
      img.fill(source, color: background);
      img.fillRect(source, x1: 35, y1: 45, x2: 124, y2: 84, color: img.ColorRgb8(32, 220, 75));
      final blend = grid ? img.ColorRgb8(31, 128, 58) : img.ColorRgb8(79, 176, 111);
      img.fillRect(source, x1: 35, y1: 52, x2: 35, y2: 78, color: blend);
      img.fillRect(source, x1: 91, y1: 58, x2: 108, y2: 72, color: background);
      final market = img.Image(width: 354, height: 160);
      if (grid) {
        img.fill(market, color: img.ColorRgb8(147, 170, 182));
        img.fillRect(market, x1: 10, y1: 10, x2: 169, y2: 149, color: background);
        img.fillRect(market, x1: 30, y1: 66, x2: 117, y2: 86, color: img.ColorRgb8(255, 60, 30));
        img.compositeImage(market, source, dstX: 182, dstY: 10);
      }
      final bytes = img.encodePng(grid ? market : source);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Builder(
            builder: (c) {
              context = c;
              return const Scaffold();
            },
          ),
        ),
      );
      final result = Completer<OutgoingPicture?>();
      await tester.runAsync(() async {
        unawaited(cutoutEditor(context, bytes).then(result.complete, onError: result.completeError));
      });
      if (grid) {
        final tile = find.bySemanticsLabel('Marketplace item 2');
        for (int i = 0; i < 100 && tile.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
      }
      for (int i = 0; i < 100 && find.text('Use PNG').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Use PNG'), findsOneWidget);
      expect(find.byTooltip('Save PNG to device'), findsOneWidget);
      if (grid) {
        await tester.tap(find.text('Zoom & move'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Erase'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(InteractiveViewer), const Offset(24, 7));
        await tester.pumpAndSettle();
        expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo)).onPressed, isNotNull);
        await tester.tap(find.byTooltip('Undo'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Use PNG'));
      for (int i = 0; i < 100 && !result.isCompleted; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pumpAndSettle();
      }
      expect(result.isCompleted, isTrue);
      final png = (await result.future)!;
      expect(png.type, 'image/png');
      expect((png.width, png.height), (94, 44));
      final decoded = img.decodePng(png.bytes)!;
      expect(decoded.getPixel(0, 0).a, 0);
      expect(decoded.getPixel(66, 22).a, 0);
      expect(decoded.getPixel(21, 22).a, 255);
      expect(decoded.getPixel(21, 22).g, 220);
      final edge = decoded.getPixel(2, 22);
      expect(edge.a, inInclusiveRange(120, 136));
      expect(edge.g, closeTo(220, 2), reason: 'edge should retain glove color without a dark or gray halo');
    });
  }
}
