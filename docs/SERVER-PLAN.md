# slate-bridge-server: plan and decisions

The working plan for running Slate Bridge headless in a Linux container, with
everything the Mac app does. Read this before any work under `server/`,
`docker/` or on the Linux build of the engine. Tick the checklists as steps
land.

**Precedence:** the owner's brief and `docs/calendar-contacts.md` in
msalty/slate win over this plan, as they do over `docs/PLAN.md`. Where they
disagree, the doc wins, and the owner is told.

**Status:** drafted, not started. The decisions below are recommendations until
the owner marks them decided. Phase 0 settles them.

## Goal

A container, `slate-bridge-server`, that writes the same Markdown into a Slate
vault as the Mac app, **byte for byte**, from the same calendar and contacts
accounts, with every safety rule intact. Parity is proven the way the Mac app
is tested: identical records produce an identical vault.

**What cannot carry over.** The Mac app reads through EventKit and the Contacts
framework, so it handles no credentials and speaks no protocol. Linux has
neither, so the server talks to each provider itself:

- CalDAV/CardDAV for iCloud, Fastmail and other DAV servers
- the Google Calendar and People APIs for Google
- Microsoft Graph for Exchange and Microsoft 365

That means it stores app passwords and OAuth tokens. It also needs a recurrence
engine for CalDAV, which EventKit has been providing. The spec already allows
this: §9 says another OS "gets its own helper writing the same format".

## Repository layout

One repository builds both helpers around one engine. It is to be renamed
`slate-bridge` when the server work starts; GitHub redirects the old name.

```
Package.swift        BridgeCore, BridgeWriter, slate-bridge CLI (macOS + Linux)
Sources/             the engine, the EventKit sources and the menu-bar app (macOS only)
server/              Python connectors, supervisor and web UI
docker/              Dockerfile, compose.yaml
Tests/Fixtures/      golden vault, name vectors, reference vaults
docs/PLAN.md         the Mac app's plan (done)
docs/SERVER-PLAN.md  this plan
```

Rules that keep the two builds apart, and keep a later split cheap:

1. Server code depends only on the engine's library products (`BridgeCore`,
   `BridgeWriter`) and the `slate-bridge` CLI. It never imports
   `BridgeSources`, the app, or anything Mac-only.
2. The Python–Swift boundary is the records JSON plus the CLI's flags, treated
   as a versioned contract. The JSON gets a `version` field (Phase 1).
3. Separate folders, CI workflows, release tags (`mac-v…`, `server-v…`) and
   changelogs.
4. The Dockerfile builds the engine by product name, never by reaching into
   source paths.

## Architecture

Two containers share one vault volume:

- **`slate-bridge-server`** (this repo) reads the providers and writes the
  vault. It holds the credentials and accepts no connections from outside: its
  admin UI listens on localhost.
- **`slate`** (msalty/slate, `docker/`) is Caddy serving Slate's built files
  at `/` and the vault over WebDAV at `/dav/`, from one HTTPS origin, so
  Slate's WebDAV adapter needs no CORS setup.

Users who want no server facing the internet run only the bridge and sync
`/vault` with Syncthing, Dropbox or Nextcloud.

Inside the bridge:

```
providers ──HTTPS──> connectors (Python) ──records JSON──> slate-bridge sync (Swift) ──> /vault
                         ▲                                        │
              supervisor + web UI (Python)                 /state: config, manifest,
              scheduler, change polling, Sync Now          encrypted tokens, logs
```

Each sync:

1. The supervisor takes a lock: one sync at a time.
2. The connectors read every selected account and write a records file to
   `/state/tmp`. An account whose read was not complete is marked `failed`.
3. The supervisor runs `slate-bridge sync --records <file> --state /state --vault /vault`.
4. The engine's result (counts, problems, and every file created, updated,
   moved or deleted) is appended to the activity history the web UI shows.

The engine is the only code that writes vault files.

A minimal deployment:

