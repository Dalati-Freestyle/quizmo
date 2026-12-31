/// Finds every use of a symbol with the Dart language server (#239), which
/// knows what a name means: no other symbols of the same name as in a text
/// search, and named arguments are uses, too.
///
/// ```text
/// dart run tool/find_references.dart QuizClient.pressBuzzer
/// dart run tool/find_references.dart forGuests ClockSyncEstimator --no-tests
/// dart run tool/find_references.dart lib/core/sync/clock.dart:12:systemNowMicros
/// ```
///
/// A name stands for every declaration of that name; `Class.member` narrows
/// it down. `path:line:name` names any spot, also a parameter or a local
/// variable. Several symbols in one call share the start of the server, which
/// is most of the waiting time. A method includes the uses of the methods it
/// overrides or that override it. Of files chosen by platform
/// (`if (dart.library…)`) the server only follows one; the same symbol in the
/// other ones is looked up as well.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// More declarations than this are listed instead of looked up.
const maxDeclarations = 6;

/// A declaration: [name] with its class in front, and where it stands
/// (line and column count from 0, as in the protocol).
typedef Declaration = ({String name, String path, int line, int column});

/// What to look for.
sealed class Query {
  const Query();

  /// Reads one argument of the command line.
  factory Query.parse(String text) {
    final spot = RegExp(r'^(.+\.dart):(\d+):([\w$]+)$').firstMatch(text);
    if (spot != null) {
      return SpotQuery(
        spot.group(1)!.replaceAll(r'\', '/'),
        int.parse(spot.group(2)!),
        spot.group(3)!,
      );
    }
    if (RegExp(r'^[\w$]+(\.[\w$]+)?$').hasMatch(text)) return NameQuery(text);
    throw FormatException('Neither a name nor path:line:name', text);
  }
}

/// `member`, `Class` or `Class.member`.
final class NameQuery extends Query {
  const NameQuery(this.name);

  final String name;

  /// The last part, which every file with a declaration contains.
  String get word => name.split('.').last;

  /// Whether the declaration [qualified] is meant.
  bool matches(String qualified) =>
      qualified == name ||
      (!name.contains('.') && qualified.endsWith('.$name'));
}

/// [name] in [line] (from 1) of [path].
final class SpotQuery extends Query {
  const SpotQuery(this.path, this.line, this.name);

  final String path;
  final int line;
  final String name;
}

/// The files each conditional import or export of [sources] chooses from.
List<Set<String>> platformVariants(Map<String, String> sources) {
  final directive = RegExp(
    r'''^(?:import|export)\s+'([^']+)'((?:\s+if\s*\([^)]*\)\s*'[^']+')+)''',
    multiLine: true,
  );
  return [
    for (final MapEntry(key: path, value: source) in sources.entries)
      for (final match in directive.allMatches(source))
        {
          for (final target in [
            match.group(1)!,
            for (final branch in RegExp(
              r"\)\s*'([^']+)'",
            ).allMatches(match.group(2)!))
              branch.group(1)!,
          ])
            if (!target.contains(':')) Uri.parse(path).resolve(target).path,
        },
  ];
}

/// Whether [source] may declare [word]. Asking the server for the symbols of a
/// file takes a moment, so files that can only use the word are left out: a
/// type needs its keyword, and no declaration is a named argument, stands
/// behind a dot (except named constructors), an opening bracket or in a comment.
bool mayDeclare(String source, String word) {
  final name = RegExp.escape(word);
  final type = RegExp(
    '\\b(?:class|enum|mixin|extension|type|typedef|const)\\s+$name(?![\\w\$])',
  );
  if (type.hasMatch(source)) return true;
  if (RegExp('^_?[A-Z]').hasMatch(word)) {
    // A typedef in the old style or a function type names its result first.
    return RegExp('\\btypedef\\b[^;]*\\b$name(?![\\w\$])').hasMatch(source);
  }
  final member = RegExp(
    '(?:^|[\\s>?]|\\b_?[A-Z][\\w\$]*\\.)$name(?![\\w\$])(?!\\s*[:.)\\]?])',
  );
  return const LineSplitter()
      .convert(source)
      .any(
        (line) => !line.trimLeft().startsWith('//') && member.hasMatch(line),
      );
}

/// The answer for [declaration]: one line per file with its line numbers.
String formatUses(Declaration declaration, Map<String, Set<int>> uses) {
  final count = uses.values.fold(0, (sum, lines) => sum + lines.length);
  final files = uses.keys.toList()..sort();
  return [
    '${declaration.name}  ${declaration.path}:${declaration.line + 1}  '
        '($count ${count == 1 ? 'line' : 'lines'} in ${files.length} '
        '${files.length == 1 ? 'file' : 'files'})',
    for (final file in files)
      '  $file: ${(uses[file]!.toList()..sort()).join(', ')}',
  ].join('\n');
}

/// The language server of the SDK, working on the package in [root].
final class LanguageServer {
  LanguageServer._(this._process, this.root) {
    _process.stderr.drain<void>();
    _process.stdout.listen(
      _receive,
      onDone: () => _fail('The language server ended.'),
    );
  }

