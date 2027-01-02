# Meme-Party: the game

The party itself: sets of a party, pictures on the devices, engine, scoring, views, captions, feedback. Templates, library, creator and export: [meme-library.md](meme-library.md). Core rules and the index of all topics: [AGENTS.md](../../AGENTS.md).

## Meme-Party (#116, schema 27)

* `MemeFormat` is the one format without questions: it plays meme template **sets** (`MemeSetRef`: fixed set id +
  version UUID). It is the documented exception to "every question kind works in every format"; meme rounds never
  enter the question pool, question statistics or the self-paced mode. A meme quiz has no teams, jokers or slides.
  Hosting one needs no quiz: the library opened for hosting offers "Meme-Party ohne Quiz starten", which hands back an
  unsaved quiz without sets; `prepareMemeHosting` asks for them as before every party.
* **Pictures never travel through the game.** Every device renders memes from its own library (`MemeView`); the wire
  carries template ids, boxes and texts only. The exceptions below load single pictures beside the game. **TVs** (#192): a
  LAN host (never the relay: `WatchAcceptedMessage.memePictures`) serves a watching TV the pictures it shows, one by one
  and never ahead (`MemeState.mayShowOnTv`: the meme on stage, results, played rounds), through the picture route below
  with the TV's own read credential (`x-quizmo-tv`, `SessionAccess.spectatorOf`; a player's credential never works there);
  `TvMemePictures` / `MemeServerPictures.forTv` in the TV page. Players
  report their sets (`MemeSetsAction`); devices without them are not dealt in and see an import button.
* **Sets from the host in the LAN** (#209): the embedded LAN host (never the relay or the preview) offers each of
  the party's local sets as an archive of its own beside the game (`?set=<id>`: `GET /api/memes/archive?check=1`
  only says whether the party plays it and writes nothing, `GET /api/memes/archive` answers `202` while the file is
  written, then `/api/memes/archive/file` in ranges of at most `mediaChunkBytes`; `meme_archive_handler.dart`,
  `FileMemeArchiveOffer` writes one archive at a time, once per set version, into a temporary file in the
  background). Never offer all sets as one archive: a browser holds a download in memory, and a party's sets
  together reached 3 GB. The player's card offers "Vom Host herunterladen" only when the host answers
  (`MemeHostDownload`, `MemeArchiveClient`, `fetchInRanges` with SHA-256 check), fetches and imports the missing sets
  one by one through `importMemeZip`, and a browser refuses a set above `memeHostDownloadBrowserLimit` with a hint to
  use the app or the ZIP import. Nothing of it goes over the socket.
* **Meme pictures from the LAN host (experimental, #211):** host switch `MemeStreamingSettings` (Settings →
  Experimentell, read when a LAN room opens, never the relay) sets `MemeState.streamed` (`SetMemeStreamingEvent`).
  Then every player is dealt in, the engine draws each player's next template plus reroll candidates ahead
  (`MemeState.upcoming` / `rerollQueue`, host-only, `engine_meme_stream.dart`), and `personalizedFor` names what the
  device loads now (`prefetch`: own template + 3 candidates, in the vote the meme on stage + 3). Pictures come from
  `GET /api/memes/picture/<sha256>` (`meme_picture_route_io.dart`: joined players only, `x-quizmo-player`
  credential, only what `MemeState.mayStream` allows, 3 parallel per player, streamed from the media store file).
  Devices use `LanMemeStore` (memory LRU, SHA-256 check) through `MemeServerPictures.forParty(lan:)` and a disk cache
  (`meme_picture_disk.dart`: IndexedDB `quizmo-meme-stream` in browsers, the only storage on plain `http://192.168…`;
  a folder in the apps; device switch `MemePictureCacheSettings`), emptied when the device leaves the party. With the
  switch off nothing of it runs. Measurements: `docs/performance.md` section 4, `tool/bench/meme_stream_host.dart`.
