import 'dart:async';

import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class FailedServiceInfo {
  const FailedServiceInfo({
    required this.id,
    required this.label,
    required this.icon,
  });

  final String id;
  final String label;
  final String icon;
}

class ProxyServiceCheckState {
  const ProxyServiceCheckState({
    this.results = const {},
    this.checkingGroups = const {},
  });

  final Map<String, List<FailedServiceInfo>> results;
  final Set<String> checkingGroups;

  List<FailedServiceInfo> failuresOf(String proxyName) =>
      results[proxyName] ?? const [];

  bool isCheckingGroup(String groupName) => checkingGroups.contains(groupName);

  ProxyServiceCheckState copyWith({
    Map<String, List<FailedServiceInfo>>? results,
    Set<String>? checkingGroups,
  }) {
    return ProxyServiceCheckState(
      results: results ?? this.results,
      checkingGroups: checkingGroups ?? this.checkingGroups,
    );
  }
}

final proxyServiceCheckProvider =
    NotifierProvider<ProxyServiceCheckNotifier, ProxyServiceCheckState>(
      ProxyServiceCheckNotifier.new,
    );

class ProxyServiceCheckNotifier extends Notifier<ProxyServiceCheckState> {
  static const _nodeConcurrency = 3;

  @override
  ProxyServiceCheckState build() => const ProxyServiceCheckState();

  Future<void> checkGroup(String groupName) async {
    if (state.isCheckingGroup(groupName)) return;
    final allGroups = ref.read(groupsProvider);
    final group = allGroups.getGroup(groupName);
    if (group == null) return;

    final leafNames = _collectLeafProxyNames(group, allGroups);
    if (leafNames.isEmpty) return;

    final rawTargets = ref.read(enabledServiceTargetsProvider);
    final targets = [
      for (final item in rawTargets) ?ServiceTarget.byId(item.id),
    ];
    if (targets.isEmpty) return;

    state = state.copyWith(
      checkingGroups: {...state.checkingGroups, groupName},
    );

    try {
      final core = ref.read(coreHandlerProvider);
      var cursor = 0;
      Future<void> worker() async {
        while (cursor < leafNames.length) {
          final nodeName = leafNames[cursor++];
          final checks = await checkServices(
            core,
            proxyName: nodeName,
            targets: targets,
          );
          final failed = [
            for (final target in targets)
              if (checks[target]?.status != ServiceProbeStatus.available)
                FailedServiceInfo(
                  id: target.id,
                  label: target.label,
                  icon: target.icon,
                ),
          ];
          state = state.copyWith(results: {...state.results, nodeName: failed});
        }
      }

      final workers = List.generate(
        leafNames.length < _nodeConcurrency
            ? leafNames.length
            : _nodeConcurrency,
        (_) => worker(),
      );
      await Future.wait(workers);
    } finally {
      state = state.copyWith(
        checkingGroups: {
          for (final g in state.checkingGroups)
            if (g != groupName) g,
        },
      );
    }
  }

  List<String> _collectLeafProxyNames(Group root, List<Group> allGroups) {
    final groupByName = {for (final g in allGroups) g.name: g};
    final visitedGroups = <String>{};
    final seenProxies = <String>{};
    final leaves = <String>[];

    void walk(Group group) {
      if (!visitedGroups.add(group.name)) return;
      for (final proxy in group.all) {
        final subGroup = groupByName[proxy.name];
        if (subGroup != null) {
          walk(subGroup);
        } else if (seenProxies.add(proxy.name)) {
          leaves.add(proxy.name);
        }
      }
    }

    walk(root);
    return leaves;
  }
}
