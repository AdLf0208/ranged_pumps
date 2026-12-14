#!/usr/bin/env bash
# In-game check for Ranged Pumps 0.2.5: the pump drains still sources into its
# 32-bucket tank, feeds a neighbouring fluid handler, and a pump on the
# dimension's lowest buildable layer finishes its whole scan instead of walking
# the ring. Energy gating (upstream `useEnergy`, default true): the pump's
# 32,000 FE buffer (insert-only) gates the scan — 0 FE freezes it, one drain
# costs 100 FE. The harness charges buffers with `data merge block {energy:N}`
# (the default provider's saved key) and reads them back from `/rangedpumps info`.
#
# A native SDK package (one flat `.hmod`, api 0.2) is compiled into the game by
# the launcher, so this script needs a game that CARRIES this port:
#
#     ports/tools/launcher-game.sh build rangedpumps
#     eval "$(ports/tools/launcher-game.sh env rangedpumps)"
#     GAME=$GAME tools/e2e.sh
#
# CONTROL_GAME=<the same Nightly without the package> is the differential: the
# same script must fail at the first assertion there (the pump id is unknown), so
# a passing run cannot be vacuous.
#
# Every mod command is typed with `ctl chat "/cmd"` because `ctl command` runs the
# console path and bypasses the mod's own command hook.
#
# The End, in the void at x=200 (away from the central island and its ambient
# item entities). The player is teleported first so every chunk a fill touches is
# loaded. Water is a still source in the End, and the dimension's lowest
# buildable layer is y=0 — the floor case the source review asked about.
#
# Default run:
#  A  a water source under a pump is drained: the cell becomes stone and the
#     tank holds one bucket (1000 mB);
#  B  a cauldron beside the pump takes that bucket (`water_cauldron`), so the
#     tank's output path works;
#  C  a pump over air stays empty (control);
#  D  a waterlogged stair under a pump is not a source (control);
#  E  a source two blocks away from a range-0 pump is not drained (control);
#  F  `/rangedpumps range` re-scans from the block below and reports the new
#     maximum;
#  G  a pump on the lowest buildable layer (y=0) with the maximum range reports
#     the scan finished — at 1024 that ring is 4,206,601 columns, which the fixed
#     scan decides from the origin (the unit test pins the cost; the old scan
#     walked every column inside one tick).
#  H  a pump with no FE (fresh buffer 0) over a still source does not drain:
#     the source stays water, the tank stays empty, the state is `energy`.
#  I  a pump charged with 50 FE (< one drain's 100 FE cost) still drains:
#     the source becomes stone, the tank takes the bucket, the buffer clamps
#     to exactly 0 FE.
#  J  an FE-charged pump beside a redstone signal does not drain (source
#     stays water, tank empty, buffer untouched, state `redstone`); removing
#     the signal resumes the scan and the drain lands at exactly -100 FE.
#     SELFTEST_REDSTONE=1 flips J's signalled-state expectation alone.
#  K  server config: with no pre-existing file the defaults hold (fresh pump
#     reports max range 64 and scans at speed 8); after the harness rewrites
#     rangedpumps-server.toml (range=3, speed=64) and relaunches the same
#     world, a fresh pump reports max range 3 and its scan is still on the
#     first column after ~24 ticks. SELFTEST_CONFIG=1 flips K's range.
#
# SELFTEST=1 flips phase A's assertions (the cell must be stone; the buffer
# must drop 500 -> 400 FE) so the run MUST fail, proving the scenario can fail.
set -Eeuo pipefail
export LC_ALL=C
[ -z "${RP_DEBUG:-}" ] || set -x

CLONE=/home/adlf/Desktop/all_the_mods_10_rust_rewrite
PORT=$CLONE/ports/rangedpumps
CTL=${CTL:-}
GAME=${GAME:-}
CONTROL_GAME=${CONTROL_GAME:-}
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.3}}
SOCK=${SOCK:-/tmp/opencode/rangedpumps-e2e.sock}
SELFTEST=${SELFTEST:-0}
KEEP=${KEEP:-0}
WORLD=RangedPumpsE2E
# The End's void: a stone floor at y=100, air above it.
X0=200
FLOOR=100
PUMP_Y=102
MIN_Y=0

