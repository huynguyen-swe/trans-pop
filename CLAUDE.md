# TransPop landing page

This is the `landing` branch: an orphan branch (no shared history with `main`) that holds only the static landing page for TransPop, served by Cloudflare (not GitHub Pages). The app's code, docs and rules live on `main`.

## Rules

- Never merge `main` into this branch or this branch into `main`, and never start app work from here: feature branches come from `main`.
- The branch is protected: no deletion, no force push.
- Plain static HTML, CSS and JS. No build step, no frameworks, no third-party code, fonts, CDNs or analytics.
- Everything is in English. Don't name other apps, projects or libraries.
- Download links always point at `https://github.com/huynguyen-swe/trans-pop/releases/latest/download/TransPop.dmg`, never at a versioned file. The page must work without JavaScript: `main.js` adds the demo, the version label and the star count.

## Design

- Three colors: yellow `#FFD84D`, ink `#17181F` and white, plus grays mixed from them (`--muted`, `--surface`, `--border` in `style.css`). No other hues. The app itself keeps macOS system colors; the yellow lives in the logo and on this page.
- Light and dark follow the system (`prefers-color-scheme`) unless the visitor picks Light or Dark in the header switch (`setUpTheme()` in `main.js`; saved in `localStorage` as `theme`, Auto saves nothing). A forced choice sets `data-theme` on `<html>` (an inline script in `<head>` does it before paint), so `style.css` repeats the dark values in `:root[data-theme="dark"]` and in the `prefers-color-scheme: dark` block: change both together. The headline's "your language" is ink on a yellow selection block in light mode, yellow text in dark mode.
- Yellow means "selected text" and "the main action": the demo's selection, the Download button, highlighted menu rows. The demo keeps the yellow selection on purpose, although the app uses the system's selection color.
- `assets/logo.svg` (also `favicon.svg`) is the logo: a selected "A" on white above an ink popup that answers in 文, on a yellow rounded square. Both characters are drawn strokes, not font glyphs (system fonts aren't licensed for a logo); the popup is one path, so no seam shows under its pointer. `assets/apple-touch-icon.png` is the same logo on a square, rendered at 180 px. The app icon on `main` should use the same drawing.
- The header (sticky) and the footer sit on the `--surface` gray with a hairline, so they stand apart from the page without a new color. Yellow stays off them: the logo is a yellow square and would vanish on a yellow bar.
- Responsive breakpoints: 900 px (tablet) and 600 px (phone). On phones the headline keeps "Press ⌥ D." on one line.
- The header stays on one line at every width: under 720 px GitHub and Sponsor go (the Star button and the footer lead to the same pages); phones hide all the text links; under 400 px the Star button shows only ☆ and the count, and the header packs tighter; under 290 px the theme switch is hidden.

## Demo (hero)

- The text and every translation are written into `main.js` (`SENTENCES`, `WORDS`): the demo sends nothing anywhere. A single known word shows the dictionary view; any other selection snaps to whole sentences.
- Desktop: select, then ⌥D (or click the chip). Phones: tap a word, then Translate. ⌥D again on a word toggles the dictionary. Esc or a click in the demo text closes the popup; clicks elsewhere on the page leave it open, so the example stays in view (unlike the app, where any click outside closes it).
- The page opens with `INTRO_WORD` ("harbour") already selected and its popup shown, dictionary closed.
- The window keeps one height while visitors try words (`restHeight` in `main.js`: room for a one-word popup under any line), so closing or moving the popup never makes it jump. Only the open dictionary or a sentence translation grows it, and closing those brings it back.
- Changing the text means updating the translations for every language in the same change.

## Live translation film

The "Live subtitles" row shows a drawn film instead of a screenshot, so it can move.

- `assets/images/live-scene.svg` is the picture (ferry, lighthouse, moon) with its own CSS animation. The subtitle, the app's frame and the translation box are HTML over it (`.live` in `style.css`); `setUpFilm()` in `main.js` plays the lines (`FILM_LINES`) and stops while the film is off screen.
- The frame (thin dark outline, white corner marks, × at the top right) and the box (white on near-black) copy the app, the same in light and dark mode. The box shows the original above the translation, which is the app's "Translation and original" choice, so visitors can follow it.
- Without JavaScript, or with reduced motion, it is a still picture with the first line translated.
- The motion is quick on purpose, so the film gets noticed.

## Content

- Facts (features, shortcuts, requirements, install steps, privacy) come from `main`'s README: `git show main:README.md`. Don't invent or promise features the app doesn't have.
- Feature texts say what the app does for the reader. Limits and timings (copy-protected video, the delay before a translation) stay in the README and the release notes.
- Sponsor links go to `https://github.com/sponsors/huynguyen-swe` in three places: the header ("♡ Sponsor", hidden on phones with the other text links), one line under the closing band's buttons, and the footer. No Sponsor button next to Download: Download stays the one main action. The heart is a text glyph in the text color, not a new hue.
- Under the Download button, a quiet gray box (`.first-launch`) says that macOS blocks the first launch because the app isn't notarized, and names **Open Anyway**, so visitors aren't surprised before they reach the install steps. Keep it in step with install step 2.
- Screenshots in `assets/images/` come from `main`'s screenshot pipeline (`scripts/compose-readme-scene.swift`, `scripts/compose-ocr-scene.swift`, with `--dark` for the dark versions). The dictionary and grammar scenes are rendered with `--selection FFD84D` so the selection matches the page's yellow; the others are copies of `main`'s `docs/images/` (`git show main:docs/images/<name>.png > assets/images/<name>.png`).
- Each screenshot on the page has a `-dark.png` twin in a `<picture>` source with `class="dark-source"` (the theme switch rewrites its `media`). Keep both in step, and their `width`/`height` attributes right.

## Preview

```bash
python3 -m http.server 8000
```

Then open http://localhost:8000.

## Hosting

The site is at https://transpop.whybitlab.workers.dev/: a Cloudflare Worker named `transpop` serves the branch as static files, with no Worker script. Cloudflare's Git integration (Workers Builds) deploys every push to `landing`; builds for other branches are off.

- `wrangler.jsonc`: the Worker's name and `assets.directory` (the repository root). The name must match the Worker's name in the Cloudflare dashboard.
- `.assetsignore`: files that are in the repository but not part of the site (this file, `CLAUDE.md`, the config, `tools/`). A new file that shouldn't be served goes here.
- Build command: empty. Deploy command: `npx wrangler deploy`.
- `index.html` names the site URL in `og:url`, `og:image` (share previews need an absolute URL) and the canonical link: change all three if the address changes, for example to a custom domain.

## Share image

`assets/share-card.png` (1200 × 630) is the image link previews show (`og:image`): the name, "Select text. Press ⌥ D." and a selected word with its popup, like the demo. Its source is `tools/share-card.html`; after changing it, render the PNG again with `swift tools/render-share-card.swift` (WebKit, run from the repository root). Keep the main content away from the edges: some apps crop the image.
