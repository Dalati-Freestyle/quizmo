/// Releases of the installed apps on GitHub and the update rules per
/// release channel (#85, #86). Pure Dart.
library;

/// Which releases an installed app follows. Set at build time with
/// `--dart-define=QUIZMO_CHANNEL=beta` (release pipeline); everything else is
/// a production build.
enum ReleaseChannel {
  production,
  beta;

  /// The channel of this build.
  static const ReleaseChannel current =
      String.fromEnvironment('QUIZMO_CHANNEL') == 'beta' ? beta : production;
}

/// `MAJOR.MINOR.PATCH`, optionally with the build number of the platform build.
final class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, {this.build});

  /// Reads `1.6.0`, `v1.6.0-beta` or `1.6.0+99`; [build] wins over a `+` part.
  static AppVersion? tryParse(String text, {int? build}) {
    final match = RegExp(
      r'^v?(\d+)\.(\d+)\.(\d+)(?:-[0-9A-Za-z.-]+)?(?:\+(\d+))?$',
    ).firstMatch(text.trim());
    if (match == null) return null;
    return AppVersion(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      build: build ?? (match[4] == null ? null : int.parse(match[4]!)),
    );
  }

  final int major;
  final int minor;
  final int patch;

  /// Build number, unknown for old beta releases.
  final int? build;

  /// Compares the semantic version only, never the build.
  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool sameVersionAs(AppVersion other) => compareTo(other) == 0;

  /// `1.6.0`, without the build.
  String get name => '$major.$minor.$patch';

  @override
  String toString() => build == null ? name : '$name+$build';
}

/// The download of one platform in a release.
final class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.url, this.size});

  final String name;
  final Uri url;
  final int? size;
}

/// One published release on GitHub.
final class AppRelease {
  const AppRelease({
    required this.version,
    required this.beta,
    required this.page,
    this.assets = const [],
    this.notes = const {},
  });

  /// Marker the release pipeline writes into the release notes, so betas of
  /// the same version can be told apart by their build.
  static final _buildMarker = RegExp(r'quizmo-build:\s*(\d+)');

  /// The patch notes for users the release pipeline puts on top of the
  /// release text (#151, `tool/release_notes.cjs`), per language.
  static final _notesBlock = RegExp(
    r'<!-- quizmo-notes:(de|en) -->([\s\S]*?)<!-- /quizmo-notes:\1 -->',
  );

  /// Reads the GitHub API answer of `GET /repos/{owner}/{repo}/releases`.
  /// Drafts and entries that are no Quizmo version are skipped.
  static List<AppRelease> listFromGitHub(Object? json) {
    if (json is! List) throw const FormatException('Release list expected');
    return [
      for (final entry in json)
        if (entry is Map && entry['draft'] != true) ?_fromGitHub(entry),
    ];
  }

  static AppRelease? _fromGitHub(Map<dynamic, dynamic> json) {
    final tag = json['tag_name'];
    final page = Uri.tryParse('${json['html_url'] ?? ''}');
    if (tag is! String || page == null) return null;
    final body = json['body'];
    final marker = body is String ? _buildMarker.firstMatch(body) : null;
    final build = marker?.group(1);
    final version = AppVersion.tryParse(
      tag,
      build: build == null ? null : int.parse(build),
    );
    if (version == null) return null;
    final assets = json['assets'];
    return AppRelease(
      version: version,
      beta: json['prerelease'] == true,
      page: page,
      notes: {
        if (body is String)
          for (final block in _notesBlock.allMatches(body))
            if (block[2]!.trim().isNotEmpty) block[1]!: block[2]!.trim(),
      },
      assets: [
        if (assets is List)
          for (final asset in assets)
            if (asset is Map &&
                asset['name'] is String &&
                Uri.tryParse('${asset['browser_download_url']}') != null)
              ReleaseAsset(
                name: asset['name'] as String,
                url: Uri.parse('${asset['browser_download_url']}'),
                size: asset['size'] is int ? asset['size'] as int : null,
              ),
      ],
    );
  }

  final AppVersion version;
  final bool beta;

  /// The release page on GitHub.
  final Uri page;
  final List<ReleaseAsset> assets;

  /// Patch notes of this release as Markdown by language (`de`, `en`); empty
  /// for releases published before the notes existed or without notes.
  final Map<String, String> notes;

  /// The notes in German for [german], English otherwise, falling back to
  /// the other language; `null` when the release has none.
  String? notesFor({required bool german}) =>
      notes[german ? 'de' : 'en'] ?? notes[german ? 'en' : 'de'];

  /// The asset whose name ends with [suffix] (e.g. `-android.apk`).
  ReleaseAsset? assetEndingWith(String suffix) {
    for (final asset in assets) {
      if (asset.name.endsWith(suffix)) return asset;
    }
    return null;
  }

  /// `1.6.0` or `1.6.0 Beta (Build 99)`.
  String get label {
    if (!beta) return version.name;
    final build = version.build;
    return build == null
        ? '${version.name} Beta'
        : '${version.name} Beta (Build $build)';
  }
}

/// What an update check found.
final class UpdateFindings {
  const UpdateFindings({this.update, this.newerBeta});

  /// The release the installed app should move to, if any.
  final AppRelease? update;

  /// For production apps: a beta newer than both the app and [update]
  /// (shown as a hint in the settings only).
  final AppRelease? newerBeta;
}

/// Applies the rules of the [channel] to the published [releases]:
///
/// * production apps are offered newer production releases only; a newer
///   beta is reported separately in [UpdateFindings.newerBeta];
/// * beta apps are offered a newer beta (a higher version, or the same
///   version with a higher build) and the production release of their
///   version or a later one.
UpdateFindings findUpdates({
  required AppVersion installed,
  required ReleaseChannel channel,
  required Iterable<AppRelease> releases,
}) {
  AppRelease? best;
  AppRelease? beta;
  for (final release in releases) {
    final version = release.version;
    final newer = switch ((channel, release.beta)) {
      (ReleaseChannel.production, false) => version.compareTo(installed) > 0,
      (ReleaseChannel.production, true) => false,
      (ReleaseChannel.beta, false) => version.compareTo(installed) >= 0,
      (ReleaseChannel.beta, true) =>
        version.compareTo(installed) > 0 ||
            (version.sameVersionAs(installed) &&
                version.build != null &&
                installed.build != null &&
                version.build! > installed.build!),
    };
    if (newer && (best == null || _ranksAbove(release, best))) best = release;
    if (channel == ReleaseChannel.production &&
        release.beta &&
        version.compareTo(installed) > 0 &&
        (beta == null || _ranksAbove(release, beta))) {
      beta = release;
    }
  }
  if (beta != null &&
      best != null &&
      beta.version.compareTo(best.version) <= 0) {
    beta = null;
  }
  return UpdateFindings(update: best, newerBeta: beta);
}

/// Higher version first; at the same version production before beta, then
/// the higher build.
bool _ranksAbove(AppRelease a, AppRelease b) {
  final order = a.version.compareTo(b.version);
  if (order != 0) return order > 0;
  if (a.beta != b.beta) return !a.beta;
  return (a.version.build ?? 0) > (b.version.build ?? 0);
}
