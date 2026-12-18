import '../renderer.dart' show stripAnsi;
import 'logcat_line.dart';
import 'redactor.dart';

/// How the Flutter tool starts a Dart line on iOS, desktop and the web.
final _dartPrefix = RegExp(r'^flutter: ');

final _boxLine = RegExp(r'^[╔║╟╚]');

/// A line that only closes maps and lists, which no secret does.
final _closing = RegExp(r'^║[\s}\]),]*$');

/// The edges of a box drawn with light lines, and what they stand for.
const _edges = {'┌': '╔', '│': '║', '|': '║', '└': '╚'};
final _lightEdge = RegExp('^(?:\\||[┌│└])');

/// A key whose value starts on the next line: `token:`, `"token": {`,
/// `"token": "`. Groups: 1 the key, 2 what opens the value, if anything.
final _keyAtEnd = RegExp(r'^\s*(?:- )?"?([^\s":][^":]*?)"?\s*:\s*(["\[{]?)\s*$');

/// `key: …` or `"key": …`, as opposed to a piece of a wrapped value.
final _keyed = RegExp(r'^\s*(?:- )?"?[\w-]+"?\s*[:=]');

/// Masks the lines of the raw log one by one, leaving everything but the
/// secrets as it came.
///
/// A [Redactor] sees a single line, which is not enough for a
/// pretty_dio_logger box: it wraps a long token over several lines and prints
/// nested fields on lines of their own. So inside a box this remembers that a
/// secret is still open and masks whole lines until it ends. When in doubt it
/// masks too much, at most until the end of that part of the box.
///
/// The box also cuts long text every so many characters, anywhere: after a key
/// or in the middle of one. So each line is also masked together with the lines
/// above it, and covered when that finds more than masking it alone.
final class RawLogMasker {
  RawLogMasker(List<String> redactKeys) : _redactor = Redactor(redactKeys);

  final Redactor _redactor;

  /// The secret still open in each source's box.
  final _open = <String, _OpenSecret>{};

  /// What each source's box said last, unmasked, with its line breaks removed.
  final _before = <String, _Context>{};

  String apply(String line) {
    final logcat = LogcatLine.tryParse(line);
    final text = logcat?.message ?? line.replaceFirst(_dartPrefix, '');
    final shown = stripAnsi(text);
    final plain = shown.replaceFirstMapped(_lightEdge, (m) => _edges[m[0]]!);
    // Such a box (`[DIO]`) does not wrap its rows: only a nested map or list
    // can leave a secret open.
    final wraps = plain == shown;
    // Lines that are not part of a box can turn up in the middle of one, so
    // they leave the open secret as it is.
    if (!_boxLine.hasMatch(plain)) return _redactor.apply(line);

    final source = logcat == null ? '' : '${logcat.tag}\u0000${logcat.pid}';
    final before = _before.putIfAbsent(source, _Context.new);
    final continues = wraps && before.add(plain, _redactor);
    final covered = '${line.substring(0, line.length - text.length)}${shown[0]} ${Redactor.mask}';
    final open = _open[source];
    if (open != null) {
      if (open.covers(plain)) {
        if (open.endsWith(plain)) _open.remove(source);
        return covered;
      }
      _open.remove(source);
    }

    if (continues && !_closing.hasMatch(plain)) return covered;

    final masked = _redactor.apply(line);
    final opened = _opens(plain, changed: masked != line, wraps: wraps);
    if (opened != null) _open[source] = opened;
    return masked;
  }

  _OpenSecret? _opens(String plain, {required bool changed, required bool wraps}) {
    final content = plain.substring(1);
    final key = _keyAtEnd.firstMatch(content);
    if (key != null && _redactor.isSensitiveKey(key[1]!)) {
      if (!wraps) return key[2] == '{' || key[2] == '[' ? _OpenNested(_indent(plain)) : null;
      if (key[2] == '"') return const _OpenString();
      return plain.startsWith('╟') && key[2]!.isEmpty ? const _OpenBlock() : _OpenNested(_indent(plain));
    }
    if (!changed || !wraps) return null;
    if (_quotes(plain).isOdd) return const _OpenString();
    // A table value, or a bare token: the lines under it can be its rest.
    final bare = !plain.contains('"') && !_keyed.hasMatch(content);
    return plain.startsWith('╟') || bare ? const _OpenBlock() : null;
  }
}

/// The last lines of a box as one text, to find secrets cut by a line break.
final class _Context {
  static const _keptLines = 2;

  /// Past this length a secret is not followed to its end any more: the rest
  /// of that part of the box is masked.
  static const _maxLength = 16 * 1024;

  var _lines = <String>[];

  /// Adds [plain] and returns whether it continues a secret from the lines
  /// before it. While it does, all of those lines are kept, so a long value is
  /// followed to its end.
  bool add(String plain, Redactor redactor) {
    final content = plain.substring(plain.startsWith('║ ') ? 2 : 1);
    if (!plain.startsWith('║')) {
      _lines = [if (plain.startsWith('╟')) content];
      return false;
    }
    final before = _lines.join();
    if (before.length > _maxLength) return true;
    // Inside a JSON field the box indents the lines it wraps, so the indent
    // can be what cuts a key in two.
    final trimmed = content.trimLeft();
    final continues = [
      content,
      trimmed,
    ].any((c) => redactor.apply('$before$c') != '${redactor.apply(before)}${redactor.apply(c)}');
    if (!continues && _lines.length >= _keptLines) _lines = _lines.sublist(_lines.length - _keptLines + 1);
    _lines.add(continues ? trimmed : content);
    return continues;
  }
}

/// A secret whose end has not been seen yet.
sealed class _OpenSecret {
  const _OpenSecret();

  /// Whether [plain], the next line of the box, still belongs to the secret.
  bool covers(String plain);

  /// Whether the secret ends on [plain], a line it covers.
  bool endsWith(String plain) => false;
}

/// A quoted value: up to the line with its closing quote.
final class _OpenString extends _OpenSecret {
  const _OpenString();

  @override
  bool covers(String plain) => plain.startsWith('║');

  @override
  bool endsWith(String plain) => _quotes(plain).isOdd;
}

/// A value printed under its key: every `║` line that follows.
final class _OpenBlock extends _OpenSecret {
  const _OpenBlock();

  @override
  bool covers(String plain) => plain.startsWith('║');
}

/// A map or list: every line indented deeper than its key.
final class _OpenNested extends _OpenSecret {
  const _OpenNested(this.indent);

  final int indent;

  @override
  bool covers(String plain) => plain.startsWith('║') && (plain.substring(1).trim().isEmpty || _indent(plain) > indent);
}

int _quotes(String text) => '"'.allMatches(text).length;

int _indent(String plain) => plain.length - 1 - plain.substring(1).trimLeft().length;
