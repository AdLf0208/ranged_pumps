# Validation

## useEnergy config — version 0.2.7 (2026-12-15)

Horizon **`7ec3f5b46c2cd06bff377e8080bffef3e7edff19`**, version **0.2.7**. Gate log:
`ports/_shared/evidence/rangedpumps/useenergy-gate/gate-useenergy.log` (fill-to-full
cites + sampling-cadence design recorded before measuring).

| Check | Result |
|---|---|
| `cargo test` TDD red (forwarded) | fails: no `use_energy` field / `energy_at_tick_start` (`sdk-test-red.log`, `sdk-test-red2.log` for gauge_box) |
| `cargo test` (forwarded) | **29 passed** — incl. `use_energy_defaults_on_and_parses_both_spellings`, `disabled_energy_fills_to_full_every_tick`, `enabled_energy_stands_as_read`, `the_gauge_box_grows_with_the_fill`; all prior pins green |
| fmt / clippy (forwarded) | exit 0 / exit 0, 0 warnings |
| `cargo horizon-mod build` x2 (forwarded) | byte-identical (`cmp` clean) |
| `rangedpumps.hmod` | **33,284 B**, SHA-256 `9d8d501cb765aef7a0735938ecd66909ac70e40f876ad8bf7d81e19a22f2b3a2`, 20 entries (0.2.6: 32,496 B `8ebce3cb…`) |
| check / fits (forwarded) | 364 API items "Made for 7ec3f5b"; fits full-hash made for |
| verify-sdk-package | 1/1 verified; runtime `8d1f4f46…` (0.2.6 `246fc8c3…` + use_energy rules + gauge_box, recorded) |
| launcher build | released 0.2.110 primary EXIT:0 both leases (no override needed); forwarded attempt EXIT:7 logged (far-side nightly gap) |
| e2e PASS (game `native-7ec3f5b-36c82b5897c7`) | **PASS + EXIT:0** — M: pre-drain buffer exactly **32000 FE** with no charge ever merged; stacked cells all stone, tank **4000 mB**, sampled energy min=32000 max=32000 inside derived [31900,32000] bounds (drain-window lease read 31900 exactly); A–L green same run (gauge empty=0 half=420 full=2625 stone=0 this lease, vision-read) |
| e2e SELFTEST_USEENERGY=1 | **FAIL + EXIT:1** — `expected buffer '0', observed '32000'` |
| e2e SELFTEST / REDSTONE / CONFIG / RENDER / CONTROL | FAIL + EXIT:1 each (FE flip / redstone flip / config flip / gauge flip / unknown item) |
| gates | check-slice exit 0; check-e2e-logs both forms exit 0 (93 / 31 logs ok) |

## BE tank gauge — version 0.2.6 (2026-12-14/15)

Horizon **`7ec3f5b46c2cd06bff377e8080bffef3e7edff19`**, version **0.2.6**. Gate log:
`ports/_shared/evidence/rangedpumps/berender-gate/gate-berenderer.log` (upstream has
no BE renderer — zero Render hits; gauge is a recorded port-added presentation).
STOPPED.md in the same dir records the owner-order pause mid-proof and resume.

| Check | Result |
|---|---|
| `cargo test` TDD red (forwarded) | fails: `tank_gauge` missing (`sdk-test-red.log`) |
| `cargo test` (forwarded) | **25 passed** — incl. `the_tank_gauge_is_the_clamped_fill_fraction`; all prior pins green |
| fmt / clippy (forwarded) | exit 0 / exit 0, 0 warnings |
| `cargo horizon-mod build` x2 (forwarded) | byte-identical (`cmp` clean) |
| `rangedpumps.hmod` | **32,496 B**, SHA-256 `8ebce3cbae5c545b94f184de37f65dccd27b422bfd3a482cae015daabdf2ef39`, 20 entries (0.2.5: 31,225 B `9cde43c8…`) |
| check / fits (forwarded) | 366 API items "Made for 7ec3f5b"; fits full-hash made for |
| verify-sdk-package | 1/1 verified; runtime `246fc8c3…` (0.2.5 `e49c182b…` + tank_gauge, recorded) |
| e2e PASS (override lease, game `native-7ec3f5b-04d6c6ab7fe0`) | **PASS + EXIT:0** — legs A–K green; L offscreen centre-crop strict-blue: empty=0, half=2625, full=3591, stone=0 (ordered; vision-read shots agree: texture-only / mid panel / tallest panel / plain stone) |
| e2e SELFTEST_RENDER=1 | **FAIL + EXIT:1** — `empty-gauge blue=0, expected >= 300` |
| e2e SELFTEST / REDSTONE / CONFIG / CONTROL | FAIL + EXIT:1 each (FE flip / redstone flip / config flip / unknown item) |
| gates | check-slice exit 0; check-e2e-logs both forms exit 0 (73 / 24 logs ok) |

