import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/incoming_links.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/app_links.dart';
import 'package:destinova/ui/custom_emoji.dart' show ServerAvatar;
import 'package:destinova/ui/server_banner.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_active.dart' show windowShown;
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Api {
  _Api() : super('https://example.test/voice', token: 'test');
  final requests = <String>[];
  int? failure;
  String? relationship;
  String? icon, inviteBanner;
  Completer<InviteInfo>? pending;

  @override
  Future<InviteInfo> inviteInfo(String code) async {
    requests.add(code);
    if (failure != null) throw ApiException(failure!, 'Offline');
    if (pending != null) return pending!.future;
    return _invite(code, icon: icon, banner: inviteBanner);
  }

  @override
  Future<Uint8List?> groupIcon(String groupId, String version) async => null;

  @override
  Future<(User, String?)> friendLinkInfo(String code) async {
    requests.add(code);
    return (User('ana', 'Ana#0001'), relationship);
  }
}

InviteInfo _invite(String code, {String? icon, String? banner}) => InviteInfo(
  groupId: 'group',
  name: 'Gaming community $code',
  members: 8,
  joined: false,
  code: code,
  icon: icon,
  banner: banner,
);

class _State extends Fake implements AppState {
  @override
  final _Api api = _Api();
  @override
  final groups = <GroupSummary>[];
  @override
  User? user = User('me', 'me#0001');
}

typedef _Link = ({bool invite, String code});

