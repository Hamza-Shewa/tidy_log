import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/src/cli/output_router.dart';
import 'package:tidy_log/src/core.dart';

/// A line as `TidyLog` prints it in the app, native prefix included.
String _inApp(Level level, String message, {String? tag}) {
  final entry = formatRecord(level: level, message: message, projectPackages: const ['app'], tag: tag);
  return 'I/flutter (1): \x1B[0m${const Renderer().render(entry).single}';
}

void main() {
  late List<String> styled;
  late List<String> copy;

  /// Runs [lines] through the runner's router with [yaml] as tidy_log.yaml.
  /// The "app started" divider is left out of both outputs.
  void run(String yaml, List<String> lines) {
    final allStyled = <String>[];
    final allCopy = <String>[];
    final router = OutputRouter(
      pipeline: ConsolePipeline(TidyConfig.fromYaml(yaml)),
      styled: allStyled.add,
      plain: allCopy.add,
    );
    lines.forEach(router.add);
    router.finish();
    bool isDivider(String line) => line.contains('app started');
    styled = [...allStyled.where((l) => !isDivider(l))];
    copy = [...allCopy.where((l) => !isDivider(l))];
  }

  List<String> text() => [for (final line in styled) stripAnsi(line)];

  test('native lines lose the label and keep the colour of their level', () {
    run('level_labels: false\n', ['W/Net(1): slow', 'E/Net(1): down', 'D/Net(1): retry']);
    expect(styled.map((l) => l.split(RegExp(r'\x1B\[90m +·')).first), [
      '\x1B[33mslow\x1B[0m',
      '\x1B[31mdown\x1B[0m',
      '\x1B[90mretry\x1B[0m',
    ]);
  });

  test('plain Dart lines start at the first column, not under an empty label', () {
    run('level_labels: false\n', ['I/flutter (1): hello']);
    expect(text(), ['hello']);
  });

  test('every kind of error line loses the label', () {
    run('level_labels: false\n', [
      'Another exception was thrown: Bad state: again',
      'I/flutter (1): [ERROR:flutter/runtime/x.cc(1)] Unhandled',
      'E/Crash(1): java.lang.IllegalStateException: boom',
      'E/Crash(1): \tat com.example.Main.run(Main.kt:4)',
    ]);
    expect(text().join('\n'), isNot(contains('ERR')));
    expect(
      text(),
      containsAllInOrder([
        startsWith('Bad state: again'),
        startsWith('Unhandled'),
        startsWith('java.lang.IllegalStateException: boom'),
      ]),
    );
  });

  test('lines TidyLog printed in the app lose the label too, and tags stay in one column', () {
    run('level_labels: false\n', [_inApp(Level.warning, 'Token expires', tag: 'Auth'), 'W/Net(1): slow']);
    expect(styled.first, startsWith('\x1B[0m\x1B[33mToken expires\x1B[0m'));
    expect(text().map((l) => l.indexOf('·')), [72, 72]);
  });

  test("another logger's own coloured label is left alone", () {
    run('level_labels: false\n', ['I/flutter (1): \x1B[33mWRN \x1B[0mtheirs']);
    expect(text(), ['WRN theirs']);
  });

  test('NAV, rules labels and HTTP lines stay: they are not levels', () {
    run('level_labels: false\nrules:\n  - {match: "^svg", label: SVG}\n', [
      'I/flutter (1): from /a Pushed route: /b',
      'I/flutter (1): svg loaded',
    ]);
    expect(text(), ['NAV /a → /b', 'SVG svg loaded']);
    final http = httpEntry(method: 'GET', url: '/a', error: 'timeout');
    expect(const Renderer(levelLabels: false).render(http), const Renderer().render(http));
  });

  test('the clean copy keeps the labels, since it has no colours to show the level', () {
    run('level_labels: false\n', ['E/Net(1): down', _inApp(Level.warning, 'Token expires')]);
    expect(copy, ['ERR down', 'WRN Token expires']);
  });

  test('without colours the labels stay, or the level would be lost', () {
    run('level_labels: false\ncolor: false\n', ['E/Net(1): down']);
    expect(styled.single, startsWith('ERR down'));
  });

  test('labels are shown by default', () {
    run('', ['W/Net(1): slow', _inApp(Level.error, 'down')]);
    expect(text(), [startsWith('WRN slow'), 'ERR down']);
  });

  test('a hidden label leaves its room to the message', () {
    final entry = Entry(head: [Level.info.labelSpan, Span('x' * 20)]);
    expect(const Renderer(levelLabels: false, maxWidth: 20).render(entry).single, 'x' * 20);
  });

  test('lines that differ only by level are not merged', () {
    run('level_labels: false\n', ['W/Net(1): same', 'E/Net(1): same']);
    expect(text(), hasLength(2));
  });
}
