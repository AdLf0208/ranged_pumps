#!/usr/bin/env bash
# In-game check for Ranged Pumps 0.2.10: the pump drains still sources into its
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
#     ports/tools/gh-slice.sh prepare (hosted) rangedpumps
#     eval "$(ports/tools/hosted workflow env (gh-slice.sh) rangedpumps)"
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
#  L  tank gauge (offscreen relaunch): empty/half/full tanks render a
#     fluid-coloured panel whose blue-pixel count grows with the fill, vs a
#     stone control in the same conditions. SELFTEST_RENDER=1 flips L.
#  M  use_energy=false (config relaunch): fill-to-full every tick — a pump
#     that was never charged reads exactly 32000 FE pre-drain, drains a
#     stacked column with no charge, and its sampled buffer stays inside the
#     derived [31900, 32000] refill bounds. SELFTEST_USEENERGY=1 flips M.
#  N  configured costs and replacement (config relaunch): with
#     energy_per_drain=250, energy_per_move=500, replace_block=minecraft:dirt
#     and speed=1024, one move window drains the source directly below:
#     1000 FE -> 250 FE, the cell becomes dirt, the tank holds one bucket.
#     SELFTEST_CONFIG2=1 flips N.
#  O  the carried pump recipe: the ingredients are placed in a crafting
#     table's 3x3 grid (OPO/LDW/OPO), the result slot must hold
#     rangedpumps:pump, taking it consumes every ingredient (the two buckets
#     leave their remainders), and the placed pump drops itself when broken.
#     SELFTEST_RECIPE=1 flips O (the result must NOT be the pump).
#  P  the carried zh_cn language: the offscreen launch runs with lang:zh_cn in
#     the scratch options.txt, so the hotbar name of rangedpumps:pump is the
#     zh_cn string (one CJK glyph); after `options-set lang en_us` the same
#     overlay is the en_us string ("Pump"). The name-ink bounding box in a
#     fixed band around the overlay must be narrower in zh_cn than in en_us.
#     A missing zh_cn.json falls back to "Pump" and the widths are equal, so
#     the assertion can fail (proved red before the eight files were carried).
#     SELFTEST_LOCALE=1 flips P (the zh_cn width must NOT be narrower).
#
# SELFTEST=1 flips phase A's assertions (the cell must be stone; the buffer
# must drop 500 -> 400 FE) so the run MUST fail, proving the scenario can fail.
set -Eeuo pipefail
export LC_ALL=C
[ -z "${RP_DEBUG:-}" ] || set -x

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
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
    echo "(ports/tools/gh-slice.sh prepare (hosted) rangedpumps)" >&2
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
# One rapid info sample (1-tick spacing; newest chat line wins).
energy_once() { say "rangedpumps info $1 $2 $3"; ctl wait 1 >/dev/null; ctl messages 10 | jq -r '.chat[]' | grep 'Ranged Pump:' | tail -1 | sed -n 's/.*, energy \([0-9][0-9]*\) \/ [0-9][0-9]* FE.*/\1/p'; }
# Charge a pump's buffer through its saved compound (the default energy
# provider's `energy` int), the harness setter for the FE phases.
merge_energy() { # merge_energy X Y Z FE
    ctl command "execute in minecraft:the_end run data merge block $1 $2 $3 {energy:$4}" >/dev/null
    ctl wait 4 >/dev/null
}
# Seed a tank through its saved `fluids` list (the default fluid provider's shape).
merge_tank() { # merge_tank X Y Z MB
    ctl command "execute in minecraft:the_end run data merge block $1 $2 $3 {fluids:[{Fluid:\"minecraft:water\",Amount:$4}]}" >/dev/null
    ctl wait 4 >/dev/null
}
# Saturated-blue pixels (the water gauge panel) in a screenshot's centre crop —
# the aimed block sits centre-frame; edges (neighbour pumps, sky) are excluded.
# Strict thresholds measured on the first proof run (empty tank reads 0).
blue_px() { # blue_px FILE
    python3 - "$1" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
w, h = im.size
px = im.load()
n = 0
for y in range(int(h * 0.25), int(h * 0.75)):
    for x in range(int(w * 0.38), int(w * 0.62)):
        r, g, b = px[x, y]
        if b > r + 25 and b > g + 10 and b > 80:
            n += 1
print(n)
PY
}
state_word() { info "$1" "$2" "$3" | sed -n 's/^Ranged Pump: \([a-z]*\).*/\1/p'; }
block_name() { ctl block "$1" "$2" "$3" | jq -r '.name // .block // empty'; }
# A block write in the End, whatever dimension the player is in (the console path).
end_set() { ctl command "execute in minecraft:the_end run setblock $1 $2 $3 $4" >/dev/null; }
set_range() { # set_range X Y Z R
    say "rangedpumps range $1 $2 $3 $4"
    ctl wait 8 >/dev/null
}

