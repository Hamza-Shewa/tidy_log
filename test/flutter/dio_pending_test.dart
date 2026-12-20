import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/tidy_log.dart';

/// Takes the error without failing the zone: nobody waits for it here.
final class _ErrorHandler extends ErrorInterceptorHandler {
  @override
  void next(DioException error) {}
}

void main() {
  late List<String> printed;

  setUp(() {
    printed = [];
    TidyLog.reset();
    TidyLog.configure(enabled: true, color: false, printer: printed.add);
    TidyDioInterceptor.reportPendingInTests = true;
  });
  tearDown(() {
    TidyLog.reset();
    TidyDioInterceptor.reportPendingInTests = false;
  });

  TidyDioInterceptor interceptor({Duration? pendingAfter = const Duration(seconds: 10), HttpBodies? bodies}) =>
      TidyDioInterceptor(pendingAfter: pendingAfter, bodies: bodies, clock: () => DateTime(2026, 11, 15, 15, 21, 9));

  RequestOptions request([String path = '/api/pay']) =>
      RequestOptions(baseUrl: 'http://h', path: path, method: 'POST', data: {'amount': 5, 'pin': '1234'});

  void send(TidyDioInterceptor log, RequestOptions options) => log.onRequest(options, RequestInterceptorHandler());

  void answer(TidyDioInterceptor log, RequestOptions options) =>
      log.onResponse(Response<Object?>(requestOptions: options, statusCode: 200), ResponseInterceptorHandler());

  Iterable<String> waiting() => printed.where((l) => l.contains('no response yet'));

  test('a request without an answer is logged once, with its start time and masked body', () {
    fakeAsync((async) {
      send(interceptor(), request());
      async.elapse(const Duration(milliseconds: 9999));
      expect(printed, isEmpty);

      async.elapse(const Duration(minutes: 5));
      expect(printed.first, matches(RegExp(r'^/api/pay +! .*15:21:09  h  POST$')));
      expect(printed.skip(1), ['    ! no response yet after 10 s', '    body  amount: 5', '          pin: ••••••••']);
    });
  });

  test('a late answer is still logged', () {
    fakeAsync((async) {
      final log = interceptor(bodies: HttpBodies.never);
      final options = request();
      send(log, options);
      async.elapse(const Duration(seconds: 11));
      answer(log, options);
      expect(waiting(), hasLength(1));
      expect(printed.last, matches(RegExp(r'^/api/pay +200 .*  POST$')));
    });
  });

  test('a response or an error in time ends the wait', () {
    fakeAsync((async) {
      final log = interceptor();
      final (ok, failed) = (request('/ok'), request('/failed'));
      send(log, ok);
      send(log, failed);
      answer(log, ok);
      log.onError(DioException(requestOptions: failed, type: DioExceptionType.cancel), _ErrorHandler());
      expect(async.pendingTimers, isEmpty);
      async.elapse(const Duration(minutes: 1));
      expect(waiting(), isEmpty);
      expect(printed.where(RegExp(r'^/(ok|failed) .*  POST$').hasMatch), hasLength(2));
    });
  });

  test('a retry with the same options starts the wait over', () {
    fakeAsync((async) {
      final log = interceptor();
      final options = request();
      send(log, options);
      async.elapse(const Duration(seconds: 6));
      send(log, options);
      async.elapse(const Duration(seconds: 6));
      expect(waiting(), isEmpty);
      async.elapse(const Duration(seconds: 4));
      expect(waiting(), hasLength(1));
    });
  });

  test('an answer whose options another interceptor replaced ends the wait for the same call only', () {
    fakeAsync((async) {
      final log = interceptor();
      send(log, request());
      send(log, request('/api/other'));
      answer(log, request());
      async.elapse(const Duration(seconds: 11));
      expect(waiting(), hasLength(1));
      expect(printed.where((l) => l.contains('/api/other')), hasLength(1));
    });
  });

  test('a late answer does not end the wait of a newer call to the same URL', () {
    fakeAsync((async) {
      final log = interceptor();
      final first = request();
      send(log, first);
      async.elapse(const Duration(seconds: 11));
      send(log, request());
      answer(log, first);
      async.elapse(const Duration(seconds: 11));
      expect(waiting(), hasLength(2));
    });
  });

  test('pendingAfter: null and a disabled logger start no timer', () {
    fakeAsync((async) {
      send(interceptor(pendingAfter: null), request());
      TidyLog.configure(enabled: false);
      send(interceptor(), request());
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('the report names its own delay and is a warning', () {
    fakeAsync((async) {
      TidyLog.configure(minLevel: Level.warning);
      send(interceptor(pendingAfter: const Duration(milliseconds: 1500)), request());
      async.elapse(const Duration(seconds: 2));
      expect(waiting().single, '    ! no response yet after 1,500 ms');

      printed.clear();
      TidyLog.configure(minLevel: Level.error);
      send(interceptor(), request());
      async.elapse(const Duration(seconds: 11));
      expect(printed, isEmpty);
    });
  });

  test('a widget test does not fail on the timer of a request another interceptor answers', () {
    TidyDioInterceptor.reportPendingInTests = false;
    fakeAsync((async) {
      send(interceptor(), request());
      expect(async.pendingTimers, isEmpty);
    });
  });
}
