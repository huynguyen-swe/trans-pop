// TransPop landing page: the ⌥D demo in the hero, the live translation film,
// and the latest release version and star count from GitHub.
// Every download link points at releases/latest/download/TransPop.dmg, so the
// page works without this script. The demo's translations are written below:
// it sends nothing anywhere.

"use strict";

// ---------------------------------------------------------------------------
// Demo data
// ---------------------------------------------------------------------------

const SENTENCES = [
  {
    text: "Before you leave the station, take the second exit and follow the signs to the old harbour.",
    vi: "Trước khi rời nhà ga, hãy đi lối ra thứ hai và đi theo biển chỉ dẫn đến bến cảng cũ.",
    es: "Antes de salir de la estación, toma la segunda salida y sigue las señales hasta el puerto viejo.",
    ja: "駅を出る前に、2番目の出口から出て、標識に従って古い港へ向かってください。",
    fr: "Avant de quitter la gare, prenez la deuxième sortie et suivez les panneaux jusqu'au vieux port.",
  },
  {
    text: "The walk is short, and the view from the pier is worth it.",
    vi: "Quãng đường đi bộ ngắn, và quang cảnh từ cầu tàu rất đáng để ngắm.",
    es: "El paseo es corto, y la vista desde el muelle vale la pena.",
    ja: "歩く距離は短く、桟橋からの眺めは一見の価値があります。",
    fr: "La promenade est courte, et la vue depuis la jetée vaut le détour.",
  },
];

const POS = {
  vi: { n: "danh từ", v: "động từ", adj: "tính từ" },
  es: { n: "sustantivo", v: "verbo", adj: "adjetivo" },
  ja: { n: "名詞", v: "動詞", adj: "形容詞" },
  fr: { n: "nom", v: "verbe", adj: "adjectif" },
};

