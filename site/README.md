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
tool/build.sh                 # build/web: the app, /api/ and _redirects
tool/deploy.sh                # publish build/web to Cloudflare Pages
```

`build.sh` writes a `_redirects` file that serves `index.html` for every path
that has no file of its own, so deep links such as `/docs/physics` work.
Cloudflare Pages serves real files first, so `/api/` is untouched.

`deploy.sh` runs `wrangler pages deploy` for the project `flutter3d` (pass
another name as the first argument). Log in once with `npx wrangler login`,
or set `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`. The first deploy
creates the project. Add a custom domain in the Cloudflare dashboard.

Set `FLUTTER` or `DART` to use a particular SDK, for example
`FLUTTER=~/flutter/bin/flutter tool/build.sh`.
