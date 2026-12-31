#ifndef COHERE_ASR_H
#define COHERE_ASR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CohereAsrModel CohereAsrModel;

typedef struct {
    const char *language;      /* NULL or "auto", "en", "de", "ja", "zh", etc. */
    const char *mode;          /* NULL or "clean" | "verbatim" */
    int punctuation;           /* 1 = punctuate (default), 0 = no punctuation */
} CohereAsrOptions;

/* Returns version string of the Cohere ASR runtime. */
const char *cohere_asr_version(void);

/* Returns last thread-local error message (or "" on none). */
const char *cohere_asr_last_error(void);

/* Opens a converted checkpoint directory (config.json + model.safetensors).
 * Returns NULL on failure (inspect cohere_asr_last_error()). */
CohereAsrModel *cohere_asr_open(const char *checkpoint_dir);

/* Frees model resources. Safe with NULL. */
void cohere_asr_close(CohereAsrModel *model);

/* Transcribes 16 kHz mono f32 PCM samples.
 * On success returns 0 and allocates UTF-8 NUL-terminated string at *out_text
 * (free via cohere_asr_free_text()). */
int cohere_asr_transcribe(
    CohereAsrModel *model,
    const float *pcm,
    size_t sample_count,
    const CohereAsrOptions *options,
    char **out_text
);

/* Transcribes a WAV file on disk into *out_text. */
int cohere_asr_transcribe_wav(
    CohereAsrModel *model,
    const char *wav_path,
    const CohereAsrOptions *options,
    char **out_text
);

/* Frees a string allocated by cohere_asr_transcribe*. */
void cohere_asr_free_text(char *text);

/* Returns the active Metal device name (owned by model). */
const char *cohere_asr_device_name(const CohereAsrModel *model);

#ifdef __cplusplus
}
#endif

#endif