  /// Starts the server for the folder [root] and waits for its analysis.
  static Future<LanguageServer> start(String root, String dart) async {
    final process = await Process.start(dart, [
      'language-server',
      '--protocol=lsp',
    ], workingDirectory: root);
    final server = LanguageServer._(process, Directory(root).absolute.uri);
    await server._request('initialize', {
      'processId': pid,
      'rootUri': '${server.root}',
      'workspaceFolders': [
        {'uri': '${server.root}', 'name': 'root'},
      ],
      'capabilities': {
        'textDocument': {
          'documentSymbol': {'hierarchicalDocumentSymbolSupport': true},
        },
      },
    });
    server._send({'method': 'initialized', 'params': <String, Object?>{}});
    // Answers before the end of the first analysis could be incomplete.
    await server._analyzed.future;
    return server;
  }

  final Process _process;

  /// The folder the paths start from.
  final Uri root;

  final _analyzed = Completer<void>();
  final _pending = <int, Completer<Object?>>{};
  var _buffer = <int>[];
  var _lastId = 0;

  void _fail(String message) {
    final error = StateError(message);
    if (!_analyzed.isCompleted) _analyzed.completeError(error);
    for (final waiting in _pending.values) {
      waiting.completeError(error);
    }
    _pending.clear();
  }

  void _send(Map<String, Object?> message) {
    final body = utf8.encode(jsonEncode({'jsonrpc': '2.0', ...message}));
    _process.stdin
      ..add(ascii.encode('Content-Length: ${body.length}\r\n\r\n'))
      ..add(body);
  }

  Future<Object?> _request(String method, Map<String, Object?> params) {
    final id = ++_lastId;
    final waiting = _pending[id] = Completer<Object?>();
    _send({'id': id, 'method': method, 'params': params});
    return waiting.future;
  }

  void _receive(List<int> bytes) {
    _buffer.addAll(bytes);
    while (true) {
      // The head is short; the body may be long and arrive in pieces.
      final head = latin1.decode(_buffer.take(200).toList());
      final end = head.indexOf('\r\n\r\n');
      if (end < 0) return;
      final length = int.parse(
        RegExp(
          r'content-length: *(\d+)',
          caseSensitive: false,
        ).firstMatch(head)!.group(1)!,
      );
      final next = end + 4 + length;
      if (_buffer.length < next) return;
      final body = utf8.decode(_buffer.sublist(end + 4, next));
      _buffer = _buffer.sublist(next);
      _handle(jsonDecode(body) as Map<String, Object?>);
    }
  }

  void _handle(Map<String, Object?> message) {
    switch (message) {
      case {'method': r'$/analyzerStatus', 'params': {'isAnalyzing': false}}:
        if (!_analyzed.isCompleted) _analyzed.complete();
      case {'method': 'workspace/configuration', 'id': final Object id}:
        _send({
          'id': id,
          'result': [<String, Object?>{}],
        });
      case {'method': String _, 'id': final Object id}:
        _send({'id': id, 'result': null});
      case {'method': String _}:
        break;
      case {'id': final int id, 'error': final Object error}:
        _pending.remove(id)?.completeError(StateError('$error'));
      case {'id': final int id}:
        _pending.remove(id)?.complete(message['result']);
    }
  }

  /// Every declaration in the file [path].
  Future<List<Declaration>> declarations(String path) async {
    final found = <Declaration>[];
    void visit(Object? symbols, String prefix) {
      for (final symbol in symbols as List<Object?>? ?? const <Object?>[]) {
        if (symbol case {
          'name': final String name,
          'selectionRange': {
            'start': {'line': final int line, 'character': final int column},
          },
        }) {
          // Methods carry their parameters, constructors the class.
          final plain = name.split('(').first;
          final full = prefix.isEmpty || plain.startsWith('$prefix.')
              ? plain
              : '$prefix.$plain';
          found.add((name: full, path: path, line: line, column: column));
          visit((symbol as Map)['children'] ?? const <Object?>[], full);
        }
      }
    }

    visit(
      await _request('textDocument/documentSymbol', {
        'textDocument': {'uri': '${root.resolve(path)}'},
      }),
      '',
    );
    return found;
  }

