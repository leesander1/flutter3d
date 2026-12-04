# flutter3d website

The package's website, built with the engine itself. It is one Flutter web
app:

- `/`: the landing page. One 3D scene sits behind the page, and its camera
  flies between set pieces as you scroll. The set pieces are built from the
  Showroom demo's models (`lib/src/home/`).
- `/docs/<page>`: the guides. These are the repository's own Markdown files
  (`README.md`, `docs/*.md`, `CHANGELOG.md`), drawn by a small Markdown
  renderer (`lib/src/docs/`). A `<!-- live: <example-id> -->` comment in a doc
  embeds a running example. GitHub hides the comment.
- `/examples/<id>`: live examples, each running beside its own source. The
  source is `lib/examples/*.dart`, and the code you see is the code that
  runs.
- `/api/`: the API reference, made by `dart doc` and served next to the app.

## Run it

```bash
tool/sync.sh                  # copy docs, images and example sources into assets/
flutter run -d chrome
```

`assets/` is generated and ignored by git. Edit the originals (`docs/`,
`README.md`, `lib/examples/`) and run `tool/sync.sh` again.

## Add a page or an example

- **Doc page**: write `docs/NAME.md` and add a `DocPage` to
  `lib/src/docs/registry.dart`. Links between docs (`PHYSICS.md#joints`)
  become site links. Links to source files open on GitHub.
- **Example**: add a class in `lib/examples/` with a `scene`, an `orbit`, a
  `tick(dt)` and, if it has buttons, `actions`. Then register it in
  `lib/src/examples.dart`.

## Build and deploy

```bash
tool/build.sh                 # build/web: the app and /api/
tool/deploy.sh                # publish build/web to Cloudflare
```

The site is live at https://flutter3d.leesander.workers.dev.

Cloudflare now hosts new Pages projects as Workers with static assets.
`wrangler.jsonc` names the project (`flutter3d`) and serves `build/web`
with single-page-app routing, so every path without a file of its own
(`/docs/physics`) gets `index.html`, while real files such as `/api/` are
served as they are. Add a custom domain in the Cloudflare dashboard, under
Workers & Pages, flutter3d, Domains.

`deploy.sh` runs `wrangler deploy`. Log in once with `npx wrangler login`,
or set `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`. A new deploy can
take a few seconds to reach every edge, so a fresh file may 404 briefly.

Set `FLUTTER` or `DART` to use a particular SDK, for example
`FLUTTER=~/flutter/bin/flutter tool/build.sh`.
