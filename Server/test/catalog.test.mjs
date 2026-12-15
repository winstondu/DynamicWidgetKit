import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { after, before, test } from "node:test";
import { Miniflare } from "miniflare";
import ts from "typescript";

const keys = ["travel", "subway", "counter"];
const fixtures = keys.map(key => {
  const directory = `../Examples/Programs/${key}`;
  const manifest = JSON.parse(readFileSync(`${directory}/program.json`, "utf8"));
  const bundle = {
    ...manifest,
    files: {
      "layout.openui": readFileSync(`${directory}/layout.openui`, "utf8"),
      "actions.js": readFileSync(`${directory}/actions.js`, "utf8"),
      "state.json": JSON.parse(readFileSync(`${directory}/state.json`, "utf8")),
    },
  };
  const bytes = Buffer.from(JSON.stringify(bundle, null, 2) + "\n");
  const digest = createHash("sha256").update(bytes).digest("hex");
  const { files: _, programKey, revision, ...metadata } = bundle;
  const path = `/v1/programs/${key}/revisions/${revision}`;
  const object = `${key}/${revision}/${digest}.json`;
  return { bytes, item: { programKey, revision, digest, ...metadata }, path, object };
});

const worker = new Miniflare({
  modules: true,
  script: ts.transpile(readFileSync("src/index.ts", "utf8"), {
    target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext,
  }),
  compatibilityDate: "2026-03-17",
  d1Databases: ["DB"],
  r2Buckets: ["PROGRAMS"],
});
const get = (path, options) => worker.dispatchFetch("http://localhost" + path, options);

before(async () => {
  execFileSync(process.execPath, ["scripts/seed.mjs", "sql"]);
  const db = await worker.getD1Database("DB");
  const bucket = await worker.getR2Bucket("PROGRAMS");
  const migration = readFileSync("migrations/0001_catalog.sql", "utf8");
  await db.prepare(migration).run();
  const statements = readFileSync(".wrangler/seed.sql", "utf8").trim().split(/;\n/);
  const seed = () => db.batch(statements.map(sql => db.prepare(sql)));
  await seed();
  await seed();
  for (const { bytes, object } of fixtures) await bucket.put(object, new Uint8Array(bytes));
});
after(() => worker.dispose());

test("matches CatalogPage and returns a round trip to page one", async () => {
  const items = fixtures.map(({ item }) => item);
  const first = await (await get("/v1/programs?limit=2")).json();
  assert.ok(first.nextCursor);
  assert.deepEqual(first, {
    items: items.slice(0, 2), previousCursor: null, nextCursor: first.nextCursor, total: 3,
  });
  const second = await (await get("/v1/programs?limit=2&cursor=" + first.nextCursor)).json();
  assert.ok(second.previousCursor);
  assert.deepEqual(second, {
    items: items.slice(2), previousCursor: second.previousCursor, nextCursor: null, total: 3,
  });
  const back = await get("/v1/programs?cursor=" + second.previousCursor);
  assert.deepEqual(await back.json(), first);
  assert.deepEqual((await (await get("/v1/programs?limit=50")).json()).items, items);
});

test("every revision matches the raw fixture and its SHA-256", async () => {
  for (const { bytes, path, item } of fixtures) {
    const response = await get(path);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("etag"), `"${item.digest}"`);
    assert.deepEqual(Buffer.from(await response.arrayBuffer()), bytes);
  }
});