```yaml
services:
  slate:
    image: ghcr.io/<owner>/slate:1
    restart: unless-stopped
    ports: ["80:80", "443:443"]
    environment:
      PUID: "1000"
      PGID: "1000"
      SLATE_DOMAIN: notes.example.com
      WEBDAV_USER: slate
      WEBDAV_PASSWORD_FILE: /run/secrets/webdav_password
    volumes:
      - ./vault:/vault
      - caddy-data:/data
    secrets: [webdav_password]

  slate-bridge:
    image: ghcr.io/<owner>/slate-bridge-server:1
    restart: unless-stopped
    ports: ["127.0.0.1:8787:8787"]
    environment:
      PUID: "1000"
      PGID: "1000"
      TZ: Etc/UTC          # seeds the home zone once; then fixed in settings
      SLATE_BRIDGE_KEY_FILE: /run/secrets/bridge_key
    volumes:
      - ./vault:/vault
      - ./state:/state
    secrets: [bridge_key]

volumes:
  caddy-data:

secrets:
  webdav_password:
    file: ./webdav_password.txt
  bridge_key:
    file: ./bridge_key.txt
```

Both services run as the same `PUID`/`PGID`, so files written over WebDAV and
by the bridge have one owner.

## Parity inventory

*Reuse* means the existing Swift code and tests carry over unchanged. The
number is the phase that delivers it.

### Files written into the vault

| Capability | Mac app | Server | Phase |
| --- | --- | --- | --- |
| Meeting files | `.backstage/calendar/<Account>/<yyyy>/<mm>/<title> (<tag>).md`, one per occurrence | Reuse `BridgeCore` | 1 |
| Contact files | `Contacts/Address Book/<Account>/<name>.md` | Reuse | 1 |
| Fixed meeting filename | Title plus tag; a clash lengthens the tag, then adds a counter | Reuse | 1 |
| Time rules | Inclusive all-day `end:`; `tz:` on zoned events; none on floating | Reuse; sources hand over the same timing | 1, 3 |
| Readable body | When, Where, Join/Link, Calendar, Attendees, Description; city named outside the home zone | Reuse | 1 |
| Short descriptions | Boilerplate cut, join link to `url:`, ~500 characters | Reuse | 1 |
| Attendee links | Email match to contacts, skip yourself, none above the cap | Reuse; sources mark which attendee is you | 1, 3 |
| Contact names | Clash by company, then email, then " 2"; rename adds `aliases:` | Reuse | 1 |
| Contact labels | `CNLabel*` constants to slugs | New maps for vCard `TYPE=`, Google People and Graph, same slugs | 3, 4 |

### Safety rules

| Capability | Mac app | Server | Phase |
| --- | --- | --- | --- |
| Ownership | In the manifest, same `source:`, bytes match | Reuse `BridgeWriter`; manifest in `/state` | 1 |
| Following files | By `uid:`, except into `.backstage/trash/` | Reuse | 1 |
| Safe deletion | Only after a complete read; none on failed, partial or suspiciously empty | Reuse; each connector defines "complete" strictly | 1, 3, 4 |
| Confirm deletions | Menu action | Web UI button; `--confirm` | 5 |
| Idempotence | No timestamps, byte-compared atomic writes, mtime untouched | Reuse; verify on bind mounts | 1 |
| Deselect deletes | Deselected calendar's files go next sync | Reuse | 5 |
| Duplicates | Duplicate `uid:` reported; Exchange contact groups skipped | Reuse; Graph connector reports the same way | 4 |
| Vault identity | Hash of the vault's path; bookmark follows a move | New: id from config, since the mount is always `/vault` | 1 |

### Reading accounts

