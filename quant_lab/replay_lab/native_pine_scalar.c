/* Opt-in CPython scalar block VM, not a Pine compiler or runtime. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <float.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

#define TAG "_tl_pine_scalar.Plan"
#define MAX_OPS 96
#define MAX_STACK 32
#define POOL 48
#define MAX_STORES 8
#define LIMIT_DOUBLE_INT INT64_C(9007199254740992)

typedef enum {NA, INT, FLOAT, BOOL} Kind;
typedef struct {Kind kind; union {int64_t i; double f;} v;} Value;
typedef struct {
    PyObject *names;
    Py_ssize_t count;
    int stores;
    unsigned char op[MAX_OPS][2];
    Value constants[POOL];
} Plan;

static int admit(PyObject *obj, Value *value) {
    if (obj == Py_None) {
        *value = (Value){.kind = NA};
    } else if (PyBool_Check(obj)) {
        value->kind = BOOL;
        value->v.i = obj == Py_True;
    } else if (PyLong_CheckExact(obj)) {
        int overflow = 0;
        long long i = PyLong_AsLongLongAndOverflow(obj, &overflow);
        if (overflow || PyErr_Occurred())
            return 0;
        value->kind = INT;
        value->v.i = (int64_t)i;
    } else if (PyFloat_CheckExact(obj) && isfinite(PyFloat_AS_DOUBLE(obj))) {
        value->kind = FLOAT;
        value->v.f = PyFloat_AS_DOUBLE(obj);
    } else {
        return 0;
    }
    return 1;
}

static void release(PyObject *capsule) {
    Plan *plan = PyCapsule_GetPointer(capsule, TAG);
    if (plan == NULL) {
        PyErr_WriteUnraisable(capsule);
        return;
    }
    Py_DECREF(plan->names);
    PyMem_Free(plan);
}

static PyObject *make_plan(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *code, *names, *pool;
    if (!PyArg_ParseTuple(args, "OOO:make_plan", &code, &names, &pool))
        return NULL;
    if (FLT_RADIX != 2 || DBL_MANT_DIG != 53 || DBL_MAX_EXP != 1024)
        Py_RETURN_NOTIMPLEMENTED;
    if (!PyBytes_CheckExact(code) || !PyTuple_CheckExact(names) || !PyTuple_CheckExact(pool))
        goto bad;
    Py_ssize_t size = PyBytes_GET_SIZE(code);
    Py_ssize_t n = PyTuple_GET_SIZE(names), c = PyTuple_GET_SIZE(pool);
    if (!size || size % 2 || size / 2 > MAX_OPS || n > POOL || c > POOL)
        goto bad;
    for (Py_ssize_t i = 0; i < n; i++)
        if (!PyUnicode_CheckExact(PyTuple_GET_ITEM(names, i)))
            goto bad;
    const unsigned char *raw = (const unsigned char *)PyBytes_AS_STRING(code);
    const int end = (int)(size / 2);
    // Each forward edge must agree at its join on the operand stack depth.
    // A branch cannot cross a typed store, so locals have a single layout
    // and every statement produces exactly one output in source order.
    int depths[MAX_OPS + 1], stores = 0;
    uint64_t assigned = 0;
    for (int i = 0; i <= end; i++)
        depths[i] = -1;
    depths[0] = 0;
    for (int i = 0; i < end; ++i) {
        int depth = depths[i], next = i + 1;
        unsigned char op = raw[i * 2], index = raw[i * 2 + 1];
        if (depth < 0)
            goto bad;
        if (op == 'L' || op == 'C') {
            if (index >= (op == 'L' ? n : c) || ++depth > MAX_STACK)
                goto bad;
        } else if (op == 'I' || op == 'F') {
            if (index >= n || depth != 1 || ++stores > MAX_STORES ||
                (assigned & (UINT64_C(1) << index)))
                goto bad;
            assigned |= UINT64_C(1) << index;
            depth = 0;
        } else if (op == 'B' || op == '!') {
            if (index || depth < 1)
                goto bad;
        } else if (op == '?' || op == '~' || op == 'J') {
            if (index <= next || index > end)
                goto bad;
            for (int j = next; j < index; j++)
                if (raw[j * 2] == 'I' || raw[j * 2] == 'F')
                    goto bad;
            if (op == 'J')
                next = index;
            else {
                if (depth < 1)
                    goto bad;
                depth--;
                if (depths[index] != -1 && depths[index] != depth)
                    goto bad;
                depths[index] = depth;
            }
        } else {
            if (index || !op || !strchr("+-*/%<>glenD", op) || depth < 2)
                goto bad;
            depth--;
        }
        if (depths[next] != -1 && depths[next] != depth)
            goto bad;
        depths[next] = depth;
    }
    if ((!stores && depths[end] != 1) || (stores && (depths[end] || stores < 2)))
        goto bad;
    Value values[POOL];
    for (Py_ssize_t i = 0; i < c; i++)
        if (!admit(PyTuple_GET_ITEM(pool, i), &values[i]) ||
            (values[i].kind == BOOL && end == 1))
            goto bad;
    Plan *plan = PyMem_Malloc(sizeof(*plan));
    if (plan == NULL)
        return PyErr_NoMemory();
    plan->names = Py_NewRef(names);
    plan->count = size / 2;
    plan->stores = stores;
    memcpy(plan->op, raw, (size_t)size);
    memcpy(plan->constants, values, (size_t)c * sizeof(Value));
    PyObject *result = PyCapsule_New(plan, TAG, release);
    if (result == NULL) {
        Py_DECREF(names);
        PyMem_Free(plan);
    }
    return result;
