import '../renderer.dart' show stripAnsi;
import 'logcat_line.dart';
import 'redactor.dart';

final _boxLine = RegExp(r'^[╔║╟╚]');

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
final class RawLogMasker {
  RawLogMasker(List<String> redactKeys) : _redactor = Redactor(redactKeys);

  final Redactor _redactor;

  /// The secret still open in each source's box.
  final _open = <String, _OpenSecret>{};

  String apply(String line) {
    final logcat = LogcatLine.tryParse(line);
    final text = logcat?.message ?? line;
    final plain = stripAnsi(text);
    // Lines that are not part of a box can turn up in the middle of one, so
    // they leave the open secret as it is.
    if (!_boxLine.hasMatch(plain)) return _redactor.apply(line);

    final source = logcat == null ? '' : '${logcat.tag}\u0000${logcat.pid}';
    final open = _open[source];
    if (open != null) {
      if (open.covers(plain)) {
        if (open.endsWith(plain)) _open.remove(source);
        return '${line.substring(0, line.length - text.length)}${plain[0]} ${Redactor.mask}';
      }
      _open.remove(source);
    }

    final masked = _redactor.apply(line);
    final opened = _opens(plain, changed: masked != line);
    if (opened != null) _open[source] = opened;
    return masked;
  }

  _OpenSecret? _opens(String plain, {required bool changed}) {
    final content = plain.substring(1);
    final key = _keyAtEnd.firstMatch(content);
    if (key != null && _redactor.isSensitiveKey(key[1]!)) {
      if (key[2] == '"') return const _OpenString();
      return plain.startsWith('╟') && key[2]!.isEmpty ? const _OpenBlock() : _OpenNested(_indent(plain));
    }
    if (!changed) return null;
    if (_quotes(plain).isOdd) return const _OpenString();
    // A table value, or a bare token: the lines under it can be its rest.
    final bare = !plain.contains('"') && !_keyed.hasMatch(content);
    return plain.startsWith('╟') || bare ? const _OpenBlock() : null;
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
