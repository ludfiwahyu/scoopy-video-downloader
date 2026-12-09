// Lists what the background worker detected in the current tab.

const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
const list = document.getElementById("list");
const empty = document.getElementById("empty");
const subtitle = document.getElementById("subtitle");

function hostOf(url) {
  try { return new URL(url).hostname.replace(/^www\./, ""); } catch { return ""; }
}

async function send(item, button) {
  button.disabled = true;
  button.textContent = "Sent";
  await chrome.runtime.sendMessage({ action: "send", tabId: tab.id, item });
  setTimeout(() => window.close(), 400);
}

function row(item) {
  const li = document.createElement("li");
  const info = document.createElement("div");
  info.className = "info";

  const name = document.createElement("div");
  name.className = "name";
  name.textContent = item.name;
  name.title = item.url;

  const meta = document.createElement("div");
  meta.className = "meta";
  const chip = document.createElement("span");
  chip.className = item.kind === "embed" ? "chip embed" : "chip";
  chip.textContent = item.label;
  const host = document.createElement("span");
  host.className = "host";
  host.textContent = hostOf(item.url);
  meta.append(chip, host);
  info.append(name, meta);

  const button = document.createElement("button");
  button.textContent = "Download";
  button.setAttribute("aria-label", `Download ${item.name}`);
  button.addEventListener("click", () => send(item, button));

  li.append(info, button);
  return li;
}

const { items = [] } = tab ? await chrome.runtime.sendMessage({ action: "list", tabId: tab.id }) : {};
// Embedded players first: Scoopy finds their original video with every quality.
items.sort((a, b) => (a.kind === "embed" ? 0 : 1) - (b.kind === "embed" ? 0 : 1) || b.seenAt - a.seenAt);
items.forEach(item => list.append(row(item)));
empty.hidden = items.length > 0;
list.hidden = items.length === 0;
subtitle.textContent = items.length > 0
  ? `${items.length} found on ${hostOf(tab.url)}`
  : "Play the video, and it appears here.";

document.getElementById("send-page").addEventListener("click", event => {
  send({ url: tab.url, page: tab.url, kind: "page", name: tab.title }, event.currentTarget);
});
