import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/proxies/card.dart';
import 'package:fl_clash/views/proxies/tree.dart';
import 'package:fl_clash/views/views.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  test('buildProxyTree builds hierarchy and breaks cycles', () {
    final groups = [
      const Group(
        name: 'PROXY',
        type: GroupType.Fallback,
        hidden: false,
        all: [
          Proxy(name: 'Providers', type: 'Selector'),
          Proxy(name: 'DIRECT', type: 'Direct'),
        ],
      ),
      const Group(
        name: 'Providers',
        type: GroupType.Selector,
        hidden: false,
        all: [
          Proxy(name: 'BlancVPN', type: 'Selector'),
          Proxy(name: 'PROXY', type: 'Fallback'),
        ],
      ),
      const Group(
        name: 'BlancVPN',
        type: GroupType.Selector,
        hidden: false,
        all: [
          Proxy(name: 'DE-1', type: 'Vless'),
          Proxy(name: 'NL-1', type: 'Vless'),
        ],
      ),
    ];

    final roots = buildProxyTree(groups);
    expect(roots.length, 1);
    expect(roots.first.group.name, 'PROXY');
    expect(roots.first.leafProxies.map((p) => p.name), ['DIRECT']);
    expect(roots.first.children.map((n) => n.group.name), ['Providers']);

    final providersNode = roots.first.children.first;
    expect(providersNode.depth, 1);
    expect(providersNode.children.map((n) => n.group.name), ['BlancVPN']);

    final blancNode = providersNode.children.first;
    expect(blancNode.depth, 2);
    expect(blancNode.children, isEmpty);
    expect(blancNode.leafProxies.map((p) => p.name), ['DE-1', 'NL-1']);
  });

  testWidgets(
    'ProxiesTreeView expands nested groups on narrow and wide sizes',
    (tester) async {
      for (final size in [const Size(360, 800), const Size(1200, 900)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final profile = Profile.normal().copyWith(
          currentGroupName: 'PROXY',
          selectedMap: {
            'PROXY': 'Providers',
            'Providers': 'BlancVPN',
            'BlancVPN': 'DE-1',
          },
        );
        final groups = [
          const Group(
            name: 'PROXY',
            type: GroupType.Fallback,
            hidden: false,
            all: [Proxy(name: 'Providers', type: 'Selector')],
          ),
          const Group(
            name: 'Providers',
            type: GroupType.Selector,
            hidden: false,
            all: [Proxy(name: 'BlancVPN', type: 'Selector')],
          ),
          const Group(
            name: 'BlancVPN',
            type: GroupType.Selector,
            hidden: false,
            all: [
              Proxy(name: 'DE-1', type: 'Vless'),
              Proxy(name: 'NL-1', type: 'Vless'),
            ],
          ),
        ];
        final container = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            profilesProvider.overrideWith(() => TestProfiles([profile])),
            currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
            currentGroupsStateProvider.overrideWithValue(
              GroupsState(value: groups),
            ),
            groupsProvider.overrideWithValue(groups),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container.read(viewSizeProvider.notifier).update((_) => size);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(child: ProxiesView()),
          ),
        );
        container
            .read(proxiesStyleSettingProvider.notifier)
            .update((state) => state.copyWith(type: ProxiesType.tree));
        await tester.pumpAndSettle();

        const providersKey = ValueKey('header:PROXY\u0000Providers');
        const blancKey = ValueKey('header:PROXY\u0000Providers\u0000BlancVPN');
        expect(find.byKey(const ValueKey('header:PROXY')), findsOneWidget);
        expect(find.byKey(providersKey), findsOneWidget);
        expect(find.byKey(blancKey), findsNothing);

        await tester.tap(find.byKey(providersKey));
        await tester.pumpAndSettle();
        expect(find.byKey(blancKey), findsOneWidget);

        await tester.tap(find.byKey(blancKey));
        await tester.pumpAndSettle();
        expect(find.byType(ProxyCard), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('ProxiesTreeView moves leading emoji from group name to icon', (
    tester,
  ) async {
    final profile = Profile.normal().copyWith(currentGroupName: '🇺🇸 США');
    const group = Group(
      name: '🇺🇸 США',
      type: GroupType.URLTest,
      hidden: false,
      all: [Proxy(name: 'US-1', type: 'Vless')],
    );
    final container = ProviderContainer(
      overrides: [
        initProvider.overrideWithBuild((_, _) => true),
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        currentGroupsStateProvider.overrideWithValue(
          const GroupsState(value: [group]),
        ),
        groupsProvider.overrideWithValue(const [group]),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProxiesView()),
      ),
    );
    container
        .read(proxiesStyleSettingProvider.notifier)
        .update((state) => state.copyWith(type: ProxiesType.tree));
    await tester.pumpAndSettle();

    expect(find.text('🇺🇸'), findsOneWidget);
    expect(find.text('США'), findsOneWidget);
    expect(find.text('🇺🇸 США'), findsNothing);
  });
}