## Server config (range/speed) — version 0.2.5 (2026-12-14)

Horizon **`7ec3f5b46c2cd06bff377e8080bffef3e7edff19`**, version **0.2.5**. Gate log:
`ports/_shared/evidence/rangedpumps/configgate/gate-config.log`.

| Check | Result |
|---|---|
| `cargo test` TDD red (forwarded) | fails: `ServerConfig`/`parse_config`/`format_config`/`move_period` missing (`sdk-test-red.log`) |
| `cargo test` (forwarded) | **24 passed** — incl. config defaults/clamps/round-trip/speed-0; FE/redstone/scan pins green |
| fmt / clippy (forwarded) | exit 0 / exit 0, 0 warnings |
| `cargo horizon-mod build` x2 (forwarded) | byte-identical (`cmp` clean) |
| `rangedpumps.hmod` | **31,225 B**, SHA-256 `9cde43c8afbbb1a658f2fc2345d300cdec039dc15fcaef811546ccc39e4421fc`, 20 entries (0.2.4: 28,769 B `cd8820e5…`) |
| check / fits (forwarded) | 337 API items "Made for 7ec3f5b"; fits full-hash made for |
| verify-sdk-package | 1/1 verified; runtime `e49c182b…` (0.2.4 `ca4557da…` + config rules, recorded) |
| e2e PASS (override lease, game `native-7ec3f5b-d6bb0f20c9ec`, two launches) | **PASS + EXIT:0** — K0 defaults: `range 0 of 64, scan 232, 99, 0`; harness edits game-written `rangedpumps-server.toml` (range=3, speed=64), relaunches: K1 `range 0 of 3, scan 236, 101, 0`; legs A–J green same run |
| e2e SELFTEST_CONFIG=1 | **FAIL + EXIT:1** — `expected configured max range '64', observed '3'` |
| e2e SELFTEST / SELFTEST_REDSTONE / CONTROL | FAIL + EXIT:1 each (FE flip / redstone flip / unknown item) |
| gates | check-slice exit 0; check-e2e-logs both forms exit 0 (34 / 18 logs ok) |

## Redstone pause — version 0.2.4 (2026-12-14)

Horizon **`7ec3f5b46c2cd06bff377e8080bffef3e7edff19`**, version **0.2.4**. Gate log:
`ports/_shared/evidence/rangedpumps/redgate/gate-redstone.log` (upstream cites +
measured harness signal route: lamp lit false->true->false via setblock apply/remove).

| Check | Result |
|---|---|
| `cargo test` TDD red (forwarded) | fails: `PumpState::of` 4-vs-5 args / no `Redstone` variant (`sdk-test-red.log`) |
| `cargo test` (forwarded) | **20 passed** — incl. `a_signalled_pump_reports_the_redstone_state`, `done_outranks_redstone_and_redstone_outranks_energy_and_full`; FE + scan-termination pins green |
| fmt / clippy (forwarded) | exit 0 / exit 0, 0 warnings |
| `cargo horizon-mod build` x2 (forwarded) | byte-identical (`cmp` clean) |
| `rangedpumps.hmod` | **28,769 B**, SHA-256 `cd8820e502a30a8cb65e0c749061f0132608e3d3301e0cbfe82c8e6a328837af`, 20 entries (0.2.3: 28,528 B `2a238646…`) |
| check / fits (forwarded) | 300 API items "Made for 7ec3f5b"; fits full-hash made for |
| verify-sdk-package | 1/1 verified; runtime `ca4557da…` (0.2.3 `5c7737ef…` + Redstone state, recorded) |
| e2e PASS (override lease, game `native-7ec3f5b-c2c496b8bd54`) | **PASS + EXIT:0** — A–I as 0.2.3; J signalled: source stays water, tank 0, **energy 500 untouched**, state `redstone`; signal removed: stone + water 1000 mB + **energy 400 FE** |
| e2e SELFTEST_REDSTONE=1 | **FAIL + EXIT:1** — `expected state 'working', observed 'redstone'` |
| e2e SELFTEST=1 / CONTROL | FAIL + EXIT:1 (FE flip `400 FE left of 500` / `unknown item rangedpumps:pump`) |
| gates | check-slice exit 0; check-e2e-logs both forms exit 0 (23 / 13 logs ok) |

