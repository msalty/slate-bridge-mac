# slate-bridge-mac

A macOS menu-bar app that writes calendars and contacts into a Slate vault as
Markdown. **Read `docs/PLAN.md` first.** It holds the decisions and the
progress checklist.

The same engine is also being taken to a headless Linux container,
`slate-bridge-server`. **Before any work under `server/` or `docker/`, or on
the Linux build, read `docs/SERVER-PLAN.md`.** It holds that plan, its open
decisions and its checklist.

The format contract is in msalty/slate, cloned at `../slate` (`main`; the
`.backstage/` rename is on branch `claude/hopeful-heisenberg-gu4c5p` until it
merges; fixtures pinned at `347fedb`):
`docs/calendar-contacts.md`, `docs/examples/`, `src/core/eventname.ts`,
`src/core/util.ts`. The owner's brief and that doc win over this repo.

## Rules

- Never touch a vault file without `source:` + `uid:`, or one whose hash the
  manifest doesn't recognise. Never delete on a failed, partial or
  suspiciously empty read.
- Output is deterministic: no timestamps, fixed key order and quoting, and no
  write at all when the bytes are identical.
- Tell the owner **before** running anything that triggers a macOS permission
  prompt (Calendars, Contacts). Until asked otherwise, test against a scratch
  folder, never the real vault.
- Keep commits small and descriptive. **Ask before pushing or opening a PR.**

## Two helpers, one engine

| Path | What | Builds on |
| --- | --- | --- |
| `Sources/BridgeCore`, `Sources/BridgeWriter`, `Sources/slate-bridge` | The engine and CLI, shared | macOS and Linux |
| `Sources/BridgeSources`, `Sources/SlateBridge`, `Support/` | EventKit sources and the menu-bar app | macOS only |
| `server/` | Python connectors, supervisor, web UI | Linux (container) |
| `docker/` | Dockerfile, `compose.yaml` | Linux (container) |

- Server code uses only the engine's library products and the CLI, never
  `BridgeSources` or the app.
- The records JSON and the CLI's flags are the contract between Python and
  Swift. Change them on purpose, bump the JSON's `version`, and update both
  sides in the same change.
- An engine change must keep the tests green on both macOS and Linux.
- Separate CI workflows, tags (`mac-v…`, `server-v…`) and changelogs.
- Server testing uses dedicated test accounts and scratch vaults only, never
  the owner's accounts or vault.

## Commands

- `swift build`, `swift test`
- `scripts/build-app.sh` builds and signs `build/Slate Bridge.app` (needs the
  owner's Apple Development identity).
- `swift run slate-bridge sync --vault DIR --records FILE` or `--live`, and
  `slate-bridge dump contacts|calendars --summary`. Live reads need Terminal
  or the app to have been granted access, not this session's shell.
- `node scripts/name-vectors.mjs ../slate > Tests/Fixtures/name-vectors.json`
  regenerates the filename vectors from Slate's TypeScript.
