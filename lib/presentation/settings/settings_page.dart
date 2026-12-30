import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../diagnostics/device_diagnostics_tile.dart';
import '../l10n/app_localizations.dart';
import '../common/app_update.dart';
import '../common/quizmo_theme.dart';
import 'home_assistant_settings.dart';
import '../memes/server_library/server_library.dart';
import 'internet_host/internet_host_dialog.dart';
import 'app_version_label.dart';
import 'locale_cubit.dart';
import 'example_quiz_settings.dart' deferred as advanced;
import 'media_preload_settings.dart';
import 'app_look_choice.dart';
import 'avatar_settings.dart';
import 'look_style_choice.dart';
import 'reaction_settings.dart';
import 'media_upload_settings.dart';
import 'experimental_settings.dart';
import 'buzzer_timing_settings.dart';
import 'room_limit_settings.dart';
import 'sound_settings.dart';
import 'vibration_settings.dart';
import '../quizmaster/layout/dashboard_layout_settings_page.dart'
    deferred as admin_layout;
import '../quizmaster/wifi/guest_wifi_settings_page.dart'
    deferred as guest_wifi;
import '../quizmaster/tech_check_settings_page.dart'
    deferred as tech_check_settings;
import 'ai_guide_download.dart' deferred as ai_guide;
import 'release_notes_page.dart' deferred as release_notes;

class SettingsButton extends StatelessWidget {
  const SettingsButton({
    this.onExamplesChanged,
    this.hostSettings = true,
    super.key,
  });

  final Future<void> Function()? onExamplesChanged;

  /// Whether host-only entries (admin view, guest Wi-Fi) are offered.
  final bool hostSettings;