## FE gating — version 0.2.3 (2026-12-14)

Horizon **`7ec3f5b46c2cd06bff377e8080bffef3e7edff19`**, mixins
**`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`**, version **0.2.3**. Gate log:
`ports/_shared/evidence/rangedpumps/fegate/gate-fe.log`. Ladder forwarded first;
logs in `ports/_shared/evidence/rangedpumps/fegate/`.

| Check | Result |
|---|---|
| `cargo test` TDD red (forwarded) | fails to compile: `PumpState::Energy`, `energy_after_drain`, `ENERGY_CAPACITY` missing (`sdk-test-red.log`) |
| `cargo test` (forwarded) | **18 passed** — incl. `an_unpowered_pump_reports_the_energy_state`, `done_outranks_energy_and_energy_outranks_full`, `one_drain_costs_100_fe_clamped_at_zero`; scan-termination pins green |
| `cargo fmt -- --check` / clippy (forwarded) | exit 0 / exit 0, 0 warnings |
| `cargo horizon-mod build` x2 (forwarded) | byte-identical (`cmp` clean) |
| `rangedpumps.hmod` | **28,528 B**, SHA-256 `2a2386468bab5d5598603dd5eeee912adf7e27bf0447912ac5210857629786ed`, 20 entries (0.2.2: 27,451 B `e1e874b3…`) |
| check / fits (forwarded) | 298 API items "Made for 7ec3f5b"; `fits --build 7ec3f5b46c…` -> `7ec3f5b made for` |
| verify-sdk-package | 1/1 verified; runtime `5c7737ef…` (= 0.2.2 `81d6b6ed…` + FE rules, recorded) |
| e2e PASS (scoped-local, launcher override, game `native-7ec3f5b-3d5c6a2dcb07`) | **PASS + EXIT:0** — A: stone + water 1000 mB + energy **400 FE** (merged 500); B: water_cauldron, energy 400; C/D/E controls empty; F `range 0 of 3`; G done at 1024; H: unpowered source stays water, tank 0, energy 0, state `energy`; I: 50 FE -> stone + 1000 mB + energy **0** (clamped) |
| e2e SELFTEST=1 | **FAIL + EXIT:1** — `FAIL: SELFTEST: the pump spent energy (400 FE left of 500), so the assertion is alive` |
| e2e CONTROL (no package) | **FAIL + EXIT:1** — `{"error":"unknown item rangedpumps:pump"}` |
| gates | `check-slice.py --strict` exit 0; `check-e2e-logs.py` both forms exit 0 (14 / 9 logs ok) |

## Recut to 7ec3f5b — version 0.2.2 (2026-12-14, e2e proven via pin-built launcher)

Horizon **`7ec3f5b46c2cd06bff377e8080bffef3e7edff19`**, mixins
**`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`**, mod API 0.2, version **0.2.2**.
Audit: `ports/_shared/evidence/rangedpumps/repin-7ec3f5b/repin-audit.log`
(291/291 uses present-identical at 7ec3f5b, 0 removals both hops, breaking
subset untouched). Ladder through `build-slot.sh`, forwarded first per step;
logs in `ports/_shared/evidence/rangedpumps/repin-7ec3f5b/`.

