//! Ranged Pumps — the pump block entity, its scan and its tank, as one `impl Hooks`.
//!
//! `src/runtime.rs` is the port's pure logic (the scan, the still-source rule, the tank and its
//! state) and carries its own tests; this file is only the game glue.
//!
//! Upstream ticks a pump's block entity: every configured `speed` ticks it moves one block down
//! the current column (then the next column of the ring), drains a still source block into its
//! one 32-bucket tank, replaces the source with stone, and each tick pushes its tank into
//! neighbouring fluid handlers. The tank is the game's default fluid tanks for a mod block
//! (`Registrar::block_fluids`), saved in the entity's `fluids` compound; neighbours are reached
//! through the `horizon:fluids` capability and filled with `ResourceHandler::insert_any`.
mod runtime;

use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use mod_api::{
    self, BlockEntityPart, BlockEntityRef, BlockEntitySubmitEvent, BlockEntityTickEvent,
    BlockEntityTicksEvent, BlockPart, BlockUpdateFlags, Capability, ClientHost, Command,
    CommandArgumentValue, Compound, Config as ModConfig, ConfigFile, ConfigKind,
    ConfigLoadingEvent, ConfigReloadingEvent, CubeFace, Direction, FLUIDS, Flow, FluidResource,
    FluidStack, Hooks, HostSide, HostTransaction, InteractionResult, LevelRef, ModEnergyBuffer,
    ModFluidTanks, RegisterCommandsEvent, RegisterConfigsEvent, Registrar, RegistrationContext,
    ResourceHandler, RunModCommandEvent, ServerHost, Tag, Text, UseWithoutItemEvent,
};

use runtime::{
    ENERGY_CAPACITY, MAX_RANGE, Pos, PumpState, Scan, ServerConfig, TANK_CAPACITY, Tank,
    energy_after_cost, energy_at_tick_start, format_config, gauge_box, move_period, parse_config,
    replacement_block, source_fluid,
};

/// The server settings file (`config/rangedpumps-server.toml`, NeoForge's
/// `ModConfig.Type.SERVER` name for this mod id).
const CONFIG_FILE: &str = "rangedpumps-server.toml";

/// The server settings the hooks and the pump Part share (the bhc pattern:
/// defaults until `config_loading` hands the file back).
type Shared = Arc<Mutex<ServerConfig>>;

fn lock(shared: &Shared) -> MutexGuard<'_, ServerConfig> {
    shared.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The block and its item.
const PUMP: &str = "rangedpumps:pump";

// The pump's saved scan and tank, in the shapes the game keeps a mod block entity's compound and
// its declared tanks in: `range`/`columnIndex`/`currentPos` are upstream's three fields, and the
// tank list is `fluids` (`Fluid` + `Amount`), written by the game's default fluid provider.
//
// A compound's key type is UTF-16 and the API does not export it, so a key is taken from
// `Tag::String`'s own payload: the same conversion a mod's NBT string uses, with no name needed.

fn key_tag(name: &str) -> Tag {
    Tag::String(name.into())
}

fn tag<'a>(nbt: &'a Compound, name: &str) -> Option<&'a Tag> {
    let Tag::String(utf16) = key_tag(name) else {
        return None;
    };
    nbt.get(&utf16)
}

fn put(nbt: &mut Compound, name: &str, value: Tag) {
    if let Tag::String(utf16) = key_tag(name) {
        nbt.insert(utf16, value);
    }
}

fn drop_tag(nbt: &mut Compound, name: &str) {
    if let Tag::String(utf16) = key_tag(name) {
        nbt.remove(&utf16);
    }
}

fn int(nbt: &Compound, name: &str) -> Option<i32> {
    match tag(nbt, name) {
        Some(Tag::Int(value)) => Some(*value),
        _ => None,
    }
}

fn long(nbt: &Compound, name: &str) -> Option<i64> {
    match tag(nbt, name) {
        Some(Tag::Long(value)) => Some(*value),
        _ => None,
    }
}

/// Java `BlockPos.asLong`, the shape upstream saves `currentPos` in.
fn pack_pos([x, y, z]: Pos) -> i64 {
    ((i64::from(x) & 0x3FF_FFFF) << 38)
        | ((i64::from(z) & 0x3FF_FFFF) << 12)
        | (i64::from(y) & 0xFFF)
}

