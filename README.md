# SaySo

SaySo is a Flutter messaging client for direct and group conversations. It supports encrypted messages, photo and video sharing, voice notes, notification replies and local backup files.

## Local setup

Use Flutter with Dart 3.12.2 or newer. For Android, install the Android SDK and JDK 17.

1. Run `flutter pub get` from the project root.
2. On a fresh checkout, copy [the analytics template](config/project_token.dart.example) to `lib/services/analytics/project_token.dart`. Keep the token empty to disable analytics. Only a public PostHog project token belongs in that file.
3. For Android builds, put your Firebase Android configuration in `android/app/google-services.json`. The package name is `com.kiazzen.sayso`. Use a Firebase project configured for the backend you connect to.
4. Run `flutter run` on an Android device. The default API URL points to the hosted SaySo service. To use your own backend, run `flutter run --dart-define=SAYSO_API_URL=https://your-host.example/api`. The WebSocket URL follows the same setting.

Release signing uses `android/key.properties` or `~/.android/sayso-upload/key.properties`. Keep signing files, Firebase configuration and personal API keys out of version control.

## Checks

Run `dart analyze` and `flutter test` after steps 1 and 2. The tests use local fixtures and do not require a demo account. The native backup tests use the resolved sodium_libs package on Windows. On macOS and Linux, make libsodium available to the system library loader.

## Project layout

See [Architecture](ARCHITECTURE.md) for the app structure and recovery flow. The Android notification plugin lives in [packages/sayso_notifications](packages/sayso_notifications). Shared test fixtures live in [test/support](test/support).
