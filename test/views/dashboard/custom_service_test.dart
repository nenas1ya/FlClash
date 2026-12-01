import 'dart:async';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/ip_quality.dart';
import 'package:fl_clash/providers/route_state.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/widgets/service_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/host_scaffold.dart';
import '../../helpers/test_app.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

ServiceCheckItem _item(
  String name,
  ServiceProbeStatus status, {
  int delay = 0,
}) => ServiceCheckItem(
  name: name,
  status: status.id,
  delay: delay,
  checkedAt: 1700000000000,
  coreEpoch: 1,
  routeVersion: 1,
);

void main() {
  setUpAll(() {
    registerFallbackValue(const ServiceCheckParams(timeout: 0));
    registerFallbackValue(const OutboundIpParams(timeout: 0));
  });

  late _MockCore core;

  setUp(() => core = _MockCore());

  void answer(
    FutureOr<List<ServiceCheckItem>> Function(ServiceCheckParams params) check,
  ) {
    when(() => core.serviceCheck(any())).thenAnswer(
      (invocation) async =>
          check(invocation.positionalArguments.single as ServiceCheckParams),
    );
  }

  Widget app({AppSettingProps settings = const AppSettingProps()}) {
    when(
      () => core.outboundIp(any()),
    ).thenAnswer((_) => Completer<OutboundIpResult>().future);
    return TestApp(
      locale: const Locale('en'),
      overrides: [
        viewSizeProvider.overrideWithBuild((_, _) => const Size(400, 800)),
        appSettingProvider.overrideWithBuild((_, _) => settings),
        runTimeProvider.overrideWithBuild((_, _) => 1),
        routeTrackerProvider.overrideWithBuild(
          (ref, _) => RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            hostEpoch: 1,
            proxied: ref.watch(isStartProvider),
            synced: true,
            live: true,
          ),
        ),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ipQualityProvider.overrideWith((_, _) => Completer<IpQuality>().future),
      ],
      child: const HostScaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            child: DashboardDensityScope(
              density: DashboardDensity.mobile,
              scale: 1,
              child: ServiceStatusCard(),
            ),
          ),
        ),
      ),
    );
  }

  AppSettingProps settingsOf(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(ServiceStatusCard)),
  ).read(appSettingProvider);

  Future<void> openManage(WidgetTester tester) async {
    await tester.tap(find.byType(ServiceStatusCard));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Manage services'));
    await tester.pumpAndSettle();
  }

  testWidgets('adds, edits, and deletes a custom service', (tester) async {
    answer((params) {
      return [
        for (final name in params.names)
          _item(name, ServiceProbeStatus.available, delay: 55),
      ];
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await openManage(tester);

    await tester.tap(find.byTooltip('Add service'));
    await tester.pumpAndSettle();
    expect(find.text('Add service'), findsOneWidget);

    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Name'), findsWidgets);

    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'Cursor');
    await tester.enterText(fields.at(1), 'https://cursor.com');
    await tester.tap(find.text('Ignore SSL errors'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();

    final created = settingsOf(tester).customServices.single;
    expect(created.name, 'Cursor');
    expect(created.url, 'https://cursor.com');
    expect(created.insecure, isTrue);
    expect(created.script, isEmpty);

    final manageScrollable = find.descendant(
      of: find.byType(ServiceManageView),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Cursor'),
      200,
      scrollable: manageScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('https://cursor.com'), findsOneWidget);

    await tester.tap(find.text('Cursor'));
    await tester.pumpAndSettle();
    expect(find.text('Edit service'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(settingsOf(tester).customServices, isEmpty);
    expect(find.text('Cursor'), findsNothing);
  });

  testWidgets('custom service badge uses globe icon on dashboard', (
    tester,
  ) async {
    answer(
      (params) => [
        for (final name in params.names)
          _item(
            name,
            ServiceProbeStatus.available,
            delay: name == 'custom:1' ? 42 : 99,
          ),
      ],
    );
    await tester.pumpWidget(
      app(
        settings: const AppSettingProps(
          customServices: [
            CustomService(
              id: 'custom:1',
              name: 'MyService',
              url: 'https://example.com',
            ),
          ],
          serviceOrder: ['custom:1'],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('M'), findsOneWidget);
    expect(find.text('42 ms'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('extractFaviconCandidates prefers svg then png then fallback ico', () {
    const html = '''
      <html><head>
        <link rel="icon" type="image/png" href="/assets/fav.png">
        <link rel="icon" type="image/svg+xml" href="/assets/fav.svg">
      </head></html>
    ''';
    final candidates = extractFaviconCandidates(
      html,
      Uri.parse('https://new-gitlab.oits.su/users/sign_in'),
    );
    expect(
      candidates.first.toString(),
      'https://new-gitlab.oits.su/assets/fav.svg',
    );
    expect(
      candidates.map((u) => u.path),
      containsAllInOrder([
        '/assets/fav.svg',
        '/assets/fav.png',
        '/favicon.ico',
      ]),
    );
  });

  testWidgets('custom service renders fetched monochrome svg icon', (
    tester,
  ) async {
    clearServiceIconCache();
    customServiceIconLoader = (_) async => ServiceIconData(
      bytes: Uint8List.fromList(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect width="16" height="16"/></svg>'
            .codeUnits,
      ),
      isSvg: true,
      hasTransparency: true,
    );
    addTearDown(() {
      customServiceIconLoader = null;
      clearServiceIconCache();
    });

    answer(
      (params) => [
        for (final name in params.names)
          _item(
            name,
            ServiceProbeStatus.available,
            delay: name == 'custom:gl' ? 25 : 99,
          ),
      ],
    );
    await tester.pumpWidget(
      app(
        settings: const AppSettingProps(
          customServices: [
            CustomService(
              id: 'custom:gl',
              name: 'GitLab',
              url: 'https://new-gitlab.oits.su/',
            ),
          ],
          serviceOrder: ['custom:gl'],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('G'), findsNothing);
    expect(find.text('25 ms'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
