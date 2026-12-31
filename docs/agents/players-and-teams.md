# Players, teams and social features

Names, team policy, join requests, own pictures, reactions, chat and the co-host. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Names and team policy

* Player and team names go through `cleanDisplayName` / `displayNameProblem` (`core/models/display_name.dart`, pure
  Dart): controls, direction marks and invisible characters are removed, white space collapsed, at most 40 visible
  characters (grapheme clusters), extremely wide characters (e.g. U+FDFD) rejected. Server and engine use the same check.
* `cleanPlayerName` is `cleanDisplayName` for the name typed when joining (game and self-paced run): the whole name "Chris",
  in any spelling of upper and lower case, becomes "Christoph" (#129). Team names and renames by the host stay as typed.
* `GameState.allowTeamRename` / `allowTeamCreation` (host settings, `SetTeamPolicyEvent`, default on, shown in the shared
  players panel) decide what players may do; the host may always. `GameState.teamRenameBlock` is the only rule for player
  renames (off, answers open, at most every `teamRenameInterval`); the server answers with its error code.
* Every rename, new, removed or merged team is logged in `GameState.rosterLog` (host-only, `RosterChange`); the final
  protocol lists it under "Teams und Namen" and report and protocol use the final names everywhere.
* The host manages teams and players in the shared players panel (`TeamAdminList`, `team_admin.dart`):
  `CreateTeamEvent`, `AdminRenameTeamEvent`, `RecolorTeamEvent`, `RenamePlayerEvent` at any time, `RemoveTeamEvent` and
  `MergeTeamsEvent` only between questions (no pick or poker betting waiting). `QuizEngineBloc._withoutTeam` is the one
  place that drops a team: members move, points/chips go with the team (merged or dropped, `ScoreState.withoutTeam`),
  poker eliminations, Jeopardy turn and joker uses (a merge keeps the higher use) stay consistent and recoverable.
* A quiz without teams starts in `SoloMode`. As soon as everybody has a team made in the lobby, `_withModeOfTeams` (in
  `_publish`) switches to `TeamMode`, between questions also in a running game; before the first question it switches back
  when somebody plays alone. `ChangeGameModeEvent` (menu or "Nach Teams werten" in `TeamAdminList`) is the host's own
  choice and ends that. Not in Pokerchips (always teams) and Meme-Party (never).
* "Teams auslosen" (#166): `drawTeams` (`core/engine/team_draw.dart`, sizes differ by one at most, snake draft by
  `lobbyTotals` when balanced), previewed in `TeamDrawDialog`, taken with one `DrawTeamsEvent` (one undo step; removed
  teams are logged one by one so the protocol keeps their names).
* "Rückgängig" (`UndoRosterChangeEvent`) takes back the host's last roster change, kept in memory by `_logRoster`, as
  long as `QuizEngineBloc.undoableRosterChange` allows it (no later roster change, question start, scoring or
  correction). It restores teams, memberships, names, scores, poker, Jeopardy and joker state, keeps connections and
  players who joined meanwhile, and removes the entry from the roster log. It takes back only what the change did
  (`RosterChangeKind`): stakes placed and teams founded since stay.
* Whatever takes a missing participant away (kick, merge, move to another team) calls `_closeWhenNobodyIsMissing`.
* A reset (`_onResetGame`) keeps the host's session settings, the lobby totals and the muted players; a new host setting
  has to be kept there as well.

## Join requests

* With "Neue Teilnehmer bestätigen" every waiting request pops up for the host in `AdmissionRequestDialog`, opened by
  `AdmissionRequestHost` (inside `JeopardyPickConfirmation`, so dashboard and preview share it) whether or not the
  session access section is visible. Several requests share one dialog ("Alle zulassen"); a closed dialog leaves a
  floating counter. Decisions still go through `SessionAccess.decide`; `Admission` carries the requested team.

## Own pictures (#167)

* `AvatarSettings` (per device, `encodeAvatar`: 256 × 256 JPEG drawn anew, at most 40 KB, no metadata) goes to every host
  that says it takes pictures (`JoinAcceptedMessage.avatars`, `AdmissionPendingMessage.avatars`) as one `AvatarMessage`.
  The host keeps them in `engine.avatars` (`PlayerAvatars`, memory only: never log, report or recovery; refuses EXIF and
  anything too large) and hands them to the next quiz of the lobby. Snapshots carry `Player.avatarId` only; the bytes come
  from the media route while the player is in the game. Host: `RemovePlayerAvatarEvent` (for the whole lobby),
  `SetAvatarPolicyEvent` (`GameState.allowAvatars`).
* Views put `PlayerAvatar(playerId)` before the name; it finds picture and initials in the `AvatarScope` of
  `PlayerGameColumn`, `TvScreen` and `buildGameSections` and takes no space while nobody has a picture.

## Reactions and chat (#106, #112)

* Both live outside `GameState` in `SocialFeed` (`core/engine/social_feed.dart`, owned by the engine): reactions are
  anonymous (`Reaction`, fixed emojis), the chat keeps the last 100 messages in memory (`ChatEntry`, plain text through
  `cleanChatText`, at most 200 characters). Only `http(s)`/`www.` addresses become links (`chatRuns`,
  `core/models/chat_links.dart`); they open after `confirmChatLink` shows the full address, never on the TV. Every limit is enforced there (per-player throttles, global reaction rate);
  the hub answers refusals with `SocialRefusal` codes, which the client keeps apart from session errors.
* Host settings are in `GameState` (`reactionPolicy`, `chatEnabled`, `chatOnTv`, host-only `mutedPlayerIds`).
  `GameState.chatOpen` / `reactionsOpen` are the one rule for server and players: the chat is closed while players are
  busy (`playersBusy`: answers or buzzer open, poker betting, pending Jeopardy pick or Daily Double wager). Nothing is
  queued while closed. The host controls both in the shared players section (`SocialHostControls`).
* Team chat (#189): one channel per team in `SocialFeed` (`teamChat`, same limits), open while questions run, in team
  games only (`GameState.teamChatOf` is the one rule; host switch `GameState.teamChat`). It travels as `TeamChatMessage`
  to connected members of that team only, never to TVs, other teams, the host's panel, log or report; players post with
  the separate `TeamChatPostMessage` so an older host refuses it instead of showing it to everybody. The player's
  channel and text never switch by themselves.
* Hub: `ReactionsMessage` (bundled every 300 ms) to TVs and players (#131; players show them through
  `PlayerReactionLayer` in `PlayerGameColumn`: a narrow strip at the right edge, `IgnorePointer`, a counter with reduced
  motion, off per device in `ReactionSettings`), `ChatMessage` (whole history) to players and, with
  `chatOnTv`, to TVs; the relay uses the same hub. Players show `SocialBar` in `PlayerGameColumn` (chat off by default
  per device, `ChatSettings`, which also stores the list height, #134); TVs show `ReactionOverlay` and `TvChatCorner`. The preview feeds the same widgets from
  the engine's streams.

## Co-host remote control (#98)

* The host offers access in the session access section (`CoHostAccessPanel`, host-only): `engine.coHosts`
  (`CoHostRegistry`) holds one random token and the rights (`flow` or `corrections`); revoking replaces it and the hub
  disconnects every co-host. The link is the player address with `?view=cohost&cohost=<token>` (keeps `session` and
  `quizmo_key`), opened by `CoHostPage` (deferred import in `app.dart`).
* A co-host connects with `CoHostRequest`; only that authorised connection receives `CoHostSnapshotMessage` with
  `GameState.coHostView()` (host data without media bytes) – never put host data into player or TV snapshots.
  Commands are the sealed `CoHostCommand` (`core/engine/co_host.dart`), mapped by the hub to the same engine events as
  the host's buttons (the bloc orders concurrent commands); `PointsCommand` needs the corrections right.
