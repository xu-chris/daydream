#include "DaydreamWhisper.h"
#include "whisper.h"

#include <stdlib.h>
#include <string.h>

struct dw_model {
    struct whisper_context * context;
};

static void dw_quiet(enum ggml_log_level level, const char * text, void * user) {
    (void) level;
    (void) text;
    (void) user;
}

dw_model * dw_open(const char * path) {
    whisper_log_set(dw_quiet, NULL);
    struct whisper_context_params params = whisper_context_default_params();
    params.use_gpu    = true;
    params.flash_attn = true;
    struct whisper_context * context = whisper_init_from_file_with_params(path, params);
    if (context == NULL) return NULL;
    dw_model * model = malloc(sizeof *model);
    if (model == NULL) {
        whisper_free(context);
        return NULL;
    }
    model->context = context;
    return model;
}

void dw_close(dw_model * model) {
    if (model == NULL) return;
    whisper_free(model->context);
    free(model);
}

char * dw_transcribe(dw_model * model, const float * samples, int count, const char * language, int audio_ctx) {
    if (model == NULL || samples == NULL || count <= 0) return NULL;
    // As measured: greedy with whisper's temperature fallback, no timestamps, no carried context.
    struct whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language         = language;
    params.translate        = false;
    params.no_context       = true;
    params.no_timestamps    = true;
    params.print_progress   = false;
    params.print_realtime   = false;
    params.print_timestamps = false;
    params.print_special    = false;
    params.suppress_blank   = true;
    params.audio_ctx        = audio_ctx;
    params.n_threads        = 4;
    if (whisper_full(model->context, params, samples, count) != 0) return NULL;

    const int segments = whisper_full_n_segments(model->context);
    size_t    length   = 0;
    for (int i = 0; i < segments; ++i) length += strlen(whisper_full_get_segment_text(model->context, i));
    char * text = malloc(length + 1);
    if (text == NULL) return NULL;
    text[0] = '\0';
    for (int i = 0; i < segments; ++i) strcat(text, whisper_full_get_segment_text(model->context, i));
    return text;
}

void dw_free_text(char * text) {
    free(text);
}
