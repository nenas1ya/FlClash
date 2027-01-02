import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/widgets/selected_node.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  test('resolveSelectedNode follows nested groups and breaks cycles', () {
    final groups = [
      const Group(
        name: 'PROXY',
        type: GroupType.Selector,
        hidden: false,
        all: [Proxy(name: 'Countries', type: 'Selector')],
      ),
      const Group(
        name: 'Countries',
        type: GroupType.Selector,
        hidden: false,
        all: [Proxy(name: 'DE', type: 'URLTest')],
      ),
      const Group(
        name: 'DE',
        type: GroupType.URLTest,
        hidden: false,
        now: 'DE-1',
        all: [
          Proxy(name: 'DE-1', type: 'Vless', providerName: 'blanc'),
          Proxy(name: 'DE-2', type: 'Vless', providerName: 'blanc'),
        ],
      ),
    ];

    final info = resolveSelectedNode(
      mode: Mode.rule,
      groups: groups,
      selectedMap: {'PROXY': 'Countries', 'Countries': 'DE'},
    );
    expect(info, isNotNull);
    expect(info!.nodeName, 'DE-1');
    expect(info.proxy?.type, 'Vless');
    expect(info.proxy?.providerName, 'blanc');
    expect(info.group?.name, 'DE');
    expect(info.path, ['PROXY', 'Countries', 'DE']);
  });

  testWidgets('SelectedNodeCard renders resolved node, path, delay and stats', (
    tester,
  ) async {
    final profile = Profile.normal().copyWith(selectedMap: {'PROXY': 'DE'});
    const groups = [
      Group(
        name: 'PROXY',
        type: GroupType.Selector,
        hidden: false,
        all: [Proxy(name: 'DE', type: 'URLTest')],
      ),
      Group(
        name: 'DE',
        type: GroupType.URLTest,
        hidden: false,
        now: 'DE-Fast',
        testUrl: 'https://test.example/204',
        all: [
          Proxy(name: 'DE-Fast', type: 'Vless', providerName: 'blanc'),
          Proxy(name: 'DE-Backup', type: 'Vless', providerName: 'blanc'),
        ],
      ),
    ];

    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue(groups),
        delayDataSourceProvider.overrideWithBuild(
          (_, _) => const {
            'https://test.example/204': {'DE-Fast': 42},
          },
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          child: DashboardDensityScope(
            density: DashboardDensity.standard,
            scale: 1,
            child: SizedBox(width: 320, height: 180, child: SelectedNodeCard()),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('DE-Fast'), findsOneWidget);
    expect(find.text('PROXY › DE'), findsOneWidget);
    expect(find.text('Vless'), findsOneWidget);
    expect(find.text('42 ms'), findsOneWidget);
    expect(find.text('blanc'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
