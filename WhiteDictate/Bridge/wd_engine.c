#include "wd_engine.h"
#include "transcribe.h"
#include "transcribe/parakeet.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct wd_engine {
    struct transcribe_session * session;
    atomic_bool                 abort_requested;
    bool                        is_streaming;
};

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

static wd_engine_t * wd_open_internal(const char * model_path, char * err_buf, int err_buf_len) {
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

    transcribe_status st = transcribe_open(model_path, &load_params, &sess_params, &eng->session);
    if (st != TRANSCRIBE_OK || !eng->session) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Failed to open model: %s", transcribe_status_string(st));
        }
        free(eng);
        return NULL;
    }

    transcribe_set_abort_callback(eng->session, wd_abort_cb, eng);
    return eng;
}

wd_engine_t * wd_engine_create(const char * model_path,
                               int32_t      left_ms,
                               int32_t      chunk_ms,
                               int32_t      right_ms,
                               char *       err_buf,
                               int          err_buf_len) {
    wd_engine_t * eng = wd_open_internal(model_path, err_buf, err_buf_len);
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
    run_params.task       = TRANSCRIBE_TASK_TRANSCRIBE;
    run_params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE;
    run_params.language   = "en";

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
        transcribe_session_free(eng->session);
        free(eng);
        return NULL;
    }

    eng->is_streaming = true;
    return eng;
}

bool wd_engine_is_streaming(const wd_engine_t * engine) {
    return engine ? engine->is_streaming : false;
}

wd_engine_t * wd_offline_create(const char * model_path, char * err_buf, int err_buf_len) {
    return wd_open_internal(model_path, err_buf, err_buf_len);
}

int wd_offline_run(wd_engine_t *        engine,
                   const float *        samples,
                   int                  n_samples,
                   const char * const * vocabulary,
                   int32_t              n_vocabulary,
                   char **              out_text,
                   char *               err_buf,
                   int                  err_buf_len) {
    if (!engine || !engine->session || !samples || n_samples <= 0) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, (size_t) err_buf_len, "Invalid offline transcription arguments");
        }
        return TRANSCRIBE_ERR_INVALID_ARG;
    }
    if (out_text) {
        *out_text = NULL;
    }

    struct transcribe_run_params run_params;
    transcribe_run_params_init(&run_params);
    run_params.task       = TRANSCRIBE_TASK_TRANSCRIBE;
    run_params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE;
    run_params.language   = "en";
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
    if (engine->session) {
        transcribe_session_free(engine->session);
        engine->session = NULL;
    }
    free(engine);
}
