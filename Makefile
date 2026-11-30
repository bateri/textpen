# textpen is one native file: the program (src/program/, Rust, on the pencere crate) with the page
# (src/view/, a page of pencere's kit) and the pictures (src/assets/) carried in it by build.rs. The
# gate, `make dev` and the steps of a release are here; RELEASING.md says in what order and why.
# Nothing here needs Node but the release steps, which run tools/release.mjs.
.PHONY: pin fmt lint test test-page test-features test-tools check-timing shots check build pencere-src pencere fake-host pencere-ref pencere-dir dev dist dist-fetch dist-ci pen-dist sums release-prepare release publish

# pencere is pinned in one place, Cargo.lock (Cargo.toml names the release): the crate the program is
# built on is of it, and so are the `pencere` command `make dev` runs textpen under and the stand-in
# terminal the program's tests run it in, which are built from it in PENCERE_CACHE, below. To work
# against a checkout you are changing, say so; one that is not at Cargo.lock's ref is said to be so,
# and used:
#
#   make dev PENCERE_SRC=../pencere
# The ref is the commit Cargo.lock takes it at, or the tag of the crates' release it takes.
PENCERE_REF = $(shell awk '/^name = "pencere"$$/ { getline v; getline s; gsub(/version = |"/, "", v); if (s ~ /^source = "registry/) print "crates-v" v; else { sub(/.*\#/, "", s); sub(/"$$/, "", s); print s } exit }' Cargo.lock)
# Every pen, and every worktree of one, built on the same ref shares one checkout of pencere and its
# target, in PENCERE_HOME (~/.cache/pencere-build, or under XDG_CACHE_HOME): a folder for each ref,
# made whole once and never changed after. Cargo locks a target that two builds share.
PENCERE_HOME ?= $(or $(XDG_CACHE_HOME),$(HOME)/.cache)/pencere-build
PENCERE_CACHE = $(PENCERE_HOME)/$(PENCERE_REF)
PENCERE_SRC ?= $(PENCERE_CACHE)
PENCERE ?= $(PENCERE_SRC)/target/release/pencere
PENCERE_GIT = https://github.com/bateri/pencere

# The stand-in terminal the program's tests run textpen in (FAKE_HOST): by default the one built in
# the pencere checkout beside this one. `make fake-host` builds one at Cargo.lock's pencere instead:
#
#   make fake-host && make check FAKE_HOST="$(make -s pencere-dir)/target/debug/pencere-fake-host"
FAKE_HOST ?= ../pencere/target/debug/pencere-fake-host

# pin: main is built on a pencere anyone can fetch, the release Cargo.lock names. A branch that waits
# for a pencere not pushed yet takes it from a checkout on this machine with a [patch] of Cargo.toml;
# that section is refused on main and on what is to be merged into it.
pin:
	@if grep -q '^\[patch' Cargo.toml; then \
		branch="$$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"; \
		if [ "$$branch" = main ] || [ "$${GITHUB_REF:-}" = refs/heads/main ] || [ "$${GITHUB_BASE_REF:-}" = main ]; then \
			echo "pin: Cargo.toml takes pencere from a [patch]: main is built on a pushed pencere (move the version in Cargo.toml, drop the patch)"; exit 1; \
		fi; \
		echo "pin: Cargo.toml takes pencere from a [patch] ($$branch): main will refuse it"; \
	fi

fmt:
	cargo fmt

lint:
	cargo fmt -- --check
	cargo clippy --locked --all-targets -- -D warnings

# The program's tests: its own, and the ones that run it in a pane under the stand-in terminal. Nothing
# in them is skipped; a stand-in that is not there stops the run and says which.
test:
	FAKE_HOST="$(FAKE_HOST)" cargo test --locked

# The page's tests: src/view/ run as a terminal runs it, on pencere's host with no screen
# (pencere-drive), with the program's own handlers in the same process (src/program/page_tests.rs, page_uploads.rs for the files that change hands, page_changes.rs for the marks of git's changes, page_compare.rs for the comparison with the last commit and page_pdf.rs for a PDF's tab).
# Each compiles and runs the kit's interpreter, so they are `cargo test`'s ignored ones, run here; a
# few at a time. A call of the page is held to 10 s here, not to the kit's 250 ms, which is the wall
# clock's: a runner under load takes many times what one at rest does, and a test of what the page
# does should not fail for that. check-timing is the strict one (below).
test-page:
	cargo test --locked --bin textpen -- page_tests:: page_uploads:: page_changes:: page_compare:: page_pdf:: page_reading:: page_shots::terminal:: --ignored --test-threads=2

