package c_backend

import "exp:base"

@(private = "file")
RT_HEADERS :: `#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <setjmp.h>
#include <inttypes.h>

typedef enum {
    VAL_UNIT = 0, VAL_BOOL, VAL_INT, VAL_FLOAT, VAL_STR, VAL_BYTES,
    VAL_REC, VAL_TUP, VAL_VAR, VAL_NONE, VAL_SOME, VAL_LIST, VAL_VEC,
    VAL_MAP, VAL_REF, VAL_RANGE, VAL_CLOSURE, VAL_DICT, VAL_HANDLER,
    VAL_ERR, VAL_NIL
} ExpValKind;

typedef struct ExpVal {
    uint64_t tag;
    union {
        bool b;
        int64_t i;
        double f;
        void *p;
    } v;
} ExpVal;

typedef struct { size_t len; char data[]; } ExpStr;
typedef struct { size_t len; uint8_t *data; } ExpBytes;
typedef struct { const char *name; uint16_t occ; ExpVal val; } ExpRecField;
typedef struct { uint32_t type_id; size_t len; ExpRecField *fields; } ExpRec;
typedef struct { size_t len; ExpVal *elems; } ExpSeq;
typedef struct { uint32_t type_id; uint32_t tag; size_t len; ExpVal *fields; } ExpVar;
typedef struct { ExpVal key; ExpVal val; } ExpMapEntry;
typedef struct { size_t len; ExpMapEntry *entries; } ExpMap;
typedef struct { uint32_t id; ExpVal val; } ExpRef;
typedef struct { int64_t start; int64_t end; bool inclusive; } ExpRange;

typedef ExpVal (*ExpCallFn)(
    const ExpVal *env, size_t nenv,
    const ExpVal *args, size_t nargs,
    const ExpVal *caps, size_t ncaps
);

typedef struct { ExpCallFn fn; size_t ncaps; ExpVal *caps; } ExpClosure;
typedef struct { size_t len; ExpCallFn *methods; } ExpDict;

typedef struct {
    uint16_t op_index;
    ExpCallFn fn;
    bool uses_resume;
    bool is_fail_wrap;
    bool is_any_err_type;
    uint32_t err_type;
} ExpHandlerClause;

typedef struct {
    uint32_t handler_id;
    uint8_t shape;
    bool is_fail;
    bool has_tagged_fail;
    size_t nclauses;
    const ExpHandlerClause *clauses;
    ExpCallFn return_fn;
} ExpHandlerDesc;

typedef struct {
    const ExpHandlerDesc *desc;
    uint64_t scope_id;
    size_t nstate;
    ExpVal *state;
} ExpHandler;

typedef struct {
    uint32_t err_type;
    uint32_t tag;
    ExpVal payload;
    bool from_wrap;
} ExpErr;

typedef struct {
    uint32_t type_id;
    uint32_t tag;
    const char *name;
    bool has_named;
    uint16_t nfields;
    const char *const *field_names;
} ExpCtorMeta;
`

