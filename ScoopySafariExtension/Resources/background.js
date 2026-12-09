// Scoopy Video for Safari: forwards links to the native app. Media detection happens in the app.

const APPLICATION_ID = "com.ludfiwahyu.ScoopyVideo";

/** Reads document.cookie from a tab so the app can request media the way the page would. */
async function cookiesFor(tabId) {
  if (tabId === undefined || tabId < 0) { return ""; }
  try {
    const [result] = await browser.scripting.executeScript({
      target: { tabId },
      func: () => document.cookie
    });
    return (result && result.result) || "";
  } catch (error) {
    return "";
  }
}

async function send(url, { tab, referer, postprocessing } = {}) {
  if (!url || !/^https?:/i.test(url)) { return; }
  const message = {
    action: "add",
    url,
    referer: referer || (tab && tab.url !== url ? tab.url : undefined),
    cookies: await cookiesFor(tab && tab.id),
    postprocessing
  };
  try {
    await browser.runtime.sendNativeMessage(APPLICATION_ID, message);
  } catch (error) {
    console.error("Scoopy Video: could not reach the app", error);
  }
}

function createMenus() {
  browser.contextMenus.removeAll(() => {
    browser.contextMenus.create({ id: "scoopy-link", title: browser.i18n.getMessage("menu_download_link"), contexts: ["link"] });
    browser.contextMenus.create({ id: "scoopy-link-audio", title: browser.i18n.getMessage("menu_download_link_audio"), contexts: ["link"] });
    browser.contextMenus.create({ id: "scoopy-page", title: browser.i18n.getMessage("menu_download_page"), contexts: ["page", "video", "audio"] });
    browser.contextMenus.create({ id: "scoopy-page-audio", title: browser.i18n.getMessage("menu_download_page_audio"), contexts: ["page", "video", "audio"] });
  });
}

browser.runtime.onInstalled.addListener(createMenus);
browser.runtime.onStartup.addListener(createMenus);

browser.contextMenus.onClicked.addListener((info, tab) => {
  switch (info.menuItemId) {
    case "scoopy-link":
      send(info.linkUrl, { tab, referer: info.pageUrl });
      break;
    case "scoopy-link-audio":
      send(info.linkUrl, { tab, referer: info.pageUrl, postprocessing: "audio" });
      break;
    case "scoopy-page":
      send(info.pageUrl, { tab });
      break;
    case "scoopy-page-audio":
      send(info.pageUrl, { tab, postprocessing: "audio" });
      break;
  }
});

browser.action.onClicked.addListener(tab => send(tab.url, { tab }));

browser.commands.onCommand.addListener(async command => {
  if (command !== "send-current-tab") { return; }
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  if (tab) { send(tab.url, { tab }); }
});
