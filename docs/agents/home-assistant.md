# Home Assistant

Events and the light setup. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Home Assistant (#111)

* Quizmo fires `quizmo_*` events through the Home Assistant REST API (`core/net/home_assistant.dart`,
  `HomeAssistantSender`: fire and forget, queued with a gap, oldest dropped). Devices are controlled by automations in
  Home Assistant (`docs/home-assistant.md`), never by Quizmo.
* Events come from `quizmoEvents(before, after)` (`core/models/quizmo_events.dart`) over **redacted guest snapshots**
  (TV view) plus the answer clock marks (`quizmoTimeMarks`); never derive one from host-only data. Only the real host
  sends (`HomeAssistantBridge` in `HostDashboardPage`, never the preview, players, TVs or the relay). Address and token
  are per host device in secure storage (`HomeAssistantStore`), not part of the quiz.
* Light setup (#202): `HomeAssistantLights` (`core/net/home_assistant_lights.dart`) reads the lights and writes the one
  automation `quizmo_lights` (`quizmoLightAutomation`, pure) through the interface of Home Assistant's automation editor;
  `HomeAssistantLightsDialog` is its view. Chosen lights, mood and a fingerprint stand in the automation's own
  `variables`, so nothing is stored in Quizmo, and a changed fingerprint means edited by hand: ask before overwriting.
  Only chosen lights are targeted, `rgb_color` only for lights with colour, nothing flashes faster than twice a second.
  A new event the lights should react to needs a trigger and an effect there. `quizmo_game_aborted` (reset, or the host
  leaves: `HomeAssistantSender.closeWith`) gives the lights back.
