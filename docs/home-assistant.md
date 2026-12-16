# Home Assistant: the room plays along (#111)

Quizmo can send events of a running quiz to [Home Assistant](https://www.home-assistant.io/).
Automations in Home Assistant then switch lights, speakers, sockets or scenes. Quizmo itself never
controls a device: it only fires events, so every room decides what happens. For lights Quizmo can
create the automation for you, see below.

* Only the **host device** (Windows or Android app) sends, and only in the **LAN**. Players, TVs, the
  web player and the internet relay never talk to Home Assistant.
* Events are derived from what the **TV** shows. No event tells an answer before the reveal, a hidden
  poker stake or who has answered already.
* Events are fire and forget: a missing or slow Home Assistant never blocks the game. They are sent
  one after the other with a short gap; bursts are dropped from the oldest.

## Setup

1. Home Assistant → your profile → *Security* → *Long-lived access tokens* → create one with an
   **administrator** account (the settings of Quizmo have a button that opens this page).
2. Quizmo → Settings → *Home Assistant*: address (e.g. `http://homeassistant.local:8123`), the token,
   *Send events* on, then *Test*. Home Assistant receives `quizmo_test`
   (Developer tools → Events → listen to `quizmo_test`).

The address and the token stay in the secure storage of the host device; they are not part of a quiz.

## Set up lights without any automation knowledge

Quizmo → Settings → *Home Assistant* → **Set up lights**: tick the lights that should join in, choose how
lively they are and press *Set up*. Quizmo creates one automation, "Quizmo – Lights", in Home Assistant.
*Try it out* plays start, buzzer, countdown, a correct answer and the end.

| Moment | Subtle | Normal | Party |
| --- | --- | --- | --- |
| Question, answers open or closed | 40 % | 40 % | 40 % |
| Last ten seconds | dims slowly | pulses | pulses faster and faster |
| Buzzer | brighter | full brightness | flashes, then full brightness |
| Correct / wrong | brighter / darker | bright / dark | flashes / dark |
| Joker, Daily Double, team out | – | – | flashes |
| End | bright for a moment | pulses | pulses longer |

* Lights that can show colours use the team colour for the buzzer and the end, green and red for the solution.
  All others show the same through brightness.
* When the quiz ends, or the host leaves it early, the lights go back to how they were before. If Quizmo is
  killed in the middle of a quiz, activate the scene `scene.quizmo_before` by hand.
* Nothing flashes faster than twice a second; *Subtle* never flashes.
* Choosing other lights later updates the same automation (id `quizmo_lights`). If you changed it in Home
  Assistant, Quizmo asks before it overwrites your changes. *Remove* deletes it.
* Quizmo uses the interface of Home Assistant's own automation editor, which is not a documented API. When it
  does not work, *Copy automation* puts the automation on the clipboard for the editor's "Edit in YAML" mode.

## Events

| Event | Data | When |
| --- | --- | --- |
| `quizmo_game_started` | – | The host starts the quiz. |
| `quizmo_slide` | `title`, `category` | An interstitial or category slide is shown. |
| `quizmo_question_started` | `kind`, `category`, `number`, `timeLimitSeconds`, `buzzer` | A question is on stage. |
| `quizmo_answers_open` | – | Players may answer (after poker betting: when the betting closes). |
| `quizmo_time_remaining` | `seconds` (30, 20) | Answer clock. |
| `quizmo_final_countdown` | `seconds` (10) | Last ten seconds: start a pulse effect in Home Assistant. |
| `quizmo_answers_closed` | – | The answers closed (time up or everybody answered). |
| `quizmo_buzzer` | `player`, `team`, `color`, `rgb` | Somebody won the buzzer. |
| `quizmo_hint` | `number` | The host shows a hint. |
| `quizmo_revealed` | `answers`, `correct`, `result` (`correct`, `wrong`, `mostlyCorrect`, `mostlyWrong`, `none`) | The solution is shown. |
| `quizmo_snowflake_revealed` | – | A Biggest Snowflake round is resolved. |
| `quizmo_daily_double` | `team`, `color`, `rgb` | A Daily Double was picked. |
| `quizmo_betting_closed` | – | Poker: the host closed the betting. |
| `quizmo_joker` | `joker`, `team`, `color`, `rgb` | A team played a joker. |
| `quizmo_team_out` | `team`, `color`, `rgb` | A team is out (poker without chips, knock-out without lives). |
| `quizmo_game_over` | `team`, `color`, `rgb` of the winner | The quiz is finished. |
| `quizmo_game_aborted` | – | A started quiz was left or reset before its end. |

`color` is the name of the Quizmo palette colour (`blue`, `red`, …), `rgb` the colour as `[r, g, b]`.

## Example automations of your own

```yaml
alias: Quizmo – buzzer flash in team colour
trigger:
  - platform: event
    event_type: quizmo_buzzer
action:
  - service: light.turn_on
    target:
      entity_id: light.living_room
    data:
      rgb_color: "{{ trigger.event.data.rgb }}"
      brightness: 255
      flash: short
mode: restart
```

```yaml
alias: Quizmo – last ten seconds
trigger:
  - platform: event
    event_type: quizmo_final_countdown
action:
  - repeat:
      count: 10
      sequence:
        - service: light.turn_on
          target: { entity_id: light.living_room }
          data: { rgb_color: [255, 0, 0], brightness: 255, transition: 0.4 }
        - delay: { milliseconds: 500 }
        - service: light.turn_on
          target: { entity_id: light.living_room }
          data: { brightness: 60, transition: 0.4 }
        - delay: { milliseconds: 500 }
mode: restart
```

Pulses and sequences run in Home Assistant, so Quizmo sends one event and the lights never get flooded
with single commands.
