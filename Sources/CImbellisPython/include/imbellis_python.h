#ifndef IMBELLIS_PYTHON_H
#define IMBELLIS_PYTHON_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Receives one UTF-8 JSON event emitted by the Python host.
typedef void (*imbellis_emit_fn)(const char *json_utf8);

/// Returns non-zero when the currently running Python job should stop.
typedef int (*imbellis_cancel_fn)(void);

/// Evaluates a JavaScript script in-process (JavaScriptCore on iOS) and returns
/// a malloc'd UTF-8 result. The caller frees the returned pointer.
typedef char *(*imbellis_js_eval_fn)(const char *script, double timeout_ms);

void imbellis_python_set_emitter(imbellis_emit_fn emitter);
void imbellis_python_set_cancel_checker(imbellis_cancel_fn checker);
void imbellis_python_set_js_evaluator(imbellis_js_eval_fn evaluator);

/// Requests cancellation of an in-process FFmpeg/ffprobe run started by the
/// Python host. Safe to call from any thread.
void imbellis_python_cancel_active(void);

/// Starts the embedded CPython interpreter.
///
/// - resource_path:   app bundle root (contains python/, host/, yt-dlp, cacert.pem)
/// - home_path:       <app>/python
/// - host_path:       <app>/host
/// - ytdlp_path:      archive to place on sys.path (updated zipapp or bundled fallback)
/// - certs_path:      PEM CA bundle
/// - executable_path: main app executable (<app>/Imbellis); extension .fwork paths are
///                    resolved relative to its directory.
///
/// Returns 0 on success, negative on failure (see imbellis_python_last_error()).
int imbellis_python_init(const char *resource_path,
                     const char *home_path,
                     const char *host_path,
                     const char *ytdlp_path,
                     const char *certs_path,
                     const char *executable_path,
                     const char *app_version);

/// Runs `imbellis_host.handle(request_json)` on the calling thread while holding the GIL.
/// Events are delivered synchronously through the emitter callback.
/// Returns 0 when the request was handled (even if the host emitted an error event).
int imbellis_python_run(const char *request_json);

int imbellis_python_is_initialized(void);
const char *imbellis_python_last_error(void);

#ifdef __cplusplus
}
#endif

#endif /* IMBELLIS_PYTHON_H */
