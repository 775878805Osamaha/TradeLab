#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <jni.h>
#include <stdio.h>
#include <fcntl.h>
#include <sys/resource.h>
#include <unistd.h>

/* The dedicated worker process admits one claim and invokes both entrypoints
 * on the same thread. A failed bootstrap retires the entire process. */
static PyObject *scope;
static PyObject *run;

static int one_path(PyConfig *config, const char *text) {
    wchar_t *wide = Py_DecodeLocale(text, NULL);
    if (!wide) return 0;
    PyStatus status = PyWideStringList_Append(&config->module_search_paths, wide);
    PyMem_RawFree(wide);
    return !PyStatus_Exception(status);
}

/* CPython can dump sys.path itself when importing its initial codec fails.
 * Suppress just that boot diagnostic in this dedicated process, then emit
 * our fixed stage code through the normal worker channel. */
static int initialize_quietly(PyConfig *config) {
    const int saved = dup(STDERR_FILENO);
    if (saved < 0) return 0;
    const int sink = open("/dev/null", O_WRONLY);
    if (sink < 0) {
        close(saved);
        return 0;
    }
    fflush(stderr);
    const int redirected = dup2(sink, STDERR_FILENO);
    close(sink);
    if (redirected < 0) {
        close(saved);
        return 0;
    }
    const PyStatus status = Py_InitializeFromConfig(config);
    fflush(stderr);
    const int restored = dup2(saved, STDERR_FILENO);
    close(saved);
    return restored >= 0 && !PyStatus_Exception(status);
}

/* Fixed codes only: 1 config, 2 CPython init, 3 bridge import,
 * 4 private workspace/authentication setup. No Python errors cross JNI. */
static int bootstrap(JNIEnv *env, jstring home, jstring modules, jstring state,
                     jint inbound, jint outbound, int research) {
    // Android gives the service an independent process. Bound cumulative CPU
    // there, not the UI or Replay processes. Respect stricter inherited limits.
    if (research) {
        struct rlimit limit;
        if (getrlimit(RLIMIT_CPU, &limit)) return 1;
        if (limit.rlim_max > 120) limit.rlim_max = 120;
        if (limit.rlim_cur > limit.rlim_max) limit.rlim_cur = limit.rlim_max;
        if (setrlimit(RLIMIT_CPU, &limit)) return 1;
    }
    const char *h = (*env)->GetStringUTFChars(env, home, NULL);
    const char *m = (*env)->ExceptionCheck(env) ? NULL : (*env)->GetStringUTFChars(env, modules, NULL);
    const char *s = (*env)->ExceptionCheck(env) ? NULL : (*env)->GetStringUTFChars(env, state, NULL);
    int rc = 1;
    if (h && m && s && !Py_IsInitialized()) {
        PyConfig cfg;
        PyConfig_InitIsolatedConfig(&cfg);
        cfg.parse_argv = 0;
        cfg.install_signal_handlers = 0;
        cfg.write_bytecode = 0;
        cfg.site_import = 0;
        cfg.module_search_paths_set = 1;
        char stdlib[4096], native[4096], synthetic[4096];
        int a = snprintf(stdlib, sizeof(stdlib), "%s/lib/python3.14", h);
        int b = snprintf(native, sizeof(native), "%s/lib/python3.14/lib-dynload", h);
        int c = snprintf(synthetic, sizeof(synthetic), "%s/full_replay_runtime", m);
        int configured = a > 0 && a < (int)sizeof(stdlib)
            && b > 0 && b < (int)sizeof(native) && c > 0 && c < (int)sizeof(synthetic)
            && !PyStatus_Exception(PyConfig_SetBytesString(&cfg, &cfg.home, h))
            && one_path(&cfg, stdlib) && one_path(&cfg, native)
            && (research || one_path(&cfg, synthetic)) && one_path(&cfg, m);
        if (configured) {
            rc = 2; /* interpreter init */
            if (initialize_quietly(&cfg)) {
                rc = 3; /* Python entrypoint import and callable */
                PyObject *module = PyImport_ImportModule(research
                    ? "desk_agent_android" : "replay_lab.full_context_android");
                PyObject *function = module ? PyObject_GetAttrString(module, "prepare_fixed") : NULL;
                if (function && PyCallable_Check(function)) {
                    rc = 4; /* locked private workspace and authenticated scope */
                    scope = PyObject_CallFunction(function, "sii", s, inbound, outbound);
                    run = scope ? PyObject_CallMethod(scope, "__enter__", NULL) : NULL;
                    if (run && PyCallable_Check(run)) rc = 0;
                }
                Py_XDECREF(function);
                Py_XDECREF(module);
                PyErr_Clear();
            }
        }
        PyConfig_Clear(&cfg);
    }
    if (s) (*env)->ReleaseStringUTFChars(env, state, s);
    if (m) (*env)->ReleaseStringUTFChars(env, modules, m);
    if (h) (*env)->ReleaseStringUTFChars(env, home, h);
    return rc;
}

JNIEXPORT jint JNICALL
Java_com_example_tradelab_1flutter_PreviewFullReplayService_bootstrapFixedSynthetic(
        JNIEnv *env, jobject receiver, jstring home, jstring modules, jstring state,
        jint inbound, jint outbound) {
    (void)receiver;
    return bootstrap(env, home, modules, state, inbound, outbound, 0);
}

JNIEXPORT jint JNICALL
Java_com_example_tradelab_1flutter_PreviewFullReplayService_bootstrapResearch(
        JNIEnv *env, jobject receiver, jstring home, jstring modules, jstring state,
        jint inbound, jint outbound) {
    (void)receiver;
    return bootstrap(env, home, modules, state, inbound, outbound, 1);
}

JNIEXPORT jint JNICALL
Java_com_example_tradelab_1flutter_PreviewFullReplayService_runFixedSynthetic(
        JNIEnv *env, jobject receiver, jboolean admitted) {
    (void)env;
    (void)receiver;
    if (!scope || !run) return 1;
    PyObject *result = admitted ? PyObject_CallNoArgs(run) : NULL;
    const int ran = !admitted || result != NULL;
    Py_XDECREF(result);
    PyErr_Clear();
    PyObject *closed = PyObject_CallMethod(scope, "__exit__", "OOO", Py_None, Py_None, Py_None);
    const int released = closed != NULL;
    Py_XDECREF(closed);
    Py_CLEAR(run);
    Py_CLEAR(scope);
    PyErr_Clear();
    return !(ran && released);
}