Future<void> _card(WidgetTester tester, _State state, _Link link, {double scale = 1, double width = 392}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: AppScope(
        state: state,
        child: Scaffold(
          body: SizedBox(
            width: width,
            child: AppLinkCard(state: state, link: link, bare: true),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  test('phone routes, Windows links and full URLs support query strings and trailing slashes', () {
    for (final url in [
      '/invite/AB-cd/',
      'destinova://invite/AB-cd?x=5',
      'https://destinovacall.com/invite/AB-cd#chat',
      'https://test.destinovacall.com/invite/AB-cd/',
    ]) {
      expect(appLinkParts(url), ('invite', 'AB-cd'), reason: url);
    }
    expect(appLinkParts('destinova-test://add/Friends1'), ('add', 'Friends1'));
    final api = _Api();
    expect(appLinkOf(inviteLinkOf(api, 'LinkCode'), api), (invite: true, code: 'LinkCode'));
    expect(appLinkOf('${friendLinkOf(api, 'UserCode')}/?via=phone', api), (invite: false, code: 'UserCode'));
    expect(appLinkOf('https://www.destinovacall.com/add/UserCode', api), (invite: false, code: 'UserCode'));
    expect(appLinkOf('destinovacall.com/invite/LinkCode', api), (invite: true, code: 'LinkCode'));
    expect(appLinkOf('example.test/voice/invite/LinkCode', api), (invite: true, code: 'LinkCode'));
    expect(appLinkOf('example.test:8090/add/UserCode', Api('http://example.test:8090')), (
      invite: false,
      code: 'UserCode',
    ));
  });

  test('three-character custom invites open in chat and through app links', () {
    const url = 'https://destinovacall.com/invite/COM';
    final api = _Api();
    expect(isLoneAppLink(url, api), isTrue);
    expect(appLinkOf(url, api), (invite: true, code: 'COM'));
    expect(appLinkParts('/invite/a12'), ('invite', 'a12'));
    expect(appLinkParts('destinova://invite/COM'), ('invite', 'COM'));
  });

  test('short invite links (…/CODE) are invites, the site’s own pages are not', () {
    final api = _Api();
    expect(inviteLinkOf(api, 'LINKCODE'), '${api.baseUrl}/LINKCODE');
    for (final url in ['https://destinovacall.com/COM', 'destinovacall.com/com/', 'https://www.destinovacall.com/COM?x=1']) {
      expect(appLinkOf(url, api)?.invite, isTrue, reason: url);
    }
    expect(appLinkParts('/ABCD2345'), ('invite', 'ABCD2345'));
    // A code that is also a page keeps the long link.
    expect(inviteLinkOf(api, 'SHOP'), '${api.baseUrl}/invite/SHOP');
    expect(appLinkOf(inviteLinkOf(api, 'SHOP'), api), (invite: true, code: 'SHOP'));
    for (final url in [
      'https://destinovacall.com',
      'https://destinovacall.com/app',
      'https://destinovacall.com/Shop',
      'https://destinovacall.com/invite',
      'https://destinovacall.com/site.css',
      'https://destinovacall.com/spotify-auth',
      'https://destinovacall.com/ab',
      'https://other.example.com/ABCD2345',
      'ABCD2345',
      'destinova://ABCD2345',
      '//ABCD2345',
    ]) {
      expect(appLinkParts(url), isNull, reason: url);
      expect(appLinkOf(url, api), isNull, reason: url);
    }
  });

  test('malformed and unrelated URLs do not become app links', () {
    final api = _Api();
    for (final url in [
      'https://destinovacall.com/invite/%FF',
      'https://destinovacall.com/invite/too%2Fmany',
      'https://destinovacall.com/other/invite/CodeHere',
      'https://destinovacall.com/invite/ab',
      'https://destinovacall.com/invite/a-b',
      'https://destinovacall.com/add/abc',
      'https://other.example.com/invite/CodeHere',
      'https://person@destinovacall.com/add/UserCode',
      'https://destinowww.vacall.com/add/UserCode',
      'ftp://destinovacall.com/add/UserCode',
      'https://destinovacall.com:8111/invite/LinkCode',
      'stranger.example.test/invite/LinkCode',
      'example.test/other/invite/LinkCode',
      'other.example.com@destinovacall.com/add/UserCode',
      '//other.example.com/add/UserCode',
    ]) {
      expect(appLinkParts(url), isNull, reason: url);
      expect(appLinkOf(url, api), isNull, reason: url);
    }
  });

  test('a replaced server icon has a new URL in the HTTP cache', () async {
    final api = Api('https://icons.example.test', token: 'test');
    addTearDown(api.networkChanged);
    final icons = <String>[];
    await http.runWithClient(
      () async {
        await api.groupIcon('group', 'first');
        await api.groupIcon('group', 'second');
      },
      () => MockClient((req) async {
        if (req.url.path == '/api/probe') return http.Response('', 404);
        expect(req.url.path, '/api/groups/group/icon');
        icons.add(req.url.query);
        return http.Response('', 200);
      }),
    );
    expect(icons, ['v=first', 'v=second']);
  });

  testWidgets('reopening a posted invite checks the same code for new pictures', (tester) async {
    final state = _State();
    const link = (invite: true, code: 'PICTURES');
    await _card(tester, state, link);
    expect(tester.widget<ServerAvatar>(find.byType(ServerAvatar)).icon, isNull);
    expect(find.byType(ServerBanner), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    state.api.icon = 'icon1';
    state.api.inviteBanner = 'banner1';
    await _card(tester, state, link);
    expect(tester.widget<ServerAvatar>(find.byType(ServerAvatar)).icon, 'icon1');
    expect(tester.widget<ServerBanner>(find.byType(ServerBanner)).version, 'banner1');
    expect(state.api.requests, ['PICTURES', 'PICTURES']);
  });

  testWidgets('returning from settings refreshes the invite even if an earlier check is still pending', (tester) async {
    final state = _State();
    const link = (invite: true, code: 'SETTINGS');
    await _card(tester, state, link);
    final pending = state.api.pending = Completer<InviteInfo>();
    await tester.pump(const Duration(seconds: 30));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
    await tester.pumpAndSettle();
    state.api.pending = null;
    state.api.icon = 'changed';
    state.api.inviteBanner = 'changed';
    navigator.pop();
    await tester.pumpAndSettle();
    pending.complete(_invite(link.code));
    await tester.pumpAndSettle();
    expect(tester.widget<ServerAvatar>(find.byType(ServerAvatar)).icon, 'changed');
    expect(tester.widget<ServerBanner>(find.byType(ServerBanner)).version, 'changed');
    expect(state.api.requests, hasLength(3));
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('posted invites share refreshes and follow replacements and removals before joining', (tester) async {
    final state = _State();
    state.api.icon = 'old';
    state.api.inviteBanner = 'first';
    addTearDown(() => windowShown.value = true);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: Column(
              children: [
                AppLinkCard(state: state, link: (invite: true, code: 'SAME'), bare: true),
                AppLinkCard(state: state, link: (invite: true, code: 'same')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    void pictures(String? icon, String? banner) {
      expect(tester.widgetList<ServerAvatar>(find.byType(ServerAvatar)).map((w) => w.icon), [icon, icon]);
      expect(
        tester.widgetList<ServerBanner>(find.byType(ServerBanner)).map((w) => w.version),
        banner == null ? <String>[] : [banner, banner],
      );
    }

    pictures('old', 'first');
    expect(state.api.requests, hasLength(1));
    state.api.icon = 'new';
    state.api.inviteBanner = 'second';
    await tester.pump(const Duration(seconds: 30));
    pictures('new', 'second');
    expect(state.api.requests, hasLength(2));
    state.api.failure = 503;
    await tester.pump(const Duration(seconds: 30));
    pictures('new', 'second');
    expect(state.api.requests, hasLength(3));
    windowShown.value = false;
    state.api.failure = null;
    state.api.icon = state.api.inviteBanner = null;
    await tester.pump(const Duration(minutes: 2));
    expect(state.api.requests, hasLength(3));
    windowShown.value = true;
    await tester.pumpAndSettle();
    pictures(null, null);
    state.api.failure = 404;
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Invite link expired'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
    expect(state.api.requests, hasLength(5));
  });

  testWidgets('a temporary outage offers Retry while an expired invite asks for a new one', (tester) async {
    final state = _State();
    state.api.failure = 503;
    const link = (invite: true, code: 'OFFLINE');
    await _card(tester, state, link);
    expect(find.textContaining('expired'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    state.api.failure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Gaming community OFFLINE'), findsOneWidget);
    state.api.failure = 404;
    await _card(tester, state, (invite: true, code: 'MISSING'));
    expect(find.text('Invite link expired'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a late response cannot replace the link that a message was edited to', (tester) async {
    final state = _State();
    final pending = state.api.pending = Completer<InviteInfo>();
    await _card(tester, state, (invite: true, code: 'BEFORE'));
    state.api.pending = null;
    await _card(tester, state, (invite: true, code: 'AFTER'));
    pending.complete(_invite('BEFORE'));
    await tester.pumpAndSettle();
    expect(find.text('Gaming community AFTER'), findsOneWidget);
    expect(find.text('Gaming community BEFORE'), findsNothing);
  });

  testWidgets('an outgoing request is not offered again and never leaks into the next account', (tester) async {
    final state = _State();
    state.api.relationship = 'outgoing';
    const link = (invite: false, code: 'FRIENDS');
    await _card(tester, state, link);
    expect(find.text('Request sent'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    state.user = User('new', 'new#0001');
    state.api.token = 'new session';
    state.api.relationship = null;
    await _card(tester, state, link);
    expect(find.text('Add friend'), findsOneWidget);
    expect(state.api.requests, hasLength(2));
  });

  testWidgets('a narrow card and the confirmation both fit large phone text', (tester) async {
    tester.view.physicalSize = const Size(568, 280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State();
    await _card(tester, state, (invite: false, code: 'NARROW'), width: 215, scale: 1.6);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Add friend'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Not now'));
    await tester.pump();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Not now'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));
}