/// Java `BlockPos.getX/getY/getZ` (sign-extending each field).
fn unpack_pos(value: i64) -> Pos {
    [
        (value >> 38) as i32,
        ((value << 52) >> 52) as i32,
        ((value << 26) >> 38) as i32,
    ]
}

fn read_scan(nbt: &Compound) -> Scan {
    Scan::from_saved(
        int(nbt, "range").unwrap_or(-1),
        int(nbt, "columnIndex").unwrap_or(0),
        long(nbt, "currentPos").map(unpack_pos),
    )
}

fn write_scan(nbt: &mut Compound, scan: &Scan) {
    let (range, column_index, current) = scan.saved();
    put(nbt, "range", Tag::Int(range));
    put(nbt, "columnIndex", Tag::Int(column_index));
    match current {
        Some(pos) => {
            put(nbt, "currentPos", Tag::Long(pack_pos(pos)));
        }
        None => {
            drop_tag(nbt, "currentPos");
        }
    }
}

/// The pump's configured ring radius: the per-block `/rangedpumps range` value
/// when set, else the server config's `range` (upstream's global default).
fn configured_range(nbt: &Compound, default_range: i32) -> i32 {
    int(nbt, "configuredRange")
        .unwrap_or(default_range)
        .clamp(0, MAX_RANGE)
}

/// The entity's first tank, as the game keeps it under `fluids`.
fn read_tank(nbt: &Compound) -> Tank {
    let Some(Tag::List(list)) = tag(nbt, "fluids") else {
        return Tank::EMPTY;
    };
    let Some(Tag::Compound(entry)) = list.first() else {
        return Tank::EMPTY;
    };
    let fluid = match tag(entry, "Fluid") {
        Some(Tag::String(fluid)) if fluid.to_string_lossy() != "minecraft:empty" => {
            fluid.to_string_lossy()
        }
        _ => return Tank::EMPTY,
    };
    let amount = match tag(entry, "Amount") {
        Some(Tag::Int(amount)) => *amount,
        _ => 0,
    };
    Tank::new(&fluid, amount)
}

/// Write the first tank back in the game's `fluids` shape.
fn write_tank(nbt: &mut Compound, tank: &Tank) {
    let mut entry = Compound::new();
    put(
        &mut entry,
        "Fluid",
        Tag::String(tank.fluid.as_deref().unwrap_or("minecraft:empty").into()),
    );
    put(&mut entry, "Amount", Tag::Int(tank.amount));
    put(nbt, "fluids", Tag::List(vec![Tag::Compound(entry)]));
}

/// The pump's energy buffer, as the game's default energy provider keeps it: the int
/// `energy` in the saved compound (upstream `PumpEnergy`, a `SimpleEnergyHandler`).
fn read_energy(nbt: &Compound) -> i32 {
    int(nbt, "energy").unwrap_or(0).clamp(0, ENERGY_CAPACITY)
}

/// Write the buffer back in the provider's shape.
fn write_energy(nbt: &mut Compound, energy: i32) {
    put(nbt, "energy", Tag::Int(energy.clamp(0, ENERGY_CAPACITY)));
}

/// The authoritative level the server ticks now: the one a block entity's tick belongs to (a
/// parked level's block entities are not ticked, and a client of a server ticks no level).
fn in_place_level(host: &mut dyn ServerHost) -> Option<LevelRef> {
    host.levels()
        .list_levels()
        .into_iter()
        .find(|level| level.in_place(host))
}

/// The pump block entity at `pos`, if the block there is ours.
fn pump_at(host: &mut dyn ServerHost, level: LevelRef, pos: Pos) -> Option<BlockEntityRef> {
    let block = level.block(host, pos)?;
    (block.id(host) == PUMP)
        .then(|| host.block_entity(level, pos))
        .flatten()
}

