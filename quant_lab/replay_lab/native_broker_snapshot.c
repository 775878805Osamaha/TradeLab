/* CPython-only, opt-in accelerator for Pine's ordinary immutable ledger memo.
 * This module neither executes orders nor publishes or edits a broker state.
 */
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <stdint.h>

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
                    Py_ssize_t prefix_count, Py_ssize_t expected_count, Py_ssize_t begin) {
    if (!PyList_CheckExact(ledger))
        return 0;
    const Py_ssize_t size = PyList_GET_SIZE(ledger);
    if (expected_count >= 0 && size != expected_count)
        return 0;
    /* Read owned row references. Exact broker classes never mutate their
     * ledgers here; if a Python host changes one from an attribute hook,
     * reject this experiment before using the result. */
    for (Py_ssize_t i = begin; i < size; i++) {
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
                         (PyTypeObject *)decimal_type, state_name, 0, -1, 0);
    if (ready == 1)
        ready = add_list(memo, fills);
    if (ready == 1)
        ready = add_rows(memo, closed, (PyTypeObject *)closed_type,
                         (PyTypeObject *)decimal_type, state_name, 0, -1, 0);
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
        ready = add_rows(rows, fills, (PyTypeObject *)ft, (PyTypeObject *)dt, state_name, pf, nf, 0);
    if (ready == 1)
        ready = add_rows(rows, closed, (PyTypeObject *)ct, (PyTypeObject *)dt, state_name, pc, nc, 0);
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

/*
 * Stage50 watched cache. CPython's dictionary watcher invalidates the row
 * memo on mutation. We still check each exact row and dictionary identity:
 * assigning __dict__ does not mutate the previously watched dictionary.
 * Tokens are bounded, retain neither a broker nor mutable working state,
 * and never escape the opt-in isolated benchmark path.
 */
#if PY_VERSION_HEX >= 0x030C0000 && !defined(Py_GIL_DISABLED)
#define WATCH_CACHE_NAME "_tl_broker_snapshot._watched_rows"
static struct PyModuleDef module;

typedef struct {
    uint64_t epoch;
    Py_ssize_t leases;
    int watcher_id;
    uint64_t hits, extensions, full_validations;
} WatchState;

typedef struct {
    PyObject *module;
    PyObject *prefix_token;
    PyObject *dicts;
    uint64_t epoch;
} WatchedRows;

static void bump_watch_epoch(WatchState *watch) {
    if (watch->epoch != UINT64_MAX)
        watch->epoch++;
}

static int invalidate_watch(PyDict_WatchEvent event, PyObject *dict,
                            PyObject *key, PyObject *replacement) {
    (void)event;
    (void)dict;
    (void)key;
    (void)replacement;
    PyObject *owner = PyState_FindModule(&module);
    if (owner != NULL)
        bump_watch_epoch(PyModule_GetState(owner));
    return 0;
}

static void unwatch_dicts(WatchState *watch, PyObject *dicts) {
    for (Py_ssize_t i = 0; i < PyTuple_GET_SIZE(dicts); ++i) {
        PyObject *dict = PyTuple_GET_ITEM(dicts, i);
        if (dict != Py_None && PyDict_Unwatch(watch->watcher_id, dict) < 0)
            PyErr_WriteUnraisable(dict);
    }
}

static void free_watched_rows(PyObject *capsule) {
    WatchedRows *rows = PyCapsule_GetPointer(capsule, WATCH_CACHE_NAME);
    if (rows == NULL) {
        PyErr_WriteUnraisable(capsule);
        return;
    }
    WatchState *watch = PyModule_GetState(rows->module);
    unwatch_dicts(watch, rows->dicts);
    watch->leases = 0;
    if (PyDict_ClearWatcher(watch->watcher_id) < 0)
        PyErr_WriteUnraisable(capsule);
    Py_DECREF(rows->dicts);
    Py_DECREF(rows->prefix_token);
    Py_DECREF(rows->module);
    PyMem_Free(rows);
}

static int verify_prefix(PyObject *ledger, PyObject *rows, PyObject *dicts,
                         Py_ssize_t offset, PyObject *expected_type) {
    const Py_ssize_t n = PyTuple_GET_SIZE(rows);
    if (PyList_GET_SIZE(ledger) < n)
        return 0;
    for (Py_ssize_t i = 0; i < n; ++i) {
        PyObject *row = PyList_GET_ITEM(ledger, i);
        if (row != PyTuple_GET_ITEM(rows, i) || !Py_IS_TYPE(row, (PyTypeObject *)expected_type))
            return 0;
#if PY_VERSION_HEX < 0x030E0000
        /* This is CPython-version-coupled QA; the later ABI uses the public
         * generic getter if the private direct dictionary slot is unavailable. */
        PyObject **slot = _PyObject_GetDictPtr(row);
        if (slot == NULL || *slot != PyTuple_GET_ITEM(dicts, offset + i))
            return 0;
#else
        PyObject *dict = PyObject_GenericGetDict(row, NULL);
        if (dict == NULL)
            return -1;
        int same = dict == PyTuple_GET_ITEM(dicts, offset + i);
        Py_DECREF(dict);
        if (!same)
            return 0;
#endif
    }
    return 1;
}

static PyObject *extend_validation(PyObject *fills, PyObject *closed, RowMemo *old) {
    PyObject *memo = PyDict_Copy(old->row_memo);
    if (memo == NULL)
        return NULL;
    PyObject *name = PyUnicode_InternFromString("__dict__");
    if (name == NULL) {
        Py_DECREF(memo);
        return NULL;
    }
    Py_ssize_t pf = PyTuple_GET_SIZE(old->fills), pc = PyTuple_GET_SIZE(old->closed);
    const int f = add_rows(memo, fills, (PyTypeObject *)old->fill_type,
                           (PyTypeObject *)old->decimal_type, name, pf, -1, pf);
    const int c = f == 1 ? add_rows(memo, closed, (PyTypeObject *)old->closed_type,
                           (PyTypeObject *)old->decimal_type, name, pc, -1, pc) : f;
    Py_DECREF(name);
    if (c != 1) {
        Py_DECREF(memo);
        if (c == 0)
            Py_RETURN_NONE;
        return NULL;
    }
    PyObject *token = make_cache(fills, closed, memo, old->fill_type,
                                 old->closed_type, old->decimal_type);
    PyObject *copy = token == NULL ? NULL : PyDict_Copy(memo);
    Py_DECREF(memo);
    PyObject *result = NULL;
    if (copy != NULL && add_list(copy, fills) == 1 && add_list(copy, closed) == 1)
        result = PyTuple_Pack(2, copy, token);
    Py_XDECREF(copy);
    Py_XDECREF(token);
    return result;
}

static PyObject *ledger_memo_watched(PyObject *self, PyObject *args) {
    PyObject *fills, *closed, *ft, *ct, *dt, *previous;
    if (!PyArg_ParseTuple(args, "OOOOOO:ledger_memo_watched", &fills, &closed,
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
    WatchState *watch = PyModule_GetState(self);
    if (watch == NULL || PyState_FindModule(&module) != self || watch->epoch == UINT64_MAX)
        Py_RETURN_NONE;
    PyObject *state_name = PyUnicode_InternFromString("__dict__");
    if (state_name == NULL)
        return NULL;
    int plain = has_plain_row_dict((PyTypeObject *)ft, state_name) &&
                has_plain_row_dict((PyTypeObject *)ct, state_name);
    Py_DECREF(state_name);
    if (!plain)
        Py_RETURN_NONE;
    WatchedRows *prior = NULL;
    if (previous != Py_None) {
        prior = PyCapsule_GetPointer(previous, WATCH_CACHE_NAME);
        if (prior == NULL)
            return NULL;
    }
    PyObject *validated = NULL;
    Py_ssize_t keep_f = 0, keep_c = 0;
    int extension = 0;
    if (prior != NULL && prior->module == self && prior->epoch == watch->epoch) {
        RowMemo *old = PyCapsule_GetPointer(prior->prefix_token, CACHE_NAME);
        if (old == NULL)
            return NULL;
        if (old->fill_type == ft && old->closed_type == ct && old->decimal_type == dt) {
            const Py_ssize_t pf = PyTuple_GET_SIZE(old->fills), pc = PyTuple_GET_SIZE(old->closed);
            int same = verify_prefix(fills, old->fills, prior->dicts, 0, ft);
            if (same == 1)
                same = verify_prefix(closed, old->closed, prior->dicts, pf, ct);
            if (same < 0)
                return NULL;
            if (same == 1 && prior->epoch == watch->epoch) {
                if (pf == nf && pc == nc) {
                    PyObject *memo = PyDict_Copy(old->row_memo);
                    if (memo == NULL)
                        return NULL;
                    PyObject *result = NULL;
                    if (add_list(memo, fills) == 1 && add_list(memo, closed) == 1)
                        result = PyTuple_Pack(2, memo, previous);
                    Py_DECREF(memo);
                    if (result != NULL && (prior->epoch != watch->epoch ||
                        !prefix_matches(fills, old->fills) || !prefix_matches(closed, old->closed) ||
                        PyList_GET_SIZE(fills) != nf || PyList_GET_SIZE(closed) != nc)) {
                        Py_DECREF(result);
                        Py_RETURN_NONE;
                    }
                    if (result != NULL && watch->hits != UINT64_MAX)
                        watch->hits++;
                    return result;
                }
                validated = extend_validation(fills, closed, old);
                if (validated == NULL || validated == Py_None)
                    return validated;
                keep_f = pf;
                keep_c = pc;
                extension = 1;
            }
        }
    }

    /* Exactly one exclusive lease per interpreter. Other callers stay on
     * the unaccelerated path; no overlapping watch ownership or unbounded
     * retention. Rebuilds update this private lease rather than returning a
     * second lease that can remove the first one's dictionary watches. */
    if ((prior == NULL && watch->leases != 0) ||
        (prior != NULL && prior->module != self))
        Py_RETURN_NONE;
    if (validated == NULL) {
        PyObject *cold_args = PyTuple_Pack(6, fills, closed, ft, ct, dt, Py_None);
        if (cold_args == NULL)
            return NULL;
        validated = ledger_memo_cached(self, cold_args);
        Py_DECREF(cold_args);
        if (validated == NULL || validated == Py_None)
            return validated;
    }
    PyObject *dicts = PyTuple_New(nf + nc);
    if (dicts == NULL) {
        Py_DECREF(validated);
        return NULL;
    }
    for (Py_ssize_t i = 0; i < nf + nc; ++i)
        PyTuple_SET_ITEM(dicts, i, Py_NewRef(Py_None));
    WatchedRows *data = prior;
    PyObject *cap;
    if (prior != NULL) {
        data->epoch = 0;  /* Global epochs start at 1; incomplete lease is unusable. */
        if (!extension) {
            unwatch_dicts(watch, data->dicts);
        } else {
            for (Py_ssize_t i = 0; i < keep_f + keep_c; ++i) {
                Py_ssize_t pos = i < keep_f ? i : nf + i - keep_f;
                Py_DECREF(PyTuple_GET_ITEM(dicts, pos));
                PyTuple_SET_ITEM(dicts, pos, Py_NewRef(PyTuple_GET_ITEM(data->dicts, i)));
            }
        }
        Py_SETREF(data->dicts, dicts);
        Py_SETREF(data->prefix_token, Py_NewRef(PyTuple_GET_ITEM(validated, 1)));
        cap = Py_NewRef(previous);
    } else {
        data = PyMem_Malloc(sizeof(*data));
        if (data == NULL) {
            Py_DECREF(dicts);
            Py_DECREF(validated);
            return PyErr_NoMemory();
        }
        watch->watcher_id = PyDict_AddWatcher(invalidate_watch);
        if (watch->watcher_id < 0) {
            /* Exhaustion of CPython's watcher slots is a normal opt-out. */
            PyErr_Clear();
            PyMem_Free(data);
            Py_DECREF(dicts);
            Py_DECREF(validated);
            Py_RETURN_NONE;
        }
        watch->leases = 1;
        if (watch->epoch == 0)
            watch->epoch = 1;
        *data = (WatchedRows){Py_NewRef(self), Py_NewRef(PyTuple_GET_ITEM(validated, 1)),
                              dicts, 0};
        cap = PyCapsule_New(data, WATCH_CACHE_NAME, free_watched_rows);
        if (cap == NULL) {
            Py_DECREF(data->module);
            Py_DECREF(data->prefix_token);
            Py_DECREF(dicts);
            PyMem_Free(data);
            Py_DECREF(validated);
            watch->leases = 0;
            PyDict_ClearWatcher(watch->watcher_id);
            return NULL;
        }
    }
    for (Py_ssize_t i = 0; i < nf + nc; ++i) {
        if (PyTuple_GET_ITEM(dicts, i) != Py_None)
            continue;
        PyObject *row = i < nf ? PyList_GET_ITEM(fills, i) : PyList_GET_ITEM(closed, i - nf);
        PyObject *dict = PyObject_GenericGetDict(row, NULL);
        if (dict == NULL || PyDict_Watch(watch->watcher_id, dict) < 0) {
            Py_XDECREF(dict);
            Py_DECREF(cap);
            Py_DECREF(validated);
            return NULL;
        }
        Py_DECREF(PyTuple_GET_ITEM(dicts, i));
        PyTuple_SET_ITEM(dicts, i, dict);
    }
    data->epoch = watch->epoch;
    PyObject *result = PyTuple_Pack(2, PyTuple_GET_ITEM(validated, 0), cap);
    Py_DECREF(cap);
    Py_DECREF(validated);
    if (result != NULL) {
        uint64_t *counter = extension ? &watch->extensions : &watch->full_validations;
        if (*counter != UINT64_MAX)
            (*counter)++;
    }
    return result;
}

static PyObject *watched_memo_stats(PyObject *self, PyObject *unused) {
    (void)unused;
    WatchState *watch = PyModule_GetState(self);
    return Py_BuildValue("(KKK)", (unsigned long long)watch->hits,
                         (unsigned long long)watch->extensions,
                         (unsigned long long)watch->full_validations);
}
#define WATCH_STATE_SIZE sizeof(WatchState)
#else
#define WATCH_STATE_SIZE (-1)
#endif

static PyMethodDef methods[] = {
    {"ledger_memo", ledger_memo, METH_VARARGS,
     "Return a deepcopy memo or None for a nonstandard ledger."},
    {"ledger_memo_cached", ledger_memo_cached, METH_VARARGS,
     "Memo and private prefix token, or None for the uncached fallback."},
#if PY_VERSION_HEX >= 0x030C0000 && !defined(Py_GIL_DISABLED)
    {"ledger_memo_watched", ledger_memo_watched, METH_VARARGS,
     "Return a memo and conservatively invalidated CPython watcher lease."},
    {"watched_memo_stats", watched_memo_stats, METH_NOARGS,
     "Return watched prefix hits, suffix extensions and full validations."},
#endif
    {NULL, NULL, 0, NULL}
};
static struct PyModuleDef module = {
    PyModuleDef_HEAD_INIT, "_tl_broker_snapshot", NULL, WATCH_STATE_SIZE, methods,
    NULL, NULL, NULL, NULL
};
PyMODINIT_FUNC PyInit__tl_broker_snapshot(void) { return PyModule_Create(&module); }
