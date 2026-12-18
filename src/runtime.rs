// Pure scan and tank logic for Ranged Pumps (standalone crate lib, injected
// as `crate::game::rangedpumps`). No game access lives here.
//
// Upstream keeps a pump's scan as `range`, `columnIndex` and `currentPos`:
// it walks one column of the world below the pump down to the dimension's
// minimum Y, then the eight columns of a radius-1 ring, then radius 2, and so
// on out to the configured range. Only a still source block (level 0) is
// drained, one whole bucket at a time, into a single 32-bucket tank.

pub type Pos = [i32; 3];

/// Upstream `ServerConfig` default for `range`.
pub const DEFAULT_RANGE: i32 = 64;
/// Upstream `ServerConfig` clamps the range to 0..=1024.
pub const MAX_RANGE: i32 = 1024;
/// Upstream `ServerConfig` default for `speed`: one move every 8 ticks.
pub const SPEED_TICKS: u32 = 8;
/// Upstream `tankCapacity`: 32 buckets, in millibuckets.
pub const TANK_CAPACITY: i32 = 32_000;
/// One bucket in millibuckets (`FluidType.BUCKET_VOLUME`).
pub const BUCKET: i32 = 1_000;
/// Upstream `energyCapacity`: the pump's internal energy storage, in FE.
pub const ENERGY_CAPACITY: i32 = 32_000;
/// Upstream `energyUsagePerDrain`: FE taken from the buffer per drained source.
pub const ENERGY_PER_DRAIN: i32 = 100;
/// Upstream `energyUsagePerMove`: FE taken per scan move (its default is 0).
pub const ENERGY_PER_MOVE: i32 = 0;
/// Upstream `blockIdToReplaceLiquidsWith` default.
pub const REPLACE_WITH_DEFAULT: &str = "minecraft:stone";

/// The buffer after one charge (upstream `internalExtract`: what is stored, the
/// charge, never below zero).
pub fn energy_after_cost(amount: i32, cost: i32) -> i32 {
    amount.saturating_sub(cost.max(0)).max(0)
}

/// The tank gauge's fill fraction for the render submit: amount over capacity,
/// clamped to 0..=1 (0 draws nothing).
pub fn tank_gauge(amount: i32) -> f32 {
    amount.clamp(0, TANK_CAPACITY) as f32 / TANK_CAPACITY as f32
}

/// The gauge panel's box in block-local coordinates (front face slab): x/z are
/// fixed, the top rises from 0.08 (empty) to 0.92 (full) with the fill.
pub fn gauge_box(amount: i32) -> ([f32; 3], [f32; 3]) {
    let top = 0.08 + 0.84 * tank_gauge(amount);
    ([0.42, 0.08, 1.0], [0.58, top, 1.05])
}

/// The saved state of one pump's scan (upstream `range`, `columnIndex`,
/// `currentPos`). `range` starts at -1, which names the single column below
/// the pump.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Scan {
    pub range: i32,
    pub column_index: i32,
    pub current: Option<Pos>,
}

impl Default for Scan {
    fn default() -> Self {
        Scan::new()
    }
}

impl Scan {
    pub const fn new() -> Self {
        Scan {
            range: -1,
            column_index: 0,
            current: None,
        }
    }

    /// Upstream `getColumnCount`: one column below the pump at range -1 and
    /// a `2 * range + 1` square's perimeter afterwards (`8 + 8 * range`).
    pub fn column_count(range: i32) -> i32 {
        if range < 0 { 1 } else { 8 + 8 * range }
    }

    /// Upstream `getColumn`: the top block of the column at `index`, one
    /// block below the pump. Indexes outside the perimeter are clamped to the
    /// last column by the caller's count.
    pub fn column(origin: Pos, range: i32, index: i32) -> Pos {
        let [x, y, z] = origin;
        let top = y - 1;
        if range < 0 {
            return [x, top, z];
        }
        let horizontal = 3 + 2 * range;
        let vertical = 1 + 2 * range;
        let mut i = index;
        if i < horizontal {
            // Top edge, left to right.
            return [x - range - 1 + i, top, z - range - 1];
        }
        i -= horizontal;
        if i < vertical {
            // Right edge, top to bottom.
            return [x - range - 1 + vertical + 1, top, z - range - 1 + i + 1];
        }
        i -= vertical;
        if i < horizontal {
            // Bottom edge, right to left.
            return [
                x - range - 1 + horizontal - i - 1,
                top,
                z - range - 1 + horizontal - 1,
            ];
        }
        i -= horizontal;
        // Left edge, bottom to top.
        [x - range - 1, top, z - range - 1 + vertical - i]
    }

