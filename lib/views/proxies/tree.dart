import 'dart:math';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';
import 'common.dart';

const _indentPerLevel = 14.0;
const _maxIndentLevels = 4;
const _leafIndentStep = 10.0;
const _maxLeafIndentLevels = 2;

class ProxyTreeNode {
  const ProxyTreeNode({
    required this.path,
    required this.group,
    required this.parent,
    required this.depth,
    required this.children,
    required this.leafProxies,
  });

  final String path;
  final Group group;
  final Group? parent;
  final int depth;
  final List<ProxyTreeNode> children;
  final List<Proxy> leafProxies;

  bool get hasContent => children.isNotEmpty || leafProxies.isNotEmpty;
}

List<ProxyTreeNode> buildProxyTree(List<Group> groups) {
  if (groups.isEmpty) {
    return const [];
  }
  final byName = {for (final group in groups) group.name: group};
  final referenced = <String>{};
  for (final group in groups) {
    for (final proxy in group.all) {
      if (GroupTypeExtension.getGroupType(proxy.type) != null &&
          byName.containsKey(proxy.name) &&
          proxy.name != group.name) {
        referenced.add(proxy.name);
      }
    }
  }
  final roots = [
    for (final group in groups)
      if (!referenced.contains(group.name)) group,
  ];
  final effectiveRoots = roots.isEmpty ? [groups.first] : roots;
  return [
    for (final root in effectiveRoots)
      _buildNode(
        group: root,
        parent: null,
        depth: 0,
        path: root.name,
        byName: byName,
        ancestors: {root.name},
      ),
  ];
}

ProxyTreeNode _buildNode({
  required Group group,
  required Group? parent,
  required int depth,
  required String path,
  required Map<String, Group> byName,
  required Set<String> ancestors,
}) {
  final children = <ProxyTreeNode>[];
  final leafProxies = <Proxy>[];
  for (final proxy in group.all) {
    final childGroup = GroupTypeExtension.getGroupType(proxy.type) != null
        ? byName[proxy.name]
        : null;
    if (childGroup != null) {
      if (!ancestors.contains(childGroup.name)) {
        children.add(
          _buildNode(
            group: childGroup,
            parent: group,
            depth: depth + 1,
            path: '$path\u0000${childGroup.name}',
            byName: byName,
            ancestors: {...ancestors, childGroup.name},
          ),
        );
      }
    } else {
      leafProxies.add(proxy);
    }
  }
  return ProxyTreeNode(
    path: path,
    group: group,
    parent: parent,
    depth: depth,
    children: children,
    leafProxies: leafProxies,
  );
}

class ProxiesTreeView extends ConsumerStatefulWidget {
  const ProxiesTreeView({super.key});

  @override
  ConsumerState<ProxiesTreeView> createState() => _ProxiesTreeViewState();
}

class _ProxiesTreeViewState extends ConsumerState<ProxiesTreeView> {
  late final ScrollController _controller;
  final Set<String> _expandedPaths = {};
  final Set<String> _collapsedRoots = {};

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _isExpanded(ProxyTreeNode node, bool isSearching) {
    if (isSearching) {
      return true;
    }
    if (node.depth == 0) {
      return !_collapsedRoots.contains(node.path);
    }
    return _expandedPaths.contains(node.path);
  }

  void _toggleNode(ProxyTreeNode node) {
    if (!node.hasContent) {
      return;
    }
    setState(() {
      if (node.depth == 0) {
        if (!_collapsedRoots.remove(node.path)) {
          _collapsedRoots.add(node.path);
        }
      } else {
        if (!_expandedPaths.remove(node.path)) {
          _expandedPaths.add(node.path);
        }
      }
    });
  }

