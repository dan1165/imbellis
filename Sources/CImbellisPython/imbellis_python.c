#include "imbellis_python.h"
#include "ffmpeg_wrapper.h"

#include <Python.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define IMBELLIS_ERROR_CAP 2048
#define IMBELLIS_EVENT_CAP 16384

static imbellis_emit_fn g_emitter = NULL;
static imbellis_cancel_fn g_cancel_checker = NULL;
static imbellis_js_eval_fn g_js_evaluator = NULL;
static int g_initialized = 0;
static char g_last_error[IMBELLIS_ERROR_CAP] = {0};

static void set_last_error(const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    vsnprintf(g_last_error, sizeof(g_last_error), fmt, args);
    va_end(args);
    g_last_error[sizeof(g_last_error) - 1] = '\0';
}

static void emit_raw(const char *json) {
    if (g_emitter && json) {
        g_emitter(json);
    }
}

// Appends `src` to `dst` with JSON string escaping. Returns bytes written or -1.
static int append_json_escaped(char *dst, size_t cap, size_t pos, const char *src) {
    if (!src) {
        src = "";
    }
    for (const unsigned char *p = (const unsigned char *)src; *p; p++) {
        char tmp[8];
        const char *piece = NULL;
        switch (*p) {
            case '"': piece = "\\\""; break;
            case '\\': piece = "\\\\"; break;
            case '\n': piece = "\\n"; break;
            case '\r': piece = "\\r"; break;
            case '\t': piece = "\\t"; break;
            case '\b': piece = "\\b"; break;
            case '\f': piece = "\\f"; break;
            default:
                if (*p < 0x20) {
                    snprintf(tmp, sizeof(tmp), "\\u%04x", (unsigned int)*p);
                    piece = tmp;
                }
                break;
        }
        if (piece) {
            size_t n = strlen(piece);
            if (pos + n + 1 >= cap) return -1;
            memcpy(dst + pos, piece, n);
            pos += n;
        } else {
            if (pos + 2 >= cap) return -1;
            dst[pos++] = (char)*p;
        }
    }
    if (pos >= cap) return -1;
    dst[pos] = '\0';
    return (int)pos;
}

static void emit_c_error(const char *message) {
    char buffer[4096];
    int pos = (int)strlen("{\"type\":\"error\",\"fatal\":true,\"message\":\"");
    if (pos >= (int)sizeof(buffer)) return;
    memcpy(buffer, "{\"type\":\"error\",\"fatal\":true,\"message\":\"", (size_t)pos);
    int next = append_json_escaped(buffer, sizeof(buffer) - 2, (size_t)pos, message ? message : "Unknown Python error");
    if (next < 0) {
        next = pos;
        buffer[next] = '\0';
    }
    // Close the JSON object.
    size_t len = strlen(buffer);
    if (len + 2 < sizeof(buffer)) {
        buffer[len++] = '"';
        buffer[len++] = '}';
        buffer[len] = '\0';
    }
    emit_raw(buffer);
}

static void emit_python_exception(const char *prefix) {
    PyObject *ptype = NULL, *pvalue = NULL, *ptraceback = NULL;
    PyErr_Fetch(&ptype, &pvalue, &ptraceback);
    PyErr_NormalizeException(&ptype, &pvalue, &ptraceback);

    char message[IMBELLIS_EVENT_CAP];
    message[0] = '\0';
    size_t used = 0;
    if (prefix && *prefix) {
        used = (size_t)snprintf(message, sizeof(message), "%s: ", prefix);
        if (used >= sizeof(message)) used = 0;
    }

    PyObject *traceback_mod = PyImport_ImportModule("traceback");
    PyObject *formatted = NULL;
    if (traceback_mod) {
        formatted = PyObject_CallMethod(traceback_mod, "format_exception", "OOO",
                                        ptype ? ptype : Py_None,
                                        pvalue ? pvalue : Py_None,
                                        ptraceback ? ptraceback : Py_None);
    }
    PyObject *separator = PyUnicode_FromString("");
    PyObject *joined = NULL;
    if (formatted && separator) {
        joined = PyUnicode_Join(separator, formatted);
    }
    if (joined) {
        const char *utf8 = PyUnicode_AsUTF8(joined);
        if (utf8) {
            snprintf(message + used, sizeof(message) - used, "%s", utf8);
        }
    } else if (pvalue) {
        PyObject *str = PyObject_Str(pvalue);
        if (str) {
            const char *utf8 = PyUnicode_AsUTF8(str);
            if (utf8) {
                snprintf(message + used, sizeof(message) - used, "%s", utf8);
            }
            Py_DECREF(str);
        }
    }
    Py_XDECREF(joined);
    Py_XDECREF(separator);
    Py_XDECREF(formatted);
    Py_XDECREF(traceback_mod);
    Py_XDECREF(ptype);
    Py_XDECREF(pvalue);
    Py_XDECREF(ptraceback);
    PyErr_Clear();

    set_last_error("%s", message);
    emit_c_error(message);
}