bad:
    if (!PyErr_Occurred())
        PyErr_SetString(PyExc_ValueError, "invalid bounded native scalar plan");
    return NULL;
}

static int fits_double(int64_t i) {
    return i >= -LIMIT_DOUBLE_INT && i <= LIMIT_DOUBLE_INT;
}

static int calculate(unsigned char op, Value a, Value b, Value *out) {
    if (strchr("<>glen", op)) {
        int result = 0;
        if (a.kind != NA && b.kind != NA) {
            if (!(a.kind == INT && b.kind == INT) &&
                !((op == 'e' || op == 'n') && a.kind == BOOL && b.kind == BOOL))
                return 0;  // float round(x, 9) and mixed types remain Python
            int64_t x = a.v.i, y = b.v.i;
            switch (op) {
            case '<': result = x < y; break;
            case '>': result = x > y; break;
            case 'g': result = x >= y; break;
            case 'l': result = x <= y; break;
            case 'e': result = x == y; break;
            default: result = x != y; break;
            }
        }
        *out = (Value){.kind = BOOL, .v.i = result};
        return 1;
    }
    if (a.kind == BOOL || b.kind == BOOL)
        return 0;
    if (a.kind == NA || b.kind == NA) {
        *out = (Value){.kind = NA};
        return 1;
    }
    if (a.kind == INT && b.kind == INT) {
        int64_t x = a.v.i, y = b.v.i, z;
        out->kind = INT;
        switch (op) {
        case '+': if (__builtin_add_overflow(x, y, &z)) return 0; break;
        case '-': if (__builtin_sub_overflow(x, y, &z)) return 0; break;
        case '*': if (__builtin_mul_overflow(x, y, &z)) return 0; break;
        default:
            if (!y) {
                *out = (Value){.kind = NA};
                return 1;
            }
            if (x == INT64_MIN && y == -1) {
                if (op != '%') return 0;
                z = 0;
                break;
            }
            if (op == 'D') {
                /* Certified Pine v5 const division truncates towards zero.
                 * Guard INT64_MIN/-1 above and leave overflow to Python. */
                z = x / y;
                break;
            }
            z = x % y;
            if (op == '/') {
                if (z) {
                    if (!fits_double(x) || !fits_double(y)) return 0;
                    out->kind = FLOAT;
                    volatile double rounded = (double)x / (double)y;
                    out->v.f = rounded;
                    return 1;
                }
                z = x / y;
            } else if (z && ((z < 0) != (y < 0))) {
                z += y;
            }
            break;
        }
        out->v.i = z;
        return 1;
    }
    if ((a.kind == INT && !fits_double(a.v.i)) ||
        (b.kind == INT && !fits_double(b.v.i)))
        return 0;
    double x = a.kind == FLOAT ? a.v.f : (double)a.v.i;
    double y = b.kind == FLOAT ? b.v.f : (double)b.v.i;
    if ((op == 'D' || op == '/' || op == '%') && y == 0) {
        *out = (Value){.kind = NA};
        return 1;
    }
    /* Storage between nodes includes exact binary64 rounding. The compiler
     * cannot fuse adjacent multiplications/additions across this barrier. */
    volatile double z;
    switch (op) {
    case '+': z = x + y; break;
    case '-': z = x - y; break;
    case '*': z = x * y; break;
    case 'D':
    case '/': z = x / y; break;
    default: z = fmod(x, y); break;
    }
    if (!isfinite(z))
        return 0;
    out->kind = FLOAT;
    out->v.f = z;
    return 1;
}

