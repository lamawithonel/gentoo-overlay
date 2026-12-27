# lamawithonel's Gentoo Portage overlay

 This repository is a **Gentoo Portage overlay** (third-party
 ebuild repository) for the maintainer's personal use.  It is
 consumed by Portage on Gentoo systems, not built or tested as
 a normal software project.  Repo tooling is managed by `mise`
 (pinned pkgcheck/pkgdev plus check and manifest tasks in
 `.config/mise/config.toml`; test tasks are bash file tasks under
 `.config/mise/tasks/`) with `hk`-managed git hooks
 (`.config/hk.pkl`); run `mise install && mise run setup` once
 after cloning.  All devtool config lives under `.config/`
 because Portage rejects stray top-level files in an overlay.

## Repository layout

 - `metadata/layout.conf` — overlay identity (`repo-name =
   lamawithonel`), `masters = gentoo`, profile formats
   (`portage-2 profile-set`), and required manifest hashes
   (`BLAKE2B SHA512`, additionally `SHA3_512`).  Manifests are
   thin and unsigned; commits are unsigned.
 - `repositories.xml` — overlay metadata for repository
   indexes (name, owner, git sources).
 - `profiles/` — Portage profile tree:
   - `profiles/arch.list` — supported arches (`amd64`,
     `arm64`).
   - `profiles/profiles.desc` — registered profiles and their
     stability.  Every profile shipped to users must be listed
     here.
   - `profiles/custom/` — user-facing profile sets:
     `base`, `plasma/{desktop,laptop}[/selinux]`,
     `server/arm64/{rpi3,rpi4}`.  All chain up through
     `lamawithonel:custom/base` to a stage-3-style Gentoo
     profile (e.g. `gentoo:default/linux/amd64/23.0/desktop/
     plasma/systemd`) via `parent` files.
   - `profiles/features/selinux/systemd` — a feature overlay
     profile pulled in via `parent` from SELinux variants.
 - Ebuild packages, all following the standard Gentoo
   `<category>/<pkg>/<pkg>-<ver>.ebuild` + `metadata.xml` +
   `Manifest` layout:
   - `acct-group/radiance/`, `acct-user/radiance/` -- the service
     account for sci-ml/radiance (home `/var/lib/radiance`, groups
     `render` and `video`).
   - `acct-group/strata/`, `acct-user/strata/` -- the service
     account for sci-ml/strata (home `/var/lib/strata`, groups
     `render` and `video`).  EAPI 9, as the acct eclasses allow
     and ::gentoo's sci-ml/ollama accounts use.
   - `app-admin/snapraid-mergerfs-setup/` — helper scripts and
     docs for a SnapRAID + mergerfs array.
   - `dev-lang/mojo/` — the Mojo compiler and stdlib, built
     from source with upstream's Bazel wrapper (pinned commit;
     `RESTRICT=network-sandbox`).
   - `dev-mojo/max-bin/` — Modular's closed MAX + prebuilt Mojo
     compiler stack, repackaged from PyPI wheels (proprietary
     license in `licenses/`, `RESTRICT="mirror bindist strip"`;
     binaries are x86-64-v3-only).  GPU codegen exists only
     here, never in the from-source `dev-lang/mojo`.
   - `media-fonts/bitter-pro/` — the Bitter Pro typeface
     (`inherit font`; successor to the deleted upstream of
     media-fonts/bitter).
   - `sci-ml/radiance/` -- the Radiance inference server (ROCm
     only), served by one `radiance.service` for all models.
     Its plugins are in `/usr/$(get_libdir)/radiance`.  Three
     patches make 127.0.0.1 the default address, add the
     `RADIANCE_OFFLINE` switch to the downloader, and leave out
     the code under LFM-1.0 and Fastino-Community unless
     `USE=liquid-d1` or `USE=glide` is set; each carries its test
     in upstream's C++ suite.
     `files/radiance-clang23-builtins.h` reaches every HIP unit
     through `HIPFLAGS`.  `AMDGPU_FLAGS` lists only targets whose
     kernels Clang 23 has built.  2.13.0 has built, passed
     `src_test`, and installed into an image under Portage three
     times: for gfx1100 and for all nine targets, from the archive
     of upstream's Codeberg repository, which is gone, and for
     gfx1201 from the archive that `SRC_URI` names.  That one is
     from a one-time read-only copy and has the same files.  No
     kernel has run on a card.
   - `sec-policy/selinux-radiance/` -- SELinux policy for
     sci-ml/radiance, one ebuild.  It needs base policy 2.20260922
     or later, which labels `/dev/kfd` itself, so it loads no
     label for that device.  The `radiance_t` domain is
     permissive.
   - `sci-ml/strata/` -- the Strata LLM engine (ROCm only) and
     its OpenAI-compatible server: a read-only tree in
     `/usr/lib/strata`, served by `strata@<tag>.service`.  The
     engine's CMake root is upstream's `engine/`, and the server
     and setup live in `terminal/`.  One packaged-mode patch,
     shared with 9999, moves every write to `/var/lib/strata`;
     `strata-setup` writes the configs.  A second patch passes
     short vectors to the bf16 WMMA builtins for Clang 23.
     Six USE flags, off by default, build engine programs of
     their own into `/usr/lib/strata/engine/strata-<flag>`, and
     `engine/BUILD.json` lists them in `"engines"`: `inkling`,
     `dsv41`, and `hy4` as extra targets of the main build, and
     `glimmer` (`engine/src/glimmer`), `nemochonk`
     (`engine/src/nemochonk/hip`, target `ncx`), and `ling32`
     (`engine/src/ling32`) from CMake roots of their own in
     `${WORKDIR}/engine-<flag>`.  The `hy4` and `ling32` builds
     each carry a patch that drops forced AVX2 flags when
     `STRATA_ISA_FLOOR` is set.  Qwen4 is left out: it needs a
     second main-engine build and more than one setup patch.
     Portage built all six together, and `dsv41` alone, for
     gfx1100; none has loaded a model.  `files/strata-gentoo.md`
     says what is untested.
   - `sec-policy/selinux-strata/` -- SELinux policy for
     sci-ml/strata.  Its version tracks the base policy.  The
     module's own files carry Fedora's `hsa_device_t` for
     `/dev/kfd`, and the 2.20260616 ebuild uses them as they
     stand, capping the base below the next patch bundle because
     two labels for one path fail the policy load.  From
     2.20260922 the base labels `/dev/kfd` itself, so the
     2.20260922_p1-r2 ebuild carries a `POLICY_PATCH` that
     switches the module to `xserver_misc_device_t`, and its
     pkg_postinst reloads every module so the new base loads.
     The shared `strata.fc` labels the six engine programs of
     their own (`/usr/lib/strata/engine/strata-<family>`)
     `strata_exec_t`; the r2 revisions of both versions are the
     first with that label, so sci-ml/strata's atom must exclude
     2.20260922_p1-r1.
     ::gentoo keywords both base versions stable on amd64 and
     arm64; keep both ebuilds until the maintainer drops the
     older one.

