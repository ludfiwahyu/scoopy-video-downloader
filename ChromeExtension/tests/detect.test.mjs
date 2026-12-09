import { test } from "node:test";
import assert from "node:assert/strict";
import { classify, isSegment, displayName, scoopyURL } from "../detect.js";

test("embedded players are detected as sub-frames", () => {
  assert.deepEqual(classify({ url: "https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ?rel=0", type: "sub_frame" }), { kind: "embed", label: "YouTube" });
  assert.deepEqual(classify({ url: "https://player.vimeo.com/video/76979871?h=abc", type: "sub_frame" }), { kind: "embed", label: "Vimeo" });
  assert.deepEqual(classify({ url: "https://iframe.mediadelivery.net/embed/123/0b1c2d3e-aaaa-bbbb-cccc-0123456789ab", type: "sub_frame" }), { kind: "embed", label: "Bunny" });
  assert.equal(classify({ url: "https://ads.example.com/frame", type: "sub_frame" }), null);
});

test("manifests and files are detected by extension or content type", () => {
  assert.deepEqual(classify({ url: "https://cdn.example.com/v/master.m3u8?token=1", type: "xmlhttprequest" }), { kind: "media", label: "HLS" });
  assert.deepEqual(classify({ url: "https://cdn.example.com/v/manifest.mpd", type: "xmlhttprequest" }), { kind: "media", label: "DASH" });
  assert.deepEqual(classify({ url: "https://cdn.example.com/files/talk.mp4", type: "media" }), { kind: "media", label: "MP4" });
  assert.deepEqual(classify({
    url: "https://api.example.com/stream?id=7", type: "xmlhttprequest",
    responseHeaders: [{ name: "Content-Type", value: "application/vnd.apple.mpegurl" }]
  }), { kind: "media", label: "HLS" });
  assert.equal(classify({ url: "https://api.example.com/lessons/3", type: "xmlhttprequest", responseHeaders: [{ name: "content-type", value: "application/json" }] }), null);
});

test("stream pieces and site internals are ignored", () => {
  assert.equal(isSegment("https://cdn.example.com/v/segment12.ts"), true);
  assert.equal(isSegment("https://cdn.example.com/v/chunk-3.m4s"), true);
  assert.equal(isSegment("https://rr1---sn.googlevideo.com/videoplayback?id=1"), true);
  assert.equal(isSegment("https://cdn.example.com/v/movie.mp4?range=0-1000"), true);
  assert.equal(isSegment("https://cdn.example.com/v/movie.mp4"), false);
  assert.equal(classify({ url: "https://cdn.example.com/v/seg-001.ts", type: "media" }), null);
  assert.equal(classify({ url: "https://example.com/watch", type: "main_frame" }), null);
});

test("names and scoopy links", () => {
  assert.equal(displayName("https://cdn.example.com/courses/promise%201/master.m3u8"), "master");
  const link = scoopyURL({ url: "https://cdn.example.com/a.m3u8?x=1&y=2", referer: "https://student.example.com/m/3", cookies: "a=1; b=2" });
  assert.ok(link.startsWith("scoopy://add?url=https%3A%2F%2Fcdn.example.com%2Fa.m3u8%3Fx%3D1%26y%3D2"));
  assert.ok(link.includes("cookies=a%3D1%3B%20b%3D2"), "spaces must be %20, never +");
  assert.ok(!link.includes("postprocessing"));
});
