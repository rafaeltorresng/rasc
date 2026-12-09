#!/bin/zsh
# Reproduce Round 6. Everything lives under $SCRATCH; nothing touches Rasc user data except a
# read-only clone (cp -c) of the installed speech-model pack.
#
#   SCRATCH=/path/to/scratch ./run_all.sh            # A (baseline, post-correction, pronunciation) + B
#   SCRATCH=... CTC_DIR=/path/parakeet-ctc-110m-coreml ./run_all.sh ctc   # A: FluidAudio CTC boosting
#
# The CTC run needs FluidInference/parakeet-ctc-110m-coreml (~106 MB, English-only) placed in CTC_DIR.
# It was NOT downloaded for this report (see REPORT.md, "Held step"). Note: FluidAudio loads the CTC
# tokenizer from CtcModels.defaultCacheDirectory (~/Library/Application Support/FluidAudio/Models/
# parakeet-ctc-110m-coreml), so CTC_DIR must be that directory for configureVocabularyBoosting to work.
set -euo pipefail
HERE=${0:A:h}
ROUND6=${HERE:h}
: ${SCRATCH:?set SCRATCH}
MODELS=$SCRATCH/models/tdt
REV=3b9d38a93d606f84011e5a0a669b7ea146375a22
if [[ ! -d $MODELS ]]; then
  mkdir -p $SCRATCH/models
  cp -cR "$HOME/Library/Application Support/Rasc/Direct/VoiceModels/$REV" $MODELS
fi
[[ -f $SCRATCH/fx/manifest.json ]] || python3 $HERE/make_fixtures.py $SCRATCH/fx
[[ -f $SCRATCH/fx/longform.json ]] || python3 $HERE/make_fixtures.py $SCRATCH/fx --longform-only
python3 $HERE/build_bench.py $SCRATCH/bench
B=$SCRATCH/bench/.build/release/Round6Bench
mkdir -p $SCRATCH/runs
G=$ROUND6/corpus/glossary.json

if [[ ${1:-} == ctc ]]; then
  : ${CTC_DIR:?set CTC_DIR}
  $B batch --manifest $SCRATCH/fx/manifest.json --models $MODELS --glossary $G --ctc-dir $CTC_DIR --ctc-glossary core --out $SCRATCH/runs/ctc_core.jsonl
  $B batch --manifest $SCRATCH/fx/manifest.json --models $MODELS --glossary $G --ctc-dir $CTC_DIR --ctc-glossary full --out $SCRATCH/runs/ctc_full.jsonl
  python3 $HERE/score_round6.py vocab $G $SCRATCH/runs/batch.jsonl --manifest $SCRATCH/fx/manifest.json \
    --ctc $SCRATCH/runs/ctc_core.jsonl --ctc $SCRATCH/runs/ctc_full.jsonl --table
  exit 0
fi

# A: baseline (today's app path) + deterministic post-correction, then FluidAudio pronunciation enrollment.
$B batch --manifest $SCRATCH/fx/manifest.json --models $MODELS --glossary $G --out $SCRATCH/runs/batch.jsonl
$B pronunciation --manifest $SCRATCH/fx/manifest.json --models $MODELS --enroll $SCRATCH/fx/enroll.json --out $SCRATCH/runs/pron.jsonl
python3 $HERE/score_round6.py vocab $G $SCRATCH/runs/batch.jsonl --manifest $SCRATCH/fx/manifest.json \
  --pron $SCRATCH/runs/pron.jsonl --table > $SCRATCH/runs/vocab_score.txt

# B: accelerated (text/compute) over everything, then a real-time subset (lag, CPU, memory).
$B stream --manifest $SCRATCH/fx/manifest.json --models $MODELS --out $SCRATCH/runs/stream_fast.jsonl --preview-ms 500
$B stream --manifest $SCRATCH/fx/longform.json --models $MODELS --out $SCRATCH/runs/stream_fast_long.jsonl --preview-ms 500
RT_IDS=$(python3 -c "import json;m=json.load(open('$SCRATCH/fx/manifest.json'));va=[c['id'] for c in m if c['set']=='voicearena'][::6];sy=[c['id'] for c in m if c['set']=='synthetic'][::17];print(','.join(va+sy))")
$B stream --realtime --manifest $SCRATCH/fx/manifest.json --ids $RT_IDS --models $MODELS --out $SCRATCH/runs/stream_rt.jsonl --preview-ms 500
$B stream --realtime --manifest $SCRATCH/fx/longform.json --ids long_en_us_60s_16k,long_pt_br_60s_16k,long_mixed_180s_16k --models $MODELS --out $SCRATCH/runs/stream_rt_long.jsonl --preview-ms 500
$B stream --realtime --no-batch --manifest $SCRATCH/fx/manifest.json --ids $RT_IDS --models $MODELS --out $SCRATCH/runs/stream_rt_1000.jsonl --preview-ms 1000
# Rasc-window incremental engine (prototype for the app): every clip over 15 s, long-form, real-time long-form.
LONG_IDS=$(python3 -c "import json;print(','.join(c['id'] for c in json.load(open('$SCRATCH/fx/manifest.json')) if c['seconds']>15))")
$B stream --engine rasc --manifest $SCRATCH/fx/manifest.json --ids $LONG_IDS --models $MODELS --out $SCRATCH/runs/rasc_fast.jsonl --preview-ms 500
$B stream --engine rasc --manifest $SCRATCH/fx/longform.json --models $MODELS --out $SCRATCH/runs/rasc_fast_long.jsonl --preview-ms 500
$B stream --engine rasc --realtime --manifest $SCRATCH/fx/longform.json --ids long_en_us_60s_16k,long_pt_br_60s_16k,long_mixed_180s_16k --models $MODELS --out $SCRATCH/runs/rasc_rt_long.jsonl --preview-ms 500
python3 $HERE/score_round6.py stream $SCRATCH/runs/stream_*.jsonl $SCRATCH/runs/rasc_*.jsonl > $SCRATCH/runs/stream_score.json
python3 $HERE/score_round6.py stream-wer $SCRATCH/fx/manifest.json $SCRATCH/runs/stream_fast.jsonl > $SCRATCH/runs/stream_wer.json
python3 $HERE/score_round6.py stream-wer $SCRATCH/fx/longform.json $SCRATCH/runs/stream_fast_long.jsonl >> $SCRATCH/runs/stream_wer.json
