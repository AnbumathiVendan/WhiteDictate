#include "wd_engine.h"
#include "transcribe.h"
#include "transcribe/diarize.h"
#include "transcribe/parakeet.h"
#include "transcribe/sortformer.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct wd_engine {
    struct transcribe_session * session;
    atomic_bool                 abort_requested;
    bool                        is_streaming;
    bool                        owns_model;
};

static pthread_mutex_t           g_cache_mutex        = PTHREAD_MUTEX_INITIALIZER;
static struct transcribe_model * g_cached_model       = NULL;
static char *                    g_cached_model_path  = NULL;
static int                       g_active_borrows     = 0;
static bool                      g_unload_pending     = false;

static bool wd_abort_cb(void * user_data) {
    wd_engine_t * eng = (wd_engine_t *) user_data;
    if (!eng) {
        return false;
    }
    return atomic_load_explicit(&eng->abort_requested, memory_order_relaxed);
}

static void wd_quiet_log(transcribe_log_level level, const char * text, void * user_data) {
    (void) user_data;
    if ((level == TRANSCRIBE_LOG_LEVEL_WARN || level == TRANSCRIBE_LOG_LEVEL_ERROR) && text != NULL) {
        fprintf(stderr, "[transcribe] %s\n", text);
    }
}

int wd_init_backends(void) {
    transcribe_log_set(wd_quiet_log, NULL);
    transcribe_status st = transcribe_init_backends_default();
    return (int) st;
}

static char * wd_strdup_safe(const char * s) {
    if (!s) {
        return strdup("");
    }
    return strdup(s);
}

static void wd_free_cached_locked(void) {
    if (g_cached_model && g_active_borrows == 0) {
        transcribe_model_free(g_cached_model);
        g_cached_model = NULL;
        free(g_cached_model_path);
        g_cached_model_path = NULL;
        g_unload_pending = false;
    }
}

bool wd_is_cached_model_loaded(void) {
    pthread_mutex_lock(&g_cache_mutex);
    bool loaded = (g_cached_model != NULL);
    pthread_mutex_unlock(&g_cache_mutex);
    return loaded;
}

void wd_unload_cached_model(void) {
    pthread_mutex_lock(&g_cache_mutex);
    if (g_cached_model != NULL) {
        if (g_active_borrows == 0) {
            wd_free_cached_locked();
        } else {
            g_unload_pending = true;
        }
    }
    pthread_mutex_unlock(&g_cache_mutex);
}