## Conventions

 - **EAPI:** 8 for ebuilds and profile `eapi` files.  EAPIs
   0–4 are banned and 5–6 are deprecated per `metadata/layout.
   conf`; do not introduce them.
 - **Profile inheritance** is via `parent` files (one entry
   per line, `repo:path` for cross-repo, `..` for relative).
   When adding a new profile directory, also add: `eapi`,
   `parent`, and a `profiles.desc` entry (with arch and
   stability `stable` or `exp`).
 - **Profile customization** lives in the standard Portage
   files: `make.defaults`, `packages`, `package.use`,
   `package.use.{force,mask}`, `package.accept_keywords`,
   `package.mask`, `package.unmask`, `use.mask`.  The
   `package.use*` and `package.accept_keywords` directories
   are split per-category (one file per category, e.g.
   `sys-kernel`, `dev-python`); keep that split when adding
   entries.
 - **Maintainer metadata:** every `metadata.xml` uses
   `<maintainer type="project">` with
   `lucas.yamanishi@gmail.com` / `Lucas Yamanishi` and a
   `<remote-id>` matching the upstream (typically GitHub).
 - **Ebuild headers:** Gentoo Authors copyright + GPL-2
   notice, blank line, then `EAPI=7`.
 - **Keywords:** new ebuilds should use unstable keywords
   (`~amd64 ~arm64`, etc.) matching `profiles/arch.list`.
 - **License preference:** keep `LICENSE=` accurate to
   upstream; `OFL-1.1` for fonts, etc.
 - **`.gitignore`** excludes generated metadata
   (`metadata/md5-cache/`, `metadata/pkg_desc_index`,
   `profiles/use.local.desc`); never commit those.

## Working with this overlay

 - Validate ebuild/profile changes locally with
   `mise run check` (`pkgcheck scan --exit`) from the overlay
   root.  Regenerate manifests with `mise run manifest`, which
   uses the repo-local distdir and fails if a Manifest changed.
   The pre-commit hook runs both against the staged changes.
 - Shell helpers shipped in `files/` have bats specs in
   `.config/tests/`; run them with `mise run test-shell`.
 - **Test builds** run through `mise run test-mojo` (one build),
   `mise run test-matrix` (USE-flag matrix), or
   `mise run test-strata` (sci-ml/strata, or any `EBUILD=`),
   which build the working tree via `PORTAGE_REPOSITORIES` —
   never the installed copy of the overlay.  Constraints,
   enforced by the task and by gitignored
   `.config/mise/config.local.toml` host config:
   - `PORTAGE_TMPDIR` and `DISTDIR` live under `.cache/agents/`
     (never system paths; build trees can reach ~8 GiB).
   - Builds are memory-capped with `choom -n 1000` so a runaway
     compile dies before the desktop does.
   - Core cap: set `MAKEOPTS` per host in the gitignored
     `.config/mise/config.local.toml`; never commit a host's
     value.
   - `TEST_MARCH` is required: dev-lang/mojo's upstream build
     defaults to `-march=x86-64-v3` and appends user CFLAGS
     after it, so a host older than v3 SIGILLs unless an
     explicit supported `-march` (e.g. `x86-64-v2`) is passed.
     Set it in `.config/mise/config.local.toml` next to
     `MAKEOPTS`.
   - sci-ml/strata's specs also run outside Portage with the
     mise-managed `pytest` (`mise exec -- pytest`, rooted at the
     patched tree's `terminal/`), which carries upstream's pinned
     requirements.  Under `FEATURES=test`,
     src_test needs the system `dev-python/pytest` instead.
 - To rebuild metadata cache (only for local use; do not
   commit): `egencache --update --repo=lamawithonel
   --jobs=$(nproc)`.
 - This overlay is registered on consumer systems via
   `repositories.xml` / `eselect repository`; profile paths
   are referenced as `lamawithonel:custom/<...>`.

## Indentation

 `.editorconfig` is authoritative.  Profile files use soft
 tabs (spaces) at 4-space width, including column-aligned
 files such as `profiles/profiles.desc` and `package.use`
 entries.  The only exceptions are
 `profiles/custom/base/make.defaults` and
 `profiles/custom/plasma/make.defaults`, which align values
 with hard tabs and end with a `# vi:ts=8:sw=8:noexpandtab`
 modeline; preserve both.  Ebuilds, eclasses, and shell
 files (including the mise file tasks) keep hard tabs.
