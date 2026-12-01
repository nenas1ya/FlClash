import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';

class ServiceIconData {
  const ServiceIconData({
    required this.bytes,
    required this.isSvg,
    required this.hasTransparency,
  });

  final Uint8List bytes;
  final bool isSvg;
  final bool hasTransparency;
}

const _maxIconBytes = 512 * 1024;
const _iconFetchTimeout = Duration(seconds: 5);

final _memoryCache = <String, ServiceIconData?>{};
final _inFlight = <String, Future<ServiceIconData?>>{};

typedef ServiceIconLoader =
    Future<ServiceIconData?> Function(CustomService service);

ServiceIconLoader _loader = _fetchServiceIcon;

@visibleForTesting
set customServiceIconLoader(ServiceIconLoader? value) {
  _loader = value ?? _fetchServiceIcon;
}

@visibleForTesting
void clearServiceIconCache() {
  _memoryCache.clear();
  _inFlight.clear();
}

String _cacheKey(CustomService service) => '${service.url}|${service.insecure}';

ServiceIconData? cachedServiceIcon(CustomService service) =>
    _memoryCache[_cacheKey(service)];

Future<ServiceIconData?> loadCustomServiceIcon(CustomService service) {
  final key = _cacheKey(service);
  if (_memoryCache.containsKey(key)) {
    return SynchronousFuture(_memoryCache[key]);
  }
  return _inFlight[key] ??= _loadAndCache(key, service);
}

Future<ServiceIconData?> _loadAndCache(
  String key,
  CustomService service,
) async {
  try {
    final data = await _loader(service);
    _memoryCache[key] = data;
    return data;
  } finally {
    unawaited(_inFlight.remove(key));
  }
}

final _linkTagRegExp = RegExp(r'<link\b([^>]+)>', caseSensitive: false);
final _attrRegExp = RegExp(
  r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);

List<Uri> extractFaviconCandidates(String html, Uri baseUri) {
  final svg = <Uri>[];
  final png = <Uri>[];
  final other = <Uri>[];
  for (final match in _linkTagRegExp.allMatches(html)) {
    final attrsRaw = match.group(1) ?? '';
    String? rel;
    String? href;
    String? type;
    for (final attr in _attrRegExp.allMatches(attrsRaw)) {
      final name = attr.group(1)!.toLowerCase();
      final value = attr.group(2) ?? attr.group(3) ?? attr.group(4) ?? '';
      switch (name) {
        case 'rel':
          rel = value.toLowerCase();
        case 'href':
          href = value.trim();
        case 'type':
          type = value.toLowerCase();
      }
    }
    if (rel == null || href == null || href.isEmpty) {
      continue;
    }
    final tokens = rel.split(RegExp(r'\s+'));
    if (!tokens.contains('icon') && !tokens.contains('apple-touch-icon')) {
      continue;
    }
    final resolved = Uri.tryParse(href);
    if (resolved == null) {
      continue;
    }
    final uri = baseUri.resolveUri(resolved);
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      continue;
    }
    final pathLower = uri.path.toLowerCase();
    if (type == 'image/svg+xml' || pathLower.endsWith('.svg')) {
      svg.add(uri);
    } else if (type == 'image/png' || pathLower.endsWith('.png')) {
      png.add(uri);
    } else {
      other.add(uri);
    }
  }
  final origin = Uri(
    scheme: baseUri.scheme,
    userInfo: baseUri.userInfo,
    host: baseUri.host,
    port: baseUri.hasPort ? baseUri.port : null,
  );
  return {
    ...svg,
    ...png,
    ...other,
    origin.resolve('/favicon.svg'),
    origin.resolve('/favicon.png'),
    origin.resolve('/favicon.ico'),
  }.toList();
}

Future<File?> _diskCacheFile(String key, String ext) async {
  try {
    final dir = Directory('${await appPath.tempPath}/service_icons');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final digest = sha256.convert(utf8.encode(key)).toString();
    return File('${dir.path}/$digest.$ext');
  } catch (_) {
    return null;
  }
}

