# DynamicWidgetKit catalog

Run from `Server` with Node.js 22.13+ and npm. The Worker serves the website from
`public`. D1 stores the catalog metadata and R2 holds each original JSON file.
The public API accepts GET and HEAD without an account.

## Local development

```sh
npm install --no-package-lock
npm test
npm run seed:local
npm run dev
```

Tests use isolated local D1 and R2 instances. The local seed and development
server share Wrangler's local state. Open the URL printed by Wrangler to browse.
`GET /v1/programs?kit=6` lists, for each program, the newest revision
published for exactly kit version 6 (the current examples' version); programs
without one are absent and `total` counts only the matching programs. Apps send the kit version of their
build (`WidgetProgram.kitVersion`). `kit` must be a positive integer; anything
else is a 400. Without `kit` the listing has the newest revision of every
program, whatever its kit version; the website uses that. Every item states its
`kitVersion`. Listings default to two items. Supply a limit of 1–50 and pass
`nextCursor` or `previousCursor` back as `cursor` with the same limit and `kit`.
Fetch exact bytes from
`/v1/programs/{programKey}/revisions/{revision}`. Both routes accept
`If-None-Match` with the ETag from a previous response.

## Publishing a release

After provisioning D1 `dynamicwidgetkit` and R2 `dynamicwidgetkit-programs` and
checking their bindings in `wrangler.jsonc`, run the following from one fixed
checkout of the release. The publisher needs access to the custom domain
`dynamicwidgetkit.winstondu.com`.

```sh
npm run seed:sql
npx wrangler d1 migrations apply dynamicwidgetkit --remote
npm run seed:r2 -- --remote
npx wrangler d1 execute dynamicwidgetkit --remote --file=.wrangler/seed.sql
npx wrangler deploy
```

The SQL generator and R2 uploader both read `program.json`, `layout.openui`
and `actions.js` in `../Examples/Programs/<key>/`. The directory name must match the manifest's
program key. The seed assembles the versioned bundle and writes it under
`.wrangler/bundles/` for inspection and local use. The uploader sends the
original bytes to
`{programKey}/{revision}/{sha256}.json` before the SQL publishes the metadata.
Re-running the seed for the same bytes is safe. Increment the revision whenever
the bytes change, including formatting. The primary key rejects changing the
digest of a published revision. The catalog shows the highest revision of each
program (for the requested kit version) while earlier revisions stay
downloadable.

## Kit versions

Each manifest states `kitVersion`, the build of DynamicWidgetKit it is written
for, and the seed stores it in the indexed `kit_version` column as well as in
the metadata. Migration `0002_kit_version.sql` adds that column and fills it
from the legacy `libraryVersion` of rows published before it, replacing
`libraryVersion` and `languageVersion` in their metadata with `kitVersion`.

When the kit version changes, publish a new revision of each program with the
new `kitVersion`; revision numbers stay unique per program across versions.
Apps of the old build keep receiving the newest revision for their version, so
a fix for them is another revision with the old `kitVersion`. An installed
document never moves to a lower revision, so after such a fix publish the new
version's program again as a higher revision, or updated apps that still hold
the old revision cannot replace it.
