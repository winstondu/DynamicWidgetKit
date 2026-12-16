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
  d1Databases: ["DB", "MIGRATION"],
  r2Buckets: ["PROGRAMS"],
});
const get = (path, options) => worker.dispatchFetch("http://localhost" + path, options);
const migrations = ["0001_catalog.sql", "0002_kit_version.sql"];
const statements = file => readFileSync(`migrations/${file}`, "utf8").split(/;\s*\n/)
  .filter(sql => sql.replace(/--.*$/gm, "").trim());
const migrate = (db, files = migrations) => db.batch(files.flatMap(statements).map(sql => db.prepare(sql)));

before(async () => {
  execFileSync(process.execPath, ["scripts/seed.mjs", "sql"]);
  const db = await worker.getD1Database("DB");
  const bucket = await worker.getR2Bucket("PROGRAMS");
  await migrate(db);
  const upserts = readFileSync(".wrangler/seed.sql", "utf8").trim().split(/;\n/);
  const seed = () => db.batch(upserts.map(sql => db.prepare(sql)));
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
  assert.deepEqual(await (await get("/v1/programs?kit=5&limit=2")).json(), first);
});

test("every revision matches the raw fixture and its SHA-256", async () => {
  for (const { bytes, path, item } of fixtures) {
    const response = await get(path);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("etag"), `"${item.digest}"`);
    assert.deepEqual(Buffer.from(await response.arrayBuffer()), bytes);
  }
});