[ -n "$CTL" ] || CTL=$CLONE/ports/_shared/bin/horizon-7ec3f5b/horizon-ctl
[ -x "$CTL" ] || { echo "missing horizon-ctl: $CTL" >&2; exit 1; }
[ -n "$GAME" ] || {
    echo "set GAME=<a launcher-built horizon-client carrying this package>" >&2
    echo "(ports/tools/launcher-game.sh build rangedpumps)" >&2
    exit 1
}
[ -x "$GAME" ] || { echo "missing horizon-client: $GAME" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }

SCRATCH=$(mktemp -d "${E2E_TMP:-/tmp/opencode}/rangedpumps-home.XXXXXX")
export HORIZON_HOME=$SCRATCH/game
export HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data
export XDG_CONFIG_HOME=$SCRATCH/config
export HORIZON_NO_AUDIO=1
mkdir -p "$(dirname "$SOCK")" "$XDG_CONFIG_HOME"
rm -f "$SOCK"

ctl() { "$CTL" --socket "$SOCK" "$@"; }
say() { ctl chat "/$1" >/dev/null; }
fail() { echo "FAIL: $*" >&2; ctl logs --lines 60 >&2 || true; exit 1; }
on_error() { echo "FAIL: line $1: '$2' exited $?" >&2; ctl logs --lines 40 >&2 || true; }
trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR

cleanup() {
    local status=$?
    ctl quit >/dev/null 2>&1 || true
    sleep 1
    if [ "$KEEP" = 1 ]; then
        echo "kept scratch: $SCRATCH" >&2
    else
        rm -rf "$SCRATCH" 2>/dev/null || true
    fi
    # Last line of every run: `check-e2e-logs.py` reads it as the verdict.
    echo "EXIT:$status"
}
trap cleanup EXIT

# `/rangedpumps info`'s line for the pump at a position.
info() { # info X Y Z
    say "rangedpumps info $1 $2 $3"
    ctl wait 8 >/dev/null
    ctl messages 10 | jq -r '.chat[]' | grep -m1 'Ranged Pump:' || true
}
tank_fluid() { info "$1" "$2" "$3" | sed -n 's/.*, \(.*\) \([0-9][0-9]*\) \/ \([0-9][0-9]*\) mB.*/\1/p'; }
tank_amount() { info "$1" "$2" "$3" | sed -n 's/.*, \(.*\) \([0-9][0-9]*\) \/ \([0-9][0-9]*\) mB.*/\2/p'; }
energy_amount() { info "$1" "$2" "$3" | sed -n 's/.*, energy \([0-9][0-9]*\) \/ \([0-9][0-9]*\) FE.*/\1/p'; }
# Charge a pump's buffer through its saved compound (the default energy
# provider's `energy` int), the harness setter for the FE phases.
merge_energy() { # merge_energy X Y Z FE
    ctl command "execute in minecraft:the_end run data merge block $1 $2 $3 {energy:$4}" >/dev/null
    ctl wait 4 >/dev/null
}
state_word() { info "$1" "$2" "$3" | sed -n 's/^Ranged Pump: \([a-z]*\).*/\1/p'; }
block_name() { ctl block "$1" "$2" "$3" | jq -r '.name // .block // empty'; }
# A block write in the End, whatever dimension the player is in (the console path).
end_set() { ctl command "execute in minecraft:the_end run setblock $1 $2 $3 $4" >/dev/null; }
set_range() { # set_range X Y Z R
    say "rangedpumps range $1 $2 $3 $4"
    ctl wait 8 >/dev/null
}

launch() { # launch [WORLD]
    local world=${1:-$WORLD}
    rm -f "$SOCK"
    cd "$SCRATCH"
    "$CTL" --socket "$SOCK" launch \
        --game "$GAME" --world "$world" --seed 20261105 --creative --headless --wait \
        --resources "$RES" >/dev/null
    ctl wait-ready 120
    # The package is compiled into the game: its ids are the proof it loaded.
    ctl wait 40
}

