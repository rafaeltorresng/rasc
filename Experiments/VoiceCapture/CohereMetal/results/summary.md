## Accuracy (WER %, lower is better; language `auto`)

| Engine | FLEURS-60 | FLEURS en / pt | VoiceArena spoken | VoiceArena intended normCER | Num/Email/URL kept | Round 3 held | AMI en-meeting | Tarsila pt | CS PT-EN | Long-form 300 s (native) | Empty (R3) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Fluid Speech Pro (Rasc) | 5.12 | 5.96 / 4.26 | 8.12 | 6.61 | 57.07 | 14.24 | 12.60 | 22.34 | 8.46 | 4.72 (5.51, 6.01, 4.09) | 5 |
| cohere-metal (GPU) | 4.25 | 5.65 / 2.84 | 7.74 | 6.22 | 59.02 | 12.99 | 15.75 | 19.00 | 6.55 | 8.50 (5.06, 6.19, 20.82) | 2 |
| nanoattention (GPU) | 4.57 | 5.96 / 3.16 | 7.65 | 6.27 | 58.54 | 12.90 | 15.95 | 18.74 | 6.45 | 8.56 (5.15, 6.36, 20.82) | 2 |

Variants (Cohere engines only):

| Engine | FLEURS-60 fixed lang | Round 3 fixed lang | Long-form pause20 overall | Long-form pause20 300 s groups |
|---|---:|---:|---:|---:|
| cohere-metal (GPU) | 4.49 | 12.67 | 5.11 | norm_300s_16k 4.88, norm_300s_48k_mono 5.84, norm_mixed_300s 8.90 |
| nanoattention (GPU) | 4.57 | 12.81 | 5.11 | norm_300s_16k 4.79, norm_300s_48k_mono 5.50, norm_mixed_300s 8.90 |

## batch=1 finish latency (ms; warm, back-to-back; first clip excluded)

| Engine | FLEURS-60 p50 / p95 | VoiceArena p50 / p95 / max | Round 3 p50 / p95 | Long-form native p50 / max | Long-form pause20 p50 / max | 5 s idle gap p50 / p95 | gap + keepWarm p50 / p95 | under GPU load p50 / p95 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Fluid Speech Pro (Rasc) | 56.6 / 104.2 | 59.9 / 343.0 / 455 | 42.1 / 67.6 | 1249 / 2337 | — / — | 98.1 / 140.6 | — / — | 59.4 / 114.8 |
| cohere-metal (GPU) | 49.5 / 76.8 | 53.8 / 306.7 / 383 | 23.7 / 67.3 | 738 / 1294 | 790 / 1315 | 93.1 / 130.4 | 52.4 / 73.6 | 620.4 / 917.4 |
| nanoattention (GPU) | 56.7 / 90.0 | 64.3 / 377.1 / 468 | 27.8 / 83.6 | 885 / 1511 | 880 / 1494 | 90.8 / 118.0 | 58.9 / 81.3 | 673.9 / 1177.3 |

## Load, idle and memory (FLEURS-60 run)

| Engine | Model on disk | Cold load (new process) | First clip | Post-idle reload (10 s) | First clip after reload | Footprint after load / peak | Metal allocated | System used Δ after load / peak | Footprint after release |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Fluid Speech Pro (Rasc) | 652.3 MB | 354 ms | 125 ms | 227 ms | 65 ms | 64 / 102 MiB | — MiB | 249 / 249 MiB | 74 MiB |
| cohere-metal (GPU) | 913.9 MB | 647 ms | 65 ms | 308 ms | 54 ms | 172 / 293 MiB | 1042 MiB | 0 / 691 MiB | 54 MiB |
| nanoattention (GPU) | 472.6 MB | 43 ms | 320 ms | 26 ms | 171 ms | 56 / 258 MiB | — MiB | 12 / 856 MiB | 56 MiB |

Peak footprint across all runs (MiB): Fluid Speech Pro (Rasc) 232, cohere-metal (GPU) 427, nanoattention (GPU) 441

## Power (macmon, net of idle baseline; J per minute of audio)

Idle baseline: cpu_power 1.02 W, gpu_power 0.04 W, ane_power 0.00 W, all_power 1.44 W

| Engine / run | wall s | avg chip W | CPU J/min | GPU J/min | ANE J/min | chip J/min | GPU active |
|---|---:|---:|---:|---:|---:|---:|---:|
| Fluid Speech Pro (Rasc) / fleurs60_auto | 3.8 | 12.28 | 1.97 | 0.00 | 1.17 | 3.86 | 5% |
| cohere-metal (GPU) / fleurs60_auto | 3.0 | 17.03 | 0.10 | 3.31 | 0.00 | 4.38 | 97% |
| nanoattention (GPU) / fleurs60_auto | 3.9 | 17.81 | 0.71 | 4.11 | 0.00 | 5.93 | 87% |
| Fluid Speech Pro (Rasc) / voicearena_auto | 14.4 | 11.19 | 1.47 | 0.00 | 1.07 | 3.20 | 6% |
| cohere-metal (GPU) / voicearena_auto | 12.1 | 22.63 | 1.39 | 3.44 | 0.00 | 5.83 | 100% |
| nanoattention (GPU) / voicearena_auto | 14.7 | 19.86 | 0.47 | 4.44 | 0.00 | 6.17 | 99% |
| Fluid Speech Pro (Rasc) / longform_native | 14.4 | 11.24 | 1.88 | 0.00 | 1.63 | 4.41 | 5% |
| cohere-metal (GPU) / longform_native | 8.0 | 18.49 | 0.26 | 3.21 | 0.00 | 4.26 | 98% |
| nanoattention (GPU) / longform_native | 9.5 | 21.30 | 0.62 | 4.22 | 0.00 | 5.87 | 98% |
| Fluid Speech Pro (Rasc) / gap5_fleurs30 | 161.0 | 4.47 | 88.18 | 0.00 | 1.05 | 94.34 | 3% |
| cohere-metal (GPU) / gap5_fleurs30 | 160.0 | 1.35 | 0.00 | 1.89 | 0.00 | 0.00 | 3% |
| nanoattention (GPU) / gap5_fleurs30 | 159.4 | 1.08 | 0.00 | 2.47 | 0.00 | 0.00 | 3% |
| cohere-metal (GPU) / gap5kw_fleurs30 | 156.2 | 1.48 | 0.00 | 7.37 | 0.00 | 1.04 | 11% |
| nanoattention (GPU) / gap5kw_fleurs30 | 153.5 | 1.48 | 0.00 | 9.39 | 0.00 | 1.04 | 12% |

## GPU contention (other process running a steady Metal compute load)

Stress alone: 106.0 passes/s

| Engine | FLEURS-60 p50 / p95 idle machine | p50 / p95 under GPU load | slowdown p50 | stress passes/s while engine ran | stress slowdown |
|---|---:|---:|---:|---:|---:|
| Fluid Speech Pro (Rasc) | 56.6 / 104.2 | 59.4 / 114.8 | 1.05× | 106.0 | 0% |
| cohere-metal (GPU) | 49.5 / 76.8 | 620.4 / 917.4 | 12.53× | 102.3 | 3% |
| nanoattention (GPU) | 56.7 / 90.0 | 673.9 / 1177.3 | 11.88× | 102.2 | 4% |
