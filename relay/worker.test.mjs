// node --test relay/worker.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import worker from "./worker.mjs";

function kv() {
  const m = new Map();
  return { m, put: async (k, v) => void m.set(k, v), get: async (k) => m.get(k) ?? null };
}
const mkEnv = (extra = {}) => ({ REPO: "o/stub", GITHUB_TOKEN: "t", FEEDBACK: kv(), ...extra });
const post = (body) => new Request("https://relay.test/feedback", { method: "POST", body: JSON.stringify(body) });
const PNG = "iVBORw0KGgoAAAA=";

function mockGitHub(status = 201) {
  const calls = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url, body: JSON.parse(init.body), auth: init.headers.authorization });
    return Response.json({ html_url: "https://github.com/o/stub/issues/3" }, { status });
  };
  return calls;
}

test("stores the report and screenshot in KV, then opens a labelled issue linking the screenshot", async () => {
  const calls = mockGitHub(), env = mkEnv();
  const res = await worker.fetch(post({ text: "Tear is stuck\n@someone look", screenshot: PNG, version: "1.0.0 (1)", os: "15.5" }), env);
  assert.equal(res.status, 201);
  const { id, url } = await res.json();
  assert.equal(url, "https://github.com/o/stub/issues/3");
  const saved = JSON.parse(env.FEEDBACK.m.get(`fb:${id}`));
  assert.equal(saved.issue, url);
  assert.ok(saved.text.includes("@​someone"), "mentions are defused");
  const [issue] = calls;
  assert.equal(issue.url, "https://api.github.com/repos/o/stub/issues");
  assert.equal(issue.auth, "Bearer t");
  assert.equal(issue.body.title, "Tear is stuck");
  assert.deepEqual(issue.body.labels, ["feedback"]);
  assert.ok(issue.body.body.includes(`https://relay.test/shot/${id}.png`));
  assert.ok(issue.body.body.includes("Stub 1.0.0 (1) · macOS 15.5"));

  const img = await worker.fetch(new Request(`https://relay.test/shot/${id}.png`), env);
  assert.equal(img.status, 200);
  assert.equal(img.headers.get("content-type"), "image/png");
  assert.equal((await worker.fetch(new Request("https://relay.test/shot/nope.png"), env)).status, 404);
});

test("rejects bad input before storing or touching GitHub", async () => {
  const calls = mockGitHub(), env = mkEnv();
  assert.equal((await worker.fetch(post({ text: "   " }), env)).status, 400);
  assert.equal((await worker.fetch(post({ text: "x", screenshot: "R0lGODlh" }), env)).status, 400);
  assert.equal((await worker.fetch(post({ text: "x", screenshot: "iVBORw0KGgo" + "A".repeat(7_000_000) }), env)).status, 413);
  assert.equal((await worker.fetch(new Request("https://relay.test/feedback"), env)).status, 404);
  const limited = { ...env, LIMIT: { limit: async () => ({ success: false }) } };
  assert.equal((await worker.fetch(post({ text: "x" }), limited)).status, 429);
  assert.equal(calls.length, 0);
  assert.equal(env.FEEDBACK.m.size, 0);
});

test("GitHub down or no token: still saved, answered 202 without an issue url", async () => {
  mockGitHub(403);
  for (const env of [mkEnv(), mkEnv({ GITHUB_TOKEN: undefined })]) {
    const res = await worker.fetch(post({ text: "x" }), env);
    assert.equal(res.status, 202);
    const { id, url } = await res.json();
    assert.equal(url, undefined);
    assert.equal(JSON.parse(env.FEEDBACK.m.get(`fb:${id}`)).text, "x");
  }
});
