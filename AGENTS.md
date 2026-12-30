# ScamShield Mobile Development Guidelines

ScamShield Mobile is a Flutter app for Android and iOS. Its Dart package name is `scamshield_mobile`.

## Project Structure

- `lib/app/` configures the app, its theme, and app-level navigation.
- `lib/core/` contains the theme and components shared across the app.
- `lib/ui/<feature>/` contains feature-specific screens, widgets, and state. Place widgets used by multiple features in `lib/ui/shared/`.
- `lib/data/` contains models, repositories, and services. When integrating a backend, make API calls in services and access data through repositories.
- Use `setState` for local UI state, such as the selected tab. Use Provider with a ViewModel when several widgets share state or a feature coordinates asynchronous data.

## Clean Code

- Keep each component focused on its feature. Put sign-in and session management in authentication code. Report services receive the token they need to call report endpoints.
- Add code for an active use case. When removing or replacing a flow, check its call sites and remove any temporary methods, state, and imports that are no longer used.
- Use names that describe intent. Prefer straightforward control flow and reuse existing logic when it fits. Extract a helper when it clarifies a distinct responsibility or removes meaningful duplication.
- Before handing off a change, review the diff for misplaced responsibilities, unused code, and unrelated edits.

## Flutter UI

- **Cross-Platform UI Sync (Mobile <-> Web):** Whenever you modify a shared user-facing feature, metric label, verdict state, validation rule, or action in `c:\scamshield-mobile`, you MUST check the corresponding feature in `c:\scamshield-app\UI` (see skill `scamshield-cross-platform-ui-sync`). Keep semantics, labels, safety context, and validation synchronized across both platforms while preserving mobile-optimized layout ergonomics (collapsed accordions, compact bottom docks, narrow-screen chips). Verify both platforms before finishing and report parity status.

- Keep screens focused on layout and navigation. Extract parts with distinct responsibilities, such as forms, warning lists, and menus, into separate widgets. Reuse existing widgets where appropriate.
- Keep input validation and business logic outside widgets so they can be tested independently. Release controllers created by a widget in its `dispose` method.
- Use `AppTheme` for shared colors and styles. When adapting the web UI, check the web source (`scam-check-theme.ts`) and preserve ScamShield VN's primary **Shield Emerald** (`#059669`, `#10B981`, `#34D399`) brand palette paired with slate/navy neutrals and light/dark surfaces.
- Write labels and messages in Vietnamese with diacritics. When changing a form, check its layout on narrow screens and with the keyboard open.
- Display user-friendly error messages in clear Vietnamese with diacritics. Never expose raw technical details (such as JSON parsing errors, HTTP status codes, exception names, stack traces, or backend field/part names) to users; map technical or unknown failures to concise, actionable messages.
- Show risk assessments only when the analysis service provides a result. Input validation confirms only that the data is in a valid format.

## Verification

- Use `snake_case` for Dart filenames, `UpperCamelCase` for types, and `lowerCamelCase` for variables and functions. Keep changes within the scope of the request.
- For Dart changes, run `dart format` on modified files and run `flutter analyze`. Run the relevant tests in `test/` when behavior changes.
- For UI changes, check the result on an emulator or device if available. Report any checks you could not run or results you could not verify.
- When building and deploying a release build to a connected Android device for testing, do NOT use `flutter run --release` (it stays attached interactively and leaves a hanging background task). Instead, check `adb devices` for `<device_id>` and run a self-terminating sequence: `flutter build apk --release`, then `adb -s <device_id> install -r build/app/outputs/flutter-apk/app-release.apk` (or `flutter install -d <device_id>`), and launch the app with `adb -s <device_id> shell monkey -p com.scamshield.scamshield_mobile -c android.intent.category.LAUNCHER 1`. Always pass `-d <device_id>` to Flutter device commands so Flutter does not target or pre-cache unrelated Web/Windows SDKs.
