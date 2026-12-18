import '../level.dart';
import 'config.dart';
import 'logcat_line.dart';

/// Decides which native logcat lines are shown. Dart lines (`I/flutter`) are
/// never hidden here, and `native_crashes` alone decides about crash reports.
///
/// The `quiet` preset never hides errors. Of the warnings it hides only its
/// known harmless messages ([quietMessages]), never a whole tag. The user's
/// own `hide_tags` and `hide_messages` apply to every level.
final class NoiseFilter {
  NoiseFilter(TidyConfig config)
    : _minLevel = config.minNativeLevel,
      _nativeCrashes = config.nativeCrashes,
      _show = [for (final glob in config.showTags) _glob(glob)],
      _hide = [for (final glob in config.hideTags) _glob(glob)],
      _hideMessages = [for (final p in config.hideMessages) RegExp(p)],
      _quietTags = [if (config.preset == Preset.quiet) ...quietTags.map(_glob)],
      _quietMessages = [if (config.preset == Preset.quiet) ...quietMessages.map(RegExp.new)];

  final Level _minLevel;
  final bool _nativeCrashes;
  final List<RegExp> _show;
  final List<RegExp> _hide;
  final List<RegExp> _hideMessages;
  final List<RegExp> _quietTags;
  final List<RegExp> _quietMessages;

  bool shows(LogcatLine line) {
    if (line.isDart) return true;
    if (line.isNativeCrash) return _nativeCrashes;
    bool tagIn(List<RegExp> patterns) => patterns.any((p) => p.hasMatch(line.tag));
    bool messageIn(List<RegExp> patterns) => patterns.any((p) => p.hasMatch(line.message));
    if (tagIn(_show)) return true;
    if (line.level.index < _minLevel.index) return false;
    if (tagIn(_hide) || messageIn(_hideMessages)) return false;
    if (line.level.index < Level.warning.index && tagIn(_quietTags)) return false;
    return line.level.index >= Level.error.index || !messageIn(_quietMessages);
  }

  static RegExp _glob(String glob) => RegExp('^${glob.split('*').map(RegExp.escape).join('.*')}\$');
}
