# Voz

Local macOS dictation in Swift. The app records, transcribes, cleans, inserts and saves history. Optional features ship as TypeScript extensions run by Bun.

## Repo layout

Capitalized folders follow SwiftPM and app bundle conventions. Lowercase folders hold tooling and samples.

- `Sources/Voz`: the app. See the code map below.
- `Tests/VozTests`: unit tests. `Tests/Fixtures` holds cases for `voz --eval`.
- `Resources`: files `scripts/make-app.sh` copies into `voz.app`: Info.plist, icons, sounds, fonts and the extension host in `Resources/Extensions`.
- `skills`: the voz-extension skill for coding agents. `scripts/make-app.sh` copies it into `Resources/Extensions` in the app.
- `scripts`: build, test, signing and release scripts used locally and by `.github/workflows`.
- `examples`: published sample extensions, linked from the extension API reference.
- `install.sh`, `appcast.xml`: installer and update feed. See release hazards.

## Code map

One SwiftPM executable target, `Sources/Voz`, grouped by feature. `Tests/VozTests` imports it with `@testable import Voz`.

- `App`: entry point, app delegate, settings, login item, updates, permissions, headless CLI.
- `Dictation`: one dictation from hotkey to inserted text. `DictationPipeline` orders the steps.
- `Audio`, `Transcription`, `Cleanup`, `Text`: capture, speech to text, on-device model cleanup, deterministic text rules.
- `Extensions`: Bun host process, JSON protocol, npm packages, `~/.voz`. `Resources/Extensions` holds the TypeScript side.
- `Control`: the `voz` CLI and `voz mcp`. One command table in `ControlCommands` serves both through a Unix socket in the running app. Extension tools and actions join as `<extension>/<id>`, typed as words: `voz jira issues`. See CLI and MCP below.
- `History`, `Vocabulary`, `Analytics`, `Hotkey`, `Indicator`, `Menu`, `Design`: what the names say. `Design/Components.swift` holds the shared controls and panel views.
- `Support`: small concurrency and `Duration` helpers shared across features.

## Constraints

- Builds must work with the Command Line Tools on Apple Silicon and macOS 26. Xcode-only tools are not available locally.
- Extension failures must not block dictation. Text-changing hooks have deadlines. Observation hooks do not delay delivery.
- Extension API only grows: since `apiVersion` 4, never remove or change a member. When you add one, bump `apiVersion` in `host.ts` and `voz.d.ts` (`voz new` copies it into the template), and add a row to the Versions table in `skills/voz-extension/references/api.md`. Older surfaces live in `versionChanges` in `host.ts`, each with a test that loads a package declaring that version. An API with "no users" can still have published ones: search npm for the `voz-package` keyword first. Packages written for a newer API still load, so extensions check for new members (`if (ctx.ask)`) instead of raising `apiVersion`. Document new members that way.
- Without installed extensions, Bun stays absent. Extensions run unsandboxed in a separate process. Read the voz-extension skill in `skills/voz-extension` before you change their interface. It is the only extension guide: the app bundle, `voz guide`, `~/.voz`, `voz new` folders and `npx skills add Joelheile/voz` all get it from there.
- Keep transcript text and vocabulary out of telemetry. Anonymous facts are always on, take a new random ID each time and carry only rounded counts and coarse fields. Anything tied to a stable ID requires opt-in. App and website names leave the Mac only through the `UsageKeys` allowlist. Facts hold `TelemetryName`, not free strings. `voz telemetry` lists every event from `TelemetryFact.samples` and `AnalyticsEvent.samples`, so add new events there. Only `CrashReports` uses the PostHog SDK. Read the README privacy section before you change privacy behavior.
- Keep the menu bar panel and notch in the Voz design system below. Add optional behavior through extension primitives.
- Test files cannot import `Testing` and `Foundation` together under the Command Line Tools. Put Foundation helpers in `Tests/VozTests/TestSupport.swift`.