    /// Upstream `updateCurrentPosition`: the next position this pump should
    /// inspect, or `Step::NONE` once it has passed `max_range`. A column
    /// descends one block per call until it reaches `min_y`; the next call
    /// starts the next column.
    ///
    /// A pump may legally stand on the dimension's bottom block, so every
    /// column of its scan can start *below* `min_y` (`origin.y - 1 < min_y`).
    /// Every column of a ring shares the pump's own top, so that is a property
    /// of the origin, not of one column: the scan ends at once when the top is
    /// below the floor. Walking the ring to skip column after column instead
    /// cost one server tick **4,206,601 columns** at the maximum range (17,161
    /// at the default) — the synchronous stall the source review found.
    ///
    /// The call opens at most one column, so its cost is constant however far
    /// out the ring reaches. A column also ends at or below `min_y` rather than
    /// only *on* it, otherwise the descent would never stop.
    pub fn advance(&mut self, origin: Pos, min_y: i32, max_range: i32) -> Step {
        if origin[1].saturating_sub(1) < min_y {
            // No column of this scan is inside the world: nothing to visit, ever.
            self.range = max_range.saturating_add(1);
            self.current = None;
            return Step::NONE;
        }
        let at_bottom = self.current.is_some_and(|pos| pos[1] <= min_y);
        if self.current.is_none() || at_bottom {
            if self.column_index >= Self::column_count(self.range) {
                self.range += 1;
                self.column_index = 0;
            }
            if self.range > max_range {
                self.current = None;
                return Step::NONE;
            }
            let pos = Self::column(origin, self.range, self.column_index);
            self.column_index += 1;
            self.current = Some(pos);
            return Step {
                pos: Some(pos),
                columns: 1,
            };
        }
        let mut pos = self.current.expect("a current column exists");
        pos[1] -= 1;
        self.current = Some(pos);
        Step {
            pos: Some(pos),
            columns: 0,
        }
    }

    /// The three saved fields (upstream `range`, `columnIndex`, `currentPos`).
    pub fn saved(&self) -> (i32, i32, Option<Pos>) {
        (self.range, self.column_index, self.current)
    }

    /// Restore from a save made by [`Scan::saved`].
    pub fn from_saved(range: i32, column_index: i32, current: Option<Pos>) -> Self {
        Scan {
            range,
            column_index: column_index.max(0),
            current,
        }
    }
}

/// What one [`Scan::advance`] call did: the next position to inspect, if any,
/// and the ring columns it opened to find it.
///
/// `columns` is the scan's own cost, and it is what the source review measured:
/// a call that opens no column and still finds nothing has decided the whole
/// scan is empty without walking it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Step {
    /// The next position to inspect, or `None` when the scan has nothing left.
    pub pos: Option<Pos>,
    /// Ring columns opened by this call: at most one.
    pub columns: u32,
}

impl Step {
    /// A call that visited nothing and finished (or found nothing).
    pub const NONE: Step = Step {
        pos: None,
        columns: 0,
    };
}

/// A still source block's fluid, as upstream `drainFluidAt` accepts it:
/// `LiquidBlock` with `LEVEL == 0`. A waterlogged stair is a stair block, and
/// flowing water (`level` 1..7) is not a source, so neither is pumped.
pub fn source_fluid(block: &str, level: Option<&str>) -> Option<&'static str> {
    match (block, level) {
        ("minecraft:water", Some("0")) => Some("minecraft:water"),
        ("minecraft:lava", Some("0")) => Some("minecraft:lava"),
        _ => None,
    }
}

/// The pump's single tank, in millibuckets. It holds one fluid at a time,
/// like the pin's `native_block_entity_fluids` tanks and upstream's
/// `FluidStacksResourceHandler`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Tank {
    pub fluid: Option<String>,
    pub amount: i32,
}

impl Default for Tank {
    fn default() -> Self {
        Tank::EMPTY
    }
}

impl Tank {
    pub const EMPTY: Tank = Tank {
        fluid: None,
        amount: 0,
    };