test("Counter revision 3 and Subway revision 5 publish current program state", async () => {
  const subway = fixtures.find(({ item }) => item.programKey === "subway");
  const counter = fixtures.find(({ item }) => item.programKey === "counter");
  assert.ok(subway);
  assert.ok(counter);
  assert.equal(subway.item.revision, 5);
  assert.equal(counter.item.revision, 3);
  const seed = readFileSync(".wrangler/seed.sql", "utf8");
  assert.match(seed, /VALUES \('subway', 5,/);
  assert.ok(seed.includes(`VALUES ('subway', 5, 1, '${subway.item.digest}',`));
  assert.doesNotMatch(seed, /VALUES \('subway', 4,/);
  assert.doesNotMatch(seed, /VALUES \('subway', 3,/);
  assert.doesNotMatch(seed, /VALUES \('subway', 2,/);
  assert.match(seed, /VALUES \('counter', 3,/);
  assert.doesNotMatch(seed, /VALUES \('counter', 2,/);
  assert.doesNotMatch(seed, /DELETE FROM programs/i);

  const response = await get(subway.path);
  const bundle = await response.json();
  assert.deepEqual(Object.keys(bundle.files["state.json"]).sort(), [
    "failed", "groups", "largeColumns", "lines", "mediumGroups", "soon", "station", "updated", "vacation",
  ]);
  assert.ok(bundle.files["layout.openui"].includes("$largeColumns"));
  assert.ok(bundle.files["layout.openui"].includes('Countdown(train.at, "minutes")'));
  assert.ok(bundle.files["layout.openui"].includes(
    'Text(group.heading ? group.heading : group.direction, "headline"'
  ));
  assert.ok(bundle.files["layout.openui"].includes(
    'Text(train.label ? train.label : (train.destination == "" ? group.direction : train.destination), "caption"'
  ));
  assert.ok(bundle.files["layout.openui"].includes(
    "group.largeTrains ? group.largeTrains : group.trains"
  ));
  assert.ok(bundle.files["layout.openui"].includes("@Each($mediumGroups"));
  assert.ok(bundle.files["layout.openui"].includes('mediumBody = Stack(mediumRows, "horizontal", 0, "leading")'));
  assert.ok(bundle.files["layout.openui"].includes('largeBody = Stack(largeGroupViews, "horizontal", 4, "leading")'));
  assert.equal(bundle.files["layout.openui"].split('], "horizontal", 4, "leading"))').length - 1, 2);
  assert.ok(bundle.files["layout.openui"].includes('Spacer()\n    ], "vertical", 8, "trailing")'));
  const largeGroupLayout = bundle.files["layout.openui"].split("largeGroupViews = @Each")[1]?.split("\nheader =")[0] ?? "";
  assert.ok(largeGroupLayout.length > 0);
  assert.ok(!largeGroupLayout.includes("group.divider ? Divider() : null"));
  assert.ok(bundle.files["actions.js"].includes("function shortDestination(value)"));
  assert.ok(bundle.files["actions.js"].includes('["-", "–", " via ", " & "]'));
  assert.ok(bundle.files["actions.js"].includes("/ (?:Blvd|Avs?|Sts?)$/"));
  assert.ok(bundle.files["actions.js"].includes("const largeColumns"));
  assert.match(bundle.files["actions.js"], /const directionId = trip\.directionId/);
  assert.match(bundle.files["actions.js"], /slice\(0, 6\)/);
  assert.match(bundle.files["actions.js"], /const destination = String\(trip\.destination\?\.name \|\| stop\.headsign \|\| ""\)\.trim\(\)/);
  assert.match(bundle.files["actions.js"], /mediumGroups = groups\.map[\s\S]*?label: shortDestination\(train\.destination\)[\s\S]*?heading: shortText[\s\S]*?trains: trains\.slice\(0, 2\)[\s\S]*?largeTrains: trains\.slice\(0, 6\)/);
  assert.match(bundle.files["actions.js"], /const largeColumns = groups\.map\(group => \[\s*group\]\)/);

  const counterResponse = await get(counter.path);
  const counterBundle = await counterResponse.json();
  assert.equal(counterBundle.files["state.json"].count, 0);
});

test("page and revision ETags support revalidation and HEAD", async () => {
  for (const path of ["/v1/programs", fixtures[0].path]) {
    const head = await get(path, { method: "HEAD" });
    const tag = head.headers.get("etag");
    assert.match(tag, /^"[a-f0-9]{64}"$/);
    assert.equal(await head.text(), "");
    for (const validator of [tag, "*", `"stale", W/${tag}`]) {
      const cached = await get(path, { headers: { "If-None-Match": validator } });
      assert.equal(cached.status, 304);
      assert.equal(await cached.text(), "");
      assert.equal(cached.headers.get("etag"), tag);
    }
    assert.equal((await get(path, { headers: { "If-None-Match": '"stale"' } })).status, 200);
  }
});

test("rejects writes, bad cursors, invalid limits and missing revisions", async () => {
  for (const query of ["limit=0", "limit=-1", "limit=51", "limit=1.2", "cursor=", "cursor=invalid"]) {
    assert.equal((await get("/v1/programs?" + query)).status, 400);
  }
  for (const path of ["/v1/programs", fixtures[0].path]) {
    assert.equal((await get(path, { method: "POST" })).status, 405);
  }
  assert.equal((await get("/v1/programs/unknown/revisions/1")).status, 404);
  assert.equal((await get("/v1/programs/travel/revisions/999")).status, 404);
});

test("source dialog tabs use bundle file keys and matching download names", () => {
  const html = readFileSync("public/index.html", "utf8");
  const source = readFileSync("public/catalog.js", "utf8");
  const tabs = [...html.matchAll(/data-format="([^"]+)"/g)].map(([, format]) => format);
  assert.deepEqual(tabs, ["layout.openui", "actions.js", "state.json", "json"]);
  for (const key of tabs.slice(0, 2)) {
    assert.ok(source.includes(`"${key}": files["${key}"]`));
  }
  assert.ok(source.includes('"state.json": JSON.stringify(files["state.json"], null, 2) + "\\n"'));
  assert.match(source, /select\("layout\.openui"\);/);
  assert.match(source, /save\.download = `\$\{item\.programKey\}-r\$\{item\.revision\}\.\$\{format\}`;/);
});

test("a newer revision supersedes but preserves the old revision, and missing or corrupt R2 returns 503", async () => {
  const db = await worker.getD1Database("DB");
  const bucket = await worker.getR2Bucket("PROGRAMS");
  const { item, path } = fixtures.find(({ item }) => item.programKey === "subway");
  const digest = "a".repeat(64);
  const next = item.revision + 1;
  const publish = db.prepare(`
    INSERT INTO programs SELECT program_key, ?, sort_order, ?, metadata FROM programs
    WHERE program_key = ? AND revision = ?
    ON CONFLICT (program_key, revision, digest) DO UPDATE SET sort_order = excluded.sort_order
  `);
  await assert.rejects(publish.bind(item.revision, digest, item.programKey, item.revision).run());
  await publish.bind(next, digest, item.programKey, item.revision).run();
  const page = await (await get("/v1/programs")).json();
  assert.equal(page.total, 3);
  assert.equal(page.items.find(({ programKey }) => programKey === "subway").revision, next);
  assert.equal((await get(path)).status, 200);
  const newPath = `/v1/programs/subway/revisions/${next}`;
  assert.equal((await get(newPath)).status, 503);
  await bucket.put(`subway/${next}/${digest}.json`, "corrupt");
  assert.equal((await get(newPath)).status, 503);
});