@(private = "file")
RT_UNWIND :: `typedef enum { JMP_NONE = 0, JMP_ABORT = 1, JMP_DEFECT = 2 } ExpJmpKind;

typedef struct ExpJmpFrame {
    jmp_buf env;
    struct ExpJmpFrame *prev;
    bool is_try_finally;
    const ExpVal *installed;
    size_t ninstalled;
} ExpJmpFrame;

static ExpJmpFrame *exp_jmp_top = NULL;
static ExpJmpKind exp_jmp_kind = JMP_NONE;
static uint64_t exp_next_scope_id = 1;
static uint32_t exp_next_ref_id = 1;
static bool exp_fail_active = false;
static uint32_t exp_fail_err_type = 0;
static uint32_t exp_fail_tag = 0;
static ExpVal exp_fail_val;
static uint64_t exp_abort_target_scope = 0;
static ExpCallFn exp_abort_clause_fn = NULL;
static ExpHandler *exp_abort_handler = NULL;
static ExpVal *exp_abort_args = NULL;
static size_t exp_abort_nargs = 0;
static const char *exp_defect_kind_str = NULL;
static const char *exp_defect_msg_str = NULL;

static void exp_unwind_jmp(void) {
    if (exp_jmp_top != NULL) {
        longjmp(exp_jmp_top->env, 1);
    }
    if (exp_jmp_kind == JMP_DEFECT) {
        fprintf(stderr, "DEFECT(%s): %s\n",
            exp_defect_kind_str ? exp_defect_kind_str : "panic",
            exp_defect_msg_str ? exp_defect_msg_str : "");
        exit(2);
    }
    fprintf(stderr, "DEFECT(unreachable): unhandled abort\n");
    exit(2);
}

static void exp_defect(const char *kind, const char *msg) {
    exp_jmp_kind = JMP_DEFECT;
    exp_defect_kind_str = kind;
    exp_defect_msg_str = msg;
    exp_unwind_jmp();
}

static void *exp_xmalloc(size_t n) {
    void *p = malloc(n == 0 ? 1 : n);
    if (!p) {
        fprintf(stderr, "DEFECT(capacity_exceeded): out of memory\n");
        exit(2);
    }
    return p;
}

static void *exp_xcalloc(size_t cnt, size_t sz) {
    void *p = calloc(cnt == 0 ? 1 : cnt, sz == 0 ? 1 : sz);
    if (!p) {
        fprintf(stderr, "DEFECT(capacity_exceeded): out of memory\n");
        exit(2);
    }
    return p;
}

static void *exp_xrealloc(void *ptr, size_t n) {
    void *p = realloc(ptr, n == 0 ? 1 : n);
    if (!p) {
        fprintf(stderr, "DEFECT(capacity_exceeded): out of memory\n");
        exit(2);
    }
    return p;
}

typedef struct {
    int k;
    uint32_t t;
    ExpVal v;
} ExpUw;

typedef struct {
    ExpUw uw;
    bool sfa;
    uint32_t sfet;
    uint32_t sft;
    ExpVal sfv;
    ExpJmpKind sjk;
    uint64_t sjas;
    ExpCallFn sjcf;
    ExpHandler *sjah;
    ExpVal *sjaa;
    size_t sjan;
    const char *sjdk;
    const char *sjdm;
} ExpTfSave;

static ExpTfSave *exp_tf_save(ExpUw *uw, bool was_jmp) {
    ExpTfSave *sv = (ExpTfSave *)exp_xmalloc(sizeof(ExpTfSave));
    sv->uw = *uw;
    uw->k = 0;
    sv->sfa = exp_fail_active;
    sv->sfet = exp_fail_err_type;
    sv->sft = exp_fail_tag;
    sv->sfv = exp_fail_val;
    exp_fail_active = false;
    sv->sjk = exp_jmp_kind;
    sv->sjas = exp_abort_target_scope;
    sv->sjcf = exp_abort_clause_fn;
    sv->sjah = exp_abort_handler;
    sv->sjaa = exp_abort_args;
    sv->sjan = exp_abort_nargs;
    sv->sjdk = exp_defect_kind_str;
    sv->sjdm = exp_defect_msg_str;
    if (was_jmp) {
        exp_jmp_kind = JMP_NONE;
    }
    return sv;
}

static void exp_tf_restore_jmp(ExpTfSave *sv) {
    exp_jmp_kind = sv->sjk;
    exp_abort_target_scope = sv->sjas;
    exp_abort_clause_fn = sv->sjcf;
    exp_abort_handler = sv->sjah;
    exp_abort_args = sv->sjaa;
    exp_abort_nargs = sv->sjan;
    exp_defect_kind_str = sv->sjdk;
    exp_defect_msg_str = sv->sjdm;
    free(sv);
    exp_unwind_jmp();
}

static void exp_tf_restore_fail(ExpTfSave *sv) {
    exp_fail_active = true;
    exp_fail_err_type = sv->sfet;
    exp_fail_tag = sv->sft;
    exp_fail_val = sv->sfv;
    free(sv);
}

static uint64_t exp_f64_to_u64(double x) {
    uint64_t bits = 0;
    memcpy(&bits, &x, sizeof(bits));
    return bits;
}

static double exp_u64_to_f64(uint64_t bits) {
    double x = 0.0;
    memcpy(&x, &bits, sizeof(x));
    return x;
}

static double exp_canon_f64(double x) {
    if (isnan(x)) {
        return exp_u64_to_f64(0x7ff8000000000000ULL);
    }
    return x;
}
`