launch_offscreen() { # the render leg's launch: same world, offscreen renderer
    # Offscreen launches die intermittently at Vulkan init under concurrent
    # offscreen load from other slots (measured lease16/17); retry bounded.
    local _try
    for _try in 1 2 3; do
        rm -f "$SOCK"
        cd "$SCRATCH"
        if "$CTL" --socket "$SOCK" launch \
            --game "$GAME" --world "$WORLD" --seed 20261105 --creative --offscreen --wait \
            --resources "$RES" >/dev/null 2>&1 && ctl wait-ready 120 >/dev/null 2>&1; then
            ctl wait 40 >/dev/null
            return 0
        fi
        sleep 5
    done
    fail "offscreen launch failed after 3 attempts"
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
    # Fill can race chunk loading under load (measured once: floor not stone);
    # refill until the floor cell reads stone, max 3 attempts.
    local _try
    for _try in 1 2 3; do
        ctl command "execute in minecraft:the_end run fill $((X0 - 4)) $FLOOR -4 $((X0 + 64)) $FLOOR 4 minecraft:stone" >/dev/null
        ctl wait 10 >/dev/null
        [ "$(block_name "$X0" "$FLOOR" 0)" = "minecraft:stone" ] && break
    done
    ctl command "execute in minecraft:the_end run fill $((X0 - 4)) $((FLOOR + 1)) -4 $((X0 + 64)) 110 4 minecraft:air" >/dev/null
    ctl wait 10 >/dev/null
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

echo "== O: the carried pump recipe crafts and the pump drops itself =="
# click-slot computes its GUI pixel from the renderer, so this phase needs a
# renderer: it runs in an offscreen session, then the run returns to headless.
ctl quit >/dev/null 2>&1 || true
sleep 2
launch_offscreen
OX=$((X0 + 20))
PX=$((OX + 4))
end_set "$OX" "$FLOOR" 0 minecraft:crafting_table
ctl command "execute in minecraft:the_end run tp @s $((OX + 1)).5 101 0.5" >/dev/null
ctl wait 10 >/dev/null
ctl command "clear @s" >/dev/null
ctl give minecraft:obsidian 4 >/dev/null
ctl give minecraft:iron_pickaxe 2 >/dev/null
ctl give minecraft:lava_bucket 1 >/dev/null
ctl give minecraft:water_bucket 1 >/dev/null
ctl give minecraft:diamond_block 1 >/dev/null
ctl wait 5 >/dev/null
ctl interact "$OX" "$FLOOR" 0 >/dev/null || fail "interact with the crafting table failed"
ctl wait 10 >/dev/null
ctl menu | jq -c '{screen, station, carried, slots: [.slots[] | {slot, item: .stack.item, count: .stack.count}]}' || fail "ctl menu failed after opening the crafting table"
# The open menu's slots, as the ids click-slot takes: 100-108 grid, 200 result,
# 0-8 hotbar, 9-35 inventory.
menu_slot() { ctl menu | jq -r --arg it "$1" '[.slots[] | select(.stack.item == $it) | .slot] | first // empty'; }
menu_item() { ctl menu | jq -r --arg s "$1" '[.slots[] | select((.slot | tostring) == $s) | .stack.item] | first // "empty"'; }
click() { ctl click-slot "$@" >/dev/null || fail "click-slot $* failed"; ctl wait 3 >/dev/null; }
# The recipe pattern OPO / LDW / OPO: 4 obsidian (corners), 2 iron pickaxes
# (top and bottom middle), lava bucket, diamond block, water bucket (middle row).
o_inv=$(menu_slot minecraft:obsidian)
[ -n "$o_inv" ] || fail "no obsidian in the crafting menu's inventory"
click "$o_inv"
for g in 100 102 106 108; do click "$g" right; done
p_inv=$(menu_slot minecraft:iron_pickaxe)
[ -n "$p_inv" ] || fail "no iron pickaxe in the crafting menu's inventory"
# `give 2` may arrive as two single stacks: place one pickaxe per slot from a
# fresh read each time (a right click with an empty carried stack does nothing).
for g in 101 107; do
    p_inv=$(menu_slot minecraft:iron_pickaxe)
    [ -n "$p_inv" ] || fail "no iron pickaxe left for grid slot $g"
    click "$p_inv"
    click "$g" right
done
for pair in minecraft:lava_bucket:103 minecraft:diamond_block:104 minecraft:water_bucket:105; do
    inv=$(menu_slot "${pair%:*}")
    [ -n "$inv" ] || fail "no ${pair%:*} in the crafting menu's inventory"
    click "$inv"
    click "${pair##*:}"
done
o_result=$(menu_item 200)
echo "  crafting grid result slot: $o_result"
if [ "${SELFTEST_RECIPE:-0}" = 1 ]; then
    [ "$o_result" != "rangedpumps:pump" ] || fail "SELFTEST: the crafting table produced the pump ($o_result), so the assertion is alive"
else
    [ "$o_result" = "rangedpumps:pump" ] || fail "the crafting table shows '$o_result', not rangedpumps:pump (the carried recipe did not load)"
fi
click 200
click 8
ctl close >/dev/null
ctl wait 5 >/dev/null
o_counts=$(ctl inventory | jq -c '.counts')
echo "  inventory counts after the craft: $o_counts"
count_of() { printf '%s' "$o_counts" | jq -r --arg it "$1" '.[$it] // 0'; }
[ "$(count_of rangedpumps:pump)" = "1" ] || fail "the crafted pump is not in the inventory ($o_counts)"
[ "$(count_of minecraft:obsidian)" = "0" ] || fail "obsidian left after the craft ($o_counts)"
[ "$(count_of minecraft:iron_pickaxe)" = "0" ] || fail "an iron pickaxe is left after the craft ($o_counts)"
[ "$(count_of minecraft:lava_bucket)" = "0" ] || fail "the lava bucket is left after the craft ($o_counts)"
[ "$(count_of minecraft:water_bucket)" = "0" ] || fail "the water bucket is left after the craft ($o_counts)"
[ "$(count_of minecraft:diamond_block)" = "0" ] || fail "the diamond block is left after the craft ($o_counts)"
[ "$(count_of minecraft:bucket)" = "2" ] || fail "the two bucket remainders are not in the inventory ($o_counts)"
# Place the crafted pump and break it in SURVIVAL (a creative break drops
# nothing): the carried loot table must give it back.
ctl select rangedpumps:pump >/dev/null
ctl place "$PX" 101 0 >/dev/null
ctl wait 5 >/dev/null
o_placed=$(block_name "$PX" 101 0)
[ "$o_placed" = "rangedpumps:pump" ] || fail "the crafted pump did not place at $PX,101,0 ($o_placed)"
ctl command "gamemode survival @s" >/dev/null
ctl wait 5 >/dev/null
ctl break "$PX" 101 0 >/dev/null
ctl wait 5 >/dev/null
ctl collect 8 >/dev/null
ctl wait 5 >/dev/null
ctl command "gamemode creative @s" >/dev/null
ctl wait 5 >/dev/null
o_left=$(block_name "$PX" 101 0)
o_counts=$(ctl inventory | jq -c '.counts')
echo "  pump broken: cell $o_left; inventory counts $o_counts"
[ "$o_left" = "minecraft:air" ] || fail "the pump block survived the break ($o_left)"
[ "$(printf '%s' "$o_counts" | jq -r '.["rangedpumps:pump"] // 0')" = "1" ] || fail "the broken pump did not drop itself ($o_counts)"
# Leave the arena clean for the later phases, then return to the headless run.
end_set "$OX" "$FLOOR" 0 minecraft:stone
ctl command "clear @s" >/dev/null
ctl command "execute in minecraft:the_end run kill @e[type=!player]" >/dev/null
ctl wait 5 >/dev/null
ctl quit >/dev/null 2>&1 || true
sleep 2
launch
arena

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
    echo "(selftest, must fail) the drained cell must still read 'minecraft:water' and the buffer still 500 FE)"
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
    echo "(selftest: must fail) the signalled pump must report 'working')"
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
    echo "(selftest: must fail) the configured pump must still report max range 64)"
    [ "$k_range" = "64" ] || fail "SELFTEST: expected configured max range '64', observed '$k_range' — the config assertion is alive"
else
    [ "$k_range" = "3" ] || fail "the configured max range reads $k_range, expected 3: $k_line"
    [ "$k_scany" = "101" ] || fail "configured speed 64 scan y=$k_scany after ~24 ticks, expected 101 (first column only)"
fi

echo "== M: use_energy=false fills to full every tick (config relaunch) =="
ctl quit >/dev/null 2>&1 || true
sleep 2
cfg_found=0
for cfg in $(find "$SCRATCH" -name 'rangedpumps-server.toml'); do
    cfg_found=1
    sed -i 's/^range = .*/range = 64/' "$cfg"
    sed -i 's/^speed = .*/speed = 8/' "$cfg"
    if grep -q '^use_energy' "$cfg"; then
        sed -i 's/^use_energy = .*/use_energy = false/' "$cfg"
    else
        echo 'use_energy = false' >> "$cfg"
    fi
    echo "  edited $cfg:"; grep -E '^(range|speed|use_energy)' "$cfg" || true
done
[ "$cfg_found" = 1 ] || fail "no rangedpumps-server.toml under $SCRATCH for the use_energy edit"
launch
MX=$((X0 + 40))
end_set "$MX" "$PUMP_Y" 0 rangedpumps:pump
for DY in 99 98 97 96; do
    end_set "$MX" "$DY" 0 minecraft:water
done
ctl wait 2 >/dev/null
m_pre=$(energy_once "$MX" "$PUMP_Y" 0)
echo "  pre-drain buffer (never charged): $m_pre FE"
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_USEENERGY:-0}" = 1 ]; then
    echo "(selftest: must fail) the filled buffer must still read 0)"
    [ "$m_pre" = "0" ] || fail "SELFTEST: expected buffer '0', observed '$m_pre' — the useEnergy assertion is alive"
