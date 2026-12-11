#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <jni.h>
#include <stdio.h>

static int one_path(PyConfig *config, const char *text) {
    wchar_t *wide = Py_DecodeLocale(text, NULL);
    if (!wide) return 0;
    PyStatus status = PyWideStringList_Append(&config->module_search_paths, wide);
    PyMem_RawFree(wide);
    return !PyStatus_Exception(status);
}

JNIEXPORT jint JNICALL
Java_com_example_tradelab_1flutter_PreviewFullReplayService_runFixedSynthetic(
        JNIEnv *env, jobject receiver, jstring home, jstring modules, jstring state,
        jint inbound, jint outbound) {
    (void)receiver;
    const char *h = (*env)->GetStringUTFChars(env, home, NULL);
    const char *m = (*env)->GetStringUTFChars(env, modules, NULL);
    const char *s = (*env)->GetStringUTFChars(env, state, NULL);
    int rc = 1;
    if (h && m && s && !Py_IsInitialized()) {
        PyConfig cfg;
        PyConfig_InitIsolatedConfig(&cfg);
        cfg.install_signal_handlers = 0;
        cfg.write_bytecode = 0;
        cfg.site_import = 0;
        cfg.module_search_paths_set = 1;
        char stdlib[4096], native[4096], synthetic[4096];
        int a = snprintf(stdlib, sizeof(stdlib), "%s/lib/python3.14", h);
        int b = snprintf(native, sizeof(native), "%s/lib/python3.14/lib-dynload", h);
        int c = snprintf(synthetic, sizeof(synthetic), "%s/full_replay_runtime", m);
        if (a > 0 && a < (int)sizeof(stdlib) && b > 0 && b < (int)sizeof(native) &&
            c > 0 && c < (int)sizeof(synthetic) &&
            !PyStatus_Exception(PyConfig_SetBytesString(&cfg, &cfg.home, h)) &&
            one_path(&cfg, stdlib) && one_path(&cfg, native) && one_path(&cfg, synthetic) &&
            one_path(&cfg, m) &&
            !PyStatus_Exception(Py_InitializeFromConfig(&cfg))) {
            PyObject *module = PyImport_ImportModule("replay_lab.full_context_android");
            PyObject *function = module ? PyObject_GetAttrString(module, "run_fixed") : NULL;
            PyObject *result = function ? PyObject_CallFunction(function, "sii", s, inbound, outbound) : NULL;
            rc = result ? 0 : 1;
            Py_XDECREF(result);
            Py_XDECREF(function);
            Py_XDECREF(module);
            // No unredacted Python tracebacks or arguments into logcat.
            PyErr_Clear();
        }
        PyConfig_Clear(&cfg);
    }
    if (s) (*env)->ReleaseStringUTFChars(env, state, s);
    if (m) (*env)->ReleaseStringUTFChars(env, modules, m);
    if (h) (*env)->ReleaseStringUTFChars(env, home, h);
    return rc;
}
