import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/app_release.dart';
import 'package:quizmo/core/net/release_feed.dart';

AppRelease _release(String version, {bool beta = false, int? build}) =>
    AppRelease(
      version: AppVersion.tryParse(version, build: build)!,
      beta: beta,
      page: Uri.parse('https://example.test/$version'),
    );

UpdateFindings _find(
  String installed,
  ReleaseChannel channel,
  List<AppRelease> releases,
) => findUpdates(
  installed: AppVersion.tryParse(installed)!,
  channel: channel,
  releases: releases,
);

void main() {
  test('versions parse tags and build numbers', () {
    expect(AppVersion.tryParse('v1.6.0-beta').toString(), '1.6.0');
    expect(AppVersion.tryParse('1.6.0+99')!.build, 99);
    expect(AppVersion.tryParse('1.6.0', build: 7).toString(), '1.6.0+7');
    expect(AppVersion.tryParse('latest'), isNull);
    expect(
      AppVersion.tryParse('1.10.0')!.compareTo(AppVersion.tryParse('1.9.9')!),
      greaterThan(0),
    );
  });

  test('GitHub answers are read with their build marker, drafts skipped', () {
    final releases = AppRelease.listFromGitHub([
      {
        'tag_name': 'v1.6.0-beta',
        'prerelease': true,
        'html_url': 'https://github.com/x/y/releases/tag/v1.6.0-beta',
        'body': 'Downloads …\n<!-- quizmo-build: 99 -->',
        'assets': [
          {
            'name': 'quizmo-1.6.0-beta-android.apk',
            'browser_download_url': 'https://github.com/x.apk',
            'size': 42,
          },
        ],
      },
      {'tag_name': 'v1.7.0', 'draft': true, 'html_url': 'https://x'},
      {'tag_name': 'nightly', 'html_url': 'https://x'},
      {'tag_name': 'v1.5.2', 'html_url': 'https://x', 'body': null},
    ]);
    expect(releases, hasLength(2));
    expect(releases.first.beta, isTrue);
    expect(releases.first.version.build, 99);
    expect(releases.first.label, '1.6.0 Beta (Build 99)');
    expect(releases.first.assetEndingWith('-android.apk')!.size, 42);
    expect(releases.last.version.build, isNull);
  });

  group('production apps', () {
    test('get newer production releases only and hear of newer betas', () {
      final found = _find('1.5.2+90', ReleaseChannel.production, [
        _release('1.6.0', beta: true, build: 99),
        _release('1.5.2'),
      ]);
      expect(found.update, isNull);
      expect(found.newerBeta!.label, '1.6.0 Beta (Build 99)');
    });

    test('pick the highest production release', () {
      final found = _find('1.4.0+60', ReleaseChannel.production, [
        _release('1.6.0', beta: true, build: 99),
        _release('1.5.2'),
        _release('1.5.0'),
      ]);
      expect(found.update!.version.name, '1.5.2');
      expect(found.newerBeta!.version.name, '1.6.0');
    });

    test('a beta not newer than the offered update is not mentioned', () {
      final found = _find('1.5.0+60', ReleaseChannel.production, [
        _release('1.6.0'),
        _release('1.6.0', beta: true, build: 99),
      ]);
      expect(found.update!.beta, isFalse);
      expect(found.newerBeta, isNull);
    });
  });

  group('beta apps', () {
    test('get a newer build of the same version', () {
      final found = _find('1.6.0+98', ReleaseChannel.beta, [
        _release('1.6.0', beta: true, build: 99),
      ]);
      expect(found.update!.version.build, 99);
      expect(found.newerBeta, isNull);
    });

    test('ignore the same build and unknown builds of their version', () {
      expect(
        _find('1.6.0+99', ReleaseChannel.beta, [
          _release('1.6.0', beta: true, build: 99),
          _release('1.6.0', beta: true),
          _release('1.5.2'),
        ]).update,
        isNull,
      );
    });

    test('get the production release of their version first', () {
      final found = _find('1.6.0+99', ReleaseChannel.beta, [
        _release('1.6.0'),
        _release('1.6.0', beta: true, build: 100),
      ]);
      expect(found.update!.beta, isFalse);
    });

    test('get a higher beta version', () {
      final found = _find('1.6.0+99', ReleaseChannel.beta, [
        _release('1.7.0', beta: true, build: 101),
        _release('1.6.0'),
      ]);
      expect(found.update!.label, '1.7.0 Beta (Build 101)');
    });
  });

  test('SHA256SUMS lines are read', () {
    final hash = 'A' * 64;
    expect(parseSha256Sums('$hash  quizmo.apk\n\nbroken line\n'), {
      'quizmo.apk': 'a' * 64,
    });
  });
}
