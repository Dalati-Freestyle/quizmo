/// Runs the library benchmark (#125) for every size, each in its own
/// process, and writes the results to `docs/benchmarks/library-<label>.json`.
///
/// ```text
/// dart run tool/bench/run_library_bench.dart <label> [scratch directory]
/// ```
library;

import 'dart:convert';
import 'dart:io';

const memeSizes = [50, 150, 300, 600];
const quizSizes = [50, 100, 200];

Future<void> main(List<String> args) async {
  final label = args.isEmpty ? 'current' : args[0];
  final scratch = args.length > 1
      ? args[1]
      : '${Directory.systemTemp.path}/quizmo-library-bench';
  final results = <Object?>[];
  for (final (kind, sizes) in [('memes', memeSizes), ('quizzes', quizSizes)]) {
    for (final size in sizes) {
      stdout.writeln('$kind $size MB …');
      final run = await Process.run(Platform.resolvedExecutable, [
        'run',
        'tool/bench/library_bench.dart',
        kind,
        '$size',
        '$scratch/$kind-$size',
        label,
      ]);
      final line = (run.stdout as String)
          .split('\n')
          .lastWhere((l) => l.trim().startsWith('{'), orElse: () => '');
      if (run.exitCode != 0 || line.isEmpty) {
        stderr.writeln('failed: ${run.stderr}');
        results.add({
          'kind': kind,
          'megabytes': size,
          'label': label,
          'error': '${run.stderr}'.trim().split('\n').take(3).join(' '),
        });
        continue;
      }
      stdout.writeln(line);
      results.add(jsonDecode(line));
    }
  }
  final out = File('docs/benchmarks/library-$label.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'label': label, 'date': DateTime.now().toIso8601String(), 'machine': '${Platform.operatingSystemVersion}, ${Platform.numberOfProcessors} threads', 'dart': Platform.version.split(' ').first, 'results': results})}\n',
    );
  stdout.writeln('wrote ${out.path}');
}
