import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/proxy_service_check.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

ServiceCheckItem _item(String name, {String status = 'available'}) =>
    ServiceCheckItem(
      name: name,
      status: status,
      delay: 12,
      chains: const [],
      checkedAt: 1700000000000,
      coreEpoch: 1,
      routeVersion: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => registerFallbackValue(const ServiceCheckParams(timeout: 0)));

  test('checkGroup records only failed services per leaf proxy', () async {
    final core = _MockCore();
    when(() => core.serviceCheck(any())).thenAnswer((invocation) async {
      final params =
          invocation.positionalArguments.single as ServiceCheckParams;
      if (params.proxyName == 'JP-01') {
        return [
          _item('google', status: 'available'),
          _item('claude', status: 'blocked'),
        ];
      }
      return [
        _item('google', status: 'available'),
        _item('claude', status: 'available'),
      ];
    });

    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);

    container
        .read(appSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            serviceOrder: const ['google', 'claude'],
            disabledServices: const [
              'github',
              'youtube',
              'chatgpt',
              'gemini',
              'netflix',
              'disney-plus',
              'prime-video',
              'spotify',
              'tiktok',
              'discord',
              'bilibili',
            ],
          ),
        );
    container
        .read(groupsProvider.notifier)
        .update(
          (_) => const [
            Group(
              type: GroupType.Selector,
              name: 'Proxy',
              all: [
                Proxy(name: 'Sub', type: 'URLTest'),
                Proxy(name: 'US-01', type: 'ss'),
              ],
            ),
            Group(
              type: GroupType.URLTest,
              name: 'Sub',
              all: [Proxy(name: 'JP-01', type: 'ss')],
            ),
          ],
        );

    await container
        .read(proxyServiceCheckProvider.notifier)
        .checkGroup('Proxy');

    final state = container.read(proxyServiceCheckProvider);
    expect(state.isCheckingGroup('Proxy'), isFalse);
    expect(state.failuresOf('US-01'), isEmpty);
    expect(state.failuresOf('JP-01').map((e) => e.id), ['claude']);
  });
}
