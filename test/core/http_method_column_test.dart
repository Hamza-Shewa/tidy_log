import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/src/core.dart';

const _plain = Renderer(color: false);

/// The method span of a styled HTTP head: the last span, painted on its own.
(String text, String code) _methodSpan(String line) {
  final match = RegExp('\x1B\\[([0-9;]+)m([A-Z]+)\x1B\\[0m\$').firstMatch(line);
  expect(match, isNotNull, reason: 'no painted method at the end of $line');
  return (match![2]!, match[1]!);
}

void main() {
  test('the row starts with the path and ends with the method', () {
    final entry = httpEntry(
      method: 'post',
      url: 'http://10.0.2.2:4013/api/Auth/Signin',
      status: 200,
      durationMs: 52,
      time: '10:19:25',
    );
    final line = _plain.render(entry).first;
    expect(line, startsWith('/api/Auth/Signin '));
    expect(line, endsWith('10.0.2.2:4013  POST'));
  });

  test('the method is last even without timing or host', () {
    expect(_plain.render(httpEntry(method: 'get', url: '/a', status: 404)).first, endsWith('404    GET'));
  });

  group('the method has the colour of its kind', () {
    for (final (method, code) in [
      ('GET', '94'),
      ('POST', '32'),
      ('PUT', '33'),
      ('PATCH', '36'),
      ('DELETE', '31'),
      ('HEAD', '35'),
      ('OPTIONS', '35'),
    ]) {
      test(method, () {
        final line = const Renderer(
          includeSource: false,
        ).render(httpEntry(method: method, url: '/a', status: 200)).first;
        expect(_methodSpan(line), (method, code));
      });
    }
  });

  test('a line shortened to fit the terminal still ends with the method', () {
    final entry = httpEntry(
      method: 'DELETE',
      url: 'http://10.0.2.2:4013/api/${'segment/' * 12}item',
      status: 500,
      durationMs: 1200,
      time: '10:19:25',
    );
    final line = const Renderer(includeSource: false, maxWidth: 60).render(entry).first;
    expect(stripAnsi(line).length, lessThanOrEqualTo(60));
    expect(stripAnsi(line), contains('…'));
    expect(_methodSpan(line), ('DELETE', '31'));
  });

  test('hiding level labels leaves the method in place', () {
    final entry = httpEntry(method: 'GET', url: '/a', status: 200);
    expect(const Renderer(levelLabels: false).render(entry), const Renderer().render(entry));
  });

  test('through the runner, a line cut to a narrow terminal still ends with the method', () {
    final pipeline = ConsolePipeline(TidyConfig());
    final entries = [
      for (final line in [
        'I/flutter (3): ┌------',
        'I/flutter (3): | [DIO] Request: PATCH http://10.0.0.1:4013/api/${'segment/' * 10}item',
        'I/flutter (3): | [DIO] Response [code 200]: {}',
        'I/flutter (3): └------',
      ])
        ...pipeline.add(line),
      ...pipeline.flush(),
    ];
    final head = entries
        .expand(const Renderer(includeSource: false, maxWidth: 70).render)
        .firstWhere((l) => stripAnsi(l).startsWith('/api/'));
    expect(stripAnsi(head).length, lessThanOrEqualTo(70));
    expect(_methodSpan(head), ('PATCH', '36'));
  });
}
