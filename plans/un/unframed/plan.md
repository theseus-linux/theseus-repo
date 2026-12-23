# Wright Plan: unframed

A Wright (source-based, sandboxed package manager) build plan for **unframed**
(`ufm`) — a Wayland-native image viewer written in Rust on top of the **Optics**
graphics stack (`optics-app` + `optics-window` + `optics-ui` + `optics-gfx`).

- Source repository: <https://github.com/ming2k/unframed>
- Upstream release: `v0.0.4` (tag `0cb2f7b…`)
- License: MIT

---

## 1. Goal & Scope

### What this plan does

- Fetches the published `unframed v0.0.4` source from GitHub and the pinned
  `optics v0.0.120` tree matching its `Cargo.toml` / `Cargo.lock`.
- Forges the Optics C stack in-forge and links it **statically** into the
  shipped binaries.
- Builds the four binaries with `cargo build --release --locked --bins`:

  | Binary | Source file | Role |
  | :--- | :--- | :--- |
  | `ufm` | `src/main.rs` | Primary image viewer (`default-run`) |
  | `unframed` | `src/bin/unframed.rs` | Alias entry point |
  | `ufm-msg` | `src/bin/ufm_msg.rs` | IPC client over the unix socket |
  | `unframed-msg` | `src/bin/unframed_msg.rs` | Alias IPC client |

- Stages the binaries, the desktop entry, and the system-wide default config.

### What this plan does NOT do

- Does **not** depend on the `optics` plan. The bindings and the C libraries
  have to come from the same checkout (see §2), and the repo's `optics` plan
  tracks a different release line, so this plan forges its own pin.
- Does **not** package `samples/`, `docs/`, `scripts/`, or `tools/` — those are
  development material.
- Does **not** run the upstream test suite as a pipeline stage; see §6.

---

## 2. Why unframed pins its own Optics tree

`Cargo.toml` in `v0.0.4` pins Optics via a git dependency with static linkage
enabled by default:

```toml
optics-app = { git = "https://github.com/ming2k/optics", tag = "v0.0.120", features = ["static"] }
```

`Cargo.lock` records the Optics crates at `0.0.120`; the C libraries must be
that same release. Pre-1.0 Optics bakes the **full version into the SONAME**
(`liboptics_gfx.so.0.0.120`), so mixing the system `optics` package with these
bindings cannot work.

Because the plan forges the pinned `optics v0.0.120` tree in-forge and passes
`OPTICS_SOURCE_DIR` / `OPTICS_BUILD_DIR` with `OPTICS_STATIC=1`, it links the
archives statically. The shipped binaries then carry no `liboptics_*` runtime
dependency at all, which is also why there is no `optics:*` entry in
`runtime_deps`.

---

## 3. Version Pinning & Sources

```toml
version = "0.0.4"

# unframed tag archive
url    = "https://github.com/ming2k/unframed/archive/refs/tags/v${VERSION}.tar.gz"
sha256 = "940e4403405fbda041a3f1a6d0f2c224a0e1291c9718210245f9c164e8fa3c2d"

# the Optics C source matching unframed's Cargo.toml / Cargo.lock
url    = "https://github.com/ming2k/optics/archive/refs/tags/v0.0.120.tar.gz"
sha256 = "5e1d4ca4dba5a33aea426d190bc71de1c2af13f4c0b66d9bb80d787602a46a8e"
```

Both sources are pinned by digest; there is no `sha256 = "SKIP"` left. The
Optics version is written literally (not as `${VERSION}`) because it is not the
plan's version: it must track `Cargo.lock`, so a version bump has to touch both
the lockfile and this pin in lockstep.

---

## 4. Dependencies

```toml
build_deps = [
    'rust-bin', 'pkgconf', 'llvm:clang', 'git', 'binutils',
    'meson', 'ninja', 'shader-slang >= 2026.17', 'spirv-tools',
    'wayland-protocols', 'vulkan-headers',
]
link_deps = [
    'fontconfig', 'harfbuzz', 'freetype', 'fribidi',
    'wayland', 'libxkbcommon', 'systemd', 'vulkan-loader',
    'gcc:gcc-libs', 'glibc',
]
```

Why each:

- **`rust-bin`** — Rust 1.75+ toolchain; the crates use edition 2021.
- **`pkgconf`** — every `optics-*-sys` build script locates its module through
  pkg-config (the meson-uninstalled `.pc` files in the Optics build tree).
- **`llvm:clang`** — two jobs: Optics' meson build rejects a C compiler without
  C23 `#embed` (Clang ≥ 19), and the `optics-*-sys` crates run **bindgen**,
  which needs `libclang`.
- **`meson`/`ninja`** — Optics' build system (`meson_version >= 1.8.0`).
- **`shader-slang >= 2026.17` / `spirv-tools`** — Optics compiles its `.slang`
  shaders with `slangc` (`-target spirv`) and validates them with `spirv-val`
  at build time.
- **`git`** — required by Cargo (`CARGO_NET_GIT_FETCH_WITH_CLI=true`) to fetch
  the `optics-app` git dependency.
- **`wayland-protocols`/`vulkan-headers`** — headers the Optics window/gfx
  modules compile against.
- **`binutils`** — `readelf` for the static-link gate in `[pipeline.staging]`.
- **`fontconfig`/`harfbuzz`/`freetype`/`fribidi`** — `liboptics_text` is a
  static dependency of `optics-ui`, but its font stack stays dynamic.
- **`wayland`/`libxkbcommon`/`systemd`/`vulkan-loader`** — ABI-sensitive
  runtime libraries `liboptics_window` links or dlopens.
