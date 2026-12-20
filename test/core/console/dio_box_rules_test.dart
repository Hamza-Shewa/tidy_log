import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/src/core.dart';

/// The plain console lines for [lines] fed to a pipeline with [yaml].
List<String> _clean(String yaml, List<String> lines) {
  final pipeline = ConsolePipeline(TidyConfig.fromYaml(yaml));
  const renderer = Renderer(color: false);
  return [
    for (final entry in [for (final l in lines) ...pipeline.add(l), ...pipeline.flush()]) ...renderer.render(entry),
  ].where((l) => !l.startsWith('────')).toList();
}

/// A box as core_banking's CoreNetworkLogger prints it.
List<String> _box(String response, {String code = '200'}) => [
  'I/flutter (3): ┌------',
  'I/flutter (3): | [DIO] Request: POST http://10.0.2.2:4013/api/Auth/OpenSession',
  'I/flutter (3): | Time: 2026-11-15 15:22:58.120000',
  'I/flutter (3): | {AppId: 0}',
  'I/flutter (3): ├------',
  'I/flutter (3): | [DIO] Response [code $code]: $response',
  'I/flutter (3): | [DIO] Duration: 1010ms',
  'I/flutter (3): └------',
];

const _rules = '''
http_rules:
  - field: type
    values: {1: success, 2: error, 3: info}
    otherwise: error
    message: messages
''';

final _head = '${'/api/Auth/OpenSession'.padRight(46)}  200';

void main() {
  group('http_rules judge [DIO] boxes', () {
    test('a failed envelope on a 200 is an error, with its message and the rule', () {
      final out = _clean(_rules, _box('{"type":2,"messages":["unvalid api sign"]}'));
      expect(out.first, '$_head ✕${'1,010 ms'.padLeft(9)}  15:22:58  10.0.2.2:4013  POST');
      expect(out.skip(1).take(2), ['    ✕ unvalid api sign', '    rule  type = 2 → error']);
    });

    test('a successful envelope stays a plain 200', () {
      final out = _clean(_rules, _box('{"type":1,"content":"ok"}'));
      expect(out.first, '$_head  ${'1,010 ms'.padLeft(9)}  15:22:58  10.0.2.2:4013  POST');
      expect(out, isNot(contains(startsWith('    rule'))));
    });

    test('an info envelope adds its message as a note', () {
      final out = _clean(_rules, _box('{"type":3,"messages":["no new messages"]}'));
      expect(out[1], '    · no new messages');
    });

    test('a response without the field, or not JSON, keeps its status colour and gets no verdict', () {
      for (final response in ['{"content":"ok"}', 'Service Unavailable']) {
        final out = _clean(_rules, _box(response));
        expect(out.first, startsWith('$_head   '), reason: response);
        expect(out[1], startsWith('    body'), reason: response);
      }
    });

    test('without http_rules nothing is judged', () {
      final out = _clean('', _box('{"type":2,"messages":["unvalid api sign"]}'));
      expect(out.first, startsWith('$_head   '));
      expect(out[1], startsWith('    body'));
    });

    test('a secret in the message is masked in the reason line', () {
      final out = _clean(_rules, _box('{"type":2,"messages":["pin: 11112222 is wrong"]}'));
      expect(out.join('\n'), isNot(contains('11112222')));
    });
  });
}