/// The state and tank a pump reports, as upstream's `PumpState` line and tank line.
fn readout(nbt: &Compound, pos: Pos, signal: bool, default_range: i32) -> (String, String) {
    let scan = read_scan(nbt);
    let max_range = configured_range(nbt, default_range);
    let tank = read_tank(nbt);
    let energy = read_energy(nbt);
    let state_line = match PumpState::of(&scan, max_range, &tank, energy, signal) {
        PumpState::Working => {
            let at = scan.current.unwrap_or([pos[0], pos[1] - 1, pos[2]]);
            format!(
                "Scanning at {}, {}, {} (range: {} of {}).",
                at[0],
                at[1],
                at[2],
                scan.range.max(0),
                max_range
            )
        }
        PumpState::Full => "Internal tank is full.".to_string(),
        PumpState::Energy => "Insufficient energy.".to_string(),
        PumpState::Redstone => "Not working due to redstone signal.".to_string(),
        PumpState::Done => "Done.".to_string(),
    };
    let tank_line = format!(
        "{} {} / {} mB, energy {} / {} FE",
        tank.fluid.as_deref().unwrap_or("empty"),
        tank.amount,
        TANK_CAPACITY,
        energy,
        ENERGY_CAPACITY
    );
    (state_line, tank_line)
}

/// `/rangedpumps info`'s one-line summary of a pump.
fn info_line(nbt: &Compound, pos: Pos, signal: bool, default_range: i32) -> String {
    let scan = read_scan(nbt);
    let max_range = configured_range(nbt, default_range);
    let tank = read_tank(nbt);
    let energy = read_energy(nbt);
    let label = match PumpState::of(&scan, max_range, &tank, energy, signal) {
        PumpState::Working => "working",
        PumpState::Full => "full",
        PumpState::Energy => "energy",
        PumpState::Redstone => "redstone",
        PumpState::Done => "done",
    };
    let at = scan.current.unwrap_or([pos[0], pos[1] - 1, pos[2]]);
    format!(
        "Ranged Pump: {label}, range {} of {}, scan {}, {}, {}, {} {} / {} mB, energy {} / {} FE",
        scan.range.max(0),
        max_range,
        at[0],
        at[1],
        at[2],
        tank.fluid.as_deref().unwrap_or("empty"),
        tank.amount,
        TANK_CAPACITY,
        energy,
        ENERGY_CAPACITY
    )
}

/// Upstream `drainFluidAt(false)` + `tryReplaceLiquidWithBlock`: air first, then the configured
/// block (stone by default; an unknown id leaves air, as upstream's `orElse(null)`), so nearby
/// fluid updates see the removal.
fn replace_source(host: &mut dyn ServerHost, level: LevelRef, pos: Pos, config: &ServerConfig) {
    let flags = BlockUpdateFlags::NEIGHBORS | BlockUpdateFlags::CLIENTS;
    if let Some(air) = host.block_state_id("minecraft:air") {
        let _ = level.set_block(host, pos, air, flags);
    }
    if let Some(id) = replacement_block(config)
        && let Some(state) = host.block_state_id(id)
    {
        let _ = level.set_block(host, pos, state, flags);
    }
}

/// Upstream `fillNeighbors`: an equal share of the tank into every adjacent fluid handler that
/// has room for it, one whole move per neighbour. Returns how much left the pump.
fn push_output(host: &mut dyn ServerHost, level: LevelRef, pos: Pos, tank: &Tank) -> i32 {
    let Some(fluid) = tank.fluid.as_deref() else {
        return 0;
    };
    if tank.amount <= 0 {
        return 0;
    }
    let Some(fluid_key) = host.fluid_key(fluid) else {
        return 0;
    };
    let resource = FluidResource::of(&FluidStack::new(fluid_key, 1));
    let mut targets: Vec<Capability<dyn ResourceHandler<FluidResource>>> = Vec::new();
    for face in Direction::ALL {
        let [dx, dy, dz] = face.normal();
        let neighbour = [pos[0] + dx, pos[1] + dy, pos[2] + dz];
        if let Some(handler) = level.capability(host, &FLUIDS, neighbour, Some(face.opposite()))
            && (0..handler.size(host))
                .any(|index| handler.capacity(host, index, &resource) > handler.amount(host, index))
        {
            targets.push(handler);
        }
    }
    if targets.is_empty() {
        return 0;
    }
    let share = tank.amount / targets.len() as i32;
    if share <= 0 {
        return 0;
    }
    let mut moved = 0;
    for handler in targets {
        let went = host
            .transaction(|host, tx| {
                Ok::<u32, ()>(handler.insert_any(host, tx, &resource, share as u32))
            })
            .unwrap_or(0);
        moved += went as i32;
    }
    moved
}