@(private = "file")
RT_CTORS :: `static ExpVal exp_unit(void) { ExpVal r; r.tag = VAL_UNIT; r.v.i = 0; return r; }
static ExpVal exp_bool(bool b) { ExpVal r; r.tag = VAL_BOOL; r.v.b = b; return r; }
static ExpVal exp_int(int64_t i) { ExpVal r; r.tag = VAL_INT; r.v.i = i; return r; }
static ExpVal exp_float(double f) {
    ExpVal r; r.tag = VAL_FLOAT; r.v.f = exp_canon_f64(f); return r;
}
static ExpVal exp_float_bits(uint64_t bits) {
    return exp_float(exp_u64_to_f64(bits));
}
static ExpVal exp_none(void) { ExpVal r; r.tag = VAL_NONE; r.v.i = 0; return r; }
static ExpVal exp_some(ExpVal inner) {
    ExpVal *b = (ExpVal *)exp_xmalloc(sizeof(ExpVal));
    *b = inner;
    ExpVal r; r.tag = VAL_SOME; r.v.p = b; return r;
}
static ExpVal exp_str_from_buf(const char *src, size_t len) {
    ExpStr *s = (ExpStr *)exp_xmalloc(sizeof(ExpStr) + len + 1);
    s->len = len;
    if (len > 0) memcpy(s->data, src, len);
    s->data[len] = '\0';
    ExpVal r; r.tag = VAL_STR; r.v.p = s; return r;
}
static ExpVal exp_str_lit(const char *src, size_t len) {
    return exp_str_from_buf(src, len);
}
static ExpVal exp_bytes_from_buf(const uint8_t *src, size_t len) {
    ExpBytes *b = (ExpBytes *)exp_xmalloc(sizeof(ExpBytes));
    b->len = len;
    b->data = len > 0 ? (uint8_t *)exp_xmalloc(len) : NULL;
    if (len > 0 && src != NULL) memcpy(b->data, src, len);
    ExpVal r; r.tag = VAL_BYTES; r.v.p = b; return r;
}
static ExpVal exp_ref_new(ExpVal init) {
    ExpRef *rf = (ExpRef *)exp_xmalloc(sizeof(ExpRef));
    rf->id = exp_next_ref_id++;
    rf->val = init;
    ExpVal r; r.tag = VAL_REF; r.v.p = rf; return r;
}
static ExpVal exp_ref_get(ExpVal v) {
    if (v.tag != VAL_REF || !v.v.p) exp_defect("unreachable", "invalid ref handle");
    return ((ExpRef *)v.v.p)->val;
}
static ExpVal exp_ref_set(ExpVal v, ExpVal nv) {
    if (v.tag != VAL_REF || !v.v.p) exp_defect("unreachable", "invalid ref handle");
    ((ExpRef *)v.v.p)->val = nv;
    return exp_unit();
}
static ExpVal exp_range_new(int64_t st, int64_t en, bool inc) {
    ExpRange *rg = (ExpRange *)exp_xmalloc(sizeof(ExpRange));
    rg->start = st; rg->end = en; rg->inclusive = inc;
    ExpVal r; r.tag = VAL_RANGE; r.v.p = rg; return r;
}
static ExpVal exp_opt_unwrap(ExpVal v) {
    if (v.tag != VAL_SOME || !v.v.p) exp_defect("unwrap_none", "unwrapped None option");
    return *(ExpVal *)v.v.p;
}
`