else
    [ "$m_pre" = "32000" ] || fail "use_energy=false pre-drain buffer is $m_pre FE, expected exactly 32000 (filled)"
fi
m_min=32000; m_max=0
for _i in $(seq 1 24); do
    v=$(energy_once "$MX" "$PUMP_Y" 0)
    if [ -n "$v" ]; then
        [ "$v" -lt "$m_min" ] && m_min=$v
        [ "$v" -gt "$m_max" ] && m_max=$v
    fi
    ctl wait 1 >/dev/null
done
ctl wait 40 >/dev/null
m_tank=$(tank_amount "$MX" "$PUMP_Y" 0)
m_c100=$(block_name "$MX" 99 0); m_c99=$(block_name "$MX" 98 0); m_c98=$(block_name "$MX" 97 0); m_c97=$(block_name "$MX" 96 0)
echo "  stacked cells -> $m_c100 $m_c99 $m_c98 $m_c97; tank $m_tank mB; sampled energy min=$m_min max=$m_max over 24 samples"
[ "$m_c100" = "minecraft:stone" ] && [ "$m_c99" = "minecraft:stone" ] && [ "$m_c98" = "minecraft:stone" ] && [ "$m_c97" = "minecraft:stone" ] || fail "stacked sources not all drained to stone: $m_c100 $m_c99 $m_c98 $m_c97"
[ "$m_tank" = "4000" ] || fail "use_energy=false pump tank holds $m_tank mB, expected 4000 (four drains, no charge)"
[ "$m_min" -ge 31900 ] && [ "$m_max" = "32000" ] || fail "energy window min=$m_min max=$m_max outside derived refill bounds [31900, 32000]"