/// One server tick of a pump: every `SPEED_TICKS`, advance the scan and drain a still source
/// block into the tank; then push the tank into the neighbours.
fn pump_tick(
    host: &mut dyn ServerHost,
    event: &mut BlockEntityTickEvent<'_>,
    config: &ServerConfig,
) {
    let Some(level) = in_place_level(host) else {
        return;
    };
    let pos = event.pos;
    let max_range = configured_range(&event.entity.nbt, config.range);
    let ticks = int(&event.entity.nbt, "ticks").unwrap_or(0).max(0) as u32;
    // Upstream drains only from the WORKING state: a neighbour signal is the
    // REDSTONE state and an empty buffer the ENERGY state; both freeze the scan
    // (the fluid push below still runs every tick).
    // Upstream fill-to-full: with `useEnergy` off the buffer tops up before the
    // drain gate every tick, so the gate below always sees a full buffer.
    let energy = energy_at_tick_start(read_energy(&event.entity.nbt), config.use_energy);
    if !config.use_energy {
        write_energy(&mut event.entity.nbt, energy);
    }
    // FE charged this tick: upstream extracts the move cost on every successful
    // move and the drain cost after a source is taken; both clamp at zero.
    let mut spent = 0i32;
    let signal = level.has_neighbor_signal(&*host, pos);
    if !signal
        && energy > 0
        && ticks.is_multiple_of(move_period(config.speed))
        && let Some((min_y, _height)) = level.height(host)
    {
        let mut scan = read_scan(&event.entity.nbt);
        // The probe walks a *copy*: a source the tank cannot take must leave the scan where it
        // was, so the next look retries that block. Advancing first (and saving the advance)
        // skipped every source behind a full tank for good.
        let mut next = scan;
        // One column at most per call, and a pump on the dimension's bottom layer finishes its
        // scan in constant time instead of walking 4,206,601 empty columns in one tick.
        match next.advance(pos, min_y, max_range).pos {
            Some(target) => {
                let block = level.block(host, target).map(|block| block.id(host));
                let level_property = level.block_property(host, target, "level");
                let committed =
                    match source_fluid(block.as_deref().unwrap_or(""), level_property.as_deref()) {
                        None => true,
                        Some(fluid) => {
                            let mut tank = read_tank(&event.entity.nbt);
                            // `insert_bucket` is false when the tank is full or holds another
                            // fluid; the source stays in the world and the scan waits.
                            if tank.insert_bucket(fluid) {
                                write_tank(&mut event.entity.nbt, &tank);
                                // Upstream charges `energyUsagePerDrain` once the source is
                                // taken; the move's own cost below still applies.
                                spent = spent.saturating_add(config.energy_per_drain);
                                replace_source(host, level, target, config);
                                true
                            } else {
                                false
                            }
                        }
                    };
                if committed {
                    scan = next;
                    // Upstream `energyUsagePerMove` on every successful move
                    // (0 by default, so this is a no-op out of the box).
                    spent = spent.saturating_add(config.energy_per_move);
                }
            }
            // The scan is finished: keep that, or it would start over.
            None => scan = next,
        }
        write_scan(&mut event.entity.nbt, &scan);
    }
    if spent > 0 {
        write_energy(&mut event.entity.nbt, energy_after_cost(energy, spent));
    }
    let tank = read_tank(&event.entity.nbt);
    let moved = push_output(host, level, pos, &tank);
    if moved > 0
        && let Some(fluid) = tank.fluid.as_deref()
    {
        write_tank(
            &mut event.entity.nbt,
            &Tank::new(fluid, tank.amount - moved),
        );
    }
    put(
        &mut event.entity.nbt,
        "ticks",
        Tag::Int((ticks as i32).wrapping_add(1)),
    );
}

/// The pump: its block entity (ticking, tank) and its block (the readout),
/// sharing the server settings the way the bhc port shares its config.
struct Pump {
    config: Shared,
}

