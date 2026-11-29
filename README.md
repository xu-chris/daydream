# Daydream

A native macOS menu bar app that puts you on a live voice and video call with your coding assistant. You talk (German or English), hold sketches up to the desk camera, and say "here" / "hier" to point; the assistant answers by voice and builds while you talk. During a call Daydream lives around the MacBook notch.

## How a call works

Two parts make up the assistant on the line:

- **The voice** is a small, fast Claude session that Daydream runs itself (through the `claude` CLI and your existing login). It answers within about a second, sentence by sentence.
- **The agent** is whatever coding assistant is connected over MCP (Claude Code, Codex, …). It follows the call live and does the actual work.

The call stays open until you hang up. The agent loops:

1. `listen` – blocks until you have said or shown something new, and returns it with images of what you pointed at and the current camera view.
2. It acts on that.
3. `tell` – says what it did, found, or needs to know, through the voice.
4. `listen` again.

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

Requirements: macOS 26 or later, Xcode 27, and Claude Code installed for the voice.

## Distribution

Daydream starts the `claude` command-line tool and `/usr/bin/say`, which the App Sandbox does not allow, so it cannot go on the Mac App Store as it is. It is set up for distribution from a website instead: hardened runtime is on, so an archive can be signed with a Developer ID certificate and notarized (Xcode's Organizer, or Xcode Cloud with the shared `Daydream` scheme).

## Privacy

Speech is transcribed on the Mac. Transcripts of finished calls are saved to `~/Library/Application Support/Daydream/Calls/`. What you say and show is sent to the voice session and to the connected agent, and nowhere else.

## Releases

Releases make themselves from the commits.

1. Commits follow [Conventional Commits](https://www.conventionalcommits.org) (`feat: …`, `fix: …`).
2. When CI has passed on `main`, the **Release** workflow works out the next version from the commits since the last release (`Scripts/release-plan.py`: `feat` → minor, `fix`/`perf` → patch, breaking → major), tags it and publishes a GitHub release with notes written from those commits. Pushes without a `feat`, `fix` or `perf` publish nothing.
3. **Xcode Cloud** builds the tag. `ci_scripts/ci_pre_xcodebuild.sh` gives the build the tag's version; `ci_scripts/ci_post_xcodebuild.sh` packs the archived app as a disk image and attaches it to the release.

Xcode Cloud needs three things set up once, in its workflow:

- a start condition for **tag changes** matching `v*`;
- an **Archive** action for macOS, distributed with **Developer ID** (signed and notarized for download);
- a secret environment variable **`GITHUB_TOKEN`**: a fine-grained personal access token for this repository with *Contents: read and write*.

`Scripts/dmg.sh` builds the same disk image locally. Run once from your own terminal, it asks Finder to lay the window out and saves that layout as `Config/dmg-layout.DS_Store`; commit the file, and CI's images get the same window.
