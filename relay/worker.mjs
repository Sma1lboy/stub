// POST /feedback {text, screenshot?, version, os} → an issue on REPO labelled `feedback`.
// The screenshot is committed to ASSET_BRANCH and linked from the issue, so the repo must be public for it to render.
// Secrets: GITHUB_TOKEN (fine-grained, this repo only: Issues RW + Contents RW).
const MAX_TEXT = 5000;
const MAX_B64 = 7_000_000; // ≈ 5 MB of PNG

const json = (body, status) => Response.json(body, { status });
const clip = (v, n) => (typeof v === "string" ? v.slice(0, n) : "?");

export default {
  async fetch(req, env) {
    if (req.method !== "POST" || new URL(req.url).pathname !== "/feedback") return json({ error: "not found" }, 404);
    if (env.LIMIT) {
      const { success } = await env.LIMIT.limit({ key: req.headers.get("cf-connecting-ip") ?? "?" });
      if (!success) return json({ error: "too many requests" }, 429);
    }
    let p;
    try { p = await req.json(); } catch { return json({ error: "bad json" }, 400); }
    // Zero-width space after @ so feedback can't ping people.
    const text = typeof p?.text === "string" ? p.text.trim().replaceAll("@", "@​") : "";
    if (!text || text.length > MAX_TEXT) return json({ error: "text must be 1-5000 chars" }, 400);

    const gh = (path, method, body) => fetch(`https://api.github.com/repos/${env.REPO}${path}`, {
      method, body: JSON.stringify(body),
      headers: { authorization: `Bearer ${env.GITHUB_TOKEN}`, accept: "application/vnd.github+json", "user-agent": "stub-feedback-relay" },
    });

    let image = "";
    if (p.screenshot != null) {
      if (typeof p.screenshot !== "string" || p.screenshot.length > MAX_B64) return json({ error: "screenshot too large" }, 413);
      if (!p.screenshot.startsWith("iVBORw0KGgo")) return json({ error: "screenshot must be a PNG" }, 400);
      const name = `${new Date().toISOString().slice(0, 10)}/${crypto.randomUUID()}.png`;
      const r = await gh(`/contents/${name}`, "PUT", { message: "feedback screenshot", content: p.screenshot, branch: env.ASSET_BRANCH });
      if (!r.ok) return json({ error: `upload failed (${r.status})` }, 502);
      image = `\n\n![screenshot](https://raw.githubusercontent.com/${env.REPO}/${env.ASSET_BRANCH}/${name})`;
    }

    const title = text.split("\n")[0].slice(0, 80);
    const body = `${text}${image}\n\n---\nStub ${clip(p.version, 40)} · macOS ${clip(p.os, 80)} · sent from the app`;
    const r = await gh("/issues", "POST", { title, body, labels: ["feedback"] });
    if (!r.ok) return json({ error: `issue failed (${r.status})` }, 502);
    return json({ url: (await r.json()).html_url }, 201);
  },
};
