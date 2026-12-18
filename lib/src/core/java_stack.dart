import 'entry.dart';
import 'record_formatter.dart' show framesHidden;

final _javaFrame = RegExp(r'^\s*at (.+)$');
final _moreFrames = RegExp(r'^\.\.\. \d+ (?:more|common frames omitted)$');
final _exception = RegExp(r'^\s*(?:([A-Za-z_$][\w$]*\.)+)?([A-Z][\w$]*(?:Exception|Error|Throwable))\b(.*)$');

/// Java and Android frames that are rarely where the problem is.
const javaSdkPrefixes = [
  'android.', 'androidx.', 'java.', 'javax.', 'kotlin.', 'kotlinx.', 'com.android.', 'dalvik.', 'libcore.', //
  'sun.', 'io.flutter.', 'com.google.android.', 'com.google.crypto.',
];

/// True when [line] is a Java exception line such as
/// `java.lang.IllegalStateException: Keystore entry missing`.
bool isJavaException(String line) => _exception.hasMatch(line);

/// `java.lang.SecurityException: x` → `SecurityException: x`.
String shortJavaException(String text) {
  final m = _exception.firstMatch(text);
  if (m == null) return text;
  final rest = m[3]!.trim();
  final message = rest.endsWith(':') ? rest.substring(0, rest.length - 1) : rest;
  return '${m[2]}$message';
}

/// A Java or Kotlin stack trace reduced to what the console shows: the first
/// frame outside the Android and Java SDKs, how many frames were left out,
/// every `Caused by`, and the lines that are none of these.
final class JavaStack {
  const JavaStack._({
    required this.exception,
    required this.frame,
    required this.frameCount,
    required this.causes,
    required this.extra,
  });

  /// The first exception line, shortened (`IllegalStateException: …`).
  final String? exception;

  /// The most useful frame: the first one outside [javaSdkPrefixes], or the
  /// top frame when every frame is SDK code.
  final String frame;
  final int frameCount;

  /// Every `Caused by:` exception, shortened, the root cause last.
  final List<String> causes;

  /// The root cause.
  String? get cause => causes.lastOrNull;

  /// Other lines of the trace: the rest of a message that spans several
  /// lines, `Suppressed: …`.
  final List<String> extra;

  /// `… 14 frames hidden · caused by IOException: decryption failed`, or an
  /// empty string when there is nothing to add. Several causes are joined as
  /// `caused by A: x → B: y`.
  String get note => [
    if (frameCount > 1) '… ${framesHidden(frameCount - 1)}',
    if (causes.isNotEmpty) 'caused by ${causes.join(' → ')}',
  ].join(' · ');
}

/// Parses the lines of a Java stack trace. Returns null when no line is a
/// frame (`at …`).
JavaStack? parseJavaStack(Iterable<String> lines) {
  final trimmed = [for (final l in lines) l.trim()];
  final frames = [for (final l in trimmed) ?_javaFrame.firstMatch(l)?[1]];
  if (frames.isEmpty) return null;
  final causes = [
    for (final l in trimmed)
      if (l.startsWith('Caused by: ')) shortJavaException(l.substring('Caused by: '.length)),
  ];
  final exception = trimmed.firstWhere((l) => !l.startsWith('Caused by: ') && _exception.hasMatch(l), orElse: () => '');
  return JavaStack._(
    exception: exception.isEmpty ? null : shortJavaException(exception),
    frame: frames.firstWhere((f) => !javaSdkPrefixes.any(f.startsWith), orElse: () => frames.first),
    frameCount: frames.length,
    causes: causes,
    extra: [
      for (final l in trimmed)
        if (l.isNotEmpty &&
            l != exception &&
            !l.startsWith('Caused by: ') &&
            !_javaFrame.hasMatch(l) &&
            !_moreFrames.hasMatch(l))
          l,
    ],
  );
}

/// A Java frame with its file part highlighted:
/// `com.app.Main.run(Main.kt:40)` → `com.app.Main.run(` + `Main.kt:40` + `)`.
List<Span> javaFrameSpans(String frame, Tone tone) {
  final m = RegExp(r'^(.*\()([^()]+:\d+)(\).*)$').firstMatch(frame);
  if (m == null) return [Span(frame, tone)];
  return [Span(m[1]!, tone), Span(m[2]!, Tone.path), Span(m[3]!, tone)];
}
