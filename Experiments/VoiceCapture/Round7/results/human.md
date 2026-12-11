| Set | Lang | Clips (term / control) | Recall exact off → on | Recall loose off → on | WER off → on | False ins. controls (introduced) | False ins. term sentences (introduced) | Better / worse |
|---|---|---|---|---|---|---|---|---|
| human | pt | 30 / 10 | 64.2% → **84.9%** (34/53 → 45) | 73.6% → 86.8% | 13.79% → 11.49% | 0 (0) in 0/10 | 0 (0) in 0/30 | 6 / 0 |
| **all** | **all** | 30 / 10 | 64.2% → **84.9%** (34/53 → 45) | 73.6% → 86.8% | 13.79% → 11.49% | 0 (0) in 0/10 | 0 (0) in 0/30 | 6 / 0 |

**Per voice (term recall exact, off → on; WER off → on)**

| Set | Lang | Voice | Recall exact | WER |
|---|---|---|---|---|
| human | pt | human | 64.2% → 84.9% | 13.79% → 11.49% |

**False insertions introduced by the corrector (term inserted that the reference does not contain)**

| Clip | Kind | Sanitized span → corrected span | Term |
|---|---|---|---|
| none | | | |

**Clips changed by the vocabulary (edit distance vs reference)**

| Clip | Δ edits | Δ term hits | Off | On |
|---|---:|---:|---|---|
| pt25 (better) | -1 | +3 | Usa o PNPM do MonoREPL em vez do NPM. | Usa o pnpm do monorepo em vez do npm. |
| pt24 (better) | -1 | +2 | Publica o pacote no NPM e atualiza o Senver. | Publica o pacote no npm e atualiza o semver. |
| pt18 (better) | -1 | +1 | Escreve um rejex que valida o formato do UUID. | Escreve um regex que valida o formato do UUID. |
| pt12 (better) | -1 | +1 | Criou um modelo do Pydentic para validar o payload. | Criou um modelo do Pydantic para validar o payload. |
| pt14 (better) | -2 | +2 | Roda o Aslint e o Preter antes de subir. | Roda o ESLint e o Prettier antes de subir. |
| pt11 (better) | -2 | +2 | Adicione um teste com PyTest para esse endpoint do Fast API. | Adicione um teste com pytest para esse endpoint do FastAPI. |

**Missed with vocabulary OFF (alias candidates)** (term, language: missed/expected -> what Parakeet wrote x count)

| Lang | Expected term | Missed / expected | Parakeet wrote (aligned span) |
|---|---|---:|---|
| pt | async | 2/2 | `sync` ×2 |
| pt | npm | 2/2 | `NPM  [case only]` ×2 |
| pt | CORS | 1/1 | `core` ×1 |
| pt | Docker | 1/1 | `docker  [case only]` ×1 |
| pt | ESLint | 1/1 | `Aslint` ×1 |
| pt | FastAPI | 1/1 | `API` ×1 |
| pt | OAuth | 1/1 | `Alf` ×1 |
| pt | Prettier | 1/1 | `Preter` ×1 |
| pt | Pydantic | 1/1 | `Pydentic` ×1 |
| pt | Redis | 1/1 | `heads` ×1 |
| pt | await | 1/1 | `wait` ×1 |
| pt | branch | 1/3 | `Brent` ×1 |
| pt | monorepo | 1/1 | `MonoREPL` ×1 |
| pt | pnpm | 1/1 | `PNPM  [case only]` ×1 |
| pt | pytest | 1/1 | `PyTest  [case only]` ×1 |
| pt | regex | 1/1 | `rejex` ×1 |
| pt | semver | 1/1 | `Senver` ×1 |

**Still missed with vocabulary ON** (term, language: missed/expected -> what Parakeet wrote x count)

| Lang | Expected term | Missed / expected | Parakeet wrote (aligned span) |
|---|---|---:|---|
| pt | async | 2/2 | `sync` ×2 |
| pt | CORS | 1/1 | `core` ×1 |
| pt | Docker | 1/1 | `docker  [case only]` ×1 |
| pt | OAuth | 1/1 | `Alf` ×1 |
| pt | Redis | 1/1 | `heads` ×1 |
| pt | await | 1/1 | `wait` ×1 |
| pt | branch | 1/3 | `Brent` ×1 |

**Inflected or verb-like forms of vocabulary stems in transcripts** (off | on)

| Form | Count off | Count on |
|---|---:|---:|
| Deploya | 1 | 1 |
| comitê | 1 | 1 |
| push | 1 | 1 |