# The End's void at X0: a stone floor, clear air above it. The player is put high above the target
# chunk first — the chunk loads with them — and lands on the floor only once it exists: teleporting
# straight to the final spot in an ungenerated chunk drops the player into the void.
arena() {
    ctl command "execute in minecraft:the_end run tp @s $X0.5 150 0.5" >/dev/null
    local loaded=false
    for _ in $(seq 1 120); do
        ctl wait 5 >/dev/null
        if [ "$(ctl block "$X0" 150 0 | jq -r '.loaded // false')" = true ]; then
            loaded=true
            break
        fi
    done
    [ "$loaded" = true ] || fail "the End arena chunk never loaded"
    ctl command "execute in minecraft:the_end run fill $((X0 - 4)) $FLOOR -4 $((X0 + 40)) $FLOOR 4 minecraft:stone" >/dev/null
    ctl wait 4 >/dev/null
    ctl command "execute in minecraft:the_end run fill $((X0 - 4)) $((FLOOR + 1)) -4 $((X0 + 40)) 110 4 minecraft:air" >/dev/null
    ctl wait 4 >/dev/null
    ctl command "execute in minecraft:the_end run kill @e[type=!player]" >/dev/null
    ctl command "execute in minecraft:the_end run tp @s $X0.5 101 0.5" >/dev/null
    ctl wait 20 >/dev/null
    local dimension
    dimension=$(ctl state | jq -r '.dimension // empty')
    [ "$dimension" = "minecraft:the_end" ] || fail "the player is in '$dimension', not the End"
    [ "$(block_name "$X0" "$FLOOR" 0)" = "minecraft:stone" ] || fail "the arena floor is not stone"
    [ "$(block_name "$X0" $((FLOOR + 1)) 0)" = "minecraft:air" ] || fail "the arena air above the floor is not air"
}

echo "== launch (The End arena, a game carrying this package) =="
launch
arena

echo "== the pump item and the pump block are this package's =="
pump_reply=$(ctl give rangedpumps:pump 1 2>&1 || true)
echo "  give: $pump_reply"
case "$pump_reply" in
    *"unknown item"*) fail "the game does not know rangedpumps:pump: $pump_reply" ;;
esac
ctl command "clear @s" >/dev/null

echo "== A: a still water source under the pump is drained into the tank =="
AX=$((X0 + 2))
end_set "$AX" "$PUMP_Y" 0 rangedpumps:pump
merge_energy "$AX" "$PUMP_Y" 0 500
end_set "$AX" "$FLOOR" 0 minecraft:water
ctl wait 40 >/dev/null
# The drained source is replaced with stone (upstream `tryReplaceLiquidWithBlock`).
a_cell=$(block_name "$AX" "$FLOOR" 0)
a_fluid=$(tank_fluid "$AX" "$PUMP_Y" 0)
a_amount=$(tank_amount "$AX" "$PUMP_Y" 0)
a_energy=$(energy_amount "$AX" "$PUMP_Y" 0)
echo "  source $AX,$FLOOR,0 -> $a_cell; tank $a_fluid $a_amount mB; energy $a_energy FE"
if [ "$SELFTEST" = 1 ]; then
    echo "(selftest: the drained cell must still read 'minecraft:water' and the buffer still 500 FE)"
    [ "$a_energy" = "500" ] || fail "SELFTEST: the pump spent energy ($a_energy FE left of 500), so the assertion is alive"
    [ "$a_cell" = "minecraft:water" ] || fail "SELFTEST: the pump drained the source ($a_cell), so the assertion is alive"
else
    [ "$a_cell" = "minecraft:stone" ] || fail "the drained source is '$a_cell', not stone"
    [ "$a_energy" = "400" ] || fail "the buffer holds $a_energy FE after one drain, expected 400 (500 - 100)"
fi
[ "$a_fluid" = "minecraft:water" ] || fail "the tank holds '$a_fluid', not water"
[ "$a_amount" = "1000" ] || fail "the tank holds $a_amount mB, expected one bucket"

echo "== B: a cauldron beside the pump takes the tank's bucket =="
BX=$((AX + 1))
end_set "$BX" "$PUMP_Y" 0 minecraft:cauldron
ctl wait 60 >/dev/null
b_cauldron=$(block_name "$BX" "$PUMP_Y" 0)
b_amount=$(tank_amount "$AX" "$PUMP_Y" 0)
b_energy=$(energy_amount "$AX" "$PUMP_Y" 0)
echo "  cauldron $BX,$PUMP_Y,0 -> $b_cauldron; pump tank now $b_amount mB; energy $b_energy FE"
[ "$b_cauldron" = "minecraft:water_cauldron" ] || fail "the cauldron became '$b_cauldron', expected water_cauldron"
[ "$b_amount" = "0" ] || fail "the pump still holds $b_amount mB after pushing it out"
[ "$b_energy" = "400" ] || fail "pushing fluid out changed the buffer to $b_energy FE, expected 400"

