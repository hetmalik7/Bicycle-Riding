#!/data/data/com.termux/files/usr/bin/env bash
# Fast headless test runner for the bicycle project.
#
# Usage (works from any directory):
#   bash tools/run_tests.sh                 # suites affected by uncommitted changes
#   bash tools/run_tests.sh all             # every suite, in parallel
#   bash tools/run_tests.sh bike terrain    # matching suites (name or test_*.gd)
#   bash tools/run_tests.sh -j 4 all        # limit parallel jobs (default: 3)
#
# Env: GODOT=/path/to/godot (default: godot), TEST_TIMEOUT=seconds (default 280)
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
TEST_TIMEOUT="${TEST_TIMEOUT:-280}"
JOBS=3
MODE="changed"
SELECT=()

while [ $# -gt 0 ]; do
	case "$1" in
		-j) JOBS="$2"; shift 2 ;;
		-j*) JOBS="${1#-j}"; shift ;;
		all|changed) MODE="$1"; shift ;;
		-h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) MODE="select"; SELECT+=("$1"); shift ;;
	esac
done

# Map a changed project path to the suites that exercise it. Keep this list
# coarse enough that it never misses a dependency, but tighter than "all".
suites_for_path() {
	local p="$1"
	case "$p" in
		tests/test_*.gd) basename "$p" .gd ;;
		scripts/bike/bike_variants.gd)
			echo "test_bike_variants test_interact" ;;
		scripts/audio/*|assets/audio/*)
			echo "test_audio" ;;
		scripts/bike/*|scenes/bike/*|scenes/dev/test_ground.tscn)
			echo "test_raycast_bike test_bike test_bike_rig test_gears test_bike_variants test_touch_controls test_surfaces test_interact test_repair test_audio" ;;
		scripts/ui/*|scenes/ui/*)
			echo "test_touch_controls test_bike test_interact test_repair test_audio" ;;
		scripts/player/*|scripts/items/*|scenes/player/*)
			echo "test_survival_inventory test_interact test_world_pois test_repair test_audio" ;;
		scripts/world/world_pois.gd|scripts/world/poi_loot.gd|scripts/world/garage_poi.gd|scripts/world/shack_poi.gd|scripts/world/berry_bush.gd|scripts/world/shelter_zone.gd)
			echo "test_world_pois test_interact test_forest_props test_audio" ;;
		scripts/world/TerrainGenerator.gd|scenes/world/world.tscn|assets/world/terrain.gdshader|assets/world/water.gdshader)
			echo "test_terrain_generator test_terrain test_streams test_forest_props test_surfaces test_interact test_day_night test_audio" ;;
		scripts/world/forest_props.gd)
			echo "test_forest_props test_terrain test_world_pois" ;;
		scripts/world/day_night_cycle.gd|assets/world/day_night_sky.gdshader)
			echo "test_day_night test_world_pois test_audio" ;;
		docs/*|tools/*|README.md|PROGRESS.md|*.md|*.png|*.import|.nomedia)
			;;
		*) echo "ALL" ;;
	esac
}

collect_changed() {
	local files=()
	while IFS= read -r f; do [ -n "$f" ] && files+=("$f"); done < <(
		cd "$ROOT" && { git diff --name-only HEAD 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; }
	)
	local picked=""
	for f in "${files[@]}"; do
		local s
		s="$(suites_for_path "$f")"
		if [ "$s" = "ALL" ]; then
			picked="ALL"
			break
		fi
		picked="$picked $s"
	done
	echo "$picked"
}

resolve_suite() {
	local a="${1%.gd}"
	a="${a#tests/}"
	case "$a" in *.uid) return 1 ;; esac
	if [ -f "$ROOT/tests/$a.gd" ]; then
		echo "$a"
		return 0
	fi
	local hits=()
	for f in "$ROOT"/tests/test_"$a"*.gd; do
		[ -f "$f" ] && hits+=("$(basename "$f" .gd)")
	done
	if [ "${#hits[@]}" -eq 1 ]; then
		echo "${hits[0]}"
		return 0
	fi
	if [ "${#hits[@]}" -gt 1 ]; then
		echo "Ambiguous suite '$1': ${hits[*]}" >&2
		return 2
	fi
	echo "No test suite matches '$1'" >&2
	return 1
}

SUITES=()
case "$MODE" in
	all)
		SUITES=($(cd "$ROOT/tests" && ls test_*.gd | sed 's/\.gd$//' | sort))
		;;
	changed)
		raw="$(collect_changed)"
		if [ -z "$(echo "$raw" | tr -d ' ')" ]; then
			echo "No mapped code changes; running all suites."
			SUITES=($(cd "$ROOT/tests" && ls test_*.gd | sed 's/\.gd$//' | sort))
		elif [ "$(echo "$raw" | tr -d ' ')" = "ALL" ]; then
			echo "Unmapped file changed; running all suites."
			SUITES=($(cd "$ROOT/tests" && ls test_*.gd | sed 's/\.gd$//' | sort))
		else
			mapfile -t SUITES < <(printf '%s\n' $raw | sort -u)
			echo "Changed files map to: ${SUITES[*]}"
		fi
		;;
	select)
		for a in "${SELECT[@]}"; do
			out="$(resolve_suite "$a")" || exit 1
			SUITES+=("$out")
		done
		mapfile -t SUITES < <(printf '%s\n' "${SUITES[@]}" | sort -u)
		;;
esac

if [ "${#SUITES[@]}" -eq 0 ]; then
	echo "Nothing to run."
	exit 0
fi

LOGDIR="$(mktemp -d "${TMPDIR:-/tmp}/bike-tests.XXXXXX")"
START_NS="$(date +%s%N)"
FAILED=()
declare -A PIDS=()
TOTAL="${#SUITES[@]}"
RUNNING=0

run_suite() {
	local name="$1"
	( cd "$ROOT" && timeout "$TEST_TIMEOUT" "$GODOT" --headless --path . -s "res://tests/$name.gd" \
		>"$LOGDIR/$name.log" 2>&1; echo $? > "$LOGDIR/$name.rc" )
}

reap_finished() {
	local key
	for key in "${!PIDS[@]}"; do
		if ! kill -0 "${PIDS[$key]}" 2>/dev/null; then
			wait "${PIDS[$key]}" 2>/dev/null
			unset 'PIDS[$key]'
			RUNNING=$((RUNNING - 1))
		fi
	done
}

for name in "${SUITES[@]}"; do
	if [ "$JOBS" -gt 0 ]; then
		while [ "$RUNNING" -ge "$JOBS" ]; do
			reap_finished
			[ "$RUNNING" -ge "$JOBS" ] && sleep 0.1
		done
	fi
	run_suite "$name" &
	PIDS[$name]=$!
	RUNNING=$((RUNNING + 1))
done

while [ "${#PIDS[@]}" -gt 0 ]; do
	reap_finished
	[ "${#PIDS[@]}" -gt 0 ] && sleep 0.1
done

TOTAL_CHECKS=0
for name in "${SUITES[@]}"; do
	log="$LOGDIR/$name.log"
	rc="$(cat "$LOGDIR/$name.rc" 2>/dev/null || echo 1)"
	summary="$(grep -E 'ALL [0-9]+ CHECKS PASSED|CHECKS FAILED' "$log" | tail -1)"
	checks="$(echo "$summary" | grep -oE '^ALL [0-9]+' | grep -oE '[0-9]+' || echo 0)"
	TOTAL_CHECKS=$((TOTAL_CHECKS + checks))
	if [ "$rc" = "0" ] && echo "$summary" | grep -q "ALL .* PASSED"; then
		printf '  PASS  %-24s %s\n' "$name" "$summary"
	else
		FAILED+=("$name")
		printf '  FAIL  %-24s %s (exit %s)\n' "$name" "${summary:-no summary}" "$rc"
		grep -E 'FAIL|ERROR|SCRIPT|Parse Error|TIMEOUT' "$log" | head -12 | sed 's/^/          /'
	fi
done

ELAPSED_MS=$(( ($(date +%s%N) - START_NS) / 1000000 ))
echo ""
if [ "${#FAILED[@]}" -eq 0 ]; then
	echo "ALL ${#SUITES[@]} SUITES PASSED ($TOTAL_CHECKS checks, ${ELAPSED_MS} ms)"
	rm -rf "$LOGDIR"
	exit 0
fi
echo "${#FAILED[@]} of ${#SUITES[@]} SUITES FAILED: ${FAILED[*]} (logs: $LOGDIR)"
exit 1
