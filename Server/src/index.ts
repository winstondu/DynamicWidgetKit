interface Env {
  DB: D1Database;
  PROGRAMS: R2Bucket;
}

interface ProgramRow {
  programKey: string;
  revision: number;
  kitVersion: number;
  digest: string;
  metadata: string;
}

function error(status: number, message: string): Response {
  return Response.json({ error: message }, {
    status,
    headers: { "Cache-Control": "no-store", ...(status === 405 && { Allow: "GET, HEAD" }) },
  });
}

async function sha256(bytes: ArrayBuffer | Uint8Array): Promise<string> {
  const hash = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("");
}

function json(request: Request, body: string | ArrayBuffer, digest: string, cache: string): Response {
  const etag = `"${digest}"`;
  const headers = {
    "Content-Type": "application/json; charset=utf-8",
    "X-Content-Type-Options": "nosniff",
    "Cache-Control": cache,
    ETag: etag,
  };
  const tags = request.headers.get("If-None-Match")?.split(",") ?? [];
  if (tags.some(tag => tag.trim() === "*" || tag.trim().replace(/^W\//, "") === etag)) {
    return new Response(null, { status: 304, headers });
  }
  return new Response(body, { headers });
}

function cursor(offset: number): string {
  return btoa("v1:" + offset).replace(/=+$/, "");
}

function decodeCursor(value: string | null): number {
  if (value === null) return 0;
  if (!/^[a-zA-Z0-9]{6,26}$/.test(value)) return NaN;
  try {
    const offset = Number(atob(value).slice(3));
    return Number.isSafeInteger(offset) && offset >= 0 && value === cursor(offset) ? offset : NaN;
  } catch {
    return NaN;
  }
}

async function catalog(request: Request, query: URLSearchParams, db: D1Database): Promise<Response> {
  const limit = query.get("limit") ?? "2";
  const offset = decodeCursor(query.get("cursor"));
  const kit = query.get("kit");
  if (!/^([1-9]|[1-4][0-9]|50)$/.test(limit) || query.getAll("limit").length > 1) {
    return error(400, "Use a limit between 1 and 50.");
  }
  if (!Number.isFinite(offset) || query.getAll("cursor").length > 1) {
    return error(400, "Invalid cursor.");
  }
  if (kit !== null && (!/^[1-9][0-9]*$/.test(kit) || !Number.isSafeInteger(Number(kit))
                      || query.getAll("kit").length > 1)) {
    return error(400, "Use a positive integer kit version.");
  }

  // With a kit version, each program's newest revision for exactly that version; programs without
  // one are absent. Without it, each program's newest revision. Keep the count and page on one
  // database snapshot, including for an empty catalog.
  const filter = kit === null ? "" : "kit_version = ?1 AND";
  const [count, page] = await db.batch<{ total: number } | ProgramRow>([
    db.prepare(`SELECT COUNT(DISTINCT program_key) AS total FROM programs WHERE ${filter} 1`)
      .bind(...(kit === null ? [] : [Number(kit)])),
    db.prepare(`
      SELECT program_key AS programKey, revision, kit_version AS kitVersion, digest, metadata
      FROM programs AS p
      WHERE ${filter} revision = (
        SELECT MAX(revision) FROM programs WHERE ${filter} program_key = p.program_key
      )
      ORDER BY sort_order, program_key LIMIT ?2 OFFSET ?3
    `).bind(kit === null ? null : Number(kit), Number(limit), offset),
  ]);
  const { total } = count.results[0] as { total: number };
  // The column is authoritative for kitVersion; metadata holds the rest of the manifest.
  const items = (page.results as ProgramRow[]).map(({ metadata, kitVersion, ...item }) => ({
    ...item, ...JSON.parse(metadata), kitVersion,
  }));
  const end = offset + items.length;
  const body = JSON.stringify({
    items,
    nextCursor: end < total ? cursor(end) : null,
    previousCursor: offset > 0 ? cursor(Math.max(0, offset - Number(limit))) : null,
    total,
  });
  return json(request, body, await sha256(new TextEncoder().encode(body)), "public, no-cache");
}

async function bundle(request: Request, env: Env, key: string, revision: number): Promise<Response> {
  const digest = await env.DB.prepare("SELECT digest FROM programs WHERE program_key = ? AND revision = ?")
    .bind(key, revision).first<string>("digest");
  if (!digest) return error(404, "Unknown revision.");

  const object = await env.PROGRAMS.get(`${key}/${revision}/${digest}.json`);
  if (!object) return error(503, "Bundle unavailable.");
  const bytes = await object.arrayBuffer();
  if (await sha256(bytes) !== digest) return error(503, "Bundle failed integrity check.");
  return json(request, bytes, digest, "public, max-age=31536000, immutable");
}

async function route(request: Request, env: Env): Promise<Response> {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return error(405, "Read-only catalog.");
  }
  const url = new URL(request.url);
  if (url.pathname === "/v1/programs") {
    return catalog(request, url.searchParams, env.DB);
  }
  const match = /^\/v1\/programs\/([a-z0-9_-]+)\/revisions\/([1-9]\d*)$/.exec(url.pathname);
  if (match && Number.isSafeInteger(Number(match[2]))) {
    return bundle(request, env, match[1], Number(match[2]));
  }
  return error(404, "Not found.");
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const response = await route(request, env).catch(() => error(503, "Catalog temporarily unavailable."));
    return request.method === "HEAD" ? new Response(null, response) : response;
  },
} satisfies ExportedHandler<Env>;
