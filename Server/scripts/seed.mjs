import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const order = ["travel", "subway", "counter"];
const directory = "../Examples/Programs";
const programs = readdirSync(directory).sort().map(programKey => {
  const path = join(directory, programKey);
  const manifest = JSON.parse(readFileSync(join(path, "program.json"), "utf8"));
  const { revision, title, summary, permissions, network, families, refresh, kitVersion } = manifest;
  if (!/^[a-z0-9_-]+$/.test(programKey) || manifest.programKey !== programKey
      || !Number.isSafeInteger(revision) || revision < 1 || !Number.isSafeInteger(kitVersion) || kitVersion < 1
      || "libraryVersion" in manifest || "languageVersion" in manifest) {
    throw new Error("Invalid key, revision or kit version in " + programKey);
  }
  const bundle = {
    ...manifest,
    files: {
      "layout.openui": readFileSync(join(path, "layout.openui"), "utf8"),
      "actions.js": readFileSync(join(path, "actions.js"), "utf8"),
      "state.json": JSON.parse(readFileSync(join(path, "state.json"), "utf8")),
    },
  };
  const bytes = Buffer.from(JSON.stringify(bundle, null, 2) + "\n");
  const digest = createHash("sha256").update(bytes).digest("hex");
  const metadata = { title, summary, permissions, network, families, ...(refresh && { refresh }), kitVersion };
  const position = order.includes(programKey) ? order.indexOf(programKey) : order.length;
  return { programKey, revision, kitVersion, digest, metadata, position, bytes };
});

function quote(value) {
  return "'" + value.replaceAll("'", "''") + "'";
}

function upsert({ programKey, revision, kitVersion, digest, metadata, position }) {
  return `INSERT INTO programs (program_key, revision, sort_order, digest, metadata, kit_version)
VALUES (${quote(programKey)}, ${revision}, ${position}, ${quote(digest)}, ${quote(JSON.stringify(metadata))}, ${kitVersion})
ON CONFLICT (program_key, revision, digest) DO UPDATE SET sort_order = excluded.sort_order;`;
}

const [operation, target] = process.argv.slice(2);
for (const { programKey, revision, digest, bytes } of programs) {
  const output = join(".wrangler", "bundles", programKey, String(revision));
  mkdirSync(output, { recursive: true });
  writeFileSync(join(output, digest + ".json"), bytes);
}
if (operation === "sql") {
  mkdirSync(".wrangler", { recursive: true });
  writeFileSync(".wrangler/seed.sql", programs.map(upsert).join("\n") + "\n");
} else if (operation === "r2" && ["--local", "--remote"].includes(target)) {
  for (const { programKey, revision, digest, bytes } of programs) {
    const path = `dynamicwidgetkit-programs/${programKey}/${revision}/${digest}.json`;
    execFileSync("wrangler", ["r2", "object", "put", path, target, "--pipe", "--content-type", "application/json"],
      { input: bytes, stdio: ["pipe", "inherit", "inherit"] });
  }
} else {
  throw new Error("Expected sql or r2 (--local | --remote)");
}
