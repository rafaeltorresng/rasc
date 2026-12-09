| System | Set | WER | Term recall (exact) | Term recall (loose) | False insertions | Term-free clips with an insertion | Clips better / worse |
|---|---|---:|---:|---:|---:|---:|---:|
| baseline | synthetic | 20.26% | 40.5% | 45.6% | 0 | 0/0 | 0 / 0 |
| baseline | voicearena | 8.3% | 40.0% | 45.7% | 0 | 0/127 | 0 / 0 |
| baseline | controls | 11.83% | 80.0% | 80.0% | 0 | 0/17 | 0 / 0 |
| baseline | all | 10.01% | 41.2% | 46.2% | 0 | 0/144 | 0 / 0 |
| postcorrect(core) | synthetic | 13.84% | 69.2% | 69.2% | 5 | 0/0 | 44 / 0 |
| postcorrect(core) | voicearena | 8.09% | 82.9% | 88.6% | 2 | 2/127 | 11 / 2 |
| postcorrect(core) | controls | 11.83% | 80.0% | 80.0% | 0 | 0/17 | 0 / 0 |
| postcorrect(core) | all | 8.99% | 71.1% | 71.8% | 7 | 2/144 | 55 / 2 |
| postcorrect(core+distractors) | synthetic | 13.84% | 69.2% | 69.2% | 5 | 0/0 | 44 / 0 |
| postcorrect(core+distractors) | voicearena | 8.2% | 82.9% | 88.6% | 7 | 6/127 | 11 / 7 |
| postcorrect(core+distractors) | controls | 11.83% | 80.0% | 80.0% | 0 | 0/17 | 0 / 0 |
| postcorrect(core+distractors) | all | 9.09% | 71.1% | 71.8% | 12 | 6/144 | 55 / 7 |
| postcorrect(no dictionary guard) | synthetic | 13.84% | 69.2% | 69.2% | 5 | 0/0 | 44 / 0 |
| postcorrect(no dictionary guard) | voicearena | 8.2% | 85.7% | 88.6% | 7 | 6/127 | 11 / 7 |
| postcorrect(no dictionary guard) | controls | 11.83% | 80.0% | 80.0% | 0 | 0/17 | 0 / 0 |
| postcorrect(no dictionary guard) | all | 9.09% | 71.5% | 71.8% | 12 | 6/144 | 55 / 7 |
| postcorrect-v2(core) | synthetic | 14.3% | 67.1% | 67.1% | 0 | 0/0 | 41 / 0 |
| postcorrect-v2(core) | voicearena | 8.06% | 82.9% | 88.6% | 1 | 1/127 | 11 / 1 |
| postcorrect-v2(core) | controls | 11.83% | 80.0% | 80.0% | 0 | 0/17 | 0 / 0 |
| postcorrect-v2(core) | all | 9.03% | 69.3% | 70.0% | 1 | 1/144 | 52 / 1 |
| postcorrect-v2(core+distractors) | synthetic | 14.3% | 67.1% | 67.1% | 0 | 0/0 | 41 / 0 |
| postcorrect-v2(core+distractors) | voicearena | 8.06% | 82.9% | 88.6% | 1 | 1/127 | 11 / 1 |
| postcorrect-v2(core+distractors) | controls | 11.83% | 80.0% | 80.0% | 0 | 0/17 | 0 / 0 |
| postcorrect-v2(core+distractors) | all | 9.03% | 69.3% | 70.0% | 1 | 1/144 | 52 / 1 |
| pronunciation:pron | synthetic | 17.97% | 48.9% | 53.6% | 0 | 0/0 | 16 / 1 |
| pronunciation:pron | voicearena | 9.13% | 45.7% | 51.4% | 1 | 1/127 | 11 / 22 |
| pronunciation:pron | controls | 11.54% | 80.0% | 80.0% | 0 | 0/17 | 1 / 0 |
| pronunciation:pron | all | 10.38% | 49.1% | 53.8% | 1 | 1/144 | 28 / 23 |
| pron-unboosted:pron | synthetic | 20.26% | 40.5% | 45.6% | 0 | 0/0 | 0 / 0 |
| pron-unboosted:pron | voicearena | 9.11% | 37.1% | 45.7% | 0 | 0/127 | 9 / 20 |
| pron-unboosted:pron | controls | 11.54% | 80.0% | 80.0% | 0 | 0/17 | 1 / 0 |
| pron-unboosted:pron | all | 10.67% | 40.8% | 46.2% | 0 | 0/144 | 10 / 20 |