| Check | Result |
|---|---|
| `cargo test` (forwarded) | **15 passed**, 0 failed — incl. both 0.2.1 scan-termination pins |
| `cargo fmt -- --check` (forwarded) | exit 0 |
| `cargo clippy --all-targets -- -D warnings` (forwarded) | exit 0, 0 warnings |
| `cargo horizon-mod build` x2 (forwarded, `rm -f Cargo.lock` first) | byte-identical (`cmp` clean) |
| `rangedpumps.hmod` | **27,451 B**, SHA-256 `e1e874b32b9d1a1c0bed18f46308b87b535a4a4e1b420f854b724b238a956478`, 20 entries (frozen 0.2.1: 27,455 B `d777c4d6…45a7`) |
| `cargo horizon-mod check` (forwarded) | 291 API items, "Made for 7ec3f5b" |
| `cargo horizon-mod check rangedpumps.hmod` (forwarded) | `native-mod`, `native-1/7ec3f5b…/e59da90…`, for 26.3 |
| `cargo horizon-mod fits rangedpumps.hmod --build 7ec3f5b46c…` (forwarded) | `7ec3f5b  made for` |
| `verify-sdk-package.py rangedpumps` | 1/1 verified, `runtime.rs` byte-identical |
| e2e PASS on 0.2.2 bytes | **PASS + EXIT:0** — still source `202,100,0` -> `minecraft:stone`, tank `minecraft:water 1000 mB`; cauldron `203,102,0` -> `minecraft:water_cauldron`, tank `0 mB`; air/waterlogged-stair/out-of-range controls all `0 mB`; `/rangedpumps range` -> `range 0 of 3`; bottom-layer pump `212,0,0` -> `done`. Game `native-7ec3f5b-5bb6c7037bcc` built scoped-local with `HORIZON_LAUNCHER_OVERRIDE=…/launcher-pinbuilt-7ec3f5b/horizon-launcher` (fresh forwarded failure EXIT:7 logged first, `launcher-build-forwarded-proof.log`; release constants untouched) |
| e2e SELFTEST=1 | **FAIL + EXIT:1** — `FAIL: SELFTEST: the pump drained the source (minecraft:stone), so the assertion is alive` |
| e2e CONTROL (no package) | **FAIL + EXIT:1** — give reply `{"error":"unknown item rangedpumps:pump"}` |
| `check-e2e-logs.py rangedpumps --strict` / `rangedpumps-e2e --strict` | exit 0 (7 logs ok / 6 logs ok; recut legs copied byte-identical into `rangedpumps-e2e/`) |
| `check-slice.py rangedpumps --strict` | **exit 0** — `ok: pin, ladder, both verdicts, notes` |

## Review fixes (2026-11-18) — version 0.2.1, current

SDK nightly **`0b14f8acfd97fa2c750e42795249dcc981178ca4`**, mixins
**`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`**, mod API 0.2, version **0.2.1**.
Every step through `ports/tools/build-slot.sh` with `BUILD_LOCAL=1` and
`CARGO_INCREMENTAL=0`; logs in `ports/_shared/evidence/rangedpumps-e2e/`.

| Check | Result |
|---|---|
| `cargo test` | **15 passed**, 0 failed |
| `cargo fmt --check` | exit 0 |
| `cargo clippy --all-targets -- -D warnings` | exit 0, 0 warnings |
| `cargo horizon-mod build` ×2 (`rm -f Cargo.lock`) | `cmp` byte-identical, SHA-256 `d777c4d6…45a7` |
| `rangedpumps.hmod` | **27,455 B**, SHA-256 `d777c4d644e871003362a3deb4f673319abd0583c2a6ae1647416924233145a7`, 20 entries |
| `cargo horizon-mod check rangedpumps.hmod` | exit 0 — `native-mod`, `native-1/0b14f8a…/e59da90…`, for 26.3 |
| `cargo horizon-mod fits rangedpumps.hmod --build nightly` | exit 0 — `0b14f8a  made for` |
| e2e `ports/tools/launcher-game.sh run rangedpumps` | **PASS + `EXIT:0`** |
| e2e control (`GAME=$CONTROL_GAME`) | **FAIL + `EXIT:1`** (`unknown item rangedpumps:pump`) |
| e2e selftest (`SELFTEST=1`) | **FAIL + `EXIT:1`** |
| `check-e2e-logs.py rangedpumps-e2e --strict` | `logs=3 ok=3 missing-exit=0 bad-exit=0` |

The finding itself (one call walking 17,161 / 4,206,601 columns) is pinned by
`a_pump_below_the_floor_ends_its_scan_without_opening_a_column`: with the old loop
restored the test failed with those exact counts and passed again with the fix.

## SDK format (2026-11-18) — 0.2.0 (history)

