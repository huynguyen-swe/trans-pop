# Plan: important updates

Status is tracked in [README.md](README.md).

## Goal

- Updates stay quiet, as today: a known update adds one item to the menu bar menu and nothing else (`DESIGN.md` → "10. Updates").
- Some releases are **important**, for example a new Google Translate extension key after Google rejects the old one (`BundledKeys`). For these, the menu bar icon gets a small **up arrow** until the user opens the menu once. Opening the menu shows the usual "Update to TransPop ‹version›…" item, and the icon goes back to normal. The arrow shows **once per version**.
- When Google rejects the bundled key, TransPop checks for updates right away instead of waiting for the weekly check, so the release that fixes the key is found when it is needed.
- Planned for 1.0.

## Marking a release important

GitHub releases have no field for this, so the mark goes in the release notes as a hidden line. GitHub doesn't render HTML comments, and the app already receives the notes as `body` in the `/releases/latest` answer it reads today. No extra request is needed.

```
<!-- transpop-important-below: 1.1 -->
```

- Meaning: **a running version below 1.1 should treat this update as important.** The line says who needs the update, not "this release is important".
- Why a version and not a flag: the app only reads the latest release. Say 1.1 is important (a new key) and 1.2, a normal release, comes out soon after. Someone still on 1.0 who hasn't checked in between only ever sees 1.2. If the mark were a flag on 1.1, they would never learn they are missing the key. With the version, 1.2's notes carry the same line (`below: 1.1`), so 1.0 still sees the arrow and 1.1 doesn't.
- **Carry the line forward**: every later release copies the highest `important-below` so far, until no supported version below it is likely still running. Copying it costs nothing: a version at or above it never shows the arrow.
- Read only from `body`. A missing line, a malformed line or a value that isn't a version means "not important", never an error: the check result is the same as today. If there are several lines, the highest version wins.
- Anyone who can edit the release notes can make the arrow appear. The arrow can't do anything by itself: installing still needs Update Now and the signature check (`UpdateVerifier`).

## When the arrow shows

The arrow shows while all of these hold:

