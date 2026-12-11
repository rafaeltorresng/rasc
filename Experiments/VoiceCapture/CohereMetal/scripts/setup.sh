#!/bin/zsh
# One-time setup for the CohereMetal spike. Everything lands under $WORK (default: a temp dir), never in the repo.
#   WORK=/path ./setup.sh   then   source $WORK/env.sh
set -euo pipefail
here=${0:A:h}
repo=${here:h:h:h:h}
WORK=${WORK:-$(mktemp -d)/coheremetal}
mkdir -p $WORK/ext $WORK/models
COHERE_METAL_REV=2583302d5ac71a82e155e83d087b38bba9fc0ad2   # BradleyFarquharson/cohere-metal, MIT
NANO_REV=6e5db4a76c35a301936b9e19d94f6aa572b13eef           # justrach/nanoattention v0.3.77, MIT
HF_REV=5c711e69110b7a9759876fe2e1ad4d831ab7bdc8              # CohereLabs/cohere-transcribe-2.0-nano, Apache-2.0

clone() { [[ -d $WORK/ext/$2 ]] || git clone -q https://github.com/$1/$2 $WORK/ext/$2; git -C $WORK/ext/$2 checkout -q $3; }
clone BradleyFarquharson cohere-metal $COHERE_METAL_REV
clone justrach nanoattention $NANO_REV

command -v zig >/dev/null || brew install zig            # needs Zig 0.17
uv venv -p 3.12 $WORK/venv
VIRTUAL_ENV=$WORK/venv uv pip install -r $WORK/ext/cohere-metal/tools/requirements.txt
HF=$($WORK/venv/bin/python -I -c "from huggingface_hub import snapshot_download as s; print(s('CohereLabs/cohere-transcribe-2.0-nano', revision='$HF_REV', allow_patterns=['*.json','*.safetensors','*.jinja','alignment_tokenizer/*','tests/*']))")

# cohere-metal: fp16 encoder + 4-bit-at-load decoder bundle (871 MiB)
$WORK/venv/bin/python -I $WORK/ext/cohere-metal/tools/export.py --model-dir $HF --out $WORK/models/cm-nano
# nanoattention: affine Q8 g=64 checkpoint (451 MiB), converted locally rather than downloaded pre-converted
(cd $WORK/ext/nanoattention && zig build cohere -Doptimize=ReleaseFast && zig build -Doptimize=ReleaseFast install || true)
test -f $WORK/ext/nanoattention/zig-out/lib/libcohere.a
$WORK/ext/nanoattention/zig-out/bin/cohere convert $HF $WORK/models/na-q8-g64 --group-size=64

cat > $WORK/env.sh <<ENV
export RASC_FLUIDAUDIO_DIR=$repo/.derivedData/Rasc/SourcePackages/checkouts/FluidAudio
export COHERE_METAL_DIR_SRC=$WORK/ext/cohere-metal
export NANOATTENTION_DIR=$WORK/ext/nanoattention
export CM_MODEL=$WORK/models/cm-nano
export NA_MODEL=$WORK/models/na-q8-g64
export FLUID_MODEL="\$HOME/Library/Application Support/Rasc/Direct/VoiceModels/3b9d38a93d606f84011e5a0a669b7ea146375a22"
ENV
$here/sync-rasc-sources.sh
echo "source $WORK/env.sh, then: cd $here/../Runner && swift build -c release"
