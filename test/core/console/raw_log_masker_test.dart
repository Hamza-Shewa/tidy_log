import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/src/core.dart';

const _p = 'I/flutter (1): ';
const _mask = '••••••••';

List<String> mask(List<String> lines) {
  final masker = RawLogMasker(TidyConfig.defaultRedactKeys);
  return [for (final line in lines) masker.apply(line)];
}

void main() {
  test('lines without a secret come out exactly as they went in', () {
    final lines = [
      'D/HWUI    (12): frame stats',
      '',
      '$_p\x1B[33mcoloured\x1B[0m',
      '$_p╔╣ Request ║ GET ',
      '$_p║  http://h/a?x=1',
      '$_p╚════╝',
      '$_p║         "note": "wrapped over',
      '$_p║         two lines",',
    ];
    expect(mask(lines), lines);
  });

  test('a token the box wraps over several lines is masked to its closing quote', () {
    final out = mask([
      '$_p║         "sessionId": "abc123def456',
      'W/Plugin(1): in the middle',
      '$_p║         ghi789jkl',
      '$_p║         mno345",',
      '$_p║         "userId": 7',
    ]);
    expect(out, [
      '$_p║         "sessionId": "$_mask',
      'W/Plugin(1): in the middle',
      '$_p║ $_mask',
      '$_p║ $_mask',
      '$_p║         "userId": 7',
    ]);
  });

  test('a header value printed under its key is masked until the next row', () {
    final out = mask(['$_p╟ Authorization: ', '$_p║ Bearer abc123', '$_p║ def456', '$_p╟ Accept: text/html']);
    expect(out.join('\n'), allOf(isNot(contains('abc123')), isNot(contains('def456'))));
    expect(out.last, '$_p╟ Accept: text/html');
  });

  test('everything nested under a secret key is masked, and the next field is not', () {
    final out = mask([
      '$_p║    "token": {',
      '$_p║         "access": "abc123",',
      '$_p║         "refresh": "def456"',
      '$_p║    },',
      '$_p║    "type": 1',
    ]);
    expect(out.join('\n'), allOf(isNot(contains('abc123')), isNot(contains('def456'))));
    expect(out.skip(3), ['$_p║    },', '$_p║    "type": 1']);
  });

  test('a JWT wrapped under a key that is not secret is masked to its end', () {
    final out = mask([
      '$_p║         note: "eyJhbGciOiJIUzI1NiJ9.eyJzdWIi',
      '$_p║         OiIxMjM0NTY3ODkwIn0.dozjgNryP4J3"',
      '$_p║         id: 7',
    ]);
    expect(out.join('\n'), allOf(isNot(contains('eyJ')), isNot(contains('OiIxMjM0'))));
    expect(out.last, '$_p║         id: 7');
  });

  test('a secret on one line does not mask the fields after it', () {
    final out = mask(['$_p║         pin: 1234,', '$_p║         type: 2']);
    expect(out.first, isNot(contains('1234')));
    expect(out.last, '$_p║         type: 2');
  });

  test('two processes do not share an open secret', () {
    final out = mask(['I/flutter (1): ║ "token": "abc', 'I/flutter (2): ║ id: 7']);
    expect(out.last, 'I/flutter (2): ║ id: 7');
  });

  group('a body pretty_dio_logger wraps at 90 characters', () {
    const secret = 'Hunter2Zebra';
    List<String> wrap(String text, String prefix) => [
      '$prefix╔ Body',
      for (var i = 0; i < text.length; i += 90)
        '$prefix║ ${text.substring(i, i + 90 < text.length ? i + 90 : text.length)}',
      '$prefix╚════╝',
    ];
    final bodies = <String, String Function(String)>{
      'a Dart map': (id) => '{deviceId: $id, password: $secret, type: 1, note: the end}',
      'JSON': (id) => '{"deviceId":"$id","password":"$secret","type":1,"note":"the end"}',
      'a nested map': (id) => '{deviceId: $id, token: {a: 1, b: $secret}, type: 1, note: the end}',
      'a long token': (id) => '{deviceId: $id, accessToken: ${'x9' * 120}$secret, type: 1, note: the end}',
    };
    for (final MapEntry(key: kind, value: body) in bodies.entries) {
      test('never shows a piece of the secret of $kind, wherever it wraps', () {
        for (final prefix in [_p, 'flutter: ']) {
          for (var n = 1; n <= 90; n++) {
            final out = mask(wrap(body('d' * n), prefix)).map((l) => l.substring(prefix.length + 1).trim()).join('|');
            for (var i = 0; i + 3 <= secret.length; i++) {
              expect(out, isNot(contains(secret.substring(i, i + 3))), reason: '$prefix length $n: $out');
            }
          }
        }
      });
    }

    test('shows the lines after the secret again', () {
      final out = mask(['$_p║ {deviceId: 1, password: ', '$_p║ $secret, type: 1, ', '$_p║ note: the end}']);
      expect(out, ['$_p║ {deviceId: 1, password: ', '$_p║ $_mask', '$_p║ note: the end}']);
    });
  });

  test('a huge secret stays masked, and the next part of the box is readable', () {
    final out = mask([
      '$_p║ {token: ',
      for (var i = 0; i < 400; i++) '$_p║ ${'x9' * 45}',
      '$_p║ tail}',
      '$_p╟ Accept: text/html',
      '$_p║ plain',
    ]);
    expect(out.join('\n'), allOf(isNot(contains('x9')), isNot(contains('tail'))));
    expect(out.skip(out.length - 2), ['$_p╟ Accept: text/html', '$_p║ plain']);
  });

  test('never shows a piece of a secret in a JSON field whose wrapped lines are indented', () {
    const secret = 'Hunter2Zebra';
    const indent = '         ';
    final fields = <String Function(String)>[
      (pad) => '"redirectUrl": "https://bank.example/cb?state=$pad&access_token=$secret&x=1"',
      (pad) => '"data": "{\\"id\\":\\"$pad\\",\\"password\\":\\"$secret\\",\\"x\\":1}"',
      (pad) => '"url": "https://bank.example/cb?state=$pad&access_token=${'x9' * 90}$secret&x=1"',
      (pad) => '"text": "$pad password: $secret, the end"',
    ];
    for (final field in fields) {
      for (var n = 1; n <= 90; n++) {
        final text = field('d' * n);
        final out = mask([
          for (var i = 0; i < text.length; i += 80)
            '$_p║$indent${text.substring(i, i + 80 < text.length ? i + 80 : text.length)}',
        ]).map((l) => l.substring(_p.length + 1).trim()).join('|');
        for (var i = 0; i + 3 <= secret.length; i++) {
          expect(out, isNot(contains(secret.substring(i, i + 3))), reason: 'length $n: $out');
        }
      }
    }
  });

  test('a secret nested in a [DIO] box is masked too', () {
    final out = mask([
      '$_p| [DIO] Response [code 200]: {',
      '$_p|   "type": 2,',
      '$_p|   "token": {',
      '$_p|     "access": "abc123"',
      '$_p|   }',
      '$_p└------',
    ]);
    expect(out[1], '$_p|   "type": 2,');
    expect(out[3], '$_p| $_mask');
    expect(out.last, '$_p└------');
  });

  test('the other rows of a [DIO] box stay readable after a secret', () {
    final lines = [
      '$_p| {userId: 1, pin: 1234, type: 0}',
      '$_p| Headers:',
      '$_p| authorization: | user-agent: | content-type: application/json',
      '$_p| [DIO] Error: SocketException: Connection refused',
      '$_p| [DIO] Duration: 74991ms',
    ];
    expect(mask(lines), ['$_p| {userId: 1, pin: $_mask, type: 0}', ...lines.skip(1)]);
  });
}
