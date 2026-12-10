// node --test relay/worker.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import worker from "./worker.mjs";

const env = { REPO: "o/stub", ASSET_BRANCH: "assets", GITHUB_TOKEN: "t" };
const post = (body) => new Request("https://relay.test/feedback", { method: "POST", body: JSON.stringify(body) });

function mockGitHub(status = 201) {
  const calls = [];
  globalThis.fetch = async (url, init) => {
    calls.push({ url, method: init.method, body: JSON.parse(init.body), auth: init.headers.authorization });
    return Response.json({ html_url: "https://github.com/o/stub/issues/3" }, { status });
  };
  return calls;
}

test("uploads the screenshot, then opens a labelled issue that links it", async () => {
  const calls = mockGitHub();
  const res = await worker.fetch(post({ text: "Tear is stuck\n@someone look", screenshot: "iVBORw0KGgoAAAA", version: "1.0.0 (1)", os: "15.5" }), env);
  assert.equal(res.status, 201);
  assert.deepEqual(await res.json(), { url: "https://github.com/o/stub/issues/3" });
  const [up, issue] = calls;
  assert.match(up.url, /^https:\/\/api\.github\.com\/repos\/o\/stub\/contents\/\d{4}-\d\d-\d\d\/.+\.png$/);
  assert.equal(up.body.branch, "assets");
  assert.equal(up.auth, "Bearer t");
  assert.equal(issue.url, "https://api.github.com/repos/o/stub/issues");
  assert.equal(issue.body.title, "Tear is stuck");
  assert.deepEqual(issue.body.labels, ["feedback"]);
  assert.ok(issue.body.body.includes("https://raw.githubusercontent.com/o/stub/assets/"));
  assert.ok(issue.body.body.includes("@​someone"), "mentions are defused");
  assert.ok(issue.body.body.includes("Stub 1.0.0 (1) · macOS 15.5"));
});

test("rejects bad input before touching GitHub", async () => {
  const calls = mockGitHub();
  assert.equal((await worker.fetch(post({ text: "   " }), env)).status, 400);
  assert.equal((await worker.fetch(post({ text: "x", screenshot: "R0lGODlh" }), env)).status, 400);
  assert.equal((await worker.fetch(post({ text: "x", screenshot: "iVBORw0KGgo" + "A".repeat(7_000_000) }), env)).status, 413);
  assert.equal((await worker.fetch(new Request("https://relay.test/feedback"), env)).status, 404);
  const limited = { ...env, LIMIT: { limit: async () => ({ success: false }) } };
  assert.equal((await worker.fetch(post({ text: "x" }), limited)).status, 429);
  assert.equal(calls.length, 0);
});

test("a GitHub failure is a 502, not a fake success", async () => {
  mockGitHub(403);
  assert.equal((await worker.fetch(post({ text: "x" }), env)).status, 502);
});
