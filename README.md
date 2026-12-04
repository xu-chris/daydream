# Daydream

> [!WARNING]
> Daydream is an experiment. Expect rough edges, things that change or break between versions, and calls that don't always go as planned.

A native macOS menu bar app that puts you on a live voice and video call with your AI assistant. You talk (German or English), hold a sketch up to the desk camera, and say "here" / "hier" to point; the assistant answers by voice and does the work while you talk. During a call Daydream lives around the MacBook notch.

It is not only for programming. Go through a sketch, ask for an honest second opinion, have a hand-drawn diagram turned into a digital one, think a decision through — with whatever assistant you already use: Daydream connects to any that speaks MCP.

## How a call works

You call a chat of the assistant you already use, connected over MCP (Claude, Claude Code, Codex, Cursor, …), and that chat is who answers. Daydream has no model of its own on the line: it turns what you say into text on the Mac, and speaks what the chat writes back word for word, with the Mac's own voices.

The call stays open until you hang up. The chat loops:

1. `listen` – blocks until you have said or shown something new, and returns it with images of what you pointed at and the current camera view.
2. It acts on that.
3. `tell` – says what it did, found, or needs to know. The text is spoken exactly as written, at the next pause.
4. `listen` again.

While the chat works, the island shows it (a short sound when your turn has been handed over, then what it is doing), but only `tell` says anything. Replies take as long as the chat takes, usually a few seconds.

If the agent rebuilds and restarts Daydream during a call, the call reconnects by itself within a few seconds.

## MCP tools

The server listens on `http://127.0.0.1:4747/mcp` (loopback only).

| Tool | Purpose |
| --- | --- |
| `call_user` | Ring the user. Returns once they pick up, decline, or don't answer. |
| `listen` | Wait for what the user says or shows next; also waits for a call to start. |
| `tell` | Say something to the user on the open call. |
| `last_call` | Transcript of the most recent finished call. |
| `call_status` | Whether a call is running, and camera / screen sharing state. |

Register it with Claude Code:

```bash
claude mcp add --transport http daydream http://127.0.0.1:4747/mcp
```

## Building

Open `Daydream.xcodeproj` in Xcode and run the `Daydream` scheme, or from a terminal:

```bash
Scripts/bundle.sh --run
```

That builds the Release configuration and puts the signed app at `build/Daydream.app`.

Tests for the UI-free logic:

```bash
cd Packages/DaydreamCore && swift test
```

Requirements: macOS 26 or later and Xcode 27.

## Distribution

Daydream runs `/usr/bin/say` and, for connecting Claude Code in one click, the `claude` command-line tool, which the App Sandbox does not allow, so it cannot go on the Mac App Store as it is. It is set up for distribution from a website instead: hardened runtime is on, so an archive can be signed with a Developer ID certificate and notarized (Xcode's Organizer, or Xcode Cloud with the shared `Daydream` scheme).

## Privacy

Speech is transcribed on the Mac. The optional speech models in Settings → General (Nemotron, Whisper) are downloaded from Hugging Face only when you click Download, and run on the Mac as well. Transcripts of finished calls are saved to `~/Library/Application Support/Daydream/Calls/`. What you say and show is sent only to the chat you called.

## Releases

Releases are started by hand; what goes into them comes from the commits.

1. Commits follow [Conventional Commits](https://www.conventionalcommits.org) (`feat: …`, `fix: …`).
2. Nothing is released by pushing. To release what is on `main`, run the **Release** workflow by hand ("Run workflow" on GitHub, or `gh workflow run Release`). [Release Please](https://github.com/googleapis/release-please) then opens a pull request named "release X.Y.Z" — or brings the open one up to date — with the next version (`feat` → minor, `fix`/`perf` → patch, breaking → major) and the notes for it in `CHANGELOG.md`. The notes can be edited there.
3. Merging that pull request is the release. Once Xcode Cloud has passed on the merged commit, the workflow builds the app on a macOS runner (`Scripts/release-build.sh`) and packs it as a disk image. Only when that has succeeded does it tag the commit and publish the GitHub release, with the image attached: a build that fails leaves no tag and no release behind.

Release Please needs one repository setting: Settings → Actions → General → "Allow GitHub Actions to create and approve pull requests".

Without further setup the attached image is named `…-unsigned.dmg`: it is signed only for the machine that built it, and macOS warns before opening it. For an image that opens on any Mac, add these repository secrets (Settings → Secrets and variables → Actions):

| Secret | What it is |
|---|---|
| `DEVELOPER_ID_P12` | Your *Developer ID Application* certificate with its private key, exported from Keychain Access as `.p12`, base64-encoded (`base64 -i certificate.p12 \| pbcopy`) |
| `DEVELOPER_ID_P12_PASSWORD` | The password you gave the `.p12` when exporting it |
| `NOTARY_KEY` | An App Store Connect API key (`.p8`, role Developer), base64-encoded |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER` | The issuer ID shown above the keys in App Store Connect |

With the first two the app is signed for download; with all five the image is also notarized and stapled.

### Updates

Released copies of Daydream look for new versions themselves ([Sparkle](https://sparkle-project.org)) and say so in the island. That needs a key pair of its own, made once:

1. Run Sparkle's `generate_keys` (after a build it is at `.build/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`). It keeps the private key in your Keychain and prints the public one.
2. Add the public key as the repository **variable** `SPARKLE_PUBLIC_KEY`.
3. Export the private key (`generate_keys -x private-key.txt`), add its contents as the **secret** `SPARKLE_PRIVATE_KEY`, and delete the file.

From then on every release carries `appcast.xml`, the signed list of versions, and its app reads `https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml`. That address only answers while the repository is public — or the file is published somewhere else and the address in `Scripts/release-build.sh` changed to match. Builds without the key, and builds made on your own Mac, never update themselves.

`Scripts/dmg.sh` builds the same disk image locally. Run once from your own terminal, it asks Finder to lay the window out and saves that layout as `Config/dmg-layout.DS_Store`; commit the file, and the images built for releases get the same window.

CI is Xcode Cloud: it builds every push to main, and `ci_scripts/ci_pre_xcodebuild.sh` runs the package's tests first, so a build there is what `Scripts/check.sh` does locally. Its passing build on main is what the Release workflow waits for. The release image itself still comes from GitHub: that is where signing, notarizing and attaching are documented and reproducible. `ci_scripts/` keeps Xcode Cloud's builds on the same version numbers, and can attach its own archive to a release if its workflow is given a `GITHUB_TOKEN` and started for the release's tag (see the comments in `ci_scripts/ci_post_xcodebuild.sh`).
