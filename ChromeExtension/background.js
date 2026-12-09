// Scoopy Video for Chrome: notices the videos a tab plays (embedded players, HLS/DASH manifests,
// media files) and hands the chosen one to the Scoopy app. Everything happens inside the
// person's own browser session; nothing is bypassed.

import { classify, displayName, scoopyURL } from "./detect.js";

const MAX_ITEMS_PER_TAB = 30;
const key = tabId => `tab-${tabId}`;

// MV3 service workers stop when idle, so detections live in session storage.
async function itemsFor(tabId) {
  const stored = await chrome.storage.session.get(key(tabId));
  return stored[key(tabId)] || [];
}

async function remember(tabId, item) {
  const items = await itemsFor(tabId);
  if (items.some(existing => existing.url === item.url)) { return; }
  items.unshift(item);
  await chrome.storage.session.set({ [key(tabId)]: items.slice(0, MAX_ITEMS_PER_TAB) });
  await updateBadge(tabId, items.length);
}

async function updateBadge(tabId, count) {
  await chrome.action.setBadgeBackgroundColor({ tabId, color: "#BE2D45" });
  await chrome.action.setBadgeText({ tabId, text: count > 0 ? String(Math.min(count, 99)) : "" });
}

async function record(details) {
  if (details.tabId < 0) { return; }
  const match = classify(details);
  if (!match) { return; }
  let page = details.initiator || "";
  let title = "";
  try {
    const tab = await chrome.tabs.get(details.tabId);
    page = tab.url || page;
    title = tab.title || "";
  } catch { /* tab already closed */ }
  await remember(details.tabId, {
    url: details.url,
    kind: match.kind,
    label: match.label,
    name: match.kind === "embed" ? (title || match.label) : displayName(details.url),
    page,
    seenAt: Date.now()
  });
}

// Embedded players and URL-recognisable media.
chrome.webRequest.onBeforeRequest.addListener(
  details => { record(details); },
  { urls: ["<all_urls>"], types: ["sub_frame", "media", "xmlhttprequest", "other"] }
);

// Media recognisable only by its Content-Type.
chrome.webRequest.onHeadersReceived.addListener(
  details => { record(details); },
  { urls: ["<all_urls>"], types: ["media", "xmlhttprequest", "other"] },
  ["responseHeaders"]
);

// A full page load starts a fresh list. (Single-page apps keep theirs, newest first.)
chrome.webNavigation?.onCommitted.addListener(async ({ tabId, frameId }) => {
  if (frameId !== 0) { return; }
  await chrome.storage.session.remove(key(tabId));
  await updateBadge(tabId, 0);
});

chrome.tabs.onRemoved.addListener(tabId => { chrome.storage.session.remove(key(tabId)); });

// MARK: - Handing over to the app

/** Cookies for the video's own domain, so protected manifests load like in the browser. */
async function cookieHeader(url) {
  try {
    const cookies = await chrome.cookies.getAll({ url });
    return cookies.map(cookie => `${cookie.name}=${cookie.value}`).join("; ");
  } catch {
    return "";
  }
}

async function sendToScoopy({ url, page, postprocessing }, tabId) {
  const link = scoopyURL({ url, referer: page, cookies: await cookieHeader(url), postprocessing });
  // Navigating to a custom scheme opens the app without leaving the page.
  await chrome.tabs.update(tabId, { url: link });
}

chrome.runtime.onMessage.addListener((message, _sender, reply) => {
  (async () => {
    if (message.action === "list") {
      reply({ items: await itemsFor(message.tabId) });
    } else if (message.action === "send") {
      await sendToScoopy(message.item, message.tabId);
      reply({ ok: true });
    }
  })();
  return true; // keeps `reply` alive for the async work
});

// MARK: - Context menu

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({ id: "scoopy-link", title: "Download Link with Scoopy", contexts: ["link"] });
    chrome.contextMenus.create({ id: "scoopy-media", title: "Download Video with Scoopy", contexts: ["video", "audio"] });
    chrome.contextMenus.create({ id: "scoopy-page", title: "Download Video on This Page with Scoopy", contexts: ["page"] });
  });
});

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (!tab || tab.id === undefined) { return; }
  const url = info.menuItemId === "scoopy-link" ? info.linkUrl
    : info.menuItemId === "scoopy-media" && info.srcUrl && !info.srcUrl.startsWith("blob:") ? info.srcUrl
    : info.pageUrl;
  sendToScoopy({ url, page: info.pageUrl }, tab.id);
});
