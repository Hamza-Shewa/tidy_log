import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/src/core.dart';

const _styled = Renderer(includeSource: false);
const _plain = Renderer(color: false);

/// Where the status starts: a 46-wide path column, then two spaces.
const _statusColumn = 46 + 2;

/// The ANSI code the status number is painted with.
String _statusCode(Entry entry, String status) {
  final line = _styled.render(entry).first;
  final match = RegExp('\x1B\\[([0-9;]+)m$status\x1B\\[0m').firstMatch(line);
  expect(match, isNotNull, reason: 'status $status not found as its own span in $line');
  return match![1]!;
}

void main() {
  group('status colour by class', () {
    for (final (status, code, name) in [
      (200, '1;32', 'green'),
      (204, '1;32', 'green'),
      (304, '93', 'light yellow'),
      (401, '33', 'yellow'),
      (404, '33', 'yellow'),
      (500, '1;35', 'magenta'),
      (503, '1;35', 'magenta'),
    ]) {
      test('$status is $name', () {
        expect(_statusCode(httpEntry(method: 'GET', url: '/a', status: status), '$status'), code);
      });
    }
  });

  group('an outcome from a response rule', () {
    test('turns a 200 red, marks it ✕ and shows the reason and rule on their own lines', () {
      final entry = httpEntry(
        method: 'post',
        url: 'http://10.0.2.2:4013/api/Auth/OpenSession',
        status: 200,
        outcome: HttpOutcome.error,
        verdict: 'unvalid api sign',
        rule: 'type = 2 → error',
        response: {'type': 2},
      );
      expect(_statusCode(entry, '200'), '1;31');
      final lines = _plain.render(entry);
      expect(lines.first, startsWith('/api/Auth/OpenSession '));
      expect(lines.first, endsWith('  10.0.2.2:4013  POST'));
      expect(lines.first.substring(_statusColumn, _statusColumn + 5), '200 ✕');
      expect(lines.skip(1), ['    ✕ unvalid api sign', '    rule  type = 2 → error', '    resp  type: 2']);
    });

    test('a warning is yellow with "!"; a success verdict is a dim note and its rule is not repeated', () {
      final warning = httpEntry(
        method: 'GET',
        url: '/s',
        status: 200,
        outcome: HttpOutcome.warning,
        verdict: 'expires soon',
      );
      expect(_statusCode(warning, '200'), '33');
      expect(_plain.render(warning).last, '    ! expires soon');

      final ok = httpEntry(
        method: 'GET',
        url: '/s',
        status: 400,
        outcome: HttpOutcome.success,
        verdict: 'validated',
        rule: 'type = 1 → success',
      );
      expect(_statusCode(ok, '400'), '1;32', reason: 'the rule wins over the status class');
      expect(_plain.render(ok).skip(1), ['    · validated']);
    });

    test('an info verdict is light yellow, like 3xx', () {
      final entry = httpEntry(method: 'GET', url: '/s', status: 200, outcome: HttpOutcome.info, verdict: 'cached');
      expect(_statusCode(entry, '200'), '93');
    });

    test('a 5xx error is magenta on the status, mark and reason; an API error on a 200 stays red', () {
      final server = httpEntry(
        method: 'GET',
        url: '/s',
        status: 502,
        outcome: HttpOutcome.error,
        verdict: 'bad gateway',
      );
      expect(_statusCode(server, '502'), '1;35');
      final styled = _styled.render(server);
      expect(styled.first, contains('\x1B[35m ✕\x1B[0m'));
      expect(styled.last, contains('\x1B[35m✕ bad gateway\x1B[0m'));

      final api = httpEntry(method: 'GET', url: '/s', status: 200, outcome: HttpOutcome.error, verdict: 'no');
      expect(_statusCode(api, '200'), '1;31');
      expect(_styled.render(api).last, contains('\x1B[31m✕ no\x1B[0m'));
    });

    test('a rule that calls a 500 a success wins over the server colour', () {
      final entry = httpEntry(method: 'GET', url: '/s', status: 500, outcome: HttpOutcome.success);
      expect(_statusCode(entry, '500'), '1;32');
    });

    test('a long or multi-line verdict is shortened to one line', () {
      final entry = httpEntry(
        method: 'GET',
        url: '/s',
        status: 200,
        outcome: HttpOutcome.error,
        verdict: 'line one\n${'x' * 200}',
      );
      final reason = _plain.render(entry).last;
      expect(reason, startsWith('    ✕ line one x'));
      expect(reason, endsWith('…'));
      expect(reason.length, lessThan(120));
    });
  });

  group('layout', () {
    test('path, status, duration, time, host and method sit in fixed columns', () {
      final get = _plain.render(
        httpEntry(method: 'GET', url: 'http://h:1/api/Auth/SoftOtp', status: 200, durationMs: 669, time: '10:19:25'),
      );
      final post = _plain.render(
        httpEntry(
          method: 'POST',
          url: 'http://h:1/api/Inbox/UnReadMessagesCount?type=1',
          status: 404,
          durationMs: 52,
          time: '10:19:26',
        ),
      );
      for (final line in [get.first, post.first]) {
        expect(line.indexOf('/api'), 0);
        expect(line.substring(_statusColumn, _statusColumn + 3), anyOf('200', '404'));
        expect(line.indexOf(' ms'), _statusColumn + 5 + 9 - 3, reason: 'durations are right-aligned');
      }
      expect(get.first, endsWith('  10:19:25  h:1  GET'));
      expect(post.first, endsWith('  10:19:26  h:1  POST'));
      expect(get.first.indexOf('10:19:25'), post.first.indexOf('10:19:26'));
      expect(get.first.indexOf('  GET'), post.first.indexOf('  POST'), reason: 'the method follows the host');
    });

    test('a transport error puts ERR in the status column and the reason on its own line', () {
      final lines = _plain.render(
        httpEntry(method: 'GET', url: 'http://h:1/a', error: 'connection refused', durationMs: 3),
      );
      expect(lines.first.substring(_statusColumn, _statusColumn + 3), 'ERR');
      expect(lines.skip(1), ['    ✕ connection refused']);
    });

    test('empty bodies are left out', () {
      final lines = _plain.render(
        httpEntry(method: 'GET', url: '/a', status: 200, body: <String, Object?>{}, response: ''),
      );
      expect(lines, hasLength(1));
    });

    test('bodies show one field per line, nested values indented, under an aligned label', () {
      final lines = _plain.render(
        httpEntry(
          method: 'POST',
          url: '/api/Auth/Signin',
          status: 200,
          body: {'userName': '218900000000', 'pin': '••••••••'},
          response: {
            'content': {'validTo': '2032-07-30T16:19:26Z', 'refreshToken': '', 'creds': 17},
            'type': 1,
            'messages': <Object?>[],
            'accounts': [
              {'accId': 1, 'nickName': 'Main'},
              {'accId': 2, 'nickName': 'Savings'},
            ],
          },
        ),
      );
      expect(lines.skip(1), [
        '    body  userName: 218900000000',
        '          pin: ••••••••',
        '    resp  content:',
        '            validTo: 2032-07-30T16:19:26Z',
        '            refreshToken: ""',
        '            creds: 17',
        '          type: 1',
        '          messages: []',
        '          accounts:',
        '            - accId: 1',
        '              nickName: Main',
        '            - accId: 2',
        '              nickName: Savings',
      ]);
    });

    test('a JSON text body is decoded; other text keeps its lines', () {
      final json = _plain.render(
        httpEntry(method: 'GET', url: '/a', status: 200, response: '{"type":1,"messages":["ok"]}'),
      );
      expect(json.skip(1), ['    resp  type: 1', '          messages: [ok]']);
      final text = _plain.render(httpEntry(method: 'GET', url: '/a', status: 500, response: 'Server error\nTry later'));
      expect(text.skip(1), ['    resp  Server error', '          Try later']);
    });

    test("Dart's map text ({a: 1, b: x}) is split into fields too", () {
      final lines = _plain.render(
        httpEntry(method: 'POST', url: '/a', status: 200, body: '{userId: 1, tags: [a, b], meta: {x: 1}, pin: 9}'),
      );
      expect(lines.skip(1), [
        '    body  userId: 1',
        '          tags: [a, b]',
        '          meta: {x: 1}',
        '          pin: 9',
      ]);
    });

    test('long values are shortened and long bodies stop after 14 lines', () {
      final lines = _plain.render(
        httpEntry(
          method: 'GET',
          url: '/a',
          status: 200,
          response: {for (var i = 0; i < 30; i++) 'field$i': i == 0 ? 'x' * 300 : i},
        ),
      );
      final resp = lines.skip(1).toList();
      expect(resp.first.length, lessThan(130));
      expect(resp.first, endsWith('…'));
      expect(resp, hasLength(15));
      expect(resp.last, '          … 16 more lines');
    });

    test('the body limits can be raised', () {
      final lines = _plain.render(
        httpEntry(
          method: 'GET',
          url: '/a',
          status: 200,
          response: {for (var i = 0; i < 30; i++) 'field$i': i == 0 ? 'x' * 300 : i},
          maxBodyLines: 30,
          maxLineWidth: 400,
        ),
      );
      expect(lines, hasLength(31));
      expect(lines[1], contains('x' * 300));
    });

    test('headers get their own sections, with secrets masked', () {
      final lines = _plain.render(
        httpEntry(
          method: 'GET',
          url: '/a',
          status: 200,
          headers: {'Authorization': 'Bearer abc123', 'Accept': 'text/html'},
          responseHeaders: {
            'set-cookie': ['sid=s3cret'],
          },
          redact: Redactor(TidyConfig.defaultRedactKeys).apply,
        ),
      );
      final all = lines.join('\n');
      expect(lines, containsAllInOrder([startsWith('    headers  Authorization: '), endsWith('Accept: text/html')]));
      expect(all, contains('    resp headers  set-cookie: '));
      expect(all, allOf(isNot(contains('abc123')), isNot(contains('s3cret'))));
    });

    test('redact applies to the path, every body line, and tokens anywhere', () {
      const jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMDAxIn0.c2lnbmF0dXJl';
      final redactor = Redactor(TidyConfig.defaultRedactKeys);
      final lines = _plain.render(
        httpEntry(
          method: 'GET',
          url: 'http://h:1/api/Auth/SoftOtp?softToken=2A7C2544',
          status: 200,
          response: {'value': jwt, 'walletPin': '1234', 'name': 'Azer'},
          redact: redactor.apply,
        ),
      );
      final all = lines.join('\n');
      expect(lines.first, startsWith('/api/Auth/SoftOtp?softToken=•••••••• '));
      expect(lines.first, endsWith('  h:1  GET'));
      expect(all, isNot(contains('2A7C2544')));
      expect(all, isNot(contains('eyJ')));
      expect(all, contains('walletPin: ••••••••'));
      expect(all, contains('name: Azer'));
    });
  });

  test('the path and query are shown decoded, not percent-encoded', () {
    final line = _plain
        .render(httpEntry(method: 'GET', url: 'http://h:1/api/caf%C3%A9?q=%3Credacted%3E&n=a%20b', status: 200))
        .first;
    expect(line, startsWith('/api/café?q=<redacted>&n=a b '));
    expect(line, endsWith('  h:1  GET'));
  });

  test('httpOutcome follows the status class, and a transport error wins', () {
    expect(httpOutcome(status: 201), HttpOutcome.success);
    expect(httpOutcome(status: 302), HttpOutcome.info);
    expect(httpOutcome(status: 422), HttpOutcome.warning);
    expect(httpOutcome(status: 500), HttpOutcome.error);
    expect(httpOutcome(error: 'connection refused'), HttpOutcome.error);
    expect(httpOutcome(), HttpOutcome.success);
  });

  group('secrets by key', () {
    final redact = Redactor(TidyConfig.defaultRedactKeys).apply;
    List<String> bodyOf(Object? body) =>
        _plain.render(httpEntry(method: 'POST', url: '/a', status: 200, body: body, redact: redact)).skip(1).toList();

    test('everything under a sensitive key is masked, not laid out', () {
      expect(
        bodyOf({
          'auth': {
            'token': {'access': 'AAA', 'refresh': 'BBB'},
          },
          'user': 7,
        }),
        ['    body  auth:', '            token: ••••••••', '          user: 7'],
      );
    });

    test('a multi-word string, a list and a JSON text value are masked whole', () {
      expect(bodyOf({'password': 'correct horse battery'}), ['    body  password: ••••••••']);
      expect(
        bodyOf({
          'pin': [1, 2, 3, 4],
        }),
        ['    body  pin: ••••••••'],
      );
      expect(bodyOf('{"user": {"secret": "a b c"}, "n": 1}'), [
        '    body  user:',
        '            secret: ••••••••',
        '          n: 1',
      ]);
      expect(
        bodyOf({
          'items': [
            {'otp': 'x y'},
          ],
        }),
        ['    body  items:', '            - otp: ••••••••'],
      );
    });

    test('an empty value under a sensitive key stays visible', () {
      expect(bodyOf({'token': ''}), ['    body  token: ""']);
    });

    test("another logger's laid-out lines hide what is nested under a sensitive key", () {
      final lines = _plain
          .render(
            httpEntry(
              method: 'GET',
              url: '/a',
              status: 200,
              responseLines: ['auth:', '  token:', '    access: AAA', '    refresh: BBB', '  user: 7'],
              redact: redact,
            ),
          )
          .skip(1)
          .toList();
      expect(lines, ['    resp  auth:', '            token: ••••••••', '            user: 7']);
    });

    for (final (url, shown) in [
      ('http://h/api/login?password=Tom%26Jerry1&x=1', '/api/login?password=••••••••&x=1'),
      ('http://h/api/login?password=my%20secret%20pass', '/api/login?password=••••••••'),
      ('http://h/reset?user%5Bpassword%5D=hunter2', '/reset?user[password]=••••••••'),
      ('http://h/a?token=ab%2Ccd&q=a%20b', '/a?token=••••••••&q=a b'),
      ('/a?token=ab%2Ccd', '/a?token=••••••••'),
    ]) {
      test('the query value is masked before it is decoded: $url', () {
        final line = _plain.render(httpEntry(method: 'GET', url: url, status: 200, redact: redact)).first;
        expect(line.substring(0, _statusColumn).trimRight(), shown);
        expect(line, endsWith('  GET'));
      });
    }

    test('a query that does not decode to UTF-8 is shown as printed instead of throwing', () {
      final line = _plain.render(httpEntry(method: 'GET', url: 'http://h/a?name=Jos%E9&sig=%FF%FE', status: 200)).first;
      expect(line, startsWith('/a?name=Jos%E9&sig=%FF%FE '));
      expect(line, endsWith('  h  GET'));
    });
  });
}
