#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <math.h>

typedef struct {
    PyObject *nodes, *objects, *absent, *backings, *records;
    PyObject *ref_type, *cancelled, *error, *cancel_error, *validate_record;
    Py_ssize_t size, edges, max_edges, max_string;
    int immutable_depth, max_chain;
    unsigned char *busy;
} Binder;

static PyObject *fail(Binder *b, const char *why) {
    PyErr_SetString(b->error, why);
    return NULL;
}

static int cancel(Binder *b) {
    if (b->cancelled == Py_None) return 0;
    PyObject *r = PyObject_CallNoArgs(b->cancelled);
    if (!r) return -1;
    int c = PyObject_IsTrue(r);
    Py_DECREF(r);
    if (c == 1)
        PyErr_SetString(b->cancel_error, "Replay checkpoint operation cancelled");
    return c != 0 ? -1 : 0;
}

static PyObject *read_token(Binder *, PyObject *);

static int charge_edge(Binder *b) {
    if (++b->edges > b->max_edges) {
        fail(b, "Replay checkpoint graph edge limit exceeded");
        return -1;
    }
    return b->cancelled != Py_None && !(b->edges & 1023) ? cancel(b) : 0;
}

static PyObject *read_tuple(Binder *b, PyObject *values) {
    if (!PyList_CheckExact(values))
        return fail(b, "invalid Replay checkpoint collection");
    Py_ssize_t n = PyList_GET_SIZE(values);
    PyObject *parts = PyTuple_New(n);
    if (!parts) return NULL;
    for (Py_ssize_t k = 0; k < n; k++) {
        PyObject *p = read_token(b, PyList_GET_ITEM(values, k));
        if (!p) { Py_DECREF(parts); return NULL; }
        PyTuple_SET_ITEM(parts, k, p);
    }
    return parts;
}

static PyObject *read_list(Binder *b, PyObject *values) {
    if (!PyList_CheckExact(values))
        return fail(b, "invalid Replay checkpoint collection");
    Py_ssize_t n = PyList_GET_SIZE(values);
    PyObject *parts = PyList_New(n);
    if (!parts) return NULL;
    for (Py_ssize_t k = 0; k < n; k++) {
        PyObject *p = read_token(b, PyList_GET_ITEM(values, k));
        if (!p) { Py_DECREF(parts); return NULL; }
        PyList_SET_ITEM(parts, k, p);
    }
    return parts;
}

static PyObject *resolve_node(Binder *b, Py_ssize_t i) {
    PyObject *object = PyList_GET_ITEM(b->objects, i);
    if (object != b->absent) return Py_NewRef(object);
    if (b->busy[i] || b->immutable_depth >= b->max_chain)
        return fail(b, "invalid immutable Replay checkpoint cycle/depth");
    b->busy[i] = 1;
    ++b->immutable_depth;
    PyObject *node = PyList_GET_ITEM(b->nodes, i);
    PyObject *items = PyList_GET_ITEM(node, 1);
    if (PyUnicode_READ_CHAR(PyList_GET_ITEM(node, 0), 0) == 't') {
        object = read_tuple(b, items);
    } else {
        PyObject *parts = read_list(b, items);
        if (!parts) goto done;
        object = PyFrozenSet_New(parts);
        Py_DECREF(parts);
    }
    if (!object) goto done;
    if (PyList_SetItem(b->objects, i, object) < 0) goto done;
    b->busy[i] = 0;
    --b->immutable_depth;
    return Py_NewRef(object);
done:
    b->busy[i] = 0;
    --b->immutable_depth;
    return NULL;
}

