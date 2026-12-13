# Plan: live translation of a screen area

Status is tracked in [README.md](README.md).

## Goal

- The user draws an area on the screen, usually the subtitle strip of a video. From then on, TransPop reads every text that appears in that area and shows its translation in a box that starts **in the same place, covering the original**. Whenever a new text appears, it is translated too.
- Both the area and the translation box can be moved and resized while it runs, so the translation can also sit elsewhere (below the video, for example) with the original still visible.
- It runs until the user stops it. Made for subtitles while watching a video, and useful for games, video calls and livestreams.
- It is built from what the app already has: ScreenCaptureKit, Vision, the translation engines and the cache. Apple frameworks only.

## Decisions (2026-12-12, with the user)

1. **Engine: a setting.** Settings gets a "Live translation engine" picker. Options: "Same as Translation engine" (the engine and its fallback, as today), Google, and Apple (on this Mac). Changed 2026-12-13: Apple is the default; without its languages for From → Into it gives way to the Translation engine.
2. **Display: a setting.** "Translation only" (covers the original; the default) or "Translation and original" (translation above the original, which stays visible). The background is a **solid color**, like video subtitles.
3. **Start and stop:**
   - It starts from an item in the menu bar menu.
   - A small stop button sits just outside the area's top-right corner.
   - The menu bar menu has "Stop live translation" while it runs.
   - **While it runs, the menu bar icon looks different**, so the user knows it is on.
4. **The area stays fixed on the screen.** It doesn't follow the video window: if the window moves, the user moves the area.
5. **Source language: "Translate from", as today.** Short lines on "Detect language" can be misdetected: Google took "americano" alone for Portuguese (2026-12-11). The README should suggest choosing the video's language.

Added on 2026-12-13, with the user:

