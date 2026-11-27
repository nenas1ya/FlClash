import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/javascript.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';

const directOutbound = 'DIRECT';
const routedOutbound = '';

/// `probeErrorTimeout` in core/probe.go.
const probeErrorTimeout = 'timeout';

/// [id] must match the checker name registered in core/service_check.go.
enum ServiceTarget {
  google('google', 'Google', 'google'),
  github('github', 'GitHub', 'github'),
  youtube('youtube', 'YouTube', 'youtube'),
  chatgpt('chatgpt', 'ChatGPT', 'openai'),
  claude('claude', 'Claude', 'claude'),
  gemini('gemini', 'Gemini', 'gemini'),
  netflix('netflix', 'Netflix', 'netflix'),
  disneyPlus('disney-plus', 'Disney+', 'disneyplus'),
  primeVideo('prime-video', 'Prime Video', 'primevideo'),
  spotify('spotify', 'Spotify', 'spotify'),
  tiktok('tiktok', 'TikTok', 'tiktok'),
  discord('discord', 'Discord', 'discord'),
  bilibili('bilibili', 'Bilibili', 'bilibili');

  const ServiceTarget(this.id, this.label, this.icon);

  final String id;
  final String label;
  final String icon;

  static ServiceTarget? byId(String id) {
    for (final target in values) {
      if (target.id == id) return target;
    }
    return null;
  }
}

enum ServiceProbeStatus {
  available('available'),
  unavailable('unavailable'),
  restricted('restricted'),
  disallowedIsp('disallowed-isp'),
  blocked('blocked'),
  unsupportedRegion('unsupported-region'),
  originalsOnly('originals-only'),
  comingSoon('coming-soon'),
  timeout('timeout'),
  failed('failed');

  const ServiceProbeStatus(this.id);

  final String id;

  static ServiceProbeStatus byId(String id) {
    for (final status in values) {
      if (status.id == id) return status;
    }
    return ServiceProbeStatus.failed;
  }
}

List<ServiceTarget> orderServiceTargets(List<String> order) {
  return {
    for (final id in order) ?ServiceTarget.byId(id),
    ...ServiceTarget.values,
  }.toList();
}

sealed class ServiceEntry {
  const ServiceEntry();

  String get id;
  String get label;
  String? get icon;
}

final class BuiltinServiceEntry extends ServiceEntry {
  const BuiltinServiceEntry(this.target);

  final ServiceTarget target;

  @override
  String get id => target.id;

  @override
  String get label => target.label;

  @override
  String? get icon => target.icon;

  @override
  bool operator ==(Object other) =>
      other is BuiltinServiceEntry && other.target == target;

  @override
  int get hashCode => target.hashCode;
}

final class CustomServiceEntry extends ServiceEntry {
  const CustomServiceEntry(this.service);

  final CustomService service;

  @override
  String get id => service.id;

  @override
  String get label => service.name;

  @override
  String? get icon => null;

  @override
  bool operator ==(Object other) =>
      other is CustomServiceEntry && other.service == service;

  @override
  int get hashCode => service.hashCode;
}

extension ServiceTargetEntryExt on ServiceTarget {
  BuiltinServiceEntry get entry => BuiltinServiceEntry(this);
}

List<ServiceEntry> orderServiceEntries(
  List<String> order, [
  List<CustomService> custom = const [],
]) {
  final all = <ServiceEntry>[
    for (final target in ServiceTarget.values) BuiltinServiceEntry(target),
    for (final service in custom) CustomServiceEntry(service),
  ];
  final byId = {for (final entry in all) entry.id: entry};
  return {for (final id in order) ?byId[id], ...all}.toList();
}

class ServiceCheck {
  const ServiceCheck(
    this.status, {
    this.delay,
    this.chains = const [],
    this.region,
    this.ip,
    this.checkedAt,
    this.coreEpoch = 0,
    this.routeVersion = 0,
    this.hits = const [],
  });

  factory ServiceCheck.of(ServiceCheckItem item) {
    return ServiceCheck(
      ServiceProbeStatus.byId(item.status),
      delay: item.delay > 0 ? item.delay : null,
      chains: item.chains,
      region: item.region.isEmpty ? null : item.region,
      ip: item.ip.isEmpty ? null : item.ip,
      checkedAt: item.checkedAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(item.checkedAt)
          : null,
      coreEpoch: item.coreEpoch,
      routeVersion: item.routeVersion,
      hits: item.hits,
    );
  }