test("Counter revision 5, Travel revision 4 and Subway revision 8 publish kit version 5 programs", async () => {
  const subway = fixtures.find(({ item }) => item.programKey === "subway");
  const counter = fixtures.find(({ item }) => item.programKey === "counter");
  const travel = fixtures.find(({ item }) => item.programKey === "travel");
  assert.ok(subway);
  assert.ok(counter);
  assert.ok(travel);
  assert.equal(subway.item.revision, 8);
  assert.equal(counter.item.revision, 5);
  assert.equal(travel.item.revision, 4);
  for (const { item } of fixtures) {
    assert.equal(item.kitVersion, 5);
    assert.ok(!("libraryVersion" in item) && !("languageVersion" in item));
  }
  const seed = readFileSync(".wrangler/seed.sql", "utf8");
  for (const { item } of fixtures) {
    assert.match(seed, new RegExp(`'${item.digest}', '[^\\n]*"kitVersion":5[^\\n]*', 5\\)`));
  }
  assert.doesNotMatch(seed, /libraryVersion|languageVersion/);
  assert.match(seed, /VALUES \('subway', 8,/);
  assert.ok(seed.includes(`VALUES ('subway', 8, 1, '${subway.item.digest}',`));
  for (const old of [2, 3, 4, 5, 6, 7]) assert.doesNotMatch(seed, new RegExp(`VALUES \\('subway', ${old},`));
  assert.match(seed, /VALUES \('counter', 5,/);
  for (const old of [2, 3, 4]) assert.doesNotMatch(seed, new RegExp(`VALUES \\('counter', ${old},`));
  assert.doesNotMatch(seed, /DELETE FROM programs/i);

  const response = await get(subway.path);
  const bundle = await response.json();
  assert.deepEqual(Object.keys(bundle.files["state.json"]).sort(), [
    "failed", "groups", "largeColumns", "lines", "locationDenied", "mediumGroups", "soon", "station", "updated", "vacation",
  ]);
  const layout = bundle.files["layout.openui"];
  assert.ok(layout.includes("$largeColumns"));
  // Minutes until a train are computed in the layout: whole minutes rounded up, from train times
  // kept in seconds in the state and $now, which kit version 5 injects in milliseconds.
  assert.ok(layout.includes("@Ceil(") && layout.includes("$now"));
  assert.match(layout, /\b(?:1000|1e3|60000|6e4)\b/);
  assert.doesNotMatch(layout, /\b(Countdown|Badge|Metric)\(/);
  // Box takes border before width and height. A shifted argument silently breaks badge sizing.
  assert.match(layout, /Box\(\[Text\(line\.route,[^\]]+\)\], "row", 0, 0, line\.color, "full", false, 22, 22,/);
  assert.ok(layout.includes("group.heading") && layout.includes("train.label"));
  assert.ok(layout.includes("group.largeTrains"));
  const actions = bundle.files["actions.js"];
  assert.ok(actions.includes("trip.directionId") && actions.includes("trip.destination?.name"));
  assert.ok(actions.includes("label: shortDestination(train.destination)"));
  assert.ok(actions.includes("trains: trains.slice(0, 2)"));
  assert.ok(actions.includes("largeTrains: trains.slice(0, 6)"));

  // Examples use positional component props and Lucide names.
  const styleKeys = new Set([
    "style", "size", "weight", "design", "color", "maxLines", "minScale", "tabularNums", "tracking", "textAlign",
    "padding", "paddingX", "paddingY", "width", "height", "minWidth", "minHeight", "align", "background", "radius",
    "opacity", "tint", "scheme",
  ]);
  for (const { bytes } of fixtures) {
    const source = JSON.parse(bytes)["files"]["layout.openui"];
    assert.match(source, /\broot = Widget\(/);
    assert.match(source, /\b(?:Row|Col)\(/);
    assert.doesNotMatch(source, /\b(?:Stack|FormatNumber)\(/);
    for (const [, key] of source.matchAll(/[{,]\s*"?(\w+)"?\s*:/g)) {
      assert.ok(!styleKeys.has(key), "unexpected style key " + key);
    }
    assert.doesNotMatch(source, /\bIcon\(\s*"arrow\./);
    assert.doesNotMatch(source, /\]\(\s*[a-z][a-z0-9+.-]*:/i);
  }

  const counterResponse = await get(counter.path);
  const counterBundle = await counterResponse.json();
  assert.equal(counterBundle.files["state.json"].count, 0);
});

test("page and revision ETags support revalidation and HEAD", async () => {
  for (const path of ["/v1/programs", "/v1/programs?kit=5", fixtures[0].path]) {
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
  for (const query of ["limit=0", "limit=-1", "limit=51", "limit=1.2", "cursor=", "cursor=invalid",
    "kit=", "kit=0", "kit=-1", "kit=05", "kit=1.5", "kit=5.0", "kit=abc", "kit=%205", "kit=5&kit=5",
    "kit=9007199254740993"]) {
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
    INSERT INTO programs (program_key, revision, sort_order, digest, metadata, kit_version)
    SELECT program_key, ?, sort_order, ?, metadata, kit_version FROM programs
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

test("kit filter returns each program's newest revision for exactly that kit version", async () => {
  const db = await worker.getD1Database("DB");
  const insert = (key, revision, kit, order) => db.prepare(`
    INSERT INTO programs (program_key, revision, sort_order, digest, metadata, kit_version) VALUES (?, ?, ?, ?, ?, ?)
  `).bind(key, revision, order, String(revision % 10).repeat(64), JSON.stringify({ title: key, kitVersion: kit }), kit);
  // "versioned" moved to kit 5 at revision 3 and kept publishing fixes for kit 4 afterwards.
  await db.batch([
    insert("versioned", 1, 4, 5), insert("versioned", 2, 4, 5), insert("versioned", 3, 5, 5),
    insert("versioned", 4, 4, 5), insert("legacy", 1, 4, 6), insert("future", 7, 6, 7),
  ]);
  const all = async query => {
    const items = [];
    let total = null;
    for (let path = "/v1/programs?" + query, page; path; ) {
      page = await (await get(path)).json();
      assert.ok(total === null || page.total === total);
      total = page.total;
      items.push(...page.items);
      path = page.nextCursor && `/v1/programs?${query}&cursor=${page.nextCursor}`;
    }
    return { items, total };
  };
  const revisions = ({ items }) => Object.fromEntries(items.map(({ programKey, revision }) => [programKey, revision]));

  const five = await all("kit=5&limit=2");
  assert.equal(five.total, 4);
  assert.deepEqual(five.items.map(({ programKey }) => programKey), ["travel", "subway", "counter", "versioned"]);
  assert.equal(revisions(five).versioned, 3);
  assert.ok(five.items.every(({ kitVersion }) => kitVersion === 5));

  const four = await all("kit=4&limit=1");
  assert.equal(four.total, 2);
  assert.deepEqual(revisions(four), { versioned: 4, legacy: 1 });
  assert.ok(four.items.every(({ kitVersion }) => kitVersion === 4));
  const first = await (await get("/v1/programs?kit=4&limit=1")).json();
  const second = await (await get("/v1/programs?kit=4&limit=1&cursor=" + first.nextCursor)).json();
  assert.equal(second.nextCursor, null);
  assert.deepEqual(await (await get("/v1/programs?kit=4&limit=1&cursor=" + second.previousCursor)).json(), first);

  assert.deepEqual(await all("kit=7"), { items: [], total: 0 });
  assert.deepEqual(await (await get("/v1/programs?kit=7")).json(),
    { items: [], nextCursor: null, previousCursor: null, total: 0 });

  const newest = await all("limit=50");
  assert.equal(newest.total, 6);
  assert.deepEqual(newest.items.map(({ programKey, kitVersion }) => [programKey, kitVersion]),
    [["travel", 5], ["subway", 5], ["counter", 5], ["versioned", 4], ["legacy", 4], ["future", 6]]);
  assert.equal(revisions(newest).versioned, 4);

  const tags = await Promise.all(["kit=4", "kit=5", ""].map(async query =>
    (await get("/v1/programs?" + query, { method: "HEAD" })).headers.get("etag")));
  assert.equal(new Set(tags).size, 3);
});

test("the kit version migration backfills legacy libraryVersion metadata", async () => {
  const db = await worker.getD1Database("MIGRATION");
  await migrate(db, migrations.slice(0, 1));
  const legacy = { title: "Old", summary: "", permissions: [], network: [], families: ["small"],
    libraryVersion: 2, languageVersion: "1.2" };
  await db.prepare("INSERT INTO programs VALUES ('old', 1, 0, ?, ?)")
    .bind("b".repeat(64), JSON.stringify(legacy)).run();
  await migrate(db, migrations.slice(1));
  const row = await db.prepare("SELECT kit_version, metadata FROM programs WHERE program_key = 'old'").first();
  assert.equal(row.kit_version, 2);
  const { libraryVersion: _, languageVersion: __, ...rest } = legacy;
  assert.deepEqual(JSON.parse(row.metadata), { ...rest, kitVersion: 2 });
  const plan = await db.prepare(`EXPLAIN QUERY PLAN
    SELECT COUNT(DISTINCT program_key) FROM programs WHERE kit_version = 2`).all();
  assert.ok(plan.results.some(({ detail }) => detail.includes("programs_by_kit_version")));
});
