import 'dart:async';

import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef CheckTarget = ({String id, String label, String? icon});
typedef NodeServicePair = ({String node, String service});
typedef CheckProgress = ({int done, int total, String service});

String? dedicatedService(String group) {
  final id = group.trim().toLowerCase();
  return const {'spotify', 'chatgpt', 'gemini'}.contains(id) ? id : null;
}

final groupCheckNodesProvider = Provider.autoDispose
    .family<List<String>, String>(
      (ref, group) => checkCandidates(
        group,
        ref.watch(groupsProvider),
        ref.watch(selectedMapProvider),
      ),
    );

final checkRegionProvider = Provider.autoDispose.family<String?, String>((
  ref,
  group,
) {
  final selected = ref.watch(selectedProxyNameProvider(group));
  if (selected == null ||
      ref.watch(groupsProvider).getGroup(selected) == null) {
    return null;
  }
  final flag = selected.runes.take(2).toList();
  if (flag.length != 2 || flag.any((r) => r < 0x1f1e6 || r > 0x1f1ff)) {
    return null;
  }
  return String.fromCharCodes(flag.map((r) => r - 0x1f1e6 + 65));
});

final groupCheckTargetsProvider = Provider.autoDispose
    .family<List<CheckTarget>, String>((ref, group) {
      final dedicated = dedicatedService(group);
      final disabled = ref.watch(
        appSettingProvider.select((s) => s.disabledServices),
      );
      return [
        for (final entry in ref.watch(enabledServiceTargetsProvider))
          if ((dedicated == null || entry.id == dedicated) &&
              !disabled.contains(entry.id))
            (id: entry.id, label: entry.label, icon: entry.icon),
      ];
    });

const _skipTypes = {
  'direct',
  'reject',
  'rejectdrop',
  'pass',
  'passrule',
  'rematch',
  'compatible',
  'dns',
  'selector',
  'urltest',
  'fallback',
  'loadbalance',
  'relay',
};

List<String> checkCandidates(
  String name,
  List<Group> groups,
  Map<String, String> selections,
) {
  final seen = <String>{};
  final leaves = <String>{};
  void visit(Group group) {
    if (!seen.add(group.name)) return;
    final selected = group.getCurrentSelectedName(selections[group.name] ?? '');
    void add(Proxy node) {
      final child = groups.getGroup(node.name);
      if (child != null) {
        visit(child);
      } else if (node.name.isNotEmpty &&
          !const {
            'DIRECT',
            'REJECT',
            'REJECT-DROP',
            'PASS',
            'GLOBAL',
          }.contains(node.name) &&
          !_skipTypes.contains(node.type.toLowerCase())) {
        leaves.add(node.name);
      }
    }

    for (final node in group.all) {
      if (node.name == selected) add(node);
    }
    for (final node in group.all) {
      if (node.name != selected) add(node);
    }
  }

  final root = groups.getGroup(name);
  if (root != null) visit(root);
  return leaves.toList();
}

class NodeCheck {
  const NodeCheck(this.target, this.check, this.received);

  final CheckTarget target;
  final ServiceCheck check;
  final DateTime received;

  bool get available => check.status == ServiceProbeStatus.available;

  bool matchesRegion(String region) =>
      available && check.region?.toUpperCase() == region.toUpperCase();
}

class ProxyServiceCheckState {
  const ProxyServiceCheckState({
    this.results = const {},
    this.running = const {},
    this.pending = const {},
  });

  final Map<String, Map<String, NodeCheck>> results;
  final Map<String, CheckProgress> running;
  final Set<NodeServicePair> pending;

  bool isCheckingGroup(String group) => running.containsKey(group);
  bool isChecking(String node, String service) =>
      pending.contains((node: node, service: service));

  ProxyServiceCheckState copyWith({
    Map<String, Map<String, NodeCheck>>? results,
    Map<String, CheckProgress>? running,
    Set<NodeServicePair>? pending,
  }) => ProxyServiceCheckState(
    results: results ?? this.results,
    running: running ?? this.running,
    pending: pending ?? this.pending,
  );
}

final proxyServiceCheckProvider =
    NotifierProvider<ProxyServiceCheckNotifier, ProxyServiceCheckState>(
      ProxyServiceCheckNotifier.new,
    );

class _Flight {
  final owners = <Object>{};
  late final Future<void> done;
}

class ProxyServiceCheckNotifier extends Notifier<ProxyServiceCheckState> {
  static const _ttl = Duration(minutes: 30);
  final _runs = <String, Object>{};
  final _flights = <NodeServicePair, _Flight>{};
  Timer? _expiry;
  RouteTracker? _tracker;

  @override
  ProxyServiceCheckState build() {
    ref.onDispose(_clear);
    ref.listen(currentProfileIdProvider, (_, _) => _invalidate());
    ref.listen(enabledServiceTargetsProvider, (_, _) => _invalidate());
    ref.listen(routeTrackerProvider, (before, after) {
      if (before == null || (!before.synced && after.synced)) return;
      if (before.coreEpoch != after.coreEpoch ||
          before.hostEpoch != after.hostEpoch ||
          before.routeVersion != after.routeVersion ||
          before.synced != after.synced ||
          before.proxied != after.proxied) {
        _invalidate();
      }
    });
    return const ProxyServiceCheckState();
  }