echo "== N: configured costs and replacement block (config relaunch) =="
# Gap-4 rest: energy_per_drain, energy_per_move and the replacement block are
# read at runtime from the server config (capacities are declared at mod load,
# before any world's config exists - recorded as blocked). speed 1024 + a
# ticks reset make exactly ONE scan move happen in the read window, so the
# buffer arithmetic is deterministic: 1000 - 500 (move) - 250 (drain) = 250.
ctl quit >/dev/null 2>&1 || true
sleep 2
cfg_found=0
for cfg in $(find "$SCRATCH" -name 'rangedpumps-server.toml'); do
    cfg_found=1
    sed -i 's/^range = .*/range = 64/' "$cfg"
    sed -i 's/^speed = .*/speed = 1024/' "$cfg"
    sed -i 's/^use_energy = .*/use_energy = true/' "$cfg"
    for kv in 'energy_per_drain = 250' 'energy_per_move = 500' \
              'replace_liquid_with_block = true' 'replace_block = minecraft:dirt'; do
        key=${kv%% = *}
        if grep -q "^$key" "$cfg"; then
            sed -i "s#^$key = .*#$kv#" "$cfg"
        else
            echo "$kv" >> "$cfg"
        fi
    done
    echo "  edited $cfg:"; grep -E '^(range|speed|use_energy|energy_per_drain|energy_per_move|replace_liquid_with_block|replace_block)' "$cfg" || true
