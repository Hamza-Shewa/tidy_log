import 'dart:io';

/// Whether this runs under `flutter test`, which sets this variable.
final inFlutterTest = Platform.environment.containsKey('FLUTTER_TEST');
