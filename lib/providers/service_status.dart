import 'package:fl_clash/common/task_pool.dart';
import 'package:fl_clash/common/mixin.dart';
import 'package:fl_clash/core/service_probe.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'config.dart';
import 'core.dart';
import 'route_state.dart';
import 'routed_probe.dart';

part 'generated/service_status.g.dart';

@Riverpod(keepAlive: true)
class ServiceStatus extends _$ServiceStatus
    with RoutedProbe<ServiceTarget, ServiceCheck> {
  @override
  RoutedProbeState<ServiceTarget, ServiceCheck> build() {
    // A new route supersedes probes still running on the previous one.
    ref.listen(
      routeTrackerProvider.select(
        (s) => (s.hostEpoch, s.coreEpoch, s.routeVersion, s.picks, s.proxied),
      ),
      (_, _) {
        _services.clear();
      },
    );
    return buildProbe();
  }

  // Concord cancels the previous check by service, even on another node.
  final _services = <ServiceTarget, TaskPool>{};
  final _nodes = TaskPool(3);

  Future<ServiceCheck?> checkNode(
    String name,
    String id, {
    required bool Function() active,
  }) => _nodes.run(() async {
    final target = ServiceTarget.byId(id);
    if (target == null || !active() || !ref.mounted) return null;
    return _check(target, name, active: active);
  });

  Future<ServiceCheck?> _check(
    ServiceTarget target,
    String proxy, {
    bool Function()? active,
  }) {
    final queue = _services.putIfAbsent(target, () => TaskPool(1));
    return queue.run(() async {
      if (!ref.mounted ||
          _services[target] != queue ||
          (active != null &&
              (!active() ||
                  !ref.read(enabledServiceTargetsProvider).contains(target)))) {
        return null;
      }
      final results = await checkServices(
        ref.read(coreHandlerProvider),
        proxyName: proxy,
        targets: [target],
      );
      return results[target];
    });
  }

  @override
  bool get recheckFailures => true;

  @override
  bool isFailure(ServiceCheck value) =>
      value.status == ServiceProbeStatus.timeout ||
      value.status == ServiceProbeStatus.failed;

  @override
  Future<Map<ServiceTarget, ProbeAnswer<ServiceCheck>>> probe(
    ServiceTarget target,
    RouteState route,
  ) async {
    final check = await _check(
      target,
      route.proxied ? routedOutbound : directOutbound,
    );
    return {
      if (check != null)
        target: ProbeAnswer(
          value: check,
          coreEpoch: check.coreEpoch,
          routeVersion: check.routeVersion,
          timedOut: check.status == ServiceProbeStatus.timeout,
        ),
    };
  }
}

/// How many of [enabledServiceTargets] the dashboard card has room for, which
/// its sheet marks as shown there.
@Riverpod(keepAlive: true)
class ShownServiceCount extends _$ShownServiceCount
    with AutoDisposeNotifierMixin {
  @override
  int build() => 2;
}

@riverpod
List<ServiceTarget> serviceTargets(Ref ref) {
  final order = ref.watch(
    appSettingProvider.select((state) => SelectValue(state.serviceOrder)),
  );
  return orderServiceTargets(order.value);
}

@riverpod
List<ServiceTarget> enabledServiceTargets(Ref ref) {
  final targets = ref.watch(serviceTargetsProvider);
  final disabled = ref.watch(
    appSettingProvider.select((state) => SelectValue(state.disabledServices)),
  );
  final enabled = [
    for (final target in targets)
      if (!disabled.value.contains(target.id)) target,
  ];
  return enabled.isEmpty ? targets : enabled;
}
