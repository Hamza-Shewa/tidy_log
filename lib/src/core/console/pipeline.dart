import '../entry.dart';
import '../flutter_messages.dart';
import '../level.dart';
import '../renderer.dart' show startsWithAnsi;
import '../stack_trimmer.dart';
import '../record_formatter.dart';
import 'block_folder.dart';
import 'config.dart';
import 'logcat_line.dart';
import 'noise_filter.dart';
import 'pretty_http.dart';
import 'redactor.dart';
import 'repeat_collapser.dart';
import 'restyler.dart';

final _boxStart = RegExp(r'^══╡ EXCEPTION CAUGHT BY (.+?) ╞═*$');
final _boxEnd = RegExp(r'^═{20,}$');
final _dartFrame = RegExp(r'^#\d+\s');

/// Lines of an error box that say nothing themselves: its end, and the text
/// around the stack.
final _boxFiller = RegExp(
  r'^(?:═{20,}$|When the exception was thrown, this was the stack|<asynchronous suspension>|\(elided )',
);
final _again = RegExp(r'^Another exception was thrown: (.*)$');
final _restarted = RegExp(r'^(Restarted application|Reloaded \d+(?: of \d+)? librar(?:y|ies)) in ([\d,]+)\s?ms\b');

/// The first line of a tombstone. While an app crashes the Flutter tool prints
/// the dumper's lines without their `F/DEBUG(pid): ` prefix.
final _tombstoneStart = RegExp(r'^(?:\*\*\* ){15}\*\*\*$');

/// What the lines of a tombstone look like. Anything else is shown, even in
/// the middle of one.
final _tombstoneLine = RegExp(
  r'^(?:\s+\S|\*\*\* |--- |backtrace:|\d+ total frames|signal \d|pid: |uid: |tid: |memory (?:near|map)|open files|'
  r'(?:Build fingerprint|Kernel Release|Revision|ABI|Timestamp|Process uptime|Page size|Executable|Cmdline|Abort message|'
  r'Cause|Note|NOTE|Trace|ZygotePid|tagged_addr_ctrl|pac_enabled_keys|esr|log|Tombstone written to)\b)',
);

/// The last line of a tombstone, then what can follow one that was cut off:
/// a blank line or the Flutter tool's own messages.
final _tombstoneEnd = RegExp(r'^Tombstone written to: ');
final _afterTombstone = RegExp(
  r'^(?:\s*$|Lost connection to device|Application finished|Launching |Performing hot |Restarted |Reloaded )',
);
final _sourceLocation = RegExp(r'((?:package:|file://)\S+?\.dart|lib/\S+?\.dart):(\d+):(\d+)');

/// The whole cleaner: feed it the Flutter tool's text output line by line,
/// get back [Entry] values ready to render.
///
/// It is synchronous and has no timers or IO, so it is easy to test. The
/// wrapper calls [flush] when the output goes quiet, so held-back lines
/// (open blocks, repeat counts) still show up promptly. [clock] is only read
/// to tell how long an HTTP box has been waiting for its last lines.
///
/// Every entry is redacted before it is emitted, coloured lines from other
/// logging packages included; only TidyLog's own lines (see
/// [isTidyLogLine]), already redacted in the app, pass through untouched.
final class ConsolePipeline {
  ConsolePipeline(this.config, {DateTime Function()? clock})
    : _filter = NoiseFilter(config),
      _redactor = Redactor(config.redactKeys),
      _restyler = Restyler(config),
      _folder = BlockFolder(clock: clock),
      _http = PrettyHttpPairer(
        redact: Redactor(config.redactKeys).apply,
        rules: config.httpRules,
        maxBodyLines: config.httpBodyLines,
        maxLineWidth: config.httpBodyWidth,
      );

  final TidyConfig config;
  final NoiseFilter _filter;
  final Redactor _redactor;
  final Restyler _restyler;
  final PrettyHttpPairer _http;
  final BlockFolder _folder;
  final _collapser = RepeatCollapser();
  final _seenPids = <int>{};
  int? _currentPid;
  List<String>? _box;
  String? _boxCaughtBy;
  bool _inTombstone = false;

