<!--
@license
Copyright (c) ggsuite

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Set ref versions in workspace members

## Motivation

- An `example/` app with a `pubspec.yaml` of its own is a member of the
  project's pub workspace, so pub resolves both together
- Their version constraints therefore have to agree: a project that asks for
  `dep: ^4.0.0` and an example that still asks for `dep: ^3.0.1` cannot be
  resolved, pub reports `version solving failed`
- `set-ref-version` wrote a new version into the manifest of the project
  only and left the members behind
- With localized refs nobody notices: `pubspec_overrides.yaml` replaces the
  constraints. The error shows up once the refs point at pub.dev again

## Strategy

- Treat a project and its workspace members as one unit: whoever sets a
  version sets it in every manifest that takes part in the resolution
- Take the members from the `workspace` list, because that is what pub reads
- Let reading and setting a version share one search, so both always look at
  the same manifests
- Keep the style of each manifest instead of copying the one of the project

```mermaid
flowchart LR
  S[set-ref-version dep 4.0.0] --> R["pubspec.yaml<br/>^3.0.1 → ^4.0.0"]
  S --> E["example/pubspec.yaml<br/>~3.0.1 → ~4.0.0"]
  S -.->|"any, path, sdk: untouched"| O[other members]
```

## Find the members

- `PubWorkspaceIo.members` returns the packages that share the resolution of
  a project
- It expands glob patterns such as `packages/*` and follows the `workspace`
  lists of the members, which pub allows to nest
- An entry without a `pubspec.yaml` is left out; pub reports it itself

## Find the declarations

- `DependencyDeclaration.findAll` lists every manifest that declares a
  dependency: `pubspec.yaml` and `package.json` of the project first, then
  its members
- A member with `any` or an empty spec takes whatever the project resolves
  and stays as it is
- So does a `path:` or `sdk:` dependency, such as the one of an example on
  the package it belongs to

## Set and read the version

- `set-ref-version` updates each declaration with its own operator (`^`, `~`
  or exact) and its own git `tag_pattern`
- It computes all edits before it writes the first one: when a manifest
  cannot be updated, none is changed
- The trailing newline of a manifest survives, so setting the version it
  already has changes nothing
- `get-ref-version` finds a dependency that only a member declares; the
  project's own manifests still win

## Open Points

- Members of a pnpm workspace are not updated, only the `package.json` of the
  project itself
- A range such as `>=3.0.0 <4.0.0` still becomes an exact version, in a
  member as in the project