static wd_engine_t * wd_open_internal(const char * model_path,
                                      bool         cache_model,
                                      char *       err_buf,
                                      int          err_buf_len) {
    if (!model_path || !*model_path) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Model path is empty");
        }
        return NULL;
    }

    wd_engine_t * eng = (wd_engine_t *) calloc(1, sizeof(wd_engine_t));
    if (!eng) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Out of memory");
        }
        return NULL;
    }
    atomic_init(&eng->abort_requested, false);

    struct transcribe_model_load_params load_params;
    transcribe_model_load_params_init(&load_params);
    load_params.backend = TRANSCRIBE_BACKEND_AUTO;
    load_params.no_mmap = false;

    struct transcribe_session_params sess_params;
    transcribe_session_params_init(&sess_params);
    sess_params.n_threads = 0;

    if (cache_model) {
        pthread_mutex_lock(&g_cache_mutex);

        // If a different model was cached and is idle, release it before loading the new one
        if (g_cached_model != NULL &&
            (g_cached_model_path == NULL || strcmp(g_cached_model_path, model_path) != 0)) {
            if (g_active_borrows == 0) {
                wd_free_cached_locked();
            }
        }

        // Fast reuse path if matching cached model is already in memory
        if (g_cached_model != NULL && g_cached_model_path != NULL &&
            strcmp(g_cached_model_path, model_path) == 0) {
            g_active_borrows++;
            g_unload_pending = false;
            struct transcribe_model * borrowed = g_cached_model;
            pthread_mutex_unlock(&g_cache_mutex);

            transcribe_status st = transcribe_session_init(borrowed, &sess_params, &eng->session);
            if (st != TRANSCRIBE_OK || !eng->session) {
                pthread_mutex_lock(&g_cache_mutex);
                if (g_active_borrows > 0) g_active_borrows--;
                if (g_unload_pending && g_active_borrows == 0) wd_free_cached_locked();
                pthread_mutex_unlock(&g_cache_mutex);

                if (err_buf && err_buf_len > 0) {
                    snprintf(err_buf, (size_t) err_buf_len, "Failed to init cached session: %s", transcribe_status_string(st));
                }
                free(eng);
                return NULL;
            }
            eng->owns_model = false;
            transcribe_set_abort_callback(eng->session, wd_abort_cb, eng);
            return eng;
        }

        // Otherwise load model if slot is currently empty
        bool cache_slot_free = (g_cached_model == NULL);
        pthread_mutex_unlock(&g_cache_mutex);

        if (cache_slot_free) {
            struct transcribe_model * loaded_model = NULL;
            transcribe_status mst = transcribe_model_load_file(model_path, &load_params, &loaded_model);
            if (mst != TRANSCRIBE_OK || !loaded_model) {
                if (err_buf && err_buf_len > 0) {
                    snprintf(err_buf, (size_t) err_buf_len, "Failed to open model: %s", transcribe_status_string(mst));
                }
                free(eng);
                return NULL;
            }

            pthread_mutex_lock(&g_cache_mutex);
            if (g_cached_model == NULL) {
                g_cached_model = loaded_model;
                g_cached_model_path = strdup(model_path);
                g_active_borrows++;
                g_unload_pending = false;
                pthread_mutex_unlock(&g_cache_mutex);

                transcribe_status sst = transcribe_session_init(loaded_model, &sess_params, &eng->session);
                if (sst != TRANSCRIBE_OK || !eng->session) {
                    pthread_mutex_lock(&g_cache_mutex);
                    if (g_active_borrows > 0) g_active_borrows--;
                    if (g_unload_pending && g_active_borrows == 0) wd_free_cached_locked();
                    pthread_mutex_unlock(&g_cache_mutex);

                    if (err_buf && err_buf_len > 0) {
                        snprintf(err_buf, (size_t) err_buf_len, "Failed to init session: %s", transcribe_status_string(sst));
                    }
                    free(eng);
                    return NULL;
                }
                eng->owns_model = false;
                transcribe_set_abort_callback(eng->session, wd_abort_cb, eng);
                return eng;
            }
            pthread_mutex_unlock(&g_cache_mutex);
            transcribe_model_free(loaded_model);
        }
    } else {
        pthread_mutex_lock(&g_cache_mutex);
        if (g_cached_model != NULL) {
            if (g_active_borrows == 0) {
                wd_free_cached_locked();
            } else {
                g_unload_pending = true;
            }
        }
        pthread_mutex_unlock(&g_cache_mutex);
    }

    transcribe_status st = transcribe_open(model_path, &load_params, &sess_params, &eng->session);
    if (st != TRANSCRIBE_OK || !eng->session) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Failed to open model: %s", transcribe_status_string(st));
        }
        free(eng);
        return NULL;
    }

    eng->owns_model = true;
    transcribe_set_abort_callback(eng->session, wd_abort_cb, eng);
    return eng;
}

static const char * wd_resolve_language(const struct transcribe_capabilities * caps,
                                        const char *                           requested_lang) {
    if (!caps) {
        return "en";
    }
    if (caps->n_languages <= 1 && !caps->supports_language_detect) {
        return (caps->n_languages == 1 && caps->languages && caps->languages[0]) ? caps->languages[0] : "en";
    }
    bool is_auto = (requested_lang == NULL || requested_lang[0] == '\0' || strcmp(requested_lang, "auto") == 0);
    if (!is_auto) {
        if (caps->n_languages <= 0 || !caps->languages) {
            return requested_lang;
        }
        for (int i = 0; i < caps->n_languages; i++) {
            if (caps->languages[i] && strcmp(caps->languages[i], requested_lang) == 0) {
                return requested_lang;
            }
        }
    }
    if (caps->supports_language_detect) {
        return NULL;
    }
    return (caps->n_languages > 0 && caps->languages && caps->languages[0]) ? caps->languages[0] : "en";
}

