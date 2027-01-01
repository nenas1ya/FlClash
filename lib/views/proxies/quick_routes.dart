import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/proxy_service_check.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/widgets/proxy_groups.dart';
import 'package:fl_clash/widgets/service_labels.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'service_checks.dart';

const _main = 'PROXY';
const _routes = [_main, 'Spotify', 'Gemini', 'ChatGPT'];

final quickRoutesEnabled = Provider.autoDispose<bool>((ref) {
  if (ref.watch(patchClashConfigProvider.select((s) => s.mode)) != Mode.rule ||
      !ref.watch(
        groupsProvider.select(
          (groups) => _routes.every(
            (name) => groups.getGroup(name)?.quickRoute == true,
          ),
        ),
      )) {
    return false;
  }
  final tracker = ref.read(routeTrackerProvider.notifier)..attach();
  ref.onDispose(tracker.detachDeferred);
  ref.listen(routeTrackerProvider, (before, after) {
    if (after.synced &&
        (before?.routeVersion != after.routeVersion ||
            before?.resumes != after.resumes ||
            before?.synced != true)) {
      ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
    }
  });
  return true;
});

IconButtonData quickRoutesAction(BuildContext context) => IconButtonData(
  glyph: AppGlyphs.split,
  tooltip: context.appLocalizations.quickRoutes,
  onPressed: () =>
      showNestedSheet<void>(context, builder: (_) => const QuickRoutesSheet()),
);

String _title(BuildContext context, String group) =>
    group == _main ? context.appLocalizations.mainRoute : group;

String _label(BuildContext context, String target) =>
    target == _main ? context.appLocalizations.followMain : target;

class QuickRoutesSheet extends ConsumerWidget {
  const QuickRoutesSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.appLocalizations;
    final enabled = ref.watch(quickRoutesEnabled);
    return Scaffold(
      title: strings.quickRoutes,
      body: _RouteList(
        count: enabled ? _routes.length + 1 : 0,
        builder: (context, index) {
          if (index == _routes.length) {
            return DecorationListItem(
              leading: const GlyphIcon(AppGlyphs.appsList),
              title: Text(strings.allRouteGroups),
              trailing: const GlyphIcon(AppGlyphs.chevronForward),
              onPressed: () => showProxiesSheet(context),
            );
          }
          return _RouteRow(group: _routes[index]);
        },
      ),
    );
  }
}

class _RouteRow extends ConsumerWidget {
  const _RouteRow({required this.group});
  final String group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.appLocalizations;
    final groups = ref.watch(groupsProvider);
    final pick = groups.getGroup(group)?.realNow ?? '';
    final exit = ref.watch(realSelectedProxyStateProvider(group)).proxyName;
    final saved = ref.watch(proxyNameProvider(group));
    final missing =
        pick == 'REJECT' && saved != null && saved.isNotEmpty && saved != pick;
    final service = ServiceTarget.byId(group.toLowerCase());
    final mode = groups.getGroup(pick) != null
        ? _label(context, pick)
        : strings.manualRoute;
    final status = service == null
        ? null
        : ref.watch(
            proxyServiceCheckProvider.select(
              (s) => s.results[exit]?[service.id],
            ),
          );
    final region = ref.watch(checkRegionProvider(group));
    final mismatch =
        region != null &&
        status != null &&
        status.available &&
        status.check.region != null &&
        !status.matchesRegion(region);
    final subtitle = missing
        ? '${strings.routeGone} · $saved'
        : [
            mode,
            exit,
            if (status != null) ...[
              mismatch
                  ? strings.serviceRegionMismatch
                  : serviceStatusLabel(context, status.check.status),
              ?status.check.region,
            ],
          ].join(' · ');
    return DecorationListItem(
      leading: service == null
          ? const GlyphIcon(AppGlyphs.language)
          : SvgPicture.asset(
              'assets/images/services/${service.icon}.svg',
              width: 22,
              height: 22,
              excludeFromSemantics: true,
              theme: SvgTheme(currentColor: context.colorScheme.onSurface),
            ),
      title: Text(_title(context, group)),
      subtitle: EmojiText(
        subtitle,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(
              color: missing || exit == 'REJECT'
                  ? context.colorScheme.error
                  : mismatch || status?.available == false
                  ? context.colorScheme.warning
                  : context.colorScheme.onSurfaceVariant,
            ),
      ),
      trailing: missing
          ? Text(strings.select)
          : const GlyphIcon(AppGlyphs.chevronForward),
      onPressed: () => Navigator.of(
        context,
      ).push(PagedSheetRoute(builder: (_) => RoutePicker(group: group))),
    );
  }
}

typedef RouteNode = ({Proxy proxy, String search});

List<RouteNode> routeNodes(Group route, List<Group> groups) {
  final labels = <String, Set<String>>{};
  final leaves = <String, Proxy>{};
  void add(Proxy node) {
    if (node.name.isEmpty ||
        groups.getGroup(node.name) != null ||
        reservedCustomProxyNames.contains(node.name) ||
        GroupTypeExtension.getGroupType(node.type) != null) {
      return;
    }
    leaves[node.name] = node;
  }

  for (final member in route.all) {
    final child = groups.getGroup(member.name);
    if (child == null) {
      add(member);
    } else if (route.name == _main && child.type == GroupType.Selector) {
      for (final node in child.all) {
        if (node.providerName?.isNotEmpty == true) add(node);
      }
    }
  }
  for (final group in groups) {
    if (group.name == 'GLOBAL' || group.quickRoute) continue;
    for (final member in group.all) {
      if (leaves.containsKey(member.name)) {
        (labels[member.name] ??= <String>{}).add(group.name);
      }
    }
  }
  return [
    for (final node in leaves.values)
      (
        proxy: node,
        search: [
          node.name,
          ?node.providerName,
          ...?labels[node.name],
        ].join(' ').toLowerCase(),
      ),
  ];
}

