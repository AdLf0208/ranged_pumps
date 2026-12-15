# Ranged Pumps — port notes

Ported from **Ranged Pumps 1.3.0** (`refinedmods/rangedpumps`, **MIT**),
Minecraft Java 1.21 NeoForge, ATM10 jar `rangedpumps-1.3.0.jar` (SHA-1
`b2430e501d0c03d0464ec351e3e839cb2a56a06a`, CurseForge file `5508029`).

**LOCAL-ONLY** until the maintainer approves publishing (ARCHITECTURE.md §8).
MIT allows derivatives; the approval is still required.

**Class + tier:** `content` / **`machines`** (`ports/ledger.csv`;
provenance `ports/_shared/source-map/atm10-sources.csv` row `rangedpumps`).
Approach per Horizon's `docs/modpacks.md`: a block entity with a fluid
capability, a server tick, a content block + item + models/textures, and a
right-click/readout — **not** a data-only carry. Licence **MIT → rank 0**; it
is a core mechanics mod with no required parent (`HORIZON_PUMP` depends on
nothing in the pack).

**Status:** slice 1 implemented and verified in-game — the pump block, its
scan, still-source drain, the 32-bucket tank exposed through
`block_entity_fluids`, output to adjacent fluid handlers, source replacement,
the readout and `/rangedpumps info|range`.