@(private = "file")
RT_ARITH :: `static ExpVal exp_neg_i64(ExpVal a) {
    if (a.v.i == INT64_MIN) exp_defect("int_overflow", "integer negation overflow");
    return exp_int(-a.v.i);
}
static ExpVal exp_add_i64(ExpVal a, ExpVal b) {
    int64_t r = 0;
    if (__builtin_add_overflow(a.v.i, b.v.i, &r)) {
        exp_defect("int_overflow", "integer addition overflow");
    }
    return exp_int(r);
}
static ExpVal exp_sub_i64(ExpVal a, ExpVal b) {
    int64_t r = 0;
    if (__builtin_sub_overflow(a.v.i, b.v.i, &r)) {
        exp_defect("int_overflow", "integer subtraction overflow");
    }
    return exp_int(r);
}
static ExpVal exp_mul_i64(ExpVal a, ExpVal b) {
    int64_t r = 0;
    if (__builtin_mul_overflow(a.v.i, b.v.i, &r)) {
        exp_defect("int_overflow", "integer multiplication overflow");
    }
    return exp_int(r);
}
static ExpVal exp_div_i64(ExpVal a, ExpVal b) {
    if (b.v.i == 0) exp_defect("div_by_zero", "integer division by zero");
    if (a.v.i == INT64_MIN && b.v.i == -1) {
        exp_defect("int_overflow", "integer division overflow");
    }
    return exp_int(a.v.i / b.v.i);
}
static ExpVal exp_rem_i64(ExpVal a, ExpVal b) {
    if (b.v.i == 0) exp_defect("div_by_zero", "integer remainder by zero");
    if (a.v.i == INT64_MIN && b.v.i == -1) {
        exp_defect("int_overflow", "integer remainder overflow");
    }
    return exp_int(a.v.i % b.v.i);
}
static ExpVal exp_add_wrap(ExpVal a, ExpVal b) {
    return exp_int((int64_t)((uint64_t)a.v.i + (uint64_t)b.v.i));
}
static ExpVal exp_sub_wrap(ExpVal a, ExpVal b) {
    return exp_int((int64_t)((uint64_t)a.v.i - (uint64_t)b.v.i));
}
static ExpVal exp_mul_wrap(ExpVal a, ExpVal b) {
    return exp_int((int64_t)((uint64_t)a.v.i * (uint64_t)b.v.i));
}
static ExpVal exp_bit_or(ExpVal a, ExpVal b) {
    return exp_int((int64_t)((uint64_t)a.v.i | (uint64_t)b.v.i));
}
static ExpVal exp_bit_xor(ExpVal a, ExpVal b) {
    return exp_int((int64_t)((uint64_t)a.v.i ^ (uint64_t)b.v.i));
}
static ExpVal exp_bit_and(ExpVal a, ExpVal b) {
    return exp_int((int64_t)((uint64_t)a.v.i & (uint64_t)b.v.i));
}
static ExpVal exp_shl(ExpVal a, ExpVal b) {
    unsigned s = (unsigned)((uint64_t)b.v.i & 63u);
    return exp_int((int64_t)((uint64_t)a.v.i << s));
}
static ExpVal exp_shr(ExpVal a, ExpVal b) {
    unsigned s = (unsigned)((uint64_t)b.v.i & 63u);
    uint64_t ua = (uint64_t)a.v.i;
    uint64_t r = (s == 0) ? ua : ((a.v.i < 0) ? ((ua >> s) | (~0ULL << (64u - s))) : (ua >> s));
    return exp_int((int64_t)r);
}
static ExpVal exp_ushr(ExpVal a, ExpVal b) {
    unsigned s = (unsigned)((uint64_t)b.v.i & 63u);
    return exp_int((int64_t)((uint64_t)a.v.i >> s));
}
static int exp_str_cmp_raw(const ExpStr *a, const ExpStr *b) {
    size_t n = a->len < b->len ? a->len : b->len;
    if (n > 0) {
        int c = memcmp(a->data, b->data, n);
        if (c != 0) return c < 0 ? -1 : 1;
    }
    return a->len < b->len ? -1 : (a->len > b->len ? 1 : 0);
}
static ExpVal exp_int_abs(ExpVal a) {
    if (a.v.i == INT64_MIN) exp_defect("int_overflow", "Int.abs overflow");
    return exp_int(a.v.i < 0 ? -a.v.i : a.v.i);
}
static ExpVal exp_float_to_int(ExpVal a) {
    double x = a.v.f;
    if (isnan(x) || isinf(x)) exp_defect("int_overflow", "Float.toInt on non-finite float");
    double t = trunc(x);
    if (t >= 9223372036854775808.0 || t < -9223372036854775808.0) {
        exp_defect("int_overflow", "Float.toInt out of range");
    }
    return exp_int((int64_t)t);
}
static ExpVal exp_int_to_str(ExpVal a) {
    char buf[32];
    int n = snprintf(buf, sizeof(buf), "%" PRId64, a.v.i);
    return exp_str_from_buf(buf, n > 0 ? (size_t)n : 0);
}
`