  void _clear() {
    _expiry?.cancel();
    _expiry = null;
    _runs.clear();
    _flights.clear();
    _releaseIfIdle();
  }

  void _releaseIfIdle() {
    if (_runs.isNotEmpty || _expiry != null) return;
    _tracker?.detachDeferred();
    _tracker = null;
  }

  void _invalidate() {
    _clear();
    state = const ProxyServiceCheckState();
  }

  void _expire() {
    _expiry = null;
    final cutoff = DateTime.now().subtract(_ttl);
    DateTime? oldest;
    final kept = <String, Map<String, NodeCheck>>{};
    for (final node in state.results.entries) {
      for (final item in node.value.entries) {
        final time = item.value.received;
        if (!time.isAfter(cutoff)) continue;
        if (oldest == null || time.isBefore(oldest)) oldest = time;
        (kept[node.key] ??= {})[item.key] = item.value;
      }
    }
    state = state.copyWith(results: kept);
    if (oldest != null) {
      _expiry = Timer(oldest.difference(cutoff), _expire);
    }
    _releaseIfIdle();
  }

  void cancelGroup(String group) {
    final run = _runs.remove(group);
    if (run == null) return;
    _flights.removeWhere((_, flight) {
      flight.owners.remove(run);
      return flight.owners.isEmpty;
    });
    state = state.copyWith(
      running: {...state.running}..remove(group),
      pending: _flights.keys.toSet(),
    );
    _releaseIfIdle();
  }

  Future<void> checkGroup(
    String group, {
    String? service,
    bool all = false,
    bool refresh = false,
  }) async {
    if (_runs.containsKey(group)) return;
    final choices = ref.read(groupCheckTargetsProvider(group));
    final target = choices
        .where((t) => t.id == (service ?? dedicatedService(group)))
        .firstOrNull;
    if (target == null) return;
    final nodes = ref.read(groupCheckNodesProvider(group));
    final count = all || nodes.length < 3 ? nodes.length : 3;
    if (count == 0) return;
    if (_tracker == null) {
      final tracker = ref.read(routeTrackerProvider.notifier);
      tracker.attach();
      _tracker = tracker;
    }
    final run = _runs[group] = Object();
    var next = 0;
    var completed = 0;
    void publish() {
      state = state.copyWith(
        running: {
          ...state.running,
          group: (done: completed, total: count, service: target.id),
        },
      );
    }

    publish();
    Future<void> worker() async {
      while (_runs[group] == run && next < count) {
        final node = nodes[next++];
        final cached = state.results[node]?[target.id];
        if (refresh ||
            cached == null ||
            !cached.available ||
            DateTime.now().difference(cached.received) >= _ttl) {
          final key = (node: node, service: target.id);
          var flight = _flights[key];
          if (flight == null) {
            flight = _flights[key] = _Flight();
            flight.owners.add(run);
            flight.done = _check(key, target, flight);
          } else {
            flight.owners.add(run);
          }
          await flight.done;
        }
        if (_runs[group] != run) return;
        completed++;
        publish();
      }
    }

    try {
      await Future.wait(List.generate(count.clamp(1, 3), (_) => worker()));
    } finally {
      if (_runs[group] == run) cancelGroup(group);
    }
  }

  Future<void> _check(
    NodeServicePair key,
    CheckTarget target,
    _Flight flight,
  ) async {
    bool active() => ref.mounted && _flights[key] == flight;
    state = state.copyWith(pending: {...state.pending, key});
    try {
      final services = ref.read(serviceStatusProvider.notifier);
      ServiceCheck? check;
      for (var attempt = 0; attempt < 2 && active(); attempt++) {
        try {
          check = await services.checkNode(
            key.node,
            key.service,
            active: active,
          );
        } on Exception {
          if (!active()) return;
          final route = ref.read(routeTrackerProvider);
          check = ServiceCheck(
            ServiceProbeStatus.failed,
            coreEpoch: route.coreEpoch,
            routeVersion: route.routeVersion,
            checkedAt: DateTime.now(),
          );
        }
        // The core already retries timeouts once.
        if (check?.status != ServiceProbeStatus.failed) break;
      }
      if (!active() || check == null) return;
      final route = ref.read(routeTrackerProvider);
      if (route.synced &&
          (route.coreEpoch != check.coreEpoch ||
              route.routeVersion != check.routeVersion)) {
        ref.read(routeTrackerProvider.notifier).resync();
        return;
      }
      final result = NodeCheck(target, check, DateTime.now());
      state = state.copyWith(
        results: {
          ...state.results,
          key.node: {...?state.results[key.node], key.service: result},
        },
      );
      _expiry ??= Timer(_ttl, _expire);
    } finally {
      if (active()) {
        _flights.remove(key);
        state = state.copyWith(pending: _flights.keys.toSet());
      }
    }
  }
}
