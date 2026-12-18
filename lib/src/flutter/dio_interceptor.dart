import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../core.dart';
import 'in_test_stub.dart' if (dart.library.io) 'in_test_io.dart';

import 'error_text.dart';
import 'http_rules.dart';
import 'tidy_log.dart';

/// Rules that already threw once, so each is reported a single time.
final _failedRules = Expando<bool>('tidy_log.failedRule');

/// Logs each Dio request as one entry when it finishes:
/// ```
/// POST   /api/Auth/Signin                                200 ✕    52 ms  15:21:09  10.0.2.2:4013
///     ✕ Invalid PIN
///     rule  success = false → error
///     body  userId: 1
///           pin: ••••••••
///     resp  success: false
///           message: Invalid PIN
/// ```
/// The head line holds the method, the path with its query, the status, the
/// duration, the start time and the host. Under it come the reason (a
/// transport error, or the message of a [ResponseRule]), the rule that
/// decided, and the request `body` and the `resp`onse, one field per line.
///
/// The status is green for 2xx, light yellow for 3xx, yellow for 4xx and
/// magenta for 5xx; a rule's error on a lower status is red. Values of the
/// configured redaction keys are masked, in the path too. Add it instead of a
/// Dio pretty logger: `dio.interceptors.add(TidyDioInterceptor())`.
///
/// [rules] classify responses by their body, for backends that answer 200
/// with `success: false` (see [ResponseRule]). When null, the rules from
/// `TidyLog.configure(httpRules: …)` apply. [bodies] overrides
/// `TidyLog.configure(httpBodies: …)` for this client. [logBodies] false is
/// the same as `bodies: HttpBodies.never` and is kept for compatibility.
///
/// Each line is logged at the level of its outcome (success and info at
/// info, then warning, error), so `minLevel` can hide successful calls.
///
/// A request with no answer after [pendingAfter] (10 seconds by default) is
/// logged once as a warning, `no response yet after 10 s`, so a call that
/// hangs is not missing from the log. When the answer does arrive it is logged
/// as usual. A call another interceptor answers without passing it on (a cache
/// using `handler.resolve`) never reaches this one, so it is reported as
/// waiting too; pass `pendingAfter: null` to turn the report off. Under
/// `flutter test` it is always off, because a widget test fails while a timer
/// is still waiting; tests run with `--platform chrome` cannot tell, and need
/// `pendingAfter: null`.
///
/// Logging never changes the call: the request, response or error always
/// goes on to the next handler as it came, even if logging it fails.
final class TidyDioInterceptor extends Interceptor {
  TidyDioInterceptor({
    this.logBodies = true,
    this.bodies,
    this.rules,
    this.pendingAfter = const Duration(seconds: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final bool logBodies;
  final HttpBodies? bodies;
  final List<ResponseRule>? rules;

  /// How long a request may wait before it is logged as unanswered. Null
  /// never logs it.
  final Duration? pendingAfter;
  final DateTime Function() _clock;

  /// Turns the [pendingAfter] report on under `flutter test`.
  @visibleForTesting
  static bool reportPendingInTests = false;

  /// When each request started. Kept here rather than in
  /// [RequestOptions.extra], which can be unmodifiable and which other
  /// interceptors may read. Options another interceptor replaced have no
  /// entry and are logged without timing.
  final _started = Expando<DateTime>('tidy_log.start');

  /// Requests waiting for an answer, until [pendingAfter] has passed.
  final _pending = <({RequestOptions options, Timer timer})>[];

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    try {
      guardLogging(() {
        _started[options] = _clock();
        _watch(options);
      });
    } finally {
      handler.next(options);
    }
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    try {
      guardLogging(() {
        _answered(response.requestOptions);
        _log(response.requestOptions, response: response);
      });
    } finally {
      handler.next(response);
    }
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    try {
      guardLogging(() {
        _answered(err.requestOptions);
        final response = err.response;
        if (response != null) {
          _log(err.requestOptions, response: response);
        } else {
          _log(err.requestOptions, error: dioReason(err));
        }
      });
    } finally {
      handler.next(err);
    }
  }

  /// Starts the wait for [options]; a retry with the same options starts over.
  void _watch(RequestOptions options) {
    final after = pendingAfter;
    _forget((p) => identical(p.options, options));
    if (after == null || !TidyLog.enabled || (inFlutterTest && !reportPendingInTests)) return;
    final timer = Timer(after, () {
      _forget((p) => identical(p.options, options));
      guardLogging(() => _logWaiting(options, after));
    });
    _pending.add((options: options, timer: timer));
  }

  /// Ends the wait for [options]. Options this interceptor never saw were
  /// replaced by another one on the way, so the same call is looked for.
  void _answered(RequestOptions options) {
    if (_started[options] != null) {
      _forget((p) => identical(p.options, options));
    } else if (_pending.isNotEmpty) {
      final uri = options.uri;
      _forget((p) => p.options.method == options.method && p.options.uri == uri);
    }
  }

  /// Drops the first waiting request that matches [test].
  void _forget(bool Function(({RequestOptions options, Timer timer}) pending) test) {
    final index = _pending.indexWhere(test);
    if (index >= 0) _pending.removeAt(index).timer.cancel();
  }

  void _logWaiting(RequestOptions options, Duration after) {
    const outcome = HttpOutcome.warning;
    final start = _started[options];
    final show = _showsBodies(outcome);
    final entry = httpEntry(
      method: options.method,
      url: options.uri.toString(),
      time: start == null ? null : _hms(start),
      outcome: outcome,
      verdict: 'no response yet after ${durationText(after)}',
      headers: show && TidyLog.httpHeaders ? options.headers : null,
      body: show ? _requestData(options.data) : null,
      maxBodyLines: TidyLog.httpBodyLines,
      maxLineWidth: TidyLog.httpBodyWidth,
      redact: TidyLog.redact,
    );
    TidyLog.emit(entry, level: _level(outcome));
  }

  bool _showsBodies(HttpOutcome outcome) => switch (logBodies ? (bodies ?? TidyLog.httpBodies) : HttpBodies.never) {
    HttpBodies.always => true,
    HttpBodies.never => false,
    HttpBodies.onFailure => outcome == HttpOutcome.warning || outcome == HttpOutcome.error,
  };

  void _log(RequestOptions options, {Response<dynamic>? response, String? error}) {
    final start = _started[options];
    final now = _clock();
    final status = response?.statusCode;
    final verdict = response == null ? null : _verdict(response);
    final outcome = verdict?.outcome ?? httpOutcome(status: status, error: error);
    final show = _showsBodies(outcome);
    final showHeaders = show && TidyLog.httpHeaders;
    final data = response?.data;
    final entry = httpEntry(
      method: options.method,
      url: options.uri.toString(),
      status: status,
      error: error,
      durationMs: start == null ? null : now.difference(start).inMilliseconds,
      time: start == null ? null : _hms(start),
      outcome: verdict?.outcome,
      verdict: verdict?.message,
      rule: verdict?.reason,
      headers: showHeaders ? options.headers : null,
      responseHeaders: showHeaders && response != null ? _headerFields(response.headers) : null,
      body: show ? _requestData(options.data) : null,
      response: show ? data : null,
      maxBodyLines: TidyLog.httpBodyLines,
      maxLineWidth: TidyLog.httpBodyWidth,
      redact: TidyLog.redact,
    );
    TidyLog.emit(entry, level: _level(outcome));
  }

  /// Response headers as `name: value`, a list only for repeated ones.
  static Map<String, Object> _headerFields(Headers headers) => {
    for (final MapEntry(:key, :value) in headers.map.entries) key: value.length == 1 ? value.single : value,
  };

  /// Form uploads as their fields and file names, everything else as is.
  static Object? _requestData(Object? data) => switch (data) {
    FormData() => {
      for (final field in data.fields) field.key: field.value,
      for (final file in data.files) file.key: '<file ${file.value.filename ?? ''} (${file.value.length} bytes)>',
    },
    _ => data,
  };

  /// The first verdict from the rules. A rule that throws is skipped, so a
  /// bug in a rule never hides the call itself, and is reported with a
  /// warning the first time it throws.
  RuleVerdict? _verdict(Response<dynamic> response) {
    for (final rule in rules ?? TidyLog.httpRules) {
      try {
        final verdict = rule.evaluate(response);
        if (verdict != null) return verdict;
      } on Object catch (error) {
        if (_failedRules[rule] == null) {
          _failedRules[rule] = true;
          guardLogging(
            () => TidyLog.w('Response rule failed: ${describeError(error)?.first ?? error}', tag: 'tidy_log'),
          );
        }
      }
    }
    return null;
  }

  static Level _level(HttpOutcome outcome) => switch (outcome) {
    HttpOutcome.success || HttpOutcome.info => Level.info,
    HttpOutcome.warning => Level.warning,
    HttpOutcome.error => Level.error,
  };

  static String _hms(DateTime t) => [t.hour, t.minute, t.second].map((v) => '$v'.padLeft(2, '0')).join(':');
}
