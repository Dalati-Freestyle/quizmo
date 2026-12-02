/// Update hint of the installed apps (#85), the self-update (#86) and the
/// download link of the browser version (#87).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/app_release.dart';
import '../../core/net/release_feed.dart';
import '../l10n/app_localizations.dart';
import 'self_update.dart';

/// Whether the installed app looks for updates when it starts.
class UpdateSettings {
  UpdateSettings();

  static UpdateSettings instance = UpdateSettings();

  static const _key = 'quizmo.update-check';

  late final _preferences = SharedPreferencesAsync();
  final enabled = ValueNotifier<bool>(true);
  Future<void>? _loading;

  Future<void> load() => _loading ??= () async {
    try {
      enabled.value = await _preferences.getBool(_key) ?? true;
    } on Object {
      // Without storage the check stays on.
    }
  }();

  Future<void> save(bool value) async {
    enabled.value = value;
    try {
      await _preferences.setBool(_key, value);
    } on Object {
      // The choice still holds for this run.
    }
  }
}

/// State of the update check.
sealed class UpdateStatus {
  const UpdateStatus();
}

final class UpdateIdle extends UpdateStatus {
  const UpdateIdle();
}

final class UpdateChecking extends UpdateStatus {
  const UpdateChecking();
}

final class UpdateChecked extends UpdateStatus {
  const UpdateChecked(this.installed, this.findings);

  final AppVersion installed;
  final UpdateFindings findings;
}

final class UpdateFailed extends UpdateStatus {
  const UpdateFailed(this.error);

  final Object error;
}

/// Loads the installed version (platform build: exe or APK).
typedef InstalledVersionLoader = Future<AppVersion?> Function();

Future<AppVersion?> _installedVersion() async {
  final info = await PackageInfo.fromPlatform();
  return AppVersion.tryParse(
    info.version,
    build: int.tryParse(info.buildNumber),
  );
}

Future<List<AppRelease>> _githubReleases() async {
  final client = http.Client();
  try {
    return await fetchReleases(client);
  } finally {
    client.close();
  }
}

/// The update check of this app run. Browsers never check: the web player
/// always comes from the host or the website.
class AppUpdates {
  AppUpdates({
    Future<List<AppRelease>> Function()? loadReleases,
    InstalledVersionLoader? loadInstalled,
    this.channel = ReleaseChannel.current,
    this.supported = !kIsWeb,
  }) : _loadReleases = loadReleases ?? _githubReleases,
       _loadInstalled = loadInstalled ?? _installedVersion;

  static AppUpdates instance = AppUpdates();

  final Future<List<AppRelease>> Function() _loadReleases;
  final InstalledVersionLoader _loadInstalled;
  final ReleaseChannel channel;

  /// Installed apps only.
  final bool supported;

  final status = ValueNotifier<UpdateStatus>(const UpdateIdle());

  /// "Später" hides the hint on the start page for this run.
  final dismissed = ValueNotifier<bool>(false);

  bool _started = false;

  /// Checks once per run, unless switched off in the settings.
  Future<void> checkOnStart() async {
    if (!supported || _started) return;
    _started = true;
    await UpdateSettings.instance.load();
    if (UpdateSettings.instance.enabled.value) await check();
  }

  /// Asks GitHub now (also when switched off: the user pressed the button).
  Future<void> check() async {
    if (!supported || status.value is UpdateChecking) return;
    status.value = const UpdateChecking();
    try {
      final installed = await _loadInstalled();
      if (installed == null) throw const FormatException('Unknown version');
      final releases = await _loadReleases();
      status.value = UpdateChecked(
        installed,
        findUpdates(installed: installed, channel: channel, releases: releases),
      );
    } on Object catch (error) {
      status.value = UpdateFailed(error);
    }
  }
}

Future<void> _openPage(Uri page) =>
    launchUrl(page, mode: LaunchMode.externalApplication);