  /// The lines (from 1) that use [declaration], by file.
  Future<Map<String, Set<int>>> uses(Declaration declaration) async {
    final result = await _request('textDocument/references', {
      'textDocument': {'uri': '${root.resolve(declaration.path)}'},
      'position': {'line': declaration.line, 'character': declaration.column},
      'context': {'includeDeclaration': false},
    }) as List<Object?>?;
    final base = root.toFilePath().replaceAll(r'\', '/').toLowerCase();
    final uses = <String, Set<int>>{};
    for (final use in result ?? const <Object?>[]) {
      if (use case {
        'uri': final String uri,
        'range': {'start': {'line': final int line}},
      }) {
        final file = Uri.parse(uri).toFilePath().replaceAll(r'\', '/');
        // An overridden method also has uses inside of Flutter.
        if (!file.toLowerCase().startsWith(base)) continue;
        (uses[file.substring(base.length)] ??= {}).add(line + 1);
      }
    }
    return uses;
  }

  /// Ends the server.
  Future<void> stop() async {
    _process.kill();
    await _process.exitCode;
  }
}

/// The declarations [query] means, in the files [sources].
Future<List<Declaration>> findDeclarations(
  LanguageServer server,
  Query query,
  Map<String, String> sources,
) async {
  switch (query) {
    case SpotQuery(:final path, :final line, :final name):
      final lines = const LineSplitter().convert(sources[path] ?? '');
      final column = line < 1 || line > lines.length
          ? -1
          : lines[line - 1].indexOf(
              RegExp('(?<![\\w\$])${RegExp.escape(name)}(?![\\w\$])'),
            );
      return [
        if (column >= 0)
          (name: name, path: path, line: line - 1, column: column),
      ];
    case NameQuery(:final word):
      return [
        for (final MapEntry(key: path, value: source) in sources.entries)
          if (mayDeclare(source, word))
            for (final declaration in await server.declarations(path))
              if (query.matches(declaration.name)) declaration,
      ];
  }
}

/// The uses of [declaration], together with those of the same symbol in the
/// files that replace its file on another platform.
Future<Map<String, Set<int>>> findUses(
  LanguageServer server,
  Declaration declaration,
  Map<String, String> sources,
) async {
  final uses = await server.uses(declaration);
  final others = {
    for (final variants in platformVariants(sources))
      if (variants.contains(declaration.path)) ...variants,
  }..remove(declaration.path);
  for (final path in others.where(sources.containsKey)) {
    for (final other in await server.declarations(path)) {
      if (other.name != declaration.name) continue;
      for (final MapEntry(key: file, value: lines) in (await server.uses(
        other,
      )).entries) {
        (uses[file] ??= {}).addAll(lines);
      }
    }
  }
  return uses;
}

/// The Dart program: this one, or that of the Flutter SDK of this project
/// (inside of `flutter test` this program is no `dart`).
String dartProgram() {
  final own = Platform.resolvedExecutable;
  if (RegExp(r'[/\\]dart(\.exe)?$').hasMatch(own)) return own;
  final config = jsonDecode(
    File('.dart_tool/package_config.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final suffix = Platform.isWindows ? '.exe' : '';
  return Uri.parse(
    '${config['flutterRoot']}/bin/cache/dart-sdk/bin/dart$suffix',
  ).toFilePath();
}

/// Every Dart file of the repository, also new ones, by path.
Map<String, String> _sources() {
  final result = Process.runSync('git', [
    '-c', 'core.quotepath=off', 'ls-files', //
    '--cached', '--others', '--exclude-standard', '--', '*.dart',
  ], stdoutEncoding: utf8);
  if (result.exitCode != 0) throw StateError('${result.stderr}');
  return {
    for (final path in const LineSplitter().convert(result.stdout as String))
      if (File(path).existsSync()) path: File(path).readAsStringSync(),
  };
}

Future<void> main(List<String> arguments) async {
  final noTests = arguments.contains('--no-tests');
  final List<Query> queries;
  try {
    queries = [
      for (final argument in arguments)
        if (argument != '--no-tests') Query.parse(argument),
    ];
    if (queries.isEmpty) throw const FormatException('Name a symbol.');
  } on FormatException catch (error) {
    stderr.writeln(
      '$error\nUsage: dart run tool/find_references.dart '
      '<name | Class.member | path:line:name>… [--no-tests]',
    );
    exitCode = 64;
    return;
  }
  final sources = _sources();
  final server = await LanguageServer.start(
    Directory.current.path,
    dartProgram(),
  );
  try {
    for (final (index, query) in queries.indexed) {
      final found = await findDeclarations(server, query, sources);
      final asked = arguments.where((a) => a != '--no-tests').elementAt(index);
      if (found.isEmpty) {
        stdout.writeln('$asked: no declaration found.');
        exitCode = 1;
      } else if (found.length > maxDeclarations) {
        stdout.writeln(
          '$asked: ${found.length} declarations, ask for one of them:',
        );
        for (final one in found) {
          stdout.writeln('  ${one.name}  ${one.path}:${one.line + 1}');
        }
        exitCode = 1;
      } else {
        for (final one in found) {
          final uses = await findUses(server, one, sources);
          if (noTests) {
            uses.removeWhere(
              (path, _) => path.startsWith('test/') || path.contains('/test/'),
            );
          }
          stdout.writeln(formatUses(one, uses));
        }
      }
    }
  } finally {
    await server.stop();
  }
}