echo "== C: a pump over air stays empty (control) =="
CX=$((X0 + 4))
end_set "$CX" "$FLOOR" 0 minecraft:stone
end_set "$CX" "$PUMP_Y" 0 rangedpumps:pump
set_range "$CX" "$PUMP_Y" 0 4
ctl wait 60 >/dev/null
c_amount=$(tank_amount "$CX" "$PUMP_Y" 0)
c_state=$(state_word "$CX" "$PUMP_Y" 0)
echo "  pump $CX,$PUMP_Y,0: $c_state, tank $c_amount mB"
[ "$c_amount" = "0" ] || fail "the pump over air holds $c_amount mB"

echo "== D: a waterlogged stair is not a still source (control) =="
DX=$((X0 + 6))
end_set "$DX" "$FLOOR" 0 "minecraft:oak_stairs[waterlogged=true]"
end_set "$DX" "$PUMP_Y" 0 rangedpumps:pump
set_range "$DX" "$PUMP_Y" 0 0
ctl wait 60 >/dev/null
d_cell=$(block_name "$DX" "$FLOOR" 0)
d_amount=$(tank_amount "$DX" "$PUMP_Y" 0)
echo "  stair $DX,$FLOOR,0 still $d_cell; tank $d_amount mB"
[ "$d_cell" = "minecraft:oak_stairs" ] || fail "the waterlogged stair became '$d_cell'"
[ "$d_amount" = "0" ] || fail "a waterlogged stair filled the tank with $d_amount mB"

echo "== E: a source outside a range-0 pump's ring is not drained (control) =="
EX=$((X0 + 8))
end_set "$EX" "$FLOOR" 0 minecraft:stone
end_set $((EX + 2)) "$FLOOR" 0 minecraft:water
end_set "$EX" "$PUMP_Y" 0 rangedpumps:pump
set_range "$EX" "$PUMP_Y" 0 0
ctl wait 80 >/dev/null
e_far=$(block_name $((EX + 2)) "$FLOOR" 0)
e_amount=$(tank_amount "$EX" "$PUMP_Y" 0)
echo "  source $((EX + 2)),$FLOOR,0 still $e_far; range-0 pump tank $e_amount mB"
[ "$e_far" = "minecraft:water" ] || fail "a range-0 pump drained a source two blocks away ($e_far)"
[ "$e_amount" = "0" ] || fail "the range-0 pump holds $e_amount mB"

echo "== F: /rangedpumps range re-scans from the block below =="
FX=$((X0 + 10))
end_set "$FX" "$FLOOR" 0 minecraft:stone
end_set "$FX" "$PUMP_Y" 0 rangedpumps:pump
set_range "$FX" "$PUMP_Y" 0 3
f_line=$(info "$FX" "$PUMP_Y" 0)
echo "  $f_line"
case "$f_line" in
    *"range 0 of 3"*) ;;
    *) fail "the range command did not report 'range 0 of 3': $f_line" ;;
esac

echo "== G: a pump on the lowest buildable layer finishes its scan (y=$MIN_Y, range 1024) =="
GX=$((X0 + 12))
ctl command "execute in minecraft:the_end run setblock $GX $MIN_Y 0 minecraft:air" >/dev/null
ctl command "execute in minecraft:the_end run setblock $GX $MIN_Y 0 rangedpumps:pump" >/dev/null
ctl wait 4 >/dev/null
[ "$(block_name "$GX" "$MIN_Y" 0)" = "rangedpumps:pump" ] || fail "the pump was not placed on the lowest layer ($(block_name "$GX" "$MIN_Y" 0))"
merge_energy "$GX" "$MIN_Y" 0 1000
set_range "$GX" "$MIN_Y" 0 1024
ctl wait 40 >/dev/null
g_word=$(state_word "$GX" "$MIN_Y" 0)
g_line=$(info "$GX" "$MIN_Y" 0)
echo "  pump $GX,$MIN_Y,0: $g_word; $g_line"
[ "$g_word" = "done" ] || fail "the bottom-layer pump reports '$g_word', expected done"
# The server is still ticking after that scan: a block write and a read still land.
ctl command "execute in minecraft:the_end run setblock $((GX + 1)) $MIN_Y 0 minecraft:stone" >/dev/null
ctl wait 4 >/dev/null
[ "$(block_name $((GX + 1)) $MIN_Y 0)" = "minecraft:stone" ] || fail "the server stopped answering after the bottom-layer scan"