/// Downloads, verifies and installs [release] after a confirmation, with a
/// progress dialog; browsers and other platforms open the release page.
Future<void> installUpdate(BuildContext context, AppRelease release) async {
  if (!selfUpdateSupported) {
    await _openPage(release.page);
    return;
  }
  final windows = defaultTargetPlatform == TargetPlatform.windows;
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.tr('Quizmo {0} installieren?', [release.label])),
      content: Text(
        windows
            ? context.tr(
                'Quizmo lädt das Update von GitHub, prüft die Prüfsumme und installiert es. Die App wird dafür geschlossen, ein laufendes Spiel endet. Windows fragt nach Administratorrechten; danach startet Quizmo neu.',
              )
            : context.tr(
                'Quizmo lädt das Update von GitHub und prüft die Prüfsumme. Android fragt danach, ob das Update installiert werden darf; Quizzes und Einstellungen bleiben erhalten.',
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.tr('Abbrechen')),
        ),
        FilledButton(
          key: const ValueKey('update-confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.tr('Aktualisieren')),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final progress = ValueNotifier<double?>(null);
  final permission = context.tr(
    'Erlaube Quizmo „Unbekannte Apps installieren“ und tippe dann erneut auf „Aktualisieren“.',
  );
  String failed(SelfUpdateException error) =>
      context.tr(error.messageKey, error.args);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Update wird geladen')),
        content: ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (context, value, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(value: value),
              const SizedBox(height: 12),
              Text(value == null ? '' : '${(value * 100).round()} %'),
            ],
          ),
        ),
      ),
    ),
  );
  String? message;
  try {
    final outcome = await installRelease(
      release,
      onProgress: (value) => progress.value = value,
    );
    if (outcome == SelfUpdateOutcome.needsInstallPermission) {
      message = permission;
    }
  } on SelfUpdateException catch (error) {
    message = failed(error);
  } finally {
    navigator.pop();
    progress.dispose();
  }
  if (message != null) {
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Hint on the start page when the installed app is out of date (#85).
class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key, this.updates});

  /// Overrides the app run's check (tests).
  final AppUpdates? updates;

  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> {
  AppUpdates get _updates => widget.updates ?? AppUpdates.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_updates.checkOnStart());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_updates.status, _updates.dismissed]),
    builder: (context, _) {
      final status = _updates.status.value;
      if (_updates.dismissed.value || status is! UpdateChecked) {
        return const SizedBox.shrink();
      }
      final update = status.findings.update;
      if (update == null) return const SizedBox.shrink();
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Card(
          key: const ValueKey('update-banner'),
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.system_update_alt,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        context.tr('Quizmo {0} ist verfügbar', [update.label]),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr('Installiert: {0}', [status.installed]),
                  style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('update-install'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => installUpdate(context, update),
                      icon: const Icon(Icons.download),
                      label: Text(
                        selfUpdateSupported
                            ? context.tr('Aktualisieren')
                            : context.tr('Herunterladen'),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _openPage(update.page),
                      child: Text(context.tr('Was ist neu?')),
                    ),
                    TextButton(
                      key: const ValueKey('update-dismiss'),
                      onPressed: () => _updates.dismissed.value = true,
                      child: Text(context.tr('Später')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Settings section of installed apps: switch, manual check, update and the
/// hint on a newer beta for production apps (#85).
class UpdateSettingsSection extends StatefulWidget {
  const UpdateSettingsSection({super.key, this.updates});

  final AppUpdates? updates;

  @override
  State<UpdateSettingsSection> createState() => _UpdateSettingsSectionState();
}

class _UpdateSettingsSectionState extends State<UpdateSettingsSection> {
  AppUpdates get _updates => widget.updates ?? AppUpdates.instance;
  final _settings = UpdateSettings.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_settings.load());
    if (_updates.status.value is UpdateIdle) unawaited(_updates.check());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_updates.status, _settings.enabled]),
      builder: (context, _) {
        final status = _updates.status.value;
        final channel = _updates.channel == ReleaseChannel.beta
            ? context.tr('Beta')
            : context.tr('Produktion');
        final text = switch (status) {
          UpdateIdle() => '',
          UpdateChecking() => context.tr('Suche nach Updates …'),
          UpdateFailed() => context.tr(
            'Die Update-Prüfung ist fehlgeschlagen. Ist das Gerät mit dem Internet verbunden?',
          ),
          UpdateChecked(:final findings, :final installed) =>
            findings.update == null
                ? context.tr('Quizmo {0} ist aktuell.', [installed])
                : context.tr('Quizmo {0} ist verfügbar', [
                    findings.update!.label,
                  ]),
        };
        final update = status is UpdateChecked ? status.findings.update : null;
        final beta = status is UpdateChecked ? status.findings.newerBeta : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const ValueKey('update-check-switch'),
              contentPadding: EdgeInsets.zero,
              value: _settings.enabled.value,
              onChanged: (on) => unawaited(_settings.save(on)),
              title: Text(context.tr('Beim Start nach Updates suchen')),
              subtitle: Text(
                context.tr(
                  'Fragt GitHub nach neuen Versionen im Kanal {0}. Es werden keine Daten über dich gesendet.',
                  [channel],
                ),
              ),
            ),
            if (text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(text, key: const ValueKey('update-status')),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('update-check-now'),
                  onPressed: status is UpdateChecking ? null : _updates.check,
                  icon: const Icon(Icons.refresh),
                  label: Text(context.tr('Jetzt prüfen')),
                ),
                if (update != null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: () => installUpdate(context, update),
                    icon: const Icon(Icons.download),
                    label: Text(
                      selfUpdateSupported
                          ? context.tr('Aktualisieren')
                          : context.tr('Herunterladen'),
                    ),
                  ),
              ],
            ),
            if (beta != null) ...[
              const SizedBox(height: 12),
              Card(
                key: const ValueKey('update-newer-beta'),
                color: theme.colorScheme.surfaceContainerHighest,
                child: ListTile(
                  leading: const Icon(Icons.science_outlined),
                  title: Text(
                    context.tr('Neuere Beta verfügbar: {0}', [beta.label]),
                  ),
                  subtitle: Text(
                    context.tr(
                      'Betas enthalten neue Funktionen vor der nächsten Version, können aber noch Fehler haben.',
                    ),
                  ),
                  trailing: const Icon(Icons.open_in_new),
                  onTap: () => _openPage(beta.page),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Small link on the browser start page (#87).
class AppDownloadLink extends StatelessWidget {
  const AppDownloadLink({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    key: const ValueKey('app-download-link'),
    onPressed: () => _openPage(kLatestReleasePage),
    icon: const Icon(Icons.install_mobile),
    label: Text(context.tr('Quizmo als App herunterladen')),
  );
}

/// Link to the installable apps for browsers (#87).
class AppDownloadTile extends StatelessWidget {
  const AppDownloadTile({super.key});

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('app-download'),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.install_mobile),
    title: Text(context.tr('Quizmo als App herunterladen')),
    subtitle: Text(
      context.tr(
        'Android-App und Windows-Programm auf GitHub. Die App vibriert zuverlässiger und kann selbst ein Quiz im WLAN veranstalten.',
      ),
    ),
    trailing: const Icon(Icons.open_in_new),
    onTap: () => _openPage(kLatestReleasePage),
  );
}
