# Releasing

textpen is released as nine files on a GitHub release tagged `v<x.y.z>` here: the program for macOS
on Apple silicon (`arm64`) and for Linux on `arm64` and `x86_64`, two for each, named
`textpen-<version>-<target>` and `textpen-no-terminal-<version>-<target>`, a `SHA256SUMS` that names
the six, and an `app.json` with its signature `app.json.sig`, which a terminal that follows textpen
reads (pencere's `apps.md`). There is no Intel Mac file: bateri, the terminal that shows the editor,
runs on Apple silicon only. It is not published on npm. Every step a machine can check is in `tools/release.mjs` and in
pencere's `tools/pen-dist.mjs`, behind the `make` targets below. This file is the order of the steps and the
reasons for them.

## Two files for each target

The two differ in the drawing. `textpen-<version>-<target>` has the drawing in it: in a terminal that speaks Kitty
graphics but does not host pencere, it draws the editor as pictures. `install.sh` installs this
one: it has the name the files of `textpen` have always had, so `TEXTPEN_VERSION` and the README's
install line keep taking it. `textpen-no-terminal-<version>-<target>` is built without the drawing
(`--no-default-features`) and is the smaller. bateri draws the editor itself and has no use for
the drawing, so `app.json`, which has one file for a target (pencere's `apps.md`, Section 4.4), names
this one for each target, and bateri and kablo, which read `app.json`, install it.

## Versions and the changelog

textpen follows [semantic versioning](https://semver.org/). While it is `0.x`, a minor release
may change what the previous one did.

Every change a user would notice goes under `## [Unreleased]` in `CHANGELOG.md`
([Keep a Changelog](https://keepachangelog.com/en/1.1.0/)), in the same commit as the change. A
release only moves that section under a version and a date; it does not write it.

## What a release needs

Each of the six programs is the Rust program with its page (`src/view/`) and pictures
(`src/assets/`) carried in it, built by cargo for one target, once with the drawing and once
without, in the profile of what is shipped (`--profile dist`). They are built on GitHub's machines, by
pencere's `pen-dist` workflow, which `.github/workflows/dist.yml` calls at a commit of pencere, the
same way for every pen: each target on a runner of its own system and architecture (a Mac on Apple
silicon, Linux on `arm64` and on `x86_64`), so there is no emulation and no cross toolchain; the
Linux ones in a container of `rust:1.99.1-alpine`, whose C compiler targets musl; with Rust 1.99.1,
the toolchain the gate runs with; from nothing, with no cache; and each file attested as built by
that workflow from the commit it was given. So a release needs:

- pencere as `Cargo.lock` takes it: cargo builds it into each file from that source, its release on
  crates.io. Nothing of pencere's is
  downloaded ready-made.
- Node, for `tools/release.mjs` and `tools/pen-dist.mjs` (`make dist-ci` fetches the second from
  pencere, at the commit `dist.yml` names, into `.cache/pen-dist`). (The other
  Node file, `tools/icon.mjs`, draws the icons and is not part of a release.)
- `gh`, logged in, to start and read the workflows, to check the files' attestations and to make the
  GitHub release.
- The signing key, on the maintainer's machine: `app.json` is signed with the key `pencere key`
  makes, kept in `~/.config/pencere/signing.key` (`PENCERE_SIGNING_KEY` names another file). It is
  the "bateri" key, the one bateri carries the public half of to follow textpen without asking:
  whoever has the file can release as textpen, so it is never committed and never on a machine
  that builds in a workflow, and it has a copy somewhere safe. A release signed with another key
  is a release bateri asks its people about.
- A `pencere` command that has `dist`, the one `Cargo.lock` takes: `make pencere` builds it, in the
  folder the pens share for that commit (`make pencere-dir` says where; `PENCERE` names another).

The files are built by a workflow and signed here. The workflow builds only when the maintainer
pushes the release commit to `release/v<version>` (`make dist-ci`), and a pushed tag starts
nothing; its files enter a release only once their attestations say that pencere's `pen-dist`
workflow, at the commit of pencere `dist.yml` names, built them on GitHub's own runners from the
commit being released. The signing key never leaves the maintainer's machine. CI runs the gate
(`make check`) on Linux and macOS on every push to `main` or to a release branch and on every pull
request; `make release` takes its result for the release commit and does not run it again here.

## A release

From a clean `main`:

1. `make release-prepare VERSION=0.2.0` sets the version in `Cargo.toml` and `Cargo.lock` (the
   program says that version: `textpen --version`), and turns `## [Unreleased]` into
   `## [0.2.0] - <today>` with a new, empty `## [Unreleased]` above it. Read the diff, then commit it
   as `Release textpen 0.2.0`.
2. From that commit, on a clean tree: `make dist-ci` pushes it to `release/v0.2.0`, which starts
   the gate and the build on GitHub, waits for the build, and takes the six files (two for each
   target, made there by `make dist TARGET=<target>`) into `dist/release` once each one's
   attestation holds. If it stopped before it took them, `make dist-fetch` takes the files of the
   commit's newest green build. Then `make sums` has
   `pencere dist` write `SHA256SUMS`, the `app.json` and `app.json.sig`: what the program needs of a
   terminal is not typed, `pencere dist` starts the file without the drawing of this machine's
   target and reads what it says, and the
   earlier releases that `app.json` lists come from the `app.json` of the release before (the
   latest on GitHub; `DIST_FLAGS="--previous <file>"` names another, `--previous none` is for a
   first release). The file names carry the version, so a `dist/release` built before the version
   moved is refused, and the attestations say which commit each file was built from.
3. `make release` takes the gate's result for the release commit on GitHub (wait for it with `gh
   run watch` if it is still running), checks again that the six files were built from that commit,
   runs the release checks, then makes the annotated tag `v0.2.0` with the changelog section as its message. Nothing is pushed.
4. `make publish` pushes `main` and the tag in one atomic push, then makes the GitHub release
   with the changelog section as its notes and the nine files, and deletes the branch
   `release/v0.2.0`.
5. Check it: `gh release view v0.2.0`.

If a check fails, nothing has left the machine but the branch `make dist-ci` pushed, which is
replaced when it runs again (`git push origin --delete release/v<version>` deletes it): fix it,
amend or add a commit, and run the step again. A tag that was made but not pushed can be deleted with `git tag -d <tag>`. A pushed tag is
never moved; a broken release is followed by a new version. If the push went and `gh` failed, the
tag is on `origin` and the release is not: make it by hand with `gh release create v0.2.0
--verify-tag` and the files of `dist/release`.

### What the release checks refuse

- a file of the build whose attestation does not say that pencere's `pen-dist` workflow, at the
  commit `dist.yml` names, built it on GitHub's own runners from the commit being released (nothing
  is taken into `dist/release` then);
- a release commit whose gate on GitHub is not finished and green, or a `dist/release` whose
  executables are not, by their attestations, built from that commit;
- a version that is not after the last, or a `Cargo.toml` that disagrees with the newest changelog
  section;
- an `## [Unreleased]` section that still holds changes, or an empty release section;
- a branch other than `main`, a working tree that is not clean, a `main` that has diverged from
  `origin/main`;
- a tag that already exists, here or on `origin`, or a release that already exists on GitHub;
- a `dist/release` that is not exactly the six programs of this version (two for each target),
  `SHA256SUMS`, `app.json` and `app.json.sig`, with the sum of each as listed, or whose two
  executables for this machine do not say this version, or in which the two programs of a target are
  one file or the wrong way round (the one without the drawing is the smaller);
- an `app.json` that its signature does not belong to (by the key it names), that is signed with
  another key than the "bateri" key (a published release cannot be taken back, and every bateri
  would turn it away), that is of another app or version, that does not name exactly the three targets at addresses ending in
  the names of the files without the drawing, or whose sums are not those of `SHA256SUMS`.

## The npm package

textpen 0.1.0 is on npm. Nothing is published there any more. At the first release of the native
file, a maintainer deprecates the old package by hand, so that whoever installs it is told where
the files are:

```sh
npm deprecate textpen "textpen is now a single native file, without Node: take it from https://github.com/bateri/textpen/releases"
```

npm asks for the second factor, so run it in a terminal. The trusted publisher set up for
`release.yml` on npmjs.com, if there is one, is removed in the package's settings: the workflow
is gone.

## Who releases

`make publish` makes the release under the project's name. Only a maintainer runs it. Everything
before it can be undone: prepare, commit and tag here, and the branch `make dist-ci` pushed with
`git push origin --delete release/v<version>`.
