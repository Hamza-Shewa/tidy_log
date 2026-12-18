import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/tidy_log.dart';

import 'fake_adapter.dart';

void main() {
  late List<String> printed;
  late List<DateTime> times;

  setUp(() {
    printed = [];
    times = [DateTime(2026, 11, 15, 15, 21, 9), DateTime(2026, 11, 15, 15, 21, 9, 1003)];
    TidyLog.reset();
    TidyLog.configure(enabled: true, color: false, printer: printed.add);
  });
  tearDown(TidyLog.reset);

  Dio dio(FakeAdapter adapter) => Dio(BaseOptions(baseUrl: 'http://10.0.0.1:4013'))
    ..httpClientAdapter = adapter
    ..interceptors.add(TidyDioInterceptor(clock: () => times.removeAt(0)));

  test('an error response prints one entry with status, timing, masked body and response', () async {
    final client = dio(FakeAdapter(status: 401, body: jsonEncode({'error': 'bad pin'})));
    await expectLater(
      client.post<Object?>('/api/Auth/Signin', data: {'userId': 1, 'pin': 12345678}),
      throwsA(isA<DioException>()),
    );
    expect(printed, [
      '${'POST'.padRight(7)}${'/api/Auth/Signin'.padRight(46)}  401  ${'1,003 ms'.padLeft(9)}  15:21:09  10.0.0.1:4013',
      '    body  userId: 1',
      '          pin: ••••••••',
      '    resp  error: bad pin',
    ]);
  });

  test('a transport failure prints ERR with a short reason', () async {
    final client = dio(
      FakeAdapter(error: const SocketException('Connection refused', osError: OSError('Connection refused', 111))),
    );
    await expectLater(client.get<Object?>('/api/ping'), throwsA(isA<DioException>()));
    expect(printed, [
      '${'GET'.padRight(7)}${'/api/ping'.padRight(46)}  ERR  ${'1,003 ms'.padLeft(9)}  15:21:09  10.0.0.1:4013',
      '    ✕ connection refused',
    ]);
  });

  test('secrets in the URL are masked, like in the body', () async {
    final client = dio(FakeAdapter(body: '{}'));
    await client.get<Object?>('/api/Auth/SoftOtp', queryParameters: {'softToken': '2A7C2544', 'lang': 'ar'});
    expect(printed.single, contains('/api/Auth/SoftOtp?softToken=••••••••&lang=ar'));
    expect(printed.join('\n'), isNot(contains('2A7C2544')));
  });

  test('a form upload shows its fields and file names', () async {
    final client = dio(FakeAdapter(body: '{}'));
    await client.post<Object?>(
      '/api/upload',
      data: FormData.fromMap({'name': 'passport', 'file': MultipartFile.fromString('abc', filename: 'scan.png')}),
    );
    expect(printed.skip(1), ['    body  name: passport', '          file: <file scan.png (3 bytes)>']);
  });

  group('how much of a body is printed', () {
    final body = jsonEncode({for (var i = 1; i <= 20; i++) 'f$i': 'v$i'});

    test('is 14 lines by default, and the rest is counted', () async {
      await dio(FakeAdapter(body: body)).get<Object?>('/a');
      expect(printed, contains('          f14: v14'));
      expect(printed.join('\n'), isNot(contains('f15')));
      expect(printed.last, contains('6 more lines'));
    });

    test('follows httpBodyLines and httpBodyWidth', () async {
      TidyLog.configure(httpBodyLines: 50, httpBodyWidth: 300);
      final long = 'x' * 200;
      await dio(
        FakeAdapter(body: jsonEncode({'long': long, ...jsonDecode(body) as Map<String, Object?>})),
      ).get<Object?>('/a');
      expect(printed, contains('    resp  long: $long'));
      expect(printed.last, '          f20: v20');
    });

    test('a limit below 1 counts as 1, and reset restores the defaults', () {
      TidyLog.configure(httpBodyLines: 0, httpBodyWidth: -5);
      expect((TidyLog.httpBodyLines, TidyLog.httpBodyWidth), (1, 1));
      TidyLog.reset();
      expect((TidyLog.httpBodyLines, TidyLog.httpBodyWidth, TidyLog.httpHeaders), (14, 110, false));
    });
  });

  group('headers', () {
    Future<void> send() => dio(
      FakeAdapter(),
    ).get<Object?>('/a', options: Options(headers: {'Authorization': 'Bearer abc123', 'X-Trace': 't-1'}));

    test('are printed on request, with secrets masked', () async {
      TidyLog.configure(httpHeaders: true);
      await send();
      final out = printed.join('\n');
      expect(out, contains('X-Trace: t-1'));
      expect(out, contains('Authorization: ••••••••'));
      expect(out, isNot(contains('abc123')));
      expect(printed, contains('    resp headers  content-type: application/json'));
    });

    test('stay out by default and when bodies are off', () async {
      await send();
      expect(printed.join('\n'), isNot(contains('X-Trace')));

      printed.clear();
      times = [DateTime(2026), DateTime(2026)];
      TidyLog.configure(httpHeaders: true, httpBodies: HttpBodies.never);
      await send();
      expect(printed, hasLength(1));
    });
  });

  test('logBodies: false keeps bodies out of the log', () async {
    final client = Dio(BaseOptions(baseUrl: 'http://h'))
      ..httpClientAdapter = FakeAdapter(body: '{"secret":"x"}')
      ..interceptors.add(TidyDioInterceptor(logBodies: false, clock: () => times.removeAt(0)));
    await client.post<Object?>('/a', data: {'a': 1});
    expect(printed, hasLength(1));
    expect(printed.single, matches(RegExp(r'^POST +/a +200  ')));
  });
}
