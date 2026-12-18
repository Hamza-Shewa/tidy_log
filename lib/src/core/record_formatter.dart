import 'package:stack_trace/stack_trace.dart';

import 'entry.dart';
import 'level.dart';
import 'stack_trimmer.dart';

/// Builds the console entry for one log call or caught error.
///
/// [errorText] replaces `error.toString()` under the message, for errors
/// whose own text is long or unhelpful (see the tidy_log describers). All of
/// its lines are printed, so a `FormatException` keeps the text it failed on.
///
/// Layout:
/// ```
/// ERR Bad state: no user                                    · HomePage
///     at lib/app/view/home_page.dart:145:12  HomePage._onTap
///     ┊ lib/app/view/home_page.dart:98:5  HomePage.build
///     ┊ … 38 frames hidden
/// ```
Entry formatRecord({
  required Level level,
  required String message,
  required List<String> projectPackages,
  String? tag,
  Object? error,
  StackTrace? stackTrace,
  TrimmedStack? trimmed,
  List<String> notes = const [],
  String? errorText,
}) {
  final lines = message.split('\n');
  errorText ??= error?.toString();
  final stack =
      trimmed ??
      (stackTrace == null || stackTrace == StackTrace.empty
          ? TrimmedStack.empty
          : trimStack(Trace.from(stackTrace), projectPackages: projectPackages));
  final isError = level.index >= Level.error.index;
  return Entry(
    head: [level.labelSpan, Span(lines.first, isError ? Tone.errorBold : level.messageTone)],
    source: tag,
    details: [
      for (final extra in lines.skip(1)) [Span(extra, level.messageTone)],
      if (errorText != null && errorText != message)
        for (final line in errorText.split('\n'))
          if (line.trim().isNotEmpty) [Span(line.trimRight(), level.messageTone)],
      for (final note in notes) [Span(note, Tone.secondary)],
      ...stackDetails(stack, level),
    ],
  );
}

/// Detail lines for a trimmed stack: the location first, then the trail.
List<List<Span>> stackDetails(TrimmedStack stack, Level level, {String? hiddenNote}) {
  final location = stack.location;
  if (location == null) return const [];
  final strong = level.index >= Level.error.index ? Tone.errorBold : level.messageTone;
  final hidden = [if (stack.hidden > 0) '… ${framesHidden(stack.hidden)}', ?hiddenNote].join(' · ');
  return [
    [Span('at ', strong), Span(location.location, Tone.path), Span('  ${location.member}', Tone.secondary)],
    for (final frame in stack.trail)
      [const Span('┊ ', Tone.dim), Span(frame.location, Tone.pathDim), Span('  ${frame.member}', Tone.dim)],
    if (hidden.isNotEmpty) [Span('┊ $hidden', Tone.dim)],
  ];
}

/// `┊ … 1 more line hidden`, `┊ … 3 more lines hidden`: the note under a text
/// that was cut, so nothing goes missing silently.
String linesHidden(int n) => '┊ … $n more ${n == 1 ? 'line' : 'lines'} hidden';

/// `1 frame hidden`, `3 frames hidden`.
String framesHidden(int n) => n == 1 ? '1 frame hidden' : '$n frames hidden';
