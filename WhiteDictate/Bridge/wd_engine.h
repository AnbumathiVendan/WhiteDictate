#ifndef WD_ENGINE_H
#define WD_ENGINE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct wd_engine wd_engine_t;

typedef struct wd_stream_snapshot {
    char * committed_text;
    char * tentative_text;
    char * full_text;
    bool   result_changed;
} wd_stream_snapshot_t;

/// Initialize ggml/transcribe backends once at process launch.
int wd_init_backends(void);

/// Opens the GGUF model. If the model supports streaming, initializes and begins streaming.
/// Otherwise opens the session in offline mode (check via `wd_engine_is_streaming`).
/// Returns NULL on error and populates err_buf if non-NULL.
wd_engine_t * wd_engine_create(const char * model_path,
                               int32_t      left_ms,
                               int32_t      chunk_ms,
                               int32_t      right_ms,
                               char *       err_buf,
                               int          err_buf_len);

/// Opens a session optionally sharing/retaining a process-wide cached `transcribe_model`.
/// `language` can be NULL / "" / "auto" for auto-detection on multilingual models, or an ISO code like "en".
wd_engine_t * wd_engine_create_cached(const char * model_path,
                                      int32_t      left_ms,
                                      int32_t      chunk_ms,
                                      int32_t      right_ms,
                                      bool         cache_model,
                                      const char * language,
                                      bool         translate_to_english,
                                      char *       err_buf,
                                      int          err_buf_len);

/// Returns true if the cached model is currently retained in memory.
bool wd_is_cached_model_loaded(void);

/// Unloads the cached model immediately if idle, or marks it to unload once active session finishes.
void wd_unload_cached_model(void);

/// Returns true if the engine was opened with active streaming support.
bool wd_engine_is_streaming(const wd_engine_t * engine);

/// Opens the GGUF model for one or more offline `wd_offline_run` calls.
wd_engine_t * wd_offline_create(const char * model_path,
                                char *       err_buf,
                                int          err_buf_len);

/// Runs offline transcription on up to 120s of 16 kHz mono float32 PCM samples,
/// optionally boosting `vocabulary[0..n_vocabulary-1]`.
/// Caller must free `*out_text` with `wd_string_free`.
int wd_offline_run(wd_engine_t *        engine,
                   const float *        samples,
                   int                  n_samples,
                   const char * const * vocabulary,
                   int32_t              n_vocabulary,
                   const char *         language,
                   bool                 translate_to_english,
                   char **              out_text,
                   char *               err_buf,
                   int                  err_buf_len);

/// Signals an atomic abort flag checked by transcribe.cpp's abort callback.
/// Thread-safe from any thread while feed/finalize/offline_run is running.
void wd_engine_request_abort(wd_engine_t * engine);

/// Feeds 16 kHz mono float32 PCM samples. Populates `out_snap` with heap-allocated strings
/// when `out_snap != NULL`. Caller must free with `wd_snapshot_free`.
/// Returns 0 on success, non-zero transcribe status otherwise.
int wd_engine_feed(wd_engine_t *          engine,
                   const float *          samples,
                   int                    n_samples,
                   wd_stream_snapshot_t * out_snap);

/// Finalizes the stream and returns the final transcript in `out_snap`.
/// Returns 0 on success, non-zero transcribe status otherwise.
int wd_engine_finalize(wd_engine_t * engine, wd_stream_snapshot_t * out_snap);

/// Frees heap strings inside a snapshot.
void wd_snapshot_free(wd_stream_snapshot_t * snap);

/// Frees a heap string returned by `wd_offline_run`.
void wd_string_free(char * s);

/// Frees the session (and unloads model unless borrowed from cache).
void wd_engine_destroy(wd_engine_t * engine);

/* ----------------------------------------------------------------------- */
/* Offline Segment Timestamps & Speaker Diarization (Sortformer)           */
/* ----------------------------------------------------------------------- */

typedef struct wd_transcript_word {
    int64_t t0_ms;
    int64_t t1_ms;
    char *  text;
} wd_transcript_word_t;

typedef struct wd_transcript_segment {
    int64_t                t0_ms;
    int64_t                t1_ms;
    int32_t                speaker_id;
    char *                 text;
    wd_transcript_word_t * words;
    int32_t                n_words;
} wd_transcript_segment_t;

/// Runs offline transcription requesting segment/word timestamps when the loaded model supports them.
/// Populates `*out_segments` (length `*out_n_segments`); caller must free with `wd_segments_free`.
int wd_offline_run_segments(wd_engine_t *              engine,
                            const float *              samples,
                            int                        n_samples,
                            const char * const *       vocabulary,
                            int32_t                    n_vocabulary,
                            const char *               language,
                            bool                       translate_to_english,
                            wd_transcript_segment_t ** out_segments,
                            int *                      out_n_segments,
                            char *                     err_buf,
                            int                        err_buf_len);

void wd_segments_free(wd_transcript_segment_t * segs, int n_segs);

typedef struct wd_diarizer wd_diarizer_t;

typedef struct wd_speaker_turn {
    int64_t t0_ms;
    int64_t t1_ms;
    int32_t speaker_id;
} wd_speaker_turn_t;

/// Opens a speaker diarization model (e.g. Sortformer v2.1 GGUF).
wd_diarizer_t * wd_diarizer_create(const char * model_path,
                                   char *       err_buf,
                                   int          err_buf_len);

/// Runs offline speaker diarization on 16 kHz mono float32 PCM samples.
/// Caller must free `*out_turns` with `wd_speaker_turns_free`.
int wd_diarizer_run(wd_diarizer_t *      diarizer,
                    const float *        samples,
                    int                  n_samples,
                    wd_speaker_turn_t ** out_turns,
                    int *                out_n_turns,
                    char *               err_buf,
                    int                  err_buf_len);

/// Begins a low-latency live diarization stream when the model supports streaming.
int wd_diarizer_stream_begin(wd_diarizer_t * diarizer,
                             char *          err_buf,
                             int             err_buf_len);

/// Feeds 16 kHz mono float32 PCM samples into a live diarization stream and returns current turns.
int wd_diarizer_stream_feed(wd_diarizer_t *      diarizer,
                            const float *        samples,
                            int                  n_samples,
                            wd_speaker_turn_t ** out_turns,
                            int *                out_n_turns);

/// Flushes a live diarization stream and returns final turns.
int wd_diarizer_stream_flush(wd_diarizer_t *      diarizer,
                             wd_speaker_turn_t ** out_turns,
                             int *                out_n_turns);

void wd_diarizer_request_abort(wd_diarizer_t * diarizer);
void wd_speaker_turns_free(wd_speaker_turn_t * turns);
void wd_diarizer_destroy(wd_diarizer_t * diarizer);

#ifdef __cplusplus
}
#endif

#endif /* WD_ENGINE_H */
