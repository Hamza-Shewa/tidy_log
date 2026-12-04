import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/tidy_log.dart';

/// `TidyLog.locate`: the public form of the widget location the tidy error
/// layout prints. The formatter goes through it, so these results are what
/// the console shows too.
void main() {
  tearDown(TidyLog.reset);

  /// Builds [app] and returns the errors Flutter reported. The failing
  /// elements stay mounted until the next pump.
  Future<List<FlutterErrorDetails>> errorsFrom(WidgetTester tester, Widget app) async {
    final captured = <FlutterErrorDetails>[];
    final saved = FlutterError.onError;
    FlutterError.onError = captured.add;
    try {
      await tester.pumpWidget(app);
    } finally {
      FlutterError.onError = saved;
    }
    expect(captured, isNotEmpty, reason: 'the test tree must produce an error');
    return captured;
  }

  /// The 1-based line of this file that contains [marker].
  int lineOf(String marker) =>
      File('test/flutter/locate_test.dart').readAsLinesSync().indexWhere((l) => l.contains(marker)) + 1;

  /// Details that carry only Flutter's "relevant error-causing widget" text,
  /// as errors do once they have been through Flutter's own reporting.
  FlutterErrorDetails describedAt(String creationLocation) => FlutterErrorDetails(
    exception: Exception('layout failed'),
    informationCollector: () => [
      ErrorDescription('The relevant error-causing widget was:\n  Row Row:$creationLocation'),
    ],
  );

  testWidgets('an overflow in your own Row returns its file:line and type', (tester) async {
    final errors = await errorsFrom(
      tester,
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 10,
            child: Row(children: [SizedBox(width: 100, height: 10)]), // <- overflowing Row
          ),
        ),
      ),
    );

    final overflow = errors.firstWhere((d) => d.exceptionAsString().contains('A RenderFlex overflowed'));
    final found = TidyLog.locate(overflow, projectPackages: const ['tidy_log']);

    expect(found, isNotNull);
    final line = lineOf('// <- overflowing Row');
    expect(
      found!.location,
      matches(
        RegExp(
          r'test/flutter/locate_test\.dart:'
          '$line'
          r':\d+$',
        ),
      ),
    );
    expect(found.widget, 'Row');
  });

  test('a widget created in the pub cache returns null', () {
    const pubCache = 'file:///home/me/.pub-cache/hosted/pub.dev/fancy_rows-1.0.0/lib/src/fancy_row.dart:12:5';
    const yours = 'file:///home/me/my_app/lib/home_page.dart:12:5';

    expect(TidyLog.locate(describedAt(pubCache)), isNull);
    // The same text pointing at your code is found, so the null above comes
    // from the pub-cache rule and not from the text being unreadable.
    expect(TidyLog.locate(describedAt(yours)), (location: 'lib/home_page.dart:12:5', widget: 'Row'));
  });

  test('package: locations count only for projectPackages, which defaults to TidyLog.projectPackages', () {
    final details = describedAt('package:my_app/home_page.dart:3:9');
    const expected = (location: 'lib/home_page.dart:3:9', widget: 'Row');

    expect(TidyLog.locate(details, projectPackages: const ['my_app']), expected);
    expect(TidyLog.locate(details, projectPackages: const ['other_app']), isNull);

    expect(TidyLog.locate(details), isNull, reason: 'the default project package is `app`');
    TidyLog.configure(projectPackages: const ['my_app']);
    expect(TidyLog.locate(details), expected);
  });

  test('details without a DebugCreator or error-causing widget text return null', () {
    expect(TidyLog.locate(FlutterErrorDetails(exception: Exception('boom'))), isNull);
    expect(
      TidyLog.locate(
        FlutterErrorDetails(
          exception: Exception('boom'),
          informationCollector: () => [ErrorDescription('Something went wrong in lib/home_page.dart:12:5')],
        ),
      ),
      isNull,
    );
  });

  test('never throws: a failing information collector returns null', () {
    final details = FlutterErrorDetails(
      exception: Exception('boom'),
      informationCollector: () => throw StateError('collector failed'),
    );

    expect(TidyLog.locate(details), isNull);
    expect(TidyLog.locate(describedAt('package:my_app/home_page.dart:3:9'), projectPackages: const []), isNull);
  });
}
