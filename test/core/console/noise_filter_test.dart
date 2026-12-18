import 'package:flutter_test/flutter_test.dart';
import 'package:tidy_log/src/core/console/logcat_line.dart';
import 'package:tidy_log/src/core/console/noise_filter.dart';
import 'package:tidy_log/src/core.dart';

bool shows(NoiseFilter f, String line) => f.shows(LogcatLine.tryParse(line)!);

void main() {
  test('quiet preset hides chatter tags, wildcard tags and avc lines, but keeps errors from other tags', () {
    final quiet = NoiseFilter(TidyConfig());
    expect(shows(quiet, 'D/WindowOnBackDispatcher(1): setTopOnBackInvokedCallback'), isFalse);
    expect(shows(quiet, 'I/cr_PolicyProvider(1): #notifySettingsAvailable() 0'), isFalse);
    expect(shows(quiet, 'D/VRI[MainActivity](1): visibilityChanged'), isFalse);
    expect(shows(quiet, 'W/com.example.wallet(1): type=1400 audit(0.0:110): avc:  granted  { execute }'), isFalse);
    expect(shows(quiet, 'E/FlutterSecureStorage(1): decryption failed'), isTrue);
    expect(shows(quiet, 'D/FlutterJNI(1): Sending viewport metrics to the engine.'), isTrue);
  });

  test('quiet preset hides start-up chatter but keeps performance and engine lines', () {
    final quiet = NoiseFilter(TidyConfig());
    // Captured from sample_app on an API 37 emulator.
    for (final line in [
      'I/FlutterActivityAndFragmentDelegate(1): If you are attempting to set --enable-dart-profiling via Intent extras',
      'D/FlutterJNI(1): Beginning load of flutter...',
      'D/FlutterJNI(1): flutter (null) was loaded normally!',
      'D/FlutterRenderer(1): Width is zero. 0,0',
      'D/ProfileInstaller(1): Installing profile for dev.tidylog.tidy_log_sample',
      'D/DesktopExperienceFlags(1): Toggle override initialized to: false',
      'I/tidy_log_sample(1): Background concurrent mark compact GC freed 2065KB AllocSpace bytes, 49% free',
    ]) {
      expect(shows(quiet, line), isFalse, reason: line);
    }
    expect(
      shows(
        quiet,
        'I/Choreographer(1): Skipped 84 frames!  The application may be doing too much work on its main thread.',
      ),
      isTrue,
    );
    expect(
      shows(
        quiet,
        'I/flutter(1): [IMPORTANT:flutter/shell/platform/android/android_context_gl_impeller.cc(104)] Using the Impeller rendering backend (OpenGLES).',
      ),
      isTrue,
    );
  });

  test('quiet preset never hides an error, and hides warnings only by message', () {
    final quiet = NoiseFilter(TidyConfig());
    expect(shows(quiet, 'E/Surface(1): queueBuffer failed'), isTrue);
    expect(shows(quiet, 'W/HWUI(1): Failed to create image decoder'), isTrue);
    expect(shows(quiet, 'D/HWUI(1): frame stats'), isFalse);
    expect(shows(quiet, 'E/audit(1): avc:  denied  { read }'), isTrue);
    expect(shows(quiet, 'W/System(1): A resource failed to call ZipFile.close.'), isFalse);
  });

  test('hide_tags and hide_messages hide errors too: the user asked for it', () {
    final custom = NoiseFilter(TidyConfig(hideTags: const ['Noisy'], hideMessages: const ['^boring']));
    expect(shows(custom, 'E/Noisy(1): failed'), isFalse);
    expect(shows(custom, 'E/Other(1): boring failure'), isFalse);
  });

  group('native crashes', () {
    const report = [
      'F/libc    (1): Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x0',
      'F/DEBUG   (9): signal 11 (SIGSEGV), code 1 (SEGV_MAPERR)',
      'I/DEBUG   (9): backtrace:',
    ];

    test('are shown by default, whatever else is hidden', () {
      for (final config in [
        TidyConfig(),
        TidyConfig(minNativeLevel: Level.fatal),
        TidyConfig(hideTags: const ['libc', 'DEBUG'], hideMessages: const ['signal', 'backtrace']),
      ]) {
        expect(report.map((l) => shows(NoiseFilter(config), l)), [true, true, true]);
      }
    });

    test('native_crashes: false hides them in every preset, and only them', () {
      for (final preset in Preset.values) {
        final off = NoiseFilter(TidyConfig(preset: preset, nativeCrashes: false, showTags: const ['libc']));
        expect(report.map((l) => shows(off, l)), [false, false, false]);
        expect(shows(off, 'E/AndroidRuntime(1): FATAL EXCEPTION: main'), isTrue);
        expect(shows(off, 'W/libc(1): Unable to set property'), isTrue);
      }
    });
  });

  test('all preset shows the same chatter', () {
    final all = NoiseFilter(TidyConfig(preset: Preset.all));
    expect(shows(all, 'D/WindowOnBackDispatcher(1): setTopOnBackInvokedCallback'), isTrue);
    expect(shows(all, 'W/x(1): avc:  denied  { read }'), isTrue);
  });

  test('show_tags overrides the preset and hide_tags adds to it', () {
    final custom = NoiseFilter(TidyConfig(showTags: const ['ImeTracker'], hideTags: const ['FlutterJNI']));
    expect(shows(custom, 'I/ImeTracker(1): onShown'), isTrue);
    expect(shows(custom, 'D/FlutterJNI(1): Sending viewport metrics to the engine.'), isFalse);
  });

  test('min_native_level drops lower native levels but never Dart lines', () {
    final warnings = NoiseFilter(TidyConfig(minNativeLevel: Level.warning));
    expect(shows(warnings, 'I/FlutterGeolocator(1): Creating service.'), isFalse);
    expect(shows(warnings, 'W/FlutterDefender(1): failed'), isTrue);
    expect(shows(warnings, 'I/flutter (1): ar_LY'), isTrue);
  });
}
