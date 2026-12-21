#!/usr/bin/env python3
"""Export a Parakeet-family NeMo encoder as one Core ML package with several fixed input lengths.

Every length is a function (`enc_<ms>ms`) over the same int8 weights, so the package costs the disk of one
encoder. Input mel [1, 128, 1 + 100*s], mel_length [1]; output encoder [1, D, T], encoder_length [1]: the
contract of the shipped Encoder.mlmodelc. Run inside the NeMo venv (nemo_toolkit[asr]==2.7.2, coremltools 9).

  export_encoder_ladder.py --nemo M.nemo [--fluid DIR_WITH_fluid_speech.py] --out DIR --ms 5040,10160,15000 [--decoder]

--decoder also exports Decoder/JointDecision/vocab for models whose sizes differ from the shipped pack.
"""
import argparse
import json
import shutil
import sys
import time
from pathlib import Path

import coremltools as ct
import coremltools.optimize.coreml as cto
import numpy as np
import torch

ap = argparse.ArgumentParser()
ap.add_argument("--nemo", type=Path, required=True)
ap.add_argument("--fluid", type=Path)
ap.add_argument("--out", type=Path, required=True)
ap.add_argument("--ms", default="5040,10160,15000")
ap.add_argument("--decoder", action="store_true")
ap.add_argument("--fp16", action="store_true", help="skip int8 weight quantization")
args = ap.parse_args()
args.out.mkdir(parents=True, exist_ok=True)
lengths = [int(v) for v in args.ms.split(",")]

if args.fluid:
    sys.path.append(str(args.fluid))
    import fluid_speech
    model = fluid_speech.load(str(args.nemo), map_location="cpu")
else:
    from nemo.collections.asr.models import ASRModel
    model = ASRModel.restore_from(str(args.nemo), map_location="cpu")
model = model.eval().float()
for p in model.parameters():
    p.requires_grad_(False)
print("encoder", sum(p.numel() for p in model.encoder.parameters()) / 1e6, "M params; blank", model.decoder.blank_idx)


class Encoder(torch.nn.Module):
    def __init__(self, module):
        super().__init__()
        self.module = module

    def forward(self, mel, mel_length):
        out, length = self.module(audio_signal=mel, length=mel_length.to(torch.long))
        return out, length.to(torch.int32)


def convert(module, example, inputs, outputs):
    traced = torch.jit.trace(module, example, strict=False).eval()
    return ct.convert(traced, convert_to="mlprogram", minimum_deployment_target=ct.target.macOS15, inputs=inputs,
                      outputs=outputs, compute_precision=ct.precision.FLOAT16, compute_units=ct.ComputeUnit.CPU_ONLY,
                      skip_model_load=True)


int8 = cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(
    mode="linear_symmetric", dtype="int8", granularity="per_channel", weight_threshold=2048))
packages = []
for ms in lengths:
    frames = 1 + ms // 10
    started = time.time()
    if hasattr(model.encoder, "set_max_audio_length"):
        model.encoder.set_max_audio_length(frames)
    mel = torch.randn(1, 128, frames)
    ml = convert(Encoder(model.encoder), (mel, torch.tensor([frames - 37], dtype=torch.int32)),
                 [ct.TensorType(name="mel", shape=(1, 128, frames), dtype=np.float32),
                  ct.TensorType(name="mel_length", shape=(1,), dtype=np.int32)],
                 [ct.TensorType(name="encoder", dtype=np.float32), ct.TensorType(name="encoder_length", dtype=np.int32)])
    if not args.fp16:
        ml = cto.linear_quantize_weights(ml, int8)
    path = args.out / f"enc_{ms}.mlpackage"
    shutil.rmtree(path, ignore_errors=True)
    ml.save(str(path))
    packages.append((ms, path))
    print(ms, "ms ->", path.name, f"{time.time() - started:.0f}s", flush=True)

desc = ct.utils.MultiFunctionDescriptor()
for ms, path in packages:
    desc.add_function(str(path), src_function_name="main", target_function_name=f"enc_{ms}ms")
desc.default_function_name = f"enc_{lengths[-1]}ms"
encoder = args.out / "Encoder.mlpackage"
shutil.rmtree(encoder, ignore_errors=True)
ct.utils.save_multifunction(desc, str(encoder))
for _, path in packages:
    shutil.rmtree(path)

if args.decoder:
    hidden, layers = int(model.decoder.pred_hidden), int(model.decoder.pred_rnn_layers)
    enc_dim, blank, extra = int(model.encoder.d_model), int(model.decoder.blank_idx), 5

    class Decoder(torch.nn.Module):
        def forward(self, targets, target_length, h_in, c_in):
            y = model.decoder.prediction["embed"](targets)
            out, (h, c) = model.decoder.prediction["dec_rnn"].lstm(y.transpose(0, 1), (h_in, c_in))
            return out.permute(1, 2, 0), h, c

    class Joint(torch.nn.Module):
        def forward(self, encoder_step, decoder_step):
            x = model.joint.enc(encoder_step.transpose(1, 2)).unsqueeze(2) + model.joint.pred(decoder_step.transpose(1, 2)).unsqueeze(1)
            logits = model.joint.joint_net(x)
            tokens, durations = logits[..., :blank + 1], logits[..., -extra:]
            return (tokens.argmax(-1).to(torch.int32), tokens.softmax(-1).amax(-1), durations.argmax(-1).to(torch.int32))

    class Register(torch.nn.Module):  # keeps the submodules visible to the tracer
        def __init__(self, inner, *mods):
            super().__init__()
            self.inner, self.mods = inner, torch.nn.ModuleList(mods)

        def forward(self, *xs):
            return self.inner(*xs)

    state = torch.zeros(layers, 1, hidden)
    f32, i32 = np.float32, np.int32
    tt = lambda n, s, d: ct.TensorType(name=n, shape=s, dtype=d)
    dec = convert(Register(Decoder(), model.decoder), (torch.tensor([[blank]], dtype=torch.int32), torch.tensor([1], dtype=torch.int32), state, state),
                  [tt("targets", (1, 1), i32), tt("target_length", (1,), i32), tt("h_in", (layers, 1, hidden), f32), tt("c_in", (layers, 1, hidden), f32)],
                  [ct.TensorType(name=n, dtype=f32) for n in ("decoder", "h_out", "c_out")])
    dec.save(str(args.out / "Decoder.mlpackage"))
    joint = convert(Register(Joint(), model.joint), (torch.zeros(1, enc_dim, 1), torch.zeros(1, hidden, 1)),
                    [tt("encoder_step", (1, enc_dim, 1), f32), tt("decoder_step", (1, hidden, 1), f32)],
                    [ct.TensorType(name="token_id", dtype=i32), ct.TensorType(name="token_prob", dtype=f32), ct.TensorType(name="duration", dtype=i32)])
    joint.save(str(args.out / "JointDecision.mlpackage"))
    (args.out / "parakeet_vocab.json").write_text(json.dumps(
        {str(i): t for i, t in enumerate(model.tokenizer.ids_to_tokens(list(range(blank))))}, ensure_ascii=False))
    print("layers", layers, "hidden", hidden, "enc", enc_dim, "blank", blank)
print("done")