// For each word: phonetics, definitions (English, by part of speech), and per
// language the main translation and other translations [word, pos, back-translations].
const WORDS = {
  leave: {
    ph: "/liːv/",
    defs: [["v", "Go away from a place.", "We'll leave the hotel at nine."], ["n", "Time off from work.", "She's on leave this week."]],
    vi: ["rời", [["rời khỏi", "v", ["leave", "quit"]], ["để lại", "v", ["leave"]], ["nghỉ phép", "n", ["leave"]]]],
    es: ["salir de", [["dejar", "v", ["leave", "let"]], ["permiso", "n", ["leave", "permission"]]]],
    ja: ["出る", [["去る", "v", ["leave"]], ["残す", "v", ["leave"]], ["休暇", "n", ["leave", "vacation"]]]],
    fr: ["quitter", [["partir", "v", ["leave", "go"]], ["laisser", "v", ["leave", "let"]], ["congé", "n", ["leave"]]]],
  },
  station: {
    ph: "/ˈsteɪʃən/",
    defs: [["n", "A place where trains or buses stop for passengers.", "Meet me at the station."]],
    vi: ["nhà ga", [["trạm", "n", ["station", "stop"]], ["đài", "n", ["station"]]]],
    es: ["estación", [["parada", "n", ["stop", "station"]], ["emisora", "n", ["station"]]]],
    ja: ["駅", [["署", "n", ["station", "office"]], ["局", "n", ["station", "bureau"]]]],
    fr: ["gare", [["station", "n", ["station"]], ["poste", "n", ["post", "station"]]]],
  },
  take: {
    ph: "/teɪk/",
    defs: [["v", "Get hold of something, and carry or use it.", "Take an umbrella with you."], ["v", "Choose a way or a route.", "Take the next left."]],
    vi: ["lấy", [["cầm", "v", ["take", "hold"]], ["đi", "v", ["take", "go"]], ["mang", "v", ["carry", "take"]]]],
    es: ["tomar", [["coger", "v", ["take", "catch"]], ["llevar", "v", ["carry", "take"]]]],
    ja: ["取る", [["持っていく", "v", ["take", "carry"]], ["乗る", "v", ["take", "ride"]]]],
    fr: ["prendre", [["emporter", "v", ["take away", "carry"]], ["emprunter", "v", ["take", "borrow"]]]],
  },
  second: {
    ph: "/ˈsekənd/",
    defs: [["adj", "Coming after the first.", "Take the second exit."], ["n", "One sixtieth of a minute.", "Wait a second."]],
    vi: ["thứ hai", [["giây", "n", ["second"]], ["phụ", "adj", ["secondary", "second"]]]],
    es: ["segundo", [["secundario", "adj", ["secondary", "second"]]]],
    ja: ["2番目の", [["秒", "n", ["second"]], ["第二の", "adj", ["second"]]]],
    fr: ["deuxième", [["seconde", "n", ["second"]], ["second", "adj", ["second"]]]],
  },
  exit: {
    ph: "/ˈeɡzɪt/",
    defs: [["n", "A way out of a building or a station.", "The exit is on your left."], ["v", "Go out of a place.", "Exit at the next junction."]],
    vi: ["lối ra", [["cửa ra", "n", ["exit", "way out"]], ["rời đi", "v", ["exit", "leave"]]]],
    es: ["salida", [["salir", "v", ["exit", "leave"]]]],
    ja: ["出口", [["退出", "n", ["exit"]], ["出る", "v", ["exit", "leave"]]]],
    fr: ["sortie", [["sortir", "v", ["exit", "go out"]]]],
  },
  follow: {
    ph: "/ˈfɒləʊ/",
    defs: [["v", "Go along a route, or after someone.", "Follow me, please."], ["v", "Do what a rule or an instruction says.", "Follow the recipe."]],
    vi: ["theo", [["đi theo", "v", ["follow"]], ["làm theo", "v", ["follow", "obey"]]]],
    es: ["seguir", [["acompañar", "v", ["accompany", "follow"]]]],
    ja: ["従う", [["ついて行く", "v", ["follow"]], ["たどる", "v", ["follow", "trace"]]]],
    fr: ["suivre", [["respecter", "v", ["respect", "follow"]]]],
  },
  signs: {
    ph: "/saɪnz/",
    defs: [["n", "Boards that give directions or information.", "Follow the signs to the beach."]],
    vi: ["biển chỉ dẫn", [["dấu hiệu", "n", ["sign", "signal"]], ["ký hiệu", "n", ["symbol", "sign"]]]],
    es: ["señales", [["letreros", "n", ["signs"]]]],
    ja: ["標識", [["看板", "n", ["sign", "signboard"]], ["兆し", "n", ["sign", "omen"]]]],
    fr: ["panneaux", [["signes", "n", ["signs"]]]],
  },
  old: {
    ph: "/əʊld/",
    defs: [["adj", "Having existed for a long time.", "An old church by the sea."]],
    vi: ["cũ", [["già", "adj", ["old", "aged"]], ["cổ", "adj", ["ancient", "old"]]]],
    es: ["viejo", [["antiguo", "adj", ["ancient", "old"]]]],
    ja: ["古い", [["年老いた", "adj", ["old", "aged"]]]],
    fr: ["vieux", [["ancien", "adj", ["former", "old"]], ["âgé", "adj", ["aged", "old"]]]],
  },
  harbour: {
    ph: "/ˈhɑːbə/",
    defs: [["n", "A sheltered place on the coast where boats stay.", "Fishing boats filled the harbour."], ["v", "Keep a thought or a feeling in your mind.", "To harbour a doubt."]],
    vi: ["bến cảng", [["cảng", "n", ["port", "harbour"]], ["nuôi dưỡng", "v", ["harbour", "nurture"]]]],
    es: ["puerto", [["albergar", "v", ["harbour", "house"]]]],
    ja: ["港", [["抱く", "v", ["harbour", "hold"]]]],
    fr: ["port", [["nourrir", "v", ["harbour", "nurture"]]]],
  },
  walk: {
    ph: "/wɔːk/",
    defs: [["n", "A trip on foot.", "A short walk to the beach."], ["v", "Move on foot.", "We walked home."]],
    vi: ["đi bộ", [["cuộc đi dạo", "n", ["walk", "stroll"]], ["đi", "v", ["walk", "go"]]]],
    es: ["paseo", [["caminar", "v", ["walk"]]]],
    ja: ["散歩", [["歩く", "v", ["walk"]]]],
    fr: ["promenade", [["marcher", "v", ["walk"]]]],
  },
  short: {
    ph: "/ʃɔːt/",
    defs: [["adj", "Small in length, distance or time.", "A short trip."]],
    vi: ["ngắn", [["thấp", "adj", ["short", "low"]], ["thiếu", "adj", ["short", "lacking"]]]],
    es: ["corto", [["bajo", "adj", ["short", "low"]]]],
    ja: ["短い", [["背が低い", "adj", ["short"]]]],
    fr: ["court", [["petit", "adj", ["small", "short"]]]],
  },
  view: {
    ph: "/vjuː/",
    defs: [["n", "What you can see from a place.", "A room with a view of the sea."], ["n", "An opinion.", "In my view, it's too late."]],
    vi: ["quang cảnh", [["tầm nhìn", "n", ["view", "sight"]], ["quan điểm", "n", ["view", "opinion"]]]],
    es: ["vista", [["opinión", "n", ["opinion", "view"]]]],
    ja: ["眺め", [["景色", "n", ["scenery", "view"]], ["意見", "n", ["opinion", "view"]]]],
    fr: ["vue", [["avis", "n", ["opinion", "view"]]]],
  },
  pier: {
    ph: "/pɪə/",
    defs: [["n", "A long structure built out over the water from the shore.", "We fished from the end of the pier."]],
    vi: ["cầu tàu", [["bến tàu", "n", ["pier", "wharf"]]]],
    es: ["muelle", [["embarcadero", "n", ["pier", "jetty"]]]],
    ja: ["桟橋", [["埠頭", "n", ["wharf", "pier"]]]],
    fr: ["jetée", [["quai", "n", ["quay", "pier"]]]],
  },
  worth: {
    ph: "/wɜːθ/",
    defs: [["adj", "Good or useful enough to deserve something.", "The museum is worth a visit."], ["n", "How much something is valued.", "Jewels of great worth."]],
    vi: ["đáng", [["giá trị", "n", ["value", "worth"]]]],
    es: ["que vale", [["valor", "n", ["value", "worth"]]]],
    ja: ["価値がある", [["価値", "n", ["value", "worth"]]]],
    fr: ["qui vaut", [["valeur", "n", ["value", "worth"]]]],
  },
};

