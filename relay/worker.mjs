// Feedback inbox on Cloudflare KV. Nothing is public and nothing goes to GitHub.
//   POST /feedback {text, screenshot?, version, os}  → 202 {id}; stored as fb:<id> (JSON) + shot:<id> (PNG)
//   GET  /feedback?after=<id>   (Bearer READ_TOKEN)  → {items: [...]} oldest first, for polling with a cursor
//   GET  /shot/<id>.png         (Bearer READ_TOKEN)  → the screenshot
// Ids start with the UTC time, so they sort in arrival order and `after` is the poller's cursor.
// Secrets: READ_TOKEN. Bindings: FEEDBACK (KV), LIMIT (rate limit).
const MAX_TEXT = 5000;
const MAX_B64 = 7_000_000; // ≈ 5 MB of PNG
const PAGE = 100;

const json = (body, status = 200) => Response.json(body, { status });
const clip = (v, n) => (typeof v === "string" ? v.slice(0, n) : "?");
const fromB64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const authed = (req, env) => !!env.READ_TOKEN && req.headers.get("authorization") === `Bearer ${env.READ_TOKEN}`;

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    if (req.method === "GET") {
      if (!authed(req, env)) return json({ error: "not found" }, 404);
      const shot = url.pathname.match(/^\/shot\/([\w-]+)\.png$/);
      if (shot) {
        const png = await env.FEEDBACK.get(`shot:${shot[1]}`, "arrayBuffer");
        return png ? new Response(png, { headers: { "content-type": "image/png" } }) : json({ error: "not found" }, 404);
      }
      if (url.pathname !== "/feedback") return json({ error: "not found" }, 404);
      const after = url.searchParams.get("after") ?? "";
      // ponytail: KV list has no "start after"; filter client-side. Fine until thousands of reports, then use D1.
      const { keys } = await env.FEEDBACK.list({ prefix: "fb:" });
      const ids = keys.map((k) => k.name.slice(3)).filter((id) => id > after).sort().slice(0, PAGE);
      const items = await Promise.all(ids.map(async (id) => JSON.parse(await env.FEEDBACK.get(`fb:${id}`))));
      return json({ items });
    }
    if (req.method !== "POST" || url.pathname !== "/feedback") return json({ error: "not found" }, 404);
    if (env.LIMIT) {
      const { success } = await env.LIMIT.limit({ key: req.headers.get("cf-connecting-ip") ?? "?" });
      if (!success) return json({ error: "too many requests" }, 429);
    }
    let p;
    try { p = await req.json(); } catch { return json({ error: "bad json" }, 400); }
    const text = typeof p?.text === "string" ? p.text.trim() : "";
    if (!text || text.length > MAX_TEXT) return json({ error: "text must be 1-5000 chars" }, 400);
    if (p.screenshot != null) {
      if (typeof p.screenshot !== "string" || p.screenshot.length > MAX_B64) return json({ error: "screenshot too large" }, 413);
      if (!p.screenshot.startsWith("iVBORw0KGgo")) return json({ error: "screenshot must be a PNG" }, 400);
    }
    const id = `${new Date().toISOString().slice(0, 19).replaceAll(":", "")}-${crypto.randomUUID().slice(0, 8)}`;
    if (p.screenshot) await env.FEEDBACK.put(`shot:${id}`, fromB64(p.screenshot));
    await env.FEEDBACK.put(`fb:${id}`, JSON.stringify({
      id, text, version: clip(p.version, 40), os: clip(p.os, 80), at: new Date().toISOString(), shot: !!p.screenshot,
    }));
    return json({ id }, 202);
  },
};
