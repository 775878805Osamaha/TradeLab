/* Private offline, Python-backed FFI seam. No device or chart dependencies. */
#if defined(__linux__) && !defined(__ANDROID__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "native.h"

/* Recent GNU/Linux includes libdl in libc. No Android loader policy change. */
#if defined(__linux__) && !defined(__ANDROID__) && defined(__GLIBC_PREREQ)
#if __GLIBC_PREREQ(2,34)
#include <dlfcn.h>
#define TL_PROMOTE_LINKED_PYTHON 1
#endif
#endif

#if defined(TL_ENABLE_HOST_BACKTEST_CONTROL) && (!defined(TL_ENABLE_EMBEDDED_REPLAY) || defined(__ANDROID__))
#error "Backtest control is an isolated embedded host experiment"
#endif

#define TL_MAX_FRAME (16u * 1024u * 1024u)
enum phase { READY, RUNNING, CANCELLED, DONE };
struct tl_job {
    _Atomic int phase;
    _Atomic uint32_t processed;
    uint8_t *output;
#ifdef TL_ENABLE_HOST_BACKTEST_CONTROL
    uint64_t control_token;
    _Atomic int pause_requested;
    _Atomic int pause_observed;
#endif
};
#ifdef TL_ENABLE_HOST_BACKTEST_CONTROL
static _Atomic uint64_t last_control_token;
#endif

static pthread_mutex_t init_lock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic int native_ready;

uint32_t tl_runtime_abi(void) { return 1; }

int tl_runtime_init(const char *home, const char *modules) {
    pthread_mutex_lock(&init_lock);
    int result = TL_OK;
    if (atomic_load(&native_ready))
        goto end;
    if (Py_IsInitialized()) {
        if (home || modules)
            result = TL_INVALID;
        else
            atomic_store(&native_ready, 1);
        goto end;
    }
    if (!home || !modules || home[0] != '/' || modules[0] != '/') {
        result = TL_INVALID;
        goto end;
    }
#ifdef TL_PROMOTE_LINKED_PYTHON
    /* A Dart dlopen is local by default. Shared CPython stdlib extensions
     * may have unresolved Python C ABI symbols without a DT_NEEDED libpython.
     * Promote only the already-linked library that owns our Python function;
     * no environment, editor, provider or caller-supplied loader paths. */
    Dl_info python_symbol;
    if (!dladdr((const void *)Py_IsInitialized, &python_symbol) ||
        !python_symbol.dli_fname) {
        result = TL_RUNTIME;
        goto end;
    }
    void *python_module = dlopen(python_symbol.dli_fname,
                                RTLD_NOLOAD | RTLD_NOW | RTLD_GLOBAL);
    if (!python_module) {
        result = TL_RUNTIME;
        goto end;
    }
    dlclose(python_module);
#endif
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.parse_argv = 0;
    config.install_signal_handlers = 0;
    config.write_bytecode = 0;
    config.site_import = 0;
    PyStatus status = PyConfig_SetBytesString(&config, &config.home, home);
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        result = TL_RUNTIME;
        goto end;
    }
    PyObject *path = PySys_GetObject("path");
    PyObject *package_path = PyUnicode_DecodeFSDefault(modules);
    if (!path || !package_path || PyList_Insert(path, 0, package_path) != 0) {
        PyErr_Clear();
        result = TL_RUNTIME;
    } else {
        atomic_store(&native_ready, 1);
    }
    Py_XDECREF(package_path);
    PyEval_SaveThread();
end:
    pthread_mutex_unlock(&init_lock);
    return result;
}

struct tl_job *tl_job_new(void) {
    struct tl_job *job = malloc(sizeof *job);
    if (job) {
        atomic_init(&job->phase, READY);
        atomic_init(&job->processed, 0);
        job->output = NULL;
#ifdef TL_ENABLE_HOST_BACKTEST_CONTROL
        uint64_t token = atomic_load(&last_control_token);
        while (token != UINT64_MAX &&
               !atomic_compare_exchange_weak(&last_control_token, &token, token + 1)) {}
        job->control_token = token == UINT64_MAX ? 0 : token + 1;
        atomic_init(&job->pause_requested, 0);
        atomic_init(&job->pause_observed, 0);
#endif
    }
    return job;
}

int tl_job_is_running(const struct tl_job *job) {
    return job && atomic_load(&job->phase) == RUNNING;
}

int tl_job_cancel(struct tl_job *job) {
    if (!job) return TL_INVALID;
    int phase = atomic_load(&job->phase);
    while (phase == READY || phase == RUNNING)
        if (atomic_compare_exchange_weak(&job->phase, &phase, CANCELLED)) return TL_OK;
    return phase == CANCELLED ? TL_OK : TL_INVALID;
}