// ---------------------------------------------------------------------------
// _imbellisbridge built-in module
// ---------------------------------------------------------------------------

static PyObject *bridge_emit(PyObject *self, PyObject *args) {
    (void)self;
    const char *text = NULL;
    if (!PyArg_ParseTuple(args, "s", &text)) {
        return NULL;
    }
    emit_raw(text);
    Py_RETURN_NONE;
}

static PyObject *bridge_should_cancel(PyObject *self, PyObject *args) {
    (void)self;
    (void)args;
    if (g_cancel_checker && g_cancel_checker()) {
        Py_RETURN_TRUE;
    }
    Py_RETURN_FALSE;
}

// _imbellisbridge.request_mode() -> int
// 0 = run normally, 1 = cancel and discard partial files, 2 = pause and keep partial files.
static PyObject *bridge_request_mode(PyObject *self, PyObject *args) {
    (void)self;
    (void)args;
    int mode = g_cancel_checker ? g_cancel_checker() : 0;
    return PyLong_FromLong(mode);
}

// _imbellisbridge.eval_js(script, timeout_ms=10000) -> str
static PyObject *bridge_eval_js(PyObject *self, PyObject *args) {
    (void)self;
    const char *script = NULL;
    double timeout_ms = 10000.0;
    if (!PyArg_ParseTuple(args, "s|d", &script, &timeout_ms)) {
        return NULL;
    }
    if (!g_js_evaluator) {
        PyErr_SetString(PyExc_RuntimeError, "JavaScriptCore evaluator is not available");
        return NULL;
    }
    char *result = NULL;
    Py_BEGIN_ALLOW_THREADS
    result = g_js_evaluator(script, timeout_ms);
    Py_END_ALLOW_THREADS
    if (!result) {
        PyErr_SetString(PyExc_RuntimeError, "JavaScript evaluation failed");
        return NULL;
    }
    PyObject *out = PyUnicode_DecodeUTF8(result, (Py_ssize_t)strlen(result), "replace");
    free(result);
    return out;
}

// _imbellisbridge.ffmpeg(args) -> (returncode, stdout, stderr)
// argv[0] selects the tool (ffmpeg or ffprobe). Runs in-process.
static PyObject *bridge_ffmpeg(PyObject *self, PyObject *args_object) {
    (void)self;
    PyObject *fast = PySequence_Fast(args_object, "ffmpeg args must be a sequence");
    if (!fast) {
        return NULL;
    }
    Py_ssize_t count = PySequence_Fast_GET_SIZE(fast);
    if (count < 1) {
        Py_DECREF(fast);
        PyErr_SetString(PyExc_ValueError, "ffmpeg requires at least a program name");
        return NULL;
    }
    char **argv = (char **)calloc((size_t)count + 1, sizeof(char *));
    if (!argv) {
        Py_DECREF(fast);
        return PyErr_NoMemory();
    }
    for (Py_ssize_t i = 0; i < count; i++) {
        PyObject *item = PySequence_Fast_GET_ITEM(fast, i);
        if (!PyUnicode_Check(item)) {
            PyErr_SetString(PyExc_TypeError, "ffmpeg args must be strings");
            for (Py_ssize_t j = 0; j < i; j++) free(argv[j]);
            free(argv);
            Py_DECREF(fast);
            return NULL;
        }
        const char *utf8 = PyUnicode_AsUTF8(item);
        if (!utf8) {
            for (Py_ssize_t j = 0; j < i; j++) free(argv[j]);
            free(argv);
            Py_DECREF(fast);
            return NULL;
        }
        argv[i] = strdup(utf8);
        if (!argv[i]) {
            for (Py_ssize_t j = 0; j < i; j++) free(argv[j]);
            free(argv);
            Py_DECREF(fast);
            return PyErr_NoMemory();
        }
    }
    Py_DECREF(fast);

    const char *program = strrchr(argv[0], '/');
    program = program ? program + 1 : argv[0];
    int is_probe = strstr(program, "ffprobe") != NULL;

    const size_t stdout_cap = 2 * 1024 * 1024;
    const size_t stderr_cap = 512 * 1024;
    char *stdout_buf = (char *)malloc(stdout_cap);
    char *stderr_buf = (char *)malloc(stderr_cap);
    if (!stdout_buf || !stderr_buf) {
        free(stdout_buf);
        free(stderr_buf);
        for (Py_ssize_t i = 0; i < count; i++) free(argv[i]);
        free(argv);
        return PyErr_NoMemory();
    }
    stdout_buf[0] = '\0';
    stderr_buf[0] = '\0';

    int exit_code = -1;
    Py_BEGIN_ALLOW_THREADS
    if (is_probe) {
        exit_code = ffprobe_execute_with_output((int)count, argv, stdout_buf, stdout_cap, stderr_buf, stderr_cap);
    } else {
        exit_code = ffmpeg_execute_with_output((int)count, argv, stdout_buf, stdout_cap, stderr_buf, stderr_cap);
    }
    Py_END_ALLOW_THREADS

    for (Py_ssize_t i = 0; i < count; i++) free(argv[i]);
    free(argv);

    PyObject *out_str = PyUnicode_DecodeUTF8(stdout_buf, (Py_ssize_t)strlen(stdout_buf), "replace");
    PyObject *err_str = PyUnicode_DecodeUTF8(stderr_buf, (Py_ssize_t)strlen(stderr_buf), "replace");
    free(stdout_buf);
    free(stderr_buf);
    if (!out_str || !err_str) {
        Py_XDECREF(out_str);
        Py_XDECREF(err_str);
        return NULL;
    }
    PyObject *result = Py_BuildValue("(iNN)", exit_code, out_str, err_str);
    return result;
}