wd_engine_t * wd_engine_create_cached(const char * model_path,
                                      int32_t      left_ms,
                                      int32_t      chunk_ms,
                                      int32_t      right_ms,
                                      bool         cache_model,
                                      const char * language,
                                      bool         translate_to_english,
                                      char *       err_buf,
                                      int          err_buf_len) {
    wd_engine_t * eng = wd_open_internal(model_path, cache_model, err_buf, err_buf_len);
    if (!eng) {
        return NULL;
    }

    const struct transcribe_model * model = transcribe_get_model(eng->session);
    struct transcribe_capabilities caps;
    transcribe_capabilities_init(&caps);
    if (transcribe_model_get_capabilities(model, &caps) != TRANSCRIBE_OK || !caps.supports_streaming) {
        eng->is_streaming = false;
        return eng;
    }

    struct transcribe_run_params run_params;
    transcribe_run_params_init(&run_params);
    if (translate_to_english && caps.supports_translate) {
        run_params.task            = TRANSCRIBE_TASK_TRANSLATE;
        run_params.target_language = "en";
    } else {
        run_params.task = TRANSCRIBE_TASK_TRANSCRIBE;
    }
    run_params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE;
    run_params.language   = wd_resolve_language(&caps, language);

    struct transcribe_stream_params stream_params;
    transcribe_stream_params_init(&stream_params);
    stream_params.commit_policy             = TRANSCRIBE_STREAM_COMMIT_AUTO;
    stream_params.stable_prefix_agreement_n = 2;

    struct transcribe_parakeet_buffered_stream_ext pbuf;
    transcribe_parakeet_buffered_stream_ext_init(&pbuf);
    if (transcribe_model_accepts_ext_kind(model,
                                          TRANSCRIBE_EXT_SLOT_STREAM,
                                          TRANSCRIBE_EXT_KIND_PARAKEET_BUFFERED_STREAM)) {
        pbuf.left_ms  = left_ms;
        pbuf.chunk_ms = chunk_ms;
        pbuf.right_ms = right_ms;
        stream_params.family = &pbuf.ext;
    }

    transcribe_status st = transcribe_stream_begin(eng->session, &run_params, &stream_params);
    if (st != TRANSCRIBE_OK) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Failed to begin stream: %s", transcribe_status_string(st));
        }
        wd_engine_destroy(eng);
        return NULL;
    }

    eng->is_streaming = true;
    return eng;
}

wd_engine_t * wd_engine_create(const char * model_path,
                               int32_t      left_ms,
                               int32_t      chunk_ms,
                               int32_t      right_ms,
                               char *       err_buf,
                               int          err_buf_len) {
    return wd_engine_create_cached(model_path, left_ms, chunk_ms, right_ms, false, "en", false, err_buf, err_buf_len);
}

bool wd_engine_is_streaming(const wd_engine_t * engine) {
    return engine ? engine->is_streaming : false;
}

wd_engine_t * wd_offline_create(const char * model_path, char * err_buf, int err_buf_len) {
    return wd_open_internal(model_path, false, err_buf, err_buf_len);
}

