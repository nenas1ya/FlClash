import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/proxies/service_checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

void main() {
  setUpAll(() => registerFallbackValue(const ServiceCheckParams(timeout: 0)));

  late _MockCore core;
  setUp(() => core = _MockCore());

  Widget sheet(int count) {
    return TestApp(
      locale: const Locale('en'),
      overrides: [
        viewSizeProvider.overrideWithBuild((_, _) => const Size(400, 800)),
        selectedMapProvider.overrideWithValue(const {}),
        groupsProvider.overrideWithValue([
          Group(
            name: 'Spotify',
            type: GroupType.Selector,
            all: List.generate(
              count,
              (i) => Proxy(name: 'Exit $i', type: 'ss'),
            ),
          ),
        ]),
        appSettingProvider.overrideWithBuild(
          (_, _) => const AppSettingProps(disabledServices: []),
        ),
        routeTrackerProvider.overrideWithBuild(
          (_, _) => const RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            synced: true,
            live: true,
            proxied: true,
          ),
        ),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
      child: const GroupChecksSheet(group: 'Spotify', initial: 'spotify'),
    );
  }

  testWidgets('empty group offers no scans', (tester) async {
    await tester.pumpWidget(sheet(0));
    await tester.pumpAndSettle();
    expect(find.byGlyph(AppGlyphs.bolt), findsNothing);
    verifyZeroInteractions(core);
  });

  testWidgets('shows region and delay, lets the user cancel a full pass', (
    tester,
  ) async {
    var count = 0;
    final gate = Completer<List<ServiceCheckItem>>();
    when(() => core.serviceCheck(any())).thenAnswer((_) async {
      if (++count > 3) return gate.future;
      return const [
        ServiceCheckItem(
          name: 'spotify',
          status: 'available',
          region: 'EG',
          delay: 32,
          chains: [],
          checkedAt: 1700000000000,
          coreEpoch: 1,
          routeVersion: 1,
        ),
      ];
    });
    await tester.pumpWidget(sheet(40));
    await tester.pumpAndSettle();
    await tester.tap(find.byGlyph(AppGlyphs.refresh));
    await tester.pumpAndSettle();
    expect(count, 3);
    expect(find.textContaining('EG · 32 ms'), findsNWidgets(3));
    await tester.tap(find.byGlyph(AppGlyphs.bolt));
    await tester.pumpAndSettle();
    expect(find.textContaining('0/40'), findsWidgets);
    await tester.tap(find.byGlyph(AppGlyphs.close).last);
    gate.complete([]);
    await tester.pumpAndSettle();
    expect(count, 6);
    expect(find.byGlyph(AppGlyphs.bolt), findsOneWidget);
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(find.text('Exit 0'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('RPC errors release the controls', (tester) async {
    when(() => core.serviceCheck(any())).thenThrow(Exception('offline'));
    await tester.pumpWidget(sheet(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byGlyph(AppGlyphs.refresh));
    await tester.pumpAndSettle();
    expect(find.text('Check failed'), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.refresh), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
