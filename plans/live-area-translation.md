# Plan: live translation of a screen area

Status is tracked in [README.md](README.md).

## Goal

- The user draws an area on the screen, usually the subtitle strip of a video. From then on, TransPop reads every text that appears in that area and shows its translation in a box that starts **in the same place, covering the original**. Whenever a new text appears, it is translated too.
- Both the area and the translation box can be moved and resized while it runs, so the translation can also sit elsewhere (below the video, for example) with the original still visible.
- It runs until the user stops it. Made for subtitles while watching a video, and useful for games, video calls and livestreams.
- It is built from what the app already has: ScreenCaptureKit, Vision, the translation engines and the cache. Apple frameworks only.

## Decisions (2026-12-12, with the user)

1. **Engine: a setting.** Settings gets a "Live translation engine" picker. Options: "Same as Translation engine" (the default: the engine and its fallback, as today), Google, and Apple (on this Mac).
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
   - Dragging a corner resizes the area (diagonal resize cursor).
   - Hovering over an edge shows the move cursor (four arrows); dragging the edge moves the area.
   - The inside of the frame lets clicks through to the video.
7. **The translation box is separate and can be moved and resized.**
   - It is anchored at its top-left corner. By default that corner is the area's top-left corner, so the translation covers the original.
   - Dragging anywhere inside the box moves it.
   - Its width starts equal to the area's width. Dragging its left or right edge changes the width (left-right resize cursor).
   - Its height follows the translation's length; it grows downward from the anchor.
8. **Nothing is saved between runs.** Each start begins with the box over the area.

## How it works

1. **Choose the area.** Same overlay as ⌥⇧D (`RegionSelectionOverlay`), same Screen Recording permission flow.
2. **Capture continuously, only that area.** An `SCStream` uses `sourceRect` = the area, at the display's pixel scale, without the cursor. It runs at a low frame rate (`minimumFrameInterval`; starting point 2–4 frames a second, fixed in M0 from measurements).
3. **Never read our own translation.** The stream's `SCContentFilter` excludes TransPop's windows, as `ScreenAreaCapture` already does. The overlay covering the subtitle is therefore not in the frames: TransPop always sees the original underneath.
4. **Translate only when the text changes.** In a video every frame differs, so image changes can't be the signal.
   - Each sampled frame is read with Vision, giving the text and the position of each line.
   - The text is normalized (whitespace, case of OCR noise) and compared with the last text.
   - A new text must read the same on **2 frames in a row** before it is translated. This skips subtitles caught while fading in or out.
   - No text in the area: the translation box hides, so the video shows. The area's frame stays.
   - Frames that ScreenCaptureKit marks as unchanged (frame status `.idle`) aren't read at all, so a paused video costs almost nothing.
5. **Translate.** The usual pipeline with the chosen engine: `TextPreprocessor`, the sensitive text check (cheap, per line), `TranslationService`, the cache. Subtitles repeat ("Yes.", "What?"), so the cache matters here.
   - Only the newest text counts. A translation that arrives after the text changed again is dropped, and the request for an outdated text is cancelled.
6. **Show.** Two borderless, non-activating panels: the **area frame** and the **translation box** (see "Area and box" below).
   - Both sit above full-screen videos: same level and Space behavior as the ⌥⇧D overlay, and they join full-screen Spaces.
   - The box draws the translation as one block of wrapped text at its own width. Line positions from OCR aren't used for layout; the lines are only joined in reading order.
   - With "Translation and original", the box shows the original above the translation.
   - The text size follows the original's line height, within limits.
   - Colors: solid dark background with white text, the same in light and dark mode. No vibrancy or materials, so none of the popup's color rules apply.
7. **Expected latency:** OCR about 50–150 ms plus Google about 250 ms, so the translation shows about 0.3–0.6 s after the subtitle appears. Measured in M0.

## Area and box