static PyObject *read_token(Binder *b, PyObject *token) {
    if (charge_edge(b) < 0) return NULL;
    if (!PyList_CheckExact(token)) {
        if (token == Py_None || PyBool_Check(token)) return Py_NewRef(token);
        if (PyFloat_CheckExact(token) && isfinite(PyFloat_AS_DOUBLE(token))) return Py_NewRef(token);
        if (PyUnicode_CheckExact(token) && PyUnicode_GET_LENGTH(token) <= b->max_string)
            return Py_NewRef(token);
        if (PyLong_CheckExact(token)) {
            int overflow;
            PyLong_AsLongLongAndOverflow(token, &overflow);
            if (!overflow && !PyErr_Occurred()) return Py_NewRef(token);
            if (PyErr_Occurred()) return NULL;
        }
        return fail(b, "invalid Replay checkpoint reference");
    }
    if (PyList_GET_SIZE(token) != 1)
        return fail(b, "invalid Replay checkpoint reference");
    PyObject *index = PyList_GET_ITEM(token, 0);
    if (!PyLong_CheckExact(index)) {
        if (PyUnicode_CheckExact(index) && PyUnicode_CompareWithASCIIString(index, "ref_type") == 0)
            return Py_NewRef(b->ref_type);
        if (PyErr_Occurred()) return NULL;
        return fail(b, "Replay checkpoint reference out of bounds");
    }
    Py_ssize_t i = PyLong_AsSsize_t(index);
    if (i < 0 || i >= b->size) {
        if (PyErr_ExceptionMatches(PyExc_OverflowError)) PyErr_Clear();
        if (PyErr_Occurred()) return NULL;
        return fail(b, "Replay checkpoint reference out of bounds");
    }
    return resolve_node(b, i);
}

static int bind_mapping(Binder *b, PyObject *destination, PyObject *pairs) {
    for (Py_ssize_t j = 0; j < PyList_GET_SIZE(pairs); j++) {
        PyObject *pair = PyList_GET_ITEM(pairs, j);
        if (!PyList_CheckExact(pair) || PyList_GET_SIZE(pair) != 2) {
            fail(b, "invalid Replay checkpoint mapping item"); return -1;
        }
        PyObject *k = read_token(b, PyList_GET_ITEM(pair, 0));
        if (!k) return -1;
        PyObject *v = read_token(b, PyList_GET_ITEM(pair, 1));
        if (!v) { Py_DECREF(k); return -1; }
        int h = PyDict_Contains(destination, k);
        if (h == 1) fail(b, "duplicate Replay checkpoint mapping key");
        if (!h) h = PyDict_SetItem(destination, k, v);
        Py_DECREF(k); Py_DECREF(v);
        if (h != 0) return -1;
    }
    return 0;
}

static int bind_record(Binder *b, PyObject *object, PyObject *node) {
    PyObject *name = PyList_GET_ITEM(node, 1);
    PyObject *registry = PyDict_GetItemWithError(b->records, name);
    if (!registry) {
        if (!PyErr_Occurred()) fail(b, "unsupported Replay checkpoint tag");
        return -1;
    }
    if (!PyTuple_CheckExact(registry) || PyTuple_GET_SIZE(registry) != 2 ||
        (PyObject *)Py_TYPE(object) != PyTuple_GET_ITEM(registry, 0)) {
        fail(b, "unexpected Replay checkpoint record type");
        return -1;
    }
    PyObject *fields = PyTuple_GET_ITEM(registry, 1);
    PyObject *tokens = PyList_GET_ITEM(node, 2);
    if (!PyTuple_CheckExact(fields) || !PyList_CheckExact(tokens) ||
        PyTuple_GET_SIZE(fields) != PyList_GET_SIZE(tokens)) {
        fail(b, "unexpected Replay checkpoint record fields");
        return -1;
    }
    for (Py_ssize_t k = 0; k < PyTuple_GET_SIZE(fields); k++) {
        PyObject *value = read_token(b, PyList_GET_ITEM(tokens, k));
        if (!value) return -1;
        int r = PyObject_GenericSetAttr(object, PyTuple_GET_ITEM(fields, k), value);
        Py_DECREF(value);
        if (r < 0) return -1;
    }
    if (PyUnicode_CompareWithASCIIString(name, "_TraceEvent") == 0) {
        PyObject *r = PyObject_CallOneArg(b->validate_record, object);
        if (!r) return -1;
        Py_DECREF(r);
    }
    return 0;
}