done
[ "$cfg_found" = 1 ] || fail "no rangedpumps-server.toml under $SCRATCH for the gap-4 edit"
launch
arena
NX=$((X0 + 60))
end_set "$NX" "$PUMP_Y" 0 rangedpumps:pump
end_set "$NX" $((PUMP_Y - 1)) 0 minecraft:water
# One command so no tick runs between the charge and the counter reset; the
# pump's next tick is then tick 0 of a 1024-tick period: exactly one move.
ctl command "execute in minecraft:the_end run data merge block $NX $PUMP_Y 0 {energy:1000,ticks:0}" >/dev/null
ctl wait 40 >/dev/null
n_cell=$(block_name "$NX" $((PUMP_Y - 1)) 0)
n_fluid=$(tank_fluid "$NX" "$PUMP_Y" 0)
n_amount=$(tank_amount "$NX" "$PUMP_Y" 0)
n_energy=$(energy_amount "$NX" "$PUMP_Y" 0)
echo "  source $NX,$((PUMP_Y - 1)),0 -> $n_cell; tank $n_fluid $n_amount mB; energy $n_energy FE"
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_CONFIG2:-0}" = 1 ]; then
    echo "(selftest: must fail) the configured pump must still show the defaults: stone, 900 FE)"
    [ "$n_energy" = "900" ] || fail "SELFTEST: expected default-cost buffer '900', observed '$n_energy' - the gap-4 assertion is alive"
    [ "$n_cell" = "minecraft:stone" ] || fail "SELFTEST: expected default replacement 'minecraft:stone', observed '$n_cell' - the gap-4 assertion is alive"
else
    [ "$n_cell" = "minecraft:dirt" ] || fail "the configured replacement is '$n_cell', expected minecraft:dirt"
    [ "$n_energy" = "250" ] || fail "the configured costs left $n_energy FE, expected 250 (1000 - 500 move - 250 drain)"
fi
[ "$n_fluid" = "minecraft:water" ] || fail "the configured pump tank holds '$n_fluid', not water"
[ "$n_amount" = "1000" ] || fail "the configured pump tank holds $n_amount mB, expected one bucket"

