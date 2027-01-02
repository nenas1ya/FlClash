import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/proxy_service_check.dart';
import 'package:fl_clash/ui/ui.dart' show AppBarActionButton, Scaffold;
import 'package:fl_clash/views/proxies/quick_routes.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

const _a = Proxy(name: 'A', type: 'ss', providerName: 'Shrimp');
const _b = Proxy(name: 'B', type: 'ss', providerName: 'Tars');
const _country = Proxy(name: '🇺🇸 США', type: 'URLTest');
const _provider = Proxy(name: 'Provider', type: 'Selector');
const _main = Proxy(name: 'PROXY', type: 'Selector');

List<Group> _profile({bool enabled = true}) => [
  Group(
    type: GroupType.Selector,
    name: 'PROXY',

    now: _country.name,
    all: const [_country, _provider],
  ),
  for (final name in ['Gemini', 'ChatGPT', 'Spotify'])
    Group(
      type: GroupType.Selector,
      name: name,

      now: switch (name) {
        'Gemini' => 'REJECT',
        'Spotify' => 'PROXY',
        _ => 'B',
      },
      all: [
        if (enabled) _main,
        _country,
        _a,
        _b,
        const Proxy(name: 'REJECT', type: 'Reject'),
      ],
    ),
  Group(
    type: GroupType.URLTest,
    name: _country.name,
    now: 'A',
    all: const [_a],
  ),
  Group(
    type: GroupType.Selector,
    name: _provider.name,
    now: 'B',
    all: const [_a, _b],
  ),
];

class _Actions extends ProxiesAction {
  final changes = <String, String>{};
  @override
  void build() {}
  @override
  Future<bool> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    changes[groupName] = proxyName;
    return true;
  }

  @override
  Future<void> updateGroups() async {}
}

Widget _app(
  Widget child, {
  bool enabled = true,
  _Actions? actions,
  Locale locale = const Locale('en'),
}) => TestApp(
  locale: locale,
  overrides: [
    if (actions != null) proxiesActionProvider.overrideWith(() => actions),
    patchClashConfigProvider.overrideWithBuild(
      (_, _) => const PatchClashConfig(mode: Mode.rule),
    ),
    viewSizeProvider.overrideWithBuild((_, _) => const Size(390, 800)),
    selectedMapProvider.overrideWithValue(const {
      'Gemini': 'missing',
      'ChatGPT': 'A',
    }),
    groupsProvider.overrideWithValue(_profile(enabled: enabled)),
    groupCheckTargetsProvider('Gemini').overrideWithValue(const []),
    proxyServiceCheckProvider.overrideWithBuild(
      (_, _) => const ProxyServiceCheckState(),
    ),
  ],
  child: child,
);

void main() {
  test('provider and country labels find only selectable leaves', () {
    final groups = _profile();
    for (final route in groups.take(4)) {
      final nodes = routeNodes(route, groups);
      expect(nodes.map((n) => n.proxy.name), ['A', 'B']);
      for (final term in ['🇺🇸', 'сша', 'shrimp']) {
        expect(nodes.where((n) => n.search.contains(term)).single.proxy, _a);
      }
      expect(nodes.last.search, contains('tars'));
    }
  });
  testWidgets('main picks the provider leaf before switching the selector', (
    tester,
  ) async {
    final actions = _Actions();
    await tester.pumpWidget(
      _app(const RoutePicker(group: 'PROXY', manual: true), actions: actions),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shrimp'));
    await tester.pumpAndSettle();
    expect(actions.changes.keys, ['Provider', 'PROXY']);
    expect(actions.changes, {'Provider': 'A', 'PROXY': 'Provider'});
  });
  test('a service must share the main selector and a country', () {
    final groups = _profile();
    expect(hasQuickRoutes(groups), isTrue);
    expect(hasQuickRoutes(_profile(enabled: false)), isFalse);
    expect(groups.getGroup('Provider')!.getCurrentSelectedName('A'), 'A');
  });
  testWidgets('four rows show the active exit, inheritance and a missing pin', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const QuickRoutesSheet()));
    await tester.pumpAndSettle();
    expect(find.text('Main'), findsOneWidget);
    expect(find.text('Use main route · A', findRichText: true), findsOneWidget);
    expect(
      find.text('Node missing · missing → REJECT', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Manual · B', findRichText: true), findsOneWidget);
    expect(find.text('All groups'), findsOneWidget);
  });
  testWidgets('Russian Main follows the PROXY selector', (tester) async {
    final actions = _Actions();
    await tester.pumpWidget(
      _app(
        const RoutePicker(group: 'Gemini'),
        actions: actions,
        locale: const Locale('ru'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main', findRichText: true));
    await tester.pumpAndSettle();
    expect(actions.changes, {'Gemini': 'PROXY'});
  });
  testWidgets('unrelated profiles do not offer quick routes', (tester) async {
    await tester.pumpWidget(_app(const QuickRoutesSheet(), enabled: false));
    await tester.pumpAndSettle();
    expect(find.text('Main'), findsNothing);
  });
  testWidgets('the manual list opens on demand and excludes pseudo nodes', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const RoutePicker(group: 'Gemini')));
    await tester.pumpAndSettle();
    expect(find.text('Shrimp'), findsNothing);
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    expect(find.text('Shrimp'), findsOneWidget);
    expect(find.text('Tars'), findsOneWidget);
    expect(find.text('REJECT', findRichText: true), findsNothing);
  });

  testWidgets(
    'a filtered manual choice targets only the service then returns to routes',
    (tester) async {
      final actions = _Actions();
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) =>
                AppBarActionButton(data: quickRoutesAction(context)),
          ),
          actions: actions,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AppBarActionButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gemini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manual'));
      await tester.pumpAndSettle();
      final page = find.byType(Scaffold).last;
      tester.widget<Scaffold>(page).searchState!.onSearch('🇺🇸 shrimp');
      await tester.pumpAndSettle();
      expect(find.text('Tars'), findsNothing);
      await tester.tap(find.text('Shrimp'));
      await tester.pumpAndSettle();
      expect(actions.changes, {'Gemini': 'A'});
      expect(find.text('All groups'), findsOneWidget);
    },
  );
}