@(private = "file")
RT_EQ_CMP :: `static int64_t exp_val_cmp_depth(ExpVal a, ExpVal b, int depth);
static bool exp_val_eq_depth(ExpVal a, ExpVal b, int depth);

static int exp_rec_key_cmp(const ExpRecField *a, const ExpRecField *b) {
    int c = strcmp(a->name, b->name);
    if (c != 0) return c < 0 ? -1 : 1;
    return a->occ < b->occ ? -1 : (a->occ > b->occ ? 1 : 0);
}

static bool exp_val_eq_depth(ExpVal a, ExpVal b, int depth) {
    if (depth >= 256 || a.tag != b.tag) return false;
    switch ((ExpValKind)a.tag) {
    case VAL_UNIT: case VAL_NONE: case VAL_NIL: return true;
    case VAL_BOOL: return a.v.b == b.v.b;
    case VAL_INT: return a.v.i == b.v.i;
    case VAL_FLOAT: return a.v.f == b.v.f;
    case VAL_STR: return exp_str_cmp_raw((ExpStr *)a.v.p, (ExpStr *)b.v.p) == 0;
    case VAL_BYTES: {
        ExpBytes *ba = (ExpBytes *)a.v.p, *bb = (ExpBytes *)b.v.p;
        if (ba->len != bb->len) return false;
        return ba->len == 0 || memcmp(ba->data, bb->data, ba->len) == 0;
    }
    case VAL_REC: {
        ExpRec *ra = (ExpRec *)a.v.p, *rb = (ExpRec *)b.v.p;
        if (ra->len != rb->len) return false;
        for (size_t i = 0; i < ra->len; i++) {
            if (exp_rec_key_cmp(&ra->fields[i], &rb->fields[i]) != 0) return false;
            if (!exp_val_eq_depth(ra->fields[i].val, rb->fields[i].val, depth + 1)) return false;
        }
        return true;
    }
    case VAL_TUP: case VAL_LIST: case VAL_VEC: {
        ExpSeq *sa = (ExpSeq *)a.v.p, *sb = (ExpSeq *)b.v.p;
        if (sa->len != sb->len) return false;
        for (size_t i = 0; i < sa->len; i++) {
            if (!exp_val_eq_depth(sa->elems[i], sb->elems[i], depth + 1)) return false;
        }
        return true;
    }
    case VAL_VAR: {
        ExpVar *va = (ExpVar *)a.v.p, *vb = (ExpVar *)b.v.p;
        if (va->tag != vb->tag || va->len != vb->len) return false;
        for (size_t i = 0; i < va->len; i++) {
            if (!exp_val_eq_depth(va->fields[i], vb->fields[i], depth + 1)) return false;
        }
        return true;
    }
    case VAL_SOME:
        return exp_val_eq_depth(*(ExpVal *)a.v.p, *(ExpVal *)b.v.p, depth + 1);
    case VAL_MAP: {
        ExpMap *ma = (ExpMap *)a.v.p, *mb = (ExpMap *)b.v.p;
        if (ma->len != mb->len) return false;
        for (size_t i = 0; i < ma->len; i++) {
            if (!exp_val_eq_depth(ma->entries[i].key, mb->entries[i].key, depth + 1)) return false;
            if (!exp_val_eq_depth(ma->entries[i].val, mb->entries[i].val, depth + 1)) return false;
        }
        return true;
    }
    case VAL_REF:
        return ((ExpRef *)a.v.p)->id == ((ExpRef *)b.v.p)->id;
    case VAL_RANGE: {
        ExpRange *ra = (ExpRange *)a.v.p, *rb = (ExpRange *)b.v.p;
        return ra->start == rb->start && ra->end == rb->end && ra->inclusive == rb->inclusive;
    }
    case VAL_ERR: {
        ExpErr *ea = (ExpErr *)a.v.p, *eb = (ExpErr *)b.v.p;
        return ea->tag == eb->tag && exp_val_eq_depth(ea->payload, eb->payload, depth + 1);
    }
    case VAL_CLOSURE: case VAL_DICT: case VAL_HANDLER:
        return a.v.p == b.v.p;
    }
    return false;
}

static bool exp_val_ref_eq(ExpVal a, ExpVal b) {
    if (a.tag != b.tag) return false;
    switch ((ExpValKind)a.tag) {
    case VAL_UNIT: case VAL_NONE: case VAL_NIL: return true;
    case VAL_BOOL: return a.v.b == b.v.b;
    case VAL_INT: return a.v.i == b.v.i;
    case VAL_FLOAT: return a.v.f == b.v.f;
    case VAL_STR: return exp_str_cmp_raw((ExpStr *)a.v.p, (ExpStr *)b.v.p) == 0;
    case VAL_REF: return ((ExpRef *)a.v.p)->id == ((ExpRef *)b.v.p)->id;
    case VAL_VAR: case VAL_REC: case VAL_TUP: case VAL_LIST: case VAL_VEC:
    case VAL_MAP: case VAL_SOME: case VAL_BYTES: case VAL_RANGE: case VAL_ERR:
    case VAL_CLOSURE: case VAL_DICT: case VAL_HANDLER:
        return a.v.p == b.v.p;
    }
    return false;
}

static int64_t exp_val_cmp_seq(const ExpVal *a, size_t na, const ExpVal *b, size_t nb, int d) {
    size_t n = na < nb ? na : nb;
    for (size_t i = 0; i < n; i++) {
        int64_t c = exp_val_cmp_depth(a[i], b[i], d + 1);
        if (c != 0) return c;
    }
    return na < nb ? -1 : (na > nb ? 1 : 0);
}

static int64_t exp_val_cmp_depth(ExpVal a, ExpVal b, int depth) {
    if (depth >= 256) return 0;
    if (a.tag != b.tag) return a.tag < b.tag ? -1 : 1;
    switch ((ExpValKind)a.tag) {
    case VAL_UNIT: case VAL_NONE: case VAL_NIL: return 0;
    case VAL_BOOL: return (int64_t)a.v.b - (int64_t)b.v.b;
    case VAL_INT: return a.v.i < b.v.i ? -1 : (a.v.i > b.v.i ? 1 : 0);
    case VAL_FLOAT: {
        bool an = isnan(a.v.f), bn = isnan(b.v.f);
        if (an && bn) return 0;
        if (an) return 1;
        if (bn) return -1;
        return a.v.f < b.v.f ? -1 : (a.v.f > b.v.f ? 1 : 0);
    }
    case VAL_STR: return exp_str_cmp_raw((ExpStr *)a.v.p, (ExpStr *)b.v.p);
    case VAL_BYTES: {
        ExpBytes *ba = (ExpBytes *)a.v.p, *bb = (ExpBytes *)b.v.p;
        size_t n = ba->len < bb->len ? ba->len : bb->len;
        if (n > 0) {
            int c = memcmp(ba->data, bb->data, n);
            if (c != 0) return c < 0 ? -1 : 1;
        }
        return ba->len < bb->len ? -1 : (ba->len > bb->len ? 1 : 0);
    }
    case VAL_REC: {
        ExpRec *ra = (ExpRec *)a.v.p, *rb = (ExpRec *)b.v.p;
        size_t n = ra->len < rb->len ? ra->len : rb->len;
        for (size_t i = 0; i < n; i++) {
            int kc = exp_rec_key_cmp(&ra->fields[i], &rb->fields[i]);
            if (kc != 0) return kc;
            int64_t vc = exp_val_cmp_depth(ra->fields[i].val, rb->fields[i].val, depth + 1);
            if (vc != 0) return vc;
        }
        return ra->len < rb->len ? -1 : (ra->len > rb->len ? 1 : 0);
    }
    case VAL_TUP: case VAL_LIST: case VAL_VEC: {
        ExpSeq *sa = (ExpSeq *)a.v.p, *sb = (ExpSeq *)b.v.p;
        return exp_val_cmp_seq(sa->elems, sa->len, sb->elems, sb->len, depth);
    }
    case VAL_VAR: {
        ExpVar *va = (ExpVar *)a.v.p, *vb = (ExpVar *)b.v.p;
        if (va->tag != vb->tag) return va->tag < vb->tag ? -1 : 1;
        return exp_val_cmp_seq(va->fields, va->len, vb->fields, vb->len, depth);
    }
    case VAL_SOME:
        return exp_val_cmp_depth(*(ExpVal *)a.v.p, *(ExpVal *)b.v.p, depth + 1);
    case VAL_MAP: {
        ExpMap *ma = (ExpMap *)a.v.p, *mb = (ExpMap *)b.v.p;
        size_t n = ma->len < mb->len ? ma->len : mb->len;
        for (size_t i = 0; i < n; i++) {
            int64_t kc = exp_val_cmp_depth(ma->entries[i].key, mb->entries[i].key, depth + 1);
            if (kc != 0) return kc;
            int64_t vc = exp_val_cmp_depth(ma->entries[i].val, mb->entries[i].val, depth + 1);
            if (vc != 0) return vc;
        }
        return ma->len < mb->len ? -1 : (ma->len > mb->len ? 1 : 0);
    }
    case VAL_REF: {
        uint32_t ia = ((ExpRef *)a.v.p)->id, ib = ((ExpRef *)b.v.p)->id;
        return ia < ib ? -1 : (ia > ib ? 1 : 0);
    }
    case VAL_RANGE: {
        ExpRange *ra = (ExpRange *)a.v.p, *rb = (ExpRange *)b.v.p;
        if (ra->start != rb->start) return ra->start < rb->start ? -1 : 1;
        if (ra->end != rb->end) return ra->end < rb->end ? -1 : 1;
        return (int64_t)ra->inclusive - (int64_t)rb->inclusive;
    }
    case VAL_ERR: {
        ExpErr *ea = (ExpErr *)a.v.p, *eb = (ExpErr *)b.v.p;
        if (ea->tag != eb->tag) return ea->tag < eb->tag ? -1 : 1;
        return exp_val_cmp_depth(ea->payload, eb->payload, depth + 1);
    }
    case VAL_CLOSURE: case VAL_DICT: case VAL_HANDLER: {
        uintptr_t pa = (uintptr_t)a.v.p, pb = (uintptr_t)b.v.p;
        return pa < pb ? -1 : (pa > pb ? 1 : 0);
    }
    }
    return 0;
}

static bool exp_val_eq(ExpVal a, ExpVal b) { return exp_val_eq_depth(a, b, 0); }
static int64_t exp_val_cmp(ExpVal a, ExpVal b) { return exp_val_cmp_depth(a, b, 0); }
`

@(private = "package")
emit_runtime_core :: proc(out: ^base.Byte_Builder) -> bool {
	return base.push_string(out, RT_HEADERS) &&
		base.push_string(out, RT_UNWIND) &&
		base.push_string(out, RT_CTORS) &&
		base.push_string(out, RT_ARITH) &&
		base.push_string(out, RT_EQ_CMP)
}
