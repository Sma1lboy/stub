// node --test relay/worker.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import worker from "./worker.mjs";

function kv() {
  const m = new Map();
  return {
    m,
    put: async (k, v) => void m.set(k, v),
    get: async (k) => m.get(k) ?? null,
    list: async ({ prefix }) => ({ keys: [...m.keys()].filter((k) => k.startsWith(prefix)).map((name) => ({ name })) }),
  };
}
const mkEnv = (extra = {}) => ({ READ_TOKEN: "r", FEEDBACK: kv(), ...extra });
const post = (body) => new Request("https://relay.test/feedback", { method: "POST", body: JSON.stringify(body) });
const get = (path, token = "r") => new Request(`https://relay.test${path}`, { headers: token ? { authorization: `Bearer ${token}` } : {} });
const PNG = "iVBORw0KGgoAAAA=";

test("a report is stored and can be polled with a cursor, screenshot included", async () => {
  const env = mkEnv();
  const a = await (await worker.fetch(post({ text: "Tear is stuck", screenshot: PNG, version: "1.0.2 (9)", os: "15.5" }), env)).json();
  const b = await (await worker.fetch(post({ text: "second" }), env)).json();
  const [ida, idb] = [a.id, b.id].sort();

  const all = await (await worker.fetch(get("/feedback"), env)).json();
  assert.deepEqual(all.items.map((i) => i.id), [ida, idb]);
  const after = await (await worker.fetch(get(`/feedback?after=${ida}`), env)).json();
  assert.deepEqual(after.items.map((i) => i.id), [idb]);

  const img = await worker.fetch(get(`/shot/${a.id}.png`), env);
  assert.equal(img.status, 200);
  assert.equal(img.headers.get("content-type"), "image/png");
});

test("reading needs the token; nothing is public", async () => {
  const env = mkEnv();
  const { id } = await (await worker.fetch(post({ text: "x", screenshot: PNG }), env)).json();
  for (const t of [null, "wrong"]) {
    assert.equal((await worker.fetch(get("/feedback", t), env)).status, 404);
    assert.equal((await worker.fetch(get(`/shot/${id}.png`, t), env)).status, 404);
  }
  assert.equal((await worker.fetch(get("/feedback"), mkEnv({ READ_TOKEN: undefined }))).status, 404, "no token configured = closed");
});

test("rejects bad input before storing", async () => {
  const env = mkEnv();
  assert.equal((await worker.fetch(post({ text: "   " }), env)).status, 400);
  assert.equal((await worker.fetch(post({ text: "x", screenshot: "R0lGODlh" }), env)).status, 400);
  assert.equal((await worker.fetch(post({ text: "x", screenshot: "iVBORw0KGgo" + "A".repeat(7_000_000) }), env)).status, 413);
  const limited = { ...env, LIMIT: { limit: async () => ({ success: false }) } };
  assert.equal((await worker.fetch(post({ text: "x" }), limited)).status, 429);
  assert.equal(env.FEEDBACK.m.size, 0);
});