# check-timing runs the page's tests with every call of the page held to the kit's 250 ms
# (CALL_MS=125 for half of it), as a terminal holds it. Not part of the gate: it measures the
# machine as much as the page, so run it on one at rest.
CALL_MS ?= 250
check-timing:
	TEXTPEN_CALL_MS=$(CALL_MS) cargo test --locked --bin textpen -- page_tests:: page_uploads:: page_changes:: page_compare:: page_pdf:: --ignored --test-threads=2

# shots draws the pictures of docs/ from the page as it is, in the fonts of this machine (macOS: SF
# Mono, or Menlo, and SF): not part of the gate, which needs no font of the system.
shots:
	cargo test --locked --bin textpen page_shots:: -- --ignored

# test-features: the file is built in two types, with the screen of its own (the default) and without it
# (`--no-default-features`, the smaller). The second is built, linted and tested too, and what the file
# is made of is held: no code generator (`cranelift-codegen`) in the tree of either type, and no
# `pencere-tui` in the one without the screen. A file that is shipped is built in a run of cargo of its
# own, as `cargo build` does here: what `cargo test` builds with (its dev-dependencies) has the code
# generator in it again.
test-features:
	cargo clippy --locked --no-default-features --all-targets -- -D warnings
	cargo test --locked --no-default-features --bin textpen
	@tree="$$(cargo tree --locked -p textpen -e normal)" || exit 1; \
	if printf '%s\n' "$$tree" | grep -q 'cranelift-codegen'; then echo "test-features: the code generator (cranelift-codegen) is in the tree of textpen"; exit 1; fi
	@tree="$$(cargo tree --locked -p textpen -e normal --no-default-features)" || exit 1; \
	if printf '%s\n' "$$tree" | grep -q 'cranelift-codegen\|pencere-tui v'; then echo "test-features: the build without the screen has the code generator or pencere-tui in its tree"; exit 1; fi

# check is the gate: the pin of pencere, formatting, lints, the program's tests, the page's tests.
check: pin lint test test-page test-features test-tools

# test-tools runs the tests of the installer (install.sh), against a stand-in for GitHub, and those
# of the release checks (tools/release-files.mjs), against a directory of their own.
test-tools:
	node --test test/install.test.mjs test/release.test.mjs

# build makes target/release/textpen, the program for this machine, with the page in it.
build:
	cargo build --locked --release

# pencere-src makes PENCERE_SRC ready: fetched at Cargo.lock's ref when it is the cache. The fetch
# is made in a folder of its own and moved to PENCERE_CACHE when it is whole, so that two pens that
# fetch the same ref together cannot spoil it: the one that is late throws its copy away.
pencere-src:
	@command -v cargo >/dev/null || { echo "pencere: cargo is not installed: pencere is built from its source (https://rustup.rs)"; exit 1; }
	@ref="$(PENCERE_REF)"; test -n "$$ref" || { echo "pencere: Cargo.lock takes no pencere"; exit 1; }; \
	if [ "$(PENCERE_SRC)" = "$(PENCERE_CACHE)" ]; then \
		if [ ! -f "$(PENCERE_CACHE)/.git/pencere-fetched" ]; then \
			[ ! -e "$(PENCERE_CACHE)" ] || { echo "pencere: $(PENCERE_CACHE) was not fetched whole: remove it"; exit 1; }; \
			echo "pencere: fetching $(PENCERE_GIT) at $$ref into $(PENCERE_CACHE)"; \
			mkdir -p "$(PENCERE_HOME)" && tmp=$$(mktemp -d "$(PENCERE_HOME)/.fetch.XXXXXX") || exit 1; \
			trap 'rm -rf "$$tmp"' EXIT HUP INT TERM; \
			git init -q "$$tmp" && \
			git -C "$$tmp" fetch -q --depth 1 "$(PENCERE_GIT)" "$$ref" && \
			git -C "$$tmp" checkout -q --detach FETCH_HEAD && \
			echo "$$ref" > "$$tmp/.git/pencere-fetched" || exit 1; \
			if [ ! -f "$(PENCERE_CACHE)/.git/pencere-fetched" ]; then \
				mv "$$tmp" "$(PENCERE_CACHE)" || exit 1; \
				rm -rf "$(PENCERE_CACHE)/$${tmp##*/}"; \
			fi; \
		fi; \
	else \
		head=$$(git -C "$(PENCERE_SRC)" rev-parse HEAD 2>/dev/null); \
		want=$$(git -C "$(PENCERE_SRC)" rev-parse -q --verify "$$ref^{commit}" 2>/dev/null); \
		[ -n "$$head" ] && [ "$$head" = "$$want" ] || \
			echo "pencere: $(PENCERE_SRC) is at $${head:-no commit}, not at $$ref (Cargo.lock) that textpen is built with"; \
	fi