## CLI and MCP

Voz is a dictation app that people and agents drive the same way. Everything you can do in the menu is a `voz` command, and `voz mcp` offers the same commands to AI apps. Extensions add commands through `voz.registerTool`, so the CLI grows with them instead of through a second interface. An agent should be able to dictate, search history, set up an extension or debug one without help from you.

- Keep one command table. A command is a `ControlCommand` in `ControlCommands` (served by the app) or `LocalCommands` (run in the terminal), or a tool an extension registers. Help, flags, JSON, search and MCP all come from it. Don't add a second parser or a special case in `main.swift`.
- Names are paths you also type as words: `vocabulary/add` is `voz vocabulary add`. Extension commands are `<extension>/<id>`, and the `voz-` prefix is optional.
- Each command declares typed input and returns a `ControlOutput`: a JSON value for `--json` and agents, and text for people. Agents get JSON without the flag.
- Exit codes: 0 ok, 1 failed, 2 usage, 3 Voz not running, 4 no speech. Each error says what to run next.
- Repeating a command is safe. When nothing changes, report `changed: false` and exit 0.
- Mark commands that only read as `readOnly`, so agents can call them without asking.
- Only `voz start` and `voz mcp` open the app. Other app commands fail fast with exit 3.
- Put commands that work without the app in `LocalCommands`. Mark commands that stream, wait for Ctrl-C or install code `terminalOnly`, so MCP doesn't offer them.
- Never remove or rename a command or flag. Scripts and agents depend on them, so add new ones instead. Bump `ControlProtocol.version` only when the request or reply shape changes.
- Extension tools have 60 seconds. Commands follow the privacy rules: no transcript text in logs unless the user turns it on.
- Test commands through `ControlCenter.handle` in `ControlTests` and `ControlCommandsTests`.

## Design

- Every element earns its place. Signal only states that need attention, such as recording. Keep nav icons visible.
- Floating surfaces (the panel, ask card, note, permission tile, update notice and toast) use system glass through `.glassSurface` and `Theme.Radius.panel`, so they adapt to light and dark. It puts a `Theme.surface` scrim over the glass, because bare glass takes its brightness from the window behind it and `Theme` ink colors don't. The notch stays black in both modes. Buttons use `.pill`, so they are rounded rectangles everywhere. Keep capsules for chips and progress bars.
- Group settings in `PanelGroup` cards with dividers. Give top-level settings rows an `IconTile`. Show one status banner above the home search, only for states that need attention.
- Use Lucide icons through `Icon`, not SF Symbols. Use stroke 1.25 in the popover, 1.75 inside an `IconTile` and 2 to 2.25 in the indicator.
- Take colors, radii and motion from `Theme`. Reuse `PanelGroup`, `PanelRow`, `IconTile`, `IconButton`, `groupCard` and the `.pill` and `.pressable` styles before you add a component.
- Motion gives feedback or shows a state change, never decoration. Keep it under 300ms and use ease-out or a spring with bounce 0.3 or less. Don't move anything on hover; change only color or background. Under Reduce Motion, keep opacity changes and drop movement.
- Check UI changes with `.build/debug/Voz --render-design <new dir>` in light and dark.

## Verify

Run the cheapest layer that can catch your change, then the ones above it that your diff touches. Scripts print one line per check, so read the output only when something fails. Don't use screenshots or computer use to check something a script can check.

