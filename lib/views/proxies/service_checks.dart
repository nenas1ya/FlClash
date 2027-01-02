import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/proxy_service_check.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/service_labels.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> showGroupChecks(
  BuildContext context,
  WidgetRef ref,
  String group,
) {
  final running = ref.read(proxyServiceCheckProvider).running[group];
  final options = ref.read(groupCheckTargetsProvider(group));
  final target = options
      .where((item) => item.id == (running?.service ?? dedicatedService(group)))
      .firstOrNull;
  if (target != null && running == null) {
    unawaited(ref.read(proxyServiceCheckProvider.notifier).checkGroup(group));
  }
  return showNestedSheet<void>(
    context,
    builder: (_) => GroupChecksSheet(group: group, initial: target?.id),
  );
}

class GroupChecksSheet extends ConsumerWidget {
  const GroupChecksSheet({super.key, required this.group, this.initial});

  final String group;
  final String? initial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(groupCheckTargetsProvider(group));
    final target = options.where((item) => item.id == initial).firstOrNull;
    final strings = context.appLocalizations;
    final progress = ref.watch(
      proxyServiceCheckProvider.select((s) => s.running[group]),
    );
    final actions = ref.read(proxyServiceCheckProvider.notifier);
    final nodes = ref.watch(groupCheckNodesProvider(group));
    final region = ref.watch(checkRegionProvider(group));
    final count = target == null ? options.length : nodes.length;
    return Scaffold(
      title: progress != null
          ? '${target?.label ?? group} · ${progress.done}/${progress.total}'
          : target == null || target.label == group
          ? group
          : '${target.label} · $group',
      iconActions: [
        if (progress != null)
          IconButtonData(
            glyph: AppGlyphs.close,
            tooltip: strings.cancel,
            onPressed: () => actions.cancelGroup(group),
          )
        else if (target != null && nodes.isNotEmpty) ...[
          IconButtonData(
            glyph: AppGlyphs.refresh,
            tooltip: strings.serviceQuickCheck,
            onPressed: () =>
                actions.checkGroup(group, service: target.id, refresh: true),
          ),
          IconButtonData(
            glyph: AppGlyphs.bolt,
            tooltip: strings.serviceCheckNodes,
            onPressed: () => actions.checkGroup(
              group,
              service: target.id,
              all: true,
              refresh: true,
            ),
          ),
        ],
      ],
      body: CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(height: context.contentTopPadding),
          ),
          if (count == 0 || nodes.isEmpty)
            SliverToBoxAdapter(child: Center(child: Text(strings.noData)))
          else
            SliverPadding(
              padding: context.listInsets.page(
                bottom: 16 + context.bottomInset,
              ),
              sliver: SliverPrismList(
                itemCount: count,
                itemBuilder: (context, index) {
                  return ItemPositionProvider(
                    position: ItemPosition.get(index, count),
                    child: target != null
                        ? _NodeStatus(
                            node: nodes[index],
                            service: target.id,
                            region: region,
                          )
                        : DecorationListItem(
                            title: Text(options[index].label),
                            onPressed:
                                progress != null &&
                                    progress.service != options[index].id
                                ? null
                                : () {
                                    final id = options[index].id;
                                    if (progress == null) {
                                      unawaited(
                                        actions.checkGroup(group, service: id),
                                      );
                                    }
                                    Navigator.of(context).push(
                                      PagedSheetRoute(
                                        builder: (_) => GroupChecksSheet(
                                          group: group,
                                          initial: id,
                                        ),
                                      ),
                                    );
                                  },
                          ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _NodeStatus extends ConsumerWidget {
  const _NodeStatus({
    required this.node,
    required this.service,
    required this.region,
  });

  final String node;
  final String service;
  final String? region;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (busy, result) = ref.watch(
      proxyServiceCheckProvider.select(
        (state) =>
            (state.isChecking(node, service), state.results[node]?[service]),
      ),
    );
    final strings = context.appLocalizations;
    final check = result?.check;
    final mismatch =
        region != null &&
        result != null &&
        result.available &&
        check?.region != null &&
        !result.matchesRegion(region!);
    final label = busy
        ? strings.loading
        : check == null
        ? strings.servicePending
        : [
            mismatch
                ? strings.serviceRegionMismatch
                : serviceStatusLabel(context, check.status),
            ?check.region,
            if (check.delay != null) '${check.delay} ms',
          ].join(' · ');
    return DecorationListItem(
      title: Text(node, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        label,
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(
              color: busy || check == null
                  ? context.colorScheme.onSurfaceVariant
                  : mismatch
                  ? context.colorScheme.warning
                  : serviceStatusColor(context, check.status),
            ),
      ),
    );
  }
}
