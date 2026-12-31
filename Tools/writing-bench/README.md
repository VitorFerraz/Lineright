# Local writing benchmark

Standalone model evaluation, not an app dependency. On Apple silicon with
Python 3.12, run from the repository root. The first setup downloads packages
and ~2.28 GB of model data into ignored `build/`. Skip setup on repeat runs.

```bash
python3.12 -m venv build/.venv
build/.venv/bin/pip install -r Tools/writing-bench/requirements.txt
mkdir -p build/qwen
base=https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit/resolve/50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b
for f in model.safetensors tokenizer.json tokenizer_config.json config.json model.safetensors.index.json generation_config.json special_tokens_map.json chat_template.jinja vocab.json merges.txt added_tokens.json; do
  curl -fsSL --retry 3 -o "build/qwen/$f" "$base/$f" || exit 1
done
echo '2a73c6c248601ab904e035548abd8e6abb65ea27dcb5f342fb0a8910eb44173f  build/qwen/model.safetensors' | shasum -a 256 -c -
```

```bash
build/.venv/bin/python Tools/writing-bench/bench.py build/qwen > build/results.jsonl
tail -1 build/results.jsonl
jq -r 'select(.id and .status != "exact") | [.id,.status,.output] | @tsv' build/results.jsonl
```

Only synthetic inputs are evaluated. Each gets a new chat with greedy decoding,
no shared conversation, a supplied locale and a 160-token limit. The first case
is cold (add model load to its time; excludes Python imports). Warm times include
chat formatting and generation, not the app debounce. `peak_gb` measures MLX
allocation, not total process memory. `tps` is generation tokens per second.

For each language there are 20 corrections (including six with annotated
literals and two paragraphs), six unchanged controls and four style requests.
Compare non-exact outputs to the corresponding 1-based data row in `cases.tsv`.
Check factual fidelity, register, completeness and whether the requested edit
was made. An exact reference is not the only valid correction. Reject incomplete
responses and protected literal count changes even when otherwise fluent.
These annotations test specific examples, not automatic entity detection.
The prompt gets neither references nor protected values as separate hints.

The default `--variant structured` uses an example and requires a JSON edit.
Use `--variant baseline` for plain text or `--variant quoted` for a quoted
source followed by instructions. For the on-device Apple comparison (macOS 27
SDK, Apple Intelligence available), use the baseline instructions:

```bash
swiftc -O Tools/writing-bench/apple.swift -o build/apple-bench
build/.venv/bin/python Tools/writing-bench/bench.py build/apple-bench --variant apple > build/apple.jsonl
```

Apple times include a fresh session per request. The framework manages model
loading; no separate load time, memory or token rate is reported. The first
row is excluded from warm timings for both engines.

## Paired hybrid comparison

With both engines set up and the app's LanguageTool server running on
`127.0.0.1:8081`, run `bash Tools/writing-bench/compare.sh`. This writes seven
JSONL files in `build/`. It takes several minutes. The original 60 cases retain
their IDs; `--extended` appends 24 new cases (61-84), 12 per locale. No model
sees the reference, protected annotations or the other engine's output.

- `lt`: simulate picking the first non-overlapping LanguageTool replacements
  left to right. Skip rewrites; this is not the app's actual click-to-fix behavior.
- `plain`: the Phase 1 structured Qwen or plain Apple prompt.
- `--assist lt`: append up to five replacement candidates per finding to the
  system prompt as optional suggestions. Never pre-apply them.
- `--assist pt`: also add general pt-BR grammar reminders derived from Phase 1.
  English inputs are unchanged, so use English only as a repeatability check.

`status` scores the raw candidate; `protected-change` is a rejection. Assisted
runs record `pre_s`, `post_s`, `total_s` and `new_rules` (rule IDs whose count
increased after editing). Warm summaries use total sequential time, including
both local checks. New rules are diagnostic flags only: a repeated rule can
move to a different word and a new rule can be a false positive. Inspect
non-exact edits and styles before drawing conclusions.

## Model comparison

Run from the root after environment setup. `gemma4` means **Gemma 3, 4B
parameters**, not Gemma 4. The extra snapshots use ~7.3 GB combined. Skip the
download if already present. Review the respective model terms before distribution.

```bash
build/.venv/bin/hf download mlx-community/gemma-3-text-4b-it-4bit \
  --revision 4f665a4c50ecfe4ecdc34056ab52fe3e3c4abf9e --local-dir build/gemma4
build/.venv/bin/hf download mlx-community/Qwen3-8B-4bit \
  --revision 545dc4251c05440727734bcd94334791f6ab0192 --local-dir build/qwen8
echo '4992b5af91dcece8eb3911dd02c4196a7bb88c5379918f19a0b1e1be93f64ac6  build/gemma4/model.safetensors' | shasum -a 256 -c -
echo 'f2d29621aab300336ad645567ff38c42aac755513006ef4e8a579cf7ef5256d8  build/qwen8/model.safetensors' | shasum -a 256 -c -
```

```bash
for model in gemma4 qwen8; do
  build/.venv/bin/python -B Tools/writing-bench/bench.py "build/$model" --extended > "build/$model.jsonl"
  build/.venv/bin/python -B Tools/writing-bench/bench.py "build/$model" --meaning > "build/$model-meaning.jsonl"
  jq -r 'select(.id) | [.id,.status,.output] | @tsv' "build/$model-meaning.jsonl"
done
build/.venv/bin/python Tools/writing-bench/report.py gemma4 qwen8
```

Default structured prompt, greedy decoding, thinking disabled where supported.
`--variant literal` adds explicit formatting and register constraints. Invalid
JSON is a failure, never silently repaired. `--meaning` is a separate 20-case
suite with its own IDs. Read each output against `meaning.tsv`; check speaker,
recipient, time, conditions and commitments, not just grammar. The ten style
cases have no single correct string and are excluded from exact-match scores.
For the Gemma hybrid repeat both Gemma commands with `--assist lt` and
distinct output names (`gemma4-lt-extended.jsonl`, `gemma4-lt-meaning.jsonl`).
Pass `gemma4-lt-extended` to `report.py` to summarize the 84-case run.
