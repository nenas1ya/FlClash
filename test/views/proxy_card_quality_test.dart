import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/ip_quality.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/proxies/card.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _TestOutboundIpProbe extends OutboundIpProbe {
  _TestOutboundIpProbe(this.entries);

  final Map<String, ProbeEntry<IpInfo>> entries;

  @override
  RoutedProbeState<String, IpInfo> build() {
    return RoutedProbeState(entries);
  }
}

void main() {
  testWidgets('ProxyCard shows quality dot with tooltip for known node IP', (
    tester,
  ) async {
    final profile = Profile.normal();
    const proxy = Proxy(name: 'US-1', type: 'Vless');
    const ip = '38.107.237.91';
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        outboundIpProbeProvider.overrideWith(
          () => _TestOutboundIpProbe({
            'US-1': const ProbeEntry(
              value: IpInfo(ip: ip, countryCode: 'US'),
              phase: ProbePhase.fresh,
            ),
          }),
        ),
        ipQualityProvider(ip).overrideWith(
          (_) async => const IpQuality(
            ip: ip,
            type: IpType.hosting,
            reports: [
              IpSourceReport(
                source: IpQualitySource.ipLocate,
                vpn: false,
                proxy: false,
                tor: false,
                abuser: false,
              ),
            ],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          child: Center(
            child: SizedBox(
              width: 220,
              child: ProxyCard(
                groupName: 'PROXY',
                testUrl: null,
                proxy: proxy,
                groupType: GroupType.Selector,
                type: ProxyCardType.standard,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tooltip = tester.widget<HoverTooltip>(
      find.byWidgetPredicate(
        (w) => w is HoverTooltip && w.message.contains('Normal'),
      ),
    );
    expect(tooltip.message, 'Quality Normal');
    expect(tester.takeException(), isNull);
  });
}