# pencere builds the `pencere` command in PENCERE_SRC.
pencere: pencere-src
	cd "$(PENCERE_SRC)" && cargo build --release -p pencere-cli

# fake-host builds the stand-in terminal in PENCERE_SRC.
fake-host: pencere-src
	cd "$(PENCERE_SRC)" && cargo build -p pencere-fake-host

# pencere-ref says which pencere Cargo.lock takes.
pencere-ref:
	@echo "$(PENCERE_REF)"

# pencere-dir says where the checkout of that pencere and its target are, fetched yet or not.
pencere-dir:
	@echo "$(PENCERE_CACHE)"

# dev runs textpen from its files in this pane, in a terminal that hosts pencere (bateri): the page
# is shown again when a file of src/view/ or src/assets/ changes, and the program built and run again
# when one of it does. It opens on this directory as its project.
dev: pencere
	"$(PENCERE)" dev

# dist makes the programs for one target (TARGET, a Rust target triple) into dist/release: Apple
# silicon Macs and both Linux architectures, the Linux ones linked statically with musl (bateri, the
# terminal that shows the editor, runs on Apple silicon only). Each target has two files, both built
# with the profile of the file that is shipped (`--profile dist`, which `make build` is not): the
# one with the drawing in it, textpen-<version>-<target>, which `install.sh` takes, and the smaller
# one without it (`--no-default-features`), textpen-no-terminal-<version>-<target>, which bateri
# takes, for it draws the editor itself. The two builds write the same target/<target>/dist/textpen,
# so each is copied as soon as it is made. The files of a release are made by it on GitHub's
# machines, one target on a runner of its own (dist-ci, below); `make sums` then names the six where
# they are together, and signs the app.json that says what they are.
TARGETS = aarch64-apple-darwin aarch64-unknown-linux-musl x86_64-unknown-linux-musl
PACKAGE_VERSION = $(shell sed -n 's/^version = "\(.*\)"$$/\1/p' Cargo.toml | head -n 1)

dist:
	@test -n "$(TARGET)" || { echo "usage: make dist TARGET=<one of: $(TARGETS)>"; exit 2; }
	mkdir -p dist/release
	rm -f dist/release/textpen-$(PACKAGE_VERSION)-$(TARGET) dist/release/textpen-no-terminal-$(PACKAGE_VERSION)-$(TARGET)
	cargo build --locked --profile dist --target $(TARGET)
	cp target/$(TARGET)/dist/textpen dist/release/textpen-$(PACKAGE_VERSION)-$(TARGET)
	cargo build --locked --profile dist --no-default-features --target $(TARGET)
	cp target/$(TARGET)/dist/textpen dist/release/textpen-no-terminal-$(PACKAGE_VERSION)-$(TARGET)

