# ScamShield Mobile

Flutter app for Android and iOS. The Dart package name is `scamshield_mobile`.

## Running the App

Use a Flutter SDK that includes Dart 3.12 or later. Start an Android emulator or connect a device, then run the following commands from the project root.

```powershell
flutter pub get
flutter run
```

To run the iOS app, use macOS with Xcode installed. Run `flutter analyze` for static analysis and `flutter test` for tests.

Set `API_BASE_URL` in the project-root `.env` file, for example `API_BASE_URL=https://your-backend.example/api`. Leave it empty to use the platform's local debug address. Profile and release builds require a URL. A nonempty `--dart-define=API_BASE_URL=...` overrides the file. Stop and rerun the app after changing `.env`. Keep secrets out of the file because Flutter bundles it with the app.

## Project Structure

| Directory | Purpose |
| --- | --- |
| `lib/app/` | Root widget and app configuration |
| `lib/core/theme/` | Shared theme |
| `lib/data/models/` | App data types |
| `lib/data/services/` | API calls and local data access |
| `lib/data/repositories/` | Data access for ViewModels |
| `lib/ui/home/` | Home screen |
| `lib/ui/shared/` | Widgets shared across features |

Each feature has its own directory under `lib/ui/`. When a screen needs a ViewModel to manage its state, place the `*_viewmodel.dart` file next to the screen and use Provider to expose the ViewModel to its widgets.

### Google sign-in

- Use the Google **Web application** OAuth client ID accepted by the backend's
  `google.client.id`. Set `GOOGLE_CLIENT_ID=<web-client-id>` in the root `.env`.
  A nonempty `--dart-define=GOOGLE_CLIENT_ID=...` overrides it.
- On Android, register OAuth clients for `com.scamshield.scamshield_mobile` and
  the SHA-1 signing fingerprints used for debug and distribution builds.
- On iOS, create an OAuth client for `com.scamshield.scamshieldMobile`. Set
  `GIDClientID` in `ios/Runner/Info.plist` and add the reversed iOS client ID
  to `CFBundleURLTypes` / `CFBundleURLSchemes`. Use the same Web client ID
  as the server client ID build setting above.
- The Google email must already be registered with ScamShield. OAuth client
  secrets belong on the server and must not be bundled with the app.

```powershell
flutter run --dart-define=GOOGLE_CLIENT_ID=YOUR_WEB_CLIENT_ID.apps.googleusercontent.com
```
