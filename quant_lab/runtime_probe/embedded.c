/* Host prototype: calls the same Pine worker through CPython's embedding API.
 * Does not compile Pine to C; no Android or app dependencies. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>
int main(int argc, char **argv) {
    PyConfig config;
    PyConfig_InitPythonConfig(&config);
    config.parse_argv = 0;
    PyStatus status = PyConfig_SetBytesArgv(&config, argc, argv);
    if (!PyStatus_Exception(status))
        status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status))
        Py_ExitStatusException(status);

    PyObject *module = PyImport_ImportModule("runtime_probe.worker");
    PyObject *run = module ? PyObject_GetAttrString(module, "main") : NULL;
    PyObject *result = run ? PyObject_CallNoArgs(run) : NULL;
    int code = 1;
    if (result) {
        long computed = PyLong_AsLong(result);
        if (!PyErr_Occurred())
            code = computed == 0 ? 0 : 1;
    }
    if (PyErr_Occurred())
        PyErr_Print();
    Py_XDECREF(result);
    Py_XDECREF(run);
    Py_XDECREF(module);
    if (Py_FinalizeEx() < 0)
        code = 1;
    return code;
}