int wd_offline_run(wd_engine_t *        engine,
                   const float *        samples,
                   int                  n_samples,
                   const char * const * vocabulary,
                   int32_t              n_vocabulary,
                   const char *         language,
                   bool                 translate_to_english,
                   char **              out_text,
                   char *               err_buf,
                   int          err_buf_len) {
    if (!engine || !engine->session || !samples || n_samples <= 0) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Invalid offline transcription arguments");
        }
        return TRANSCRIBE_ERR_INVALID_ARG;
    }
    if (out_text) {
        *out_text = NULL;
    }

    const struct transcribe_model * model = transcribe_get_model(engine->session);
    struct transcribe_capabilities caps;
    transcribe_capabilities_init(&caps);
    bool got_caps = (model != NULL && transcribe_model_get_capabilities(model, &caps) == TRANSCRIBE_OK);

    struct transcribe_run_params run_params;
    transcribe_run_params_init(&run_params);
    if (translate_to_english && got_caps && caps.supports_translate) {
        run_params.task            = TRANSCRIBE_TASK_TRANSLATE;
        run_params.target_language = "en";
    } else {
        run_params.task = TRANSCRIBE_TASK_TRANSCRIBE;
    }
    run_params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE;
    run_params.language   = got_caps ? wd_resolve_language(&caps, language) : "en";
    if (vocabulary != NULL && n_vocabulary > 0) {
        run_params.vocabulary   = vocabulary;
        run_params.n_vocabulary = n_vocabulary;
    }

    transcribe_status st = transcribe_run(engine->session, samples, n_samples, &run_params);
    if (st != TRANSCRIBE_OK) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Transcription failed: %s", transcribe_status_string(st));
        }
        return (int) st;
    }

    if (out_text) {
        *out_text = wd_strdup_safe(transcribe_full_text(engine->session));
    }
    return 0;
}

void wd_engine_request_abort(wd_engine_t * engine) {
    if (!engine) {
        return;
    }
    atomic_store_explicit(&engine->abort_requested, true, memory_order_relaxed);
}

static void wd_fill_snapshot(struct transcribe_session * session,
                             bool                        changed,
                             wd_stream_snapshot_t *      out_snap) {
    if (!out_snap) {
        return;
    }
    memset(out_snap, 0, sizeof(*out_snap));
    out_snap->result_changed = changed;

    struct transcribe_stream_text txt;
    transcribe_stream_text_init(&txt);
    if (transcribe_stream_get_text(session, &txt) == TRANSCRIBE_OK) {
        out_snap->committed_text = wd_strdup_safe(txt.committed_text);
        out_snap->tentative_text = wd_strdup_safe(txt.tentative_text);
        out_snap->full_text      = wd_strdup_safe(txt.full_text);
    } else {
        out_snap->committed_text = strdup("");
        out_snap->tentative_text = strdup("");
        out_snap->full_text      = strdup("");
    }
}

int wd_engine_feed(wd_engine_t *          engine,
                   const float *          samples,
                   int                    n_samples,
                   wd_stream_snapshot_t * out_snap) {
    if (!engine || !engine->session) {
        return TRANSCRIBE_ERR_INVALID_ARG;
    }
    struct transcribe_stream_update upd;
    transcribe_stream_update_init(&upd);

    transcribe_status st = transcribe_stream_feed(engine->session, samples, n_samples, &upd);
    if (st == TRANSCRIBE_OK && out_snap) {
        wd_fill_snapshot(engine->session, upd.result_changed, out_snap);
    }
    return (int) st;
}

int wd_engine_finalize(wd_engine_t * engine, wd_stream_snapshot_t * out_snap) {
    if (!engine || !engine->session) {
        return TRANSCRIBE_ERR_INVALID_ARG;
    }
    struct transcribe_stream_update fin;
    transcribe_stream_update_init(&fin);

    transcribe_status st = transcribe_stream_finalize(engine->session, &fin);
    if (st == TRANSCRIBE_OK && out_snap) {
        wd_fill_snapshot(engine->session, true, out_snap);
    }
    return (int) st;
}

void wd_snapshot_free(wd_stream_snapshot_t * snap) {
    if (!snap) {
        return;
    }
    free(snap->committed_text);
    free(snap->tentative_text);
    free(snap->full_text);
    memset(snap, 0, sizeof(*snap));
}

void wd_string_free(char * s) {
    free(s);
}

