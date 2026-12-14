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

#ifdef __cplusplus
}
#endif

#endif /* WD_ENGINE_H */