echo "== H: a pump with no FE does not drain (energy gate) =="
HX=$((X0 + 14))
end_set "$HX" "$PUMP_Y" 0 rangedpumps:pump
end_set "$HX" "$FLOOR" 0 minecraft:water
ctl wait 60 >/dev/null
h_cell=$(block_name "$HX" "$FLOOR" 0)
h_amount=$(tank_amount "$HX" "$PUMP_Y" 0)
h_energy=$(energy_amount "$HX" "$PUMP_Y" 0)
h_state=$(state_word "$HX" "$PUMP_Y" 0)
echo "  source $HX,$FLOOR,0 still $h_cell; tank $h_amount mB; energy $h_energy FE; state $h_state"
[ "$h_cell" = "minecraft:water" ] || fail "an unpowered pump drained the source ($h_cell)"
[ "$h_amount" = "0" ] || fail "an unpowered pump holds $h_amount mB"
[ "$h_energy" = "0" ] || fail "an unpowered pump reads $h_energy FE, expected 0"
[ "$h_state" = "energy" ] || fail "an unpowered pump reports '$h_state', expected energy"

echo "== I: a pump charged with 50 FE drains once and the buffer clamps to 0 =="
IX=$((X0 + 16))
end_set "$IX" "$PUMP_Y" 0 rangedpumps:pump
merge_energy "$IX" "$PUMP_Y" 0 50
end_set "$IX" "$FLOOR" 0 minecraft:water
ctl wait 60 >/dev/null
i_cell=$(block_name "$IX" "$FLOOR" 0)
i_fluid=$(tank_fluid "$IX" "$PUMP_Y" 0)
i_amount=$(tank_amount "$IX" "$PUMP_Y" 0)
i_energy=$(energy_amount "$IX" "$PUMP_Y" 0)
echo "  source $IX,$FLOOR,0 -> $i_cell; tank $i_fluid $i_amount mB; energy $i_energy FE"
[ "$i_cell" = "minecraft:stone" ] || fail "a 50 FE pump did not drain the source ($i_cell)"
[ "$i_amount" = "1000" ] || fail "a 50 FE pump holds $i_amount mB, expected one bucket"
[ "$i_energy" = "0" ] || fail "a 50 FE pump reads $i_energy FE after one drain, expected 0 (clamped)"

echo "== J: a signalled FE-charged pump does not drain; removing the signal resumes =="
JX=$((X0 + 18))
end_set "$JX" "$PUMP_Y" 0 rangedpumps:pump
merge_energy "$JX" "$PUMP_Y" 0 500
end_set $((JX + 1)) "$PUMP_Y" 0 minecraft:redstone_block
end_set "$JX" "$FLOOR" 0 minecraft:water
ctl wait 60 >/dev/null
j_cell=$(block_name "$JX" "$FLOOR" 0)
j_amount=$(tank_amount "$JX" "$PUMP_Y" 0)
j_energy=$(energy_amount "$JX" "$PUMP_Y" 0)
j_state=$(state_word "$JX" "$PUMP_Y" 0)
echo "  signalled: source $JX,$FLOOR,0 still $j_cell; tank $j_amount mB; energy $j_energy FE; state $j_state"
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_REDSTONE:-0}" = 1 ]; then
    echo "(selftest: the signalled pump must report 'working')"
    [ "$j_state" = "working" ] || fail "SELFTEST: expected state 'working', observed '$j_state' — the redstone assertion is alive"
else
    [ "$j_cell" = "minecraft:water" ] || fail "a signalled pump drained the source ($j_cell)"
    [ "$j_amount" = "0" ] || fail "a signalled pump holds $j_amount mB"
    [ "$j_energy" = "500" ] || fail "a signalled pump spent energy ($j_energy FE), expected untouched 500"
    [ "$j_state" = "redstone" ] || fail "a signalled pump reports '$j_state', expected redstone"
