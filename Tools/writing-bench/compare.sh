#!/bin/bash
# Run serially so the models don't compete for memory or GPU time.
set -euo pipefail
cd "$(dirname "$0")/../.."

bench() {
    build/.venv/bin/python -B Tools/writing-bench/bench.py --extended "$@"
}

bench --variant lt > build/lt.jsonl
for mode in plain lt pt; do
    set --
    if [[ "$mode" != plain ]]; then set -- --assist "$mode"; fi
    echo "Qwen: $mode"
    bench build/qwen --variant structured "$@" > "build/structured-$mode.jsonl"
    echo "Apple: $mode"
    bench build/apple-bench --variant apple "$@" > "build/apple-$mode.jsonl"
done
build/.venv/bin/python Tools/writing-bench/report.py