    /// A tank holding `fluid` millibuckets, clamped to `0..=TANK_CAPACITY`.
    /// No fluid is an empty tank.
    pub fn new(fluid: &str, amount: i32) -> Self {
        if amount <= 0 {
            return Tank::EMPTY;
        }
        Tank {
            fluid: Some(fluid.to_owned()),
            amount: amount.min(TANK_CAPACITY),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.fluid.is_none() || self.amount <= 0
    }

    /// Room for `fluid`: all of the capacity when empty, the free part when
    /// it holds the same fluid, and none when it holds another.
    pub fn room_for(&self, fluid: &str) -> i32 {
        if self.is_empty() {
            return TANK_CAPACITY;
        }
        if self.fluid.as_deref() == Some(fluid) {
            return (TANK_CAPACITY - self.amount).max(0);
        }
        0
    }

    /// Whether a whole bucket fits, which is what upstream requires before it
    /// removes a source block.
    pub fn can_take_bucket(&self, fluid: &str) -> bool {
        self.room_for(fluid) >= BUCKET
    }

    /// Insert exactly one bucket; `false` (and no change) when it does not
    /// fit, mirroring upstream's `internalInsert(...) != BUCKET_VOLUME` guard.
    pub fn insert_bucket(&mut self, fluid: &str) -> bool {
        if !self.can_take_bucket(fluid) {
            return false;
        }
        if self.is_empty() {
            self.fluid = Some(fluid.to_owned());
            self.amount = 0;
        }
        self.amount += BUCKET;
        true
    }
}

/// The message a right click reports (upstream `PumpState`, whose priority is
/// DONE, REDSTONE, ENERGY, FULL, WORKING).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PumpState {
    Working,
    Full,
    Energy,
    Redstone,
    Done,
}

impl PumpState {
    pub fn of(scan: &Scan, max_range: i32, tank: &Tank, energy: i32, signal: bool) -> Self {
        if scan.range > max_range {
            PumpState::Done
        } else if signal {
            PumpState::Redstone
        } else if energy <= 0 {
            PumpState::Energy
        } else if tank.amount > TANK_CAPACITY - BUCKET {
            PumpState::Full
        } else {
            PumpState::Working
        }
    }
}

/// The server settings this slice carries (upstream `ServerConfig` subset: the
/// keys a BE tick or the drain path reads; the tank and energy capacities are
/// declared at mod load, before a world's config exists, so they stay fixed).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServerConfig {
    /// Upstream `range` (0..=1024, default 64): the ring radius a fresh pump
    /// scans to; a per-pump `/rangedpumps range` still overrides per block.
    pub range: i32,
    /// Upstream `speed` (0..=1024, default 8): ticks per scan move; 0 moves
    /// every tick.
    pub speed: u32,
    /// Upstream `useEnergy` (default true): when false the buffer is filled to
    /// capacity at the start of every tick and the pump runs ungated.
    pub use_energy: bool,
    /// Upstream `energyUsagePerDrain` (0..=i32::MAX, default 100): FE taken per
    /// drained source.
    pub energy_per_drain: i32,
    /// Upstream `energyUsagePerMove` (0..=i32::MAX, default 0): FE taken per
    /// scan move.
    pub energy_per_move: i32,
    /// Upstream `replaceLiquidWithBlock` (default true): replace a drained
    /// source with `replace_block`, else leave air.
    pub replace_liquid_with_block: bool,
    /// Upstream `blockIdToReplaceLiquidsWith` (default `minecraft:stone`).
    pub replace_block: String,
}

impl Default for ServerConfig {
    fn default() -> Self {
        Self {
            range: DEFAULT_RANGE,
            speed: SPEED_TICKS,
            use_energy: true,
            energy_per_drain: ENERGY_PER_DRAIN,
            energy_per_move: ENERGY_PER_MOVE,
            replace_liquid_with_block: true,
            replace_block: REPLACE_WITH_DEFAULT.to_owned(),
        }
    }
}

/// Upstream `tryReplaceLiquidWithBlock`: the block id a drained source is
/// replaced with, or `None` when replacement is off (the source stays air).
pub fn replacement_block(config: &ServerConfig) -> Option<&str> {
    if config.replace_liquid_with_block {
        Some(config.replace_block.as_str())
    } else {
        None
    }
}

/// The buffer amount a tick starts from: upstream fills to full before the
/// drain gate when energy is disabled, so a disabled pump always starts full.
pub fn energy_at_tick_start(amount: i32, use_energy: bool) -> i32 {
    if use_energy {
        amount.clamp(0, ENERGY_CAPACITY)
    } else {
        ENERGY_CAPACITY
    }
}