  List<Entry> add(String line) {
    final out = <Entry>[];
    if (_box != null) {
      _box!.add(line);
      if (_boxEnd.hasMatch(line)) out.addAll(_emit(_frameworkError()));
      return out;
    }

    final logcat = LogcatLine.tryParse(line);
    if (logcat == null) {
      out.addAll(_closeBlocks(_folder.flush()));
      final start = _boxStart.firstMatch(line);
      if (start != null) {
        _box = [];
        _boxCaughtBy = start[1];
        return out;
      }
      if (_isTombstone(line) && !config.nativeCrashes) return out;
      out.addAll(_emit(_rawLine(line)));
      return out;
    }
    _inTombstone = false;

    // The tombstone of a crash comes from the system's crash dumper, not from
    // a newly started app.
    final isNewProcess = !logcat.isCrashDump && _seenPids.add(logcat.pid);
    if (!_filter.shows(logcat)) {
      if (isNewProcess) out.addAll([..._closeBlocks(_folder.flush()), ..._newProcess(logcat.pid)]);
      return out;
    }
    out.addAll(_closeBlocks(_folder.add(logcat)));
    if (isNewProcess) out.addAll(_newProcess(logcat.pid));
    return out;
  }

  /// Ends the run: everything [flush] emits, plus HTTP boxes still waiting
  /// for their last lines and requests that never got their response (an
  /// idle [flush] keeps waiting for those).
  List<Entry> finish() => [
    ..._closeBlocks(_folder.flush(force: true)),
    ...flush(),
    for (final entry in _http.finish()) ..._emit(entry),
    ..._collapser.flush(),
  ];

  /// Whether an HTTP box is held back, waiting for the rest of its lines:
  /// call [flush] again a little later (two seconds) so it is not held until
  /// the next line arrives.
  bool get holdsPartialBox => _folder.holdsBox;

  /// Emits everything held back, except an HTTP box that is still waiting
  /// for its last lines (it is closed by a later [flush] once it has waited
  /// long enough, or by [finish]).
  List<Entry> flush() => [
    ..._closeBlocks(_folder.flush()),
    if (_box != null) ..._emit(_frameworkError()),
    ..._collapser.flush(),
  ];

  List<Entry> _newProcess(int pid) {
    _currentPid = pid;
    return _emit(Entry.divider('app started · pid $pid'));
  }

  List<Entry> _closeBlocks(List<Block> blocks) => [for (final block in blocks) ..._closeBlock(block)];

  List<Entry> _closeBlock(Block block) {
    // Blank Dart lines (pretty loggers print one before every box) are noise.
    if (block.first.isDart && block.messages.every((m) => m.trim().isEmpty)) return const [];
    // A blank line that only separated this block from the next box.
    while (block.messages.length > 1 && block.messages.last.trim().isEmpty) {
      block.messages.removeLast();
    }
    // The rest of a box that was closed early is counted, never printed:
    // it can hold the tail of a wrapped token.
    if (block.boxTail) return _emit(_hiddenBoxLines(block.lineCount));
    final box = block.isPrettyBox ? PrettyBox.parse(block.messages) : null;
    if (box != null) {
      return [
        for (final entry in _http.add(box)) ..._emit(entry),
        if (block.dropped > 0) ..._emit(_hiddenBoxLines(block.dropped)),
      ];
    }
    return _emit(_restyler.restyle(block, currentPid: _currentPid));
  }

  static Entry _hiddenBoxLines(int count) =>
      Entry(head: [Span('    ┊ … $count more HTTP box ${count == 1 ? 'line' : 'lines'} not shown', Tone.dim)]);

  List<Entry> _emit(Entry entry) => _collapser.add(_redact(entry));

  Entry _redact(Entry entry) {
    if (entry.preRendered) {
      // Coloured lines from other logging packages are redacted too, colour
      // codes and all; only TidyLog's own lines are trusted.
      final line = entry.head.map((s) => s.text).join();
      return isTidyLogLine(line) ? entry : Entry.raw(_redactor.apply(line));
    }
    List<Span> map(List<Span> spans) => [
      for (final s in spans) s.isLevelLabel ? s : Span(_redactor.apply(s.text), s.tone),
    ];
    return Entry(
      head: map(entry.head),
      source: entry.source,
      details: [for (final d in entry.details) map(d)],
      similarKey: entry.similarKey,
    );
  }