static PyObject *check_cancel(PyObject *capsule, PyObject *unused) {
    (void)unused;
    struct tl_job *job = PyCapsule_GetPointer(capsule, "tradelab.pine.job");
    if (!job) return NULL;
    return PyBool_FromLong(atomic_load(&job->phase) == CANCELLED);
}
static PyMethodDef cancel_def = {"cancelled", check_cancel, METH_NOARGS, NULL};

uint32_t tl_job_processed(const struct tl_job *job) {
    if (!job || atomic_load(&job->phase) != RUNNING) return 0;
    uint32_t count = atomic_load(&job->processed);
    return atomic_load(&job->phase) == RUNNING ? count : 0;
}

#ifdef TL_ENABLE_HOST_BACKTEST_CONTROL
uint64_t tl_job_backtest_control_token(const struct tl_job *job) {
    return tl_job_processed(job) > 0 ? job->control_token : 0;
}

int tl_job_set_backtest_paused(struct tl_job *job, uint64_t token, int paused) {
    if (!token || (paused != 0 && paused != 1) ||
        tl_job_backtest_control_token(job) != token) return TL_INVALID;
    atomic_store(&job->pause_requested, paused);
    int phase = atomic_load(&job->phase);
    return phase == RUNNING ? TL_OK : phase == CANCELLED ? TL_CANCELLED : TL_INVALID;
}

int tl_job_backtest_pause_state(const struct tl_job *job, uint64_t token) {
    if (!token || tl_job_backtest_control_token(job) != token) return 0;
    int requested = atomic_load(&job->pause_requested);
    int observed = atomic_load(&job->pause_observed);
    if (atomic_load(&job->phase) != RUNNING) return 0;
    return requested ? (observed ? 3 : 2) : (observed ? 4 : 1);
}

static PyObject *check_pause(PyObject *capsule, PyObject *unused) {
    (void)unused;
    struct tl_job *job = PyCapsule_GetPointer(capsule, "tradelab.pine.job");
    if (!job) return NULL;
    int requested = atomic_load(&job->phase) == RUNNING &&
                    atomic_load(&job->pause_requested);
    atomic_store(&job->pause_observed, requested);
    return PyBool_FromLong(requested);
}
static PyMethodDef pause_def = {"pause_requested", check_pause, METH_NOARGS, NULL};
#endif

static PyObject *record_progress(PyObject *capsule, PyObject *report) {
    struct tl_job *job = PyCapsule_GetPointer(capsule, "tradelab.pine.job");
    if (!job) return NULL;
    if (!PyDict_CheckExact(report) || atomic_load(&job->phase) != RUNNING) Py_RETURN_NONE;
    PyObject *event = PyDict_GetItemString(report, "event");
    PyObject *processed = PyDict_GetItemString(report, "processed");
    if (!event || !PyUnicode_CheckExact(event) ||
        PyUnicode_CompareWithASCIIString(event, "backtest_progress") != 0 ||
        !processed || !PyLong_CheckExact(processed)) Py_RETURN_NONE;
    const unsigned long count = PyLong_AsUnsignedLong(processed);
    if (PyErr_Occurred()) return NULL;
    // The publisher is the single native job; Dart only polls this value.
    if (count <= UINT32_MAX && count > atomic_load(&job->processed))
        atomic_store(&job->processed, (uint32_t)count);
    Py_RETURN_NONE;
}
static PyMethodDef progress_def = {"progress", record_progress, METH_O, NULL};

struct tl_replay {
    PyObject *protocol;
    pthread_mutex_t lock;
};

#ifdef TL_ENABLE_EMBEDDED_REPLAY
struct tl_replay *tl_replay_new(void) {
    if (!atomic_load(&native_ready)) return NULL;
    struct tl_replay *replay = calloc(1, sizeof *replay);
    if (replay && pthread_mutex_init(&replay->lock, NULL)) {
        free(replay);
        return NULL;
    }
    return replay;
}

void tl_replay_free(struct tl_replay *replay) {
    if (!replay) return;
    pthread_mutex_lock(&replay->lock);
    PyGILState_STATE state = PyGILState_Ensure();
    Py_XDECREF(replay->protocol);
    PyGILState_Release(state);
    pthread_mutex_unlock(&replay->lock);
    pthread_mutex_destroy(&replay->lock);
    free(replay);
}

#endif