/// Parse the server file's `key = value` lines over the defaults, clamping to
/// upstream's ranges; unparsable lines keep the current value.
pub fn parse_config(text: &str) -> ServerConfig {
    let mut config = ServerConfig::default();
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let Some((key, value)) = line.split_once('=') else {
            continue;
        };
        let value = value.trim();
        match key.trim() {
            "range" => {
                if let Ok(value) = value.parse::<i64>() {
                    config.range = value.clamp(0, i64::from(MAX_RANGE)) as i32;
                }
            }
            "speed" => {
                if let Ok(value) = value.parse::<i64>() {
                    config.speed = value.clamp(0, i64::from(MAX_RANGE)) as u32;
                }
            }
            // Upstream's key spelling plus this file's snake_case one.
            "use_energy" | "useEnergy" => {
                if let Ok(value) = value.parse::<bool>() {
                    config.use_energy = value;
                }
            }
            "energy_per_drain" | "energyUsagePerDrain" => {
                if let Ok(value) = value.parse::<i64>() {
                    config.energy_per_drain = value.clamp(0, i64::from(i32::MAX)) as i32;
                }
            }
            "energy_per_move" | "energyUsagePerMove" => {
                if let Ok(value) = value.parse::<i64>() {
                    config.energy_per_move = value.clamp(0, i64::from(i32::MAX)) as i32;
                }
            }
            "replace_liquid_with_block" | "replaceLiquidWithBlock" => {
                if let Ok(value) = value.parse::<bool>() {
                    config.replace_liquid_with_block = value;
                }
            }
            "replace_block" | "blockIdToReplaceLiquidsWith" => {
                let value = value.trim_matches('"').trim();
                if !value.is_empty() {
                    config.replace_block = value.to_owned();
                }
            }
            _ => {}
        }
    }
    config
}

/// The file the game writes when `config/rangedpumps-server.toml` is missing:
/// upstream's keys at this port's defaults.
pub fn format_config(config: &ServerConfig) -> String {
    format!(
        "# Ranged Pumps (Horizon) — server settings.\n\
         # The ring radius a fresh pump scans to (0-1024).\n\
         range = {}\n\
         # Ticks per scan move (0-1024; 0 moves every tick).\n\
         speed = {}\n\
         # Whether the pump uses energy to work (upstream useEnergy).\n\
         use_energy = {}\n\
         # FE taken per drained source (upstream energyUsagePerDrain).\n\
         energy_per_drain = {}\n\
         # FE taken per scan move (upstream energyUsagePerMove).\n\
         energy_per_move = {}\n\
         # Replace drained sources with replace_block (upstream replaceLiquidWithBlock).\n\
         replace_liquid_with_block = {}\n\
         # The block drained sources are replaced with (upstream blockIdToReplaceLiquidsWith).\n\
         replace_block = {}\n",
        config.range,
        config.speed,
        config.use_energy,
        config.energy_per_drain,
        config.energy_per_move,
        config.replace_liquid_with_block,
        config.replace_block
    )
}

