import 'dart:async';

import 'package:fl_clash/core/service_probe.dart';
import 'package:fl_clash/core/core.dart';
import '../helpers/core_mocks.dart';
import '../helpers/probe_dtos.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/proxy_service_check.dart';
import 'package:fl_clash/providers/route_state.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

ServiceItem _item(
  String name, {
  String status = 'available',
  String region = '',
}) => serviceItem(
  name,
  status: status,
  region: region,
  delay: 12,
  checkedAt: 1700000000000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CoreMocks core;
  late ProviderContainer container;
  late ProxyServiceCheckNotifier actions;
  late List<ServiceSweep> calls;
  const groups = [
    Group(
      type: GroupType.Selector,
      name: 'Spotify',
      now: 'EG',
      all: [
        Proxy(name: 'DIRECT', type: 'Direct'),
        Proxy(name: 'EG', type: 'URLTest'),
        Proxy(name: 'A', type: 'ss'),
        Proxy(name: 'D', type: 'ss'),
      ],
    ),
    Group(
      type: GroupType.URLTest,
      name: 'EG',
      now: 'B',
      all: [
        Proxy(name: 'A', type: 'ss'),
        Proxy(name: 'B', type: 'ss'),
        Proxy(name: 'C', type: 'ss'),
        Proxy(name: 'REJECT', type: 'Reject'),
        Proxy(name: 'skip', type: 'Pass'),
      ],
    ),
    Group(
      type: GroupType.Selector,
      name: 'Gemini',
      all: [Proxy(name: 'B', type: 'ss')],
    ),
    Group(
      type: GroupType.Selector,
      name: 'ChatGPT',
      all: [Proxy(name: 'B', type: 'ss')],
    ),
  ];

  ProxyServiceCheckState read() => container.read(proxyServiceCheckProvider);

  setUp(() {
    core = coreMocks();
    calls = [];
    stubCheckServices(core.api, (invocation) async {
      final params = invocation;
      calls.add(params);
      return [_item(params.names.single, region: 'EG')];
    });
    container = ProviderContainer(
      overrides: [
        routeTrackerProvider.overrideWithBuild(
          (_, _) => const RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            synced: true,
            live: true,
            proxied: true,
          ),
        ),
        selectedMapProvider.overrideWithValue(const {}),
        coreHandlerProvider.overrideWithValue(core.controller),
      ],
    );
    addTearDown(container.dispose);
    container.read(groupsProvider.notifier).update((_) => groups);
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(disabledServices: const []));
    actions = container.read(proxyServiceCheckProvider.notifier);
  });

  test(
    'a country selector supplies the expected region, a node flag does not',
    () {
      final list = container.read(groupsProvider.notifier);
      list.update(
        (_) => [
          groups.first.copyWith(
            now: '🇪🇬 Египет',
            all: const [
              Proxy(name: '🇪🇬 Египет', type: 'URLTest'),
              Proxy(name: '🇺🇸 manual', type: 'ss'),
            ],
          ),
          groups[1].copyWith(name: '🇪🇬 Египет'),
        ],
      );
      expect(container.read(checkRegionProvider('Spotify')), 'EG');
      list.update(
        (previous) => [
          previous.first.copyWith(now: '🇺🇸 manual'),
          previous.last,
        ],
      );
      expect(container.read(checkRegionProvider('Spotify')), isNull);
    },
  );

  test('a queued service is cancelled before it can take a slot', () async {
    final gate = Completer<List<ServiceItem>>();
    stubCheckServices(core.api, (invocation) {
      calls.add(invocation);
      return gate.future;
    });
    final first = actions.checkGroup('Spotify');
    final queued = actions.checkGroup('ChatGPT');
    await pumpEventQueue();
    expect(calls.length, 1);
    actions.cancelGroup('ChatGPT');
    gate.complete([_item('spotify')]);
    await Future.wait([first, queued]);
    expect(calls.length, 3);
    expect(read().isChecking('B', 'chatgpt'), isFalse);
    expect(read().results['B']!.containsKey('chatgpt'), isFalse);
  });

  test(
    'visits the active leaf first and skips duplicate, cyclic and pseudo nodes',
    () {
      final cyclic = groups[1].copyWith(
        all: [
          ...groups[1].all,
          const Proxy(name: 'Spotify', type: 'Selector'),
        ],
      );
      expect(checkCandidates('Spotify', [groups.first, cyclic], {}), [
        'B',
        'A',
        'C',
        'D',
      ]);
      expect(checkCandidates('Spotify', groups, {'Spotify': 'D'}).first, 'D');
    },
  );

  test(
    'checks one target through three explicit exits and retains independent results',
    () async {
      await actions.checkGroup('Spotify');
      expect(calls.map((p) => p.proxy), ['B', 'A', 'C']);
      expect(calls.every((p) => p.names.single == 'spotify'), isTrue);
      final result = read().results['B']!['spotify']!;
      expect(result.check.delay, 12);
      expect(result.matchesRegion('eg'), isTrue);
      expect(result.matchesRegion('US'), isFalse);
      expect(result.check.coreEpoch, 1);
      expect(result.check.routeVersion, 1);
      expect(result.check.checkedAt, isNotNull);
      await actions.checkGroup('Spotify');
      expect(calls.length, 3);
      await actions.checkGroup('Spotify', all: true);
      expect(calls.last.proxy, 'D');
      expect(calls.length, 4);
      await actions.checkGroup('Gemini');
      await actions.checkGroup('ChatGPT');
      expect(calls.length, 6);
      expect(read().results['B']!.keys, ['spotify', 'gemini', 'chatgpt']);
      expect(read().running, isEmpty);
      expect(read().pending, isEmpty);
      verify(
        () => core.api.checkServices(
          any(),
          any(),
          timeout: any(named: 'timeout'),
          guard: any(named: 'guard'),
        ),
      ).called(calls.length);
      verifyNoMoreInteractions(core.api);
    },
  );

  test(
    'disabled targets, unknown and empty selections cannot trigger a sweep',
    () async {
      container
          .read(appSettingProvider.notifier)
          .update((s) => s.copyWith(disabledServices: const ['gemini']));
      await actions.checkGroup('Gemini');
      await actions.checkGroup('Gemini', service: 'spotify');
      await actions.checkGroup('missing');
      await actions.checkGroup('EG');
      expect(calls, isEmpty);
      await actions.checkGroup('EG', service: 'chatgpt');
      expect(calls.map((p) => p.names.single), everyElement('chatgpt'));
      expect(calls.length, 3);
    },
  );

  test(
    'overlapping groups share probes and cancellation stops just one group',
    () async {
      final gate = Completer<List<ServiceItem>>();
      stubCheckServices(core.api, (invocation) {
        calls.add(invocation);
        return gate.future;
      });
      final first = actions.checkGroup('Spotify', all: true);
      final second = actions.checkGroup('EG', service: 'spotify');
      await pumpEventQueue();
      expect(calls.length, 1);
      expect(read().running['Spotify']?.total, 4);
      expect(read().isChecking('B', 'spotify'), isTrue);
      actions.cancelGroup('Spotify');
      expect(read().isCheckingGroup('Spotify'), isFalse);
      gate.complete([_item('spotify')]);
      await Future.wait([first, second]);
      expect(calls.length, 3);
      expect(read().results.length, 3);
      expect(read().pending, isEmpty);
    },
  );

  test('cancelled replies cannot overwrite a newer check', () async {
    final old = Completer<List<ServiceItem>>();
    stubCheckServices(core.api, (_) => old.future);
    final first = actions.checkGroup('Gemini');
    await pumpEventQueue();
    actions.cancelGroup('Gemini');
    expect(read().pending, isEmpty);
    stubCheckServices(core.api, (_) async => [_item('gemini')]);
    final current = actions.checkGroup('Gemini');
    old.complete([_item('gemini', status: 'blocked')]);
    await first;
    await current;
    expect(read().results['B']!['gemini']!.available, isTrue);
    expect(read().results['B']!.length, 1);
  });

  test(
    'network, profile and provider changes invalidate the cache and queued jobs',
    () async {
      await actions.checkGroup('Gemini');
      container.read(routeTrackerProvider.notifier).bumpHostEpoch();
      expect(read().results, isEmpty);
      await actions.checkGroup('Gemini');
      container.read(currentProfileIdProvider.notifier).value = 12;
      expect(read().results, isEmpty);
      final old = Completer<List<ServiceItem>>();
      stubCheckServices(core.api, (_) => old.future);
      final check = actions.checkGroup('Gemini');
      await pumpEventQueue();
      container
          .read(routeTrackerProvider.notifier)
          .applySnapshot(
            const RouteSnapshot(coreEpoch: 1, routeVersion: 2, running: true),
          );
      old.complete([_item('gemini')]);
      await check;
      expect(read().results, isEmpty);
      expect(read().running, isEmpty);
    },
  );

  test(
    'only transient failure retries and no failed result masks another service',
    () async {
      var count = 0;
      stubCheckServices(core.api, (invocation) async {
        final params = invocation;
        count++;
        return [
          _item(
            params.names.single,
            status: switch (params.names.single) {
              'gemini' => count == 1 ? 'failed' : 'available',
              'chatgpt' => 'timeout',
              _ => 'restricted',
            },
          ),
        ];
      });
      await actions.checkGroup('Gemini');
      expect(count, 2);
      await actions.checkGroup('ChatGPT');
      expect(count, 3);
      await actions.checkGroup('Spotify');
      expect(count, 6);
      expect(
        read().results['B']!.values
            .where((e) => !e.available)
            .map((e) => e.target.id),
        ['chatgpt', 'spotify'],
      );
      expect(
        read().results['B']!['chatgpt']!.check.status,
        ServiceProbeStatus.timeout,
      );
    },
  );
}