static int job_run(struct tl_replay *replay, struct tl_job *job,
                   const uint8_t *request, size_t size,
                   const uint8_t **output, size_t *output_size) {
    if (!output || !output_size) return TL_INVALID;
    *output = NULL;
    *output_size = 0;
    if (!job || !request || size == 0 || size > TL_MAX_FRAME) return TL_INVALID;
    if (!atomic_load(&native_ready)) return TL_RUNTIME;
    int expected = READY;
    if (!atomic_compare_exchange_strong(&job->phase, &expected, RUNNING))
        return expected == CANCELLED ? TL_CANCELLED : TL_INVALID;

    int rc = replay ? TL_REPLAY_NATIVE_IMPORT : TL_RUNTIME;
    uint8_t *buffer = NULL;
    Py_ssize_t count = 0;
    PyGILState_STATE state = PyGILState_Ensure();
    PyObject *module = PyImport_ImportModule("runtime_probe.native_wire");
    if (module && replay && !replay->protocol) {
        PyObject *create = PyObject_GetAttrString(module, "new_replay_checked");
        PyObject *bootstrap = create ? PyObject_CallNoArgs(create) : NULL;
        if (bootstrap && PyTuple_CheckExact(bootstrap) &&
            PyTuple_Size(bootstrap) == 2) {
            PyObject *protocol = PyTuple_GetItem(bootstrap, 0);
            PyObject *status = PyTuple_GetItem(bootstrap, 1);
            if (PyLong_CheckExact(status)) {
                long code = PyLong_AsLong(status);
                if (code == TL_OK && protocol != Py_None) {
                    replay->protocol = Py_NewRef(protocol);
                } else if (protocol == Py_None &&
                           (code == TL_REPLAY_NATIVE_IMPORT ||
                            code == TL_REPLAY_PRIVATE_DIRECTORY ||
                            code == TL_REPLAY_STORE)) {
                    rc = (int)code;
                }
            }
        }
        Py_XDECREF(bootstrap);
        Py_XDECREF(create);
    }
    if (replay && replay->protocol) rc = TL_REPLAY_DISPATCH;
    PyObject *run = module && (!replay || replay->protocol)
        ? PyObject_GetAttrString(module, replay ? "handle_replay" : "handle") : NULL;
    PyObject *data = run ? PyBytes_FromStringAndSize((const char *)request, (Py_ssize_t)size) : NULL;
    PyObject *capsule = data ? PyCapsule_New(job, "tradelab.pine.job", NULL) : NULL;
    PyObject *poll = capsule ? PyCFunction_New(&cancel_def, capsule) : NULL;
    PyObject *progress = replay && capsule ? PyCFunction_New(&progress_def, capsule) : NULL;
#ifdef TL_ENABLE_HOST_BACKTEST_CONTROL
    PyObject *pause = progress ? PyCFunction_New(&pause_def, capsule) : NULL;
    PyObject *reply = poll ? (replay
        ? (pause ? PyObject_CallFunctionObjArgs(run, replay->protocol, data, poll, progress, pause, NULL) : NULL)
        : PyObject_CallFunctionObjArgs(run, data, poll, NULL)) : NULL;
    Py_XDECREF(pause);
#else
    PyObject *reply = poll ? (replay
        ? (progress ? PyObject_CallFunctionObjArgs(run, replay->protocol, data, poll, progress, NULL) : NULL)
        : PyObject_CallFunctionObjArgs(run, data, poll, NULL)) : NULL;
#endif
    char *bytes = NULL;
    if (reply && !PyBytes_AsStringAndSize(reply, &bytes, &count) && count > 0 && count <= TL_MAX_FRAME) {
        buffer = malloc((size_t)count);
        if (buffer) {
            memcpy(buffer, bytes, (size_t)count);
            rc = TL_OK;
        } else {
            rc = TL_NOMEM;
        }
    }
    if (PyErr_Occurred()) PyErr_Clear();
    Py_XDECREF(reply);
    Py_XDECREF(progress);
    Py_XDECREF(poll);
    Py_XDECREF(capsule);
    Py_XDECREF(data);
    Py_XDECREF(run);
    Py_XDECREF(module);
    PyGILState_Release(state);

    /* Cancellation wins if it linearizes before publishing a completed job. */
    expected = RUNNING;
    if (!atomic_compare_exchange_strong(&job->phase, &expected, DONE)) {
        free(buffer);
        return TL_CANCELLED;
    }
    if (rc != TL_OK) {
        free(buffer);
        return rc;
    }
    job->output = buffer;
    *output = buffer;
    *output_size = (size_t)count;
    return TL_OK;
}

int tl_job_run(struct tl_job *job, const uint8_t *request, size_t size,
               const uint8_t **output, size_t *output_size) {
    return job_run(NULL, job, request, size, output, output_size);
}

#ifdef TL_ENABLE_EMBEDDED_REPLAY
int tl_replay_run(struct tl_replay *replay, struct tl_job *job,
                  const uint8_t *request, size_t size,
                  const uint8_t **output, size_t *output_size) {
    if (!output || !output_size) return TL_INVALID;
    *output = NULL;
    *output_size = 0;
    if (!replay || pthread_mutex_trylock(&replay->lock)) return TL_INVALID;
    int result = job_run(replay, job, request, size, output, output_size);
    pthread_mutex_unlock(&replay->lock);
    return result;
}

#endif

void tl_job_free(struct tl_job *job) {
    if (job) {
        free(job->output);
        free(job);
    }
}