#[mod_api::horizon_part]
impl BlockPart for Pump {
    /// A right click reports the state and the tank, as upstream's `useWithoutItem` does.
    fn use_without_item(
        &self,
        host: &mut dyn ServerHost,
        event: &mut UseWithoutItemEvent<'_>,
    ) -> Option<InteractionResult> {
        let pos = event.click.pos;
        let level = in_place_level(host)?;
        let entity = pump_at(host, level, pos)?;
        let data = entity.data(host)?;
        let signal = level.has_neighbor_signal(&*host, pos);
        let default_range = lock(&self.config).range;
        let (state_line, tank_line) = readout(&data, pos, signal, default_range);
        let player = host.player(event.click.player)?;
        let _ = player.tell(host, Text::literal(state_line));
        let _ = player.tell(host, Text::literal(tank_line));
        Some(InteractionResult::Success)
    }
}

#[mod_api::horizon_part]
impl BlockEntityPart for Pump {
    /// The pump ticks on the server (`EntityBlock.getTicker`).
    fn block_entity_ticks(&self, _host: &dyn mod_api::Host, event: &mut BlockEntityTicksEvent<'_>) {
        event.ticks = true;
    }

    fn block_entity_tick(&self, host: &mut dyn ServerHost, event: &mut BlockEntityTickEvent<'_>) {
        let config = lock(&self.config).clone();
        pump_tick(host, event, &config);
    }

    /// The tank gauge (port-added presentation; upstream renders nothing dynamic):
    /// a fluid-coloured panel on the front face whose height is the tank's fill
    /// fraction, drawn as an explicit box (pose scaling a block model proved
    /// not to vary its height; the box coordinates are the height).
    /// An empty tank draws nothing — the carried cube model shows.
    fn block_entity_submit(&self, _host: &dyn ClientHost, event: &mut BlockEntitySubmitEvent<'_>) {
        let tank = read_tank(&event.entity.nbt);
        if tank.amount <= 0 {
            return;
        }
        let sprite = if tank.fluid.as_deref() == Some("minecraft:lava") {
            "minecraft:block/orange_concrete"
        } else {
            "minecraft:block/blue_concrete"
        };
        let (from, to) = gauge_box(tank.amount);
        let face = CubeFace::new(sprite);
        event.draw.push();
        // Full-bright light (sky 15 << 4 | block 15 << 12): the End face sits in
        // dim light where concrete texels fall near any counting threshold.
        event.draw.set_light(0xFFF0);
        let _ = event.draw.cube(from, to, [Some(face); 6], 0x00FF_FFFF);
        event.draw.pop();
    }
}

#[derive(Default)]
struct Mod {
    config: Shared,
}

impl Mod {
    fn read_config(&self, file: &ConfigFile) {
        if file.mod_id != "rangedpumps" || file.file != CONFIG_FILE {
            return;
        }
        *lock(&self.config) = parse_config(&file.text);
    }
}

#[mod_api::horizon_mod]
impl Hooks for Mod {
    /// Declare the pump's block entity, its tanks and its commands' arguments.
    fn register(&self, r: &mut dyn Registrar, _: &RegistrationContext) {
        let block = r.block_key(PUMP);
        let kind = r.block_entity_type("pump").blocks(&[PUMP]).build();
        let _ = r.block_entity_part(
            &kind,
            Pump {
                config: Arc::clone(&self.config),
            },
        );
        // One 32-bucket tank, every face reaches it, and only output is allowed (upstream's
        // tank refuses external insertion and lets a neighbour drain it).
        let all = vec![0usize];
        let mut tanks = ModFluidTanks::default();
        tanks.tanks = vec![TANK_CAPACITY];
        tanks.faces = [
            all.clone(),
            all.clone(),
            all.clone(),
            all.clone(),
            all.clone(),
            all,
        ];
        tanks.inputs = Vec::new();
        tanks.outputs = vec![0];
        r.block_fluids(&block, tanks);
        // The energy buffer (upstream `PumpEnergy`): neighbours may insert into
        // every face; external extraction is denied (`extract` returns 0 upstream,
        // `max_extract` 0 here) — consumption is internal only.
        r.block_energy(
            &block,
            ModEnergyBuffer {
                capacity: ENERGY_CAPACITY,
                max_insert: ENERGY_CAPACITY,
                max_extract: 0,
                insert_faces: [true; 6],
                extract_faces: [false; 6],
            },
        );
    }

