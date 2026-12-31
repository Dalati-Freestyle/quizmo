/// Download links of the sets of a Meme-Party (#161).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const _set = MemeSetRef(id: 'set', versionId: 'v1', name: 'classic');
const _server = MemeSetRef(id: 'server', versionId: 'v1', name: 'public');

void main() {
  late QuizEngineBloc engine;
  MemeState meme() => engine.state.game.meme!;
  Future<void> send(String link, {String? setId}) async {
    engine.add(SetMemeDownloadLinkEvent(link, setId: setId));
    await pumpEventQueue();
  }

  setUp(() {
    engine = QuizEngineBloc(
      meme: MemeState.start(
        const MemeFormat(sets: [_set, _server]),
        const [],
        serverSets: const [_server],
      ),
    );
  });
  tearDown(() => engine.close());

  test('only whole web addresses are links', () {
    expect(
      downloadLinkOf(' https://example.org/a.zip?x=1 ').toString(),
      'https://example.org/a.zip?x=1',
    );
    expect(downloadLinkOf('www.example.org/a').toString(), startsWith('https'));
    expect(downloadLinkOf('http://192.168.0.5:8000/a.zip'), isNotNull);
    for (final bad in [
      '',
      'a.zip',
      'javascript:alert(1)',
      'file:///etc/passwd',
      'ftp://example.org/a',
      'see https://example.org',
      'https://user:secret@example.org/a',
      'https://${'a' * 2100}.org',
    ]) {
      expect(downloadLinkOf(bad), isNull, reason: bad);
    }
  });

  test('set, change, refuse and clear', () async {
    await send('https://example.org/all.zip');
    await send('https://example.org/classic.zip', setId: _set.id);
    expect(meme().downloadLinks, {
      MemeState.allSetsLink: 'https://example.org/all.zip',
      _set.id: 'https://example.org/classic.zip',
    });
    await send('javascript:alert(1)', setId: _set.id);
    expect(meme().downloadLinks[_set.id], 'https://example.org/classic.zip');
    expect(engine.state.notice, contains('http://'));
    // Players may lack a set of the host's server too; unknown sets have none.
    await send('https://example.org/s.zip', setId: _server.id);
    expect(meme().downloadLinks[_server.id], 'https://example.org/s.zip');
    await send('', setId: _server.id);
    await send('https://example.org/x.zip', setId: 'other');
    expect(meme().downloadLinks, hasLength(2));
    await send('  ', setId: _set.id);
    expect(meme().downloadLinks.keys, [MemeState.allSetsLink]);
  });

  test('guests get the links, the saved game and a reset keep them', () async {
    await send('https://example.org/all.zip');
    final links = meme().downloadLinks;
    expect(meme().forGuests().downloadLinks, links);
    expect(meme().personalizedFor('p1').downloadLinks, links);
    expect(meme().reset().downloadLinks, links);
    expect(MemeState.fromJson(meme().toJson()).downloadLinks, links);
  });
}
