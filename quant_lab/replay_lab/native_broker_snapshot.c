/* CPython-only, opt-in accelerator for Pine's ordinary immutable ledger memo.
 * This module neither executes orders nor publishes or edits a broker state.
 */
#define PY_SSIZE_T_CLEAN
#include <Python.h>

#define ROW_CACHE_LIMIT 4096
#define CACHE_NAME "_tl_broker_snapshot._row_memo"

typedef struct {
    PyObject *fills, *closed, *row_memo;
    PyObject *fill_type, *closed_type, *decimal_type;
} RowMemo;

static void free_cache(PyObject *capsule) {
    RowMemo *c = PyCapsule_GetPointer(capsule, CACHE_NAME);
    if (c == NULL) {
        PyErr_WriteUnraisable(capsule);
        return;
    }
    Py_DECREF(c->fills);
    Py_DECREF(c->closed);
    Py_DECREF(c->row_memo);
    Py_DECREF(c->fill_type);
    Py_DECREF(c->closed_type);
    Py_DECREF(c->decimal_type);
    PyMem_Free(c);
}

static PyObject *make_cache(PyObject *fills, PyObject *closed, PyObject *row_memo,
                            PyObject *fill_type, PyObject *closed_type,
                            PyObject *decimal_type) {
    PyObject *a = PyList_AsTuple(fills);
    if (a == NULL)
        return NULL;
    PyObject *b = PyList_AsTuple(closed);
    if (b == NULL) {
        Py_DECREF(a);
        return NULL;
    }
    RowMemo *c = PyMem_Malloc(sizeof(*c));
    if (c == NULL) {
        Py_DECREF(a);
        Py_DECREF(b);
        return PyErr_NoMemory();
    }
    PyObject *capsule = PyCapsule_New(c, CACHE_NAME, free_cache);
    if (capsule == NULL) {
        Py_DECREF(a);
        Py_DECREF(b);
        PyMem_Free(c);
        return NULL;
    }
    *c = (RowMemo){a, b, Py_NewRef(row_memo), Py_NewRef(fill_type),
                   Py_NewRef(closed_type), Py_NewRef(decimal_type)};
    return capsule;
}

static int has_plain_row_dict(PyTypeObject *kind, PyObject *name) {
    if (kind->tp_getattro != PyObject_GenericGetAttr)
        return 0;
    PyObject *descr = PyDict_GetItemWithError(kind->tp_dict, name);
    return descr != NULL && Py_IS_TYPE(descr, &PyGetSetDescr_Type) &&
        PyDescr_TYPE(descr) == kind;
}

static int prefix_matches(PyObject *ledger, PyObject *prefix) {
    const Py_ssize_t count = PyTuple_GET_SIZE(prefix);
    if (PyList_GET_SIZE(ledger) < count)
        return 0;
    for (Py_ssize_t i = 0; i < count; i++)
        if (PyList_GET_ITEM(ledger, i) != PyTuple_GET_ITEM(prefix, i))
            return 0;
    return 1;
}

/* Return -1 for an exception, 0 for a value requiring the Python fallback,
 * or 1 when this ledger was appended to the local memo. */