SDK nightly **`0b14f8acfd97fa2c750e42795249dcc981178ca4`**, mixins
**`e59da9094f0c2fdda6c627fe9eff22dec6a906f0`**, mod API 0.2, version 0.2.0.
Every step through `ports/tools/build-slot.sh` with `BUILD_LOCAL=1` and
`CARGO_INCREMENTAL=0`; logs in `ports/_shared/evidence/rangedpumps/`.

| Check | Result |
|---|---|
| `cargo test` | **13 passed**, 0 failed |
| `cargo fmt --all -- --check` | exit 0 |
| `cargo clippy --all-targets -- -D warnings` | exit 0, 0 warnings |
| `cargo horizon-mod check` | exit 0 — 290 API items, "Made for 0b14f8a" |
| `cargo horizon-mod build` | `rangedpumps.hmod` **28,570 B**, SHA-256 `8199584f…a4bad9`, 21 entries, reproducible on rebuild |
| `cargo horizon-mod check rangedpumps.hmod` | `native-mod`, `native-1/0b14f8a…/e59da90…`, for 26.3 |
| `cargo horizon-mod fits rangedpumps.hmod` | `0b14f8a  made for` |
| `src/runtime.rs` identity | `cmp` against the retired `.hnmod` copy: identical |
| e2e | **not run** — no 26.3 game binary for `0b14f8a` on this machine (see notes.md, gap 7) |

The retired-format ladder below is history: it validated the `.hnmod` that PR
#607 carried, not the SDK package.

## `.hnmod` ladder (retired format — history)

Validated on Linux with Rust 1.97.0 against the exact revisions in
`compatibility.json`:
Horizon `1d63e0a5a37a7a708eb0b32b49bf0dfeb28ed8a9`, horizon-mixins
`5a64af938ec86b00d53d16a408aabc0038fb3e57` (schema 6). Every build/test step
ran through `ports/tools/build-slot.sh` with `CARGO_INCREMENTAL=0`; the
in-game check used the pin-matched shared `horizon-ctl`.

| Check | Result |
|---|---|
| `cargo fmt --check` | Pass |
| `cargo clippy --all-targets --locked --offline -- -D warnings` | Pass |
| `cargo test --locked --offline` (standalone) | **11 passed**, 0 failed |
| `tools/horizon.py stage` | exit 0, revision `1d63e0a…` |
| `tools/horizon.py check` | `cargo_exit: 0`, **0 warnings** |
| `tools/horizon.py test` | **11 passed** (`game::rangedpumps::tests`, 1240 filtered) |
| `tools/horizon.py build` (fast) | `cargo_exit: 0` |
| `tools/e2e.sh` | `PASS` + `EXIT:0` (ctl transcript in notes.md) |
| `SELFTEST=1 tools/e2e.sh` | **exit 1**, `FAIL: expected … 'empty'` (fail-capable) |
| `tools/hmod-load.sh` | `PASS` + `EXIT:0`; same ids unknown without the package |

Evidence logs: `ports/_shared/evidence/rangedpumps/`.

`tools/test_template.py` is the template's own one-injection fixture
(`break_block`); it is not a test of this eight-injection bundle and was not
used as evidence. The real bundle is validated by the ladder above.

## Embedded content + re-verification (2026-11-10)

Horizon `1d63e0a5a37a7a708eb0b32b49bf0dfeb28ed8a9` (game.rs `64813cf4…`),
horizon-mixins `5a64af938ec86b00d53d16a408aabc0038fb3e57` (schema 6), every step
through `ports/tools/build-slot.sh` with `CARGO_INCREMENTAL=0`.

| Check | Result |
|---|---|
| `cargo fmt --all -- --check` | exit 0 |
| `cargo clippy --all-targets --locked --offline -- -D warnings` | exit 0, 0 warnings |
| `cargo test --locked --offline` | green |
| `horizon.py stage` / `check` / `test` | exit 0 / `cargo_exit: 0`, 0 warnings / embedded tests green |
| `tools/package.sh` | `content/rangedpumps.hmod` 5,068 B `9e09290ea97e37f7…`, `rangedpumps.hnmod` 16,641 B `3b5ef70b409830a5…` (14 entries, embeds the content) |
| e2e (no `--dev-mod`) | default `PASS` + `EXIT:0`; `SELFTEST=1` `FAIL` + `EXIT:1` |
| `upstream_ready.py rangedpumps` | **READY (exit 0)** |