  List<Widget> _buildNodeSlivers({
    required ProxyTreeNode node,
    required double contentWidth,
    required double gap,
    required ProxyCardType cardType,
    required ProxiesLayout proxiesLayout,
    required bool isSearching,
  }) {
    final expanded = _isExpanded(node, isSearching);
    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: proxyGridSpacing),
          child: _TreeGroupTile(
            key: ValueKey('header:${node.path}'),
            node: node,
            isExpanded: expanded,
            onToggle: () => _toggleNode(node),
          ),
        ),
      ),
    ];
    if (!expanded) {
      return slivers;
    }
    for (final child in node.children) {
      slivers.addAll(
        _buildNodeSlivers(
          node: child,
          contentWidth: contentWidth,
          gap: gap,
          cardType: cardType,
          proxiesLayout: proxiesLayout,
          isSearching: isSearching,
        ),
      );
    }
    if (node.leafProxies.isNotEmpty) {
      final leafInset =
          min(node.depth + 1, _maxLeafIndentLevels) * _leafIndentStep;
      final columns = getProxiesColumns(
        max(contentWidth - leafInset, 0),
        proxiesLayout,
      );
      final extent = getRowExtent(cardType);
      final proxies = node.leafProxies;
      final group = node.group;
      slivers.add(
        SliverPadding(
          padding: EdgeInsetsDirectional.only(start: leafInset, bottom: gap),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: proxyGridSpacing,
              mainAxisExtent: extent,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, index) {
                final proxy = proxies[index];
                return MemoBuilder(
                  key: ValueKey('${node.path}:${proxy.name}'),
                  inputs: [
                    proxy,
                    group.name,
                    group.type,
                    group.testUrl,
                    cardType,
                  ],
                  builder: (_) => Padding(
                    padding: const EdgeInsets.only(bottom: proxyGridSpacing),
                    child: ProxyCard(
                      key: ValueKey('${node.path}.${proxy.name}'),
                      testUrl: group.testUrl,
                      type: cardType,
                      groupType: group.type,
                      proxy: proxy,
                      groupName: group.name,
                    ),
                  ),
                );
              },
              childCount: proxies.length,
              addAutomaticKeepAlives: false,
              findChildIndexCallback: proxyIndexFinder(proxies),
            ),
          ),
        ),
      );
    }
    return slivers;
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final state = ref.watch(proxiesListStateProvider);
    final groups = state.groups;
    final cardType = state.proxyCardType;
    ref.watch(themeSettingProvider.select((s) => s.textScale));
    final viewMode = ref.watch(viewModeProvider);
    final proxiesLayout = ref.watch(
      proxiesStyleSettingProvider.select((s) => s.layout),
    );
    final isSearching = ref.watch(
      queryProvider(
        QueryTag.proxies,
      ).select((query) => SearchQuery(query).isNotEmpty),
    );
    final tree = buildProxyTree(groups);
    return NullStatusSwitcher(
      isEmpty: tree.isEmpty,
      isSearching: isSearching,
      nullStatus: NullStatus(
        illustration: NullStatusIllustration.proxies,
        label: appLocalizations.nullTip(appLocalizations.proxies),
      ),
      child: WidthBuilder(
        builder: (_, maxWidth) {
          final gap = cardSpacingOf(context, viewMode);
          final margin = context.listInsets.margin;
          final contentWidth = max(maxWidth - margin * 2, 0.0);
          final slivers = <Widget>[
            PinnedHeaderSliver(
              child: SizedBox(height: context.contentTopPadding),
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: margin),
              sliver: SliverMainAxisGroup(
                slivers: [
                  for (final root in tree) ...[
                    ..._buildNodeSlivers(
                      node: root,
                      contentWidth: contentWidth,
                      gap: gap,
                      cardType: cardType,
                      proxiesLayout: proxiesLayout,
                      isSearching: isSearching,
                    ),
                    SliverToBoxAdapter(child: SizedBox(height: gap / 2)),
                  ],
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(height: 16 + context.bottomInset),
            ),
          ];
          return Scrollbar(
            controller: _controller,
            thumbVisibility: true,
            child: CustomScrollView(
              key: const PageStorageKey('proxies_tree_list'),
              controller: _controller,
              slivers: slivers,
            ),
          );
        },
      ),
    );
  }
}

class _TreeGroupTile extends ConsumerWidget {
  const _TreeGroupTile({
    super.key,
    required this.node,
    required this.isExpanded,
    required this.onToggle,
  });