static int add_rows(PyObject *memo, PyObject *ledger, PyTypeObject *row_type,
                    PyTypeObject *decimal_type, PyObject *state_name,
                    Py_ssize_t prefix_count, Py_ssize_t expected_count) {
    if (!PyList_CheckExact(ledger))
        return 0;
    const Py_ssize_t size = PyList_GET_SIZE(ledger);
    if (expected_count >= 0 && size != expected_count)
        return 0;
    /* Read owned row references. Exact broker classes never mutate their
     * ledgers here; if a Python host changes one from an attribute hook,
     * reject this experiment before using the result. */
    for (Py_ssize_t i = 0; i < size; i++) {
        if (PyList_GET_SIZE(ledger) != size)
            return 0;
        PyObject *row = PyList_GET_ITEM(ledger, i);
        if (Py_TYPE(row) != row_type)
            return 0;
        Py_INCREF(row);
        PyObject *state = PyObject_GetAttr(row, state_name);
        if (state == NULL) {
            Py_DECREF(row);
            if (PyErr_ExceptionMatches(PyExc_AttributeError)) {
                PyErr_Clear();
                return 0;
            }
            return -1;
        }
        if (!PyDict_CheckExact(state) || PyList_GET_SIZE(ledger) != size ||
            PyList_GET_ITEM(ledger, i) != row) {
            Py_DECREF(state);
            Py_DECREF(row);
            return 0;
        }
        PyObject *key, *value;
        Py_ssize_t at = 0;
        while (PyDict_Next(state, &at, &key, &value)) {
            PyTypeObject *kind = Py_TYPE(value);
            if (!PyUnicode_CheckExact(key) ||
                (kind != &PyUnicode_Type && kind != &PyLong_Type &&
                 kind != &PyBool_Type && kind != decimal_type && value != Py_None)) {
                Py_DECREF(state);
                Py_DECREF(row);
                return 0;
            }
        }
        Py_DECREF(state);
        if (i < prefix_count) {
            Py_DECREF(row);
            continue;
        }
        PyObject *identity = PyLong_FromVoidPtr((void *)row);
        int accepted = identity != NULL ? PyDict_SetItem(memo, identity, row) : -1;
        Py_XDECREF(identity);
        Py_DECREF(row);
        if (accepted < 0)
            return -1;
    }
    return 1;
}

static int add_list(PyObject *memo, PyObject *ledger) {
    PyObject *identity = PyLong_FromVoidPtr((void *)ledger);
    if (identity == NULL)
        return -1;
    PyObject *slice = PyList_GetSlice(ledger, 0, PyList_GET_SIZE(ledger));
    int accepted = slice != NULL ? PyDict_SetItem(memo, identity, slice) : -1;
    Py_XDECREF(slice);
    Py_DECREF(identity);
    return accepted == 0 ? 1 : -1;
}

static PyObject *ledger_memo(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *fills, *closed, *fill_type, *closed_type, *decimal_type;
    if (!PyArg_ParseTuple(args, "OOOOO:ledger_memo", &fills, &closed,
                          &fill_type, &closed_type, &decimal_type))
        return NULL;
    if (!PyType_Check(fill_type) || !PyType_Check(closed_type) ||
        !PyType_Check(decimal_type)) {
        PyErr_SetString(PyExc_TypeError, "expected exact broker row type declarations");
        return NULL;
    }
    PyObject *memo = PyDict_New();
    if (memo == NULL)
        return NULL;
    /* Reuse one interned lookup key for every row in both ledgers. Unlike
     * direct struct or dict APIs this still honors Python attribute hooks. */
    PyObject *state_name = PyUnicode_InternFromString("__dict__");
    if (state_name == NULL) {
        Py_DECREF(memo);
        return NULL;
    }
    int ready = add_rows(memo, fills, (PyTypeObject *)fill_type,
                         (PyTypeObject *)decimal_type, state_name, 0, -1);
    if (ready == 1)
        ready = add_list(memo, fills);
    if (ready == 1)
        ready = add_rows(memo, closed, (PyTypeObject *)closed_type,
                         (PyTypeObject *)decimal_type, state_name, 0, -1);
    if (ready == 1)
        ready = add_list(memo, closed);
    Py_DECREF(state_name);
    if (ready == 1)
        return memo;
    Py_DECREF(memo);
    if (ready == 0)
        Py_RETURN_NONE;
    return NULL;
}

/*
 * Reuse only append-only, identical row prefixes. A token retains one
 * bounded prior prefix's immutable rows (never copied list containers or
 * live broker state); no outside code can edit its private dictionary.
 * EVERY row is checked afresh: the token does not certify immutability.
 */