| Capability | Mac app | Server | Phase |
| --- | --- | --- | --- |
| iCloud, Fastmail, other DAV | EventKit, Contacts | CalDAV/CardDAV connector, app password | 3 |
| Google | EventKit, Contacts | Calendar + People API, OAuth device flow | 4 |
| Exchange, Microsoft 365 | EventKit, Contacts | Microsoft Graph, OAuth device flow | 4 |
| Recurrence | EventKit expands, moved and cancelled included | New for CalDAV; Google (`singleEvents`) and Graph (`calendarView`) expand on the server | 3, 4 |
| Occurrence `uid:` | `<external id>/<original start>` | Same scheme from iCal `UID` + `RECURRENCE-ID`; checked against the Mac's ids | 3, 4 |
| Window | 1 month back, 3 ahead | Config and UI setting | 2, 5 |
| Selection | Per account; birthday, subscribed and contact groups off by default | Same defaults; picker in the web UI | 5 |
| Folders and slugs | Slug fixed at first sight; folder renamable; accounts paired by name | Same; set in config | 2, 5 |

### When it syncs

| Capability | Mac app | Server | Phase |
| --- | --- | --- | --- |
| At launch | App start | Container start | 2 |
| Every 15 minutes | Timer | Scheduler, configurable | 2 |
| On change | EventKit and Contacts notifications | Change check every 2 minutes (CalDAV ctag/sync-token, Google `syncToken`, Graph delta), then a full sync | 5 |
| On wake | Wake notification | Not needed; a missed run is caught up at start | 2 |
| Sync Now | Menu item | Web UI, `POST /api/sync`, `docker exec … slate-bridge sync` | 2, 5 |

### App, CLI and distribution

| Capability | Mac app | Server | Phase |
| --- | --- | --- | --- |
| Status line | Last sync, counts, recent changes, problems | Web UI dashboard; `/healthz` | 5 |
| Activity | Each sync, its trigger, every file changed | Web UI activity page, vault-relative paths | 5 |
| Sync log | `~/Library/Logs/slate-bridge-mac/last-sync.log` | `/state/logs/last-sync.log` and stdout | 2 |
| Settings | Vault, window, home zone, attendee cap, open at login | `/vault` mount; config and env; `restart: unless-stopped` | 2, 5 |
| Access | macOS permission prompts | App passwords and OAuth in the web UI, stored encrypted | 4, 5 |
| CLI `sync` | `--records`, `--live`, `--explain`, `--confirm`, `--state`, `--selection`, `--window-start`, `--attendee-cap`, `--home-zone` | Same flags; `--live` reads the configured connectors | 2 |
| CLI `dump` | `calendars`/`contacts`, `--summary`, one calendar or container | Same, per connector | 3 |
| Release | `--release` zip with no personal data | Multi-arch image (amd64, arm64) on GHCR, no personal data | 6 |

## Decisions

Recommendations until the owner decides; record the outcome here.

1. **Connector language.** *Recommended:* Python, writing the records JSON,
   with the Swift engine the only writer of files. Python has mature `caldav`,
   `icalendar`, `recurring_ical_events`, `msal` and `google-auth`; Swift on
   Linux has no mature recurrence or OAuth library. — *Open.*
2. **OAuth clients.** *Recommended:* each user registers their own Google Cloud
   and Entra app with read-only scopes. A shared client would need Google's
   verification for calendar and contacts scopes. — *Open.*
3. **How Slate reaches the vault.** *Recommended:* the `slate` container
   (Slate + WebDAV on one origin), built from msalty/slate; Syncthing, Dropbox
   or Nextcloud as the no-server alternative. — *Open.*
4. **Spec update.** `docs/calendar-contacts.md` §6.1 names only the Mac
   helper. A drafted note naming the container is on msalty/slate branch
   `docs/hosting-plan`, for the owner to approve. — *Open.*
5. **Mac and server on one vault.** The spec allows one helper per vault (§9).
   *Recommended:* `adopt` is one-way, and the server warns when it finds files
   with its `source:` that are not in its manifest. — *Open.*

## Order of work

Each phase ends on a byte-for-byte check against the Mac app's output.

### Phase 0: decisions and ground truth (week 1)

- [ ] Owner settles the decisions above.
- [ ] Test accounts: iCloud, Fastmail, a Google Workspace account, a
      Microsoft 365 developer tenant. Test data only, never the owner's.