  final ServiceProbeStatus status;
  final int? delay;
  final List<String> chains;
  final String? region;

  /// The address the service itself saw, which a node that routes the
  /// service out another way does not share with its other traffic.
  final String? ip;
  final DateTime? checkedAt;
  final int coreEpoch;
  final int routeVersion;
  final List<RouteHit> hits;

  String? get node => chains.firstOrNull;

  @override
  bool operator ==(Object other) =>
      other is ServiceCheck &&
      other.status == status &&
      other.delay == delay &&
      listEquals(other.chains, chains) &&
      other.region == region &&
      other.ip == ip &&
      other.checkedAt == checkedAt &&
      other.coreEpoch == coreEpoch &&
      other.routeVersion == routeVersion &&
      listEquals(other.hits, hits);

  @override
  int get hashCode => Object.hash(
    status,
    delay,
    Object.hashAll(chains),
    region,
    ip,
    checkedAt,
    coreEpoch,
    routeVersion,
    Object.hashAll(hits),
  );

  @override
  String toString() =>
      'ServiceCheck(${status.id}, delay: $delay, node: $node, region: $region, '
      'ip: $ip)';
}

/// An empty [proxyName] lets the Core route by its rules; an empty [targets]
/// checks every service.
Future<Map<ServiceTarget, ServiceCheck>> checkServices(
  CoreController core, {
  String proxyName = '',
  List<ServiceTarget> targets = const [],
  Duration timeout = probeTimeoutDuration,
}) async {
  final checks = await checkServiceEntries(
    core,
    proxyName: proxyName,
    targets: [for (final target in targets) BuiltinServiceEntry(target)],
    timeout: timeout,
  );
  return {
    for (final MapEntry(:key, :value) in checks.entries)
      if (key is BuiltinServiceEntry) key.target: value,
  };
}

Future<Map<ServiceEntry, ServiceCheck>> checkServiceEntries(
  CoreController core, {
  String proxyName = '',
  List<ServiceEntry> targets = const [],
  Duration timeout = probeTimeoutDuration,
}) async {
  final custom = <CustomServiceParams>[];
  final byId = <String, ServiceEntry>{};
  for (final target in targets) {
    byId[target.id] = target;
    if (target case CustomServiceEntry(:final service)) {
      custom.add(
        CustomServiceParams(
          name: service.id,
          url: service.url,
          insecure: service.insecure,
          withBody: service.script.trim().isNotEmpty,
        ),
      );
    }
  }
  final items = await core.serviceCheck(
    ServiceCheckParams(
      proxyName: proxyName,
      names: targets.map((target) => target.id).toList(),
      custom: custom,
      timeout: timeout.inMilliseconds,
    ),
  );
  final checks = <ServiceEntry, ServiceCheck>{};
  for (final item in items) {
    final target = byId[item.name] ?? ServiceTarget.byId(item.name)?.entry;
    if (target == null) continue;
    if (target case CustomServiceEntry(:final service)
        when service.script.trim().isNotEmpty &&
            item.status.isEmpty &&
            item.response != null) {
      checks[target] = await evaluateCustomServiceScript(
        service.script,
        item,
        item.response!,
      );
      continue;
    }
    checks[target] = ServiceCheck.of(item);
  }
  return checks;
}

Future<ServiceCheck> evaluateCustomServiceScript(
  String script,
  ServiceCheckItem item,
  CustomProbeResponse response,
) async {
  final payload = jsonEncode({
    'statusCode': response.statusCode,
    'url': response.url,
    'headers': response.headers,
    'body': response.body,
    'delay': item.delay,
  });
  try {
    final raw = await evaluateScriptPayload(script: script, payload: payload);
    final parsed = parseCustomServiceScriptOutput(raw, response.statusCode);
    return ServiceCheck(
      parsed.status,
      delay: item.delay > 0 ? item.delay : null,
      chains: item.chains,
      region: parsed.region,
      ip: parsed.ip,
      checkedAt: item.checkedAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(item.checkedAt)
          : null,
      coreEpoch: item.coreEpoch,
      routeVersion: item.routeVersion,
      hits: item.hits,
    );
  } catch (error) {
    commonPrint.log(
      'custom service script failed: $error',
      logLevel: LogLevel.warning,
    );
    return ServiceCheck(
      ServiceProbeStatus.failed,
      delay: item.delay > 0 ? item.delay : null,
      chains: item.chains,
      checkedAt: item.checkedAt > 0
          ? DateTime.fromMillisecondsSinceEpoch(item.checkedAt)
          : null,
      coreEpoch: item.coreEpoch,
      routeVersion: item.routeVersion,
      hits: item.hits,
    );
  }
}