    /// The server settings live in `config/rangedpumps-server.toml` (upstream's
    /// `ModConfig.Type.SERVER` path): the game writes the defaults when the
    /// file is missing and hands the text back at `config_loading`.
    fn register_configs(&self, _host: HostSide, event: &mut RegisterConfigsEvent<'_>) {
        let config = ModConfig::new(
            "rangedpumps",
            ConfigKind::Server,
            &format_config(&ServerConfig::default()),
        )
        .file(CONFIG_FILE);
        event.configs.push(config);
    }

    fn config_loading(&self, _host: HostSide, event: &mut ConfigLoadingEvent<'_>) {
        self.read_config(event.config);
    }

    fn config_reloading(&self, _host: HostSide, event: &mut ConfigReloadingEvent<'_>) {
        self.read_config(event.config);
    }

    /// `/rangedpumps info|range`.
    fn register_commands(&self, _host: &mut dyn ServerHost, event: &mut RegisterCommandsEvent<'_>) {
        event
            .commands
            .push(Command::new("rangedpumps info <pos:block_pos>"));
        event.commands.push(Command::op(
            "rangedpumps range <pos:block_pos> <range:integer>",
            2,
        ));
    }

    /// Run the `/rangedpumps` commands a player types.
    fn run_mod_command(
        &self,
        host: &mut dyn ServerHost,
        event: &mut RunModCommandEvent<'_>,
    ) -> Flow {
        let invocation = event.command;
        let literals: Vec<&str> = invocation.literals.iter().map(String::as_str).collect();
        if !matches!(literals.as_slice(), ["rangedpumps", "info" | "range"]) {
            return Flow::Continue;
        }
        let Some(CommandArgumentValue::BlockPos(pos)) = invocation.argument("pos") else {
            feedback(
                host,
                "Usage: /rangedpumps info <x> <y> <z> or /rangedpumps range <x> <y> <z> <range>",
            );
            return Flow::Cancel;
        };
        let pos = *pos;
        let level = host
            .levels()
            .list_levels()
            .into_iter()
            .find(|level| level.dimension() == invocation.dimension);
        let Some(level) = level else {
            feedback(host, "No Ranged Pump there.");
            return Flow::Cancel;
        };
        match literals.as_slice() {
            ["rangedpumps", "info"] => {
                let Some(entity) = pump_at(host, level, pos) else {
                    feedback(host, "No Ranged Pump there.");
                    return Flow::Cancel;
                };
                let Some(data) = entity.data(host) else {
                    feedback(host, "No Ranged Pump there.");
                    return Flow::Cancel;
                };
                let signal = level.has_neighbor_signal(&*host, pos);
                let default_range = lock(&self.config).range;
                feedback(host, &info_line(&data, pos, signal, default_range));
            }
            ["rangedpumps", "range"] => {
                let Some(CommandArgumentValue::Integer(range)) = invocation.argument("range")
                else {
                    feedback(host, "The range must be a whole number.");
                    return Flow::Cancel;
                };
                let Some(entity) = pump_at(host, level, pos) else {
                    feedback(host, "No Ranged Pump there.");
                    return Flow::Cancel;
                };
                let clamped = (*range).clamp(0, MAX_RANGE);
                let Some(mut data) = entity.data(host) else {
                    feedback(host, "No Ranged Pump there.");
                    return Flow::Cancel;
                };
                // Re-scan from the block below with the new maximum.
                put(&mut data, "configuredRange", Tag::Int(clamped));
                write_scan(&mut data, &Scan::new());
                put(&mut data, "ticks", Tag::Int(0));
                if entity.replace_data(host, data).is_err() {
                    feedback(host, "No Ranged Pump there.");
                    return Flow::Cancel;
                }
                feedback(host, &format!("Ranged Pump range set to {clamped}."));
            }
            _ => return Flow::Continue,
        }
        Flow::Cancel
    }
}

/// The command's success feedback, routed to its originating source (the swapped-in player, the
/// console, a command block) as the command service does.
fn feedback(host: &mut dyn ServerHost, line: &str) {
    let _ = host.commands().feedback(Text::literal(line));
}