echo "== L: the tank gauge renders (offscreen relaunch) =="
# Rigs are placed and merged below in THIS (headless) session; the single
# offscreen launch afterwards loads them from disk for the shots. (One
# offscreen launch per leg: repeated offscreen relaunches proved unstable
# under concurrent load in lease15.)
SHOTS=${SHOT_DIR:-$CLONE/ports/_shared/evidence/rangedpumps/berender-gate/shots}
mkdir -p "$SHOTS"
aim_gauge() { # aim_gauge X — tp-with-rotation, VERIFIED by position readback:
    # `look-at` exits 1 intermittently under load (measured leases 19-21) and
    # teleports without rotation leave stale yaw; the tp itself also fails
    # intermittently (lease23). The tolerance is 0.15 blocks, not 1.0: at the
    # 2.5-block viewing distance a one-block error changes the panel's size by
    # more than half, and the whole-panel pixel count then reads a close-up as
    # a fuller tank (hosted runs 2026-12-16 measured half=3611 with its true
    # count ~420). An aim that cannot be verified fails the run instead of
    # producing a garbage count. Camera stands on the floor south of the rig
    # (eye ~102.6), facing north (yaw 180) pitched ~3° down.
    ctl command "execute in minecraft:the_end run kill @e[type=!player]" >/dev/null 2>&1 || true
    local _try _px _pz
    for _try in 1 2 3 4 5; do
        ctl command "execute in minecraft:the_end run tp @s $(( $1 )).5 101 2.5 180 3" >/dev/null 2>&1 || true
        ctl wait 10 >/dev/null 2>&1 || true
        _px=$(ctl state 2>/dev/null | jq -r '.player.position[0] // empty')
        _pz=$(ctl state 2>/dev/null | jq -r '.player.position[2] // empty')
        if [ -n "$_px" ] && [ -n "$_pz" ] \
            && awk -v a="$_px" -v b="$(( $1 ))" -v c="$_pz" \
                'BEGIN{d=a-(b+0.5); if(d<0)d=-d; e=c-2.5; if(e<0)e=-e; exit !(d<0.15 && e<0.15)}'; then
            return 0
        fi
    done
    echo "  aim_gauge: tp to x=$1 z=2.5 unverified after 5 attempts (last x=$_px z=$_pz)" >&2
    return 1
}
# Shoot until the panel reads (or attempts run out WITHOUT re-teleporting:
# re-teleporting resets chunk-fade visibility, measured leases 10-22, and the
# submit pass skips faded sections). Estimator per rig kind (measured
# leases 10-24): charged rigs take the MAX over attempts (false negatives
# from unrendered frames); empty/stone take the MIN (false positives from
# mis-aimed frames showing a charged neighbour). Assertions unchanged.
shot_counted() { # shot_counted X PNG MIN MODE(max|min)
    # A camera that could not be placed exactly invalidates the frame: report -1
    # so the ordering assertion fails instead of counting a wrong-aim shot.
    aim_gauge "$1" || { echo "-1"; return 0; }
    local best=-1 out _try
    # Poll with a fresh in-section remesh toggle per attempt: submit geometry
    # bakes at section mesh time and panel presence varies per mesh (measured
    # leases 1-25: same rig/state renders in some meshes, not others), so a
    # charged rig may need several remeshes before its panel bakes in.
    for _try in $(seq 1 20); do
        end_set $(( $1 - 1 )) 105 2 minecraft:stone >/dev/null 2>&1 || true
        ctl wait 10 >/dev/null 2>&1 || true
        end_set $(( $1 - 1 )) 105 2 minecraft:air >/dev/null 2>&1 || true
        ctl wait 200 >/dev/null
        for _shot in 1 2 3; do
            ctl screenshot "$2" >/dev/null 2>&1 && break
            ctl wait 20 >/dev/null 2>&1 || true
        done
        out=$(blue_px "$2")
        if [ "$4" = "min" ]; then
            if [ "$best" -lt 0 ] || [ "$out" -lt "$best" ]; then best=$out; fi
            [ "$best" -le "$3" ] && break
        else
            [ "$out" -gt "$best" ] && best=$out
            [ "$best" -ge "$3" ] && break
        fi
    done
    echo "$best"
}
# All rigs placed and charged first, merged server-side (verified via info),
# then ONE relaunch so the client loads `fluids` from disk (in-session merge
# sync to the client copy is intermittent, probe-gauge-sync.log). One section
# remesh toggle after the relaunch, a long settle, then turn-only shots from
# the fixed camera south of the empty rig. Neighbour rigs sit outside the
# centre crop (4+ blocks lateral at 2.5-block viewing distance).
LX0=$((X0 + 40))
LX1=$((X0 + 44))
LX2=$((X0 + 48))
SX=$((X0 + 52))
end_set "$LX0" "$PUMP_Y" 0 minecraft:air
end_set "$LX0" "$PUMP_Y" 0 rangedpumps:pump
end_set "$LX1" "$PUMP_Y" 0 rangedpumps:pump
merge_tank "$LX1" "$PUMP_Y" 0 16000
for _try in 1 2 3; do
    [ "$(tank_amount "$LX1" "$PUMP_Y" 0)" = "16000" ] && break
    merge_tank "$LX1" "$PUMP_Y" 0 16000
done
echo "  half rig after merge: tank $(tank_amount "$LX1" "$PUMP_Y" 0) mB"
end_set "$LX2" "$PUMP_Y" 0 rangedpumps:pump
merge_tank "$LX2" "$PUMP_Y" 0 32000
for _try in 1 2 3; do
    [ "$(tank_amount "$LX2" "$PUMP_Y" 0)" = "32000" ] && break
    merge_tank "$LX2" "$PUMP_Y" 0 32000