- [ ] Seed each with the scenarios from step 5 of `docs/PLAN.md`'s order of
      work: a series with one
      moved and one cancelled occurrence, one- and two-day all-day events, a
      floating and a zoned event, a meeting above the attendee cap, one with a
      join link in its description, and a contact with every field and a
      custom label.
- [ ] On the Mac, `slate-bridge dump` and `sync --live` against them into
      scratch vaults. Commit the records and vaults as **reference fixtures**.
- **Exit:** a reference vault and records file per provider.

### Phase 1: the engine on Linux (week 2)

- [ ] swift-crypto where CryptoKit is missing (`Naming.swift`).
- [ ] `BridgeSources` and the app build only on macOS.
- [ ] Manifest folder from `--state` or `SLATE_BRIDGE_STATE`; vault id from
      config, not a hash of the path.
- [ ] `version` field in the records JSON.
- [ ] tzdata in the image; fix any byte differences from Linux Foundation
      (`String(format:)`, `NSRegularExpression`, calendar maths).
- [ ] CI on macOS and Linux.
- **Exit:** every `BridgeCore` and `BridgeWriter` test passes on Linux, and the
  golden vault is byte-identical.

### Phase 2: container skeleton (week 3)

- [ ] Multi-stage Dockerfile: `slate-bridge` built with
      `--static-swift-stdlib`; slim Debian runtime with Python.
- [ ] `/vault` and `/state` volumes, `PUID`/`PGID`, `/state/config.toml` with
      environment overrides.
- [ ] Supervisor: scheduler (start, every 15 minutes, catch-up), one-sync
      lock, activity history as JSON lines, logs on stdout and in
      `last-sync.log`.
- [ ] With msalty/slate's `docker/`: a bridge rewrite changes the file's WebDAV
      ETag, and Slate picks it up on its next sync.
- **Exit:** `docker compose up` syncs `records.json` into an empty vault and
  reproduces the example vault, a second run writes nothing, and Slate in a
  browser opens that vault through `/dav/`.

### Phase 3: CalDAV and CardDAV (weeks 4–7)

- [ ] Discovery: well-known URLs, principal, calendar and address-book home
      sets, iCloud's and Fastmail's quirks.
- [ ] Events: window query; iCalendar parsing; `RRULE`/`RDATE`/`EXDATE`
      expansion, `RECURRENCE-ID` overrides, `STATUS:CANCELLED`; `VTIMEZONE`
      and Windows zone names to IANA; the user's own attendee from the
      account's addresses.
- [ ] Contacts: vCard 3 and 4, `X-ABLabel` custom labels, partial birthdays
      (`--MMDD`, `X-APPLE-OMIT-YEAR`), social and IM.
- [ ] Completeness: complete only when every selected collection answered in
      full; any error, timeout or truncation fails that account. Records JSON
      gains per-kind failure (today `failed` covers the whole account).
- [ ] `dump` for DAV accounts.
- **Exit:** iCloud and Fastmail test vaults match their Mac reference vaults
  byte for byte. **Release 0.1.**

### Phase 4: Google and Microsoft 365 (weeks 8–11)

- [ ] OAuth device-code sign-in; tokens encrypted in `/state`, refreshed; a
      revoked token is a failed read, never an empty one.
- [ ] Google: `events.list` with `singleEvents=true` to the last page;
      occurrence `uid:` from `iCalUID` + `originalStartTime`; self from
      `attendee.self`; People API contacts, a literal `null` label as none.
- [ ] Graph: `calendarView` to the last page; occurrence id from
      `seriesMasterId` + `originalStart`; Windows zones to IANA; contacts and
      folders, group folders de-duplicated (`docs/PLAN.md` decision 17).
- **Exit:** Google and Microsoft 365 test vaults match their Mac reference
  vaults byte for byte.

### Phase 5: web UI and change triggers (weeks 12–13)

- [ ] Dashboard: status line, recent changes, problems, Sync Now, Confirm
      deletions.
- [ ] Activity page: each sync, its trigger, every file changed.
- [ ] Settings: window, home zone, attendee cap; accounts (add, sign in,
      test); selection with the Mac app's defaults; folder renames.