fi
end_set $((JX + 1)) "$PUMP_Y" 0 minecraft:air
ctl wait 60 >/dev/null
j2_cell=$(block_name "$JX" "$FLOOR" 0)
j2_fluid=$(tank_fluid "$JX" "$PUMP_Y" 0)
j2_amount=$(tank_amount "$JX" "$PUMP_Y" 0)
j2_energy=$(energy_amount "$JX" "$PUMP_Y" 0)
echo "  signal removed: source -> $j2_cell; tank $j2_fluid $j2_amount mB; energy $j2_energy FE"
[ "$j2_cell" = "minecraft:stone" ] || fail "after signal removal the source is '$j2_cell', not stone"
[ "$j2_fluid" = "minecraft:water" ] || fail "after signal removal the tank holds '$j2_fluid', not water"
[ "$j2_amount" = "1000" ] || fail "after signal removal the tank holds $j2_amount mB, expected one bucket"
[ "$j2_energy" = "400" ] || fail "after signal removal the buffer holds $j2_energy FE, expected 400 (500 - 100)"

range_max() { info "$1" "$2" "$3" | sed -n 's/.*range [0-9]* of \([0-9]*\),.*/\1/p'; }
scan_y() { info "$1" "$2" "$3" | sed -n 's/.*, scan [0-9-]*, \([0-9-]*\), [0-9-]*,.*/\1/p'; }

echo "== K0: defaults with no pre-existing config (range 64, speed 8) =="
KX=$((X0 + 32))
end_set "$KX" "$PUMP_Y" 0 rangedpumps:pump
merge_energy "$KX" "$PUMP_Y" 0 500
ctl wait 20 >/dev/null
k0_line=$(info "$KX" "$PUMP_Y" 0)
k0_range=$(echo "$k0_line" | sed -n 's/.*range [0-9]* of \([0-9]*\),.*/\1/p')
k0_scany=$(echo "$k0_line" | sed -n 's/.*, scan [0-9-]*, \([0-9-]*\), [0-9-]*,.*/\1/p')
echo "  $k0_line"
[ "$k0_range" = "64" ] || fail "the default config range reads $k0_range, expected 64: $k0_line"
[ -n "$k0_scany" ] && [ "$k0_scany" -le 99 ] || fail "default speed 8 scan y=$k0_scany after ~24 ticks, expected <= 99"

echo "== K: relaunch with server config range=3, speed=64 =="
ctl quit >/dev/null 2>&1 || true
sleep 2
cfg_found=0
for cfg in $(find "$SCRATCH" -name 'rangedpumps-server.toml'); do
    cfg_found=1
    echo "  editing $cfg"
    sed -i 's/^range = .*/range = 3/' "$cfg"
    sed -i 's/^speed = .*/speed = 64/' "$cfg"
    grep -E '^(range|speed) =' "$cfg" || true
done
[ "$cfg_found" = 1 ] || fail "no rangedpumps-server.toml was written under $SCRATCH (config registration missing)"
launch
arena
KX2=$((X0 + 36))
end_set "$KX2" "$PUMP_Y" 0 rangedpumps:pump
merge_energy "$KX2" "$PUMP_Y" 0 500
ctl wait 20 >/dev/null
k_line=$(info "$KX2" "$PUMP_Y" 0)
k_range=$(echo "$k_line" | sed -n 's/.*range [0-9]* of \([0-9]*\),.*/\1/p')
k_scany=$(echo "$k_line" | sed -n 's/.*, scan [0-9-]*, \([0-9-]*\), [0-9-]*,.*/\1/p')
echo "  $k_line"
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_CONFIG:-0}" = 1 ]; then
    echo "(selftest: the configured pump must still report max range 64)"
    [ "$k_range" = "64" ] || fail "SELFTEST: expected configured max range '64', observed '$k_range' — the config assertion is alive"
else
    [ "$k_range" = "3" ] || fail "the configured max range reads $k_range, expected 3: $k_line"
    [ "$k_scany" = "101" ] || fail "configured speed 64 scan y=$k_scany after ~24 ticks, expected 101 (first column only)"
fi

echo "PASS: a still water source under a pump became stone and filled its tank with one bucket, a cauldron beside it took that bucket, a pump over air, a waterlogged stair and a source outside a range-0 ring all stayed empty, /rangedpumps range re-scanned with the new maximum, a pump on the lowest buildable layer (range 1024, 4,206,601 columns) reported its scan done with the server still ticking, an unpowered pump left its source standing water with an empty tank in the energy state, a 50 FE pump drained once and clamped its buffer to 0 FE, a signalled FE-charged pump left its source standing water with its buffer untouched in the redstone state until the signal was removed, and the server config defaults (range 64, speed 8) held with no file while range=3/speed=64 across a relaunch moved the reported maximum and froze the cadence on the first column"
