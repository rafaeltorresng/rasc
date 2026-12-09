#!/bin/zsh
# Full CohereMetal spike matrix. Runs engines one at a time (never concurrently) on the same corpora as CohereNano/Round 5.
# Needs: source $WORK/env.sh (scripts/setup.sh), Runner built (swift build -c release), macmon (brew install macmon).
# Corpora: FLEURS-60 from Round4/corpus (main checkout); the rest staged by Round5/scripts/stage_*.py into /tmp/rasc-round5-corpora.
set -uo pipefail
here=${0:A:h}
B=$here/../Runner/.build/release/ASRBench
RAW=$here/../results/raw
mkdir -p $RAW
FLEURS=${FLEURS_MANIFEST:-/Users/rafatorres/Desktop/rasc/Experiments/VoiceCapture/Round4/corpus/manifest.json}
C=/tmp/rasc-round5-corpora
VA=$C/voicearena/manifest.json
R3=$C/round3-held/manifest.json
LF=$C/longform_norm/manifest.json

typeset -A MODEL=(fluid "$FLUID_MODEL" cohere-metal "$CM_MODEL" nanoattention "$NA_MODEL")
short() { case $1 in fluid) echo fluid;; cohere-metal) echo cmetal;; nanoattention) echo nano;; esac }
ev() { local e=$1 tag=$2; shift 2; echo "== $(date +%T) $e $tag"; $B eval --engine $e --model "${MODEL[$e]}" --out $RAW/${tag}_$(short $e).jsonl "$@" || echo "FAILED $e $tag"; }

# Power samples for the whole session (sudoless IOReport via macmon); scripts/power.py integrates per run window.
macmon pipe -i 200 > $RAW/power_macmon.jsonl 2>/dev/null &
MACMON=$!
trap 'kill $MACMON 2>/dev/null' EXIT
sleep 15   # idle baseline window

ENGINES=(fluid cohere-metal nanoattention)

# 1. Accuracy + warm batch=1 latency (back-to-back clips), language auto (Rasc is zero-config).
for e in $ENGINES; do
  ev $e fleurs60_auto --manifest $FLEURS --lang auto --idle-probe 10
  ev $e voicearena_auto --manifest $VA --lang auto
  ev $e round3_auto --manifest $R3 --lang auto
  ev $e longform_native --manifest $LF --lang auto
done
# Cohere-only variants: fixed language prompt, Rasc-like 20 s pause chunks for long-form.
for e in cohere-metal nanoattention; do
  ev $e fleurs60_fixed --manifest $FLEURS --lang fixed
  ev $e round3_fixed --manifest $R3 --lang fixed
  ev $e longform_pause20 --manifest $LF --lang auto --chunk pause20
done

# 2. Dictation-shaped latency: 5 s idle before each clip (accelerator clocks down), first 30 FLEURS clips.
for e in $ENGINES; do ev $e gap5_fleurs30 --manifest $FLEURS --lang auto --limit 30 --gap 5; done
# ... and with cohere-metal's recommended keepWarm() every 200 ms during the "recording" gap.
for e in cohere-metal nanoattention; do ev $e gap5kw_fleurs30 --manifest $FLEURS --lang auto --limit 30 --gap 5 --keep-warm-ms 200; done

# 3. GPU contention: a steady Metal compute load in another process (stands in for a game, video export, browser 3D).
$B stress --seconds 20 --out $RAW/stress_alone.log
for e in $ENGINES; do
  $B stress --seconds 40 --out $RAW/stress_during_$(short $e).log &
  S=$!
  sleep 3
  ev $e contention_fleurs60 --manifest $FLEURS --lang auto
  wait $S
done
echo "== $(date +%T) done"