done
echo "  full rig after merge: tank $(tank_amount "$LX2" "$PUMP_Y" 0) mB"
end_set "$SX" "$PUMP_Y" 0 minecraft:stone
ctl wait 20 >/dev/null
ctl quit >/dev/null 2>&1 || true
sleep 2
# Phase P launches in Chinese: the scratch options.txt carries lang:zh_cn
# (the exact route the slice names), so the zh frame is guaranteed at startup.
opt_found=0
for opt in $(find "$SCRATCH" -maxdepth 2 -name options.txt); do
    opt_found=1
    if grep -q '^lang:' "$opt"; then
        sed -i 's/^lang:.*/lang:zh_cn/' "$opt"
    else
        echo 'lang:zh_cn' >> "$opt"
    fi
    echo "  options.txt before the locale launch: $(grep -E '^(lang|guiScale):' "$opt" | tr '\n' ' ')"
done
if [ "$opt_found" = 0 ]; then
    echo 'lang:zh_cn' > "$SCRATCH/options.txt"
    echo "  options.txt created for the locale launch: lang:zh_cn"
fi
launch_offscreen
ctl wait 200 >/dev/null
# One in-section block toggle forces a remesh so submit re-reads the synced
# client BE data (geometry bakes at mesh time, probe-gauge-sync.log). Retry
# while the fresh world settles (setblock can fail transiently right after
# launch under load, measured leases 16-18).
for _try in 1 2 3 4 5; do
    if end_set $((LX1 - 1)) 105 2 minecraft:stone; then
        ctl wait 10 >/dev/null
        end_set $((LX1 - 1)) 105 2 minecraft:air && break
    fi
    ctl wait 40 >/dev/null
done
ctl command "execute in minecraft:the_end run kill @e[type=!player]" >/dev/null || true
ctl command "execute in minecraft:the_end run tp @s $((LX0)).5 103.5 2.5" >/dev/null
ctl wait 400 >/dev/null
for rig in "$LX0" "$LX1" "$LX2"; do echo "  post-relaunch tank($rig): $(tank_amount "$rig" "$PUMP_Y" 0) mB"; done
echo "== P: the carried zh_cn language renders in the hotbar name =="
# The L launch above ran with lang:zh_cn in the scratch options.txt, so the
# zh frame is guaranteed at startup; the en_us reference is taken after
# `options-set lang en_us`, which reloads translations synchronously and
# saves options.txt. A fixed GUI scale makes the overlay band exact: the
# selected item's name is drawn at guiHeight-45 in creative, the hotbar top
# at guiHeight-22. The ink bounding box is measured against a name-free
# baseline; the zh_cn name is one CJK glyph, the en_us one four Latin ones.
name_width() { # name_width BASE SHOT -> ink bbox width of the hotbar name
    python3 - "$1" "$2" <<'PY'
import sys
from PIL import Image
base = Image.open(sys.argv[1]).convert("RGB")
shot = Image.open(sys.argv[2]).convert("RGB")
w, h = base.size
x0, x1 = w // 2 - 100, w // 2 + 100
y0, y1 = h - 105, h - 55
pb, ps = base.load(), shot.load()
xs = []
for y in range(max(0, y0), min(h, y1)):
    for x in range(max(0, x0), min(w, x1)):
        rb, gb, bb = pb[x, y]
        rs, gs, bs = ps[x, y]
        if abs(rb - rs) + abs(gb - gs) + abs(bb - bs) > 60:
            xs.append(x)
print(max(xs) - min(xs) + 1 if xs else 0)
PY
}
p_guiscale=$(ctl options-get guiScale | jq -r '.options.guiScale.value // 0')
gs_reply=$(ctl options-set guiScale 2 2>&1) || fail "options-set guiScale 2 failed: $gs_reply"
case "$gs_reply" in
    *'"value":2'*) ;;
    *) fail "guiScale did not apply (reply: $gs_reply); the name band assumes scale 2" ;;
