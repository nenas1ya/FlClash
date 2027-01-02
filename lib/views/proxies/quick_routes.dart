import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/custom_proxy_names.dart';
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

bool hasQuickRoutes(List<Group> groups) {
  final main = groups.getGroup(_main);
  if (main == null ||
      main.type != GroupType.Selector ||
      !main.all.any(
        (p) => groups.getGroup(p.name)?.type == GroupType.Selector,
      )) {
    return false;
  }
  final countries = {
    for (final p in main.all)
      if (groups.getGroup(p.name)?.type == GroupType.URLTest) p.name,
  };
  return _routes.skip(1).every((name) {
    final group = groups.getGroup(name);
    return group != null &&
        group.type == GroupType.Selector &&
        group.all.any((p) => p.name == _main) &&
        group.all.any((p) => countries.contains(p.name));
  });
}

final quickRoutesEnabled = Provider.autoDispose<bool>(
  (ref) =>
      ref.watch(patchClashConfigProvider.select((s) => s.mode)) == Mode.rule &&
      ref.watch(groupsProvider.select(hasQuickRoutes)),
);

String _exit(List<Group> groups, String group) => computeRealSelectedProxyState(
  group,
  groups: groups,
  selectedMap: const {},
).proxyName;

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
    final exit = _exit(ref.watch(groupsProvider), group);
    final saved = ref.watch(proxyNameProvider(group));
    final missing =
        saved != null &&
        saved.isNotEmpty &&
        saved != pick &&
        !groups.getGroup(group)!.all.any((p) => p.name == saved);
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
        ? '${strings.routeGone} · $saved → $exit'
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

typedef RouteNode = ({Proxy proxy, String search, String? via});

List<RouteNode> routeNodes(Group route, List<Group> groups) {
  final labels = <String, Set<String>>{};
  final leaves = <String, Proxy>{};
  final via = <String, String?>{};
  void add(Proxy node, [String? selector]) {
    if (node.name.isEmpty ||
        groups.getGroup(node.name) != null ||
        reservedCustomProxyNames.contains(node.name) ||
        GroupTypeExtension.getGroupType(node.type) != null) {
      return;
    }
    if (selector == null || !leaves.containsKey(node.name)) {
      leaves[node.name] = node;
      via[node.name] = selector;
    }
  }

  for (final member in route.all) {
    final child = groups.getGroup(member.name);
    if (child == null) {
      add(member);
    } else if (route.name == _main &&
        child.type == GroupType.Selector &&
        !_routes.contains(child.name)) {
      // The main group lists provider selectors, never pin a URL test.
      for (final node in child.all) {
        add(node, child.name);
      }
    }
  }
  for (final group in groups) {
    if (group.name == 'GLOBAL' || _routes.contains(group.name)) continue;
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
        via: via[node.name],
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

  Future<void> _select(String value, String? via) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final action = ref.read(proxiesActionProvider.notifier);
      final profile = ref.read(currentProfileIdProvider);
      final groups = ref.read(groupsProvider);
      final previous = via == null ? null : groups.getGroup(via)?.realNow;
      final changeChild = via != null && previous != value;
      if (changeChild) {
        if (!await action.changeProxy(groupName: via, proxyName: value)) return;
        if (!mounted || profile != ref.read(currentProfileIdProvider)) return;
      }
      final applied =
          via != null && groups.getGroup(widget.group)?.realNow == via ||
          await action.changeProxy(
            groupName: widget.group,
            proxyName: via ?? value,
          );
      if (!applied &&
          changeChild &&
          previous != null &&
          previous.isNotEmpty &&
          mounted &&
          profile == ref.read(currentProfileIdProvider)) {
        await action.changeProxy(groupName: via, proxyName: previous);
      }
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
          final via = manual ? nodes[index].via : null;
          final current = via == null
              ? route.realNow == value
              : route.realNow == via && groups.getGroup(via)?.realNow == value;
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
            onPressed: _saving ? null : () => _select(value, via),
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
    final node = _exit(ref.watch(groupsProvider), group);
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
