// Decides whether a network request the page made is a video worth offering.
// Pure functions only, so they can be tested with `node --test`.

const EMBED_PLAYERS = [
  { name: "YouTube", pattern: /^https?:\/\/(www\.)?youtube(-nocookie)?\.com\/embed\/[A-Za-z0-9_-]{11}/i },
  { name: "Vimeo", pattern: /^https?:\/\/player\.vimeo\.com\/video\/\d+/i },
  { name: "Bunny", pattern: /^https?:\/\/(iframe|player)\.mediadelivery\.net\/(embed|play)\//i },
  { name: "Wistia", pattern: /^https?:\/\/fast\.wistia\.(net|com)\/embed\//i },
  { name: "Cloudflare", pattern: /^https?:\/\/(iframe\.videodelivery\.net|customer-[a-z0-9]+\.cloudflarestream\.com)\//i },
  { name: "Dailymotion", pattern: /^https?:\/\/(www\.|geo\.)?dailymotion\.com\/(embed|player)/i },
  { name: "Loom", pattern: /^https?:\/\/(www\.)?loom\.com\/embed\//i },
  { name: "JW Player", pattern: /^https?:\/\/(cdn\.jwplayer\.com|content\.jwplatform\.com)\/players\//i },
  { name: "Twitch", pattern: /^https?:\/\/(player|clips)\.twitch\.tv\//i },
  { name: "Streamable", pattern: /^https?:\/\/streamable\.com\/[eo]\//i }
];

const MEDIA_EXTENSIONS = {
  m3u8: "HLS", mpd: "DASH", mp4: "MP4", m4v: "MP4", webm: "WebM", mov: "MOV", m4a: "M4A", mp3: "MP3"
};

const MEDIA_TYPES = [
  { pattern: /^application\/(vnd\.apple\.mpegurl|x-mpegurl)/i, label: "HLS" },
  { pattern: /^application\/dash\+xml/i, label: "DASH" },
  { pattern: /^video\/mp4/i, label: "MP4" },
  { pattern: /^video\/webm/i, label: "WebM" },
  { pattern: /^video\/quicktime/i, label: "MOV" },
  { pattern: /^audio\/(mp4|x-m4a)/i, label: "M4A" },
  { pattern: /^audio\/mpeg/i, label: "MP3" }
];

/** Pieces of a stream rather than a whole file or manifest. */
export function isSegment(url) {
  let parsed;
  try { parsed = new URL(url); } catch { return true; }
  const path = parsed.pathname.toLowerCase();
  const name = path.split("/").pop() || "";
  if (/\.(ts|m4s|aac|cmfv|cmfa|vtt|webvtt)$/.test(name)) { return true; }
  if (/^(seg|segment|chunk|frag|fragment|part)[-_]?\d+/.test(name)) { return true; }
  // Streaming internals of big sites: the embed itself is what we offer.
  if (/\/videoplayback/.test(path) || /googlevideo\.com$/.test(parsed.hostname)) { return true; }
  // Byte-range requests for progressive files are the same file over and over.
  if (parsed.searchParams.has("range") || parsed.searchParams.has("bytestart")) { return true; }
  return false;
}

function embedName(url) {
  const player = EMBED_PLAYERS.find(({ pattern }) => pattern.test(url));
  return player ? player.name : null;
}

function header(headers, name) {
  const found = (headers || []).find(h => h.name && h.name.toLowerCase() === name);
  return found ? found.value || "" : "";
}

/**
 * Classifies a request seen by chrome.webRequest.
 * Returns { kind: "embed" | "media", label } or null when it isn't interesting.
 */
export function classify({ url, type, responseHeaders }) {
  if (!url || !/^https?:/i.test(url)) { return null; }

  // Embedded players load as sub-frames.
  if (type === "sub_frame") {
    const name = embedName(url);
    return name ? { kind: "embed", label: name } : null;
  }
  if (type === "main_frame" || type === "image" || type === "stylesheet" || type === "font") { return null; }
  if (isSegment(url)) { return null; }

  const extension = (new URL(url).pathname.split(".").pop() || "").toLowerCase();
  if (MEDIA_EXTENSIONS[extension]) {
    return { kind: "media", label: MEDIA_EXTENSIONS[extension] };
  }

  const contentType = header(responseHeaders, "content-type");
  const media = MEDIA_TYPES.find(({ pattern }) => pattern.test(contentType));
  return media ? { kind: "media", label: media.label } : null;
}

/** A readable name for a detected URL. */
export function displayName(url) {
  try {
    const parsed = new URL(url);
    const last = decodeURIComponent(parsed.pathname.split("/").filter(Boolean).pop() || parsed.hostname);
    return last.replace(/\.(m3u8|mpd|mp4|m4v|webm|mov|m4a|mp3)$/i, "") || parsed.hostname;
  } catch {
    return url;
  }
}

/** The scoopy:// link that hands a video to the app. */
export function scoopyURL({ url, referer, cookies, postprocessing }) {
  // encodeURIComponent, not URLSearchParams: the app reads "+" literally, not as a space.
  const parts = [["url", url], ["referer", referer], ["cookies", cookies], ["postprocessing", postprocessing]]
    .filter(([, value]) => value)
    .map(([key, value]) => `${key}=${encodeURIComponent(value)}`);
  return `scoopy://add?${parts.join("&")}`;
}