final _nodes = Provider.autoDispose.family<List<RouteNode>, String>((
  ref,
  name,
) {
  final groups = ref.watch(groupsProvider);
  final route = groups.getGroup(name);
  return route == null ? [] : routeNodes(route, groups);
});

class RoutePicker extends ConsumerStatefulWidget {
  const RoutePicker({super.key, required this.group, this.manual = false});
  final bool manual;
  final String group;
  @override
  ConsumerState<RoutePicker> createState() => _RoutePickerState();
}

class _RoutePickerState extends ConsumerState<RoutePicker> {
  var _query = '';
  var _saving = false;

  Future<void> _select(String value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final action = ref.read(proxiesActionProvider.notifier);
      final applied = await action.changeProxy(
        groupName: widget.group,
        proxyName: value,
      );
      if (applied) {
        await action.updateGroups();
        if (mounted) {
          if (widget.manual) {
            Navigator.of(context).pop(true);
          } else {
            Navigator.of(context).pop();
          }
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final groups = ref.watch(groupsProvider);
    final route = groups.getGroup(widget.group);
    if (!ref.watch(quickRoutesEnabled) || route == null) {
      return Scaffold(
        title: strings.quickRoutes,
        body: Center(child: Text(strings.noData)),
      );
    }
    final manual = widget.manual || _query.isNotEmpty;
    final options = [
      if (widget.group != _main) _main,
      for (final node in route.all)
        if (node.name != _main && groups.getGroup(node.name) != null) node.name,
    ];
    final terms = _query.toLowerCase().split(RegExp(r'\s+'));
    final nodes = manual
        ? ref
              .watch(_nodes(widget.group))
              .where((node) => terms.every(node.search.contains))
              .toList()
        : const <RouteNode>[];
    final service = dedicatedService(widget.group);
    return Scaffold(
      title: widget.manual
          ? strings.routeChoose
          : _title(context, widget.group),
      isLoading: _saving,
      searchState: AppBarSearchState(
        onSearch: (q) => setState(() => _query = q.trim()),
      ),
      iconActions: [
        if (service != null &&
            ref.watch(groupCheckTargetsProvider(widget.group)).isNotEmpty)
          IconButtonData(
            glyph: AppGlyphs.checkDouble,
            tooltip: strings.serviceStatus,
            onPressed: () => showGroupChecks(context, ref, widget.group),
          ),
      ],
      body: _RouteList(
        key: ValueKey((manual, _query)),
        hint: manual ? '${strings.routeSearch}\n${strings.routeStrict}' : null,
        count: manual ? nodes.length : options.length + 1,
        builder: (context, index) {
          if (!manual && index == 0) {
            return DecorationListItem(
              leading: const GlyphIcon(AppGlyphs.pin),
              title: Text(strings.manualRoute),
              subtitle: Text(strings.routeChoose),
              trailing: const GlyphIcon(AppGlyphs.chevronForward),
              onPressed: () async {
                final picked = await showNestedSheet<bool>(
                  context,
                  builder: (_) =>
                      RoutePicker(group: widget.group, manual: true),
                );
                if (picked == true && context.mounted) {
                  Navigator.of(context).pop();
                }
              },
            );
          }
          final proxy = manual ? nodes[index].proxy : null;
          final value = proxy?.name ?? options[index - 1];
          final current = route.realNow == value;
          return DecorationListItem(
            title: EmojiText(
              _label(context, value),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: proxy == null
                ? _ExitLabel(group: value)
                : _NodeDetail(node: proxy, service: service),
            isSelected: current,
            onPressed: _saving ? null : () => _select(value),
          );
        },
      ),
    );
  }
}

class _ExitLabel extends ConsumerWidget {
  const _ExitLabel({required this.group});
  final String group;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final node = ref.watch(realSelectedProxyStateProvider(group)).proxyName;
    return EmojiText(node, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

class _NodeDetail extends ConsumerWidget {
  const _NodeDetail({required this.node, required this.service});
  final Proxy node;
  final String? service;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = service == null
        ? null
        : ref.watch(
            proxyServiceCheckProvider.select(
              (s) => s.results[node.name]?[service]?.check,
            ),
          );
    return Text(
      [
        node.providerName ?? node.type,
        if (result != null) ...[
          serviceStatusLabel(context, result.status),
          ?result.region,
          if (result.delay != null) '${result.delay} ms',
        ],
      ].join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _RouteList extends StatelessWidget {
  const _RouteList({
    super.key,
    required this.count,
    required this.builder,
    this.hint,
  });
  final int count;
  final IndexedWidgetBuilder builder;
  final String? hint;
  @override
  Widget build(BuildContext context) => CustomScrollView(
    shrinkWrap: true,
    slivers: [
      SliverToBoxAdapter(child: SizedBox(height: context.contentTopPadding)),
      if (hint != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: context.listInsets.page(bottom: 12),
            child: Text(hint!, style: AppTextStyle.footnote.of(context)),
          ),
        ),
      if (count == 0)
        SliverToBoxAdapter(
          child: Center(child: Text(context.appLocalizations.noData)),
        )
      else
        SliverPadding(
          padding: context.listInsets.page(bottom: 16 + context.bottomInset),
          sliver: SliverPrismList(
            itemCount: count,
            itemBuilder: (context, index) => ItemPositionProvider(
              position: ItemPosition.get(index, count),
              child: builder(context, index),
            ),
          ),
        ),
    ],
  );
}