static PyObject *ledger_memo_cached(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *fills, *closed, *ft, *ct, *dt, *previous;
    if (!PyArg_ParseTuple(args, "OOOOOO:ledger_memo_cached", &fills, &closed,
                          &ft, &ct, &dt, &previous))
        return NULL;
    if (!PyType_Check(ft) || !PyType_Check(ct) || !PyType_Check(dt)) {
        PyErr_SetString(PyExc_TypeError, "expected exact broker row type declarations");
        return NULL;
    }
    if (!PyList_CheckExact(fills) || !PyList_CheckExact(closed))
        Py_RETURN_NONE;
    const Py_ssize_t nf = PyList_GET_SIZE(fills), nc = PyList_GET_SIZE(closed);
    if (nf > ROW_CACHE_LIMIT || nc > ROW_CACHE_LIMIT - nf)
        Py_RETURN_NONE;
    RowMemo *old = NULL;
    if (previous != Py_None) {
        old = PyCapsule_GetPointer(previous, CACHE_NAME);
        if (old == NULL)
            return NULL;
        if (old->fill_type != ft || old->closed_type != ct || old->decimal_type != dt ||
            !prefix_matches(fills, old->fills) || !prefix_matches(closed, old->closed))
            old = NULL;
    }
    const Py_ssize_t pf = old == NULL ? 0 : PyTuple_GET_SIZE(old->fills);
    const Py_ssize_t pc = old == NULL ? 0 : PyTuple_GET_SIZE(old->closed);
    const int unchanged = old != NULL && pf == nf && pc == nc;
    /* For unchanged ledgers the dictionary is read-only during validation.
     * Rows are copied into a fresh memo only when handing it to deepcopy. */
    PyObject *rows = (unchanged ? Py_NewRef(old->row_memo) :
                      old != NULL ? PyDict_Copy(old->row_memo) : PyDict_New());
    if (rows == NULL)
        return NULL;
    PyObject *state_name = PyUnicode_InternFromString("__dict__");
    if (state_name == NULL) {
        Py_DECREF(rows);
        return NULL;
    }
    /* A user-defined attribute hook can replace a row already validated
     * or change the other ledger while scanning. Such classes use the
     * uncached route and retain its ordinary attribute lookup behavior. */
    int ready = has_plain_row_dict((PyTypeObject *)ft, state_name) &&
                has_plain_row_dict((PyTypeObject *)ct, state_name);
    if (ready)
        ready = add_rows(rows, fills, (PyTypeObject *)ft, (PyTypeObject *)dt, state_name, pf, nf);
    if (ready == 1)
        ready = add_rows(rows, closed, (PyTypeObject *)ct, (PyTypeObject *)dt, state_name, pc, nc);
    Py_DECREF(state_name);
    if (ready != 1 || PyList_GET_SIZE(fills) != nf || PyList_GET_SIZE(closed) != nc ||
        (old != NULL && (!prefix_matches(fills, old->fills) ||
                         !prefix_matches(closed, old->closed)))) {
        Py_DECREF(rows);
        if (ready < 0 || PyErr_Occurred())
            return NULL;
        Py_RETURN_NONE;
    }
    PyObject *token = unchanged ? Py_NewRef(previous) : make_cache(fills, closed, rows, ft, ct, dt);
    PyObject *memo = token != NULL ? PyDict_Copy(rows) : NULL;
    Py_DECREF(rows);
    if (memo == NULL || add_list(memo, fills) != 1 || add_list(memo, closed) != 1) {
        Py_XDECREF(memo);
        Py_XDECREF(token);
        return NULL;
    }
    PyObject *result = PyTuple_Pack(2, memo, token);
    Py_DECREF(memo);
    Py_DECREF(token);
    return result;
}

static PyMethodDef methods[] = {
    {"ledger_memo", ledger_memo, METH_VARARGS,
     "Return a deepcopy memo or None for a nonstandard ledger."},
    {"ledger_memo_cached", ledger_memo_cached, METH_VARARGS,
     "Memo and private prefix token, or None for the uncached fallback."},
    {NULL, NULL, 0, NULL}
};
static struct PyModuleDef module = {
    PyModuleDef_HEAD_INIT, "_tl_broker_snapshot", NULL, -1, methods,
    NULL, NULL, NULL, NULL
};
PyMODINIT_FUNC PyInit__tl_broker_snapshot(void) { return PyModule_Create(&module); }