| Layer        | Command                                                             | Run it when you change                                                            | Catches                                                             | Time                         |
| ------------ | ------------------------------------------------------------------- | --------------------------------------------------------------------------------- | ------------------------------------------------------------------- | ---------------------------- |
| 0. Unit      | `scripts/test.sh` (`scripts/test.sh release` before a pull request) | Anything                                                                          | Logic                                                               | Under a minute after a build |
| 1. Audio     | `scripts/test-audio.sh`                                             | `Transcription`, `Cleanup`, `Text`, `DictationPipeline`, speech models            | Wrong words, slow release to text                                   | About 40 s                   |
| 2. Real app  | `scripts/test-real-app.sh`                                          | `Audio`, `Dictation`, `Control`, `History`, launch code                           | Microphone path, CLI socket, history, no-speech exit code           | About 1 min                  |
| 3. UI        | `scripts/test-design.sh`, then read the listed images               | `Menu`, `Indicator`, `Design`, any visible copy                                   | Layout and copy                                                     | About 1 min                  |
| 4. Clean Mac | By hand or in a VM, before a stable release                         | `Updater`, `Launch`, `Permissions`, `TextOutput`, `Hotkey`, signing, `install.sh` | Paste, hotkey, first run, DMG install, updating from an old version | Manual                       |

- Write a failing test first for a bug. Tests must fail when the logic changes.
- `scripts/make-app.sh --test` builds `build/voz-test.app`, with the bundle ID `com.joelheile.voz.test`. It keeps its own data in `~/Library/Application Support/voz-test` and `~/.voz-test`, sends no telemetry and opens no panel at launch, so it runs beside your installed Voz. Never ship it.
- Layer 2 records from BlackHole 2ch, a silent virtual microphone, and `say -a` speaks into it. You hear nothing and nothing types into your apps, because insertion is off. It needs one microphone grant and shows the notch pill while it runs. It can't test real paste or the hotkey, which need Accessibility and the front app. That's layer 4.
- Layer 3 compares bytes against a baseline. Run `scripts/test-design.sh --update` on `main` before you change UI. It skips animated screens and can still list images that didn't change, so treat its output as what to look at, not as pass or fail. Check light and dark.
- Use `agent-desktop` (ref actions only, never `--headed`) for flows a render can't show, and only on windows it can list. It sees no windows for `NotePanel` surfaces such as the ask card and update notice.
- `build/voz-test.app/Contents/MacOS/voz --demo-update-notice` shows the real update notice and prints the button you pressed.
- Say which layers you ran and which you didn't. A passing layer 2 doesn't prove paste, updates or permissions.

Also: `scripts/make-app.sh [--debug] [version] [build]` builds and verifies the signed app, `scripts/run.sh` builds a debug app and launches it, and `scripts/install-local.sh [--debug] [version] [build]` builds the signed app and replaces /Applications/voz.app.

## Release hazards

- Do not change the signing identity, Sparkle key, bundle identifier or appcast URL. Changes break permissions or updates.
- Merging to `main` publishes nothing. Run `gh workflow run release.yml --ref main` to publish a beta. Tags `vX.Y.Z` publish a stable release. Both run `.github/workflows/release.yml`. Build numbers must keep increasing. To pull a bad update, remove it from `appcast.xml`, then publish a fix.
- Changes reach `main` only through a pull request that passes CI. Agents open the pull request. Only the maintainer merges it.
- Release notes and `CHANGELOG.md` list only `Changelog:` commit trailers. Add one per change users notice, such as `Changelog: See the time left while a speech model downloads`. Leave it off refactors, tests, dependency bumps and fixes to unreleased features.
- Write each trailer as one line under 15 words: what the user can now do, or the symptom that went away. Use "you", plain words and the place to find it. No PR numbers, file names, hype, emojis or exclamation marks. One warm or specific detail beats a joke.
- CI adds new trailers to the top of the "In beta" section of `CHANGELOG.md` and renames that section to the version at a stable tag. The menu and README show the file. If your change makes an "In beta" entry wrong or redundant, edit or remove that entry in the same pull request. Your edits stick.
- `install.sh` and `appcast.xml` stay at the repo root. The landing page and shipped apps link to them.
- Keep `disable-library-validation` until every release is notarized with a Developer ID.

Local research and plans go in the gitignored `docs/`. Public docs are `README.md` and the voz-extension skill. `EXTENSIONS.md` stays as a pointer, because shipped apps link to it.