  final ProxyTreeNode node;
  final bool isExpanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = node.group;
    final parent = node.parent;
    final colorScheme = context.colorScheme;
    final isDelayTesting = ref.watch(
      delayTestingGroupsProvider.select((state) => state.contains(group.name)),
    );
    final iconStyle = ref.watch(
      proxiesStyleSettingProvider.select((state) => state.iconStyle),
    );
    final selectedName = ref
        .watch(selectedProxyNameProvider(group.name))
        .takeFirstValid([]);
    final canSelectInParent =
        parent != null &&
        (parent.type == GroupType.Selector || parent.type.isComputedSelected);
    final isSelectedInParent =
        parent != null &&
        ref.watch(
          selectedProxyNameProvider(
            parent.name,
          ).select((name) => name == group.name),
        );
    final isPinnedInParent =
        parent != null &&
        parent.type.isComputedSelected &&
        ref.watch(
          proxyNameProvider(parent.name).select((name) => name == group.name),
        );
    final indentLevels = min(node.depth, _maxIndentLevels);
    final guideColor = colorScheme.outlineVariant.withValues(alpha: 0.5);
    final displayName =
        group.icon.isEmpty && iconStyle != ProxiesIconStyle.hidden
        ? splitLeadingEmoji(group.name).label
        : group.name;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (var level = 0; level < indentLevels; level++)
          Container(
            width: _indentPerLevel,
            height: 44,
            alignment: AlignmentDirectional.center,
            child: Container(width: 1.5, height: 44, color: guideColor),
          ),
        Expanded(
          child: Card(
            radius: AppCorner.lg,
            isSelected: isSelectedInParent,
            enterActionsOnRight: true,
            onPressed: node.hasContent
                ? onToggle
                : canSelectInParent
                ? () => selectGroupProxy(
                    ref,
                    groupName: parent.name,
                    groupType: parent.type,
                    proxyName: group.name,
                  )
                : null,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              spacing: 8,
              children: [
                if (iconStyle == ProxiesIconStyle.filled)
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    padding: EdgeInsets.all(5.ap(context)),
                    decoration: ShapeDecoration(
                      color: context.raisedSurfaceLevel.colorOf(colorScheme),
                      shape: AppShape.all(AppCorner.md.ap(context)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: IconTheme.merge(
                      data: IconThemeData(
                        size: 22,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      child: CommonTargetIcon(
                        src: group.icon,
                        fallback: GroupMonogram(group.name),
                      ),
                    ),
                  )
                else if (iconStyle == ProxiesIconStyle.plain)
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: IconTheme.merge(
                      data: IconThemeData(size: 20, color: colorScheme.primary),
                      child: CommonTargetIcon(
                        src: group.icon,
                        fallback: GroupMonogram(group.name),
                      ),
                    ),
                  ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Flexible(
                            child: EmojiText(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.callout.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                          ),
                          Text(
                            group.type.name,
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                      if (selectedName.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        EmojiText(
                          selectedName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context, emphasized: true)
                              .toLight,
                        ),
                      ],
                    ],
                  ),
                ),
                TonalButtonTheme(
                  size: TonalButtonSize.compact,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      if (canSelectInParent)
                        IconButton(
                          tooltip: parent.type == GroupType.Selector
                              ? context.appLocalizations.select
                              : context.appLocalizations.preferred,
                          onPressed: () => selectGroupProxy(
                            ref,
                            groupName: parent.name,
                            groupType: parent.type,
                            proxyName: group.name,
                          ),
                          icon: isPinnedInParent
                              ? SelectionBadge(
                                  glyph: Glyphs.pin,
                                  tonal: !isSelectedInParent,
                                )
                              : isSelectedInParent
                              ? const SelectionBadge()
                              : GlyphIcon(
                                  parent.type == GroupType.Selector
                                      ? AppGlyphs.checkCircle
                                      : AppGlyphs.pin,
                                  size: 18,
                                ),
                        ),
                      if (isExpanded && node.leafProxies.isNotEmpty)
                        IconButton(
                          tooltip: context.appLocalizations.delayTest,
                          onPressed: isDelayTesting
                              ? null
                              : () => ref
                                    .read(proxiesActionProvider.notifier)
                                    .delayTestPageGroup(group.name),
                          icon: isDelayTesting
                              ? const ActivityIndicator(size: 20)
                              : const GlyphIcon(AppGlyphs.bolt),
                        ),
                      if (node.hasContent)
                        IconButton(
                          tooltip: isExpanded
                              ? context.appLocalizations.showLess
                              : context.appLocalizations.showMore,
                          onPressed: onToggle,
                          icon: AnimatedRotation(
                            turns: isExpanded ? 0.0 : -0.25,
                            duration: midDuration,
                            child: const GlyphIcon(Glyphs.caretDown, fill: 1),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