# sums has `pencere dist` write, from the six files of dist/release, their SHA256SUMS, the app.json
# and its signature (it signs with the key `pencere key` made: ~/.config/pencere/signing.key, or the
# one PENCERE_SIGNING_KEY names). A terminal that follows textpen reads those two: app.json names the
# file without the drawing for each target, for it draws the editor itself. What the program needs
# of its terminal in app.json comes from the program itself, that file of this machine's target,
# started once. DIST_FLAGS goes to `pencere dist`: --base, --previous.
#
# On release day PENCERE must be a pencere that has `dist` and is the one Cargo.lock takes
# (PENCERE_REF): `make pencere` builds it. A release made with another one has an app.json that
# the pencere textpen is built with did not write. `--opens file,folder` is what makes app.json say
# that textpen takes a file and a folder, so that a terminal can offer it for them: a pencere that
# does not have the flag stops here, and the pin in Cargo.toml moves to one that has it first.
DIST_FLAGS ?=
sums:
	@test -x "$(PENCERE)" || { echo "sums: no pencere at $(PENCERE): make pencere, or PENCERE=<a pencere command that has dist>"; exit 1; }
	"$(PENCERE)" dist --files dist/release --opens file,folder $(DIST_FLAGS) $(PACKAGE_VERSION)
	@n=$$(grep -c . dist/release/SHA256SUMS); test "$$n" = 6 || { echo "sums: dist/release/SHA256SUMS names $$n files, not six: the pencere at $(PENCERE) does not take the -no-terminal- files; \`make pencere\` builds the one Cargo.lock takes"; exit 1; }
	@cat dist/release/SHA256SUMS

# release-prepare sets the version and dates the changelog's Unreleased section.
release-prepare:
	@test -n "$(VERSION)" || { echo "usage: make release-prepare VERSION=<x.y.z>"; exit 2; }
	node tools/release.mjs prepare $(VERSION)

# The files of a release are built on GitHub's machines by pencere's pen-dist workflow, which
# .github/workflows/dist.yml calls at a commit of pencere, and taken here by that commit's
# tools/pen-dist.mjs, fetched into .cache/pen-dist: what builds them and what takes them are of one
# commit (RELEASING.md). The script runs where the signing key is, so it is taken only at a full
# commit that pencere's main has: GitHub serves a fork's commit at the repository's own address too.
# This block is the same in every pen.
PEN_DIST_REF = $(shell sed -n 's|^ *uses: bateri/pencere/\.github/workflows/pen-dist\.yml@\([0-9a-f]\{40\}\)\( .*\)\{0,1\}$$|\1|p' .github/workflows/dist.yml)
PEN_DIST = .cache/pen-dist/$(PEN_DIST_REF).mjs

pen-dist:
	@test "$(words $(PEN_DIST_REF))" = 1 || { echo "pen-dist: .github/workflows/dist.yml must call the pen-dist workflow once, at a full commit"; exit 1; }
	@test -s "$(PEN_DIST)" || { \
		status=$$(gh api "repos/bateri/pencere/compare/main...$(PEN_DIST_REF)" --jq .status) || exit 1; \
		case "$$status" in behind|identical) ;; *) echo "pen-dist: $(PEN_DIST_REF) is not a commit of pencere's main ($$status)"; exit 1;; esac; \
		mkdir -p .cache/pen-dist && \
		curl -fsSL "https://raw.githubusercontent.com/bateri/pencere/$(PEN_DIST_REF)/tools/pen-dist.mjs" -o "$(PEN_DIST).part" && \
		mv "$(PEN_DIST).part" "$(PEN_DIST)"; }

# dist-ci pushes the release commit to release/v<version>, which starts the gate and the build on
# GitHub, waits for the build, and takes its files into dist/release when their attestations say
# the workflow built them from this commit. dist-fetch takes the files of a commit's newest green
# build again (COMMIT=<sha>, HEAD; OUT=<dir>, dist/release). Both are steps of a release: run on
# the maintainer's word.
dist-ci: pen-dist
	node "$(PEN_DIST)" release $(PACKAGE_VERSION)

dist-fetch: pen-dist
	node "$(PEN_DIST)" fetch $(if $(COMMIT),--commit $(COMMIT)) $(if $(OUT),--out $(OUT))

# release takes the gate's result on GitHub for the release commit (check.yml, on Linux and macOS:
# it ran when dist-ci pushed the commit) instead of running it here again, checks again that the
# executables of dist/release were built from that commit, runs the release checks, then tags.
# Nothing is pushed.
release: pen-dist
	node "$(PEN_DIST)" gate
	node tools/release.mjs tag

# publish pushes main and the tag, makes the GitHub release with the files of dist/release, and
# deletes the release branch dist-ci pushed. Publishing: run on the maintainer's word.
publish:
	node tools/release.mjs publish
	-@git push -q origin --delete release/v$(PACKAGE_VERSION) 2>/dev/null
