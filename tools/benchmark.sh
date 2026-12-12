#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
out=${1:?Pass a fresh task directory}
mkdir -p "$out"
run() {
    local name=$1 code=0
    shift
    "$@" >"$out/$name.log" 2>&1 || code=$?
    echo "$code" >"$out/$name.status"
    if ((code)); then tail "$out/$name.log" >&2; exit "$code"; fi
}
run export python -u tools/export_sttn.py "$out/scene"
run compile swiftc -O tools/Benchmark.swift -o "$out/benchmark"
for round in 1 2 3; do
    for mode in gpu all cpu ane; do
        run "scene-$mode-$round" /usr/bin/time -l "$out/benchmark" "$out/scene" "$mode" 30
        echo "$mode $(grep '^median' "$out/scene-$mode-$round.log")"
    done
done