- [ ] Change detection every 2 minutes, then a debounced full sync.
- [ ] Admin password on the UI; `/healthz`.
- **Exit:** every Phase 5 row of the inventory works from the UI without
  editing files.

### Phase 6: migration, hardening, release (weeks 14–15)

- [ ] `slate-bridge adopt`: import the Mac manifest, re-key it to the server's
      vault id, keep the `source:` slugs; a dry run lists every file it would
      rewrite.
- [ ] Soak from week 13: the Mac app and the server sync the same test
      accounts into separate scratch vaults, diffed nightly.
- [ ] Image: multi-arch, non-root, read-only root filesystem, SBOM, no
      personal data or build paths.
- [ ] Docs: README, `compose.yaml`, NAS notes (Synology, Unraid), the
      no-server alternative.
- **Exit:** 14 clean nightly diffs in a row; tag `server-v1.0`.

## Testing

| Layer | What | How | Runs |
| --- | --- | --- | --- |
| Engine | Names, frontmatter, bodies, ownership and deletion | Existing golden-file and `SyncTests` suites on Linux | Every commit |
| Filenames | Port of Slate's `safeSegment` and `importedNoteName` | `name-vectors.json` | Every commit |
| Connectors | Provider data to records | Recorded HTTP responses as fixtures; no network in CI | Every commit |
| Recurrence | Expansion, moved and cancelled occurrences, zones, DST | Compared with the Mac's records for the same series | Every commit |
| Read safety | No deletion on 401, 5xx, timeout, truncated multistatus, missing page, revoked token | Fault-injecting HTTP stub; vault unchanged after each | Every commit |
| End to end | Full container against live test accounts | `diff -r` against the reference vault; a second run writes nothing | Nightly |
| Soak | Drift over time | Mac and server side by side, diffed nightly | Weeks 13–15 |

Same rules as the Mac project: scratch vaults and test accounts only, and no
personal data in fixtures, images, logs, docs or commits.

## Risks

| Risk | Impact | Mitigation |
| --- | --- | --- |
| A partial read taken as complete | Files deleted by mistake | Strict per-collection completeness; the suspiciously-empty rule; fault-injection tests |
| Occurrence ids differ from EventKit's (likely Exchange) | Adopting a Mac vault rewrites every meeting once | Compare in Phase 0; map where possible; `adopt --dry-run` |
| Recurrence edge cases (DST, zoned `EXDATE`, all-day overrides, `THISANDFUTURE`) | Meetings missing, doubled or mistimed | Mature library; server-side expansion where offered; compare with the Mac |
| Credentials in `/state` | A leak exposes calendars and contacts | Read-only scopes, app passwords, key from a Docker secret, non-root |
| Google refresh tokens expire after 7 days in "Testing" mode | Google sync stops weekly | Document publishing the user's own app, or an internal Workspace app |
| A Microsoft 365 tenant blocks user consent | No Exchange access without an admin | Document admin consent for `Calendars.Read` and `Contacts.Read` |
| NAS and network mounts (SMB, NFS) | Atomic rename or mtime differ, causing rewrites | Check at start; refuse unsafe mounts with a clear error |
| The bridge and WebDAV write the same folder | Slate misses a rewrite, or an edit is lost | Bridge ownership rule and atomic writes; Slate's `If-Match`; Phase 2 ETag test |
| The `slate` container faces the internet | An attack on the web server | No credentials there; WebDAV password from a secret; bridge UI on localhost |
| Provider quirks found late | Phases 3–4 slip | Real test accounts from Phase 0; a week of buffer in Phase 4 |

## Progress

- [ ] 0 Decisions and ground truth
- [ ] 1 Engine on Linux
- [ ] 2 Container skeleton
- [ ] 3 CalDAV and CardDAV (release 0.1)
- [ ] 4 Google and Microsoft 365
- [ ] 5 Web UI and change triggers
- [ ] 6 Migration, hardening, release (1.0)
