#!/bin/zsh
# Reproduce Round 7 (developer vocabulary). Everything lives under $SCRATCH; nothing touches Rasc user data
# except a read-only APFS clone (cp -c) of the installed speech-model pack.
#
#   SCRATCH=/path ./run_all.sh                         # synthetic voices
#   SCRATCH=/path RECORDINGS=/dir/of/<id>.wav ./run_all.sh human   # your recordings only (16 kHz mono, named pt01.wav ...)
#
# Needs pinned FluidAudio 386f719 + dependencies as SwiftPM bare repositories (REPOSITORIES) and a checkout
# directory with FluidAudio (CHECKOUTS), see build_bench.py. Defaults match the Round 7 machine.
set -euo pipefail
HERE=${0:A:h}
ROUND7=${HERE:h}
ROUND6=${ROUND7:h}/Round6
: ${SCRATCH:?set SCRATCH}
: ${REPOSITORIES:=/private/tmp/claude-501/s/960612203036/scratchpad/fx-release-pkgs/repositories}
MODELS=$SCRATCH/models/tdt
REV=3b9d38a93d606f84011e5a0a669b7ea146375a22
if [[ ! -d $MODELS ]]; then
  mkdir -p $SCRATCH/models
  cp -cR "$HOME/Library/Application Support/Rasc/Direct/VoiceModels/$REV" $MODELS
fi
python3 $ROUND6/scripts/build_bench.py $SCRATCH/bench --repositories $REPOSITORIES
B=$SCRATCH/bench/.build/release/Round6Bench
mkdir -p $SCRATCH/runs $SCRATCH/fx
if [[ ${1:-} == human ]]; then
  : ${RECORDINGS:?set RECORDINGS}
  python3 $HERE/make_synthetic.py $SCRATCH/fx --recordings $RECORDINGS --recordings-only
  $B vocab --manifest $SCRATCH/fx/manifest_human.json --models $MODELS --out $SCRATCH/runs/vocab_human.jsonl
  python3 $HERE/score_round7.py $SCRATCH/fx/manifest_human.json $SCRATCH/runs/vocab_human.jsonl \
    --out-json $ROUND7/results/human.json > $ROUND7/results/human.md
else
  python3 $HERE/make_synthetic.py $SCRATCH/fx
  $B vocab --manifest $SCRATCH/fx/manifest.json --models $MODELS --out $SCRATCH/runs/vocab_synthetic.jsonl
  python3 $HERE/score_round7.py $SCRATCH/fx/manifest.json $SCRATCH/runs/vocab_synthetic.jsonl \
    --out-json $ROUND7/results/synthetic.json > $ROUND7/results/synthetic.md
  # Candidate aliases on the same transcripts (no ASR): corpus/alias_candidates.json
  $B vocab --manifest $SCRATCH/fx/manifest.json --reuse $SCRATCH/runs/vocab_synthetic.jsonl \
    --aliases $ROUND7/corpus/alias_candidates.json --out $SCRATCH/runs/vocab_synthetic_aliases.jsonl
  python3 $HERE/score_round7.py $SCRATCH/fx/manifest.json $SCRATCH/runs/vocab_synthetic_aliases.jsonl \
    --out-json $ROUND7/results/synthetic_aliases.json > $ROUND7/results/synthetic_aliases.md
fi
