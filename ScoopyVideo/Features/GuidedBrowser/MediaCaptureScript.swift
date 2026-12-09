import Foundation

/// JavaScript injected into every frame of the Guided Browser. It reports URLs of media the page
/// loads (via `fetch`, `XMLHttpRequest`, `<video>`/`<audio>` elements and resource timing) to the
/// `scoopy` message handler. It never modifies requests or page content.
enum MediaCaptureScript {
    static let messageHandlerName = "scoopy"

    static let source = #"""
    (() => {
      if (window.__scoopyCapture) { return; }
      window.__scoopyCapture = true;

      const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.scoopy;
      if (!handler) { return; }

      const mediaPattern = /\.(m3u8|mpd|mp4|m4v|webm|mov|m4a|mp3)(\?|#|$)/i;
      const mediaTypes = /^(video\/|audio\/|application\/(vnd\.apple\.mpegurl|x-mpegurl|dash\+xml))/i;
      const seen = new Set();

      function report(rawURL, contentType, origin) {
        try {
          const url = new URL(rawURL, document.baseURI).href;
          if (!url.startsWith("http") || seen.has(url)) { return; }
          const looksLikeMedia = mediaPattern.test(url) || (contentType && mediaTypes.test(contentType));
          if (!looksLikeMedia) { return; }
          seen.add(url);
          handler.postMessage({ url, contentType: contentType || "", origin, page: location.href, title: document.title });
        } catch (e) {}
      }

      // fetch()
      const originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = function (input, init) {
          const url = typeof input === "string" ? input : (input && input.url);
          return originalFetch.apply(this, arguments).then(response => {
            try { report(url, response.headers.get("content-type"), "fetch"); } catch (e) {}
            return response;
          });
        };
      }

      // XMLHttpRequest
      const originalOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        this.addEventListener("load", () => {
          try { report(url, this.getResponseHeader("content-type"), "xhr"); } catch (e) {}
        });
        return originalOpen.apply(this, arguments);
      };

      // Embedded players (YouTube, Vimeo, Bunny, Wistia, …). The page URL is sent along as the
      // referer, which some private embeds require.
      const embedPattern = /(youtube(-nocookie)?\.com\/embed\/|player\.vimeo\.com\/video\/|iframe\.mediadelivery\.net\/(embed|play)\/|fast\.wistia\.(net|com)\/embed\/|iframe\.videodelivery\.net\/|customer-[a-z0-9]+\.cloudflarestream\.com\/|dailymotion\.com\/embed\/|player\.twitch\.tv\/|cdn\.jwplayer\.com\/players\/|content\.jwplatform\.com\/players\/|loom\.com\/embed\/|streamable\.com\/[eo]\/)/i;
      function scanEmbeds(root) {
        root.querySelectorAll && root.querySelectorAll("iframe[src], iframe[data-src]").forEach(frame => {
          const src = frame.getAttribute("src") || frame.getAttribute("data-src");
          if (!src) { return; }
          try {
            const url = new URL(src, document.baseURI).href;
            if (embedPattern.test(url) && !seen.has(url)) {
              seen.add(url);
              handler.postMessage({ url, contentType: "scoopy/embed", origin: "embed", page: location.href, title: document.title });
            }
          } catch (e) {}
        });
      }

      // <video>, <audio>, <source>
      function scanElements(root) {
        scanEmbeds(root);
        root.querySelectorAll && root.querySelectorAll("video, audio, source").forEach(element => {
          const src = element.currentSrc || element.src;
          if (src && !src.startsWith("blob:")) { report(src, element.type, "element"); }
        });
      }
      document.addEventListener("loadedmetadata", event => {
        const element = event.target;
        if (element && (element.currentSrc || element.src)) { report(element.currentSrc || element.src, "", "element"); }
      }, true);
      new MutationObserver(() => scanElements(document)).observe(document.documentElement, { childList: true, subtree: true });
      document.addEventListener("DOMContentLoaded", () => scanElements(document));

      // Resources loaded by the page itself.
      try {
        new PerformanceObserver(list => {
          list.getEntries().forEach(entry => report(entry.name, "", "resource"));
        }).observe({ type: "resource", buffered: true });
      } catch (e) {}
    })();
    """#
}
