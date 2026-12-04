# Daydream

Native macOS app (SwiftUI + AppKit, Swift 6, macOS 26+). Build and relaunch with `Scripts/bundle.sh --run`; the Xcode project is the only build definition.

Pure logic (turn-taking, the echo gate, the spoken form of a chat's words, transcript and live feed, pointing words) lives in `Packages/DaydreamCore` and is tested with Swift Testing. Run `swift test` in that folder before relaunching after a change there; new logic that needs no UI, audio or camera belongs in that package, with tests.

The app's sources are grouped by what they do under `Sources/Daydream`: `App` (entry point, menu bar item, settings store), `Call` (the call itself), `Audio`, `Camera`, `Assistants` (the MCP server, the stdio go-between, one-click setup), `Island` (the interface around the notch) and `Windows` (settings and the welcome guide). The project picks up files from these folders by itself. `Scripts/check.sh` runs what CI runs: the package's tests and an unsigned build. CI is Xcode Cloud, which builds every push to main (`ci_scripts/` runs the tests there).

Apple's recogniser is the default. The two optional ones, downloaded in settings, run through `Packages/SpeechModels`: Nemotron via transcribe.cpp (its release framework, pinned by checksum) hears live in Apple's place, and Whisper via whisper.cpp reads each finished turn again. The Whisper framework is checked in; `Scripts/build-whisper.sh` rebuilds it. The model files themselves are pinned in `SpeechModel` (DaydreamCore) by revision, size and SHA-256.

What the interface says is translated through `Sources/Daydream/Localizable.xcstrings` (English keys, German translations; the permission prompts in `InfoPlist.xcstrings`). Give new interface text a German translation there; island and settings components take `LocalizedStringKey`, and a name or message that must not be looked up goes in as `.verbatim(text)`. What goes to the chat, the MCP tools and the log stays English.

`CallManager` only wires hardware (microphone, speaker, camera) to that logic. The chat the user called is who answers: there is no model of Daydream's own on the line. Per-call state lives in its `Conversation` value, which is replaced wholesale when a call connects or ends; don't add loose per-call variables next to it. Waiting for a change goes through `Signal` (`changed.wait`), never a polling loop; whatever changes waited-for state calls `changed.notify()`.

## Commits and releases

Commit subjects follow Conventional Commits: `type(scope): what changed`, in lower case and the imperative — `feat: ask whom to call in the island`, `fix(server): answer when the app restarts`. The types are `feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `build`, `ci`, `chore`; add `!` after the type (or a `BREAKING CHANGE:` footer) for a change that breaks what people rely on. One commit per coherent change, so that each line in the release notes says one thing.

This is what releases are made from, by hand and in two steps. Running the Release workflow (`gh workflow run Release`) has Release Please open or update a pull request "release X.Y.Z": a `feat` since the last release makes a minor one, a `fix` or `perf` a patch, a breaking change a major, and the commit subjects become that version's section in `CHANGELOG.md`. Merging that pull request releases it: once Xcode Cloud has passed on the merged commit, the workflow builds the app on a GitHub Mac (`Scripts/release-build.sh`) and, only once that has succeeded, tags `vX.Y.Z` and publishes a GitHub release with the disk image attached. A failed build leaves no tag and no release. `CHANGELOG.md`, `version.txt` and `.release-please-manifest.json` are written by Release Please; never edit them or bump a version by hand, and the version in the project file is a placeholder.

## Design rules

Two skills in `.claude/skills/` are standing rules for every change to Daydream's interface. Read them before touching UI or motion.

- **`apple-design`** – how the interface should feel. It is written for the web; apply it in SwiftUI terms:
  - Springs by default: `.spring(response: 0.3–0.4, dampingFraction: 1.0)`. Use `dampingFraction: ~0.8` only when a gesture carried momentum.
  - Feedback on press, not on release. Every animation must be interruptible; never block input during a transition.
  - Things leave the way they came. Controls and panels grow from what triggered them (`matchedGeometryEffect`, anchored `scale`).
  - Concentric corners: outer radius = inner radius + padding.
  - Respect Reduce Motion (cross-fade instead of movement), Reduce Transparency and Increase Contrast.
  - Sound, motion and state change fire together, and only where they earn their place.
- **The island is built from its own components** (`Sources/Daydream/Island/IslandControls.swift`, `IslandText.swift`). Every control is an `IslandButton` (through `TileButton`, `StripButton`, `PillButton`, `ChooserRow`): it alone handles the hand pointer, the hover wash and the press. Titles are `IslandTitle`, explanations `IslandNote`, the signs beside the notch `EarSymbol`. Never write `.onHover`, `.pointerStyle` or a bare `Button` in the island, and never style a title by hand: if no component fits, add one there, so that the next place gets the same behaviour.
- **`find-animation-opportunities`** – when to animate at all. Every proposed animation must pass its gate (frequency, purpose, speed, function). Restraint is the default: reject motion that is only decorative, and never animate what the user does many times a minute.

## Swift rules

The `write-swift` skill in `.claude/skills/` is the standing rule for all Swift in this project. Read it before writing or reviewing code. In short:

- Start with the simplest thing: value types, concrete types, main actor, synchronous. Move to classes, existentials, `async`, `@concurrent` or actors only for a reason you can state.
- Fix a data race by not sharing the object. `@unchecked Sendable` and `nonisolated(unsafe)` are last resorts and need a comment naming the lock or queue that makes them safe.
- Prefer structured concurrency (`async let`, task groups) over `Task { }`; avoid `Task.detached`. Resume every continuation exactly once.
- Model exclusive states as one `enum`, not several optionals or flags.
- `Logger` instead of `print`. New tests use Swift Testing (`@Test`, `#expect`).
- The installed toolchain is Swift 6.4; check `swift --version` before relying on a 6.4-only feature if that changes.

## Working on a live call

- Each rebuild restarts the app and interrupts the call for a few seconds. Batch small changes into one rebuild and say so first with `tell`.
- Never capture the screen or send Apple Events from the agent session; use what Daydream itself provides.
- `~/Library/Application Support/Daydream/daydream.log` records what the app did during calls (no speech content). Check it first when a call misbehaves.
