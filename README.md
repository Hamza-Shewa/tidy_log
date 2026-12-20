# tidy_log

Readable Flutter debug logs. Errors open with the line of your code that failed, Android's native noise is folded away, and each HTTP call is one coloured line with its secrets masked. Works in VS Code, Android Studio, IntelliJ and the terminal.

<p>
  <img src="doc/images/before-after.png" width="770" alt="The same debug session twice: on the left the raw flutter run output, long and full of native logcat prefixes; on the right the same session through tidy_log, short, coloured and aligned">
  <img src="doc/images/http.png" width="770" alt="HTTP calls, one line each with path, status, duration, time, host and method; one failed call is opened below its line to show the reason, the request body and the response">
  <img src="doc/images/error.png" width="770" alt="A Flutter error that opens with the file, line and method in your own code where it happened, followed by a short trail of your frames and a count of hidden ones">
</p>

## What you get

- **Your code first.** An error opens with where it happened (`at lib/app/view/home_page.dart:145:12  HomePage._onTap`), then a short trail of your own frames. Framework frames are counted, not printed.
- **Less noise.** Native logcat prefixes are gone, identical lines collapse to `×30`, near-duplicates fold into `↳ +6 similar`, and chatty Android tags are hidden below warning level. Native crashes show unless you turn them off.
- **One line per HTTP call.** Path, status, duration, time, host and method in fixed columns, with the body and response underneath. Calls that other packages print as pretty_dio_logger boxes get the same line.
- **"200, but it failed" caught.** Response rules read the real result from the body and mark the call `200 ✕`, with the reason.
- **Secrets stay out.** PINs, passwords, OTPs, tokens, cookies, `Authorization` values and anything shaped like a JWT are masked, in the console and in the saved logs.
- **A clean copy to paste.** Every run writes `.dart_tool/tidy_log/last_run.log` in plain text, and `last_run.raw.log` with every line as it came, secrets masked.
- **Your IDE keeps working.** Breakpoints, hot reload and DevTools work as before.

## Setup

```sh
flutter pub add dev:tidy_log
```

Then, once, for where you run the app from:

| You run the app from | Set up once | Then |
|---|---|---|
| VS Code | `dart run tidy_log:setup` | Run and Debug, pick a "(tidy logs)" config, F5 |
| Android Studio / IntelliJ | `dart run tidy_log:setup --sdk` | Settings → Languages & Frameworks → Flutter → SDK path = the folder it prints, then Run as usual |
| A terminal | nothing | `dart run tidy_log run -d <device>` (takes any `flutter run` flag) |

That's it for the device log. The native cleanup is for Android; on iOS the in-app logger below still works.

For location-first Flutter errors and your own Dio calls, add tidy_log as a regular dependency (`flutter pub add tidy_log`) instead:

```dart
void main() {
  TidyLog.configure(projectPackages: ['my_app']); // your packages, the app first
  TidyLog.installErrorHooks(); // before Sentry or any other crash reporter
  runApp(const MyApp());
}

final dio = Dio()..interceptors.add(TidyDioInterceptor());
```

`dart run tidy_log:setup` prints this snippet with your app's package name filled in.

## Reading an HTTP line

```
/api/Auth/Signin                                200 ✕    52 ms  10:19:25  10.0.2.2:4013  POST
    ✕ unvalid api sign
```

Path, status, duration, time, host, then the method. The status is green for 2xx, light yellow for 3xx, yellow for 4xx, magenta for 5xx and red for an error the API reports in its body (`200 ✕`, with the reason on the next line). The method is coloured by kind: GET blue, POST green, PUT yellow, PATCH cyan, DELETE red, others magenta. It always shows, even when the line is shortened to fit the terminal.

## Options you may want

Put them in `tidy_log.yaml` next to your `pubspec.yaml`. Every key is optional, and the file is read when a run starts.

| Key | Default | |
|---|---|---|
| `level_labels` | `true` | `false` drops the `DBG / INF / WRN / ERR` label and leaves the level to the colour. |
| `nav_labels` | `true` | `false` drops the `NAV` label from route changes (`/root → /login`). |
| `preset` | `quiet` | `all` also shows Android's UI chatter, restyled. |
| `hide_tags` / `show_tags` | none | Hide native tags, or always show them. |
| `min_native_level` | `debug` | The lowest native level shown. |
| `redact_keys` | `pin`, `password`, `token`, … | Keys whose values are masked. Your list replaces the defaults. |
| `http_rules` | none | Read "200, but it failed" bodies of calls that other packages log (pretty_dio_logger and `[DIO] Request:` boxes). |

When you run through tidy_log (any row of the setup table), hiding the labels is `level_labels: false` in `tidy_log.yaml`. `TidyLog.configure(levelLabels: false)` only covers your app's own lines when you run without tidy_log.

Backend that answers 200 and puts the result in `type`?

```yaml
# tidy_log.yaml: for calls other packages log
http_rules:
  - {field: type, values: {1: success}, otherwise: error, message: messages}
```

```dart
// In the app: for your own Dio clients
TidyLog.configure(httpRules: [
  ResponseRule.field('type', {1: HttpOutcome.success}, otherwise: HttpOutcome.error, message: 'messages'),
]);
```

```
/api/Auth/OpenSession                           200 ✕ 1,010 ms  15:22:58  10.0.2.2:4013  POST
    ✕ unvalid api sign
    rule  type = 2 → error
```

Setup in detail, how it works, the in-app logger, every `tidy_log.yaml` key, the full list of what is masked and the known limits: [doc/details.md](doc/details.md).

## Try it

`example/` is a small demo app: log lines, a caught error, a throwing tap handler, an uncaught async error and a refused API call. The same session is 104 lines with `flutter run` and 24 with tidy_log; both are in full on [the example page](example/README.md) (the **Example** tab on pub.dev).

```sh
cd example && dart run tidy_log run
```

In the repository, `sample_app/` is a bench of 43 failure scenarios to compare tidy_log with the default output.

## Licence

MIT.