void wd_engine_destroy(wd_engine_t * engine) {
    if (!engine) {
        return;
    }
    bool borrowed = !engine->owns_model;
    if (engine->session) {
        transcribe_session_free(engine->session);
        engine->session = NULL;
    }
    free(engine);

    if (borrowed) {
        pthread_mutex_lock(&g_cache_mutex);
        if (g_active_borrows > 0) {
            g_active_borrows--;
        }
        if (g_unload_pending && g_active_borrows == 0) {
            wd_free_cached_locked();
        }
        pthread_mutex_unlock(&g_cache_mutex);
    }
}

/* ----------------------------------------------------------------------- */
/* Offline Segment Timestamps & Speaker Diarization (Sortformer)           */
/* ----------------------------------------------------------------------- */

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
                            int                        err_buf_len) {
    if (out_segments) *out_segments = NULL;
    if (out_n_segments) *out_n_segments = 0;

    if (!engine || !engine->session || !samples || n_samples <= 0) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Invalid offline transcription arguments");
        }
        return TRANSCRIBE_ERR_INVALID_ARG;
    }

    const struct transcribe_model * model = transcribe_get_model(engine->session);
    struct transcribe_capabilities caps;
    transcribe_capabilities_init(&caps);
    bool got_caps = (model != NULL && transcribe_model_get_capabilities(model, &caps) == TRANSCRIBE_OK);

    struct transcribe_run_params run_params;
    transcribe_run_params_init(&run_params);
    if (translate_to_english && got_caps && caps.supports_translate) {
        run_params.task            = TRANSCRIBE_TASK_TRANSLATE;
        run_params.target_language = "en";
    } else {
        run_params.task = TRANSCRIBE_TASK_TRANSCRIBE;
    }
    if (got_caps && caps.max_timestamp_kind != TRANSCRIBE_TIMESTAMPS_NONE) {
        run_params.timestamps = TRANSCRIBE_TIMESTAMPS_AUTO;
    } else {
        run_params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE;
    }
    run_params.language = got_caps ? wd_resolve_language(&caps, language) : "en";
    if (vocabulary != NULL && n_vocabulary > 0) {
        run_params.vocabulary   = vocabulary;
        run_params.n_vocabulary = n_vocabulary;
    }

    transcribe_status st = transcribe_run(engine->session, samples, n_samples, &run_params);
    if (st != TRANSCRIBE_OK) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Transcription failed: %s", transcribe_status_string(st));
        }
        return (int) st;
    }

    if (!out_segments || !out_n_segments) {
        return 0;
    }

    int n_segs = transcribe_n_segments(engine->session);
    if (n_segs > 0) {
        wd_transcript_segment_t * segs = (wd_transcript_segment_t *) calloc((size_t) n_segs, sizeof(wd_transcript_segment_t));
        if (!segs) {
            return TRANSCRIBE_ERR_OOM;
        }
        int valid = 0;
        for (int i = 0; i < n_segs; i++) {
            struct transcribe_segment s;
            transcribe_segment_init(&s);
            if (transcribe_get_segment(engine->session, i, &s) == TRANSCRIBE_OK && s.text != NULL) {
                segs[valid].t0_ms      = s.t0_ms;
                segs[valid].t1_ms      = s.t1_ms;
                segs[valid].speaker_id = s.speaker_id;
                segs[valid].text       = wd_strdup_safe(s.text);
                valid++;
            }
        }
        if (valid > 0) {
            *out_segments   = segs;
            *out_n_segments = valid;
            return 0;
        }
        free(segs);
    }

    const char * full = transcribe_full_text(engine->session);
    if (full && *full) {
        wd_transcript_segment_t * one = (wd_transcript_segment_t *) calloc(1, sizeof(wd_transcript_segment_t));
        if (!one) {
            return TRANSCRIBE_ERR_OOM;
        }
        one[0].t0_ms      = 0;
        one[0].t1_ms      = (int64_t) n_samples * 1000 / 16000;
        one[0].speaker_id = 0;
        one[0].text       = wd_strdup_safe(full);
        *out_segments     = one;
        *out_n_segments   = 1;
    }
    return 0;
}