- **`gcc:gcc-libs`/`glibc`** — C runtime for the Rust/ C mix.

`resvg` + `image` (the only non-Optics Rust dependencies) are pure Rust, so the
Cargo build needs no extra native package.

---

## 5. Pipeline

### configure — configure Optics, static only

```sh
meson setup "${WORKDIR}/optics-build" "${WORKDIR}/source/optics-0.0.120" \
    --buildtype=release \
    -Ddefault_library=static -Dexamples=false -Dtests=false
```

`default_library=static` builds static archives only so the `-sys` crates never
pick up shared objects.

### compile — Optics archives, then cargo

```sh
meson compile -C "${WORKDIR}/optics-build"
cd source/unframed-0.0.4
OPTICS_STATIC=1 \
OPTICS_SOURCE_DIR="${WORKDIR}/source/optics-0.0.120" \
OPTICS_BUILD_DIR="${WORKDIR}/optics-build" \
    cargo build --release --locked --bins
```

`OPTICS_STATIC=1` turns "archives if you can find them" into "archives or fail",
so a host that happens to expose `liboptics_*.so` cannot silently change the
link mode. `OPTICS_SOURCE_DIR` and `OPTICS_BUILD_DIR` point the `optics-*-sys`
build scripts directly at the in-forge build tree. `CARGO_TARGET_DIR` points at
`${WORKDIR}/target`, and staging reads from there.

`build.rs` calls `optics_build::relay_rpaths(...)` to embed the Optics library
directories in the binary; in static mode those directories are empty, so no
build-tree rpath is emitted (the staging gate asserts that).

### staging — install, then gate the link mode

```sh
for exe in ufm unframed ufm-msg unframed-msg; do
    install -Dm755 "$bin/$exe" "$out/bin/$exe"
done
install -Dm644 "$src/files/unframed.desktop" "$out/share/applications/unframed.desktop"
install -Dm644 "$src/files/config"           "$STAGING_DIR/etc/ufm/config"
readelf -d "$bin/ufm"   # must show no liboptics_* NEEDED and no ${WORKDIR} path
```

`/etc/ufm/config` is a real config location, not a guess: `src/config.rs` ends
its candidate list with `/etc/ufm/config` (then `/usr/local/etc/ufm/config`), and
a user copy under `$XDG_CONFIG_HOME/ufm/config` or `$HOME/.config/ufm/config`
takes precedence. Upstream's `scripts/install.sh` only writes the *user* copy;
shipping the system-wide default is this plan's choice.

The gate runs before any strip step: `readelf -d` reads the dynamic section,
which `strip --strip-debug` keeps. It fails the build on either failure mode —
a `liboptics_*.so` `NEEDED` entry (dynamic Optics) or any dynamic entry pointing
into the forge workdir (a leaked build-tree RUNPATH).

---

## 6. Outputs

One output: four binaries + desktop entry + `/etc/ufm/config`, with the font
stack, Wayland/xkbcommon/systemd/Vulkan loader, `gcc-libs`, and `glibc` as
runtime dependencies.

`post_install`/`post_upgrade` run `update-desktop-database -q
/usr/share/applications 2>/dev/null || true` — advisory, because the tool may be
absent on a minimal system.

No icons are packaged: the desktop entry uses the theme icon
`multimedia-photo-viewer`.

---

## 7. Verification

### Static gates

- `wright lint unframed` — plan syntax, dependency graph, output slicing.
- The staging link gate above (no dynamic Optics, no build-tree rpath).

### Build gates

```sh
wright build unframed --until-stage=staging   # inspect the staging tree
wright build unframed --seal                 # .wright.tar.zst
wright check unframed                        # registry + ELF DT_NEEDED probe
```

Optional upstream checks inside the forge source tree (both are headless, so no
compositor is needed):

```sh
cd source/unframed-0.0.4
cargo clippy --all-targets
cargo test --all-targets
```

They are documented rather than wired into `[pipeline.check]` because the suite
exercises image decoding and IPC helpers on the forge host and adds nothing to
the packaged artifact. Add the stage if that trade-off changes.

### Runtime smoke test (host, after merge)

```sh
ufm --version
ufm -d /usr/share/... # any directory of images
ufm-msg "$PID" "rotate by 90" && ufm-msg "$PID" quit
```

`ufm` requires a Wayland session (`WAYLAND_DISPLAY` or `WAYLAND_SOCKET`) and a
Vulkan 1.3 ICD; it intentionally has no X11/XWayland fallback.

---

## 8. Risks & Open Items

- **Version lockstep.** unframed's `Cargo.lock` and this plan's Optics pin move
  together. Bumping unframed means reading the new lock, re-pinning the Optics
  tarball, re-checking the `../optics/crates/*` paths, and re-running the lint +
  forge. A mismatch fails loudly at cargo's path resolution or at the
  `OPTICS_STATIC` verification, not silently.
- **`--locked` + path dependencies.** The lockfile records the Optics crates
  without a registry source, so `--locked` verifies the checkout's versions
  rather than fetching them. That is the intended behaviour, but it also means
  the lockfile is the authority on which Optics release is required.
- **Upstream immaturity.** `v0.0.2` is the second release of a young project;
  the crate layout under `../optics/crates/` and the `build.rs` rpath relay are
  the parts most likely to change between releases.
- **Alias binaries.** `unframed`/`unframed-msg` duplicate the bytes of
  `ufm`/`ufm-msg` (upstream ships both names); they are staged as-is for script
  and desktop-entry compatibility.
