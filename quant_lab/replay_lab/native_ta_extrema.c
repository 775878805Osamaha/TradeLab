/* CPython-only bounded reducer. No runtime state, input coercion, or I/O. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <math.h>

static PyObject *recent_extrema(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *window, *window_type;
    Py_ssize_t length;
    int high, report_offset;
    if (!PyArg_ParseTuple(args, "OOnpp:recent_extrema", &window,
                          &window_type, &length, &high, &report_offset))
        return NULL;
    if (!PyType_Check(window_type) || !Py_IS_TYPE(window, (PyTypeObject *)window_type)
            || length < 1 || length > 10000)
        Py_RETURN_NOTIMPLEMENTED;
    PyObject *iterator = PyObject_CallOneArg((PyObject *)&PyReversed_Type, window);
    if (iterator == NULL)
        return NULL;
    PyObject *best = NULL;
    Py_ssize_t best_offset = 0;
    for (Py_ssize_t offset = 0; offset < length; offset++) {
        PyObject *value = PyIter_Next(iterator);
        if (value == NULL) {
            if (PyErr_Occurred())
                goto error;
            break;
        }
        if (value == Py_None) {
            Py_DECREF(value);
            continue;
        }
        if ((!PyLong_CheckExact(value) && !PyFloat_CheckExact(value)) ||
            (PyFloat_CheckExact(value) && !isfinite(PyFloat_AS_DOUBLE(value)))) {
            Py_DECREF(value);
            Py_XDECREF(best);
            Py_DECREF(iterator);
            Py_RETURN_NOTIMPLEMENTED;
        }
        int better = 1;
        if (best != NULL) {
            /* A pair of exact finite doubles has the same ordering as
             * CPython float objects. Mixed/large integers must use its
             * comparison protocol: casting to double loses precision. */
            if (PyFloat_CheckExact(value) && PyFloat_CheckExact(best)) {
                const double a = PyFloat_AS_DOUBLE(value), b = PyFloat_AS_DOUBLE(best);
                better = high ? a > b : a < b;
            } else {
                better = PyObject_RichCompareBool(value, best, high ? Py_GT : Py_LT);
            }
        }
        if (better < 0) {
            Py_DECREF(value);
            goto error;
        }
        if (better) {
            Py_XDECREF(best);
            best = value;
            best_offset = offset;
        } else {
            Py_DECREF(value);
        }
    }
    Py_DECREF(iterator);
    if (best == NULL)
        Py_RETURN_NONE;
    if (!report_offset)
        return best;
    Py_DECREF(best);
    return PyLong_FromSsize_t(-best_offset);

error:
    Py_DECREF(iterator);
    Py_XDECREF(best);
    return NULL;
}

static PyMethodDef methods[] = {
    {"recent_extrema", recent_extrema, METH_VARARGS,
     "Reduce a bounded window, preferring the newest tied scalar."},
    {NULL, NULL, 0, NULL}
};
static struct PyModuleDef module = {
    PyModuleDef_HEAD_INIT, "_tl_ta_extrema", NULL, -1, methods,
    NULL, NULL, NULL, NULL
};
PyMODINIT_FUNC PyInit__tl_ta_extrema(void) { return PyModule_Create(&module); }