**Area frame**
- An outline drawn just outside the captured rectangle, so it never covers the text being read. It is a TransPop window, so it is excluded from the frames like the box.
- Mouse: only the outline, its corners and the stop button take clicks; the inside passes clicks through (pause, seek and the player's controls keep working). The grab zone along the outline is a little wider than the line drawn. AppKit has no public value for this, so its width is one named design constant, stated in the PR.
- Corners: resize. Edges: move. The new rectangle goes to the stream (`sourceRect`) when the mouse is released, not during the drag, and the text tracker starts over.
- Minimum size: the same as the ⌥⇧D selection.
- When the box overlaps the frame, the frame's outline, corners and stop button stay on top, so they can always be grabbed.

**Translation box**
- Anchor: top-left corner. Default: the area's top-left corner; width: the area's width.
- Drag inside: move. Drag the left or right edge: change the width. The height is always computed from the text at the current width.
- Minimum width: one word at the current text size.
- Kept on screen: if the text would go below the screen's bottom edge, the box moves up just enough; the anchor the user set is kept, so it returns when the text is shorter.
- Hidden while there is no text, so it can only be moved while a translation shows. A paused video keeps its subtitle, which is enough to move it.
- Moving the area doesn't move the box, and moving the box doesn't change what is read.
- With the box moved away from the area, "Translation only" no longer covers the original; that is expected.

## Controls

- **Start:** a menu bar menu item, "Translate screen area live…". It opens the area overlay; the drag starts live translation.
- **Stop button:** a small round × just outside the area's top-right corner (the corner itself resizes).
- **Stop:**
  - the stop button;
  - "Stop live translation" in the menu bar menu (shown in place of the start item while running);
  - quitting the app.
  - It also stops when the area's display goes away or Screen Recording is turned off; the menu bar icon goes back to normal.
- **Menu bar icon while running:** a variant of `MenuBarIcon`, chosen in M1 from snapshots and checked live in light and dark, as the update badge was. The variant has to work together with the important update badge.
- One live area at a time. Starting again while one runs replaces it.

## Settings

A "Live translation" section:

| Row | Control |
|---|---|
| Live translation engine | Picker: Same as Translation engine (default) · Google · Apple (on this Mac) |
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
- `LiveAreaFrame`: the area's outline panel: hit testing (outline, corners, inside), cursors, move and resize, the stop button.
- `LiveTranslationBox`: the box panel: text layout, height from text, move, width resize, keeping it on screen.
- `LiveAreaGeometry`: the pure rules for both (hit zones, resize from each corner and edge, minimum sizes, clamping to the screen). Unit-tested.

Changes elsewhere:

- `TextRecognizer`: a variant that returns the lines in reading order (`RecognizeTextRequest`, or `RecognizeDocumentsRequest`; chosen in M0). Line rectangles are needed only for the text size.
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
  - snapshots of the frame, the box and the icon.
- Live check: a real video with subtitles, light and dark mode, full-screen video, the frame on black bars, resizing and moving the area, moving and resizing the box, clicks through the inside, stopping each way.

## Milestones

- **M0: measurements (no UI).**
  - CPU, energy and memory of continuous capture and OCR on a subtitle strip at 1, 2 and 4 frames a second.
  - Latency from a subtitle appearing to its translation.
  - The overlay is really excluded from the frames.
  - Which common video sources capture as black.
  - Which Vision request reads subtitle lines best, in reading order.
  - The results decide the frame rate and are recorded here.
- **M1: live translation.**
  - Area selection, stream, change detection, translation, the box ("Translation only"), the start and stop menu items.
  - The area frame (resize, move, stop button), moving and resizing the box, and the menu bar icon variant (chosen from snapshots).
  - Tests.
- **M2: settings and docs.**
  - The two settings ("Translation and original" display, engine choice).
  - README limitations, DESIGN.md section, CLAUDE.md self-test line.

## Left out

- Following a window as it moves.
- More than one live area at a time.
- Reading subtitles from video files or web pages directly (no OCR).
- Saving or exporting the translated subtitles.
- Remembering the area and the box between runs (possible later: films often reuse the same spot).
- Dimming the area frame while the mouse is away (possible later, if the frame proves distracting).
