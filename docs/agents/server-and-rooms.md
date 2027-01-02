# Server, rooms and connections

The hub, room size, snapshots, the relay, private servers, internet games and encrypted rooms. Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Broadcasts and room size (#121)

* `SocketHub` encodes the shared guest snapshot once per broadcast (`GameSnapshotMessage.encodedGame`); only
  personalized parts are built per connection. Broadcasts go out at most every `SocketHub.broadcastInterval` (40 ms:
  the first change at once, later ones together at the end of the window). Never order anything by send time.
* Room size (#152): `RoomLimits` (`core/models/room_limits.dart`) replaces the fixed 128. `devices` counts every
  socket (players, TVs, co-hosts), `reservedScreens` of them are kept for TVs and co-hosts, so players (and lobby
  browsers) get at most `limits.players` places; a device beyond gets `roomFull` with the number in force and the log
  warns. Default 128 devices / 8 kept, allowed 2 to `RoomLimits.maxDevices` (300, the largest step the load test
  ran). The host sets it under Settings → advanced (`RoomLimitSettings`, `RoomLimitSettingsStore`; applies to the next
  room that is opened); the relay reads `QUIZMO_MAX_ROOM_DEVICES` (`InternetServer.maxGuestsFrom`, invalid values
  stop the start) and tells the host (`maxDevices` in the `room` message): `RelayHost` uses the smaller of both. Keep
  128 as default wherever nothing was measured (Android host, relay in a container, real Wi-Fi); never raise a default
  without a run of the load test on that kind of host.
* Join line (#152): join requests go through `SocketHub._joinLine`. The hub starts at most `joinBatchSize` joins per
  turn of the event loop (so buzzer presses and clock probes get their turn during a stampede), holds the room's
  snapshot while joins are under way (at most `joinBroadcastHold`, so a stampede is a few snapshots instead of one
  per join) and tells everybody who waits that the host is alive (`JoinQueuedMessage` with the number of joins ahead,
  repeated every `joinLineHeartbeat`). Never make a join wait for the save of the joins before it: all joins under
  way share the next save (a first version let them in group by group and was twice as slow, with slow storage far
  worse). The line orders admissions only: never derive anything about the game (buzzer, answers) from it. `QuizClient` counts its join timeout from the last
  sign of life, not from the request, and repeats a failed attempt with `RetryBackoff` (exponential, with jitter; a
  refusal by the host is final and never retried). Reconnects of the player page use the same backoff. Clients before
  1.9.0 ignore `joinQueued` like every unknown server message and keep their fixed 10 s timeout.
* Snapshot size (#152): guests get the score history of the question on stage only (`ScoreState.forGuests`, in
  `GameState.redactedForPlayers`; the whole history once the game is finished or in the final review), so a snapshot
  no longer grows with every question. Never put a list that grows with players × questions into the guest snapshot.
  Clients that send `snapshotDeltas` with `JoinRequest` / `WatchRequest` (every `QuizClient` since 1.9.0) get only
  the top-level fields of the guest game that changed since their revision (`GameDelta`: revision, base, removed;
  the frame's `game` holds just those fields, `players` stays empty) plus a `RosterDelta` (revision, base, upsert,
  remove). The hub keeps the last `_rosterLogLength` changes of both; a client further behind (new socket, resync)
  gets everything. A personalized game (Meme-Party, poker stakes, team jokers) is compared with what that very
  connection holds (`_OwnGame`, #216): built only from `personalizedFor`, so a delta never tells more than the whole view
  would. `GameState.personalFieldsToJson` must name every field `personalizedFor` may change. Clients that also send
  `partDeltas` (since 1.11.0) get `meme` part by part (`GameDelta.parts`), others the field as a whole; a change between
  shared and own game, and a resync, start whole again. `QuizClient` merges fields and roster
  before anybody sees the snapshot and sends `SnapshotResyncRequest` when a delta does not fit or does not read.
  Older clients get the whole game as before; never stop sending it to clients that did not ask.
  `test/backend/snapshot_delta_test.dart` checks after every step that the merged game equals the guest snapshot.
* Relay fan-out (#152): a `RelayHost` groups the snapshots of one broadcast by their shared part (`SplicedFrame`:
  head + shared game + tail) and sends `{"type":"spliced","shared":…,"frames":[[id,head,tail],…]}` once; the relay
  joins the frame per guest. Only when the relay announced `fanout` in its `room` message; otherwise whole frames.
  Any other frame to the relay flushes the group first, so every guest keeps the order of its frames.
* A snapshot waits for the save of the game (`persistRecovery`). Never drop it only because a newer change came
  meanwhile (`_broadcastCommitted` skips it only when it would repeat the last one): large rooms have large save files,
  and a room that changed faster than the host saved heard nothing while it stayed busy (#152,
  `test/backend/broadcast_under_load_test.dart`).
* Every state asks twice for its save (engine listener and broadcast). `SessionRecovery` writes only what is not in the
  store yet and completes each caller with its own save (`_ensureSaved`, #216); a notice or a measured clock alone is no
  reason to save. `checkpoint()` always writes (the running clock every second, the page going away, "Retry").
* **A save must not get slower with the game** (#258): everything the host sends waits for it. `SessionCheckpoint.encode`
  encodes finished rounds and corrections once per object (`_PayloadWriter.finished`) and only appends them later; a new
  list in `GameState` that grows with every question belongs there too. Never serialize media (or whole questions) just
  to throw them away: `MediaAsset.withoutData` / `handingOver`. Measure with `tool/bench/long_game.dart`
  (`--jeopardy`), results in `docs/performance.md`, section 8.
* Measured clocks of players stay with the host: `redactedForPlayers` drops them (`Player.withoutClock`), and a state
  that differs in nothing else (`GameState.sameButClocks`) is neither saved nor sent to the room.
* Load test: `tool/bench/load_test.dart` (steps up to 500, `--stampede` for everybody at the same instant), results
  in `docs/performance.md`; rerun it when touching the hub. `test/backend/join_stampede_test.dart` is its small fixed
  step for CI: it checks outcomes (nobody turned away, buzzer order by host timestamp), never timings.

## Private servers (Basic Auth + access links)

* The relay never authenticates itself; a reverse proxy does (`deploy/Caddyfile.basic-auth`). With
  `QUIZMO_ACCESS_KEY` set, `InternetServer` passes the key to the host socket only, and `RelayHost` appends
  `?quizmo_key=` (`kAccessKeyParameter`) to the invitation and TV links. The proxy trades it for a cookie.
* `sessionUri` keeps `quizmo_key` (like `session`) so TV QR codes and player reconnects carry it. Never send the
  key to players over the protocol and never log it.

## Internet room after a lost connection

* The relay derives the room id from a secret key (`_roomIdOf`, SHA-256) and sends the key to the host socket only
  (`key` in the `room` message, which also announces the capability). A host that lost its connection opens
  `/relay/host` again and sends `{"type":"resume","key":…}` to get its old room back; it works without any state, so
  also after a relay restart. Never put the key into a link, a log, a save file or anything a guest receives.
* Close codes: `3001` tells guests that the room is closed for good (the host sent `{"type":"end"}`, or the room is too
  old), any other code that they should keep trying. `RelayHost.stop` must send `end`. While the host is away the room
  is only listed in `_waiting` (`/status` stays 200 for `hostGrace`; 503 instead of 410 during `restartGrace`).
* `RelayHost` keeps endpoint and link (`isReconnecting`), pauses the game and goes on with the saved time once
  everybody who was connected is back, at the latest after `playersReturnTime`; a game that was paused before stays
  paused. An unanswered ping counts as a lost connection.

## Internet games from the apps (#229)

* Installed apps host in the LAN (default) or on an own server (`InternetHostStore`, `presentation/settings/internet_host/`,
  secure storage; `HostPlacePicker` in `ServerControlPanel`). `HostServerCubit(relayAccess:)` reads the choice at every start:
  `null` is `createEmbeddedServer`, otherwise a `RelayHost` on that origin; a browser always hosts on the server of its
  page. Views ask `endpoint.publicUri`, never `kIsWeb`, whether the room is an internet room.
* `RelayAccess` / `RelaySignIn` / `probeRelay` (`core/net/relay_access.dart`): the probe runs before every start and after
  every failed way back (`RelayHost.onReconnectFailed`) and never follows redirects. `HostServerState.signInNeeded` offers
  the sign-in; a renewed one is used by the next attempt, room and link stay. `RelaySignIns.headersFor` gives the app's own
  player and TV views the sign-in, for that origin only.
* Sign-in: `AppSignInRequest` (`core/net/app_sign_in.dart`) opens `/relay/app-login` in the system browser;
  `appSignInPage` seals the proxy's session cookies (allow-list `_sessionCookie`) for the app's key. The relay still
  authenticates nobody and stores nothing. Never put a sign-in or the invitation of an internet room into a log, a link,
  a notification or `GameState`, and never write own cryptography (`package:cryptography`).
* The standalone server (`server/`) compiles files of `lib/` with a pubspec of its own: a package that relay code imports
  must stand in `server/pubspec.yaml` too (`test/core/conditional_imports_test.dart`), or only the Docker build fails.

## Encrypted media over the server (#228, experimental)

* Design, threat model and steps: `docs/plans/encrypted-media-relay.md`; follow it or change it first. Only rooms on an
  internet server are ever encrypted (switch `EncryptedRoomSettings`, Settings → Experimentell, read when a room opens); the
  local network stays as it is.
* `noise_psk.dart` is `Noise_NNpsk0_25519_AESGCM_SHA256`, checked against published vectors; never change it.
  `core/net/sealed_channel.dart` runs it between `RelayHost(roomKey:)` and `QuizClient` (key from `RoomKeys`): the hub
  hears of a guest only after the handshake, the shared part of a snapshot is encrypted once per broadcast
  (`SharedSeal`), and nothing falls back to plain text except a refusal. `test/backend/sealed_relay_test.dart` and
  `sealed_media_test.dart` record everything that passes the relay; extend them with every new way of a message.
* `StreamingAead` is Google Tink's AES-GCM-HKDF streaming format, never change it (`test/fixtures/crypto/tink_streaming.py`
  compares both directions with Tink). `MediaVault` holds a main key that never leaves the host or app; devices get a
  `BlockGrant` per file, only when they may see it, and never through anything the server can read.
* Keys travel between devices as `SessionCode` (QR code read by Quizmo from the live camera, a pasted or a chosen picture,
  `presentation/room_code/`), never in a link: a browser hands everything behind `#` on to the page of a sign-in. A TV shows
  its own code and gets the key sealed (`screen_handover.dart`). Never log, print or store a key in a game file.
* **The room code is the one code a guest needs inside of Quizmo:** it names server, room and key, and on a server with a
  password also its access key (`RoomCode.access`, code version 2; without one it stays version 1, which Quizmo 1.11 reads).
  A browser needs the invitation first, because only the page of the room can read the code. Behind a personal sign-in
  (`Caddyfile.google-auth`) app guests need that sign-in as well.
* **Live scanner:** `scan_code_page.dart` is loaded deferred; `camera/` picks the camera by conditional export
  (`getUserMedia` in browsers, `camera_android_camerax` in the app; never the package `camera`, its browser part would
  ship with the player). `offersLiveCamera` says whether "Code scannen" is shown: phones and tablets, HTTPS only. A code
  that is not the one asked for never ends the scan. No picture is kept or sent. Browsers need
  `Permissions-Policy: camera=(self)` from the relay (`internet_server.dart`) **and** from every proxy before it
  (`deploy/Caddyfile*`): `camera=()` bars the scanner without a word.
* **Room code on the TV:** only when the host switches it on (`GameState.tvRoomCode`, `SetTvRoomCodeEvent`), since everybody
  who sees the screen or a stream of it can join and read along. `HostServerCubit` switches it off with every new room. The
  flag says nothing about the key: a TV draws the code from its own `RoomKeys` (`roomCodeOf(joinUri)`), so the host's
  TV preview matches. Invitation and room code stay two codes, numbered and labelled.
* Block store: `backend/room_blocks.dart` (limits, one answer for everything that is not there, blocks go with the room),
  filled by the host over `/relay/blocks` (`BlockUploader`). `MemeBlocks` uploads what the party shows next, each picture
  once, and names the grants for a view (`memesInView`, the same rule as `MemeState.mayStream` / `mayShowOnTv`; a test
  compares them); they travel as `MediaGrantsMessage`. `/api/media` of such a room is sealed (`core/net/sealed_media.dart`).
* **Fixed sets:** `tool/import_meme_store.dart` writes encrypted blocks and the key file on the operator's machine; the server
  serves single blocks (`backend/fixed_blocks.dart`, `/blocks/<id>` and inside a room) and learns nothing about them. In a
  room on the same server `MemeBlocks` only hands out grants, nothing is uploaded. **Only the files named in
  `test/core/library_key_users_test.dart` touch the `LibraryKey`**; it never goes into a log, an export, a sync, a link or the
  server. `LibraryKeyVault` keeps it: the secure storage in apps, a Web Crypto handle that is not handed out in browsers
  (`LibraryKey.unreadable`, so never call `text` or `bytes` without asking `readable`).
* **Changing fixed sets (#260):** `/library/<id>` (`backend/library_store.dart`, contract in `deploy/README.md`; the meme bot
  relies on it, so only add to it) writes into the folder `FixedBlocks` serves, for whoever has one of
  `QUIZMO_LIBRARY_TOKENS`. The server learns neither names nor what belongs together; it only compares versions (`ETag`). Keep
  the order in `core/net/meme_library_writer.dart`: pictures, then set blocks, at last the list with `If-Match`; on 412 the
  change is **made again on the newer list**, never sent again as it was. Edit the raw JSON so that fields of a newer app stay.
  Boxes, crop and names of templates give a set no new version (`MemeServerSetInfo.hash` tells that something changed).
  Removing is two steps with a day each (`LibraryStore.grace`), because games and uploads under way need the blocks. The
  token (`LibraryWriteTokenStore`) is for one server, in installed apps only, never in a log, an export or a sync.
* **Unlocking a device:** the key file stays with the operator. A new device shows a `DeviceCode` (its public key, a one-time
  secret) and waits at `/relay/unlock/<device>`; a device with the key file reads it, **has the 15 digit number typed in** that
  the new device shows apart from the code (`DeviceCode.checkNumber`, PBKDF2; never show it on the sending device, never
  change how it is made) and sends the key sealed for it (`core/net/device_unlock.dart`, HPKE of RFC 9180 in `hpke_psk.dart`, never change it). A device unlocked that way
  (`received`) offers no way to pass the key on. It takes only a key whose catalog is on its server.

## Hosting in the background (#212)

* **Hosting in the background (#212):** while a room is open the Android host runs `HostService` (foreground service
  `specialUse`, notification, partial wake lock, Wi-Fi lock), started and stopped by `HostServerCubit` through
  `hosting_keepalive.dart`; without it Android freezes the app and every guest loses the host.