({ServiceProbeStatus status, String? region, String? ip})
parseCustomServiceScriptOutput(String raw, int statusCode) {
  final decoded = jsonDecode(raw);
  if (decoded is String) {
    return (
      status: ServiceProbeStatus.byId(decoded.trim()),
      region: null,
      ip: null,
    );
  }
  if (decoded is bool) {
    return (
      status: decoded
          ? ServiceProbeStatus.available
          : ServiceProbeStatus.unavailable,
      region: null,
      ip: null,
    );
  }
  if (decoded is Map) {
    if (decoded.containsKey('statusCode') && !decoded.containsKey('status')) {
      return (status: _statusFromHttpCode(statusCode), region: null, ip: null);
    }
    final statusRaw = decoded['status'];
    final status = switch (statusRaw) {
      String value => ServiceProbeStatus.byId(value.trim()),
      bool value =>
        value ? ServiceProbeStatus.available : ServiceProbeStatus.unavailable,
      null => _statusFromHttpCode(statusCode),
      _ => ServiceProbeStatus.failed,
    };
    final regionRaw = decoded['region'];
    final region = regionRaw is String && regionRaw.trim().isNotEmpty
        ? regionRaw.trim().toUpperCase()
        : null;
    final ipRaw = decoded['ip'];
    final ip = ipRaw is String && ipRaw.trim().isNotEmpty ? ipRaw.trim() : null;
    return (status: status, region: region, ip: ip);
  }
  return (status: ServiceProbeStatus.failed, region: null, ip: null);
}

ServiceProbeStatus _statusFromHttpCode(int code) {
  if (code >= 200 && code < 300) return ServiceProbeStatus.available;
  if (code == 401 || code == 403 || code == 429 || code == 451) {
    return ServiceProbeStatus.restricted;
  }
  return ServiceProbeStatus.unavailable;
}

IpInfo Function(String) _json(IpInfo Function(Map<String, dynamic>) parse) {
  return (body) => parse(jsonDecode(body) as Map<String, dynamic>);
}

final Map<String, IpInfo Function(String)> ipInfoSources = {
  'https://www.cloudflare.com/cdn-cgi/trace': IpInfo.fromCloudflareTrace,
  'https://api.ip.sb/geoip': _json(IpInfo.fromIpSbJson),
  'https://ipinfo.io/json': _json(IpInfo.fromIpInfoIoJson),
  'https://ipwho.is': _json(IpInfo.fromIpWhoIsJson),
  'https://get.geojs.io/v1/ip/geo.json': _json(IpInfo.fromGeoJsJson),
  'https://api.country.is': _json(IpInfo.fromCountryIsJson),
  'https://api.ipquery.io/?format=json': _json(IpInfo.fromIpQueryJson),
  'https://ident.me/json': _json(IpInfo.fromIdentMeJson),
};

/// Raw so the route stamp survives; [parseOutboundIp] reads the address.
Future<OutboundIpResult> lookupOutboundIp(
  CoreController core,
  String proxyName, {
  Duration timeout = outboundIpTimeoutDuration,
}) {
  return core.outboundIp(
    OutboundIpParams(
      proxyName: proxyName,
      urls: ipInfoSources.keys.toList(),
      timeout: timeout.inMilliseconds,
    ),
  );
}

IpInfo? parseOutboundIp(OutboundIpResult result) {
  if (result.error != null || result.body.isEmpty) {
    return null;
  }
  final parse = ipInfoSources[result.url];
  if (parse == null) return null;
  try {
    return parse(result.body);
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}
