/// The gallery of a creative task (#101): every submission without authors
/// until the reveal, then with authors and votes. Shared by players, TV and
/// host.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'question_media_view.dart';

class CreativeGallery extends StatelessWidget {
  const CreativeGallery({
    required this.game,
    this.baseUri,
    this.onVote,
    this.ownEntryId,
    this.votedEntryId,
    this.large = false,
    this.resolve,
    super.key,
  });

  /// The host has the pictures itself (no download).
  final MediaAsset? Function(String id)? resolve;

  final GameState game;
  final Uri? baseUri;

  /// Votes for an entry; `null` when this view cannot vote.
  final ValueChanged<String>? onVote;

  /// The entry of this device's team or player (no vote for it).
  final String? ownEntryId;

  /// The entry this device voted for.
  final String? votedEntryId;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final round = game.round;
    final revealed = round.status == RoundStatus.revealed;
    final counts = round.voteCounts;
    final theme = Theme.of(context);
    String author(GalleryEntry entry) {
      final player = game.players[entry.playerId];
      final team = game.teams[player?.teamId];
      return team != null && game.sharesTeamAnswers
          ? team.name
          : player?.name ?? '';
    }

    final width = large ? 420.0 : 260.0;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.center,
      children: [
        for (final (index, entry) in round.gallery.indexed)
          SizedBox(
            width: width,
            child: Card(
              key: ValueKey('gallery-${entry.id}'),
              shape: entry.id == votedEntryId
                  ? RoundedRectangleBorder(
                      side: BorderSide(
                        color: theme.colorScheme.primary,
                        width: 4,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    )
                  : null,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '#${index + 1}${revealed ? ' · ${author(entry)}' : ''}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: large ? 26 : 14,
                      ),
                    ),
                    if (entry.picture case final picture?)
                      QuestionMediaView(
                        media: [
                          switch (resolve?.call(entry.assetId!)) {
                            final asset? => ImageAttachment(asset: asset),
                            null => picture,
                          },
                        ],
                        baseUri: baseUri,
                        maxMediaHeight: large ? 320 : 200,
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          entry.text,
                          style: TextStyle(fontSize: large ? 26 : 16),
                        ),
                      ),
                    if (revealed)
                      Text(
                        context.tr('{0} Stimme(n)', [counts[entry.id] ?? 0]),
                        style: TextStyle(fontSize: large ? 24 : 14),
                      )
                    else if (onVote != null)
                      entry.id == ownEntryId
                          ? Text(context.tr('Euer Beitrag'))
                          : FilledButton.tonalIcon(
                              key: ValueKey('vote-${entry.id}'),
                              onPressed: () => onVote!(entry.id),
                              icon: Icon(
                                entry.id == votedEntryId
                                    ? Icons.how_to_vote
                                    : Icons.how_to_vote_outlined,
                              ),
                              label: Text(
                                entry.id == votedEntryId
                                    ? context.tr('Deine Stimme')
                                    : context.tr('Dafür stimmen'),
                              ),
                            ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