void wd_segments_free(wd_transcript_segment_t * segs, int n_segs) {
    if (!segs) return;
    for (int i = 0; i < n_segs; i++) {
        free(segs[i].text);
    }
    free(segs);
}

struct wd_diarizer {
    struct transcribe_model *           model;
    struct transcribe_diarize_session * session;
    atomic_bool                         abort_requested;
    bool                                supports_streaming;
};

static bool wd_diarize_abort_cb(void * user_data) {
    wd_diarizer_t * d = (wd_diarizer_t *) user_data;
    if (!d) return false;
    return atomic_load_explicit(&d->abort_requested, memory_order_relaxed);
}

static void wd_copy_diarize_turns(struct transcribe_diarize_session * session,
                                  wd_speaker_turn_t **                out_turns,
                                  int *                               out_n_turns) {
    if (!out_turns || !out_n_turns) return;
    *out_turns = NULL;
    *out_n_turns = 0;

    int count = transcribe_diarize_n_segments(session);
    if (count <= 0) return;

    wd_speaker_turn_t * turns = (wd_speaker_turn_t *) calloc((size_t) count, sizeof(wd_speaker_turn_t));
    if (!turns) return;

    int valid = 0;
    for (int i = 0; i < count; i++) {
        struct transcribe_speaker_segment s;
        transcribe_speaker_segment_init(&s);
        if (transcribe_diarize_get_segment(session, i, &s) == TRANSCRIBE_OK && s.speaker_id != 0) {
            turns[valid].t0_ms      = s.t0_ms;
            turns[valid].t1_ms      = s.t1_ms;
            turns[valid].speaker_id = s.speaker_id;
            valid++;
        }
    }
    if (valid > 0) {
        *out_turns   = turns;
        *out_n_turns = valid;
    } else {
        free(turns);
    }
}

wd_diarizer_t * wd_diarizer_create(const char * model_path, char * err_buf, int err_buf_len) {
    if (!model_path || !*model_path) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Diarizer model path is empty");
        }
        return NULL;
    }

    wd_diarizer_t * d = (wd_diarizer_t *) calloc(1, sizeof(wd_diarizer_t));
    if (!d) return NULL;
    atomic_init(&d->abort_requested, false);

    struct transcribe_model_load_params load_params;
    transcribe_model_load_params_init(&load_params);
    load_params.backend = TRANSCRIBE_BACKEND_AUTO;
    load_params.no_mmap = false;

    transcribe_status st = transcribe_model_load_file(model_path, &load_params, &d->model);
    if (st != TRANSCRIBE_OK || !d->model) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Failed to load diarizer: %s", transcribe_status_string(st));
        }
        free(d);
        return NULL;
    }

    struct transcribe_diarize_info info;
    transcribe_diarize_info_init(&info);
    if (transcribe_diarize_get_info(d->model, &info) == TRANSCRIBE_OK) {
        d->supports_streaming = info.supports_streaming;
    }

    struct transcribe_diarize_session_params sp;
    transcribe_diarize_session_params_init(&sp);
    sp.n_threads = 0;

    st = transcribe_diarize_session_init(d->model, &sp, &d->session);
    if (st != TRANSCRIBE_OK || !d->session) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Failed to init diarizer session: %s", transcribe_status_string(st));
        }
        transcribe_model_free(d->model);
        free(d);
        return NULL;
    }

    transcribe_diarize_set_abort_callback(d->session, wd_diarize_abort_cb, d);
    return d;
}