esac
ctl command "clear @s" >/dev/null
ctl give rangedpumps:pump 1 >/dev/null
ctl wait 6 >/dev/null
ctl select 2 >/dev/null
ctl wait 12 >/dev/null
ctl screenshot "$SHOTS/locale-base.png"
ctl select rangedpumps:pump >/dev/null
ctl wait 2 >/dev/null
ctl screenshot "$SHOTS/locale-zh.png"
lang_reply=$(ctl options-set lang en_us 2>&1) || fail "options-set lang en_us failed: $lang_reply"
ctl wait 6 >/dev/null
ctl select 2 >/dev/null
ctl select rangedpumps:pump >/dev/null
ctl wait 2 >/dev/null
ctl screenshot "$SHOTS/locale-en.png"
p_zh=$(name_width "$SHOTS/locale-base.png" "$SHOTS/locale-zh.png")
p_en=$(name_width "$SHOTS/locale-base.png" "$SHOTS/locale-en.png")
echo "  hotbar name ink width: zh_cn=$p_zh en_us=$p_en (options-set: $lang_reply)"
if [ "${SELFTEST_LOCALE:-0}" = 1 ]; then
    echo "(selftest: must fail) the zh_cn name must not be narrower than en_us)"
    [ "$p_zh" -ge "$p_en" ] || fail "SELFTEST: the zh_cn name is narrower ($p_zh < $p_en), so the assertion is alive"
else
    [ "$p_zh" -gt 0 ] || fail "no hotbar name ink in the zh_cn frame"
    [ "$p_en" -gt 0 ] || fail "no hotbar name ink in the en_us frame"
    [ "$p_zh" -lt "$p_en" ] || fail "the zh_cn name ink width $p_zh is not narrower than en_us $p_en (zh_cn.json missing or not loaded?)"
fi
# Leave the later phases the settings they expect: the original GUI scale.
ctl options-set guiScale "$p_guiscale" >/dev/null 2>&1 || true

l_empty=$(shot_counted "$LX0" "$SHOTS/gauge-empty.png" 0 min)
l_half=$(shot_counted "$LX1" "$SHOTS/gauge-half.png" 150 max)
l_full=$(shot_counted "$LX2" "$SHOTS/gauge-full.png" 300 max)
l_stone=$(shot_counted "$SX" "$SHOTS/control-stone.png" 0 min)
echo "  blue px (centre crop): empty=$l_empty half=$l_half full=$l_full stone-control=$l_stone (shots in berender-gate/shots/)"
if [ "$SELFTEST" = 1 ] || [ "${SELFTEST_RENDER:-0}" = 1 ]; then
    echo "(selftest: must fail) the empty gauge must still show the full panel)"
    [ "$l_empty" -ge 300 ] || fail "SELFTEST: empty-gauge blue=$l_empty, expected >= 300 — the render assertion is alive"
else
    [ "$l_half" -gt "$l_empty" ] || fail "half tank blue=$l_half not greater than empty=$l_empty"
    [ "$l_full" -gt "$l_half" ] || fail "full tank blue=$l_full not greater than half=$l_half"
    [ "$l_half" -ge 150 ] || fail "half tank blue=$l_half < 150 (panel not rendered?)"
    [ "$l_full" -ge 300 ] || fail "full tank blue=$l_full < 300 (panel not rendered?)"
    [ "$l_stone" -lt "$l_half" ] || fail "stone control blue=$l_stone not below half=$l_half (scene artefact, not the gauge)"
fi


echo "PASS: a still water source under a pump became stone and filled its tank with one bucket, a cauldron beside it took that bucket, a pump over air, a waterlogged stair and a source outside a range-0 ring all stayed empty, /rangedpumps range re-scanned with the new maximum, a pump on the lowest buildable layer (range 1024, 4,206,601 columns) reported its scan done with the server still ticking, an unpowered pump left its source standing water with an empty tank in the energy state, a 50 FE pump drained once and clamped its buffer to 0 FE, a signalled FE-charged pump left its source standing water with its buffer untouched in the redstone state until the signal was removed, the server config defaults (range 64, speed 8) held with no file while range=3/speed=64 across a relaunch moved the reported maximum and froze the cadence on the first column, offscreen the tank gauge panel grew with the fill (empty/half/full blue counts ordered, stone control below half), and with use_energy=false an uncharged pump read exactly 32000 FE before draining a stacked column to 4000 mB with its sampled buffer inside the derived [31900, 32000] refill bounds, and with the configured costs and replacement block (energy_per_drain 250, energy_per_move 500, replace_block minecraft:dirt) one move window drained the source directly below leaving exactly 250 FE of 1000 with the cell replaced by the configured dirt, and the carried pump recipe crafted in a crafting table (OPO/LDW/OPO: every ingredient consumed, the two buckets left their remainders, the result was rangedpumps:pump) with the placed pump dropping itself when broken, and the carried zh_cn language loaded (the pump's hotbar name ink box narrowed from the en_us fallback to the zh_cn glyph)"
