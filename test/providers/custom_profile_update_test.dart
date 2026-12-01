import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/widgets/profiles.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  test('Profile.canUpdate is true for url and custom with non-empty url', () {
    expect(Profile.normal(url: 'https://example.com').canUpdate, isTrue);
    expect(Profile.normal().canUpdate, isFalse);
    expect(Profile.custom().canUpdate, isFalse);
    expect(
      Profile.custom().copyWith(url: 'https://example.com/cfg.yaml').canUpdate,
      isTrue,
    );
  });

  testWidgets('ProfilesCard shows sync button for custom profile with url', (
    tester,
  ) async {
    final profile = Profile.custom(
      label: 'bibi',
    ).copyWith(url: 'https://example.com/cfg.yaml');
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          child: DashboardDensityScope(
            density: DashboardDensity.standard,
            scale: 1,
            child: SizedBox(width: 320, height: 180, child: ProfilesCard()),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('bibi'), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.sync), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
