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
`GET /v1/programs` defaults to two items. Supply a limit of 1–50 and pass
`nextCursor` or `previousCursor` back as `cursor` with the same limit. The
`total` counts programs. Fetch exact bytes from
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

The SQL generator and R2 uploader both read the three files in
`../Examples/Programs/<key>/`. The directory name must match the manifest's
program key. The seed assembles the versioned bundle and writes it under
`.wrangler/bundles/` for inspection and local use. The uploader sends the
original bytes to
`{programKey}/{revision}/{sha256}.json` before the SQL publishes the metadata.
Re-running the seed for the same bytes is safe. Increment the revision whenever
the bytes change, including formatting. The primary key rejects changing the
digest of a published revision. The catalog shows the highest revision of each
program while earlier versions stay downloadable.
