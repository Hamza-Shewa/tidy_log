import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/src/core.dart';

List<String> _clean(String yaml, List<String> lines, {Renderer renderer = const Renderer(color: false)}) {
  final pipeline = ConsolePipeline(TidyConfig.fromYaml(yaml));
  return [
    for (final entry in [for (final l in lines) ...pipeline.add(l), ...pipeline.flush()]) ...renderer.render(entry),
  ].where((l) => !stripAnsi(l).startsWith('────')).toList();
}

const _routes = [
  'I/flutter (3): from none Pushed route: /root',
  'I/flutter (3): from /root Popped route: /login',
  'I/flutter (3): hello',
];

void main() {
  test('route changes start with NAV by default', () {
    expect(_clean('', _routes), ['NAV none → /root', 'NAV back /login → /root', '    hello']);
  });

  test('nav_labels: false leaves the NAV label out and keeps routes in line with other Dart lines', () {
    expect(_clean('nav_labels: false\n', _routes), ['    none → /root', '    back /login → /root', '    hello']);
  });

  test('with level_labels: false as well, route lines start at the left edge in colour', () {
    final out = _clean(
      'nav_labels: false\nlevel_labels: false\n',
      _routes,
      renderer: const Renderer(includeSource: false, levelLabels: false),
    );
    expect(out.map(stripAnsi), ['none → /root', 'back /login → /root', 'hello']);
  });

  test('level_labels: false alone keeps NAV', () {
    final out = _clean('level_labels: false\n', _routes, renderer: const Renderer(levelLabels: false));
    expect(stripAnsi(out.first), 'NAV none → /root');
  });

  test('nav_labels is read from tidy_log.yaml and must be true or false', () {
    expect(TidyConfig.fromYaml(null).navLabels, isTrue);
    expect(TidyConfig.fromYaml('nav_labels: false\n').navLabels, isFalse);
    expect(
      () => TidyConfig.fromYaml('nav_labels: "no"\n'),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'message', 'tidy_log.yaml: nav_labels: expected true or false'),
      ),
    );
  });
}