{
 "baseline": {
  "all": {
   "clips": 271,
   "wer_pct": 10.01,
   "term_recall_pct": 41.2,
   "term_recall_loose_pct": 46.2,
   "term_occurrences": 277,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/144",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.83,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 20.26,
   "term_recall_pct": 40.5,
   "term_recall_loose_pct": 45.6,
   "term_occurrences": 237,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 8.3,
   "term_recall_pct": 40.0,
   "term_recall_loose_pct": 45.7,
   "term_occurrences": 35,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/127",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "missed_terms": {
   "Supabase": 14,
   "Datadog": 9,
   "FastAPI": 9,
   "Ollama": 8,
   "Postgres": 8,
   "Rasc": 8,
   "Thiago": 8,
   "Okafor": 8,
   "Wojciech": 7,
   "SQLite": 7,
   "Vercel": 6,
   "Priya": 6,
   "Joaquim": 6,
   "Siobhan": 5,
   "Tauri": 5,
   "Nguyen": 5,
   "Aoife": 5,
   "FluidAudio": 5,
   "Kubernetes": 4,
   "Nginx": 4,
   "Pydantic": 4,
   "Grafana": 3,
   "Tailwind": 3,
   "Svelte": 2,
   "Tomas": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Lívia": 1,
   "Figma": 1,
   "Austin": 1,
   "Dockerfile": 1,
   "Django": 1,
   "Alembic": 1,
   "ILIKE": 1,
   "Mowry": 1,
   "Zelle": 1,
   "Marcus": 1
  },
  "inserted_terms": {}
 },
 "postcorrect(core)": {
  "all": {
   "clips": 271,
   "wer_pct": 8.99,
   "term_recall_pct": 71.1,
   "term_recall_loose_pct": 71.8,
   "term_occurrences": 277,
   "false_insertions": 7,
   "termless_clips_with_insertion": "2/144",
   "clips_better_vs_baseline": 55,
   "clips_worse_vs_baseline": 2
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.83,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 13.84,
   "term_recall_pct": 69.2,
   "term_recall_loose_pct": 69.2,
   "term_occurrences": 237,
   "false_insertions": 5,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 44,
   "clips_worse_vs_baseline": 0
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 8.09,
   "term_recall_pct": 82.9,
   "term_recall_loose_pct": 88.6,
   "term_occurrences": 35,
   "false_insertions": 2,
   "termless_clips_with_insertion": "2/127",
   "clips_better_vs_baseline": 11,
   "clips_worse_vs_baseline": 2
  },
  "missed_terms": {
   "Wojciech": 7,
   "Ollama": 6,
   "Vercel": 5,
   "Postgres": 5,
   "Tauri": 5,
   "Nguyen": 5,
   "SQLite": 5,
   "Joaquim": 5,
   "Siobhan": 4,
   "Kubernetes": 4,
   "Nginx": 4,
   "Aoife": 4,
   "Rasc": 3,
   "Priya": 3,
   "FastAPI": 2,
   "Pydantic": 2,
   "Svelte": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Datadog": 1,
   "Supabase": 1,
   "Figma": 1,
   "Tailwind": 1,
   "Mowry": 1,
   "Okafor": 1,
   "Marcus": 1
  },
  "inserted_terms": {
   "Nginx": 5,
   "ILIKE": 2
  }
 },
 "postcorrect(core+distractors)": {
  "all": {
   "clips": 271,
   "wer_pct": 9.09,
   "term_recall_pct": 71.1,
   "term_recall_loose_pct": 71.8,
   "term_occurrences": 277,
   "false_insertions": 12,
   "termless_clips_with_insertion": "6/144",
   "clips_better_vs_baseline": 55,
   "clips_worse_vs_baseline": 7
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.83,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 13.84,
   "term_recall_pct": 69.2,
   "term_recall_loose_pct": 69.2,
   "term_occurrences": 237,
   "false_insertions": 5,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 44,
   "clips_worse_vs_baseline": 0
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 8.2,
   "term_recall_pct": 82.9,
   "term_recall_loose_pct": 88.6,
   "term_occurrences": 35,
   "false_insertions": 7,
   "termless_clips_with_insertion": "6/127",
   "clips_better_vs_baseline": 11,
   "clips_worse_vs_baseline": 7
  },
  "missed_terms": {
   "Wojciech": 7,
   "Ollama": 6,
   "Vercel": 5,
   "Postgres": 5,
   "Tauri": 5,
   "Nguyen": 5,
   "SQLite": 5,
   "Joaquim": 5,
   "Siobhan": 4,
   "Kubernetes": 4,
   "Nginx": 4,
   "Aoife": 4,
   "Rasc": 3,
   "Priya": 3,
   "FastAPI": 2,
   "Pydantic": 2,
   "Svelte": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Datadog": 1,
   "Supabase": 1,
   "Figma": 1,
   "Tailwind": 1,
   "Mowry": 1,
   "Okafor": 1,
   "Marcus": 1
  },
  "inserted_terms": {
   "Nginx": 5,
   "ILIKE": 2,
   "Bear": 2,
   "Notion": 1,
   "Davi": 1,
   "Terraform": 1
  }
 },
 "postcorrect(no dictionary guard)": {
  "all": {
   "clips": 271,
   "wer_pct": 9.09,
   "term_recall_pct": 71.5,
   "term_recall_loose_pct": 71.8,
   "term_occurrences": 277,
   "false_insertions": 12,
   "termless_clips_with_insertion": "6/144",
   "clips_better_vs_baseline": 55,
   "clips_worse_vs_baseline": 7
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.83,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 13.84,
   "term_recall_pct": 69.2,
   "term_recall_loose_pct": 69.2,
   "term_occurrences": 237,
   "false_insertions": 5,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 44,
   "clips_worse_vs_baseline": 0
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 8.2,
   "term_recall_pct": 85.7,
   "term_recall_loose_pct": 88.6,
   "term_occurrences": 35,
   "false_insertions": 7,
   "termless_clips_with_insertion": "6/127",
   "clips_better_vs_baseline": 11,
   "clips_worse_vs_baseline": 7
  },
  "missed_terms": {
   "Wojciech": 7,
   "Ollama": 6,
   "Vercel": 5,
   "Postgres": 5,
   "Tauri": 5,
   "Nguyen": 5,
   "SQLite": 5,
   "Joaquim": 5,
   "Siobhan": 4,
   "Kubernetes": 4,
   "Nginx": 4,
   "Aoife": 4,
   "Rasc": 3,
   "Priya": 3,
   "FastAPI": 2,
   "Pydantic": 2,
   "Svelte": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Datadog": 1,
   "Supabase": 1,
   "Figma": 1,
   "Mowry": 1,
   "Okafor": 1,
   "Marcus": 1
  },
  "inserted_terms": {
   "Nginx": 5,
   "ILIKE": 2,
   "Bear": 2,
   "Notion": 1,
   "Davi": 1,
   "Terraform": 1
  }
 },
 "postcorrect-v2(core)": {
  "all": {
   "clips": 271,
   "wer_pct": 9.03,
   "term_recall_pct": 69.3,
   "term_recall_loose_pct": 70.0,
   "term_occurrences": 277,
   "false_insertions": 1,
   "termless_clips_with_insertion": "1/144",
   "clips_better_vs_baseline": 52,
   "clips_worse_vs_baseline": 1
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.83,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 14.3,
   "term_recall_pct": 67.1,
   "term_recall_loose_pct": 67.1,
   "term_occurrences": 237,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 41,
   "clips_worse_vs_baseline": 0
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 8.06,
   "term_recall_pct": 82.9,
   "term_recall_loose_pct": 88.6,
   "term_occurrences": 35,
   "false_insertions": 1,
   "termless_clips_with_insertion": "1/127",
   "clips_better_vs_baseline": 11,
   "clips_worse_vs_baseline": 1
  },
  "missed_terms": {
   "Wojciech": 7,
   "Ollama": 6,
   "Postgres": 6,
   "Vercel": 5,
   "Tauri": 5,
   "Nguyen": 5,
   "SQLite": 5,
   "Joaquim": 5,
   "Supabase": 4,
   "Siobhan": 4,
   "Kubernetes": 4,
   "Nginx": 4,
   "Aoife": 4,
   "FastAPI": 3,
   "Rasc": 3,
   "Priya": 3,
   "Pydantic": 2,
   "Svelte": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Datadog": 1,
   "Figma": 1,
   "Tailwind": 1,
   "Mowry": 1,
   "Okafor": 1,
   "Marcus": 1
  },
  "inserted_terms": {
   "ILIKE": 1
  }
 },
 "postcorrect-v2(core+distractors)": {
  "all": {
   "clips": 271,
   "wer_pct": 9.03,
   "term_recall_pct": 69.3,
   "term_recall_loose_pct": 70.0,
   "term_occurrences": 277,
   "false_insertions": 1,
   "termless_clips_with_insertion": "1/144",
   "clips_better_vs_baseline": 52,
   "clips_worse_vs_baseline": 1
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.83,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 14.3,
   "term_recall_pct": 67.1,
   "term_recall_loose_pct": 67.1,
   "term_occurrences": 237,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 41,
   "clips_worse_vs_baseline": 0
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 8.06,
   "term_recall_pct": 82.9,
   "term_recall_loose_pct": 88.6,
   "term_occurrences": 35,
   "false_insertions": 1,
   "termless_clips_with_insertion": "1/127",
   "clips_better_vs_baseline": 11,
   "clips_worse_vs_baseline": 1
  },
  "missed_terms": {
   "Wojciech": 7,
   "Ollama": 6,
   "Postgres": 6,
   "Vercel": 5,
   "Tauri": 5,
   "Nguyen": 5,
   "SQLite": 5,
   "Joaquim": 5,
   "Supabase": 4,
   "Siobhan": 4,
   "Kubernetes": 4,
   "Nginx": 4,
   "Aoife": 4,
   "FastAPI": 3,
   "Rasc": 3,
   "Priya": 3,
   "Pydantic": 2,
   "Svelte": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Datadog": 1,
   "Figma": 1,
   "Tailwind": 1,
   "Mowry": 1,
   "Okafor": 1,
   "Marcus": 1
  },
  "inserted_terms": {
   "ILIKE": 1
  }
 },
 "pronunciation:pron": {
  "all": {
   "clips": 271,
   "wer_pct": 10.38,
   "term_recall_pct": 49.1,
   "term_recall_loose_pct": 53.8,
   "term_occurrences": 277,
   "false_insertions": 1,
   "termless_clips_with_insertion": "1/144",
   "clips_better_vs_baseline": 28,
   "clips_worse_vs_baseline": 23
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.54,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 1,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 17.97,
   "term_recall_pct": 48.9,
   "term_recall_loose_pct": 53.6,
   "term_occurrences": 237,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 16,
   "clips_worse_vs_baseline": 1
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 9.13,
   "term_recall_pct": 45.7,
   "term_recall_loose_pct": 51.4,
   "term_occurrences": 35,
   "false_insertions": 1,
   "termless_clips_with_insertion": "1/127",
   "clips_better_vs_baseline": 11,
   "clips_worse_vs_baseline": 22
  },
  "missed_terms": {
   "Supabase": 11,
   "Datadog": 9,
   "FastAPI": 9,
   "Ollama": 8,
   "Postgres": 8,
   "Thiago": 8,
   "Okafor": 8,
   "Wojciech": 7,
   "SQLite": 7,
   "Priya": 6,
   "Joaquim": 6,
   "Tauri": 5,
   "Nguyen": 5,
   "Rasc": 5,
   "Kubernetes": 4,
   "Nginx": 4,
   "Pydantic": 4,
   "Vercel": 3,
   "Grafana": 3,
   "Siobhan": 2,
   "Aoife": 2,
   "Svelte": 2,
   "Tailwind": 2,
   "Tomas": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Lívia": 1,
   "Figma": 1,
   "Austin": 1,
   "Django": 1,
   "Alembic": 1,
   "ILIKE": 1,
   "Stripe": 1,
   "Zelle": 1,
   "Marcus": 1
  },
  "inserted_terms": {
   "FastAPI": 1
  }
 },
 "pron-unboosted:pron": {
  "all": {
   "clips": 271,
   "wer_pct": 10.67,
   "term_recall_pct": 40.8,
   "term_recall_loose_pct": 46.2,
   "term_occurrences": 277,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/144",
   "clips_better_vs_baseline": 10,
   "clips_worse_vs_baseline": 20
  },
  "controls": {
   "clips": 20,
   "wer_pct": 11.54,
   "term_recall_pct": 80.0,
   "term_recall_loose_pct": 80.0,
   "term_occurrences": 5,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/17",
   "clips_better_vs_baseline": 1,
   "clips_worse_vs_baseline": 0
  },
  "synthetic": {
   "clips": 100,
   "wer_pct": 20.26,
   "term_recall_pct": 40.5,
   "term_recall_loose_pct": 45.6,
   "term_occurrences": 237,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/0",
   "clips_better_vs_baseline": 0,
   "clips_worse_vs_baseline": 0
  },
  "voicearena": {
   "clips": 151,
   "wer_pct": 9.11,
   "term_recall_pct": 37.1,
   "term_recall_loose_pct": 45.7,
   "term_occurrences": 35,
   "false_insertions": 0,
   "termless_clips_with_insertion": "0/127",
   "clips_better_vs_baseline": 9,
   "clips_worse_vs_baseline": 20
  },
  "missed_terms": {
   "Supabase": 14,
   "Datadog": 9,
   "FastAPI": 9,
   "Ollama": 8,
   "Postgres": 8,
   "Rasc": 8,
   "Thiago": 8,
   "Okafor": 8,
   "Wojciech": 7,
   "SQLite": 7,
   "Vercel": 6,
   "Priya": 6,
   "Joaquim": 6,
   "Siobhan": 5,
   "Tauri": 5,
   "Nguyen": 5,
   "Aoife": 5,
   "FluidAudio": 5,
   "Kubernetes": 4,
   "Nginx": 4,
   "Pydantic": 4,
   "Grafana": 3,
   "Tailwind": 3,
   "Svelte": 2,
   "Tomas": 2,
   "GraphQL": 1,
   "Fortaleza": 1,
   "Lívia": 1,
   "Figma": 1,
   "Austin": 1,
   "Dockerfile": 1,
   "Django": 1,
   "Alembic": 1,
   "ILIKE": 1,
   "Stripe": 1,
   "Mowry": 1,
   "Zelle": 1,
   "Marcus": 1
  },
  "inserted_terms": {}
 },
 "latency": {
  "baseline_ms": {
   "n": 271,
   "p50": 239.9,
   "p95": 820.18,
   "max": 1750.62,
   "mean": 315.3
  },
  "postcorrect_core_ms": {
   "n": 271,
   "p50": 8.18,
   "p95": 72.36,
   "max": 152.1,
   "mean": 16.41
  },
  "postcorrect_full_ms": {
   "n": 271,
   "p50": 12.27,
   "p95": 120.98,
   "max": 401.39,
   "mean": 26.14
  }
 }
}