6. **The area is a visible frame that can be resized and moved.**
   - A dark rectangle outline marks the area on the screen. It has a thin light inner line, so it stays visible on black letterbox bars too.
   - Dragging a corner resizes the area.
   - Dragging an edge moves the area.
   - Hovering shows what a drag would do (see "Pointer and focus" below: the pointer itself can't change while TransPop is in the background).
   - The inside of the frame lets clicks through to the video.
7. **The translation box is separate and can be moved and resized.**
   - It is anchored at its top-left corner. By default that corner is the area's top-left corner, so the translation covers the original.
   - Dragging anywhere inside the box moves it.
   - Its width starts equal to the area's width. Dragging its left or right edge changes the width.
   - Its height follows the translation's length; it grows downward from the anchor.
8. **Nothing is saved between runs.** Each start begins with the box over the area.

## How it works

1. **Choose the area.** Same overlay as ⌥⇧D (`RegionSelectionOverlay`), same Screen Recording permission flow.
2. **Capture continuously, only that area.** An `SCStream` uses `sourceRect` = the area, at the display's pixel scale, without the cursor. It runs at **3 frames a second** (`minimumFrameInterval`; chosen in M0, see "M0 results").
3. **Never read our own translation.** The stream's `SCContentFilter` excludes TransPop's application, so all its windows, including ones opened later (the translation box), are left out of the frames: TransPop always sees the original underneath.
   - TransPop is only listed for exclusion while it has a window on screen (M0). So the area frame is shown first, the session waits until the window server reports it visible (`NSWindow.waitUntilVisible()`, about 30 ms), and only then builds the filter. If TransPop still isn't listed, the stream refuses to start rather than read its own translation.
4. **Translate only when the text changes.** In a video every frame differs, so image changes can't be the signal.
   - Each sampled frame is read with Vision, giving the text and the position of each line.
   - The text is normalized (whitespace, case of OCR noise) and compared with the last text.
   - A new text must read the same on **2 frames in a row** before it is translated. This skips subtitles caught while fading in or out.
   - No text in the area: the translation box hides, so the video shows. The area's frame stays.
   - Frames that ScreenCaptureKit marks as unchanged (frame status `.idle`) aren't read at all, so a paused video costs almost nothing.
5. **Translate.** The usual pipeline with the chosen engine: `TextPreprocessor`, the sensitive text check (cheap, per line), `TranslationService`, the cache. Subtitles repeat ("Yes.", "What?"), so the cache matters here.
   - Text the check flags goes "Hide it and send" without asking (changed 2026-12-13, at first it wasn't sent at all): placeholders for the flagged parts, the live engine alone, no cache, the parts put back; the original shows if a placeholder can't be put back. With Apple it isn't hidden. The check takes ~30 µs a line, once per new text.
   - Single words don't ask for dictionary data: the box shows only the translation.
   - While Vision prepares its models after a launch (12–30 s the first time), the box says "Preparing text recognition…". A failed translation shows its error in gray in the box.
   - Only the newest text counts. A translation that arrives after the text changed again is dropped, and the request for an outdated text is cancelled.
6. **Show.** Two borderless, non-activating panels: the **area frame** and the **translation box** (see "Area and box" below).
   - Both sit above full-screen videos: same level and Space behavior as the ⌥⇧D overlay, and they join full-screen Spaces.
   - The box draws the translation as one block of wrapped text at its own width. Line positions from OCR aren't used for layout; the lines are only joined in reading order.
   - With "Translation and original", the box shows the original above the translation.
   - The text size follows the original's line height, within limits.
   - Colors: solid dark background with white text, the same in light and dark mode. No vibrancy or materials, so none of the popup's color rules apply.
7. **Latency** (M0, 3 frames a second): the translation shows about 0.8 s after the subtitle starts fading in. Most of it is waiting for frames (one interval to catch the subtitle, one more to confirm it); reading takes about 110–150 ms and Google about 75–130 ms.

## Area and box

**Area frame**
- An outline drawn just outside the captured rectangle, so it never covers the text being read. It is a TransPop window, so it is excluded from the frames like the box.
- Mouse: only the band, its corners and the stop button take clicks; the inside passes clicks through (pause, seek and the player's controls keep working). The window server passes clicks on a window's transparent pixels to the window below, so the band (6 pt, `LiveAreaGeometry.bandWidth`) is what can be grabbed; `ignoresMouseEvents` is left unset, since setting it either way would turn that off.
- Corners (18 pt along each edge): resize. Edges: move. The new rectangle goes to the stream (`updateConfiguration` with the new `sourceRect`) when the mouse is released, not during the drag, and the text tracker starts over.
- The area stays on the display it was drawn on (a move or resize stops at its edges): the stream captures one display. To read another display, start again there.
- Minimum size: 36 × 36 pt, so the corners' resize zones don't overlap. A smaller drawn area grows to it around its center.
- When the box overlaps the frame, the frame's outline, corners and stop button stay on top, so they can always be grabbed.

**Pointer and focus** (found in M1, 2026-12-13)
- macOS lets only the active app change the pointer, and TransPop stays inactive so the video's app keeps the keyboard (Space, arrows). Cursor rects and `NSCursor.set()` from TransPop do nothing then.
- So hovering draws the hint instead: over an edge the outline turns white and a small dark disc with four arrows sits centered on the outline where the pointer is; over a corner a diagonal arrow sits centered on the outline's corner; over the stop button it brightens. In the box: four arrows under the pointer, ↔ centered on its side. The grab zones are centered on the lines (8 pt), so a pointer right on a line grabs it.
- During a drag TransPop activates (`LiveDragFocus`), so the real pointer shows the move or resize, and gives activation back to the video's app when the mouse is released.
- Rejected: activating on hover, which would flip the video's app to inactive every time the pointer crosses the band, and could send a key press meant for the video to TransPop.

**Dark fill** (added 2026-12-13, Settings → Darken the area, on by default): a black window over the inside of the area, below the box, hiding the original. It clears and lets clicks through while the pointer is over the area or its band; a global mouse monitor, installed only while the pointer is near, notices when it leaves.

**Translation box**
- Anchor: top-left corner. Default: the area's top-left corner; width: the area's width.
- Drag inside: move. Drag the left or right edge: change the width. The height is always computed from the text at the current width.
- Minimum width: the longest word of the current text, plus the padding.
- Text size: the recognized lines' median height in points, kept within 13–40 pt. Solid near-black background (white 0.08), white text, centered, 6 pt corners.
- Kept on screen: if the text would go below the screen's bottom edge, the box moves up just enough; the anchor the user set is kept, so it returns when the text is shorter.
- Hidden while there is no text, so it can only be moved while a translation shows. A paused video keeps its subtitle, which is enough to move it.
- Moving the area doesn't move the box, and moving the box doesn't change what is read.
- With the box moved away from the area, "Translation only" no longer covers the original; that is expected.

## Controls

- **Start:** a menu bar menu item, "Live translate screen area…". It opens the area overlay; the drag starts live translation.
- **Stop button:** a small round × just outside the area's top-right corner (the corner itself resizes).
- **Stop:**
  - the stop button;
  - "Stop live translation" in the menu bar menu (shown in place of the start item while running);
  - quitting the app.
  - It also stops when the area's display goes away or Screen Recording is turned off; the menu bar icon goes back to normal.
- **Menu bar icon while running:** a badge like the important update badge, mirrored onto the popup's top-left corner: a solid disc in a round notch with a thin gap, three level bars cut out of it (something running). The icon is 2 pt wider on the left. Both badges can show at once (22 pt wide). Chosen in M1 from snapshots over a plain dot (an orange dot would need a non-template image) and play or ring symbols.
- One live area at a time. Starting again while one runs replaces it.

## Settings

A "Live translation" section:

| Row | Control |
|---|---|
| Live translation engine | Picker: Same as Translation engine · Google · Apple (on this Mac) (default) |
| Show | Picker: Translation only (default) · Translation and original |

Possible later (not in this plan): text size and frames per second.

## Limitations (to state in the README)

- **Videos with copy protection (DRM) capture as black.** Many paid streaming services, especially in the system browser or their own apps, show up black in screen capture. There is nothing to read, and no acceptable way around it. It works with unprotected video: video sites without DRM, files played on the Mac, games, video calls, livestreams. M0 checks which common cases capture as black.
- The area doesn't follow a moving window.
- OCR limits stay the same: the Vietnamese horn letters, and the languages Vision can't read.

## Performance and privacy

- **CPU and battery** matter for a two-hour film. What keeps it light:
  - a small area;
  - a low frame rate;
  - `.idle` frames skipped;
  - only changed text sent to translation.
  - M0 measures CPU %, energy impact and memory with a real video, and the frame rate is chosen from that.
  - Nothing runs when live translation is off.
- **Requests:** a film has about 1,000–1,500 subtitle lines, so on Google that is up to that many requests. Mitigations:
  - the cache (repeated lines);
  - the existing fallback to Apple when Google is rate-limited (with "Same as Translation engine");
  - or the Apple engine (on this Mac, no requests).
- **Privacy:** while it runs, the text in the area goes to the chosen engine, continuously. The changed menu bar icon is the visible sign. Frames stay in memory only, as with ⌥⇧D, and are released after reading. The sensitive text check runs on every line.

## Code (sketch)

New `LiveArea` folder:

- `LiveAreaSession`: owns the stream, the change detection, the current task, the frame and the box.
- `LiveAreaStream`: an `SCStream` wrapper delivering frames at the chosen rate. It updates its `sourceRect` when the area changes.
- `LiveTextTracker`: normalization and the "same text twice" rule. Pure logic, unit-tested.
- `LiveAreaFrame`: the area's outline panel: hit testing (outline, corners, inside), hover signs, move and resize, the stop button.
- `LiveTranslationBox`: the box panel: text layout, height from text, move, width resize, keeping it on screen.
- `LiveAreaGeometry`: the pure rules for both (hit zones, resize from each corner and edge, minimum sizes, clamping to the screen). Unit-tested.

Changes elsewhere:

- `TextRecognizer`: a variant that returns the lines in reading order with `RecognizeTextRequest` (`.accurate`, language correction on; chosen in M0). Its line rectangles give the text size.
- `StatusMenuController`: the start and stop items, and the icon state.
- `MenuBarIcon`: the running variant.
- `AppSettings`: the two settings.

## Tests and checks

- Unit tests:
  - `LiveTextTracker`: same text twice, OCR noise, fades, empty frames;
  - `LiveAreaGeometry`: hit zones, resizing from each corner, moving, minimum sizes, the box's height from text, keeping the box on screen;
  - box layout for one and two lines in both display modes;
  - dropping late translations;
  - the settings and their defaults;
  - the menu bar items and icon state.
- Self-tests:
  - `--selftest-live-area x,y,w,h [--seconds N]` runs a session on that area and prints each recognized text, its translation and its timings;
  - `--selftest-live-start x,y,w,h` starts the real live translation on that area, as if it had been drawn;
  - snapshots of the frame, the box and the icon.
- Live check: a real video with subtitles, light and dark mode, full-screen video, the frame on black bars, resizing and moving the area, moving and resizing the box, clicks through the inside, stopping each way.

## M0 results (2026-12-13)

**Setup.** MacBook Air M4, macOS 27, Retina display. `--selftest-live-area` (stream, reading, `LiveTextTracker`, translation into Vietnamese, no UI) on a 940×120 pt strip (1880×240 px), from an optimized debug build signed like releases. The test source was a separate process drawing moving shapes at 30 frames a second (so every frame differs, as in video) with white, black-outlined subtitles: 28 lines of one or two lines each, shown 1.8–3.4 s with a 0.25 s fade and 0.4–1.0 s gaps. Its log of when each subtitle appeared gave the latency. CPU is % of one core, sampled each second with `top`; 30–40 s per run.

| Run | CPU avg (p90) | Memory | Read per frame | Subtitles read exactly | Translation shown after the subtitle starts |
|---|---|---|---|---|---|
| Capture only, 2 or 4 fps | 0.1% | 25 MB | – | – | – |
| Documents request, 1 fps | 9.8% (12.9%) | 139 MB | 132 ms | 3 of 11 | ~2.0 s |
| Documents, 2 fps | 19.5% (26.9%) | 158 MB | 134 ms | 9 of 11 * | ~1.0 s |
| Documents, 3 fps | 21.6% (27.7%) | 102 MB | 111 ms | 8 of 8 | 0.78 s |
| Documents, 4 fps | 28.1% (36.3%) | 129 MB | 110 ms | 10 of 11 * | 0.69 s |
| Documents, 4 fps, 1× pixels (940×120) | 26.4% (32.1%) | 125 MB | 107 ms | 8 of 8 | 0.70 s |
| Text request `.accurate`, 2 fps | 15.7% (19.3%) | 128 MB | 118 ms | 8 of 8 | 1.2 s |
| Text `.accurate`, 3 fps | 21.1% (27.2%) | 128 MB | 109 ms | 8 of 8 | 0.83 s |
| Text `.accurate`, 4 fps | 27.6% (36.9%) | 106 MB | 107 ms | 8 of 8 | 0.60 s |
| Text `.fast`, 2 fps | 4.4% (5.9%) | 72 MB | 21 ms | 2 of 8 | – |
| Paused after 10 s (documents, 2 fps) | 4.3% over the run | 76 MB | – | – | – |

\* The misses were frames where another window covered the test strip, not misreads.

**What it shows**
- **Capturing costs nothing; reading is the whole cost**, about 7% of a core per frame per second.
- **1 frame a second is too slow**: the "same text on 2 frames" rule then needs 2 s, and short subtitles are gone before they count.
- **3 frames a second is the default**: every subtitle read, about 0.8 s to the translation, about 21% of one core. 4 fps saves about 0.15 s for about 6 more points of CPU.
- **Fewer pixels barely help** (1× vs 2×: 26% vs 28%): Vision scales the image itself. The capture stays at the display's scale.
- **`.fast` recognition misreads subtitles** over moving video (2 of 8): not usable.
- **`RecognizeTextRequest` `.accurate` is chosen**: as exact as the documents request at the same cost, and it gives line rectangles (for the text size). Lines are ordered top to bottom.
- **A paused video costs almost nothing**: ScreenCaptureKit marked 43 of 63 frames unchanged, and they weren't read.
- **Translation is quick**: 75–130 ms per line with Google, lower with repeated lines (cache).
- **Memory** while running is about 100–160 MB, mostly Vision's models. M1 checks that it is released after stopping.
- **The overlay was read back at first.** With no TransPop window on screen when the filter was made, TransPop wasn't among ScreenCaptureKit's applications, nothing was excluded, and a TransPop window opened later over the area was read. With the frame shown first (and visible), the later window was left out in every run (0 reads in 4 runs) and the subtitles under it were read correctly. See "How it works", step 3.

**Possible later:** confirming a new text sooner (an extra read right after it first appears, instead of waiting a full interval) would bring 3 fps close to 4 fps latency for one extra read per subtitle.

## Milestones

- **M0: measurements (no UI).**
  - CPU, energy and memory of continuous capture and OCR on a subtitle strip at 1, 2 and 4 frames a second.
  - Latency from a subtitle appearing to its translation.
  - The overlay is really excluded from the frames.
  - Which common video sources capture as black.
  - Which Vision request reads subtitle lines best, in reading order.
  - The results decide the frame rate and are recorded here.
  - Done 2026-12-13; see "M0 results". Which video sources capture as black moved to M1's live check, since it needs the user's own streaming accounts.
- **M1: live translation.** Built 2026-12-13; checked live with the test strip (frame, box, hover signs, drags, stop button).
  - Area selection, stream, change detection, translation, the box ("Translation only"), the start and stop menu items.
  - The area frame (resize, move, stop button), moving and resizing the box, and the menu bar icon variant (chosen from snapshots).
  - Tests.
- **M2: settings and docs.** Done 2026-12-13: Settings → Live translation (Engine, Show), the original above the translation, the Privacy switch respected; DESIGN.md "12. Live translation", README.
  - The two settings ("Translation and original" display, engine choice).
  - README limitations, DESIGN.md section, CLAUDE.md self-test line.

## Left out

- Following a window as it moves.
- More than one live area at a time.
- Reading subtitles from video files or web pages directly (no OCR).
- Saving or exporting the translated subtitles.
- Remembering the area and the box between runs (possible later: films often reuse the same spot).
- Dimming the area frame while the mouse is away (possible later, if the frame proves distracting).