int wd_diarizer_run(wd_diarizer_t *      diarizer,
                    const float *        samples,
                    int                  n_samples,
                    wd_speaker_turn_t ** out_turns,
                    int *                out_n_turns,
                    char *               err_buf,
                    int                  err_buf_len) {
    if (out_turns) *out_turns = NULL;
    if (out_n_turns) *out_n_turns = 0;
    if (!diarizer || !diarizer->session || !samples || n_samples <= 0) {
        return TRANSCRIBE_ERR_INVALID_ARG;
    }

    struct transcribe_diarize_params dp;
    transcribe_diarize_params_init(&dp);
    struct transcribe_sortformer_diarize_ext ext;
    transcribe_sortformer_diarize_ext_init(&ext);
    if (transcribe_model_accepts_ext_kind(diarizer->model,
                                          TRANSCRIBE_EXT_SLOT_DIARIZE_RUN,
                                          TRANSCRIBE_EXT_KIND_SORTFORMER_DIARIZE)) {
        ext.preset = TRANSCRIBE_SORTFORMER_PRESET_VERY_HIGH_LATENCY;
        dp.family  = &ext.ext;
    }

    transcribe_status st = transcribe_diarize_run(diarizer->session, samples, n_samples, &dp);
    if (st != TRANSCRIBE_OK) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Diarization failed: %s", transcribe_status_string(st));
        }
        return (int) st;
    }

    wd_copy_diarize_turns(diarizer->session, out_turns, out_n_turns);
    return 0;
}

int wd_diarizer_stream_begin(wd_diarizer_t * diarizer, char * err_buf, int err_buf_len) {
    if (!diarizer || !diarizer->session) return TRANSCRIBE_ERR_INVALID_ARG;
    if (!diarizer->supports_streaming) return TRANSCRIBE_ERR_NOT_IMPLEMENTED;

    struct transcribe_diarize_params dp;
    transcribe_diarize_params_init(&dp);
    struct transcribe_sortformer_diarize_ext ext;
    transcribe_sortformer_diarize_ext_init(&ext);
    if (transcribe_model_accepts_ext_kind(diarizer->model,
                                          TRANSCRIBE_EXT_SLOT_DIARIZE_RUN,
                                          TRANSCRIBE_EXT_KIND_SORTFORMER_DIARIZE)) {
        ext.preset = TRANSCRIBE_SORTFORMER_PRESET_LOW_LATENCY;
        dp.family  = &ext.ext;
    }

    transcribe_status st = transcribe_diarize_stream_begin(diarizer->session, &dp);
    if (st != TRANSCRIBE_OK && err_buf && err_buf_len > 0) {
        snprintf(err_buf, (size_t) err_buf_len, "Failed to start diarizer stream: %s", transcribe_status_string(st));
    }
    return (int) st;
}

int wd_diarizer_stream_feed(wd_diarizer_t *      diarizer,
                            const float *        samples,
                            int                  n_samples,
                            wd_speaker_turn_t ** out_turns,
                            int *                out_n_turns) {
    if (!diarizer || !diarizer->session || !samples || n_samples <= 0) {
        return TRANSCRIBE_ERR_INVALID_ARG;
    }
    transcribe_status st = transcribe_diarize_stream_feed(diarizer->session, samples, n_samples);
    if (st == TRANSCRIBE_OK) {
        wd_copy_diarize_turns(diarizer->session, out_turns, out_n_turns);
    }
    return (int) st;
}

int wd_diarizer_stream_flush(wd_diarizer_t *      diarizer,
                             wd_speaker_turn_t ** out_turns,
                             int *                out_n_turns) {
    if (!diarizer || !diarizer->session) return TRANSCRIBE_ERR_INVALID_ARG;
    transcribe_status st = transcribe_diarize_stream_flush(diarizer->session);
    if (st == TRANSCRIBE_OK) {
        wd_copy_diarize_turns(diarizer->session, out_turns, out_n_turns);
    }
    return (int) st;
}

void wd_diarizer_request_abort(wd_diarizer_t * diarizer) {
    if (!diarizer) return;
    atomic_store_explicit(&diarizer->abort_requested, true, memory_order_relaxed);
}

void wd_speaker_turns_free(wd_speaker_turn_t * turns) {
    free(turns);
}

void wd_diarizer_destroy(wd_diarizer_t * diarizer) {
    if (!diarizer) return;
    if (diarizer->session) {
        transcribe_diarize_session_free(diarizer->session);
        diarizer->session = NULL;
    }
    if (diarizer->model) {
        transcribe_model_free(diarizer->model);
        diarizer->model = NULL;
    }
    free(diarizer);
}
