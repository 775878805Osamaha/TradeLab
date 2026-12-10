/* Opt-in CPython accelerator for the existing authenticated TLRBN002 tape.
 * No graph typing, executable objects, I/O, or authentication in this layer.
 * The caller must authenticate records, then invoke the checked graph restore.
 * Linux lab prototype; no default module loading and no APK integration.
 */
#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include <float.h>
#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

enum { HEAD=28, MAX_DEPTH=16, MAX_VALUES=2000000, MAX_STRING=131072,
       MAX_DICT=300000, MAX_REF=300000 };
enum { SINT, F64, LIST, REF, TEXT, CONST, I64, F64S };

typedef struct {
    const unsigned char *tape, *floats, *wide;
    uint32_t nw, nf, ni, ns, pos, f, i, edges;
    PyObject *strings, *error, *check;
    PyObject **refs;
    uint32_t ref_slots;
} Cursor;

static uint32_t word(const unsigned char *p) {
    return (uint32_t)p[0] | (uint32_t)p[1]<<8 |
           (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}

static uint64_t word64(const unsigned char *p) {
    return (uint64_t)word(p) | (uint64_t)word(p+4)<<32;
}

static PyObject *fail(Cursor *s, const char *message) {
    PyErr_SetString(s->error, message);
    return NULL;
}

static int checkpoint(Cursor *s) {
    if (s->check == Py_None) return 0;
    PyObject *r = PyObject_CallNoArgs(s->check);
    if (r == NULL) return -1;
    Py_DECREF(r);
    return 0;
}

static PyObject *floating(Cursor *s) {
    uint64_t bits = word64(s->floats + (size_t)s->f++ * 8);
    double x;
    memcpy(&x, &bits, sizeof x);
    if (!isfinite(x)) return fail(s, "nonfinite binary checkpoint float");
    return PyFloat_FromDouble(x);
}

static PyObject *value(Cursor *s, unsigned depth) {
    if (s->pos == s->nw)
        return fail(s, "binary checkpoint tape ended prematurely");
    if (!(s->pos & 1023u) && checkpoint(s)<0) return NULL;
    if (s->edges >= MAX_VALUES)
        return fail(s, "binary checkpoint graph value limit exceeded");
    const uint32_t packed = word(s->tape + (size_t)s->pos++ * 4);
    const uint32_t tag = packed >> 28, payload = packed & 0x0fffffffu;
    ++s->edges;
    PyObject *out, *item;
    switch (tag) {
    case SINT:
        return PyLong_FromLong((long)(payload >> 1) ^ -(long)(payload & 1u));
    case TEXT:
        if (payload >= s->ns) break;
        return Py_NewRef(PyList_GET_ITEM(s->strings, payload));
    case CONST:
        if (payload > 2) break;
        return Py_NewRef(payload == 0 ? Py_None : payload == 1 ? Py_True : Py_False);
    case F64:
        if (payload || s->f >= s->nf) break;
        return floating(s);
    case I64:
        if (payload || s->i >= s->ni) break;
        {
            const uint64_t bits = word64(s->wide + (size_t)s->i++ * 8);
            const long long lower = (long long)(bits & UINT64_C(0x7fffffffffffffff));
            return PyLong_FromLongLong(bits >> 63 ? LLONG_MIN + lower : lower);
        }
    case REF:
        if (depth >= MAX_DEPTH || payload >= MAX_REF || s->edges >= MAX_VALUES) break;
        ++s->edges;
        /* Ephemeral list tokens are not runtime objects. The graph reader
         * reads but never mutates them. Cache only this tape's own address
         * tokens; actual graph aliases are still verified by the restore. */
        if (payload < s->ref_slots && s->refs[payload] != NULL)
            return Py_NewRef(s->refs[payload]);
        out = PyList_New(1);
        if (out == NULL) return NULL;
        item = PyLong_FromUnsignedLong(payload);
        if (item == NULL) { Py_DECREF(out); return NULL; }
        PyList_SET_ITEM(out, 0, item);
        if (payload < s->ref_slots) s->refs[payload] = Py_NewRef(out);
        return out;
    case LIST:
        if (depth >= MAX_DEPTH || payload > s->nw-s->pos || payload > MAX_VALUES-s->edges) break;
        out = PyList_New(payload);
        if (out == NULL) return NULL;
        for (uint32_t j=0; j<payload; ++j) {
            item = value(s, depth+1);
            if (item == NULL) { Py_DECREF(out); return NULL; }
            PyList_SET_ITEM(out, j, item);
        }
        return out;
    case F64S:
        if (depth >= MAX_DEPTH || payload < 16 || payload > s->nf-s->f ||
            payload > MAX_VALUES-s->edges) break;
        out = PyList_New(payload);
        if (out == NULL) return NULL;
        s->edges += payload;
        for (uint32_t j=0; j<payload; ++j) {
            if (!(j & 4095u) && checkpoint(s)<0) { Py_DECREF(out); return NULL; }
            item = floating(s);
            if (item == NULL) { Py_DECREF(out); return NULL; }
            PyList_SET_ITEM(out, j, item);
        }
        return out;
    }
    return fail(s, "invalid binary checkpoint opcode or value bounds");
}

static PyObject *decode_impl(PyObject *args, int share_tokens) {
    PyObject *raw;
    Cursor s = {0};
    if (!PyArg_ParseTuple(args, "OOO:decode", &raw, &s.error, &s.check)) return NULL;
    if (!PyBytes_CheckExact(raw) || !PyExceptionClass_Check(s.error) ||
        (s.check != Py_None && !PyCallable_Check(s.check))) {
        PyErr_SetString(PyExc_TypeError, "expected exact bytes, exception class and optional cancellation callback");
        return NULL;
    }
    if (sizeof(double)!=8 || DBL_MANT_DIG!=53 || DBL_MAX_EXP!=1024 || sizeof(long long)!=8)
        return fail(&s, "unsupported native Replay lane architecture");
    if (checkpoint(&s)<0) return NULL;
    size_t length = (size_t)PyBytes_GET_SIZE(raw);
    if (length <= HEAD) return fail(&s, "truncated binary checkpoint");
    const unsigned char *p = (const unsigned char *)PyBytes_AS_STRING(raw);
    s.nw=word(p+8); s.nf=word(p+12); s.ni=word(p+16); s.ns=word(p+20);
    const uint32_t text=word(p+24);
    const uint64_t required = HEAD + UINT64_C(4)*s.nw + UINT64_C(8)*(s.nf+(uint64_t)s.ni)+text;
    if (memcmp(p,"TLRBN002",8) || s.nw<1 || s.nw>MAX_VALUES || s.nf>MAX_VALUES ||
        s.ni>s.nw || s.ns>s.nw || s.ns>MAX_DICT || UINT64_C(4)*s.ns>text || required!=length)
        return fail(&s, "invalid binary checkpoint lane bounds");
    s.tape=p+HEAD; s.floats=s.tape+(size_t)s.nw*4; s.wide=s.floats+(size_t)s.nf*8;
    p=s.wide+(size_t)s.ni*8;
    size_t remain=text;
    s.strings=PyList_New(s.ns);
    if (s.strings==NULL) return NULL;
    PyObject *root=NULL;
    for (uint32_t i=0;i<s.ns;++i) {
        if (!(i & 255u) && checkpoint(&s)<0) goto done;
        if (remain<4) { fail(&s,"truncated binary checkpoint text length"); goto done; }
        const uint32_t n=word(p); p+=4; remain-=4;
        if (n>MAX_STRING*4u || n>remain) { fail(&s,"invalid binary checkpoint text bounds"); goto done; }
        PyObject *v=PyUnicode_DecodeUTF8((const char *)p,n,"surrogatepass");
        if (v==NULL) {
            if (PyErr_ExceptionMatches(PyExc_UnicodeError)) { PyErr_Clear(); fail(&s,"invalid binary checkpoint text encoding"); }
            goto done;
        }
        if (PyUnicode_GET_LENGTH(v)>MAX_STRING) { Py_DECREF(v); fail(&s,"binary checkpoint string exceeds bound"); goto done; }
        PyList_SET_ITEM(s.strings,i,v);
        p+=n; remain-=n;
    }
    if (remain) { fail(&s,"binary checkpoint text lane has trailing bytes"); goto done; }
    if (share_tokens && s.nw >= 3 &&
        word(s.tape) == ((uint32_t)LIST<<28 | 2u) &&
        (word(s.tape+4)>>28) == REF && (word(s.tape+8)>>28) == LIST) {
        const uint32_t nodes = word(s.tape+8) & 0x0fffffffu;
        if (nodes > 0 && nodes <= MAX_REF && nodes <= s.nw-3) {
            s.refs=PyMem_Calloc(nodes,sizeof(*s.refs));
            if (s.refs==NULL) { PyErr_NoMemory(); goto done; }
            s.ref_slots=nodes;
        }
    }
    root=value(&s,0);
    if (root!=NULL && (s.pos!=s.nw || s.f!=s.nf || s.i!=s.ni || s.edges>MAX_VALUES)) {
        Py_CLEAR(root);
        fail(&s,"binary checkpoint did not consume its exact lanes");
    }
    if (root!=NULL && checkpoint(&s)<0) Py_CLEAR(root);
done:
    for (uint32_t j=0;j<s.ref_slots;++j) Py_XDECREF(s.refs[j]);
    PyMem_Free(s.refs);
    Py_DECREF(s.strings);
    return root;
}

static PyObject *decode(PyObject *self, PyObject *args) {
    (void)self;
    return decode_impl(args,0);
}
static PyObject *decode_graph_tape(PyObject *self, PyObject *args) {
    (void)self;
    return decode_impl(args,1);
}
static PyMethodDef methods[]={
    {"decode",decode,METH_VARARGS,NULL},
    {"decode_graph_tape",decode_graph_tape,METH_VARARGS,
       "Decode an authenticated tape for immediate read-only graph restoration."},
    {NULL,NULL,0,NULL}
};
static struct PyModuleDef mod={PyModuleDef_HEAD_INIT,"_tradelab_replay_tape",NULL,-1,methods,NULL,NULL,NULL,NULL};
PyMODINIT_FUNC PyInit__tradelab_replay_tape(void) {return PyModule_Create(&mod);}
