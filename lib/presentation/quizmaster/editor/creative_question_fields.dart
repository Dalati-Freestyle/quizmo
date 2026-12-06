/// Editor of a creative task (#101): drawing or photo, judged by the host or
/// by a vote of the players.
library;

import 'package:flutter/material.dart';

import '../../../core/models/models.dart';
import '../../l10n/app_localizations.dart';

class CreativeQuestionFields extends StatefulWidget {
  const CreativeQuestionFields({
    required this.question,
    required this.onChanged,
    super.key,
  });

  final CreativeQuestion question;
  final ValueChanged<Map<String, Object?>> onChanged;

  @override
  State<CreativeQuestionFields> createState() => _CreativeQuestionFieldsState();
}

class _CreativeQuestionFieldsState extends State<CreativeQuestionFields> {
  late CreativeKind _kind = widget.question.creativeKind;
  late CreativeJudging _judging = widget.question.judging;

  void _changed() =>
      widget.onChanged({'creativeKind': _kind.name, 'judging': _judging.name});

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('Kreativaufgabe'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          SegmentedButton<CreativeKind>(
            key: const ValueKey('creative-kind'),
            segments: [
              ButtonSegment(
                value: CreativeKind.drawing,
                icon: const Icon(Icons.brush_outlined),
                label: Text(context.tr('Zeichnung')),
              ),
              ButtonSegment(
                value: CreativeKind.photo,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(context.tr('Foto')),
              ),
            ],
            selected: {_kind},
            onSelectionChanged: (value) {
              setState(() => _kind = value.single);
              _changed();
            },
          ),
          const SizedBox(height: 12),
          SegmentedButton<CreativeJudging>(
            key: const ValueKey('creative-judging'),
            segments: [
              ButtonSegment(
                value: CreativeJudging.host,
                label: Text(context.tr('Spielleitung bewertet')),
              ),
              ButtonSegment(
                value: CreativeJudging.vote,
                label: Text(context.tr('Abstimmung')),
              ),
            ],
            selected: {_judging},
            onSelectionChanged: (value) {
              setState(() => _judging = value.single);
              _changed();
            },
          ),
          const SizedBox(height: 8),
          Text(
            context.tr(
              _judging == CreativeJudging.vote
                  ? 'Nach dem Schließen zeigt der TV alle Beiträge ohne Namen. Jedes Team stimmt für einen fremden Beitrag; die Punkte richten sich nach dem Anteil der Stimmen (der beliebteste bekommt alle). Du beendest die Abstimmung mit „Lösung zeigen“.'
                  : 'Nach dem Schließen bewertest du jeden Beitrag (mit Bildvorschau); der TV zeigt die Galerie. Statt eines Bildes kann immer auch Text abgegeben werden.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}
