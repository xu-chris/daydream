// What Daydream needs from whisper.cpp, and nothing else.
//
// whisper.cpp is built into its own framework with these four functions as the only symbols it
// exports (Scripts/build-whisper.sh). Its copy of ggml stays inside it, so it can't clash with
// the one transcribe.cpp brings, and no ggml header reaches Swift.
#ifndef DAYDREAM_WHISPER_H
#define DAYDREAM_WHISPER_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct dw_model dw_model;

/// Loads a Whisper model (a ggml `.bin` file) onto the GPU. NULL when it can't be loaded.
dw_model * dw_open(const char * path);

void dw_close(dw_model * model);

/// Transcribes 16 kHz mono audio in one piece. `language` is a code such as "de"; `audio_ctx`
/// sizes the encoder's window, 50 per second of audio (0 = the full 30 s). Returns the text,
/// to be freed with `dw_free_text`, or NULL when it failed.
char * dw_transcribe(dw_model * model, const float * samples, int count, const char * language, int audio_ctx);

void dw_free_text(char * text);

#ifdef __cplusplus
}
#endif

#endif