* **Memory of a browser player (#216):** a phone browser reloads the page when it runs out of memory, so in a browser a
  party never loads the bytes of the whole library. `MemeLibraryAccess.loadForParty` reads names and templates only, and
  `DeviceMemePictures` brings single pictures by id (at most 48 MB at a time). `NearScreen` builds pictures only close to
  the visible part of a list, and large GIFs leave the image cache with their view. Views of a party use
  `access.party` / `access.pictures`, never `access.load`; call `release()` after an import.
* **Different states when hosting:** `_PrepareDialog._chooseStates` takes the server's state of a set that is kept in step
  (see [meme-library.md](meme-library.md)) and asks the host for any other set whose version differs; the answer is only the
  `versionId` of the `MemeSetRef`. An unreachable server (`MemeServerAccess.problem`) never blocks a set this device holds.
* **Server sets** (#116, encrypted since #228): a device that has the library key plays fixed sets of its own server (in a
  browser the one of its page) without importing them (`SealedMemeStore`, app-wide `MemeServerAccess`; `problem` says
  why a known server offers none). A quiz still stores plain `MemeSetRef`s (no schema change): `memeSetPlaysFromServer`
  decides at host time from the catalog, `memePartyState` / `memeStateFor` build the templates from the set's metadata, and
  the result is the runtime field `MemeState.serverSetIds`, which is **host-only**: guests see sets like any other and
  report them missing. They play while the host sends the pictures: always in the LAN (`HostServerCubit._sendsMemes`), in
  internet rooms only encrypted; otherwise `MemeHostPanel` says so. Pictures are loaded **one by one, by id, when the
  state shows them** (`MemePictureBytes` inside `MemeServerPictures`, the device's own library first; still placeholder,
  automatic and manual retry; `renderMemeResult` for saving): never preload a set, and never put an id into a guest
  snapshot earlier than before. Lists of templates must build lazily (`MemeTemplateReviewPage`, `MemeSetPage` builds only
  the rows on screen). Box changes of a server template apply to the running game only.
* Engine: `engine_meme.dart`, state `GameState.meme` (`MemeState`): guests get `forGuests` (anonymous slots, no
  authors or ratings before the round result), each player `personalizedFor` (own template, texts, rating,
  `ownMemeOnStage`). Template choice `pickMemeTemplate` (least handed in, then least seen by the player); voting
  order `memeVotingOrder` (random; the best of several orders balances the host-only `MemeState.votingLateness`, #139); points
  `memeRoundPoints` in `scoring_rules.dart` (rating points × (1 + multiplier × approval), × share of memes rated,
  minus the buddy deduction; a Meme Buddy counts as `MemeScoring.buddyLikes` likes, 1.5 by default, #213). Rating points, multiplier, buddy deduction, "no time limits" and "Bewerten ohne Zeitlimit" are host settings
  (`SetMemeScoringEvent`, `SetMemeNoTimeLimitsEvent`, `SetMemeManualVotingEvent`), not part of the quiz.
  Rounds, times, rerolls and extra texts are the quiz's defaults (`MemeFormat`) that the host may override for the
  session in `MemeHostSettings` (`SetMemeRoundSettingsEvent`, #160, kept in `MemeState`, so recovery restores them):
  they apply at once, a changed time counts from `MemeState.phaseStartedAtMicros` (a time already over closes the
  phase like any expiry, 0 lifts the clock), rounds never fall below the rounds played, and rerolls and extra texts
  already used stay (`MemeState.extraTextsThisRound` / `allowedExtraTexts` keep the higher limit for the round).
  A meme rated by everybody (or whose time ran out) stays for `memeVotePause` (`MemeState.votesCompleteAtMicros`);
  ratings in that pause still count, players see their rating at once and are told when one came too late (#136,
  #137). With `manualVoting` the vote has no clock and waits for the host; the autopilot closes writing and moves
  the vote on when no clock does (`nextAutopilotStep`, #135).
* **"Wer war's?"** (guessing the authors): while a meme is rated, everybody also guesses who made it; the answer comes
  with the round result. No phase of its own: `MemeGuessAction` → `GuessMemeAuthorEvent` fills `MemeState.guesses`
  (author → voter → guess, `''` = "no idea", an answer like any other). The vote waits for rating **and** guess
  (`memeVoteWaitsFor` in `meme_party_rules.dart`, the one rule for engine, autopilot and host view); a guess can be changed
  until the meme leaves the stage. Only with at least `MemeGuessResult.minMemes` memes in the round
  (`MemeState.guessesAuthors`). Right guesses give `guessPoints` each (1 by default, 0 = just for fun), booked beside the
  round under `memeGuessScoreId`; the points of the meme itself do not change. `MemeResult.guess` (`right`, `points`) is
  `null` in a round without guesses. **Secret until the result:** guests see that somebody guessed, a player only the own
  guess on the meme on stage, and no answer of the engine may tell whether a guess is right. A choice of the host for the
  session like the finale, off by default; `SetMemeGuessEvent` changes it, but not in the middle of a vote
  (`mayChangeGuess`). Engine `engine_meme_guess.dart`, views `meme_player_guess.dart`, `MemeGuessLine`.
* **Bonus for drawing seldom**: whoever stays with the first template gets `rerollBonusPoints` (2 by default), after one
  reroll half of it (rounded down), after more nothing (`MemeRerollBonus.pointsFor`). Only when somebody likes the meme
  (likes + Meme Buddys > 0) and only with `rerolls` > 0, where drawing again is possible at all
  (`MemeState.rerollBonusOf`). Booked beside the round under `memeRerollBonusScoreId`; the points and the place of the
  meme do not change. `MemeResult.rerollBonus` (`rerolls`, `points`) is `null` for whoever got nothing. How often others
  drew stays theirs until the result. A choice of the host for the session like the finale, off by default;
  `SetMemeRerollBonusEvent` changes it only between two rounds (`mayChangeRerollBonus`), so nobody drew under other
  rules. Engine `engine_meme_reroll_bonus.dart`; the player sees what the template is still worth above "Neu ziehen"
  (`_RerollBonusHint`), everybody the bonus in `MemeTally`.
* **Finale** (#245): after the last round the best meme of every player comes back, everybody picks one favourite, the
  most votes make the "Meme des Abends". A choice of the host for the session, never of the quiz: `MemePartyStore`
  (device, off by default) fills the switches of `prepareMemeHosting`, `memeStateFor` puts it into
  `MemeState.playsFinale` / `finalePoints`, `SetMemeFinaleEvent` changes it until the finale starts. Rules without state in
  `meme_party_rules.dart` (`memeFinalists`: most likes − dislikes, then likes, then the newer one, **Meme Buddys never
  count**, no empty templates; `memeFinaleAhead`: only when somebody can choose between two memes of others), engine in
  `engine_meme_finale.dart`, phases `finaleShow` → `finaleVote` → `finaleResult`, then always `finished`.
  `MemeFinale` only points into `MemeState.history` (round + author), so pictures and permissions are those of played
  rounds. Nobody votes for the own meme; a vote can be changed until everybody voted and `memeVotePause` is over; ties
  share the title. The meme of a removed player leaves the running finale and its votes are free again. Votes are
  secret: guests see that somebody voted (`forGuests`), a player the own choice, never who voted for whom, also not
  afterwards. The show keeps its clock (`MemeFinale.showSeconds`) without time limits too, only `manualVoting` stops it.
  Points (0 = title only) are booked under `memeFinaleScoreId`, which `SessionCheckpoint` accepts only with a settled
  finale. Views: `meme_party_options.dart`, `meme_player_finale.dart`, `MemeFinaleResults`, `_TvFinaleVote` (up to ten
  memes, above that a counter).
* Views: `MemeHostPanel` (live round) and `MemeHostSettings` (questions section) in `buildGameSections`,
  `MemePlayerView` (deferred) in `PlayerGameColumn`, `TvMemeStage` in `TvScreen`; the host-only export of the meme
  quiz with its sets sits in the session access section.
* Captions (#140): a player may remove boxes of the template from the own meme (`MemeEntry.removedBoxes`, not even
  the default text shows) and size own boxes freely (`MemeTextBox.resizedBy`, handle and buttons). What a finished
  meme shows comes from `memeShownTexts` only (`MemeView` outside the editor, `renderMemePng`): removed boxes and
  boxes without any text are left out. A box suggestion leaves removed boxes out too.
* Template feedback: while captioning a player rates the own template (`MemeTemplateVerdictAction` →
  `MemeState.templateVerdicts`) and may hand in the own extra boxes as a box suggestion (`suggestBoxes` →
  `MemeBoxSuggestion`: the template's boxes plus the extras, no texts). Both are host-only (a player sees the own
  verdict) and survive a reset. The host reviews them in `MemeTemplateReviewPage` (button in `MemeHostSettings`,
  filters all / rated bad / suggestions); applying (`ApplyMemeBoxesEvent`, between rounds only) changes the library
  and the running game. `MemeResult.boxes` keeps the boxes a meme was rated with, so later changes never move texts.
* Shares of the sets (#164, schema 29): `MemeFormat.weights` (0–100 per set id, empty = by size), overridden for the
  session by `SetMemeWeightsEvent` (`MemeState.weights`, `quizWeights` to go back, both host-only). `MemeState.templates`
  stands set by set and `setSizes` says how many belong to each (a template in several sets counts for the first);
  never reorder it. `pickWeightedMemeTemplate` draws the set first, then by the usual rules. Views: `meme_set_shares.dart`.
* Download links (#161): `MemeState.downloadLinks` (by set id, `allSetsLink` for all; session only, public, checked by
  `downloadLinkOf`), set with `SetMemeDownloadLinkEvent`, shown on the card of a player who lacks sets.
