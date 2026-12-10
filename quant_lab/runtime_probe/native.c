/* Private offline, Python-backed FFI seam. No device or chart dependencies. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "native.h"

#define TL_MAX_FRAME (16u * 1024u * 1024u)
enum phase { READY, RUNNING, CANCELLED, DONE };
struct tl_job { _Atomic int phase; uint8_t *output; };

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
        job->output = NULL;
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

int tl_job_run(struct tl_job *job, const uint8_t *request, size_t size,
               const uint8_t **output, size_t *output_size) {
    if (!output || !output_size) return TL_INVALID;
    *output = NULL;
    *output_size = 0;
    if (!job || !request || size == 0 || size > TL_MAX_FRAME) return TL_INVALID;
    if (!atomic_load(&native_ready)) return TL_RUNTIME;
    int expected = READY;
    if (!atomic_compare_exchange_strong(&job->phase, &expected, RUNNING))
        return expected == CANCELLED ? TL_CANCELLED : TL_INVALID;

    int rc = TL_RUNTIME;
    uint8_t *buffer = NULL;
    Py_ssize_t count = 0;
    PyGILState_STATE state = PyGILState_Ensure();
    PyObject *module = PyImport_ImportModule("runtime_probe.native_wire");
    PyObject *run = module ? PyObject_GetAttrString(module, "handle") : NULL;
    PyObject *data = run ? PyBytes_FromStringAndSize((const char *)request, (Py_ssize_t)size) : NULL;
    PyObject *capsule = data ? PyCapsule_New(job, "tradelab.pine.job", NULL) : NULL;
    PyObject *poll = capsule ? PyCFunction_New(&cancel_def, capsule) : NULL;
    PyObject *reply = poll ? PyObject_CallFunctionObjArgs(run, data, poll, NULL) : NULL;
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

void tl_job_free(struct tl_job *job) {
    if (job) {
        free(job->output);
        free(job);
    }
}