  @override
  Widget build(BuildContext context) {
    // Isolated widget previews do not own application preferences.
    final controller = context.read<LocaleCubit?>();
    if (controller == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: context.tr('Settings'),
      icon: const Icon(Icons.settings_outlined),
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BlocProvider.value(
            value: controller,
            child: SettingsPage(
              onExamplesChanged: onExamplesChanged,
              hostSettings: hostSettings,
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    this.onExamplesChanged,
    this.loadVersion,
    this.hostSettings = true,
    this.updates,
    this.loadReleaseNotes,
    super.key,
  });

  /// Overrides where the patch notes come from (tests); defaults to the
  /// files bundled with the app.
  final Future<Map<String, String>> Function()? loadReleaseNotes;

  /// Overrides the app run's update check (tests).
  final AppUpdates? updates;

  final Future<void> Function()? onExamplesChanged;

  /// Whether host-only entries (admin view, guest Wi-Fi) are offered.
  final bool hostSettings;

  /// Overrides how the version is read (tests); defaults to the platform.
  final AppVersionLoader? loadVersion;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final Future<void> _advancedLoad = advanced.loadLibrary();

  Future<void> _open(Future<Widget> Function() load) async {
    final page = await load();
    if (!mounted) return;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _downloadGuide({bool memes = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final saved = context.tr('Anleitung gespeichert.');
    final failed = context.tr('Die Anleitung konnte nicht gespeichert werden.');
    final title = context.tr('KI-Anleitung speichern');
    final german = Localizations.localeOf(context).languageCode == 'de';
    try {
      await ai_guide.loadLibrary();
      final save = memes ? ai_guide.saveAiMemeGuide : ai_guide.saveAiQuizGuide;
      if (await save(dialogTitle: title, german: german)) {
        messenger.showSnackBar(SnackBar(content: Text(saved)));
      }
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  Widget _link({
    required Key key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    IconData trailing = Icons.chevron_right,
  }) => ListTile(
    key: key,
    contentPadding: const EdgeInsets.symmetric(
      horizontal: QuizmoSpace.lg,
      vertical: QuizmoSpace.xs,
    ),
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: Icon(trailing),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Settings'))),
      body: BlocBuilder<LocaleCubit, LocaleSettingsState>(
        builder: (context, state) => ListView(
          // The column keeps a reading width; the list scrolls edge to edge.
          padding: EdgeInsets.symmetric(
            horizontal: ((MediaQuery.sizeOf(context).width - 720) / 2).clamp(
              QuizmoSpace.lg,
              double.infinity,
            ),
            vertical: QuizmoSpace.xl,
          ),
          children: [
            _SettingsSection(
              title: context.tr('Language'),
              description: context.tr(
                'Use the system or browser language, or choose a language for this device.',
              ),
              padded: false,
              children: [
                RadioGroup<LanguagePreference>(
                  groupValue: state.preference,
                  onChanged: (value) {
                    if (value != null) {
                      context.read<LocaleCubit>().select(value);
                    }
                  },
                  child: Column(
                    children: [
                      RadioListTile(
                        value: LanguagePreference.system,
                        title: Text(context.tr('System language')),
                      ),
                      const Divider(indent: QuizmoSpace.lg),
                      const RadioListTile(
                        value: LanguagePreference.de,
                        title: Text('Deutsch'),
                      ),
                      const Divider(indent: QuizmoSpace.lg),
                      const RadioListTile(
                        value: LanguagePreference.en,
                        title: Text('English'),
                      ),
                    ],
                  ),
                ),
                if (state.error != null) ...[
                  const Divider(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      QuizmoSpace.lg,
                      QuizmoSpace.md,
                      QuizmoSpace.sm,
                      QuizmoSpace.sm,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline, color: scheme.error),
                        const SizedBox(width: QuizmoSpace.md),
                        Expanded(
                          child: Text(
                            context.tr(state.error!),
                            style: TextStyle(color: scheme.error),
                          ),
                        ),
                        TextButton(
                          onPressed: () => context.read<LocaleCubit>().select(
                            state.preference,
                          ),
                          child: Text(context.tr('Retry')),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            _SettingsSection(
              title: context.tr('Mein Bild'),
              children: const [AvatarChoice()],
            ),
            _SettingsSection(
              title: context.tr('Stil'),
              children: const [
                AppBrightnessChoice(),
                AppStyleChoice(),
                LookStyleChoice(),
              ],
            ),
            _SettingsSection(
              title: context.tr('Barrierefreiheit'),
              children: const [ColorVisionChoice()],
            ),
            _SettingsSection(
              title: context.tr('Töne'),
              children: const [SoundSwitch()],
            ),
            if (!widget.hostSettings) ...[
              _SettingsSection(
                title: context.tr('Medien'),
                children: const [MediaPreloadSwitch()],
              ),
              _SettingsSection(
                title: context.tr('Reaktionen'),
                children: const [ReactionDisplaySwitch()],
              ),
              _SettingsSection(
                title: context.tr('Vibration'),
                children: const [
                  SizedBox(height: QuizmoSpace.sm),
                  VibrationStrengthTile(),
                  SizedBox(height: QuizmoSpace.sm),
                ],
              ),
            ],
            if (widget.hostSettings)
              _SettingsSection(
                title: context.tr('Spielleitung'),
                padded: false,
                children: [
                  _link(
                    key: const ValueKey('settings-admin-layout'),
                    icon: Icons.dashboard_customize_outlined,
                    title: context.tr('Admin-Ansicht anpassen'),
                    subtitle: context.tr(
                      'Reihenfolge, Farben und sichtbare Bereiche',
                    ),
                    onTap: () => _open(() async {
                      await admin_layout.loadLibrary();
                      return admin_layout.DashboardLayoutSettingsPage();
                    }),
                  ),
                  const Divider(indent: 56),
                  _link(
                    key: const ValueKey('settings-tech-check'),
                    icon: Icons.network_check,
                    title: context.tr('Technikcheck-Grenzwerte'),
                    subtitle: context.tr(
                      'Ab welcher Laufzeit der Technikcheck warnt',
                    ),
                    onTap: () => _open(() async {
                      await tech_check_settings.loadLibrary();
                      return tech_check_settings.TechCheckSettingsPage();
                    }),
                  ),
                  if (!kIsWeb) ...[
                    const Divider(indent: 56),
                    _link(
                      key: const ValueKey('settings-guest-wifi'),
                      icon: Icons.wifi,
                      title: context.tr('Gäste-WLAN'),
                      subtitle: context.tr(
                        'WLAN-Code, der auf dem TV angezeigt werden kann',
                      ),
                      onTap: () => _open(() async {
                        await guest_wifi.loadLibrary();
                        return guest_wifi.GuestWifiSettingsPage();
                      }),
                    ),
                  ],
                  // Internet games from the app (#229).
                  if (!kIsWeb) ...[
                    const Divider(indent: 56),
                    _link(
                      key: const ValueKey('settings-internet-host'),
                      icon: Icons.public,
                      title: context.tr('Eigener Quizmo-Server'),
                      subtitle: context.tr(
                        'Spiele aus der App über das Internet hosten',
                      ),
                      onTap: () => showInternetHostDialog(context),
                    ),
                  ],
                  // The fixed meme sets of that server (#228).
                  if (serverLibrarySupported) ...[
                    const Divider(indent: 56),
                    _link(
                      key: const ValueKey('settings-server-library'),
                      icon: Icons.key_outlined,
                      title: context.tr('Feste Meme-Sets vom Server'),
                      subtitle: context.tr(
                        'Schlüssel für die verschlüsselten Sets deines Servers',
                      ),
                      onTap: () => showServerLibraryDialog(context),
                    ),
                  ],
                  // Smart home events (#111): only the host device in the LAN.
                  if (!kIsWeb) ...[
                    const Divider(indent: 56),
                    _link(
                      key: const ValueKey('settings-home-assistant'),
                      icon: Icons.lightbulb_outline,
                      title: 'Home Assistant',
                      subtitle: context.tr(
                        'Licht und Geräte reagieren auf das Quiz',
                      ),
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (_) => const HomeAssistantDialog(),
                      ),
                    ),
                  ],
                  const Divider(indent: 56),
                  _link(
                    key: const ValueKey('settings-ai-guide'),
                    icon: Icons.auto_awesome_outlined,
                    title: context.tr('Quiz mit KI erstellen'),
                    subtitle: context.tr(
                      'Anleitung für ChatGPT, Claude & Co. herunterladen. Die KI erstellt damit im Gespräch eine importierbare Quizdatei.',
                    ),
                    trailing: Icons.download_outlined,
                    onTap: _downloadGuide,
                  ),
                  // The meme tagging skill (#116).
                  const Divider(indent: 56),
                  _link(
                    key: const ValueKey('settings-ai-meme-guide'),
                    icon: Icons.mood,
                    title: context.tr('Meme-Vorlagen mit KI taggen'),
                    subtitle: context.tr(
                      'Anleitung für ChatGPT, Claude & Co. herunterladen. Die KI schlägt für hochgeladene Meme-Bilder Textfelder vor (z. B. unter jeder Figur); die Datei übernimmst du auf der Seite des Meme-Sets.',
                    ),
                    trailing: Icons.download_outlined,
                    onTap: () => _downloadGuide(memes: true),
                  ),
                ],
              ),
            _SettingsSection(
              title: context.tr(kIsWeb ? 'App' : 'Updates'),
              children: [
                if (kIsWeb)
                  const AppDownloadTile()
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
                    child: UpdateSettingsSection(updates: widget.updates),
                  ),
              ],
            ),
            // Things most people never need, apart from the rest.
            _SettingsSection(
              title: context.tr('Advanced settings'),
              icon: Icons.tune,
              children: [
                const MediaUploadSettings(),
                const Divider(),
                // The size of a hosted room (#152).
                if (widget.hostSettings) ...[
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: QuizmoSpace.md),
                    child: RoomLimitSettings(),
                  ),
                  const Divider(),
                  // The waits around a buzzer (#236).
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: QuizmoSpace.md),
                    child: BuzzerTimingSettings(),
                  ),
                  const Divider(),
                ],
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.md),
                  child: FutureBuilder<void>(
                    future: _advancedLoad,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return Row(
                          children: [
                            Icon(Icons.error_outline, color: scheme.error),
                            const SizedBox(width: QuizmoSpace.md),
                            Expanded(
                              child: Text(
                                context.tr('Could not load advanced settings.'),
                                style: TextStyle(color: scheme.error),
                              ),
                            ),
                          ],
                        );
                      }
                      if (snapshot.connectionState != ConnectionState.done) {
                        // About the height of the loaded content: no jump.
                        return const SizedBox(
                          height: 96,
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      return advanced.ExampleQuizSettings(
                        onChanged: widget.onExamplesChanged,
                      );
                    },
                  ),
                ),
              ],
            ),
            // The technical log of this device (#227), for everybody.
            _SettingsSection(
              title: context.tr('Fehlersuche'),
              children: [
                if (widget.hostSettings) const CollectDiagnosticsSwitch(),
                const DeviceDiagnosticsTile(),
              ],
            ),
            // Switches still being tried out (#211).
            _SettingsSection(
              title: context.tr('Experimentell'),
              icon: Icons.science_outlined,
              children: [
                ExperimentalSettings(
                  host: widget.hostSettings && !kIsWeb,
                  internetHost: widget.hostSettings,
                ),
              ],
            ),
            // Patch notes of every version (#151), bundled with the app:
            // offline, also for players and in the web player. They sit
            // with the version number at the end of the page.
            _SettingsSection(
              title: context.tr('Neuigkeiten'),
              padded: false,
              children: [
                _link(
                  key: const ValueKey('settings-release-notes'),
                  icon: Icons.new_releases_outlined,
                  title: context.tr('Was ist neu?'),
                  subtitle: context.tr(
                    'Was sich in den Versionen von Quizmo geändert hat',
                  ),
                  onTap: () => _open(() async {
                    await release_notes.loadLibrary();
                    final load = widget.loadReleaseNotes;
                    return load == null
                        ? release_notes.ReleaseNotesPage()
                        : release_notes.ReleaseNotesPage(load: load);
                  }),
                ),
              ],
            ),
            widget.loadVersion == null
                ? const AppVersionLabel()
                : AppVersionLabel(load: widget.loadVersion!),
            const SizedBox(height: QuizmoSpace.lg),
          ],
        ),
      ),
    );
  }
}

/// A titled group of settings on one card.
class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.title,
    required this.children,
    this.description,
    this.icon,
    this.padded = true,
  });

  final String title;

  /// What the group is about, under the title.
  final String? description;

  /// Marks a group that stands apart (advanced settings).
  final IconData? icon;
  final List<Widget> children;

  /// Whether the card pads its content; list tiles bring their own padding.
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xs),
            child: Row(
              children: [
                if (icon case final icon?) ...[
                  Icon(icon, size: 20, color: scheme.onSurfaceVariant),
                  const SizedBox(width: QuizmoSpace.sm),
                ],
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                ),
              ],
            ),
          ),
          if (description case final description?) ...[
            const SizedBox(height: QuizmoSpace.xs),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xs),
              child: Text(
                description,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(height: QuizmoSpace.md),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: padded
                  ? const EdgeInsets.symmetric(
                      horizontal: QuizmoSpace.lg,
                      vertical: QuizmoSpace.sm,
                    )
                  : const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