1. An update is known and not skipped (the conditions for today's menu item, `UpdateController.menuUpdate`).
2. Its `importantBelow` is higher than the running version.
3. It was found by an **automatic** check: the weekly one or the one after a rejected key. A manual check runs in Settings, where the update is already on screen, so it counts as seen.
4. "Check for updates automatically" is on. Turning it off hides the arrow; the menu item stays as today.
5. The arrow hasn't been shown for this version yet.

**Seen = the menu opened** (`menuWillOpen`), whether or not the user clicks the update item. The version is then stored as seen in `UserDefaults` (`updates.importantSeen`), so a relaunch doesn't bring the arrow back. A newer important version shows the arrow again, once.

**Menu item:** same place as today, above "Settings…". Seen live, the plain "Update to TransPop ‹version›…" looked like one more action, so for every update (not only important ones) it became "TransPop ‹version› is available" with an "Update in Settings" chip on the right (AppKit's `NSMenuItemBadge`; decided 2026-12-11). No "important" wording anywhere in the app (decided 2026-12-11).

## The icon

- `MenuBarIcon.make(updateBadge:)` draws the badge into the same template image, so macOS still tints it for light, dark and highlighted menu bars, and it is sharp at every scale.
- **Decided (2026-12-11, with the user, from snapshots and the live menu bar):** a solid 7 pt circle with an up arrow cut out of it, on the popup's top-right corner in the space right of the A, in a round notch cut out of the popup with a 0.75 pt gap around the circle. The icon is 20 pt wide while the badge shows (status item length variable), square as before otherwise.
- Tried and dropped: an arrow beside the A or beside the popup (too easy to miss, "A↑" reads as "bigger text"); a separate circle beside the mark (the user wanted it on the logo); the notch on the popup's lower-right corner (it reached 文).
- Accessibility: while the badge shows, the image's `accessibilityDescription` and the button's tooltip are "TransPop, update available".

## Check right after a rejected key

Today a rejected key (HTTP 401/403, or 400 naming the key) makes the Google engine use gtx alone for a week or until TransPop restarts (`GoogleEndpointState`, in memory only). Then it tries `translate-pa` again.

New: the first rejection also asks `UpdateController` for a check (`GoogleEngine` reports it through a callback, so the Google module stays self-contained and doesn't know about updates). The check runs only when:

- "Check for updates automatically" is on;
- no update is already known (if one is, it is already in the menu; its importance was read when it was found);
- no check or install is running;
- no check has run **for this reason** in the last 7 days. The date is stored in `UserDefaults` (`updates.lastKeyRejectedCheck`). This is needed because the gtx week is in memory only: after every relaunch the first translation tries `translate-pa` again, gets rejected again and would otherwise check again. With the stored date, a rejected key causes at most one check a week, the same pace as the gtx week and the weekly check (decided 2026-12-11).

It counts as an automatic check: it updates `updates.lastCheck`, so the weekly schedule starts over from it, and a failure says nothing. The rejection doesn't make an update important by itself: only the line in the notes does.

If no release with a new key is out yet, the check finds nothing and the next try comes with the weekly check or the next rejection at least 7 days later.

## Privacy

No new data is sent. The extra check is the same single request to `api.github.com`. It runs at most once a week, only after a rejected key and only while automatic checks are on. `DESIGN.md` → "10. Updates" → "Privacy" gets that sentence.

## Code

- `Release`: new `importantBelow: AppVersion?`. Optional, so a `Release` stored by 0.9 in `UserDefaults` (`updates.known`) still decodes.
- `ReleaseParser`: reads `body` and finds the line.
- `UpdateController`:
  - `showsImportantBadge`;
  - `markImportantSeen()`, called from `menuWillOpen`;
  - `checkAfterRejectedKey()`;
  - each check records whether it was automatic;
  - new keys `updates.importantSeen` and `updates.lastKeyRejectedCheck`.
- `StatusMenuController`: swaps the button image and tooltip when `showsImportantBadge` changes (observation, no polling), and calls `markImportantSeen()` in `menuWillOpen`.
- `MenuBarIcon.make(updateBadge:)`.
- `GoogleEngine`: an `onKeyRejected` callback, called once per rejection (when the state goes from accepted to rejected). `AppDelegate` connects it to `UpdateController`.

## Tests and checks

Unit tests:

- **Parser:**
  - line present or missing;
  - malformed lines;
  - a value that isn't a version;
  - several lines (highest wins);
  - the line carried into a later release;
  - a `body` that is missing or null.
- **Importance:**
  - running version below, equal to and above `importantBelow`;
  - the update skipped;
  - already seen;
  - automatic checks off;
  - found by a manual check;
  - a newer important version after an older one was seen.
- **Seen state:** set on menu open and kept across a new `UpdateController` on the same defaults.
- **Check after a rejected key:**
  - runs once;
  - a second rejection within 7 days doesn't check, also after a "relaunch" (new controller, same defaults);
  - doesn't run when automatic checks are off, when an update is known, or while busy;
  - updates `lastCheck`.
- **Stored data:** a `Release` stored without `importantBelow` decodes.
- **Google engine:** a rejected key calls `onKeyRejected` once; gtx answers during the gtx week without calling it again.
- **Icon:** `MenuBarIcon.make(updateBadge:)` is a template image of the expected size, in both variants.

Self-tests:

- `--selftest-menubar-icon [--update-badge] --snapshot <png>`.
- `--selftest-update-check` also prints `importantBelow`.

Live check: `--selftest-important-badge` pretends an important update is known (throwaway settings), to see the badge in the real menu bar, light and dark, and see it go away when the menu opens.

## Release process

`DESIGN.md` → "10. Updates" gets an "Important updates" part:

- what the line means;
- when to add it (a release users must not miss, such as a new bundled key);
- that later releases carry it forward.

The release notes file the maintainer writes before `gh release create` is where the line goes.

## Milestones

- **M1: important updates.** Done 2026-12-11.
  - The marker in the notes, the importance rules and the seen state.
  - The icon with the arrow (placement chosen with the user from snapshots, checked live in light and dark).
  - Tests.
- **M2: check after a rejected key.** Done 2026-12-11.
  - The callback from `GoogleEngine`, the check with its 7-day limit, tests.
  - `DESIGN.md` (sections "10. Updates" and "Google `translate-pa` endpoint") updated; this plan marked done once shipped.
- Shipped in 1.0 (2026-12-11).

## Open questions

None left.

- ~~Should the menu item say the update is important?~~ **No** (decided 2026-12-11, the user's call): the word "important" shows nowhere in the app, neither in the menu item nor in Settings. The badge is the only difference; the release notes say what changed.
- ~~Where the arrow goes~~: decided in M1 (see "The icon").

## Left out

- Notifications, alerts or a window for important updates: the badge is the only signal, so nothing interrupts work.
- Installing important updates without Update Now.
- Reading the key at runtime so a rejected key fixes itself without a release: decided against in plan 7 (still recorded there as "Future work").
