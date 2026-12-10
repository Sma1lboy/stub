// POST /feedback {text, screenshot?, version, os} → saved in KV, then an issue on REPO labelled `feedback`.
// Every report lands in KV first (fb:<id> = JSON, shot:<id> = PNG), so nothing is lost if GitHub is down
// or GITHUB_TOKEN isn't set: the reply is then 202 {id} instead of 201 {id, url}.
// GET /shot/<id>.png serves the screenshot the issue links to.
// Secrets: GITHUB_TOKEN (fine-grained, this repo only: Issues RW). Bindings: FEEDBACK (KV), LIMIT (rate limit).
const MAX_TEXT = 5000;
const MAX_B64 = 7_000_000; // ≈ 5 MB of PNG

const json = (body, status) => Response.json(body, { status });
const clip = (v, n) => (typeof v === "string" ? v.slice(0, n) : "?");
const fromB64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    const shot = url.pathname.match(/^\/shot\/([\w-]+)\.png$/);
    if (req.method === "GET" && shot) {
      const png = await env.FEEDBACK.get(`shot:${shot[1]}`, "arrayBuffer");
      return png ? new Response(png, { headers: { "content-type": "image/png", "cache-control": "public, max-age=31536000, immutable" } })
        : json({ error: "not found" }, 404);
    }
    if (req.method !== "POST" || url.pathname !== "/feedback") return json({ error: "not found" }, 404);
    if (env.LIMIT) {
      const { success } = await env.LIMIT.limit({ key: req.headers.get("cf-connecting-ip") ?? "?" });
      if (!success) return json({ error: "too many requests" }, 429);
    }
    let p;
    try { p = await req.json(); } catch { return json({ error: "bad json" }, 400); }
    // Zero-width space after @ so feedback can't ping people.
    const text = typeof p?.text === "string" ? p.text.trim().replaceAll("@", "@​") : "";
    if (!text || text.length > MAX_TEXT) return json({ error: "text must be 1-5000 chars" }, 400);
    if (p.screenshot != null) {
      if (typeof p.screenshot !== "string" || p.screenshot.length > MAX_B64) return json({ error: "screenshot too large" }, 413);
      if (!p.screenshot.startsWith("iVBORw0KGgo")) return json({ error: "screenshot must be a PNG" }, 400);
    }

    // Sortable id: date first, so `wrangler kv key list --prefix fb:2026-12` reads like a log.
    const id = `${new Date().toISOString().slice(0, 19).replaceAll(":", "")}-${crypto.randomUUID().slice(0, 8)}`;
    const record = { id, text, version: clip(p.version, 40), os: clip(p.os, 80), at: new Date().toISOString(), shot: !!p.screenshot };
    if (p.screenshot) await env.FEEDBACK.put(`shot:${id}`, fromB64(p.screenshot));
    await env.FEEDBACK.put(`fb:${id}`, JSON.stringify(record));

    if (!env.GITHUB_TOKEN) return json({ id }, 202);
    const image = p.screenshot ? `\n\n![screenshot](${url.origin}/shot/${id}.png)` : "";
    const body = `${text}${image}\n\n---\nStub ${record.version} · macOS ${record.os} · sent from the app · \`${id}\``;
    const r = await fetch(`https://api.github.com/repos/${env.REPO}/issues`, {
      method: "POST",
      body: JSON.stringify({ title: text.split("\n")[0].slice(0, 80), body, labels: ["feedback"] }),
      headers: { authorization: `Bearer ${env.GITHUB_TOKEN}`, accept: "application/vnd.github+json", "user-agent": "stub-feedback-relay" },
    });
    if (!r.ok) return json({ id }, 202); // kept in KV; file it by hand later
    const issue = (await r.json()).html_url;
    await env.FEEDBACK.put(`fb:${id}`, JSON.stringify({ ...record, issue }));
    return json({ id, url: issue }, 201);
  },
};
