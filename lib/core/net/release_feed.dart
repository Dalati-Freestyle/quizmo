/// Reads the published Quizmo releases from GitHub (#85, #86). Pure Dart.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/app_release.dart';

/// Where the releases are published.
const kReleaseRepository = 'Dalati-Freestyle/quizmo';

/// The page with the newest production downloads.
final kLatestReleasePage = Uri.parse(
  'https://github.com/$kReleaseRepository/releases/latest',
);

/// The GitHub API list of releases, newest first.
final kReleasesApi = Uri.parse(
  'https://api.github.com/repos/$kReleaseRepository/releases?per_page=30',
);

/// Loads and parses the releases. Sends no data about the user or device.
Future<List<AppRelease>> fetchReleases(http.Client client) async {
  final response = await client
      .get(
        kReleasesApi,
        headers: const {'Accept': 'application/vnd.github+json'},
      )
      .timeout(const Duration(seconds: 15));
  if (response.statusCode != 200) {
    throw http.ClientException(
      'GitHub answered ${response.statusCode}',
      kReleasesApi,
    );
  }
  return AppRelease.listFromGitHub(jsonDecode(utf8.decode(response.bodyBytes)));
}

/// Reads `SHA256SUMS.txt` (`<hex>  <file name>` per line) into name → hash.
Map<String, String> parseSha256Sums(String text) => {
  for (final line in const LineSplitter().convert(text))
    if (RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line.trim())
        case final match?)
      match[2]!.trim(): match[1]!.toLowerCase(),
};