static PyMethodDef bridge_methods[] = {
    {"emit", bridge_emit, METH_VARARGS, "Emit one JSON event to Swift."},
    {"should_cancel", bridge_should_cancel, METH_NOARGS, "Return True when the active job was cancelled or paused."},
    {"request_mode", bridge_request_mode, METH_NOARGS, "Return 0 (run), 1 (cancel), or 2 (pause) for the active job."},
    {"eval_js", bridge_eval_js, METH_VARARGS, "Evaluate JavaScript in-process (JavaScriptCore)."},
    {"ffmpeg", bridge_ffmpeg, METH_O, "Run ffmpeg/ffprobe in-process; returns (rc, stdout, stderr)."},
    {NULL, NULL, 0, NULL},
};

static struct PyModuleDef bridge_module = {
    PyModuleDef_HEAD_INIT,
    "_imbellisbridge",
    "Imbellis iOS bridge between embedded Python and Swift.",
    -1,
    bridge_methods,
    NULL,
    NULL,
    NULL,
    NULL,
};

static PyObject *PyInit__imbellisbridge(void) {
    return PyModule_Create(&bridge_module);
}

// ---------------------------------------------------------------------------
// Public C API
// ---------------------------------------------------------------------------

void imbellis_python_set_emitter(imbellis_emit_fn emitter) {
    g_emitter = emitter;
}

void imbellis_python_set_cancel_checker(imbellis_cancel_fn checker) {
    g_cancel_checker = checker;
}

void imbellis_python_set_js_evaluator(imbellis_js_eval_fn evaluator) {
    g_js_evaluator = evaluator;
}

void imbellis_python_cancel_active(void) {
    ffmpeg_request_cancel();
}

int imbellis_python_is_initialized(void) {
    return g_initialized;
}

const char *imbellis_python_last_error(void) {
    return g_last_error;
}

static int append_sys_path(const char *path) {
    if (!path || !*path) return 0;
    PyObject *sys_path = PySys_GetObject("path"); // borrowed reference
    if (!sys_path) return -1;
    PyObject *entry = PyUnicode_DecodeFSDefault(path);
    if (!entry) return -1;
    int rc = PyList_Insert(sys_path, 0, entry);
    Py_DECREF(entry);
    return rc;
}

