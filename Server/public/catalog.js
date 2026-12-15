const catalog = document.querySelector("#catalog");
const status = document.querySelector("#status");
const retry = document.querySelector("#retry");
const dialog = document.querySelector("dialog");
const code = dialog.querySelector("code");
const save = dialog.querySelector("#save");
const copy = dialog.querySelector("#copy-file");
const formats = dialog.querySelectorAll("[data-format]");

async function read(url, signal) {
  const response = await fetch(url, { signal });
  if (!response.ok) throw new Error("Request failed");
  return response.text();
}

function previewTravel(scene) {
  const items = scene.querySelectorAll("[aria-pressed]");
  for (const button of items) {
    button.onclick = () => button.ariaPressed = String(button.ariaPressed !== "true");
  }
  scene.querySelector(".clear").onclick = () => {
    for (const button of items) button.ariaPressed = "false";
  };
}

function previewSubway(scene) {
  const arrivals = scene.querySelector(".arrivals");
  const samples = [
    [["4", "Woodlawn", 3], ["Q", "96 St", 6]],
    [["5", "Eastchester", 2], ["N", "Astoria", 4]],
    [["6", "Pelham Bay Park", 1], ["R", "Forest Hills", 5]],
  ];
  let index = 0;
  let timers = [];
  function tick() {
    const now = Date.now();
    for (const { time, arrival } of timers) {
      const seconds = Math.ceil((arrival - now) / 1000);
      if (seconds <= 0) return refresh();
      time.textContent = Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
    }
  }
  function refresh() {
    arrivals.replaceChildren();
    timers = [];
    const now = Date.now();
    for (const [line, destination, minutes] of samples[index]) {
      const row = document.createElement("div");
      const bullet = document.createElement("b");
      bullet.textContent = line;
      const time = document.createElement("strong");
      time.setAttribute("role", "timer");
      time.setAttribute("aria-label", "Time until arrival in minutes and seconds");
      timers.push({ time, arrival: now + minutes * 60000 });
      row.append(bullet, destination, time);
      arrivals.append(row);
    }
    index = (index + 1) % samples.length;
    tick();
  }
  refresh();
  const interval = setInterval(() => {
    if (arrivals.isConnected) tick();
    else clearInterval(interval);
  }, 1000);
  scene.querySelector("button").onclick = refresh;
}

function previewCounter(scene) {
  const count = scene.querySelector("output");
  scene.querySelector(".add").onclick = () => count.value = Number(count.value) + 1;
  scene.querySelector(".reset").onclick = () => count.value = "41";
}

// Native controls are simulated locally. Downloaded programs are displayed as text.
const previews = new Map([
  ["travel", previewTravel],
  ["subway", previewSubway],
  ["counter", previewCounter],
]);

function card(item) {
  const { programKey, revision, title, summary, families, permissions } = item;
  const url = `/v1/programs/${encodeURIComponent(programKey)}/revisions/${revision}`;
  const card = document.querySelector("#card").content.cloneNode(true);
  const scene = card.querySelector(".scene");
  if (previews.has(programKey)) {
    card.querySelector("h2 use").setAttribute("href", "#logo-" + programKey);
    scene.classList.add(programKey);
    scene.setAttribute("aria-label", title + " preview");
    scene.append(document.getElementById(programKey).content.cloneNode(true));
    previews.get(programKey)(scene);
  } else {
    card.querySelector("h2 svg").remove();
    scene.textContent = title;
  }
  card.querySelector("h2 span").textContent = title;
  card.querySelector(".summary").textContent = summary;
  card.querySelector(".sizes").textContent = families.map(capitalize).join(", ");
  const permission = card.querySelector(".permission");
  permission.textContent = [...permissions.map(capitalize), ...(item.network || [])].join(" · ") || "No permissions";
  if (permissions.includes("location")) {
    permission.parentElement.classList.add("location");
    permission.parentElement.querySelector("use").setAttribute("href", "#location");
  }
  const download = card.querySelector("a");
  download.href = url;
  download.download = `${programKey}-r${revision}.json`;
  download.setAttribute("aria-label", "Download " + title + " bundle JSON");
  const source = card.querySelector("button.source");
  source.setAttribute("aria-label", "View source for " + title);
  source.onclick = () => showSource(item, url);
  return card;
}

function capitalize(word) {
  return word.charAt(0).toUpperCase() + word.slice(1);
}

async function showSource(item, url) {
  const request = new AbortController();
  const sourceURLs = new Map();
  dialog.onclose = () => {
    request.abort();
    for (const sourceURL of sourceURLs.values()) URL.revokeObjectURL(sourceURL);
  };
  dialog.querySelector("h2").textContent = item.title;
  dialog.querySelector("#revision").textContent =
    `Revision ${item.revision} · OpenUI ${item.languageVersion} · Library ${item.libraryVersion}`;
  dialog.querySelector("#privacy").hidden = !item.permissions.includes("location");
  code.textContent = "Loading…";
  dialog.querySelector(".actions").hidden = true;
  dialog.querySelector(".formats").hidden = true;
  dialog.showModal();
  try {
    const json = await read(url, request.signal);
    if (request.signal.aborted) return;
    const { files } = JSON.parse(json);
    const sources = {
      "layout.openui": files["layout.openui"],
      "actions.js": files["actions.js"],
      "state.json": JSON.stringify(files["state.json"], null, 2) + "\n",
    };
    function select(format) {
      for (const button of formats) button.ariaPressed = String(button.dataset.format === format);
      code.textContent = format === "json" ? json : sources[format];
      code.parentElement.scrollTo(0, 0);
      copy.querySelector("span").textContent = "Copy";
      if (format === "json") {
        save.href = url;
      } else {
        if (!sourceURLs.has(format)) {
          sourceURLs.set(format, URL.createObjectURL(new Blob([sources[format]], { type: "text/plain;charset=utf-8" })));
        }
        save.href = sourceURLs.get(format);
      }
      save.download = `${item.programKey}-r${item.revision}.${format}`;
      save.querySelector("span").textContent = format === "json" ? "Download bundle" : `Download ${format}`;
    }
    for (const button of formats) button.onclick = () => select(button.dataset.format);
    select("layout.openui");
    dialog.querySelector(".actions").hidden = false;
    dialog.querySelector(".formats").hidden = false;
  } catch {
    if (!request.signal.aborted) code.textContent = "Couldn’t load this revision. Close and try again.";
  }
}

copy.onclick = async () => {
  const label = copy.querySelector("span");
  try {
    await navigator.clipboard.writeText(code.textContent);
    label.textContent = "Copied";
  } catch {
    label.textContent = "Select to copy";
    window.getSelection().selectAllChildren(code);
  }
};
dialog.querySelector("#close").onclick = () => dialog.close();

async function loadCatalog() {
  retry.hidden = true;
  status.textContent = "Loading widgets…";
  try {
    const cards = document.createDocumentFragment();
    const query = new URLSearchParams({ limit: 50 });
    let cursor;
    do {
      if (cursor) query.set("cursor", cursor);
      const page = JSON.parse(await read("/v1/programs?" + query));
      for (const item of page.items) cards.append(card(item));
      cursor = page.nextCursor;
    } while (cursor);
    status.hidden = cards.childElementCount > 0;
    status.textContent = "No widgets available yet.";
    catalog.replaceChildren(cards);
  } catch {
    status.textContent = "Couldn’t load the library. Check your connection and try again.";
    retry.hidden = false;
  }
}

retry.onclick = loadCatalog;
loadCatalog();