static int bind_sequence(Binder *b, PyObject *object, PyObject *items, Py_UCS4 tag) {
    /* Both list objects have already been checked to be exact builtin lists.
       Dense numeric Pine windows are immutable scalar tokens: validate all
       before copying their references directly into the previously registered
       destination (which may already have aliases). No temporary resolved
       list is needed. A mixed block retains the general resolver and its
       exact ordering of edge and token errors. C mode excludes callbacks. */
    if (tag == 'l') {
        Py_ssize_t n = PyList_GET_SIZE(items);
        if (n >= 32 && PyFloat_CheckExact(PyList_GET_ITEM(items, 0))) {
            Py_ssize_t i = 0;
            for (; i < n; i++) {
                PyObject *item = PyList_GET_ITEM(items, i);
                if (!PyFloat_CheckExact(item) || !isfinite(PyFloat_AS_DOUBLE(item)))
                    break;
            }
            if (i == n) {
                if (n > b->max_edges - b->edges) {
                    fail(b, "Replay checkpoint graph edge limit exceeded");
                    return -1;
                }
                b->edges += n;
                return PyList_SetSlice(object, 0, 0, items);
            }
        }
    }
    PyObject *parts = read_list(b, items);
    if (!parts) return -1;
    int status;
    if (tag == 'l') {
        status = PyList_SetSlice(object, 0, 0, parts);
    } else if (tag == 's') {
        status = 0;
        for (Py_ssize_t i = 0; i < PyList_GET_SIZE(parts) && status == 0; i++)
            status = PySet_Add(object, PyList_GET_ITEM(parts, i));
    } else {
        PyObject *r = PyObject_CallMethod(object, "extend", "O", parts);
        status = r ? 0 : -1;
        Py_XDECREF(r);
    }
    Py_DECREF(parts);
    return status;
}

