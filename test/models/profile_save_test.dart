import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Locale;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/device_identity.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' show isWithin;
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('profile_save_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Profile.saveFile', () {
    // EditProfileView relies on this throwing rather than silently
    // succeeding, so a caller-level try/catch can surface the failure.
    test('rejects an invalid config without touching the saved file', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('bad: ['));

      await expectLater(
        profile.saveFile(bytes, validate: (_, _) async => 'invalid config'),
        throwsA(
          isA<MessageException>().having(
            (e) => e.message,
            'message',
            'invalid config',
          ),
        ),
      );

      expect(await (await profile.file).exists(), isFalse);
    });

    group('the file handed to validate', () {
      late Directory home;
      late Directory system;

      setUp(() async {
        home = Directory.systemTemp.createTempSync('profile_save_home');
        system = Directory.systemTemp.createTempSync('profile_save_temp');
        await useAppPaths(home, temp: system);
      });

      tearDown(() async {
        await useAppPaths(tempDir);
        home.deleteSync(recursive: true);
        system.deleteSync(recursive: true);
      });

      test('is inside the home directory and gone afterwards', () async {
        final profile = Profile.normal(label: 'p');
        String? handed;

        await profile.saveFile(
          Uint8List.fromList(utf8.encode('proxies: []')),
          validate: (path, _) async {
            handed = path;
            expect(File(path).readAsStringSync(), 'proxies: []');
            return null;
          },
        );

        expect(isWithin(home.path, handed!), isTrue);
        expect(File(handed!).existsSync(), isFalse);
      });

      test('is removed when the Core rejects it', () async {
        final profile = Profile.normal(label: 'p');
        String? handed;

        await expectLater(
          profile.saveFile(
            Uint8List.fromList(utf8.encode('bad: [')),
            validate: (path, _) async {
              handed = path;
              return 'invalid config';
            },
          ),
          throwsA(isA<MessageException>()),
        );

        expect(File(handed!).existsSync(), isFalse);
      });
    });

    test('copies validated bytes and stamps the update time', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));

      final saved = await profile.saveFile(
        bytes,
        validate: (_, _) async => null,
      );

      expect(saved.lastUpdateDate, isNotNull);
      final savedFile = await profile.file;
      expect(await savedFile.readAsString(), 'proxies: []');
    });

    test('validates with the profile age key', () async {
      final profile = Profile.normal(
        label: 'p',
      ).copyWith(ageSecretKey: 'AGE-SECRET-KEY-1A');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));
      String? ageSecretKey;

      await profile.saveFile(
        bytes,
        validate: (_, key) async {
          ageSecretKey = key;
          return null;
        },
      );

      expect(ageSecretKey, 'AGE-SECRET-KEY-1A');
    });
  });

  group('Profile.update', () {
    late ServerSocket server;

    setUp(() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      globalState.container = container;
      globalState.packageInfo = PackageInfo(
        appName: 'FlClash',
        packageName: 'com.follow.clash',
        version: '1.0.0',
        buildNumber: '1',
      );
      final bindingOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = bindingOverrides);
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
    });

    void answerWithHeaderLines(List<String> headerLines) {
      const body = 'proxies: []';
      server.listen((socket) {
        socket.listen((_) {
          socket.write(
            [
              'HTTP/1.1 200 OK',
              ...headerLines,
              'Content-Length: ${body.length}',
              'Connection: close',
              '',
              body,
            ].join('\r\n'),
          );
          socket.close();
        });
      });
    }

    test('takes the first of repeated Content-Disposition and '
        'subscription-userinfo headers', () async {
      answerWithHeaderLines([
        "Content-Disposition: attachment; filename*=UTF-8''first.yaml",
        "Content-Disposition: attachment; filename*=UTF-8''second.yaml",
        'subscription-userinfo: upload=1; download=2; total=3; expire=4',
        'subscription-userinfo: upload=5; download=6; total=7; expire=8',
      ]);
      final profile = Profile.normal(
        url: 'http://127.0.0.1:${server.port}/sub',
      );

      final updated = await profile.update(validate: (_, _) async => null);

      expect(updated.label, 'first.yaml');
      expect(
        updated.subscriptionInfo,
        const SubscriptionInfo(upload: 1, download: 2, total: 3, expire: 4),
      );
      expect(await (await updated.file).readAsString(), 'proxies: []');
    });

    for (final label in ['', 'mine']) {
      test('saves the config of a profile labelled "$label" when '
          'Content-Disposition does not parse', () async {
        answerWithHeaderLines([
          'Content-Disposition: attachment; filename=Clash subscription.yaml',
        ]);
        final profile = Profile.normal(
          label: label,
          url: 'http://127.0.0.1:${server.port}/sub',
        );

        final updated = await profile.update(validate: (_, _) async => null);

        expect(updated.label, label.isEmpty ? '127.0.0.1' : label);
        expect(await (await updated.file).readAsString(), 'proxies: []');
      });
    }
  });
  group('Profile.update with request headers', () {
    late HttpServer server;
    late HttpHeaders received;
    late Map<String, String> replyHeaders;

    setUp(() async {
      globalState.packageInfo = PackageInfo(
        appName: 'FlClash',
        packageName: 'com.follow.clash',
        version: '1.0.0',
        buildNumber: '1',
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      globalState.container = container;
      final bindingOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = bindingOverrides);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      replyHeaders = {};
      server.listen((request) async {
        received = request.headers;
        replyHeaders.forEach(request.response.headers.set);
        request.response.write('proxies: []');
        await request.response.close();
      });
    });

    test('sends the profile headers with the download', () async {
      final profile = Profile.normal(
        url: 'http://127.0.0.1:${server.port}/sub',
      ).copyWith(headers: {'x-hwid': 'abc123', 'User-Agent': 'client/1.0'});

      await profile.update(validate: (_, _) async => null);

      expect(received.value('x-hwid'), 'abc123');
      expect(received.value(HttpHeaders.userAgentHeader), 'client/1.0');
    });

    test('sends the device headers under the profile ones', () async {
      final profile = Profile.normal(
        url: 'http://127.0.0.1:${server.port}/sub',
      ).copyWith(headers: {'X-HWID': 'mine'});

      await profile.update(
        validate: (_, _) async => null,
        deviceHeaders: () async => {
          hwidHeader: 'DEVICE',
          deviceOsHeader: 'Linux',
        },
      );

      expect(received.value(hwidHeader), 'mine');
      expect(received.value(deviceOsHeader), 'Linux');
    });

    test('sends no device headers when the profile turns them off', () async {
      final profile = Profile.normal(
        url: 'http://127.0.0.1:${server.port}/sub',
      ).copyWith(sendDeviceHeaders: false);

      await profile.update(
        validate: (_, _) async => null,
        deviceHeaders: () async => {hwidHeader: 'DEVICE'},
      );

      expect(received.value(hwidHeader), isNull);
    });

    test('a device limit fails the update and keeps the saved file', () async {
      loadAppLocalizations(const Locale('en'));
      final profile = Profile.normal(
        url: 'http://127.0.0.1:${server.port}/sub',
      );
      final savedFile = await profile.file;
      await savedFile.writeAsString('proxies: [kept]');
      replyHeaders = {
        deviceLimitReachedHeader: 'true',
        announceHeader:
            'base64:${base64.encode(utf8.encode('Remove a device'))}',
      };

      await expectLater(
        profile.update(
          validate: (_, _) async => null,
          deviceHeaders: () async => {hwidHeader: 'DEVICE'},
        ),
        throwsA(
          isA<MessageException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains(currentAppLocalizations.deviceLimitReached),
              contains('Remove a device'),
            ),
          ),
        ),
      );
      expect(await savedFile.readAsString(), 'proxies: [kept]');
    });

    test('URL credentials win over an Authorization header', () async {
      final profile = Profile.normal(
        url: 'http://me:pw@127.0.0.1:${server.port}/sub',
      ).copyWith(headers: {'Authorization': 'Bearer token'});

      await profile.update(validate: (_, _) async => null);

      expect(received[HttpHeaders.authorizationHeader], [
        'Basic ${base64.encode(utf8.encode('me:pw'))}',
      ]);
    });
  });
}