int imbellis_python_init(const char *resource_path,
                     const char *home_path,
                     const char *host_path,
                     const char *ytdlp_path,
                     const char *certs_path,
                     const char *executable_path,
                     const char *app_version) {
    (void)resource_path;
    (void)app_version;
    if (g_initialized) return 0;
    g_last_error[0] = '\0';

    // Embedded OpenSSL has no system trust store; point it at the bundled PEM file.
    if (certs_path && *certs_path) {
        setenv("SSL_CERT_FILE", certs_path, 1);
    }
    setenv("NO_COLOR", "1", 1);
    setenv("PYTHON_COLORS", "0", 1);
    setenv("PYTHONDONTWRITEBYTECODE", "1", 1);
    setenv("PYTHONUTF8", "1", 1);
    // Keep yt-dlp caches inside the app's writable temp area, not the read-only bundle.
    const char *tmpdir = getenv("TMPDIR");
    if (tmpdir && *tmpdir) {
        setenv("XDG_CACHE_HOME", tmpdir, 1);
    }

    if (PyImport_AppendInittab("_imbellisbridge", PyInit__imbellisbridge) == -1) {
        set_last_error("Could not register the _imbellisbridge built-in module.");
        return -10;
    }

    PyStatus status;
    PyPreConfig preconfig;
    PyConfig config;

    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        set_last_error("Python pre-initialization failed: %s", status.err_msg ? status.err_msg : "unknown error");
        return -11;
    }

    PyConfig_InitIsolatedConfig(&config);
    config.write_bytecode = 0;
    config.install_signal_handlers = 0;
    config.parse_argv = 0;
    config.buffered_stdio = 0;
    config.isolated = 1;
    config.use_environment = 0;
    config.user_site_directory = 0;

    if (home_path && *home_path) {
        status = PyConfig_SetBytesString(&config, &config.home, home_path);
        if (PyStatus_Exception(status)) {
            set_last_error("Could not set Python home: %s", status.err_msg ? status.err_msg : "unknown error");
            PyConfig_Clear(&config);
            return -12;
        }
    }
    if (executable_path && *executable_path) {
        status = PyConfig_SetBytesString(&config, &config.executable, executable_path);
        if (PyStatus_Exception(status)) {
            set_last_error("Could not set Python executable: %s", status.err_msg ? status.err_msg : "unknown error");
            PyConfig_Clear(&config);
            return -13;
        }
    }

    status = PyConfig_Read(&config);
    if (PyStatus_Exception(status)) {
        set_last_error("Could not read Python configuration: %s", status.err_msg ? status.err_msg : "unknown error");
        PyConfig_Clear(&config);
        return -14;
    }

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        set_last_error("Could not initialize Python: %s", status.err_msg ? status.err_msg : "unknown error");
        return -15;
    }

    if (append_sys_path(host_path) != 0) {
        set_last_error("Could not add the Imbellis host directory to sys.path.");
        PyErr_Clear();
        return -16;
    }
    // The bundled archive is the fallback; requests carry the active archive path and
    // imbellis_host moves it to the front of sys.path before importing yt_dlp.
    if (append_sys_path(ytdlp_path) != 0) {
        set_last_error("Could not add yt-dlp to sys.path.");
        PyErr_Clear();
        return -17;
    }

    // Release the GIL so worker threads can acquire it with PyGILState_Ensure().
    PyEval_SaveThread();
    g_initialized = 1;
    return 0;
}

int imbellis_python_run(const char *request_json) {
    if (!g_initialized) {
        set_last_error("The embedded Python runtime is not initialized.");
        return -1;
    }
    if (!request_json) {
        set_last_error("No request was provided.");
        return -2;
    }

    PyGILState_STATE gil = PyGILState_Ensure();

    PyObject *module = PyImport_ImportModule("imbellis_host");
    if (!module) {
        emit_python_exception("Could not import imbellis_host");
        PyGILState_Release(gil);
        return -3;
    }

    PyObject *func = PyObject_GetAttrString(module, "handle");
    PyObject *arg = PyUnicode_FromString(request_json);
    PyObject *result = NULL;
    if (func && arg && PyCallable_Check(func)) {
        result = PyObject_CallOneArg(func, arg);
    }
    if (!result) {
        if (!PyErr_Occurred()) {
            set_last_error("imbellis_host.handle is not callable.");
            emit_c_error("imbellis_host.handle is not callable.");
        } else {
            emit_python_exception("Unhandled Python host failure");
        }
        Py_XDECREF(func);
        Py_XDECREF(arg);
        Py_DECREF(module);
        PyGILState_Release(gil);
        return -4;
    }

    Py_DECREF(result);
    Py_DECREF(func);
    Py_DECREF(arg);
    Py_DECREF(module);
    PyGILState_Release(gil);
    return 0;
}
