# gg_localize_refs

gg_localize_refs allows to switch a local package and its local checkouts to local pathes

# Installation

`dart pub global activate --source path .`

# How localization works

A package can reference its local sibling checkouts in one of three mutually
exclusive modes. Exactly one is active at a time — switching modes always cleans
up after the previous one.

| Mode | Command | Where the refs live |
| --- | --- | --- |
| local | `change-refs-to-local` | `dependency_overrides` in `pubspec_overrides.yaml` |
| git feature branch | `change-refs-to-git-feature-branch --git-ref <ref>` | git refs in `pubspec.yaml` |
| pub.dev | `change-refs-to-pub-dev` | version constraints in `pubspec.yaml` |

For Dart packages, local mode does **not** modify `pubspec.yaml`: the published
version constraints stay in place and the local paths go into
`pubspec_overrides.yaml`, a file pub reads in addition to the manifest. That
keeps a localized package publishable and keeps the local wiring in one file
that a single command writes and removes again.

`pubspec_overrides.yaml` **is committed**. It contains only relative paths, so a
shared ticket workspace resolves against the same sibling checkouts for everyone
— and pub always excludes it from a published package. `change-refs-to-local`
therefore removes a stale `pubspec_overrides.yaml` line from `.gitignore` if it
finds one, because a file that is gitignored *and* checked in makes
`dart pub publish` fail.

Leaving local mode removes the overrides this tool wrote — hand written entries
in that file survive. `change-refs-to-local` also prunes the overrides of
dependencies the project dropped, including the very last one: the file is
then deleted (or, for a `pnpm-workspace.yaml` holding your settings, only its
`overrides` section goes).

## Which packages are overridden

Pub and pnpm read overrides from the root package only. A package therefore
overrides every sibling it reaches — the ones it names, and the ones its
dependencies lead to. In a gg ticket the chain may also pass through packages
that are not part of the ticket: their manifests are read from the ocean of
the gg workspace (`.ocean`, or the legacy `.master`), so a ticket repo behind
them is overridden as well.

Only what the resolution really contains counts: the dev dependencies of the
package itself, but never those of a dependency. An override for a package
nothing needs would still pull it — and its own dependencies — into the
resolution.

## Embedded packages such as `example/`

An `example/` app with a `pubspec.yaml` of its own is a pub package of its
own. Pub resolves it on its own and ignores the `pubspec_overrides.yaml` of the
package it lives in — a localized sibling would come from pub.dev there.
`change-refs-to-local` and `change-refs-to-git-feature-branch` therefore make
every embedded package that depends on the project through `path:` a member
of the project's [pub workspace](https://dart.dev/tools/pub/workspaces):

```yaml
# pubspec.yaml                 # example/pubspec.yaml
workspace:                     resolution: workspace
  - example
```

A workspace member shares the resolution of the project and with it every
override. Unlike the overrides this is a permanent change of the repository:
`change-refs-to-pub-dev` keeps it, because it holds for published refs just as
well. Pub replaces the lock file of the member by the one of the project.

Because pub resolves the members together with the project, their version
constraints have to agree. `set-ref-version` therefore sets the new version in
every member that declares the dependency as well, each with its own operator
and `tag_pattern`. A member without the dependency, or with `any`, a `path:` or
an `sdk:` instead of a version, stays as it is. `get-ref-version` also finds a
dependency only a member declares.

An embedded package is left alone, with a warning, when joining would break
its resolution: an SDK constraint that allows Dart below 3.6, a `resolution`
other than `workspace`, a Flutter app inside a package that does not depend on
Flutter, or an override the member declares for a package the project
overrides too — pub allows a single override per package in a workspace.

## Checking whether a project is localized

`unlocalized-refs` is the read-only counterpart of `change-refs-to-local`. It
lists every workspace dependency of the project whose override is missing or
different (`missing` — the published version is resolved instead of the
checkout), every override `change-refs-to-local` would remove (`stale`) and
every embedded package it would add to the pub workspace
(`notWorkspaceMember`).
Run on the command line, it prints one line per ref and fails when there is
any; an empty result means `change-refs-to-local` would change nothing. A
dependency added to `pubspec.yaml`/`package.json` by hand shows up here. From
Dart, `UnlocalizedRefs.getAll(directories:)` checks several projects in one
pass and reads a workspace and its ocean only once.

pnpm-managed TypeScript/JavaScript projects get the same architecture:
`package.json` keeps its published constraints and the `link:` specs (or the
`git+…#ref` pins of git feature branch mode) go into the `overrides` section
of `pnpm-workspace.yaml` — pnpm's settings file, which pnpm reads for the
whole resolution and never ships with a published tarball. Like
`pubspec_overrides.yaml` it is committed and merged into: settings such as
`allowBuilds` and hand written overrides survive, and the file is deleted
again only when this tool created it.

npm's own top-level `overrides` field of `package.json` cannot express this:
npm refuses an override that conflicts with a direct dependency
(`EOVERRIDE`), and pnpm ignores that field entirely (pnpm ≥ 11 also ignores
`pnpm.overrides` inside `package.json`). A TypeScript project **not** managed
by pnpm therefore keeps the legacy behavior: its `link:` specs are written
into `package.json` directly, with the original specs backed up. A `link:`
that no longer leads to the sibling (a moved or renamed folder) is repaired by
the next `change-refs-to-local` and reported by `unlocalized-refs`; the backup
keeps the original published spec.

## Debugging across the TypeScript packages of a workspace

A `link:` straight to the sibling checkout redirects the *installed*
dependency, but the consumer still enters it through the `main`/`types` of
the sibling's `package.json` — its compiled `dist/`. That output is missing
in a fresh checkout, goes stale with every edit of the sibling and carries no
source map by default, so a test stepping into the dependency lands in
generated JavaScript and a breakpoint in the sibling's TypeScript is never
hit.

`change-refs-to-local` therefore links every pnpm dependency through a shim:

```
.gg/ts_links/@scope/dep/
├── package.json   {"name": "@scope/dep", "main": "./src/index.ts", "types": "./src/index.ts", …}
└── src -> /abs/path/to/ticket/dep/src
```

```yaml
# pnpm-workspace.yaml
overrides:
  "@scope/dep": link:./.gg/ts_links/@scope/dep
```

vitest, `tsc` and the editor all follow the link into the sibling's source:
edits are picked up immediately, stack traces name the `.ts` file,
breakpoints in the sibling hit. Nothing has to be configured in either repo.
The `src` symlink is what keeps TypeScript (which resolves `main`/`types`
relative to the path inside `node_modules`) and Vite (which resolves relative
to the real location) in agreement.

The shims are machine-local helper files below the gitignored `.gg/` and are
rewritten by every localizing run — a shim lost to a fresh clone or
`git clean` is recreated even when `pnpm-workspace.yaml` is already correct,
and `unlocalized-refs` reports it until then. Only a sibling with a
`src/index.ts` gets
one; anything else keeps the plain `link:` to the sibling checkout.
`change-refs-to-pub-dev` and `change-refs-to-git-feature-branch` remove them.