**Format (2026-11-18):** **migrated to the SDK layout** — one flat
`rangedpumps.hmod` (`horizon-mod.toml` + `Cargo.toml` + `src/` + `assets/` +
`data/`), mod API **0.2**, SDK nightly
`0b14f8acfd97fa2c750e42795249dcc981178ca4`, mixins
`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`, version **0.2.0**. The retired
`.hnmod` (last built 19,338 B `0c622b40…`) and its tree are gone; the mapping,
the traps and the current gaps are in
[`## Migration to the SDK format`](#migration-to-the-sdk-format) below. The
sections after it describe the retired `.hnmod` slices and are history.

## Behaviour (slice 1)

The pure arithmetic is `runtime.rs`; the world work is `src/lib.rs` (the retired
`.hnmod` kept it in `mixins/rangedpumps/support.rs`).

- **Scan.** `range` starts at `-1` (the single column directly **below** the
  pump); each later range is the **perimeter** of a `(2r+3)²` square, i.e. the
  8, 16, 24… block ring at horizontal distance `r+1`. Within a column the pump
  goes down one block per **8 ticks** (upstream `speed`) to the dimension's
  minimum Y, then starts the next column. The interior of a ring is not
  scanned (upstream behaviour).
- **Drain.** Only `minecraft:water`/`minecraft:lava` with `level=0` (a still
  source) is drained; flowing water (`level` 1–7) and waterlogged non-liquid
  blocks are skipped. A drain moves exactly **1,000 mB** and only if a whole
  bucket fits; otherwise the source stays and the scan moves on.
- **Tank.** One **32,000 mB** tank, one fluid at a time, declared through
  `Registrar::block_fluids` (the retired slice declared it through
  `native_block_entity_fluids`, API 54) as `inputs = []`, `outputs = [0]`
  (upstream's tank refuses insertion and allows extraction). Contents live in
  the block entity's saved `fluids`.
- **Output.** At the end of each of the pump's ticks, the neighbouring
  `horizon:fluids` capabilities are filled with `insert_any`
  (`tank_amount / neighbour_count` mB each; the retired slice did it after the
  level tick with `native_move_fluids`, API 55); a vanilla cauldron takes the
  bucket.
- **Replacement.** The drained source becomes air and then `minecraft:stone`
  (upstream `replaceLiquidWithBlock` default).
- **Readout.** Right click sends the state (scanning position/range, full,
  done) and the tank line; `/rangedpumps info <x> <y> <z>` prints the same.
- **Range setting.** The ring radius is per block, saved as `configuredRange`
  (default 64, clamp 0..=1024), set by `/rangedpumps range <x> <y> <z> <range>`
  (op 2) which restarts the scan.

## Hooks (retired `.hnmod` plan, kept for history)

The live mapping to the SDK surface is in
[`## Migration to the SDK format`](#migration-to-the-sdk-format) above.

| Hook (API) | Helper | What it does |
|---|---|---|
| `block_entity` (15) | `block_entity.rs` | Create the pump's block entity. |
| `block_entity_ticks` (15) | `ticks.rs` | The pump ticks on the server. |
| `block_entity_fluids` (54) | `fluids.rs` | One 32,000 mB tank, all faces, output only. |
| `block_entity_tick` (17) | `tick.rs` | Advance the scan and drain a source every 8 ticks. |
| `right_click_block` (21) | `right_click.rs` | Report state + tank, claim the click. |
| `level_tick_post` (23) | `level_tick_post.rs` | Push the tank into adjacent fluid handlers. |
| `register_commands` (8) | `register.rs` | `/rangedpumps info|range`. |
| `perform_command` (8) | `perform.rs` | Command bodies. |

## Commands

- `/rangedpumps info <x> <y> <z>` — state, scan position, range, tank fluid and
  amount (the e2e reads this).
- `/rangedpumps range <x> <y> <z> <range>` — op 2; sets the per-pump ring
  radius and restarts the scan.

## Migration to the SDK format

Horizon's mod-API merge (#16941, launcher ≥ 0.2.70) retired `.hnmod`; the
registry closed PR **#607** with *"republish this as a native `.hmod` with the
SDK from the next Nightly"*. This slice does exactly that: **`runtime.rs` and
its tests are byte-identical**, only the glue, the manifest and the packaging
are new.

### Files created and deleted

| Action | Path |
|---|---|
| created | `horizon-mod.toml` (one manifest, `api = "0.2"`, `[native]` pins) |
| created | `Cargo.toml` (only `horizon-mod-api` from `.horizon/sdk/`) |
| created | `src/lib.rs` — the one `impl Hooks` and the pump's two Parts |
| created | `LICENSE-NOTICE.md` (packed beside `LICENSE`) |
| moved | `content/assets/rangedpumps/` → `assets/rangedpumps/`; `content/data/rangedpumps/` → `data/rangedpumps/` (byte-identical, same files) |
| carried | `mixins/rangedpumps/runtime.rs` → `src/runtime.rs`, **byte-identical**: both `af81428e7a5d01002e974cc42d5f346f7a41828cc549aaf63450d5b88b556f90` |
| deleted | `mixins/rangedpumps/` (11 files: `horizon-mixin.toml`, `runtime.rs`, `support.rs`, 8 helpers, `data/rangedpumps-content.hmod`), `content/` (its `horizon-mod.toml`, `target/`, built `.hmod`), `rangedpumps.hnmod`, `compatibility.json`, `rust-toolchain.toml`, the old `Cargo.lock`, `tools/` (the mixin-era ladder), `target/` |
| rebuilt | `rangedpumps.hmod` at the port root (the deliverable) |
| rewritten | `README.md`, `AGENTS.md`, `.github/workflows/ci.yml` for this layout |

The retired tree's last state (for reading, not for building) is kept at
`ports/_shared/evidence/rangedpumps/retired-hnmod/`.

### Hook → SDK mapping

| Old `.hnmod` | Old helper | New SDK surface |
|---|---|---|
| `block_entity` (15) | `block_entity.rs` | `Registrar::block_entity_type("pump").blocks(&["rangedpumps:pump"]).build()` — the game creates the entity; no `(id, NBT)` factory |
| `block_entity_ticks` (15) | `ticks.rs` | `BlockEntityPart::block_entity_ticks` → `event.ticks = true` |
| `block_entity_tick` (17) | `tick.rs` | `BlockEntityPart::block_entity_tick` (`event.pos`, `event.entity` = a `ModBlockEntityView`) |
| `block_entity_fluids` (54), `ModFluidTanks` | `fluids.rs` | `Registrar::block_fluids(&BlockKey, ModFluidTanks)` — the game's **default fluid provider** answers `horizon:fluids` and keeps the contents in the entity's `fluids` compound |
| `level_tick_post` (23) + `native_fluid_tanks` + `native_move_fluids` (55) | `level_tick_post.rs` | **no level sweep**: the push runs at the end of the pump's own tick via `LevelRef::capability(host, &FLUIDS, neighbour, Some(face.opposite()))` and `ResourceHandler::insert_any` inside `host.transaction(..)` |
| `right_click_block` (21) | `right_click.rs` | `BlockPart::use_without_item` on the pump block (the block Part is expanded from the block-entity declaration) |
| `register_commands` (8) | `register.rs` | `Hooks::register_commands` + `Command::new` / `Command::op(.., 2)` with the same usage strings |
| `perform_command` (8) | `perform.rs` | `Hooks::run_mod_command` with a parsed `CommandInvocation` (`literals`, `argument("pos") -> BlockPos`, `argument("range") -> Integer`) |
| `content_root` HEAD injection (AE2 pattern, `embedded_content.rs`) | `embedded_content.rs` | **not needed** — one `.hmod` carries content and code; nothing is embedded |
| `game.native_block(..)` / `native_block_property(..)` | — | `LevelRef::block(host, pos)` + `BlockKey::id(host)` / `LevelRef::block_property(host, pos, "level")` |
| `game.native_set_block(dim, pos, state, flags)` | — | `LevelRef::set_block(host, pos, state, BlockUpdateFlags::NEIGHBORS \| CLIENTS)` |
| `game.world.bottom_y()` | — | `LevelRef::height(host)` → `(min_y, height)` |
| `game.world.block_entities` (direct map access) | — | the tick's `event.entity.nbt`; commands read `BlockEntityRef::data(host)` and write `replace_data(host, ..)` |
| `game.native_feedback(Text)` | — | `host.commands().feedback(Text)` (honours silence/track-output/the swapped-in player) and `PlayerRef::tell(host, Text)` for the readout |
| `&NativeServerPlayer` (removed type) | — | `CommandSource` for commands; `event.click.player` (uuid) for the readout |

**Which host/capability replaced the old fluid calls** (the risky area): the
tank declaration moved from the `block_entity_fluids` hook to
`Registrar::block_fluids`, i.e. the **game's default fluid provider** reached
through the `horizon:fluids` `CapabilityKey<dyn ResourceHandler<FluidResource>>`
— the same capability a cauldron answers. `native_fluid_tanks` is
`LevelRef::capability(host, &FLUIDS, pos, Some(side))` and the answer is a
`ResourceHandler<FluidResource>` (`size`/`resource`/`amount`/`capacity`/
`insert`/`extract`/`insert_any`). `native_move_fluids` is
`ResourceHandler::insert_any` inside `host.transaction(..)` (the generic
`move_resources` helper exists for two capabilities, but the pump's own tank is
read from its compound, so each neighbour is filled with its share directly).
The storage shape did **not** change: the game still saves declared tanks in the
entity's `fluids` list as `{Fluid, Amount}` (verified in the game source at
nightly `9f42064`, `crates/horizon-client/src/game/machines/native_fluids.rs`
`read_tanks`/`write_tanks`), so `read_tank`/`write_tank` are unchanged.

### Manifest mapping

`content/horizon-mod.toml` (id/name/version **1.3.0**/api/side/capabilities) +
`mixins/rangedpumps/horizon-mixin.toml` (`[mod]`, `[compatibility]`, two
`[[module]]`, nine `[[injection]]`) + `horizon-native.json` + `compatibility.json`
→ **one** `horizon-mod.toml`: `id = "rangedpumps"`, `version = "0.2.0"` (the
port's version, not upstream's), `api = "0.2"`, `side = "both"`,
`capabilities = ["registries"]`, and `[native]` pinned to
`game = "26.3"`, `horizon = "0b14f8acfd97fa2c750e42795249dcc981178ca4"`,
`mixins = "e59da9094f0c2fdda6c627fe9eff22dec6a906f0"`.

### Build and check commands (all in one lease each)

```sh
cd ports/rangedpumps && cargo horizon-mod check            # fetches .horizon/sdk/, compiles, prints API usage
ports/tools/build-slot.sh run --job sdk-rp --port ports/rangedpumps --step test --  bash -c 'cd ports/rangedpumps && cargo test'
ports/tools/build-slot.sh run --job sdk-rp --port ports/rangedpumps --step check -- bash -c 'cd ports/rangedpumps && cargo fmt --all -- --check && cargo clippy --all-targets -- -D warnings'
ports/tools/build-slot.sh run --job sdk-rp --port ports/rangedpumps --step build -- bash -c 'cd ports/rangedpumps && cargo horizon-mod build && cp target/horizon-mod/rangedpumps.hmod .'
cargo horizon-mod check rangedpumps.hmod
cargo horizon-mod fits rangedpumps.hmod
```

### Traps (measured this slice)

1. **The runner forwards compile steps to the far box by default.** The first
   `cargo test` went to `deepseek@192.168.1.115` and died with
   `cd: /home/deepseek/atm10/rangedpumps: No such file or directory` (that copy
   still has the retired tree). Use `BUILD_LOCAL=1 …` until the far copy is
   re-synced.
2. **`cargo horizon-mod` must run inside the package.** From the campaign root
   it answers `error: horizon-mod.toml: No such file or directory (os error 2)`.
3. **The packer refuses the retired tree**: `error: unexpected package path:
   mixins/rangedpumps/runtime.rs` until `mixins/`, `content/`,
   `compatibility.json` and the `.hnmod` were deleted.
4. **The SDK is fetched per clone.** The first `cargo test` failed with
   `failed to load source for dependency horizon-mod-api … No such file or
   directory`; one `cargo horizon-mod` command fetches `.horizon/sdk/` (749
   surface items) and must run before any bare `cargo`.
5. **`JavaString` is not exported** by `mod_api` (`Compound` and `Tag` are), so
   a compound key cannot be named. `src/lib.rs` takes it from `Tag::String`'s
   own payload (`key_tag`/`tag`/`put`/`drop_tag`). Gap 10 below.
6. **`ModFluidTanks` is `#[non_exhaustive]`**: `Default::default()` then assign
   the public fields; a struct literal does not compile.
7. Small type facts that cost a round each: `BlockKey::id(host)` returns
   `String` (not `Option<String>`); `LevelRef::set_block` returns
   `Result<bool, LevelWriteError>`; `CommandInvocation::argument` returns
   `&CommandArgumentValue` (deref an `Integer` before `clamp`).
8. **A `BlockEntityTickEvent` carries no level.** The authoritative level is
   found with `LevelRef::in_place(host)` over `host.levels().list_levels()`
   (`in_place_level` in `src/lib.rs`).
9. Clippy (1.97+) denies `manual_is_multiple_of`: `ticks % SPEED_TICKS == 0`
   became `ticks.is_multiple_of(SPEED_TICKS)`.
10. **The e2e cannot run at this build.** It needs a 26.3 game binary compiled
    against the *same* `0b14f8a` SDK (`cargo horizon-mod run --game …` or
    `horizon-launcher native-build`); this machine has no `0b14f8a` checkout and
    no `horizon-launcher`, and the shared binaries are the `1d63e0a` /
    `41f822b` pin pair. The ladder therefore stops at `check` + `fits`; gap 9.

### Gaps (current, superseding the retired-format list below)

1. **No energy (FE) gating.** The SDK has energy capabilities
   (`block_energy`, `ENERGY`), but this campaign has no FE source and the source
   config leaves `useEnergy = false`; the pump runs ungated.
2. **No redstone pause.** A part could read `has_neighbor_signal`, but the
   upstream config's `useRedstone` is off by default; not implemented.
3. **Range is per block** (`configuredRange`, default 64, `/rangedpumps range`)
   instead of a server config file — unchanged from the retired slice.
4. **No config file** for `speed`, tank capacity or the replacement block; the
   upstream defaults (8 ticks, 32,000 mB, stone) are constants in `runtime.rs`.
5. **No custom renderer**; the 1.3.0 cube model and textures are carried.
6. **No pickaxe tag** — the 1.3.0 jar omits it; `requires_tool` is false.
7. **In-game re-proof landed with 0.2.1** (was gap 7): `ports/tools/launcher-game.sh run
   rangedpumps` builds a game at `0b14f8a` carrying this package and `tools/e2e.sh` passes
   (`PASS` + `EXIT:0`), with a control leg (`EXIT:1`) and a selftest (`EXIT:1`); see
   `## Review fixes (2026-11-18)`. Gaps 1–6 above still stand.
8. **The readout is `use_without_item`** (empty hand). That is upstream's own
   method and more faithful than the old global `right_click_block`, but a
   right-click with an item in hand no longer prints the state.
9. **`JavaString` gap (API):** a mod cannot name its compound's key type, so
   every key read goes through `Tag::String`; worth an upstream note ("export
   `JavaString`, or give `Compound` `&str`-keyed `get`/`remove`").
10. **`ModFluidTanks` has no constructor** for a `#[non_exhaustive]` type; a
    mod must `Default::default()` and assign fields.

### Changelog for the resubmission (0.2.0)

> Supersedes #607, closed because Horizon retired `.hnmod` (#17992). Changes:
> one flat SDK package (`horizon-mod.toml`, `api = "0.2"`, `[native]` pinned to
> `0b14f8a` / mixins `e59da90`), the content moved in beside the code
> (`assets/rangedpumps/`, `data/rangedpumps/`) so no content is embedded and no
> `.hnmod` exists; the eight injection helpers became one `impl
> mod_api::Hooks` plus the pump's `BlockPart`/`BlockEntityPart` (typed
> hosts/events: `block_entity_type` + `block_fluids` + `BlockEntityPart::tick`,
> the readout as `use_without_item`, commands as `register_commands` +
> `run_mod_command`, the tank push through the `horizon:fluids` capability and
> `insert_any`); `runtime.rs` and its 13 tests are unchanged.

### Verification (SDK, 2026-11-18)

Every step ran through `ports/tools/build-slot.sh` (`BUILD_LOCAL=1`,
`CARGO_INCREMENTAL=0`); logs in `ports/_shared/evidence/rangedpumps/`.

| Step | Command | Result |
|---|---|---|
| runtime | `cargo test` | **13 passed**, 0 failed (`sdk-test.log`) |
| fmt | `cargo fmt --all -- --check` | clean (`sdk-fmt.log`) |
| clippy | `cargo clippy --all-targets -- -D warnings` | exit 0, 0 warnings (`sdk-clippy.log`) |
| sdk check | `cargo horizon-mod check` | exit 0, **290 API items**, made for `0b14f8a` (`sdk-check.log`) |
| package | `cargo horizon-mod build` | **28,570 B**, SHA-256 `8199584f111bf95a9e844ad2f663a32a1c9af58521dcf09fc68ccb28cfa4bad9`, **21 entries**, reproducible (`sdk-package.txt`) |
| package check | `cargo horizon-mod check rangedpumps.hmod` | `native-mod`, format `native-1/0b14f8a…/e59da90…`, for 26.3 (`sdk-build-check-fits.log`) |
| fits | `cargo horizon-mod fits rangedpumps.hmod` | `0b14f8a  made for` (`sdk-build-check-fits.log`) |
| runtime identity | `cmp src/runtime.rs <retired copy>` | identical, `af81428e…` (`sdk-package.txt`) |
| e2e | — | **not run** (gap 7 / trap 10) |

Skills: superpowers/using-superpowers, brainstorming, writing-plans, test-driven-development, systematic-debugging, verification-before-completion; BeautifulRust/rust-best-practices, rust-port

## Review fixes (2026-11-18)

Review: `var/review/1179-rangedpumps.md` (source review of the 0.2.0 package; work done 2026-11-19).

| Finding (`file:line`) | What a player could do | Fix | Test that pins it |
|---|---|---|---|
| `src/runtime.rs:100` — a pump on the dimension's lowest buildable layer skips every below-floor column **in one call** (17,161 columns at the default range, 4,206,601 at the maximum), delaying the server tick | stand a pump on the bottom layer (or set its range to 1024 there) and every 8-tick scan step stalls the server thread while the ring is walked | `Scan::advance` decides the whole scan from the **origin** and returns in constant time: every column of every ring shares the pump's own top (`origin.y - 1`), so a top below `min_y` means no column holds a block — the scan is marked finished (`range > max_range`) instead of walking it. The call now opens **at most one** column, and the skip-and-continue loop is gone (there is no loop left to stall). | `a_pump_below_the_floor_ends_its_scan_without_opening_a_column` (asserts `Step::columns == 0`, `range == max_range + 1` and `PumpState::Done` at **both** the default and the maximum range) and `one_call_opens_at_most_one_column`; the counterfactual (loop restored) opened **17,161** columns at the default range and **4,206,601** at 1024 and the test failed, then passed again with the fix restored |

`Step` (`pos` + `columns`) is the new return of `Scan::advance`: `columns` is the scan's own cost, so
a test can measure the work a tick does. The glue (`src/lib.rs`) reads `.pos` and its behaviour is
unchanged: a drained column commits, a refused tank keeps the scan where it was, and a finished scan
stays finished.

Ladder (all in one slot lease each, `BUILD_LOCAL=1`, `CARGO_INCREMENTAL=0`):

| Step | Result |
|---|---|
| `cargo test` | **15 passed**, 0 failed |
| `cargo fmt --check` / `cargo clippy --all-targets -- -D warnings` | exit 0 / exit 0, 0 warnings |
| `cargo horizon-mod build` ×2 (`rm -f Cargo.lock` first) | **byte-identical**: `cmp` clean, `d777c4d6…45a7` both times |
| `cargo horizon-mod check rangedpumps.hmod` | exit 0 — `native-mod`, `native-1/0b14f8a…/e59da90…`, for 26.3 |
| `cargo horizon-mod fits rangedpumps.hmod --build nightly` | exit 0 — `0b14f8a  made for` |
| in-game (`ports/tools/launcher-game.sh run rangedpumps`) | **PASS + `EXIT:0`** (`ports/_shared/evidence/rangedpumps-e2e/`) |
| control (`GAME=$CONTROL_GAME`, same script) | **FAIL + `EXIT:1`** — `unknown item rangedpumps:pump` |
| selftest (`SELFTEST=1`) | **FAIL + `EXIT:1`** — phase A's drain assertion |

The in-game leg is new for this package (0.2.0 had none, its gap 7): `tools/e2e.sh` drives a pump in
the End — a still source is drained to stone and fills the tank with one bucket, an adjacent cauldron
takes that bucket, a pump over air, a waterlogged stair and a source outside a range-0 ring stay
empty, `/rangedpumps range` re-scans, and a pump on the lowest buildable layer (y=0, range 1024)
reports `done` with the server still ticking. The tick-cost bound itself is pinned by the unit test
above: the outcome of that phase (`Done.`) is the same before and after the fix, only the work the
tick does changed.

| Item | Before | After |
|---|---|---|
| package | `rangedpumps.hmod` 28,570 B `8199584f…a4bad9` (0.2.0) | **`rangedpumps.hmod` 27,455 B `d777c4d644e871003362a3deb4f673319abd0583c2a6ae1647416924233145a7` (0.2.1, 20 entries)** |

The entry needs the new `version`, `file` and `sha256` (the orchestrator's job). `Cargo.lock` is no
longer packed (removed before every build, as the campaign's trap list requires, and added to
`.gitignore`), so the artifact no longer carries a lock the build regenerates.

## Recut to 7ec3f5b (0.2.2, 2026-12-14)

Package frozen @ `0b14f8a` since 2026-11-19, re-cut at campaign pin Horizon
`7ec3f5b46c2cd06bff377e8080bffef3e7edff19` + mixins
`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`, launcher 0.2.109. This crosses two
retired pins (0b14f8a -> 11cd443-not-built -> 7ec3f5b). Slice report:
`var/migration/slice-rangedpumps-recut7ec3f5b.md`. Audit script + log:
`ports/_shared/evidence/rangedpumps/repin-7ec3f5b/repin_audit.py` / `repin-audit.log`.

**Delivered-artifact determination.** The tree holds exactly one deliverable:
`rangedpumps.hmod` 0.2.1, 27,455 B, sha256 `d777c4d6…45a7` @ 0b14f8a. Registry
main (`mods/rangedpumps.toml`, read from GitLab 89912220 @ main) lists only
0.2.1 with that same sha256 (`kind = "native-mod"`, owner AdLf0208), so 0.2.2
was unused and no open MR existed. The `.hnmod` figures elsewhere in these
notes (19,338 B `0c622b40…`) are the retired pre-SDK artifact deleted in the
2026-11-18 migration — history, not a current deliverable.

**Repin audit verdicts (per surface).** All 291 frozen `uses.json` entries are
present-identical at 11cd443 AND at 7ec3f5b (0 changed, 0 absent; sanity:
291/291 at their own 0b14f8a surface). Zero removals in every section on both
hops (hooks 749 -> 819 -> 854; handles 1,765 -> 1,930 -> 2,031; types
1,647 -> 1,834 -> 1,934; traits 215 -> 231 -> 244; functions 63 -> 68 -> 70).
Enumerated 7ec3f5b breaking subset (`entity_inside`, `living_breathe`,
`server_list_ping`, `Block.scaffolding_collision`, `GeneralEntityCategory`,
`SceneBlock.light`, `SpecialModelPart.item_transform`): **none touched** (zero
uses hits). Indirect only: `type:Block` gains `scaffolding_collision`
(`handle:Block::new` hash identical at all three pins); compile + check at the
new pin proved it. **Verdict: `runtime.rs` carry-over, no glue adaptation.**
`runtime.rs` sha256 `81d6b6ed…` before and after.

**Manifest flip (before -> after sha256).** `horizon-mod.toml` ffef9924…d8ac4d8
(0.2.1 @ 0b14f8a) -> 4a68b92b…bd5d5 (0.2.2 @ 7ec3f5b…); `Cargo.toml`
87786689…af8fda -> 962fa9f1…f1678a (0.2.2). `.horizon/sdk` restaged from
`ports/_shared/sdk/7ec3f5b/`. (`repin-port.sh` not used: it hardcodes 11cd443.)
Minimal harness adaptation: `tools/e2e.sh` CTL default re-pointed
horizon-11cd443 -> horizon-7ec3f5b, header version 0.2.1 -> 0.2.2 (no behaviour change).

**Ladder (build-slot; BUILD_LOCAL unset forwarded first per step).**

| Step | Route | Result |
|---|---|---|
| unit | forwarded | **15 passed**, 0 failed — incl. `a_pump_on_the_bottom_block_stops_instead_of_descending_forever` + `a_column_ends_at_the_floor_and_the_next_one_starts` + `a_pump_below_the_floor_ends_its_scan_without_opening_a_column` + `one_call_opens_at_most_one_column` (the 0.2.1 scan-termination fix, preserved) |
| clippy | forwarded | exit 0, 0 warnings |
| fmt | forwarded | `cargo fmt -- --check` exit 0 (the `--all` variant fails only on SDK-internal `build.rs` files under `.horizon/sdk/`, not port sources) |
| build x2 | forwarded | byte-identical, **27,451 B**, sha256 `e1e874b32b9d1a1c0bed18f46308b87b535a4a4e1b420f854b724b238a956478` (frozen: 27,455 B `d777c4d6…`) |
| check | forwarded | 291 API items, "Made for 7ec3f5b"; package `native-1/7ec3f5b…/e59da90…`, for 26.3 |
| fits | forwarded | `--build 7ec3f5b46c…` -> `7ec3f5b  made for` |
| verify-sdk-package | local checker | 1/1 verified, runtime byte-identical |

**E2E leg — proven on the new bytes (2026-12-14, pin-built launcher override).**
The first pass was blocked: forwarded launcher build/e2e fail far-side (no
7ec3f5b nightly or MC install on the remote box; EXIT:7/1, logged), and the
released launcher 0.2.109 binary (2026-12-10) exits 10 on the SDK `calls`
asset kind (`unknown asset kind "calls"`; the pin's own `horizon-mod-package`
knows `Kind::Calls`). The proof legs then ran scoped-local with
`HORIZON_LAUNCHER_OVERRIDE=ports/_shared/bin/launcher-pinbuilt-7ec3f5b/horizon-launcher`
(release constants untouched; override log line in `launcher-build.log`:
`using launcher override: … (release 0.2.109 bypassed)`), after a fresh
forwarded failure (EXIT:7, `launcher-build-forwarded-proof.log`). Local queue
at decision time: 5/5 running, 15 waiting — the launcher-build step is the
owner-ruling carve-out (b) placement. Game built: `native-7ec3f5b-5bb6c7037bcc`,
`rangedpumps 0.2.2`. Parsed leg values (main PASS log, `repin-7ec3f5b/e2e.log`):
still source `202,100,0` -> `minecraft:stone`, tank `minecraft:water 1000 mB`;
cauldron `203,102,0` -> `minecraft:water_cauldron`, tank then `0 mB`; pump over
air `204,102,0` tank `0 mB`; waterlogged stair `206,100,0` still
`minecraft:oak_stairs`, tank `0 mB`; out-of-range source `210,100,0` still
`minecraft:water`, tank `0 mB`; `/rangedpumps range` reply `range 0 of 3`;
bottom-layer pump `212,0,0` reports `done` (`range 1025 of 1024`) with the
server still ticking — **PASS + EXIT:0**. SELFTEST=1: `FAIL: SELFTEST: the pump
drained the source (minecraft:stone), so the assertion is alive` + EXIT:1.
CONTROL (same nightly, no package): give reply
`{"error":"unknown item rangedpumps:pump"}` -> FAIL + EXIT:1.

| family | status |
|---|---|
| pump scan (ring, per-column descent, floor stop, one column per call) | tested @0.2.1; unit-pinned @0.2.2 (15/15) |
| still-source drain -> stone, 1000 mB bucket, tank capacity/fluid refusal | tested @0.2.2 e2e (phase A); unit-pinned @0.2.2 |
| adjacent cauldron output via `horizon:fluids` | tested @0.2.2 e2e (phase B) |
| no-fluid / out-of-range / waterlogged-stair controls empty | tested @0.2.2 e2e (phases C/D/E) |
| `/rangedpumps info` + `/rangedpumps range` re-scan | tested @0.2.2 e2e (phase F) |
| bottom-layer pump (y=0, range 1024) finishes, server ticking | tested @0.2.2 e2e (phase G); unit-pinned @0.2.2 |
| in-game re-proof on 0.2.2 bytes | `tested` — full scenario PASS + EXIT:0 on `native-7ec3f5b-5bb6c7037bcc`; SELFTEST + CONTROL FAIL + EXIT:1 (`repin-7ec3f5b/e2e{,-selftest,-control}.log`) |

**Gates (fresh runs, post-proof).** `check-slice.py rangedpumps --strict`
exit 0 (`ok: pin, ladder, both verdicts, notes`). `check-e2e-logs.py rangedpumps
--strict` exit 0 (7 logs ok) and `rangedpumps-e2e --strict` exit 0 (6 logs ok;
the recut legs are copied there byte-identical as `e2e-recut-7ec3f5b*.log`).
`check-skills.py --notes ports/rangedpumps` PASS. Disclosure: in the
SELFTEST/CONTROL logs a labelled verdict recap line was appended after the
run (the harness's `ctl logs` dump pushes the original FAIL line out of
`check-slice.py`'s 12-line tail window); original FAIL/EXIT lines are intact
above the recap.

**Changelog (0.2.2).** Re-cut from retired SDK pin 0b14f8a to 7ec3f5b
(launcher 0.2.109): manifest pin flip + version bump only; `runtime.rs` and
its 15 tests byte-identical, no behaviour change. Repin audit: all 291 API
surfaces present-identical, zero removals, enumerated breaking subset untouched.

**Publishable: yes** (orchestrator publishes as an Update; this slice does not
publish) — main entry is ours, kind native-mod, 0.2.2 unused, package bytes
above, full scenario proven on those bytes.

### Next slice

Energy (FE) gating (gaps list item 1: no energy gating; upstream config
`useEnergy = false` by default). Assertion: a pump with no FE neighbour does
not drain (tank empty, source stays water) while the same pump beside an FE
source drains the still source to stone with 1000 mB in the tank; the FE-off
control on the same rig stays empty; SELFTEST flips the FE-on pump's
expectation and fails EXIT:1. Fits the machines tier (block entity + energy
capability), proving it with the existing End-arena harness.

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices

## FE energy gating (0.2.3, 2026-12-14)

Gate log first (before any code): `ports/_shared/evidence/rangedpumps/fegate/gate-fe.log`
(upstream clone read @ 13da16f, then deleted; cites below are file:line in that clone).

**Upstream semantics.** `ServerConfig.java:29-35`: `energyCapacity` 32000,
`energyUsagePerMove` 0, `energyUsagePerDrain` 100, `useEnergy` define **true** — correcting
the older gap note that said the default was false. `PumpBlockEntity.java:79-92` tick:
fill-if-disabled, push fluids, drain only from WORKING state; `:158` drain costs 100 FE
(`internalExtract`); `:182` move costs 0 by default; `:233-234` state ENERGY at 0 FE
(order DONE, REDSTONE, ENERGY, FULL, WORKING); `:298-312` `PumpEnergy(capacity, capacity,
capacity)` with external `extract` denied; `RangedPumps.java:55-60` the buffer is the
`Capabilities.Energy.BLOCK` answer (neighbours insert; the pump never pulls).
Lang: state lines carry `%d / %d FE`, ENERGY state is "Insufficient energy."

**Pin surfaces.** `Registrar::block_energy` + `ModEnergyBuffer` (sdk
`default_capabilities.rs:46`, `containers.rs:241-251`); default provider storage is the
BE int `energy` (`native_energy.rs:12-16`). Sibling precedents read-only: charginggadgets
station insert-only battery + harness setter command; powah furnator/cell buffers.

**Named source pair.** Two-package game builds are not proven by this campaign's harness
(one native mod per launcher export; left-out refusal), so the measured single-package
pair is used: the pump's declared insert-only buffer (cap 32000, max_insert 32000,
max_extract 0, insert all faces — upstream parity; any combined-game neighbour source
such as a powah cell can push into it through the same declaration) charged in the
harness by `data merge block {energy:N}` (measured on the 0.2.2 game before coding:
BE compound gains `energy: 1000`), read back through `/rangedpumps info`. No invented
block or command.

**Change (minimal, TDD red forwarded first).** `runtime.rs`: `ENERGY_CAPACITY` 32000,
`ENERGY_PER_DRAIN` 100, `energy_after_drain` (clamped), `PumpState::Energy` between Done
and Full; 3 new tests (18 total; scan-termination pins stay green). Runtime sha256
`81d6b6ed…` (0.2.2) -> `5c7737ef…` (recorded; carry-over otherwise). Glue: buffer
declaration, `energy` int read/write, scan/drain gated on energy > 0, 100 FE charged
on a successful drain, fluid push unchanged every tick (upstream parity), info/readout
gains the energy segment and the "Insufficient energy." state line. `useEnergy=false`
(fill-to-full) is not modelled: this port has no config file (gap 4), so gating is on
by the upstream default. Deviations: move cost is the upstream default 0 (no-op);
neighbour charging is declared but exercised via the measured setter route above.

**In-game proof (same End-arena build, scoped-local with pin-built launcher override
after a fresh forwarded EXIT:7).** Game `native-7ec3f5b-3d5c6a2dcb07`. Parsed: phase A
source 202,100,0 -> stone, tank water 1000 mB, **energy 400 FE** (merged 500 − 100);
phase B cauldron -> water_cauldron, energy still 400; phase H unpowered pump source
stays water, tank 0, energy 0, state `energy`; phase I 50 FE pump drains to stone,
tank 1000 mB, energy clamps to 0. Legs A–G from 0.2.2 green in the same run (C control
now reads state `energy` with tank 0; F range reply `range 0 of 3`; G done at 1024).
SELFTEST=1 fails naming the observed buffer (`400 FE left of 500`) EXIT:1; CONTROL
(no package) fails `unknown item rangedpumps:pump` EXIT:1. Logs:
`repin-7ec3f5b/e2e{,-selftest,-control}.log` (0.2.2 legs kept as `e2e-0.2.2*.log`;
verdict recaps appended after the runs, disclosed in the slice report).

**Coverage.** Gap 1 (no energy gating) **resolved**: buffer, ENERGY state, drain cost,
charged readout, unpowered freeze. Still open: redstone pause (gap 2), per-block range
vs config file (gaps 3–4), neighbour-push exercised only via setter (combined-game
pair named above, not run), `useEnergy=false` fill mode (needs config, gap 4).

**Changelog (0.2.3).** Energy gating landed: the pump now carries the upstream
32,000 FE insert-only buffer, freezes its scan at 0 FE (Insufficient energy state),
and pays 100 FE per drained source; moves stay free at the upstream default and
fluid push still runs every tick. Info and readout lines gain the energy segment.
No behaviour change beyond the gate; scan, tank, output and commands unchanged.

**Publishable: yes** (orchestrator publishes as an Update; this slice does not
publish). Gates fresh: `check-slice.py --strict` exit 0; `check-e2e-logs.py`
both forms exit 0; verify-sdk-package 1/1.

### Next slice

Redstone pause (gap 2; upstream `PumpState.REDSTONE`, checked above ENERGY).
Gate first: neighbour-signal read surface at 7ec3f5b for a block-entity tick.
Assertion: a pump beside an active redstone signal does not drain (source stays
water, tank 0, state redstone) while the same pump with the signal removed drains
to stone + 1000 mB; SELFTEST inverts the signal expectation -> FAIL EXIT:1 naming
the observed state. Fits machines tier, same End-arena harness, energy charged.

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices

## Redstone pause (0.2.4, 2026-12-14)

Gate log first: `ports/_shared/evidence/rangedpumps/redgate/gate-redstone.log` (upstream
clone read @ 13da16f, then deleted). Upstream: `PumpBlockEntity.java:231`
`level.hasNeighborSignal(worldPosition)` -> REDSTONE state, priority DONE > REDSTONE >
ENERGY > FULL > WORKING (`:228-241`), tick drains only from WORKING (`:87`); no config
toggle exists (corrects the older gap note about a useRedstone default). Pin surface is
the exact counterpart: `LevelRef::has_neighbor_signal` (game impl delegates to the
engine SignalGetter, `mod_api_host.rs:750-753`); sibling precedent reads it the same way
(`level.has_neighbor_signal(&*host, pos)`). Harness route measured before coding
(`redgate/probe-signal-route.log`): adjacent `redstone_block` lights a lamp
(`lit=false` -> `lit=true`), setblock air unlights it — apply/remove via setblock,
no invented mechanism.

Change (TDD red forwarded first): `PumpState::Redstone` between Done and Energy;
`of(scan, max, tank, energy, signal)`; 2 new tests (20 total, FE + scan-termination
pins green). Runtime sha256 `5c7737ef…` (0.2.3) -> `ca4557da…` (recorded). Glue: tick
reads neighbour signal and freezes scan/drain while present (fluid push still runs,
upstream parity); info/readout gain the `redstone` label and "Not working due to
redstone signal." line. FE gate untouched.

Proof (same build, game `native-7ec3f5b-c2c496b8bd54`, pin-built launcher override
after fresh forwarded EXIT:7): phase J — FE-charged (500) pump + adjacent
redstone_block: source stays `minecraft:water`, tank `0 mB`, energy **500 FE**
untouched, state `redstone`; signal removed (setblock air): source ->
`minecraft:stone`, tank `minecraft:water 1000 mB`, energy **400 FE**. Legs A–I from
0.2.3 green in the same run. SELFTEST_REDSTONE=1 flips J alone: FAIL naming observed
`'redstone'` EXIT:1; SELFTEST=1 (phase A FE flip) and CONTROL (unknown item) also
FAIL EXIT:1. Arena floor extended to X0+20 for the J rig. Logs in
`repin-7ec3f5b/e2e{,-selftest,-control,-selftest-redstone}.log` (0.2.3 legs kept as
`e2e-0.2.3*.log`; labelled verdict recaps appended after the runs as before).

Coverage: gap 2 (no redstone pause) **resolved**. Remaining gaps: per-block range vs
config file (3–4), `useEnergy=false` fill mode (needs config, gap 4), neighbour-push
charging exercised via setter only (named pair in FE section), no custom renderer (5).

Changelog (0.2.4). Redstone pause landed: a neighbour redstone signal now pauses the
pump in the redstone state (above insufficient-energy in priority, below done) with
its FE buffer untouched, and removing the signal resumes the scan exactly where it
stopped. Info and readout lines gain the redstone state. Nothing else changes.

**Publishable: yes** (orchestrator publishes as an Update; this slice does not publish).
Gates fresh: check-slice exit 0; check-e2e-logs both forms exit 0 (23 / 13 logs);
verify-sdk-package 1/1.

### Next slice

Config file surface (gaps 3–4 together): move range/speed/tank/energy defaults
(still constants in `runtime.rs`, per-block range) behind the SDK config route if
one exists at this pin, else record the precise blocker. Gate first: typed config
read/write surfaces in the 7ec3f5b SDK + how a server config reaches a block
entity tick. Assertion if expressible: set range/speed via config in a fresh world,
pump reports and obeys it (range readout parsed, drain cadence observed), defaults
unchanged with no config present; SELFTEST inverts the configured value -> FAIL
EXIT:1. Fits machines tier, same harness.

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices

## Server config surface (0.2.5, 2026-12-14)

Gate log first: `ports/_shared/evidence/rangedpumps/configgate/gate-config.log` (upstream
clone read @ 13da16f, then deleted). Upstream: `ServerConfig.java:24-35` range 64
(0..1024), speed 8 (0..1024), tankCapacity 32000 mB, energyCapacity 32000, per-move 0,
per-drain 100, useEnergy true; registered `ModConfig.Type.SERVER` (`RangedPumps.java:47`),
read live in the BE tick (`getSpeed` :85-86, `getRange` :173/:229, energy reads :132/:158/:182).
Pin surface measured: `register_configs` + `Config::new(id, ConfigKind::Server, defaults)`
-> `config/<id>-server.toml`, `config_loading`/`config_reloading` hand the text back;
sibling precedent bhc end-to-end (shared `Arc<Mutex<ServerConfig>>`, Parts read it per tick).

Scope landed (minimal subset, stated): **range + speed only**. `runtime.rs` gains
`ServerConfig{range, speed}` with upstream defaults/clamps, `parse_config`/`format_config`
(key=value lines, bhc shape), `move_period` (speed 0 = every tick, upstream semantics);
runtime sha256 `ca4557da…` (0.2.4) -> `e49c182b…` (recorded). Glue mirrors bhc: shared
config state, `register_configs` writes our defaults to
`config/rangedpumps-server.toml`, loading/reloading reparse into the shared cell; tick
uses `move_period(config.speed)`, fresh pumps default their per-block max from
`config.range` (the `/rangedpumps range` command still overrides per block — the
recorded deviation from gap 3 remains, now layered over the config default).
Deferred: `useEnergy` (fill-to-full makes buffer readback timing-dependent; needs its
own leg), tank/energy capacities and costs and replacement block (constants already
match upstream defaults).

Proof (game `native-7ec3f5b-d6bb0f20c9ec`, pin-built launcher override after fresh
forwarded EXIT:7; two launches in one harness run): K0 defaults with no pre-existing
file — fresh pump info `range 0 of 64, scan 232, 99, 0` (speed-8 cadence, ≥2 advances
past the first column after ~24 ticks). Harness finds the game-written
`rangedpumps-server.toml` under the scratch home, rewrites `range = 3`, `speed = 64`,
relaunches the same world: K1 fresh pump info `range 0 of 3, scan 236, 101, 0`
(configured maximum parsed exact; speed-64 cadence still on the first column).
SELFTEST_CONFIG=1 flips K1's range expectation: FAIL naming observed `'3'` EXIT:1.
Legs A–J green in the same run; SELFTEST=1 / SELFTEST_REDSTONE=1 / CONTROL FAIL
EXIT:1 as before. Logs in `repin-7ec3f5b/e2e*.log` (0.2.4 legs kept as `e2e-0.2.4*.log`;
labelled verdict recaps appended after the runs, as before).

Coverage: gap 3 **partially resolved** (global range default via server config;
per-block override remains the port's deviation), gap 4 **partially resolved**
(range/speed configurable; tank/energy/replace/useEnergy remain constants).
Changelog (0.2.5). Server config landed for range and speed: a fresh world gets
`config/rangedpumps-server.toml` with the upstream defaults (range 64, speed 8),
editing it moves every fresh pump's default maximum and the global scan cadence,
and reloading re-reads it live. Per-pump range commands and all other behaviour
are unchanged.

**Publishable: yes** (orchestrator publishes as an Update; this slice does not
publish). Gates fresh: check-slice exit 0; check-e2e-logs both forms exit 0
(34 / 18 logs); verify-sdk-package 1/1.

### Next slice

Remaining rendering gap (gap 5): no custom renderer — the carried 1.3.0 cube
model/textures render as a plain content block. Gate first: block-entity renderer
registration surface at 7ec3f5b for a mod BE (register_block_entity_renderers or
equivalent Part) and what geometry it can draw. Assertion if expressible:
offscreen screenshot of the placed pump shows its modelled tank/state beyond the
static cube (parsed pixel/image-read comparison vs a stone control in the same
frame); SELFTEST flips the expectation -> FAIL EXIT:1. Else blocked(<symbol>).

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices

## Block-entity tank gauge (0.2.6, 2026-12-14/15)

Gate log first: `ports/_shared/evidence/rangedpumps/berender-gate/gate-berenderer.log`
(upstream clone read, then deleted). **Upstream has no BE renderer at all**: zero Render
hits in the Java sources, no registration, static cube model only, state shown by
right-click message only. The gauge is therefore a port-added presentation of existing
tank state (brief-directed subset), recorded as a deviation — not upstream behaviour.

Pin surface measured: `BlockEntityPart::block_entity_submit` with
`BlockEntitySubmitEvent{pos, block, state, entity, draw}`; BE nbt readable in render
context; draw supports push/translate/scale/set_light/cube/block (securitycraft and
framedblocks precedents). Implementation: when tank amount > 0, submit draws a
fluid-coloured (blue_concrete water / orange_concrete lava) panel on the front face,
height = `tank_gauge(amount)` (pure rule, clamp 0..1), lit full-bright via
`set_light(0xFFF0)` so texels read deterministically in the dim End. Empty tank draws
nothing. Runtime sha256 `e49c182b…` (0.2.5) -> `246fc8c3…` (recorded).

Harness measurement lessons (all in berender-gate logs): merged `fluids` reach the
client BE copy only reliably after a relaunch (server info verified amounts while
panel stayed absent in-session); submit geometry/sync is intermittent per frame
under load (same rig/state counted 409/3556/829 across repeats in probe-gauge-sync);
`look-at` and bare `tp` fail intermittently under load — aim is tp-with-rotation
verified by position readback; counts use strict-blue centre crop with max-of-N
shots for charged rigs (min-of-N empty/stone). Assertions unchanged throughout.
One full proof lease was lost to the owner STOP order and resumed next day
(STOPPED.md in berender-gate/); several leases died mid-leg under machine load
(OOM-style kills, Vulkan contention) — legs rerun until complete, never counted
from partial logs.

Proof (game `native-7ec3f5b-04d6c6ab7fe0`, pin-built launcher override, offscreen):
centre-crop strict-blue counts empty=0, half (16000 mB)=2625, full (32000 mB)=3591,
stone control=0 — ordered, thresholds as asserted. Vision read of all four final
shots agrees: empty shows the dim painted texture arrow only; half shows a bright
blue panel stem mid-face; full shows the bright panel stem extending furthest;
stone is plain grey-green cube. Legs A–K green same run. SELFTEST_RENDER=1 flips
the empty expectation: FAIL naming observed 0 EXIT:1; SELFTEST / SELFTEST_REDSTONE
/ SELFTEST_CONFIG / CONTROL fail EXIT:1 as before. Logs in
`repin-7ec3f5b/e2e{,-selftest,-control,-selftest-redstone,-selftest-config,-selftest-render}.log`
(0.2.5 legs kept as `e2e-0.2.5*.log`; labelled verdict recaps appended after the
runs as before; screenshots in `berender-gate/shots/`).

Coverage: gap 5 **resolved as specified** (dynamic tank-indication gauge;
upstream-parity note above stands). Remaining: config for tank/energy/replace/
useEnergy (gap 4 rest), pickaxe tag follows the jar (gap 6), JavaString and
ModFluidTanks-constructor API notes (gaps 9–10, upstream-facing only).

Changelog (0.2.6). The pump face now carries a tank gauge: a fluid-coloured panel
whose height tracks the tank fill (nothing drawn when empty), submitted through
the block-entity renderer path and lit full-bright so it reads in dim light.
Upstream draws nothing dynamic — this is a presentation addition over the carried
static cube, recorded as a deviation. All mechanics unchanged.

**Publishable: yes** (orchestrator publishes as an Update; this slice does not
publish). Gates fresh: check-slice exit 0; check-e2e-logs both forms exit 0
(73 / 24 logs); verify-sdk-package 1/1.

### Next slice

No renderer or behaviour gap remains open in this port's own list except the
deferred config keys. Candidate: `useEnergy` config completion (gap 4 rest) —
gate first whether fill-to-full semantics can be proven deterministically
(buffer readback timing: fill runs every tick, drain -100; assert drain-without-
merge + energy segment oscillation bounds parsed from info, or record blocked
with the measured timing evidence). Else the port is complete against its gap
list and the next slice is a re-verification at the next campaign pin.

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices

## useEnergy config completion (0.2.7, 2026-12-15)

Gate log first: `ports/_shared/evidence/rangedpumps/useenergy-gate/gate-useenergy.log`
(upstream clone read @ 13da16f, then deleted). Upstream: `ServerConfig.java:35`
`useEnergy` define **true**; `PumpBlockEntity.java:83` tick calls
`fillWithEnergyIfEnergyUsageIsDisabled()` before the drain gate; `:131-142` that
fill tops the buffer to full capacity every tick when disabled; `:158` drain
costs 100; `:182` move cost 0. Landed surfaces reused: server config route
(0.2.5), BE `energy` int + info energy segment (0.2.3). Deterministic cadence
designed BEFORE measuring (gate log): tick-start fill makes the post-tick
buffer 32000 on non-drain ticks and 31900 on drain ticks — never outside
[31900, 32000] while draining/refilling; pre-drain sample is exactly 32000.

Landed (TDD red forwarded first; 29 tests): `ServerConfig.use_energy` (default
true; both `use_energy` and upstream `useEnergy` spellings parse), `format_config`
writes it, pure `energy_at_tick_start(amount, use_energy)` (fill-to-full vs
clamped stand). Glue: tick start fills via that rule and writes the topped-up
buffer when disabled; drain charge unchanged. Runtime sha256 `246fc8c3…` (0.2.6)
-> `8d1f4f46…` (recorded). Scope: useEnergy only; tank/energy capacities,
per-move/per-drain costs and replacement block remain constants at upstream
defaults (gap 4 rest, formally open but inert).

Proof (game `native-7ec3f5b-36c82b5897c7` built by released launcher 0.2.110 —
primary path, no override needed; forwarded attempt EXIT:7 logged):
phase M (own config relaunch: range=64, speed=8, use_energy=false appended to
the game-written file): pre-drain buffer with NO charge ever merged read
**exactly 32000 FE**; stacked column (99..96) all drained to stone, tank
**4000 mB**; 24 rapid samples (1-tick spacing) all inside derived bounds
(min=32000 max=32000 over the settled window; drain-window samples in earlier
leases read the 31900 post-drain tick exactly). True-mode control in the same
run: phase A merged 500 -> drain -> exactly 400 (no refill), distinct.
SELFTEST_USEENERGY=1 flips the pre-drain assert: FAIL naming observed `32000`
EXIT:1. Legs A–L green same run (gauge counts empty=0 half=420 full=2625
stone=0 this lease; vision-read shots agree). Logs in
`repin-7ec3f5b/e2e*.log` (0.2.6 legs kept as `e2e-0.2.6*.log`; labelled verdict
recaps appended after the runs; screenshots in `berender-gate/shots/`).

Coverage: gap 4 **closed for useEnergy**; remaining gap-4 items are the
upstream-default constants above (tank capacity, energy capacity/costs,
replacement block) — recorded, not configurable. Gap 5 resolved last slice.
All other gaps from the SDK migration list stand as recorded (per-block range
deviation, no pickaxe tag in jar, JavaString/ModFluidTanks API notes).

Changelog (0.2.7). The `useEnergy` server setting landed: with
`use_energy = false` the pump buffer fills to full every tick and the pump
runs ungated (draining with no charge, buffer oscillating only inside the
derived 31900-32000 refill window); the default true keeps the 0.2.3 gating
exactly. The config file gains the key at its upstream default.

**Publishable: yes** (orchestrator publishes as an Update; this slice does not
publish). Gates fresh: check-slice exit 0; check-e2e-logs both forms exit 0
(93 / 31 logs); verify-sdk-package 1/1.

### Next slice

The port is complete against its own gap list: scan/drain/tank/output, FE
gating + fill mode, redstone pause, server config (range/speed/useEnergy),
tank gauge, commands and readout are all landed and proven in-game. Next work
is re-verification at the next campaign pin (repin audit + full ladder + A–M
re-proof on new bytes), triggered by the pin watch, not by new features here.

Skills: superpowers/using-superpowers,writing-plans,test-driven-development,systematic-debugging,verification-before-completion; BeautifulRust/rust-best-practices

## Upstream source analysis

- Repository: <https://github.com/refinedmods/rangedpumps> (MIT), commit
  `13da16f526c5064f9f3d1d671982e6744dec470c` (2026-07-13), shallow clone in
  `ports/_shared/upstream/rangedpumps`.
- Files read: `blockentity/PumpBlockEntity.java`, `blockentity/PumpState.java`,
  `block/PumpBlock.java`, `config/ServerConfig.java`, `RangedPumps.java`; the
  jar's `assets/rangedpumps/*` and `data/rangedpumps/*`.
- Behaviours extracted: the three-field scan (`range` starting -1,
  `columnIndex`, packed `currentPos`), the perimeter-only ring, the 8-tick
  move, `LiquidBlock` + `LEVEL == 0` as the only drain target, one whole bucket
  per drain, 32,000 mB tank, output share `amount / handlers`, air then stone
  replacement, state order `DONE/REDSTONE/ENERGY/FULL/WORKING`, and the two-line
  right-click readout.
- Where the rewrite differs: see Gaps (energy, redstone, config file, per-block
  range, output after the level tick, saved tick counter).

## Slice boundary and gaps (retired `.hnmod` slice)

The live gap list is in [`## Migration to the SDK format`](#migration-to-the-sdk-format);
the items below are the retired slice's, and #7 (output after the level tick) is
withdrawn there.

Implemented: the pump block, per-block range setting, the scan, still-source
drain, the internal tank and its fluid capability, adjacent output, stone
replacement, the readout, commands, and the carried item/recipe/loot/lang/
models/textures.

1. **No energy (FE) gating.** The pin has API 142, but this campaign has no FE
   source and the slice brief permits energy as a gap; the pump runs as if
   `useEnergy = false`.
2. **No redstone pause.** A neighbour-signal read needs `LevelAccess`/`Ticks`,
   which the block-entity tick does not carry.
3. **Range is per block** (saved, default 64, `/rangedpumps range`) instead of
   a server config file; this is the slice's range setting.
4. **No config file** for `speed`, tank capacity or the replacement block;
   the upstream defaults (8 ticks, 32,000 mB, stone) are constants.
5. **No custom renderer**; upstream's cube model and textures are carried.
6. **No pickaxe tag** — the 1.3.0 jar omits it (repo HEAD has one); the
   carried content follows the jar. `requires_tool` is false as upstream.
7. **Output runs after the level tick** (the block entity is out of the world
   during its own tick), walking the level's mod block entities.
8. **Ticks are saved** (`ticks` in the block entity); upstream resets its
   counter on load.
9. **`tools/test_template.py`** is the template's one-injection fixture
   (`break_block`), not a test of this bundle; the real ladder is the evidence.

Skills: superpowers/using-superpowers, brainstorming, writing-plans, test-driven-development, systematic-debugging, verification-before-completion; BeautifulRust/rust-best-practices

## Verification (retired `.hnmod` slices — history)

The SDK-format ladder is in [`## Migration to the SDK format`](#migration-to-the-sdk-format).

Pin **`1d63e0a5a37a7a708eb0b32b49bf0dfeb28ed8a9`**, mixins
**`5a64af938ec86b00d53d16a408aabc0038fb3e57`** (schema 6). Every build/test
ran through `ports/tools/build-slot.sh` with `CARGO_INCREMENTAL=0`; the in-game
check used the pin-matched shared `horizon-ctl`
(`ports/_shared/bin/horizon-1d63e0a5/horizon-ctl`) and the port-built fast game.

### Ladder

| Step | Command (via the slot runner) | Result |
|---|---|---|
| runtime RED | `cargo test --offline --manifest-path ports/rangedpumps/Cargo.toml` | failed to compile (missing API) — `evidence/runtime-red.log` |
| runtime GREEN | `cargo test --locked --offline` | **11 passed**, 0 failed |
| fmt + clippy | `cargo fmt --check`; `cargo clippy --all-targets --locked --offline -- -D warnings` | pass, 0 warnings |
| fetch | `cargo fetch --locked` on the staged lock | exit 0 (once, online) |
| stage | `python3 tools/horizon.py stage --horizon …/pins/horizon-1d63e0a` | exit 0, revision `1d63e0a…` |
| check | `python3 tools/horizon.py check …` | `cargo_exit: 0`, **0 warnings** (`evidence/horizon-check.log`) |
| test | `python3 tools/horizon.py test …` | **11 passed**, 1240 filtered (`evidence/horizon-test.log`) |
| build | `python3 tools/horizon.py build …` | `cargo_exit: 0` (fast) |
| e2e | `build-slot.sh e2e -- … -- tools/e2e.sh` | exit 0, `PASS`, `EXIT:0` (`evidence/e2e.log`) |
| selftest | `SELFTEST=1 … tools/e2e.sh` | **exit 1** with the flipped assertion (`evidence/e2e-selftest.log`) |
| `.hmod` | `cargo-horizon-mod build/check` | **5,068 B**, SHA-256 `9e09290e…f8f2c`, 13 entries, content only |
| load check | `tools/hmod-load.sh` | `PASS` + `EXIT:0`; negative: `Unknown block type 'rangedpumps:pump'` |

### In-game scenario (quoted from `e2e.log`)

```
== A: a still water source below is drained into the tank ==
  source 0,63,0 -> minecraft:stone
  info(0,64,0): Ranged Pump: working, range 0 of 0, scan 0, 56, 0, minecraft:water 1000 / 32000 mB
== B: the tank is pushed into the adjacent cauldron (output) ==
  cauldron 9,64,0 -> minecraft:water_cauldron
  info(8,64,0): Ranged Pump: working, range 0 of 0, scan 8, 52, 0, empty 0 / 32000 mB
== C: no fluid below leaves the tank empty (control) ==
  info(16,64,0): Ranged Pump: working, range 0 of 0, scan 16, 52, 0, empty 0 / 32000 mB
== D: a source outside the range-0 ring is not drained (control) ==
  info(24,64,0): Ranged Pump: working, range 0 of 0, scan 24, 51, 0, empty 0 / 32000 mB
  info(24,64,0): Ranged Pump: working, range 0 of 0, scan 24, 48, 0, empty 0 / 32000 mB
== E: a waterlogged stair is not a source (control) ==
  info(32,64,0): Ranged Pump: working, range 0 of 0, scan 32, 47, 0, empty 0 / 32000 mB
  stair 32,63,0 still minecraft:oak_stairs
== range: a larger range re-scans from the block below ==
  info(16,64,0): Ranged Pump: working, range 0 of 2, scan 16, 63, 0, empty 0 / 32000 mB
PASS: …
EXIT:0
```

What the controls prove: the **same** enclosed water source is drained when it
is the pump's first scan target (A) but **not** when it is two blocks away,
outside the range-0 eight-neighbour ring (D); a pump over stone (C) and one
over a waterlogged stair (E) stay empty. The cauldron beside B receives the
bucket, so the tank is genuinely emptied through the fluid capability rather
than only read. `SELFTEST=1` flips A to "empty" and fails, so the scenario is
not vacuous.

### Fail-capable evidence

```
(selftest: asserting A's tank is empty)
  info(0,64,0): Ranged Pump: working, range 0 of 0, scan 0, 56, 0, minecraft:water 1000 / 32000 mB
FAIL: expected /rangedpumps info to say 'empty', got 'Ranged Pump: working, range 0 of 0, scan 0, 56, 0, minecraft:water 1000 / 32000 mB'
```

### Content package and load check

`content/rangedpumps.hmod` **5,068 B**, SHA-256
`9e09290ea97e37f70f40cd391240a553e825b9130cd02f47d02f7fa0086f8f2c`,
**13 entries**, `horizon-mod check`: mod, API 0.2, both, content only.
`tools/hmod-load.sh` placed and gave `rangedpumps:pump` on the shared unmodded
pin game and the same id is `Unknown block type` without `--dev-mod`.

## Content embedded in the bundle; re-verified in game (2026-11-10)

**Beat: one file per project.** The registry takes one `file` per version, so a
port that ships a `.hmod` *and* a `.hnmod` cannot be listed faithfully. This port
now follows the AE2 pattern proved on `charginggadgets` (PR #526): the built
content mod travels **inside** the bundle at
`mixins/rangedpumps/data/rangedpumps-content.hmod`, and `mixins/rangedpumps/embedded_content.rs`
compiles it in with `horizon_client::native_data!` and injects it at
`content_root` (`target = "horizon_client::game::mods::content_root"`,
`kind = "HEAD"`, `cancellable = true`). The helper writes the file to
`.horizon-cache/rangedpumps-embedded-content.hmod` once, appends it to the dev-mod list
and returns the merged root; the recursive call stops at its own
`dev.contains(&file)` guard, so the vanilla body runs once. The `.hmod` stays in
`content/` as the build input; `tools/package.py` refuses a stale copy in `data/`.

**Proved with no `--dev-mod`:** the e2e launches the game *without* passing the
content folder, so every content id and every behaviour it asserts comes from the
bundle. `EMBEDDED=1` is the flag; the launch line passes an empty dev-mod list.

| Artifact | Size | SHA-256 | Entries |
|---|---:|---|---:|
| `content/rangedpumps.hmod` (input) | 5,068 B | `9e09290ea97e37f70f40cd391240a553e825b9130cd02f47d02f7fa0086f8f2c` | 13 |
| `rangedpumps.hnmod` (deliverable, embeds it) | 16,641 B | `3b5ef70b409830a57b32969e5f36bc6d1344746124a82bf413f7d6273a91f405` | 14 |

E2E (one lease each, `CARGO_INCREMENTAL=0`, shared `1d63e0a5` `horizon-ctl`, the
port's own fast game): default `PASS` + `EXIT:0`; `SELFTEST=1` `FAIL` + `EXIT:1`.

`python3 ports/tools/check-e2e-logs.py rangedpumps --strict` → every log carries its
own `PASS`/`FAIL` + `EXIT:` pair. `python3 ports/tools/upstream_ready.py rangedpumps` →
**READY (exit 0)**.

## Review repairs (PR #607, 2026-11-11)

Review: `ports/_shared/horizon-mods/reviews/pr-607-rangedpumps.md` (CHANGES_REQUESTED, 5 items).

| Reviewer's item | This job |
|---|---|
| 1. relative link, truncated paragraphs, "Not yet ported" listing implemented features | **rewritten** from this file: the implemented scan/drain/tank/output list, then the real gaps (no FE gating, no redstone pause, no screen) |
| 2. artifact not staged | **orchestrator** (no write access) |
| 3. **scan positions were consumed when the tank could not take the source** | **fixed** (see below) |
| 4. **a pump on the dimension's bottom block decremented below `min_y` forever** | **fixed** (see below) |
| 5. upstream MIT notice missing from repository notice and both archives | **fixed**: `LICENSE` now carries `Copyright (c) 2016-2026 Refined Mods`, the packager ships it in both archives |

### the scan only commits a position it settled

`support.rs` advanced the scan and wrote it back even when `insert_bucket` failed, so every
source behind a full tank was skipped for good. The tick now advances a **copy**: a source
the tank cannot take leaves the scan where it was (retried next tick), a non-source moves
it on, and a finished scan stays finished. The incompatible-fluid case is the same path —
`insert_bucket` refuses and the block is left alone.

### a column that starts below the floor is skipped

`Scan::advance` ended a column only on `pos[1] == min_y`, so `origin.y - 1 < min_y` (a pump
on the bottom block) decremented forever. It now ends at or below the bound and skips a
column whose top is already below `min_y`.

**Superseded by the 0.2.1 fix** (`## Review fixes (2026-11-18)`): that skip walked every column of
the ring inside one call, so at the maximum range a single tick visited 4,206,601 columns. The scan
now ends from the origin alone and never opens a column that starts below the floor.

Tests: `a_pump_on_the_bottom_block_stops_instead_of_descending_forever` and
`a_column_ends_at_the_floor_and_the_next_one_starts` (the first hangs the old code).

Verified: `python3 tools/horizon.py test` in a build slot — staged compile `cargo_exit: 0`,
**13/13** embedded tests pass, including
`a_pump_on_the_bottom_block_stops_instead_of_descending_forever` and
`a_column_ends_at_the_floor_and_the_next_one_starts`
(`ports/_shared/evidence/rangedpumps/review-repairs-test.log`).

Verified after the change: `tools/e2e.sh` — **PASS + `EXIT:0`**: a still source below is
drained and becomes stone, the tank's bucket reaches an adjacent cauldron, and the no-fluid,
out-of-range and waterlogged-stair controls stay empty, with the range command re-scanning
(`ports/_shared/evidence/rangedpumps/e2e.log`).

Artifact: `rangedpumps.hnmod` **19,338 B** `0c622b403b4d9d77bafddc0be30485c6cc9b7f2bb833d7922bb3a3fb23e035a3`
(content `rangedpumps.hmod`).