Future<ServiceIconData?> _readDiskCache(String key) async {
  for (final ext in const ['svg', 'png', 'bin']) {
    final file = await _diskCacheFile(key, ext);
    if (file != null && await file.exists()) {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        continue;
      }
      final isSvg = ext == 'svg';
      final hasTransparency = isSvg ? true : await _probeTransparency(bytes);
      return ServiceIconData(
        bytes: bytes,
        isSvg: isSvg,
        hasTransparency: hasTransparency,
      );
    }
  }
  return null;
}

Future<void> _writeDiskCache(String key, Uint8List bytes, bool isSvg) async {
  final ext = isSvg ? 'svg' : 'bin';
  final file = await _diskCacheFile(key, ext);
  if (file != null) {
    try {
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {}
  }
}

bool _looksLikeSvg(Uint8List bytes, String? contentType) {
  if (contentType != null && contentType.toLowerCase().contains('svg')) {
    return true;
  }
  final sample = utf8.decode(
    bytes.length > 512 ? bytes.sublist(0, 512) : bytes,
    allowMalformed: true,
  );
  return sample.toLowerCase().contains('<svg');
}

bool _looksLikeRasterImage(Uint8List bytes, String? contentType) {
  if (contentType != null) {
    final lower = contentType.toLowerCase();
    if (lower.startsWith('image/') && !lower.contains('svg')) {
      return true;
    }
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return true;
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x00 &&
      bytes[1] == 0x00 &&
      bytes[2] == 0x01 &&
      bytes[3] == 0x00) {
    return true;
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return true;
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return true;
  }
  return false;
}

Future<bool> _probeTransparency(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    codec.dispose();
    if (data == null) {
      return false;
    }
    final length = data.lengthInBytes;
    var transparent = 0;
    final total = length ~/ 4;
    if (total == 0) {
      return false;
    }
    for (var i = 3; i < length; i += 4) {
      if (data.getUint8(i) < 200) {
        transparent++;
      }
    }
    return transparent * 50 >= total;
  } catch (_) {
    return false;
  }
}

Future<({Uint8List bytes, String? contentType})?> _getBytes(
  HttpClient client,
  Uri uri,
) async {
  try {
    final request = await client.getUrl(uri).timeout(_iconFetchTimeout);
    request.headers.set(HttpHeaders.acceptHeader, 'image/*,text/html,*/*');
    final response = await request.close().timeout(_iconFetchTimeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      return null;
    }
    final contentLength = response.contentLength;
    if (contentLength > _maxIconBytes) {
      await response.drain<void>();
      return null;
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_iconFetchTimeout)) {
      if (builder.length + chunk.length > _maxIconBytes) {
        return null;
      }
      builder.add(chunk);
    }
    return (
      bytes: builder.toBytes(),
      contentType: response.headers.contentType?.mimeType,
    );
  } catch (_) {
    return null;
  }
}

Future<ServiceIconData?> _fetchServiceIcon(CustomService service) async {
  final uri = service.url.webUri;
  if (uri == null) {
    return null;
  }
  final key = _cacheKey(service);
  final disk = await _readDiskCache(key);
  if (disk != null) {
    return disk;
  }
  final client = HttpClient()..connectionTimeout = _iconFetchTimeout;
  if (service.insecure) {
    client.badCertificateCallback = (_, _, _) => true;
  }
  try {
    var candidates = <Uri>[];
    final page = await _getBytes(client, uri);
    if (page != null &&
        (page.contentType == null ||
            page.contentType!.toLowerCase().contains('html'))) {
      final html = utf8.decode(page.bytes, allowMalformed: true);
      candidates = extractFaviconCandidates(html, uri);
    } else {
      candidates = extractFaviconCandidates('', uri);
    }
    for (final candidate in candidates) {
      final result = await _getBytes(client, candidate);
      if (result == null || result.bytes.isEmpty) {
        continue;
      }
      final isSvg = _looksLikeSvg(result.bytes, result.contentType);
      if (!isSvg && !_looksLikeRasterImage(result.bytes, result.contentType)) {
        continue;
      }
      final hasTransparency = isSvg
          ? true
          : await _probeTransparency(result.bytes);
      await _writeDiskCache(key, result.bytes, isSvg);
      return ServiceIconData(
        bytes: result.bytes,
        isSvg: isSvg,
        hasTransparency: hasTransparency,
      );
    }
    return null;
  } finally {
    client.close(force: true);
  }
}
