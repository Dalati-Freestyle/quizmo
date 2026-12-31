# Design, sounds and vibration

Theme, styles, brightness, colour vision, quiz design, game sounds, vibration. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Design system ("circus at night")

* Widgets come from `package:material_ui/material_ui.dart` (with `cupertino_ui` and the translations of both,
  `GlobalMaterialLocalizations.delegates`), never from `package:flutter/material.dart` or `flutter_localizations`: those
  are the deprecated copy inside Flutter, whose widgets do not see the app's theme (`test/core/conditional_imports_test.dart`).
  A package that still uses the old `Theme` falls back to its defaults; give it its colours explicitly.
* One source of truth: `presentation/common/quizmo_theme.dart` (`buildQuizmoTheme`, `QuizmoSpace`, `QuizmoRadius`,
  `QuizmoMotion`, `QuizmoColors`, `QuizmoFonts`, `QuizmoBackdrop`, `MarqueeLights`). Views take colours from
  `colorScheme` and `QuizmoColors`, never hex values or `Colors.*` (content such as team colours, QR codes, map and
  pin marks excepted), and distances from the tokens. Marquee gold is `primary` in the dark theme and
  `QuizmoColors.marquee` wherever a fill must be gold in both themes; big-top red (`tertiary`) is the rare accent
  (leader, urgent clock, player at the buzzer); errors are rose. The poster face (`textTheme.display*`) is only for
  the few biggest titles, never for prompts.
* Painted building blocks in `presentation/common/circus.dart` (`TicketCard`, `AwningBand`, `Spotlight`,
  `MarqueeFrame`, `FuseBar`): TV, the player's big moments and entry screens; dashboard, editor and settings stay calm.
* Nothing animates without end (tests use `pumpAndSettle`, the TV runs unattended) and everything respects
  `QuizmoMotion.reduced`. Decoration is hidden from screen readers; colour is never the only signal.