static PyObject *box(Value value) {
    if (value.kind == NA) Py_RETURN_NONE;
    if (value.kind == INT) return PyLong_FromLongLong(value.v.i);
    if (value.kind == BOOL) return PyBool_FromLong(value.v.i != 0);
    return PyFloat_FromDouble(value.v.f);
}

static PyObject *execute(PyObject *self, PyObject *args) {
    (void)self;
    PyObject *capsule, *current;
    if (!PyArg_ParseTuple(args, "OO:execute", &capsule, &current))
        return NULL;
    Plan *p = PyCapsule_GetPointer(capsule, TAG);
    if (p == NULL)
        return NULL;
    if (!PyDict_CheckExact(current))
        Py_RETURN_NOTIMPLEMENTED;
    Value stack[MAX_STACK], loaded[POOL], results[MAX_STORES];
    uint64_t seen = 0;
    int depth = 0, stores = 0;
    for (Py_ssize_t i = 0; i < p->count; i++) {
        unsigned char op = p->op[i][0], index = p->op[i][1];
        if (op == 'C') {
            stack[depth++] = p->constants[index];
        } else if (op == 'L') {
            uint64_t bit = UINT64_C(1) << index;
            if (!(seen & bit)) {
                PyObject *value = PyDict_GetItemWithError(current, PyTuple_GET_ITEM(p->names, index));
                if (value == NULL || !admit(value, &loaded[index])) {
                    if (PyErr_Occurred())
                        return NULL;
                    Py_RETURN_NOTIMPLEMENTED;
                }
                seen |= bit;
            }
            stack[depth++] = loaded[index];
        } else if (op == 'B' || op == '!') {
            if (stack[depth - 1].kind != BOOL)
                Py_RETURN_NOTIMPLEMENTED;
            if (op == '!')
                stack[depth - 1].v.i = !stack[depth - 1].v.i;
        } else if (op == 'J') {
            i = index - 1;
        } else if (op == '?' || op == '~') {
            Value test = stack[--depth];
            if (op == '?' && test.kind != BOOL)
                Py_RETURN_NOTIMPLEMENTED;
            int truth = test.kind == NA ? 0 :
                        test.kind == FLOAT ? test.v.f != 0 : test.v.i != 0;
            if (!truth)
                i = index - 1;
        } else if (op == 'I' || op == 'F') {
            /* Virtual typed locals never write to the Python dictionary.
             * A later guard failure discards the entire plan, outputs too. */
            Value value = stack[--depth];
            if (value.kind == BOOL || (op == 'I' && value.kind == FLOAT))
                Py_RETURN_NOTIMPLEMENTED;
            if (op == 'F' && value.kind == INT) {
                if (!fits_double(value.v.i))
                    Py_RETURN_NOTIMPLEMENTED;
                const double converted = (double)value.v.i;
                value.kind = FLOAT;
                value.v.f = converted;
            }
            loaded[index] = results[stores++] = value;
            seen |= UINT64_C(1) << index;
        } else {
            Value b = stack[--depth];
            if (!calculate(op, stack[depth - 1], b, &stack[depth - 1]))
                Py_RETURN_NOTIMPLEMENTED;
        }
    }
    if (!p->stores)
        return box(stack[0]);
    PyObject *out = PyTuple_New(p->stores);
    if (out == NULL)
        return NULL;
    for (int i = 0; i < p->stores; i++) {
        PyObject *item = box(results[i]);
        if (item == NULL) {
            Py_DECREF(out);
            return NULL;
        }
        PyTuple_SET_ITEM(out, i, item);
    }
    return out;
}

static PyMethodDef methods[] = {
    {"make_plan", make_plan, METH_VARARGS, "Validate and own a bounded scalar block."},
    {"execute", execute, METH_VARARGS, "Execute a validated plan or return NotImplemented."},
    {NULL, NULL, 0, NULL}
};
static struct PyModuleDef module = {
    PyModuleDef_HEAD_INIT, "_tl_pine_scalar", NULL, -1, methods,
    NULL, NULL, NULL, NULL
};
PyMODINIT_FUNC PyInit__tl_pine_scalar(void) { return PyModule_Create(&module); }