/// The effective move period: upstream treats speed 0 as "every tick".
pub fn move_period(speed: u32) -> u32 {
    if speed == 0 { 1 } else { speed }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The position a call found, for the tests that only care about it.
    fn next(scan: &mut Scan, origin: Pos, min_y: i32, max_range: i32) -> Option<Pos> {
        scan.advance(origin, min_y, max_range).pos
    }

    #[test]
    fn column_counts_match_the_upstream_ring() {
        assert_eq!(Scan::column_count(-1), 1);
        assert_eq!(Scan::column_count(0), 8);
        assert_eq!(Scan::column_count(1), 16);
        assert_eq!(Scan::column_count(2), 24);
    }

    #[test]
    fn the_first_column_is_the_block_below_the_pump() {
        let mut scan = Scan::new();
        assert_eq!(next(&mut scan, [0, 64, 0], -64, 64), Some([0, 63, 0]));
    }

    #[test]
    fn a_column_descends_one_block_per_advance() {
        let mut scan = Scan::new();
        assert_eq!(next(&mut scan, [0, 64, 0], -64, 64), Some([0, 63, 0]));
        assert_eq!(next(&mut scan, [0, 64, 0], -64, 64), Some([0, 62, 0]));
        assert_eq!(next(&mut scan, [0, 64, 0], -64, 64), Some([0, 61, 0]));
    }

    #[test]
    fn range_zero_visits_the_eight_neighbours_after_the_below_column() {
        let mut scan = Scan::new();
        // The column below the pump is the whole of range -1.
        assert_eq!(next(&mut scan, [0, 64, 0], 63, 64), Some([0, 63, 0]));
        let mut ring = Vec::new();
        for _ in 0..8 {
            ring.push(next(&mut scan, [0, 64, 0], 63, 64).expect("a ring column"));
        }
        ring.sort_unstable();
        assert_eq!(
            ring,
            vec![
                [-1, 63, -1],
                [-1, 63, 0],
                [-1, 63, 1],
                [0, 63, -1],
                [0, 63, 1],
                [1, 63, -1],
                [1, 63, 0],
                [1, 63, 1],
            ]
        );
    }

    #[test]
    fn range_one_visits_a_sixteen_column_ring_at_radius_two() {
        let mut scan = Scan::new();
        assert_eq!(next(&mut scan, [0, 64, 0], 63, 1), Some([0, 63, 0]));
        // Consume the range-0 ring.
        for _ in 0..8 {
            next(&mut scan, [0, 64, 0], 63, 1);
        }
        let mut ring = Vec::new();
        for _ in 0..16 {
            ring.push(next(&mut scan, [0, 64, 0], 63, 1).expect("a ring column"));
        }
        assert_eq!(
            ring.iter()
                .filter(|p| p[0].abs() == 2 || p[2].abs() == 2)
                .count(),
            16
        );
        assert!(ring.iter().all(|p| p[0].abs() <= 2 && p[2].abs() <= 2));
    }

    #[test]
    fn the_scan_is_done_after_the_configured_range() {
        let mut scan = Scan::new();
        assert_eq!(next(&mut scan, [0, 64, 0], 63, 0), Some([0, 63, 0]));
        // The next advance switches to the range-0 ring.
        assert_eq!(next(&mut scan, [0, 64, 0], 63, 0), Some([-1, 63, -1]));
        for _ in 0..7 {
            assert!(next(&mut scan, [0, 64, 0], 63, 0).is_some());
        }
        assert_eq!(next(&mut scan, [0, 64, 0], 63, 0), None);
        assert_eq!(next(&mut scan, [0, 64, 0], 63, 0), None);
        assert_eq!(scan.range, 1);
    }

    #[test]
    fn a_pump_below_the_floor_ends_its_scan_without_opening_a_column() {
        // A pump standing on a dimension's lowest buildable layer: its columns all start below
        // `min_y`, so the whole scan is empty from the origin alone. Opening even one column here
        // is the unbounded tick the source review found: the ring holds `1 + 8 * (r + 1) +
        // 8 * r * (r + 1) / 2` columns, 17,161 at the default range and 4,206,601 at the maximum.
        for max_range in [DEFAULT_RANGE, MAX_RANGE] {
            let mut scan = Scan::new();
            let step = scan.advance([0, -64, 0], -64, max_range);
            assert_eq!(step.pos, None);
            assert_eq!(
                step.columns, 0,
                "range {max_range}: the scan opened a column although none can hold a block"
            );
            assert_eq!(
                scan.range,
                max_range + 1,
                "range {max_range}: the scan must be finished, not merely idle"
            );
            assert_eq!(scan.current, None);
            assert_eq!(
                PumpState::of(&scan, max_range, &Tank::EMPTY, 1000, false),
                PumpState::Done,
                "range {max_range}: the pump reports the finished scan"
            );
            // And it stays finished instead of starting the ring over.
            assert_eq!(scan.advance([0, -64, 0], -64, max_range), Step::NONE);
            assert_eq!(scan.range, max_range + 1);
        }
    }

    #[test]
    fn one_call_opens_at_most_one_column() {
        // The scan's cost per call, whatever the ring: a call either descends its current column
        // or opens the next one, never walks a run of columns.
        let mut scan = Scan::new();
        let mut calls = 0_u32;
        loop {
            let step = scan.advance([0, 8, 0], 6, 8);
            assert!(
                step.columns <= 1,
                "call {calls} opened {} columns",
                step.columns
            );
            calls += 1;
            if step.pos.is_none() {
                break;
            }
            assert!(calls < 10_000, "a range-8 scan is far smaller than this");
        }
        assert_eq!(scan.range, 9, "the scan finished at its configured range");
    }

    #[test]
    fn a_pump_on_the_bottom_block_stops_instead_of_descending_forever() {
        // A pump standing on the legal bottom block: every column of its scan starts below
        // `min_y`, so there is nothing to drain — the scan must finish, never decrement past
        // the floor, and never open a column to discover it.
        let mut scan = Scan::new();
        let mut seen = Vec::new();
        for _ in 0..64 {
            let step = scan.advance([0, -64, 0], -64, 0);
            assert_eq!(step.columns, 0);
            match step.pos {
                Some(pos) => seen.push(pos),
                None => break,
            }
        }
        assert!(
            seen.is_empty(),
            "a column that starts below min_y yields no position, got {seen:?}"
        );
        assert_eq!(
            scan.advance([0, -64, 0], -64, 0),
            Step::NONE,
            "and the scan is finished rather than stuck"
        );
    }

    #[test]
    fn a_column_ends_at_the_floor_and_the_next_one_starts() {
        // Reaching `min_y` is the end of the column; the next call moves on.
        let mut scan = Scan::new();
        assert_eq!(next(&mut scan, [0, -61, 0], -64, 0), Some([0, -62, 0]));
        assert_eq!(next(&mut scan, [0, -61, 0], -64, 0), Some([0, -63, 0]));
        assert_eq!(next(&mut scan, [0, -61, 0], -64, 0), Some([0, -64, 0]));
        assert_eq!(
            next(&mut scan, [0, -61, 0], -64, 0),
            Some([-1, -62, -1]),
            "the column below the pump ends at the floor, not past it"
        );
    }

    #[test]
    fn only_still_water_and_lava_sources_are_drained() {
        assert_eq!(
            source_fluid("minecraft:water", Some("0")),
            Some("minecraft:water")
        );
        assert_eq!(
            source_fluid("minecraft:lava", Some("0")),
            Some("minecraft:lava")
        );
        assert_eq!(source_fluid("minecraft:water", Some("1")), None);
        assert_eq!(source_fluid("minecraft:water", Some("7")), None);
        assert_eq!(source_fluid("minecraft:water", None), None);
        assert_eq!(source_fluid("minecraft:stone", None), None);
        assert_eq!(
            source_fluid("minecraft:oak_stairs", Some("0")),
            None,
            "a waterlogged stair is a stair block, not a source"
        );
    }

    #[test]
    fn a_tank_takes_whole_buckets_of_one_fluid_up_to_its_capacity() {
        let mut tank = Tank::EMPTY;
        assert_eq!(tank.room_for("minecraft:water"), TANK_CAPACITY);
        assert!(tank.insert_bucket("minecraft:water"));
        assert_eq!(tank.fluid.as_deref(), Some("minecraft:water"));
        assert_eq!(tank.amount, BUCKET);
        assert_eq!(tank.room_for("minecraft:water"), TANK_CAPACITY - BUCKET);
        assert!(tank.insert_bucket("minecraft:water"));
        assert_eq!(tank.amount, 2 * BUCKET);
    }

    #[test]
    fn a_tank_refuses_a_different_fluid_and_a_partial_bucket() {
        let mut tank = Tank::new("minecraft:water", BUCKET);
        assert_eq!(tank.room_for("minecraft:lava"), 0);
        assert!(!tank.can_take_bucket("minecraft:lava"));
        assert!(!tank.insert_bucket("minecraft:lava"));
        assert_eq!(tank.amount, BUCKET);

        let mut nearly = Tank::new("minecraft:water", TANK_CAPACITY - 999);
        assert!(!nearly.can_take_bucket("minecraft:water"));
        assert!(!nearly.insert_bucket("minecraft:water"));
        assert_eq!(nearly.amount, TANK_CAPACITY - 999);
    }

    #[test]
    fn the_state_is_done_then_full_else_working() {
        let working = Scan::new();
        assert_eq!(
            PumpState::of(&working, 64, &Tank::EMPTY, 1000, false),
            PumpState::Working
        );
        let full = Tank::new("minecraft:water", TANK_CAPACITY - 999);
        assert_eq!(
            PumpState::of(&working, 64, &full, 1000, false),
            PumpState::Full
        );
        let mut done = Scan::new();
        next(&mut done, [0, 64, 0], 63, 0);
        for _ in 0..9 {
            next(&mut done, [0, 64, 0], 63, 0);
        }
        assert_eq!(
            PumpState::of(&done, 0, &Tank::EMPTY, 1000, false),
            PumpState::Done
        );
    }

    #[test]
    fn an_unpowered_pump_reports_the_energy_state() {
        let working = Scan::new();
        assert_eq!(
            PumpState::of(&working, 64, &Tank::EMPTY, 0, false),
            PumpState::Energy
        );
        assert_eq!(
            PumpState::of(&working, 64, &Tank::EMPTY, 1, false),
            PumpState::Working
        );
    }

    #[test]
    fn done_outranks_energy_and_energy_outranks_full() {
        let mut done = Scan::new();
        next(&mut done, [0, 64, 0], 63, 0);
        for _ in 0..9 {
            next(&mut done, [0, 64, 0], 63, 0);
        }
        assert_eq!(
            PumpState::of(&done, 0, &Tank::EMPTY, 0, false),
            PumpState::Done
        );
        let working = Scan::new();
        let full = Tank::new("minecraft:water", TANK_CAPACITY - 999);
        assert_eq!(
            PumpState::of(&working, 64, &full, 0, false),
            PumpState::Energy
        );
        assert_eq!(
            PumpState::of(&working, 64, &full, 100, false),
            PumpState::Full
        );
    }

    #[test]
    fn a_signalled_pump_reports_the_redstone_state() {
        let working = Scan::new();
        assert_eq!(
            PumpState::of(&working, 64, &Tank::EMPTY, 1000, true),
            PumpState::Redstone
        );
        assert_eq!(
            PumpState::of(&working, 64, &Tank::EMPTY, 1000, false),
            PumpState::Working
        );
    }

    #[test]
    fn done_outranks_redstone_and_redstone_outranks_energy_and_full() {
        let mut done = Scan::new();
        next(&mut done, [0, 64, 0], 63, 0);
        for _ in 0..9 {
            next(&mut done, [0, 64, 0], 63, 0);
        }
        assert_eq!(
            PumpState::of(&done, 0, &Tank::EMPTY, 1000, true),
            PumpState::Done
        );
        let working = Scan::new();
        let full = Tank::new("minecraft:water", TANK_CAPACITY - 999);
        assert_eq!(
            PumpState::of(&working, 64, &full, 0, true),
            PumpState::Redstone
        );
        assert_eq!(
            PumpState::of(&working, 64, &full, 100, true),
            PumpState::Redstone
        );
        assert_eq!(
            PumpState::of(&working, 64, &full, 100, false),
            PumpState::Full
        );
    }

    #[test]
    fn one_drain_costs_100_fe_clamped_at_zero() {
        assert_eq!(energy_after_cost(500, ENERGY_PER_DRAIN), 400);
        assert_eq!(energy_after_cost(100, ENERGY_PER_DRAIN), 0);
        assert_eq!(energy_after_cost(50, ENERGY_PER_DRAIN), 0);
        assert_eq!(energy_after_cost(0, ENERGY_PER_DRAIN), 0);
        assert_eq!(
            energy_after_cost(ENERGY_CAPACITY, ENERGY_PER_DRAIN),
            ENERGY_CAPACITY - 100
        );
    }

    #[test]
    fn a_configured_cost_is_what_is_charged() {
        assert_eq!(energy_after_cost(1000, 250), 750);
        assert_eq!(energy_after_cost(750, 500), 250);
        assert_eq!(energy_after_cost(100, 500), 0);
        assert_eq!(energy_after_cost(500, 0), 500);
        assert_eq!(energy_after_cost(500, -5), 500);
    }

    #[test]
    fn config_defaults_apply_without_a_file() {
        assert_eq!(parse_config(""), ServerConfig::default());
        assert_eq!(
            parse_config("nonsense\nrange = banana\nspeed = soon\n"),
            ServerConfig::default()
        );
        assert_eq!(ServerConfig::default().range, 64);
        assert_eq!(ServerConfig::default().speed, 8);
    }

    #[test]
    fn config_values_clamp_to_the_upstream_ranges() {
        let clamped = parse_config("range = 99999\nspeed = -3\n");
        assert_eq!(clamped.range, 1024);
        assert_eq!(clamped.speed, 0);
        assert_eq!(parse_config("range = -1\n").range, 0);
        assert_eq!(parse_config("speed = 99999\n").speed, 1024);
        assert_eq!(parse_config("energy_per_drain = -5\n").energy_per_drain, 0);
        assert_eq!(
            parse_config("energy_per_move = 99999999999\n").energy_per_move,
            i32::MAX
        );
    }

    #[test]
    fn config_round_trips_through_format() {
        let config = ServerConfig {
            range: 3,
            speed: 64,
            use_energy: false,
            energy_per_drain: 250,
            energy_per_move: 500,
            replace_liquid_with_block: false,
            replace_block: "minecraft:dirt".to_owned(),
        };
        let text = format_config(&config);
        assert!(text.contains("range = 3"), "formatted config:\n{text}");
        assert!(text.contains("speed = 64"), "formatted config:\n{text}");
        assert!(
            text.contains("use_energy = false"),
            "formatted config:\n{text}"
        );
        assert!(
            text.contains("energy_per_drain = 250"),
            "formatted config:\n{text}"
        );
        assert!(
            text.contains("replace_block = minecraft:dirt"),
            "formatted config:\n{text}"
        );
        assert_eq!(parse_config(&text), config);
    }

    #[test]
    fn the_configured_costs_and_replacement_are_read() {
        let config = parse_config(
            "energy_per_drain = 250\nenergy_per_move = 500\n\
             replace_liquid_with_block = false\nreplace_block = \"minecraft:dirt\"\n",
        );
        assert_eq!(config.energy_per_drain, 250);
        assert_eq!(config.energy_per_move, 500);
        assert!(!config.replace_liquid_with_block);
        assert_eq!(config.replace_block, "minecraft:dirt");
        assert_eq!(replacement_block(&config), None);
        assert_eq!(
            replacement_block(&ServerConfig::default()),
            Some("minecraft:stone")
        );
        assert_eq!(parse_config("").energy_per_drain, 100);
        assert_eq!(parse_config("").energy_per_move, 0);
        assert!(parse_config("").replace_liquid_with_block);
        assert_eq!(parse_config("").replace_block, "minecraft:stone");
    }

    #[test]
    fn the_upstream_key_spellings_are_accepted_too() {
        let config = parse_config(
            "energyUsagePerDrain = 250\nenergyUsagePerMove = 500\n\
             replaceLiquidWithBlock = false\nblockIdToReplaceLiquidsWith = minecraft:dirt\n",
        );
        assert_eq!(config.energy_per_drain, 250);
        assert_eq!(config.energy_per_move, 500);
        assert!(!config.replace_liquid_with_block);
        assert_eq!(config.replace_block, "minecraft:dirt");
    }

    #[test]
    fn the_config_file_carries_the_upstream_runtime_keys() {
        let text = format_config(&ServerConfig::default());
        for key in [
            "energy_per_drain",
            "energy_per_move",
            "replace_liquid_with_block",
            "replace_block",
        ] {
            assert!(text.contains(key), "formatted config lacks {key}:\n{text}");
        }
    }

    #[test]
    fn use_energy_defaults_on_and_parses_both_spellings() {
        assert!(ServerConfig::default().use_energy);
        assert!(!parse_config("use_energy = false\n").use_energy);
        assert!(!parse_config("useEnergy = false\n").use_energy);
        assert!(parse_config("use_energy = banana\n").use_energy);
        assert!(parse_config("").use_energy);
    }

    #[test]
    fn disabled_energy_fills_to_full_every_tick() {
        assert_eq!(energy_at_tick_start(0, false), ENERGY_CAPACITY);
        assert_eq!(energy_at_tick_start(500, false), ENERGY_CAPACITY);
        assert_eq!(energy_at_tick_start(31_900, false), ENERGY_CAPACITY);
    }

    #[test]
    fn enabled_energy_stands_as_read() {
        assert_eq!(energy_at_tick_start(500, true), 500);
        assert_eq!(energy_at_tick_start(0, true), 0);
        assert_eq!(energy_at_tick_start(-5, true), 0);
        assert_eq!(energy_at_tick_start(99_999, true), ENERGY_CAPACITY);
    }

    #[test]
    fn speed_zero_means_move_every_tick() {
        assert_eq!(move_period(0), 1);
        assert_eq!(move_period(1), 1);
        assert_eq!(move_period(8), 8);
    }

    #[test]
    fn the_tank_gauge_is_the_clamped_fill_fraction() {
        assert_eq!(tank_gauge(0), 0.0);
        assert_eq!(tank_gauge(16_000), 0.5);
        assert_eq!(tank_gauge(TANK_CAPACITY), 1.0);
        assert_eq!(tank_gauge(-5), 0.0);
        assert_eq!(tank_gauge(99_999), 1.0);
    }

    #[test]
    fn the_gauge_box_grows_with_the_fill() {
        let (from0, to0) = gauge_box(0);
        let (from1, to1) = gauge_box(16_000);
        let (from2, to2) = gauge_box(TANK_CAPACITY);
        assert_eq!(from0, [0.42, 0.08, 1.0]);
        assert_eq!(to0[1], 0.08);
        assert!((to1[1] - 0.50).abs() < 0.001, "half top {}", to1[1]);
        assert!((to2[1] - 0.92).abs() < 0.001, "full top {}", to2[1]);
        assert_eq!(from1[0], from2[0]);
        assert_eq!(to1[0], to2[0]);
        assert_eq!(to1[2], to2[2]);
    }

    #[test]
    fn scan_round_trips_through_its_saved_fields() {
        let mut scan = Scan::new();
        next(&mut scan, [0, 64, 0], -64, 64);
        let (range, column_index, current) = scan.saved();
        let restored = Scan::from_saved(range, column_index, current);
        assert_eq!(restored, scan);
    }
}