static PyObject *bind(PyObject *Py_UNUSED(self), PyObject *args) {
    Binder b = {0};
    PyObject *root;
    if (!PyArg_ParseTuple(args, "OOOOOOOOOOOnni",
            &root, &b.nodes, &b.objects, &b.absent, &b.backings, &b.records,
            &b.ref_type, &b.cancelled, &b.error, &b.cancel_error,
            &b.validate_record, &b.max_edges, &b.max_string, &b.max_chain))
        return NULL;
    if (!PyList_CheckExact(b.nodes) || !PyList_CheckExact(b.objects) ||
        PyList_GET_SIZE(b.nodes) != PyList_GET_SIZE(b.objects) ||
        !PyDict_CheckExact(b.backings) || !PyDict_CheckExact(b.records) ||
        !PyExceptionClass_Check(b.error) || !PyExceptionClass_Check(b.cancel_error) ||
        !PyCallable_Check(b.validate_record) || b.cancelled != Py_None ||
        b.max_chain < 1 || b.max_chain > 64 || b.max_edges < 1 || b.max_string < 0 ||
        PyList_GET_SIZE(b.nodes) > 300000) {
        PyErr_SetString(PyExc_ValueError, "invalid prevalidated Replay binding arguments");
        return NULL;
    }
    b.size = PyList_GET_SIZE(b.nodes);
    if (!b.size)
        b.busy = NULL;
    else if (!(b.busy = PyMem_Calloc((size_t)b.size, 1)))
        return PyErr_NoMemory();
    PyObject *result = NULL;
    /* Match the layout handed over by the Python preallocator before using
       borrowed list-item macros. This lab hook never calls cancellation while
       a graph is half constructed; such requests use the original binder. */
    for (Py_ssize_t i = 0; i < b.size; i++) {
        PyObject *node = PyList_GET_ITEM(b.nodes, i);
        PyObject *target = PyList_GET_ITEM(b.objects, i);
        if (!PyList_CheckExact(node) || !PyList_GET_SIZE(node)) {
            fail(&b, "invalid Replay checkpoint node");
            goto done;
        }
        PyObject *tag = PyList_GET_ITEM(node, 0);
        if (!PyUnicode_CheckExact(tag)) {
            fail(&b, "invalid Replay checkpoint node");
            goto done;
        }
        Py_ssize_t length = PyList_GET_SIZE(node);
        if (target == b.absent) {
            if (length != 2 || !PyList_CheckExact(PyList_GET_ITEM(node, 1)) ||
                !(PyUnicode_CompareWithASCIIString(tag, "tuple") == 0 ||
                  PyUnicode_CompareWithASCIIString(tag, "frozenset") == 0)) {
                fail(&b, "invalid immutable Replay checkpoint preallocation");
                goto done;
            }
        } else if (PyUnicode_CompareWithASCIIString(tag, "list") == 0) {
            if (length != 2 || !PyList_CheckExact(target) || !PyList_CheckExact(PyList_GET_ITEM(node, 1)))
                goto invalid_layout;
        } else if (PyUnicode_CompareWithASCIIString(tag, "dict") == 0) {
            if (length != 2 || !PyDict_CheckExact(target) || !PyList_CheckExact(PyList_GET_ITEM(node, 1)))
                goto invalid_layout;
        } else if (PyUnicode_CompareWithASCIIString(tag, "set") == 0) {
            if (length != 2 || !PySet_CheckExact(target) || !PyList_CheckExact(PyList_GET_ITEM(node, 1)))
                goto invalid_layout;
        } else if (PyUnicode_CompareWithASCIIString(tag, "readonly") == 0) {
            if (length != 2 || !Py_IS_TYPE(target, &PyDictProxy_Type) || !PyList_CheckExact(PyList_GET_ITEM(node, 1)))
                goto invalid_layout;
        } else if (PyUnicode_CompareWithASCIIString(tag, "deque") == 0) {
            if (length != 3 || !PyList_CheckExact(PyList_GET_ITEM(node, 2)))
                goto invalid_layout;
        } else if (PyUnicode_CompareWithASCIIString(tag, "record") == 0) {
            if (length != 3 || !PyUnicode_CheckExact(PyList_GET_ITEM(node, 1)) ||
                !PyList_CheckExact(PyList_GET_ITEM(node, 2)))
                goto invalid_layout;
        } else if (PyUnicode_CompareWithASCIIString(tag, "owner") != 0 &&
                   PyUnicode_CompareWithASCIIString(tag, "decimal") != 0)
            goto invalid_layout;
        continue;
    invalid_layout:
        fail(&b, "invalid prevalidated Replay binding layout");
        goto done;
    }
    for (Py_ssize_t i = 0; i < b.size; i++) {
        PyObject *node = PyList_GET_ITEM(b.nodes, i);
        PyObject *tag = PyList_GET_ITEM(node, 0);
        if (PyUnicode_READ_CHAR(tag, 0) == 'r' && PyUnicode_GET_LENGTH(tag) == 6 &&
            bind_record(&b, PyList_GET_ITEM(b.objects, i), node) < 0)
            goto done;
    }
    for (Py_ssize_t i = 0; i < b.size; i++) {
        PyObject *node = PyList_GET_ITEM(b.nodes, i);
        PyObject *tag = PyList_GET_ITEM(node, 0);
        PyObject *object = PyList_GET_ITEM(b.objects, i);
        Py_UCS4 initial = PyUnicode_READ_CHAR(tag, 0);
        Py_ssize_t len = PyUnicode_GET_LENGTH(tag);
        if (initial == 'l' || initial == 's' || (initial == 'd' && len == 5)) {
            if (bind_sequence(&b, object, PyList_GET_ITEM(node, initial == 'd' ? 2 : 1), initial) < 0)
                goto done;
        } else if ((initial == 'd' && len == 4) || (initial == 'r' && len == 8)) {
            if (initial == 'r') {
                PyObject *key = PyLong_FromSsize_t(i);
                if (!key) goto done;
                object = PyDict_GetItemWithError(b.backings, key);
                Py_DECREF(key);
                if (!object || !PyDict_CheckExact(object)) {
                    if (!PyErr_Occurred()) fail(&b, "invalid readonly backing");
                    goto done;
                }
            }
            if (bind_mapping(&b, object, PyList_GET_ITEM(node, 1)) < 0)
                goto done;
        } else if ((initial == 't' || initial == 'f') && object == b.absent) {
            /* Preserve the implicit reference's edge charge without boxing
               a private list/token merely to extract this validated index. */
            if (charge_edge(&b) < 0) goto done;
            PyObject *value = resolve_node(&b, i);
            if (!value) goto done;
            Py_DECREF(value);
        }
    }
    result = read_token(&b, root);
    if (result && cancel(&b) < 0) Py_CLEAR(result);
done:
    PyMem_Free(b.busy);
    return result;
}

static PyMethodDef methods[] = {
    {"bind", bind, METH_VARARGS, "Internal: bind prevalidated checkpoint nodes."},
    {NULL, NULL, 0, NULL}
};
static struct PyModuleDef module = {
    PyModuleDef_HEAD_INIT,
    .m_name = "_tl_checkpoint_bind",
    .m_size = -1,
    .m_methods = methods,
};
PyMODINIT_FUNC PyInit__tl_checkpoint_bind(void) { return PyModule_Create(&module); }