  /// Whether [line], which has no logcat prefix, belongs to a tombstone.
  bool _isTombstone(String line) {
    if (_tombstoneStart.hasMatch(line)) return _inTombstone = true;
    if (!_inTombstone) return false;
    if (_afterTombstone.hasMatch(line)) return _inTombstone = false;
    _inTombstone = !_tombstoneEnd.hasMatch(line);
    return _tombstoneLine.hasMatch(line);
  }

  Entry _rawLine(String line) {
    // Kept as printed, but redacted in [_redact] unless TidyLog printed it.
    if (startsWithAnsi(line)) return Entry.raw(line);
    final again = _again.firstMatch(line);
    if (again != null) {
      final message = stripRenderIds(again[1]!);
      return Entry(
        head: [Level.error.labelSpan, Span(message, Tone.error)],
        source: 'thrown again',
        // Follow-on layout errors name a different render object each time;
        // fold them into the first one as "↳ +N similar".
        similarKey: isFollowOnError(message) ? 'follow-on layout error' : null,
      );
    }
    final restart = _restarted.firstMatch(line);
    if (restart != null) {
      final what = restart[1]!.startsWith('Restarted') ? 'hot restart' : 'hot reload';
      return Entry.divider('$what · ${restart[2]} ms');
    }
    return Entry(head: [Span(line)]);
  }

  /// Folds Flutter's `══╡ EXCEPTION CAUGHT BY … ╞══` box into one entry.
  Entry _frameworkError() {
    final lines = _box!;
    final caughtBy = _boxCaughtBy ?? 'Flutter';
    _box = null;
    _boxCaughtBy = null;

    final thrown = lines.indexWhere((l) => l.startsWith('The following '));
    final body = lines.skip(thrown + 1).toList();
    final messageAt = body.indexWhere((l) => l.trim().isNotEmpty);
    final message = messageAt < 0 ? 'Flutter error' : body[messageAt].trim();
    // The paragraph the message starts; the paragraphs after it are counted.
    final notes = body.skip(messageAt + 1).takeWhile((l) => l.trim().isNotEmpty).map((l) => l.trim()).toList();

    var stack = trimStackText(lines.where(_dartFrame.hasMatch).join('\n'), projectPackages: config.projectPackages);
    final widgetAt = lines.indexWhere((l) => l.contains('relevant error-causing widget was'));
    final located = (widgetAt >= 0 ? lines.skip(widgetAt) : lines)
        .map(_sourceLocation.firstMatch)
        .firstWhere((m) => m != null, orElse: () => null);
    if (located != null && (stack.location == null || widgetAt >= 0)) {
      final uri = Uri.parse(located[1]!);
      final widget = widgetAt >= 0 ? lines[widgetAt + 1].trim().split(' ').first.replaceAll(RegExp(r':$'), '') : '';
      stack = TrimmedStack(
        location: FrameRef(
          '${displayPath(uri, appPackage: config.projectPackages.first)}:${located[2]}:${located[3]}',
          widget,
        ),
        trail: stack.trail,
        hidden: stack.hidden,
      );
    }

    // The widget's two lines are shown as the location.
    final widgetShown = located != null && widgetAt >= 0;
    var left = 0;
    for (var i = thrown + 1 + messageAt + 1 + notes.length; i < lines.length; i++) {
      if (lines[i].trim().isEmpty || _dartFrame.hasMatch(lines[i]) || _boxFiller.hasMatch(lines[i])) continue;
      if (widgetShown && (i == widgetAt || i == widgetAt + 1)) continue;
      left++;
    }

    return Entry(
      head: [Level.error.labelSpan, Span(message, Tone.errorBold)],
      source: 'caught by $caughtBy'.toLowerCase(),
      details: [
        for (final note in notes) [Span(note, Tone.secondary)],
        ...stackDetails(stack, Level.error),
        if (left > 0) [Span(linesHidden(left), Tone.dim)],
      ],
    );
  }
}
