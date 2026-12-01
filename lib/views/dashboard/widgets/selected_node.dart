import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';
import 'proxy_groups.dart';

typedef SelectedNodeInfo = ({
  String nodeName,
  Proxy? proxy,
  Group? group,
  List<String> path,
});

SelectedNodeInfo? resolveSelectedNode({
  required Mode mode,
  required List<Group> groups,
  required Map<String, String> selectedMap,
}) {
  if (mode == Mode.direct) {
    return (nodeName: 'DIRECT', proxy: null, group: null, path: ['DIRECT']);
  }
  if (groups.isEmpty) {
    return null;
  }
  var current = switch (mode) {
    Mode.global => groups.getGroup('GLOBAL') ?? groups.first,
    Mode.rule =>
      groups.firstWhereOrNull((g) => g.hidden != true) ?? groups.first,
    Mode.direct => groups.first,
  };
  final path = <String>[current.name];
  final visited = <String>{current.name};
  while (true) {
    final selected = current.getCurrentSelectedName(
      selectedMap[current.name] ?? '',
    );
    if (selected.isEmpty) {
      return (nodeName: current.name, proxy: null, group: current, path: path);
    }
    final nextGroup = groups.getGroup(selected);
    if (nextGroup != null && !visited.contains(nextGroup.name)) {
      visited.add(nextGroup.name);
      path.add(nextGroup.name);
      current = nextGroup;
      continue;
    }
    final proxy = current.all.firstWhereOrNull((p) => p.name == selected);
    return (nodeName: selected, proxy: proxy, group: current, path: path);
  }
}

class SelectedNodeCard extends ConsumerWidget {
  const SelectedNodeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = DashboardDensityScope.of(context);
    final mobile = !density.isDesktop;
    final compact = density.isCompact;
    final appLocalizations = context.appLocalizations;
    final mode = ref.watch(
      patchClashConfigProvider.select((state) => state.mode),
    );
    final groups = ref.watch(groupsProvider);
    final selectedMap = ref.watch(selectedMapProvider);
    final info = resolveSelectedNode(
      mode: mode,
      groups: groups,
      selectedMap: selectedMap,
    );
    final label = DashboardText.label(context);
    final figure = mobile
        ? AppTextStyle.title3
        : (compact ? AppTextStyle.callout : AppTextStyle.headline);
    final nameStyle = mobile || !compact
        ? AppTextStyle.headline
        : AppTextStyle.callout;
    final group = info?.group;
    final proxy = info?.proxy;
    final testUrl = group?.testUrl;
    final delay = proxy != null
        ? ref.watch(delayProvider(proxyName: proxy.name, testUrl: testUrl))
        : null;
    final phase = proxy != null
        ? ref.watch(
            delayTestPhaseProvider(proxyName: proxy.name, testUrl: testUrl),
          )
        : null;
    final isTesting = phase != null;
    final canTest = proxy != null;

    void testDelay() {
      if (proxy == null) return;
      ref.read(proxiesActionProvider.notifier).proxyDelayTest(proxy, testUrl);
    }

    void openPicker() {
      showProxiesSheet(context, groupName: group?.name);
    }

    final syncButton = canTest
        ? isTesting
              ? const SizedBox.square(
                  dimension: 32,
                  child: Center(child: ActivityIndicator(size: 18)),
                )
              : DashboardIconButton(
                  glyph: AppGlyphs.bolt,
                  tooltip: appLocalizations.delayTest,
                  onPressed: testDelay,
                )
        : null;

    final endType =
        proxy?.type ?? (mode == Mode.direct ? 'Direct' : group?.type.name);
    final pathText = info != null && info.path.length > 1
        ? info.path.join(' › ')
        : info?.path.firstOrNull ?? '';

    final nameRow = Row(
      children: [
        Flexible(
          child: EmojiText(
            info?.nodeName ?? '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: nameStyle.of(context, emphasized: true),
          ),
        ),
        if (group != null)
          SizedBox(
            height: nameStyle.leading,
            child: DashboardIconButton(
              glyph: AppGlyphs.swap,
              tooltip: appLocalizations.proxies,
              onPressed: openPicker,
            ),
          ),
      ],
    );

    return DashboardCard(
      semanticLabel: appLocalizations.selectedNode,
      onTap: mobile ? openPicker : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: mobile ? MainAxisSize.min : MainAxisSize.max,
        children: [
          DashboardCardHeader(
            glyph: AppGlyphs.nodeGroup,
            title: appLocalizations.selectedNode,
            chevron: mobile,
            trailing: [
              if (mobile)
                ?syncButton
              else
                Transform.translate(
                  offset: const Offset(8, 0),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ?syncButton,
                      DashboardIconButton(
                        glyph: AppGlyphs.chevronForward,
                        tooltip: appLocalizations.proxies,
                        onPressed: openPicker,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          SizedBox(height: mobile ? 12 : 10),
          if (compact && endType != null)
            DashboardCappedRow(
              spacing: 12,
              start: nameRow,
              end: Text(endType, maxLines: 1, style: label),
            )
          else
            nameRow,
          if (!compact)
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: EmojiText(
                    pathText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: label,
                  ),
                ),
                if (endType != null) Text(endType, maxLines: 1, style: label),
              ],
            ),
          if (info != null) ...[
            if (mobile) const SizedBox(height: 14) else const Spacer(),
            _NodeStats(
              figure: figure,
              delay: delay,
              group: group,
              proxy: proxy,
            ),
          ],
        ],
      ),
    );
  }
}

class _NodeStats extends StatelessWidget {
  const _NodeStats({
    required this.figure,
    required this.delay,
    required this.group,
    required this.proxy,
  });

  final AppTextStyle figure;
  final int? delay;
  final Group? group;
  final Proxy? proxy;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final figureStyle = DashboardText.figure(
      context,
      figure,
    ).copyWith(letterSpacing: 0);
    final labelStyle = DashboardText.label(context);
    final delayText = delay == null
        ? '—'
        : delay! > 0
        ? '$delay ms'
        : delayFailureText(delay!, appLocalizations);
    final delayColor = delay != null
        ? context.colorScheme.delayColor(delay!)
        : null;
    final sourceValue =
        proxy?.providerName?.takeFirstValid([]) ?? group?.type.name ?? '—';
    final countValue = group != null ? dashboardCount(group!.all.length) : '—';

    Widget item(String value, String name, {Color? color}) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          maxLines: 1,
          style: color == null
              ? figureStyle
              : figureStyle.copyWith(color: color),
        ),
        Text(name, maxLines: 1, style: labelStyle),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: constraints.maxWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 16,
            children: [
              item(delayText, appLocalizations.delay, color: delayColor),
              item(sourceValue, appLocalizations.proxyGroup),
              item(countValue, appLocalizations.proxies),
            ],
          ),
        ),
      ),
    );
  }
}