// ---------------------------------------------------------------------------
// Demo
// ---------------------------------------------------------------------------

const PHONE_WIDTH = 600;
// The word the demo shows translated when the page opens (one of WORDS).
const INTRO_WORD = "harbour";

function setUpDemo() {
  const stage = document.getElementById("demo");
  if (!stage) return;
  const win = stage.querySelector(".win");
  const textEl = stage.querySelector(".demo-text");
  const chip = stage.querySelector(".demo-chip");
  const popup = stage.querySelector(".popup");
  const langButtons = [...stage.querySelectorAll(".langs button")];

  let lang = "vi";
  let pending = null; // what is selected but not translated yet
  let shown = null; // what the popup shows: { kind: "word", key, span } or { kind: "sentences", indexes }
  let expanded = false;
  // The window's resting height: the tallest it has been for a one-word popup. Closing the
  // popup keeps it, so the window doesn't jump while the visitor tries words; only the open
  // dictionary or a sentence translation grows it for a while.
  let restHeight = 0;

  // Wrap every sentence and word in spans, so a selection can be mapped to them.
  textEl.textContent = "";
  SENTENCES.forEach((sentence, index) => {
    const sentenceSpan = document.createElement("span");
    sentenceSpan.className = "s";
    sentenceSpan.dataset.s = index;
    for (const part of sentence.text.split(/([A-Za-z']+)/)) {
      if (!part) continue;
      if (/^[A-Za-z']+$/.test(part)) {
        const wordSpan = document.createElement("span");
        wordSpan.className = "w";
        wordSpan.dataset.s = index;
        wordSpan.dataset.k = part.toLowerCase();
        wordSpan.textContent = part;
        sentenceSpan.append(wordSpan);
      } else {
        sentenceSpan.append(part);
      }
    }
    textEl.append(sentenceSpan);
    if (index < SENTENCES.length - 1) textEl.append(" ");
  });
  const wordSpans = [...textEl.querySelectorAll(".w")];

  // Character offsets of every word in the paragraph, to compare with a selection.
  const offsetOf = (node, offset) => {
    const r = document.createRange();
    r.setStart(textEl, 0);
    r.setEnd(node, offset);
    return r.toString().length;
  };
  const wordOffsets = wordSpans.map((span) => {
    const start = offsetOf(span, 0);
    return { span, start, end: start + span.textContent.length };
  });

  // A selection becomes one known word (dictionary view) or whole sentences.
  function resolve(range) {
    const start = offsetOf(range.startContainer, range.startOffset);
    const end = offsetOf(range.endContainer, range.endOffset);
    const hit = wordOffsets.filter((w) => start < w.end && end > w.start).map((w) => w.span);
    if (hit.length === 0) return null;
    if (hit.length === 1 && WORDS[hit[0].dataset.k]) {
      return { kind: "word", key: hit[0].dataset.k, span: hit[0] };
    }
    const indexes = [...new Set(hit.map((span) => Number(span.dataset.s)))];
    return { kind: "sentences", indexes };
  }

  function highlight(target) {
    textEl.querySelectorAll(".sel").forEach((el) => el.classList.remove("sel"));
    if (!target) return;
    if (target.kind === "word") {
      target.span.classList.add("sel");
    } else {
      for (const index of target.indexes) textEl.querySelector(`.s[data-s="${index}"]`).classList.add("sel");
    }
  }

  function anchorRect(target) {
    if (target.kind === "word") return target.span.getBoundingClientRect();
    const rects = target.indexes.flatMap((index) => [...textEl.querySelector(`.s[data-s="${index}"]`).getClientRects()]);
    // Place the popup under the last line, starting where the selection starts.
    const last = rects[rects.length - 1];
    const first = rects[0];
    return { left: target.indexes.length === 1 && rects.length === 1 ? first.left : textEl.getBoundingClientRect().left + 24, bottom: last.bottom, right: last.right, top: first.top };
  }

  function place(el, rect, gap) {
    const winRect = win.getBoundingClientRect();
    const width = el.offsetWidth;
    const narrow = window.innerWidth <= PHONE_WIDTH;
    let left = narrow && el === popup ? 12 : rect.left - winRect.left;
    left = Math.max(12, Math.min(left, win.clientWidth - width - 12));
    el.style.left = `${left}px`;
    // On a phone the popup is as wide as the window: put it under the whole
    // paragraph so it doesn't cover the rest of the text.
    const bottom = narrow && el === popup ? textEl.getBoundingClientRect().bottom - 8 : rect.bottom;
    el.style.top = `${bottom - winRect.top + gap}px`;
  }

  function showChip(target) {
    pending = target;
    chip.hidden = false;
    const winRect = win.getBoundingClientRect();
    const rect = anchorRect(target);
    const sel = window.getSelection();
    const end = sel.rangeCount ? sel.getRangeAt(0).getBoundingClientRect() : rect;
    chip.style.left = `${Math.max(12, Math.min(end.right - winRect.left - chip.offsetWidth / 2, win.clientWidth - chip.offsetWidth - 12))}px`;
    chip.style.top = `${end.bottom - winRect.top + 8}px`;
  }

  function hideChip() {
    pending = null;
    chip.hidden = true;
  }

  function translate(target) {
    hideChip();
    window.getSelection().removeAllRanges();
    shown = target;
    expanded = false;
    highlight(target);
    render();
  }

  function close() {
    shown = null;
    popup.hidden = true;
    highlight(null);
    win.style.minHeight = restHeight ? `${restHeight}px` : "";
  }

  function render() {
    if (!shown) return;
    popup.innerHTML = shown.kind === "word" ? wordHTML(shown.key) : sentencesHTML(shown.indexes);
    popup.lang = lang;
    popup.hidden = false;
    place(popup, anchorRect(shown), 8);
    // Grow the window so the popup never covers what comes after it.
    const needed = popup.offsetTop + popup.offsetHeight + 16;
    if (shown.kind === "word" && !expanded) {
      // Leave room for the same popup under the text's last line too, so trying a word lower
      // down doesn't grow the window either.
      const textBottom = textEl.offsetTop + textEl.offsetHeight - parseFloat(getComputedStyle(textEl).paddingBottom);
      restHeight = Math.max(restHeight, needed, textBottom + 8 + popup.offsetHeight + 16);
    }
    win.style.minHeight = `${Math.max(needed, restHeight)}px`;
  }

  function sentencesHTML(indexes) {
    const separator = lang === "ja" ? "" : " ";
    const text = indexes.map((index) => SENTENCES[index][lang]).join(separator);
    return `<div class="tr">${escapeHTML(text)}</div>
      <div class="actions"><button type="button" class="link" data-act="copy">Copy</button></div>`;
  }

  function wordHTML(key) {
    const entry = WORDS[key];
    const [main, others] = entry[lang];
    let html = `<div class="tr">${escapeHTML(main)}</div>
      <div class="actions">
        <button type="button" class="link" data-act="toggle" aria-expanded="${expanded}">${expanded ? "Show less" : "Dictionary"}</button>
        <button type="button" class="link" data-act="copy">Copy</button>
      </div>`;
    if (!expanded) return html;

    const speak = "speechSynthesis" in window
      ? `<button type="button" class="speak" data-act="speak" aria-label="Pronounce ${escapeHTML(key)}">🔈</button>`
      : "";
    html += `<hr><div class="head" lang="en"><span class="word">${escapeHTML(key)}</span><span class="ph">${entry.ph}</span>${speak}</div>`;
    html += `<hr><p class="label">Other translations</p><div class="others">`;
    for (const [word, pos, backs] of others) {
      html += `<span>${escapeHTML(word)}</span><em>${POS[lang][pos]}</em><span class="backs" lang="en">${backs.map((b) => `<span class="chip">${escapeHTML(b)}</span>`).join("")}</span>`;
    }
    html += `</div><hr><p class="label">Definitions</p>`;
    let lastPos = null;
    for (const [pos, text, example] of entry.defs) {
      if (pos !== lastPos) {
        if (lastPos) html += "</ul>";
        html += `<p class="pos">${POS[lang][pos]}</p><ul lang="en">`;
        lastPos = pos;
      }
      html += `<li>${escapeHTML(text)}<span class="ex">“${escapeHTML(example)}”</span></li>`;
    }
    return html + "</ul>";
  }

  // Selection: show the chip under it, ready for ⌥D or a tap.
  document.addEventListener("selectionchange", () => {
    const sel = window.getSelection();
    if (!sel.rangeCount || sel.isCollapsed) {
      if (pending && !chip.matches(":hover")) hideChip();
      return;
    }
    const range = sel.getRangeAt(0);
    if (!textEl.contains(range.startContainer) || !textEl.contains(range.endContainer)) return;
    const target = resolve(range);
    if (target) {
      showChip(target);
    }
  });

  // A tap or click on a word selects it (phones have no easy way to select).
  textEl.addEventListener("click", (event) => {
    const span = event.target.closest(".w");
    if (!span || !window.getSelection().isCollapsed) return;
    const range = document.createRange();
    range.selectNodeContents(span);
    const sel = window.getSelection();
    sel.removeAllRanges();
    sel.addRange(range);
  });

  chip.addEventListener("mousedown", (event) => event.preventDefault()); // keep the selection
  chip.addEventListener("click", () => pending && translate(pending));

  document.addEventListener("keydown", (event) => {
    if (event.altKey && event.code === "KeyD") {
      if (pending) {
        event.preventDefault();
        translate(pending);
      } else if (shown && shown.kind === "word") {
        // Like the app: ⌥D again opens the dictionary.
        event.preventDefault();
        expanded = !expanded;
        render();
      }
    } else if (event.key === "Escape" && shown) {
      close();
    }
  });

  popup.addEventListener("click", (event) => {
    const button = event.target.closest("[data-act]");
    if (!button) return;
    if (button.dataset.act === "toggle") {
      expanded = !expanded;
      render();
    } else if (button.dataset.act === "copy") {
      const text = popup.querySelector(".tr").textContent;
      navigator.clipboard?.writeText(text).then(() => {
        button.textContent = "Copied";
        setTimeout(() => { button.textContent = "Copy"; }, 1200);
      });
    } else if (button.dataset.act === "speak") {
      const utterance = new SpeechSynthesisUtterance(shown.key);
      utterance.lang = "en-GB";
      speechSynthesis.cancel();
      speechSynthesis.speak(utterance);
    }
  });

  // Only a click in the demo text closes the popup (on the way to selecting something else).
  // Clicks elsewhere on the page leave it open, so the example stays in view.
  textEl.addEventListener("mousedown", () => {
    if (shown) close();
  });

  for (const button of langButtons) {
    button.addEventListener("click", () => {
      lang = button.dataset.lang;
      langButtons.forEach((b) => b.setAttribute("aria-pressed", String(b === button)));
      render();
    });
  }

  let lastWidth = window.innerWidth;
  window.addEventListener("resize", () => {
    hideChip();
    // A new width rewraps the text, so the resting height starts over. (Phones also fire
    // resize when the address bar hides; the width stays, and so does the height.)
    if (window.innerWidth !== lastWidth) {
      lastWidth = window.innerWidth;
      restHeight = 0;
      if (!shown) win.style.minHeight = "";
    }
    if (shown) render();
  });

  // The page opens with INTRO_WORD already selected and translated, so the
  // first thing a visitor sees is the popup.
  const introSpan = wordSpans.find((span) => span.dataset.k === INTRO_WORD);
  if (introSpan) translate({ kind: "word", key: INTRO_WORD, span: introSpan });
  // Fonts or a late layout change can move the word: place the popup again.
  window.addEventListener("load", () => shown && render(), { once: true });
}

function escapeHTML(text) {
  return text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

// ---------------------------------------------------------------------------
// Appearance: Light, Auto (follow the system) or Dark
// ---------------------------------------------------------------------------

function setUpTheme() {
  const root = document.documentElement;
  const group = document.querySelector(".theme");
  if (!group) return;
  const buttons = [...group.querySelectorAll("[data-choice]")];
  const sources = [...document.querySelectorAll("source.dark-source")];
  const themeColor = [...document.querySelectorAll('meta[name="theme-color"]')];
  const SYSTEM_DARK = "(prefers-color-scheme: dark)";

  function apply(choice) {
    if (choice === "light" || choice === "dark") root.dataset.theme = choice;
    else delete root.dataset.theme;
    // Dark screenshots: follow the choice, or the system in Auto.
    const media = choice === "dark" ? "all" : choice === "light" ? "not all" : SYSTEM_DARK;
    for (const source of sources) source.media = media;
    // The browser's own bars.
    themeColor[0]?.setAttribute("media", choice === "auto" ? "(prefers-color-scheme: light)" : choice === "light" ? "all" : "not all");
    themeColor[1]?.setAttribute("media", choice === "auto" ? SYSTEM_DARK : choice === "dark" ? "all" : "not all");
    for (const button of buttons) button.setAttribute("aria-checked", String(button.dataset.choice === choice));
  }

  let saved = "auto";
  try { saved = localStorage.getItem("theme") || "auto"; } catch {}
  apply(saved);
  group.hidden = false;

  for (const button of buttons) {
    button.addEventListener("click", () => {
      const choice = button.dataset.choice;
      try {
        if (choice === "auto") localStorage.removeItem("theme");
        else localStorage.setItem("theme", choice);
      } catch {}
      apply(choice);
    });
  }
}

// ---------------------------------------------------------------------------
// Live translation: the film in the features section
// ---------------------------------------------------------------------------

const FILM_LINES = [
  ["The last ferry leaves at nine.", "Chuyến phà cuối cùng rời bến lúc chín giờ."],
  ["Then we still have ten minutes.", "Vậy là mình vẫn còn mười phút."],
  ["Look, you can see the lighthouse from here.", "Nhìn kìa, từ đây thấy được ngọn hải đăng."],
  ["I told you the walk was worth it.", "Mình đã bảo đi bộ tới đây là đáng mà."],
];

// Plays on a loop while it is on screen: the plain subtitle, a box drawn around
// it, then each new line translated in the box.
function setUpFilm() {
  const film = document.querySelector(".live");
  if (!film || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const area = film.querySelector(".area");
  const progress = film.querySelector(".track i");

  const steps = [
    { line: 0, area: "area", ms: 1000 },
    { line: 0, area: "area draw", ms: 1000 },
    ...FILM_LINES.map((_, line) => ({ line, area: "area on", ms: 2600 })),
  ];
  let next = 0;
  let timer = null;

  function play() {
    const step = steps[next];
    const [original, translation] = FILM_LINES[step.line];
    film.querySelector(".cap").textContent = original;
    film.querySelector(".original").textContent = original;
    film.querySelector(".translation").textContent = translation;
    area.className = step.area;
    progress.style.width = `${32 + next * 2}%`;
    next = (next + 1) % steps.length;
    timer = setTimeout(play, step.ms);
  }

  new IntersectionObserver(([entry]) => {
    clearTimeout(timer);
    if (entry.isIntersecting) {
      next = 0;
      play();
    }
  }, { threshold: 0.3 }).observe(film);
}

// ---------------------------------------------------------------------------
// GitHub: latest release and stars
// ---------------------------------------------------------------------------

async function fetchJSON(url) {
  const response = await fetch(url, { headers: { Accept: "application/vnd.github+json" } });
  if (!response.ok) throw new Error(String(response.status));
  return response.json();
}

async function showRelease() {
  try {
    const release = await fetchJSON("https://api.github.com/repos/huynguyen-swe/trans-pop/releases/latest");
    const version = String(release.tag_name || "").replace(/^v/, "");
    if (!version) return;
    const date = release.published_at
      ? new Date(release.published_at).toLocaleDateString("en", { year: "numeric", month: "short", day: "numeric" })
      : null;
    for (const label of document.querySelectorAll(".release-version")) {
      label.textContent = date ? `Version ${version} · ${date}` : `Version ${version}`;
    }
  } catch {
    // Offline or rate-limited: keep the static label.
  }
}

async function showStars() {
  try {
    const repo = await fetchJSON("https://api.github.com/repos/huynguyen-swe/trans-pop");
    const count = repo.stargazers_count;
    if (typeof count !== "number") return;
    const text = count >= 1000 ? `${(count / 1000).toFixed(count >= 10000 ? 0 : 1)}k` : String(count);
    for (const el of document.querySelectorAll(".star-count")) {
      el.textContent = text;
      el.hidden = false;
    }
  } catch {
    // Keep the button without a count.
  }
}

setUpTheme();
setUpDemo();
setUpFilm();
showRelease();
showStars();
