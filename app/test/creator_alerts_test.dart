import 'package:destinova/api.dart';
import 'package:destinova/features.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://example.test');
  final saved = <CreatorAlert>[];

  @override
  Future<List<CreatorAlert>> creatorAlerts(String channelId) async => saved;

  @override
  Future<List<CreatorAlert>> saveCreatorAlert(String channelId, CreatorAlert alert) async {
    expect(channelId, 'destination');
    if (alert.source.isEmpty) throw ApiException(400, 'invalid');
    final item = CreatorAlert.fromJson({...alert.toJson(), 'id': alert.id ?? 'id-${saved.length}'});
    if (alert.id == null) {
      saved.add(item);
    } else {
      saved[saved.indexWhere((a) => a.id == alert.id)] = item;
    }
    return saved;
  }

  @override
  Future<List<CreatorAlert>> deleteCreatorAlert(String channelId, String id) async {
    saved.removeWhere((a) => a.id == id);
    return saved;
  }
}

void main() {
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<_Api> open(WidgetTester tester, {bool owner = true, String kind = 'text'}) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api);
    addTearDown(state.dispose);
    final group = Group(id: 'server', name: 'Group', isOwner: owner, inviteCode: 'code', rooms: [], members: []);
    final channel = TextChannel('destination', 'news', kind: kind);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () => channelMenu(context, state, group, channel), child: const Text('Open')),
          ),
        ),
      ),
    );
    await tap(tester, find.text('Open'));
    await tester.pump(const Duration(seconds: 1)); // Allow the initial headphone check to finish.
    return api;
  }

  tearDown(Features.clear);
  final option = find.text('YouTube & Twitch alerts');

  testWidgets('only owners with the feature see the channel option', (tester) async {
    await open(tester);
    expect(option, findsNothing);
    Features.take(['creator-alerts']);
    await tester.pumpAndSettle();
    expect(option, findsOneWidget);
    Features.clear();
    await tester.pumpAndSettle();
    expect(option, findsNothing);
  });
  testWidgets('channel managers cannot set up posts as the owner', (tester) async {
    Features.take(['creator-alerts']);
    await open(tester, owner: false);
    expect(option, findsNothing);
  });
  testWidgets('no alert settings in a tickets channel', (tester) async {
    Features.take(['creator-alerts']);
    await open(tester, kind: 'tickets');
    expect(option, findsNothing);
  });
  testWidgets('set up YouTube and Twitch, edit each type and remove one creator on a phone', (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Features.take(['creator-alerts']);
    final api = await open(tester, kind: 'announcement');
    await tap(tester, option);
    expect(find.text('Alerts in #news'), findsOneWidget);
    await tap(tester, find.text('Add creator'));
    expect(find.byType(TextField), findsNWidgets(4));
    await tester.enterText(find.byType(TextField).first, '@Cool');
    await tester.enterText(find.byKey(const ValueKey('videos')), 'See ');
    await tester.pumpAndSettle();
    await tap(tester, find.text('{url}'));
    expect(find.text('See {url}'), findsOneWidget);
    await tap(tester, find.text('Shorts'));
    await tap(tester, find.text('Save'));
    expect(api.saved.single.events['shorts']!.enabled, isFalse);
    expect(api.saved.single.events['videos']!.message, 'See {url}');
    await tap(tester, find.text('@Cool'));
    expect(find.text('See {url}'), findsOneWidget);
    await tap(tester, find.text('Videos'));
    await tap(tester, find.text('Live streams'));
    await tap(tester, find.text('Save'));
    expect(api.saved.single.events.values.every((event) => !event.enabled), isTrue);
    await tap(tester, find.text('Add creator'));
    await tap(tester, find.text('Twitch'));
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).first, 'Speedy');
    await tester.enterText(find.byKey(const ValueKey('live')), 'Live on {platform}');
    await tap(tester, find.text('Save'));
    expect(api.saved.last.events.keys, ['live']);
    expect(api.saved.last.events['live']!.message, 'Live on {platform}');
    await tap(tester, find.byIcon(Icons.delete_outline).first);
    await tap(tester, find.text('Delete'));
    expect(api.saved.single.source, 'Speedy');
    expect(tester.takeException(), isNull);
  });
}