* A theme that depends on the game comes from a `ThemeMemory` (`designedTheme`, `memeLookTheme`): two themes made of the
  same parts are not equal, and a new one per snapshot rebuilds every widget below (#216). A new input of such a theme
  belongs into its key.
* Fonts are bundled (`assets/fonts/ui/`, Latin subset, OFL) so LAN guests get them from the host.
* Styles for every mode (#149): `LookStyle` (`core/models/look_style.dart`) is the circus plus the party styles:
  sticker wall (party standard), group chat, arcade, retro desktop, gallery, front page, comic, instant photo or
  video tape. Every style works in the quiz and in the Meme-Party. The host sets the session's style
  (`GameState.lookStyle` for a quiz, default circus, picked in `SocialHostControls`; `MemeState.style` for a party,
  picked in `MemeHostSettings`; both through `SetLookStyleEvent`, `SetMemeStyleEvent` stays for the party; host
  settings, not part of the quiz); `GameState.sessionStyle` is the one to read. The TV always follows it; every
  device may keep it ("Wie die Spielleitung", default) or pick its own in the settings (`LookStyleSettings`,
  `LookStyleChoice`). `QuizDesignTheme.of(game, followDevice:)` applies it (players follow the device, the TV and
  the still TV preview do not): the circus of a quiz is the app's own theme, every other style (and every style of a
  party, the circus included, `CircusSkin`) is a `MemeLook`. `MemeState.shuffleStyle` (`SetMemeStyleShuffleEvent`)
  lets the engine pick another style for every round after the first. A style is a theme plus a `MemeSkin`
  (`presentation/memes/meme_skin.dart`, one file per style in `memes/skins/`, mapped in `memeSkinFor`): palette,
  backdrop, the frame of a meme, clock, progress marks, how a meme arrives and the effects for a vote and a winner.
  `memeLookTheme` builds the theme from the same component themes (`buildQuizmoTheme(scheme:, colors:, plain:)`)
  and sets `QuizmoColors.decorated` to false, which keeps every painted circus block plain; quiz views in a style
  therefore only take its palette and type. The host dashboard and the meme views wrap themselves in
  `MemeLook(style:)`, pushed library pages in the gallery; a quiz design still sets accent, background and font.
  Pickers show `LookStylePreview` cards (`LookStylePicker`). Meme views never ask for the style: they build from
  `MemeFrame`, `MemeClock`, `MemeHighlight`, `MemeProgressDots`, `MemeBackdrop`, `MemeEntrance`, `MemeFx` and
  `MemeCountUp` (`meme_look.dart`). All motion is one-shot (a controller that ends, started by a changed
  `trigger`, optionally after a `delay`: the TV reveals a result from the last place up) and is skipped with
  reduced motion. On the TV a party sounds like its style: `memeSting` (`core/models/tv_sounds.dart`, guest
  snapshots only, silent with the sounds off) picks arrive, vote or win, `GameSounds` plays
  `assets/sounds/meme/<style>_<sting>.wav`. The sounds are synthesized: change or add them in
  `tool/generate_meme_sounds.dart` and run it. A new style: a value in `LookStyle`, a skin, a case in
  `memeSkinFor`, its name in both catalogs, its three sounds in the generator; only bundled fonts.
* Style of the app (#162): `AppLookSettings.style` (device setting "Stil der App", circus by default) themes the
  `MaterialApp` (`appLookTheme`), so every page and dialog outside of a game inherits it as palette and type only.
  `AppLook` stands above the `MaterialApp`: `MemeLook` without a style (meme library, box editor, template review)
  takes `AppLook.styleOf`, and every theme built inside reads `AppLook.brightnessOf`, never the brightness of the
  theme around it (a style may exist in one brightness only). `MemeSkinData.app` marks that look, so a session's style
  still replaces it. TV and TV preview never take it over.
* Brightness (#188): `AppLookSettings.brightness` (dark by default, light, like the system) per device, in and outside of
  a game; skins with a `fixedBrightness` and a quiz design's background win. The TV follows `GameState.tvLight`
  (host switch "TV hell", `SetTvLightEvent`, not part of the quiz) unless its address says `?theme=` or somebody presses T;
  `TvCanvas` shows the same. Every style must read in both: `test/presentation/app_look_test.dart` checks the contrasts.
* Colour vision (#163): `ColorVision` (`core/models/color_vision.dart`, pure Dart: simulation, `distance`, palettes) is a
  device setting (`AppLookSettings.vision`) and, for the TV and its preview, the host setting `GameState.tvColorVision`
  (`SetTvColorVisionEvent`). It reaches views through the theme (`QuizmoColors.vision`, status and error colours in
  `buildQuizmoTheme`). Never paint `Color(team.colorValue)`: use `paintedTeamColor(context, …)`. Files, snapshots,
  protocol and PDF keep the normal colours. `test/core/models/color_vision_test.dart` guards the distances; change the
  palettes only together with it.
* To look at a change, render it: `test/support/design_shots.dart` (`shot(...)`, real fonts) in a throwaway test with
  `flutter test --update-goldens`; do not commit the pictures.
* The pictures of the README (`docs/images/`) come from `dart run tool/readme_images.dart` (scenes in
  `test/support/readme_images.dart`, #237). When a view they show changes visibly, render them again before the release,
  look at every one, and never put real names or addresses into them.

## Quiz design (#97, schema 26)

* `Quiz.design` (`QuizDesign`, `core/models/quiz_design.dart`): logo (image `MediaAsset`), accent and background
  colour (24 bit RGB, `#RRGGBB` in files) and a `QuizFont` (system fonts only: no font files and no font licences
  in the repository; browsers without the font show the standard one). The empty design is the normal look and is
  not written to files.
* `GameState.design` is public; guests get it through `QuizDesign.forGuests` (logo as reference with aspect ratio),
  the logo is always in `visibleGuestMedia`. Text colour is chosen automatically (`prefersLightText`), so the editor
  only warns about the accent and team colours (`QuizDesign.warnings`); warnings never block saving.

## Game sounds

* Every device plays them: TVs, players (`PlayerPage`) and the host (`HostSounds` around dashboard and preview), all
  through `GameSounds` (`common/game_sounds.dart`). Each device is muted with `SoundSettings` (settings → "Töne", on by
  default); `GameState.tvSounds` (host setting, default on, `SetTvSoundsEvent`, switch "Töne" in `SocialHostControls`,
  not part of the quiz) switches them off for everybody. `tvSting(before, after)` and `TvStingCues` (`core/models/tv_sounds.dart`, pure Dart) decide from
  redacted guest snapshots only; the first snapshot after a (re)connect is a baseline and stays silent. The still
  TV preview and the players inside the quiz preview never play (the host around them does); the TV also follows
  `MediaVolume`. Playback failures are swallowed because the sounds only add to what the screen shows.
* `SoundOutput` (`common/sound_output.dart`, conditional export): Web Audio in browsers (one gesture anywhere releases
  the page), just_audio without audio focus in the apps (the phone's music keeps playing). While a browser locks the
  sound, the TV says so (`SoundLockedHint`) and the host gets the `MediaBlockedReport`. Tests hear
  `FakeSoundOutput` (`soundOutputOverride` in `flutter_test_config.dart`).

## Vibration

* "Du bist dran" vibrates with the per-device `VibrationSettings` strength (`VibrationStrength`: Aus/Leicht/Normal/Stark,
  pure data patterns) through `vibrateDevice` (`common/device_vibration.dart`, conditional export): `navigator.vibrate`
  in browsers (its `false` is reported as blocked), the vibrator service on Android (`quizmo/system` channel, `VIBRATE`
  permission). Never go back to `HapticFeedback.vibrate`, which is a 50 ms tick. Failures are shown, never swallowed
  silently; on iOS the setting stays visible but disabled. The device check tap also tests (and unlocks) vibration.
