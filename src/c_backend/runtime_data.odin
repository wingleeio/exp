package c_backend

import "exp:base"

@(private = "file")
RT_AGG :: `static void exp_sort_rec_fields(ExpRecField *f, size_t n) {
    for (size_t i = 1; i < n; i++) {
        ExpRecField key = f[i];
        size_t j = i;
        while (j > 0 && exp_rec_key_cmp(&f[j - 1], &key) > 0) {
            f[j] = f[j - 1];
            j--;
        }
        f[j] = key;
    }
}

static ExpVal exp_rec_new(uint32_t type_id, const ExpRecField *src, size_t len) {
    ExpRec *r = (ExpRec *)exp_xmalloc(sizeof(ExpRec));
    r->type_id = type_id; r->len = len;
    r->fields = len > 0 ? (ExpRecField *)exp_xmalloc(sizeof(ExpRecField) * len) : NULL;
    if (len > 0 && src != NULL) {
        memcpy(r->fields, src, sizeof(ExpRecField) * len);
        exp_sort_rec_fields(r->fields, len);
    }
    ExpVal v; v.tag = VAL_REC; v.v.p = r; return v;
}

static bool exp_find_rec_field(
    const ExpRecField *fields, size_t len, const char *name, uint32_t hint, size_t *out_idx
) {
    if (hint != UINT32_MAX && (size_t)hint < len) {
        if (!name || name[0] == '\0' ||
            (strcmp(fields[hint].name, name) == 0 && fields[hint].occ == 0)) {
            *out_idx = (size_t)hint; return true;
        }
    }
    for (size_t i = 0; i < len; i++) {
        if (strcmp(fields[i].name, name) == 0 && fields[i].occ == 0) {
            *out_idx = i; return true;
        }
    }
    return false;
}

static ExpVal exp_rec_get(ExpVal rv, const char *name, uint32_t hint) {
    if (rv.tag != VAL_REC || !rv.v.p) exp_defect("unreachable", "expected record value");
    ExpRec *r = (ExpRec *)rv.v.p;
    size_t idx = 0;
    if (!exp_find_rec_field(r->fields, r->len, name, hint, &idx)) {
        exp_defect("missing_key", "record field not found");
    }
    return r->fields[idx].val;
}

typedef struct { const char *name; uint32_t hint; ExpVal val; } ExpRecUpd;

static ExpVal exp_rec_update(
    ExpVal rv, uint32_t new_ty, const ExpRecUpd *upds, size_t nupds
) {
    if (rv.tag != VAL_REC || !rv.v.p) exp_defect("unreachable", "expected record value");
    ExpRec *br = (ExpRec *)rv.v.p;
    ExpRec *nr = (ExpRec *)exp_xmalloc(sizeof(ExpRec));
    nr->type_id = new_ty; nr->len = br->len;
    nr->fields = br->len > 0 ? (ExpRecField *)exp_xmalloc(sizeof(ExpRecField) * br->len) : NULL;
    if (br->len > 0) memcpy(nr->fields, br->fields, sizeof(ExpRecField) * br->len);
    for (size_t i = 0; i < nupds; i++) {
        size_t slot = 0;
        if (exp_find_rec_field(nr->fields, nr->len, upds[i].name, upds[i].hint, &slot)) {
            nr->fields[slot].val = upds[i].val;
        }
    }
    ExpVal v; v.tag = VAL_REC; v.v.p = nr; return v;
}

static ExpVal exp_rec_extend(ExpVal rv, uint32_t new_ty, const char *name, ExpVal val) {
    if (rv.tag != VAL_REC || !rv.v.p) exp_defect("unreachable", "expected record value");
    ExpRec *br = (ExpRec *)rv.v.p;
    size_t nl = br->len + 1;
    ExpRecField *nf = (ExpRecField *)exp_xmalloc(sizeof(ExpRecField) * nl);
    for (size_t i = 0; i < br->len; i++) {
        nf[i] = br->fields[i];
        if (strcmp(nf[i].name, name) == 0) nf[i].occ += 1;
    }
    nf[br->len].name = name; nf[br->len].occ = 0; nf[br->len].val = val;
    exp_sort_rec_fields(nf, nl);
    ExpRec *nr = (ExpRec *)exp_xmalloc(sizeof(ExpRec));
    nr->type_id = new_ty; nr->len = nl; nr->fields = nf;
    ExpVal v; v.tag = VAL_REC; v.v.p = nr; return v;
}

static ExpVal exp_rec_restrict(ExpVal rv, uint32_t new_ty, const char *name) {
    if (rv.tag != VAL_REC || !rv.v.p) exp_defect("unreachable", "expected record value");
    ExpRec *br = (ExpRec *)rv.v.p;
    size_t nl = 0;
    for (size_t i = 0; i < br->len; i++) {
        if (!(strcmp(br->fields[i].name, name) == 0 && br->fields[i].occ == 0)) nl++;
    }
    ExpRecField *nf = nl > 0 ? (ExpRecField *)exp_xmalloc(sizeof(ExpRecField) * nl) : NULL;
    size_t w = 0;
    for (size_t i = 0; i < br->len; i++) {
        if (strcmp(br->fields[i].name, name) == 0 && br->fields[i].occ == 0) continue;
        ExpRecField f = br->fields[i];
        if (strcmp(f.name, name) == 0 && f.occ > 0) f.occ -= 1;
        nf[w++] = f;
    }
    exp_sort_rec_fields(nf, nl);
    ExpRec *nr = (ExpRec *)exp_xmalloc(sizeof(ExpRec));
    nr->type_id = new_ty; nr->len = nl; nr->fields = nf;
    ExpVal v; v.tag = VAL_REC; v.v.p = nr; return v;
}

static ExpVal exp_seq_make(ExpValKind kind, const ExpVal *elems, size_t len) {
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = len;
    sq->elems = len > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * len) : NULL;
    if (len > 0 && elems != NULL) memcpy(sq->elems, elems, sizeof(ExpVal) * len);
    ExpVal v; v.tag = (uint64_t)kind; v.v.p = sq; return v;
}
static ExpVal exp_tup_new(const ExpVal *elems, size_t len) {
    return exp_seq_make(VAL_TUP, elems, len);
}
static ExpVal exp_tup_get(ExpVal tv, size_t idx) {
    if (tv.tag != VAL_TUP || !tv.v.p) exp_defect("unreachable", "expected tuple value");
    ExpSeq *sq = (ExpSeq *)tv.v.p;
    if (idx >= sq->len) exp_defect("index_bounds", "tuple index out of bounds");
    return sq->elems[idx];
}
static ExpVal exp_var_new(uint32_t type_id, uint32_t tag, const ExpVal *args, size_t len) {
    ExpVar *vr = (ExpVar *)exp_xmalloc(sizeof(ExpVar));
    vr->type_id = type_id; vr->tag = tag; vr->len = len;
    vr->fields = len > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * len) : NULL;
    if (len > 0 && args != NULL) memcpy(vr->fields, args, sizeof(ExpVal) * len);
    ExpVal v; v.tag = VAL_VAR; v.v.p = vr; return v;
}
static ExpVal exp_var_tag(ExpVal vv) {
    if (vv.tag != VAL_VAR || !vv.v.p) exp_defect("unreachable", "expected variant value");
    return exp_int((int64_t)((ExpVar *)vv.v.p)->tag);
}
static ExpVal exp_var_field(ExpVal vv, size_t idx) {
    if (vv.tag != VAL_VAR || !vv.v.p) exp_defect("unreachable", "expected variant value");
    ExpVar *vr = (ExpVar *)vv.v.p;
    if (idx >= vr->len) exp_defect("index_bounds", "variant field index out of bounds");
    return vr->fields[idx];
}
static ExpVal exp_var_field_set(ExpVal vv, size_t idx, ExpVal val) {
    if (vv.tag != VAL_VAR || !vv.v.p) exp_defect("unreachable", "expected variant value");
    ExpVar *vr = (ExpVar *)vv.v.p;
    if (idx >= vr->len) exp_defect("index_bounds", "variant field index out of bounds");
    vr->fields[idx] = val;
    return exp_unit();
}
static uint32_t exp_switch_tag(ExpVal scrut) {
    if (scrut.tag == VAL_VAR && scrut.v.p) return ((ExpVar *)scrut.v.p)->tag;
    if (scrut.tag == VAL_INT) return (uint32_t)scrut.v.i;
    if (scrut.tag == VAL_BOOL) return scrut.v.b ? 1u : 0u;
    exp_defect("unreachable", "invalid switch scrutinee value");
    return 0;
}
`

@(private = "file")
RT_CALL_EFF :: `static void exp_copy_vals(ExpVal *dst, const ExpVal *src, size_t n) {
    for (size_t i = 0; i < n; i++) dst[i] = src[i];
}
static void exp_dispatch_wrap(
    size_t fn_p, size_t fn_k,
    const ExpVal *env, size_t nenv,
    const ExpVal *args, size_t nargs,
    const ExpVal *caps, size_t ncaps,
    ExpVal *out_p, ExpVal *out_k
) {
    for (size_t i = 0; i < fn_p; i++) out_p[i] = exp_unit();
    for (size_t i = 0; i < fn_k; i++) out_k[i] = exp_unit();
    if (nenv == 0) {
        size_t cp = nargs < fn_p ? nargs : fn_p;
        size_t ck = ncaps < fn_k ? ncaps : fn_k;
        exp_copy_vals(out_p, args, cp);
        exp_copy_vals(out_k, caps, ck);
        return;
    }
    if (ncaps == 0 && fn_p >= nargs && (fn_p - nargs) <= nenv) {
        size_t sp = fn_p - nargs;
        exp_copy_vals(out_p, env, sp);
        exp_copy_vals(out_p + sp, args, nargs);
        if (fn_k > 0 && sp + fn_k <= nenv) {
            exp_copy_vals(out_k, env + sp, fn_k);
        }
        return;
    }
    if (fn_p == nenv + nargs && fn_k == ncaps) {
        exp_copy_vals(out_p, env, nenv);
        exp_copy_vals(out_p + nenv, args, nargs);
        exp_copy_vals(out_k, caps, ncaps);
        return;
    }
    if (fn_p == nargs && fn_k == nenv + ncaps) {
        exp_copy_vals(out_p, args, nargs);
        exp_copy_vals(out_k, env, nenv);
        exp_copy_vals(out_k + nenv, caps, ncaps);
        return;
    }
    if (fn_p == nargs && fn_k == nenv) {
        exp_copy_vals(out_p, args, nargs);
        exp_copy_vals(out_k, env, nenv);
        return;
    }
    if (fn_p >= nargs && fn_k >= ncaps && (fn_p - nargs) + (fn_k - ncaps) <= nenv) {
        size_t sp = fn_p - nargs, sk = fn_k - ncaps;
        exp_copy_vals(out_p, env, sp);
        exp_copy_vals(out_p + sp, args, nargs);
        exp_copy_vals(out_k, env + sp, sk);
        exp_copy_vals(out_k + sk, caps, ncaps);
        return;
    }
    size_t cp = nargs < fn_p ? nargs : fn_p;
    size_t ck = ncaps < fn_k ? ncaps : fn_k;
    exp_copy_vals(out_p, args, cp);
    exp_copy_vals(out_k, caps, ck);
}

static ExpVal exp_make_closure(ExpCallFn fn, const ExpVal *caps, size_t ncaps) {
    ExpClosure *c = (ExpClosure *)exp_xmalloc(sizeof(ExpClosure));
    c->fn = fn; c->ncaps = ncaps;
    c->caps = ncaps > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * ncaps) : NULL;
    if (ncaps > 0 && caps != NULL) memcpy(c->caps, caps, sizeof(ExpVal) * ncaps);
    ExpVal v; v.tag = VAL_CLOSURE; v.v.p = c; return v;
}

static ExpVal exp_call_closure(
    ExpVal callee, const ExpVal *args, size_t nargs, const ExpVal *caps, size_t ncaps
) {
    if (callee.tag != VAL_CLOSURE || !callee.v.p) {
        exp_defect("unreachable", "callee is not callable");
    }
    ExpClosure *c = (ExpClosure *)callee.v.p;
    return c->fn(c->caps, c->ncaps, args, nargs, caps, ncaps);
}

static ExpVal exp_make_dict(const ExpCallFn *methods, size_t len) {
    ExpDict *d = (ExpDict *)exp_xmalloc(sizeof(ExpDict));
    d->len = len;
    d->methods = len > 0 ? (ExpCallFn *)exp_xmalloc(sizeof(ExpCallFn) * len) : NULL;
    if (len > 0 && methods != NULL) memcpy(d->methods, methods, sizeof(ExpCallFn) * len);
    ExpVal v; v.tag = VAL_DICT; v.v.p = d; return v;
}

static ExpVal exp_dict_call(ExpVal dv, size_t idx, const ExpVal *args, size_t nargs) {
    if (dv.tag != VAL_DICT || !dv.v.p) exp_defect("unreachable", "expected dict value");
    ExpDict *d = (ExpDict *)dv.v.p;
    if (idx >= d->len) exp_defect("index_bounds", "dict method index out of bounds");
    return d->methods[idx](NULL, 0, args, nargs, NULL, 0);
}

static ExpVal exp_handler_new(const ExpHandlerDesc *desc, const ExpVal *st, size_t nst) {
    ExpHandler *h = (ExpHandler *)exp_xmalloc(sizeof(ExpHandler));
    h->desc = desc; h->scope_id = 0; h->nstate = nst;
    h->state = nst > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * nst) : NULL;
    if (nst > 0 && st != NULL) memcpy(h->state, st, sizeof(ExpVal) * nst);
    ExpVal v; v.tag = VAL_HANDLER; v.v.p = h; return v;
}

static ExpVal exp_handler_install(ExpVal orig) {
    if (orig.tag != VAL_HANDLER || !orig.v.p) {
        exp_defect("unreachable", "expected handler value in handle scope");
    }
    ExpHandler *o = (ExpHandler *)orig.v.p;
    ExpHandler *h = (ExpHandler *)exp_xmalloc(sizeof(ExpHandler));
    h->desc = o->desc;
    h->scope_id = exp_next_scope_id++;
    h->nstate = o->nstate;
    h->state = o->state;
    ExpVal v; v.tag = VAL_HANDLER; v.v.p = h; return v;
}

static ExpVal exp_invoke_handler_fn(
    ExpCallFn fn, const ExpHandler *h, const ExpVal *args, size_t nargs
) {
    const ExpVal *st = h ? h->state : NULL;
    size_t nst = h ? h->nstate : 0;
    return fn(st, nst, args, nargs, NULL, 0);
}

static const ExpHandlerClause *exp_find_hdl_clause(const ExpHandler *h, uint16_t op_idx) {
    if (!h || !h->desc) return NULL;
    for (size_t i = 0; i < h->desc->nclauses; i++) {
        if (h->desc->clauses[i].op_index == op_idx) return &h->desc->clauses[i];
    }
    return NULL;
}

static ExpVal exp_perform_service(
    ExpVal cap, uint16_t op_idx, const ExpVal *args, size_t nargs
) {
    if (cap.tag != VAL_HANDLER || !cap.v.p) {
        exp_defect("unreachable", "expected service handler capability");
    }
    ExpHandler *h = (ExpHandler *)cap.v.p;
    const ExpHandlerClause *cl = exp_find_hdl_clause(h, op_idx);
    if (!cl) exp_defect("unreachable", "missing service handler clause");
    return exp_invoke_handler_fn(cl->fn, h, args, nargs);
}

static ExpVal exp_perform_control(
    ExpVal cap, uint16_t op_idx, const ExpVal *args, size_t nargs
) {
    if (cap.tag != VAL_HANDLER || !cap.v.p) {
        exp_defect("unreachable", "expected control handler capability");
    }
    ExpHandler *h = (ExpHandler *)cap.v.p;
    const ExpHandlerClause *cl = exp_find_hdl_clause(h, op_idx);
    if (!cl) exp_defect("unreachable", "missing control handler clause");
    if (h->desc->shape == 1 || !cl->uses_resume) {
        ExpVal *acopy = nargs > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * nargs) : NULL;
        if (nargs > 0 && args != NULL) memcpy(acopy, args, sizeof(ExpVal) * nargs);
        exp_jmp_kind = JMP_ABORT;
        exp_abort_target_scope = h->scope_id;
        exp_abort_clause_fn = cl->fn;
        exp_abort_handler = h;
        exp_abort_args = acopy;
        exp_abort_nargs = nargs;
        exp_unwind_jmp();
    }
    exp_defect("unreachable", "resumable control effect not supported in C99 backend");
    return exp_unit();
}

static bool exp_abort_matches(const ExpVal *installed, size_t ninstalled) {
    if (exp_jmp_kind != JMP_ABORT) return false;
    for (size_t i = 0; i < ninstalled; i++) {
        if (installed[i].tag == VAL_HANDLER && installed[i].v.p) {
            if (((ExpHandler *)installed[i].v.p)->scope_id == exp_abort_target_scope) {
                return true;
            }
        }
    }
    return false;
}

static ExpVal exp_run_abort_clause(void) {
    ExpCallFn fn = exp_abort_clause_fn;
    ExpHandler *h = exp_abort_handler;
    ExpVal *args = exp_abort_args;
    size_t nargs = exp_abort_nargs;
    exp_jmp_kind = JMP_NONE;
    exp_abort_target_scope = 0;
    exp_abort_clause_fn = NULL;
    exp_abort_handler = NULL;
    exp_abort_args = NULL;
    exp_abort_nargs = 0;
    ExpVal r = exp_invoke_handler_fn(fn, h, args, nargs);
    free(args);
    return r;
}

static ExpVal exp_error_wrap(uint32_t err_type, uint32_t tag, ExpVal payload, bool from_wrap) {
    ExpErr *e = (ExpErr *)exp_xmalloc(sizeof(ExpErr));
    e->err_type = err_type; e->tag = tag; e->payload = payload; e->from_wrap = from_wrap;
    ExpVal v; v.tag = VAL_ERR; v.v.p = e; return v;
}

static ExpVal exp_error_unwrap(ExpVal v) {
    if (v.tag == VAL_ERR && v.v.p) return ((ExpErr *)v.v.p)->payload;
    return v;
}

static ExpVal exp_error_match_tag(ExpVal v, uint32_t want) {
    if (v.tag == VAL_ERR && v.v.p) {
        ExpErr *e = (ExpErr *)v.v.p;
        bool m = e->from_wrap ? (e->tag == want) : (e->tag == want || e->err_type == want);
        return exp_bool(m);
    }
    if (v.tag == VAL_VAR && v.v.p) {
        return exp_bool(((ExpVar *)v.v.p)->tag == want);
    }
    return exp_bool(false);
}

static void exp_raise_fail(ExpVal ev, uint32_t err_type) {
    uint32_t tag = 0;
    ExpVal payload = ev;
    if (ev.tag == VAL_VAR && ev.v.p) {
        tag = ((ExpVar *)ev.v.p)->tag;
    } else if (ev.tag == VAL_ERR && ev.v.p) {
        ExpErr *er = (ExpErr *)ev.v.p;
        err_type = er->err_type;
        tag = er->tag;
        payload = er->payload;
    }
    exp_fail_active = true;
    exp_fail_err_type = err_type;
    exp_fail_tag = tag;
    exp_fail_val = payload;
}

static bool exp_clause_matches_fail(const ExpHandlerClause *cl, uint32_t err_type) {
    return cl->is_any_err_type || cl->err_type == err_type;
}

static const ExpHandlerClause *exp_match_fail_hdl(
    const ExpHandler *h, uint32_t err_type, uint32_t err_tag
) {
    if (!h || !h->desc || !h->desc->is_fail) return NULL;
    const ExpHandlerDesc *d = h->desc;
    if (d->has_tagged_fail) {
        for (size_t i = 0; i < d->nclauses; i++) {
            const ExpHandlerClause *cl = &d->clauses[i];
            if (cl->op_index == (uint16_t)err_tag && exp_clause_matches_fail(cl, err_type)) {
                return cl;
            }
        }
        for (size_t i = 0; i < d->nclauses; i++) {
            const ExpHandlerClause *cl = &d->clauses[i];
            if (cl->op_index == 0xFFFFu && exp_clause_matches_fail(cl, err_type)) {
                return cl;
            }
        }
        return NULL;
    }
    for (size_t i = 0; i < d->nclauses; i++) {
        const ExpHandlerClause *cl = &d->clauses[i];
        if (exp_clause_matches_fail(cl, err_type)) return cl;
    }
    return NULL;
}

static bool exp_try_handle_fail(const ExpVal *installed, size_t ninstalled, ExpVal *out_res) {
    for (size_t i = ninstalled; i > 0; i--) {
        if (installed[i - 1].tag != VAL_HANDLER || !installed[i - 1].v.p) continue;
        ExpHandler *h = (ExpHandler *)installed[i - 1].v.p;
        const ExpHandlerClause *cl = exp_match_fail_hdl(h, exp_fail_err_type, exp_fail_tag);
        if (!cl) continue;
        uint32_t et = exp_fail_err_type;
        uint32_t tg = exp_fail_tag;
        ExpVal pv = exp_fail_val;
        exp_fail_active = false;
        ExpVal arg = cl->is_fail_wrap ? exp_error_wrap(et, tg, pv, false) : pv;
        *out_res = exp_invoke_handler_fn(cl->fn, h, &arg, 1);
        return true;
    }
    return false;
}

static ExpVal exp_apply_handle_return(
    ExpCallFn explicit_ret, const ExpVal *installed, size_t ninstalled, ExpVal rv
) {
    ExpCallFn rfn = explicit_ret;
    const ExpHandler *owner = NULL;
    if (rfn == NULL) {
        for (size_t i = ninstalled; i > 0; i--) {
            if (installed[i - 1].tag == VAL_HANDLER && installed[i - 1].v.p) {
                ExpHandler *h = (ExpHandler *)installed[i - 1].v.p;
                if (h->desc && h->desc->return_fn != NULL) {
                    rfn = h->desc->return_fn;
                    owner = h;
                    break;
                }
            }
        }
    } else if (ninstalled > 0 && installed[0].tag == VAL_HANDLER) {
        owner = (const ExpHandler *)installed[0].v.p;
    }
    if (rfn != NULL) return exp_invoke_handler_fn(rfn, owner, &rv, 1);
    return rv;
}
`

@(private = "file")
RT_LIST_VEC :: `static ExpSeq *exp_as_list(ExpVal v) {
    if (v.tag != VAL_LIST || !v.v.p) exp_defect("unreachable", "expected list value");
    return (ExpSeq *)v.v.p;
}
static ExpSeq *exp_as_vec(ExpVal v) {
    if ((v.tag == VAL_VEC || v.tag == VAL_LIST) && v.v.p) return (ExpSeq *)v.v.p;
    exp_defect("unreachable", "expected vector value");
    return NULL;
}
static ExpVal exp_list_new(const ExpVal *elems, size_t len) {
    return exp_seq_make(VAL_LIST, elems, len);
}
static ExpVal exp_vec_new(const ExpVal *elems, size_t len) {
    return exp_seq_make(VAL_VEC, elems, len);
}
static ExpVal exp_list_get(ExpVal lv, ExpVal iv, bool opt) {
    ExpSeq *s = exp_as_list(lv);
    int64_t idx = iv.v.i;
    if (idx < 0 || (uint64_t)idx >= s->len) {
        if (opt) return exp_none();
        exp_defect("index_bounds", "list index out of bounds");
    }
    return opt ? exp_some(s->elems[idx]) : s->elems[idx];
}
static ExpVal exp_list_set(ExpVal lv, ExpVal iv, ExpVal nv) {
    ExpSeq *s = exp_as_list(lv);
    int64_t idx = iv.v.i;
    if (idx < 0 || (uint64_t)idx >= s->len) exp_defect("index_bounds", "list set out of bounds");
    ExpVal r = exp_seq_make(VAL_LIST, s->elems, s->len);
    ((ExpSeq *)r.v.p)->elems[idx] = nv;
    return r;
}
static ExpVal exp_list_len(ExpVal lv) { return exp_int((int64_t)exp_as_list(lv)->len); }
static ExpVal exp_list_concat(ExpVal a, ExpVal b) {
    ExpSeq *sa = exp_as_list(a), *sb = exp_as_list(b);
    size_t tot = sa->len + sb->len;
    ExpVal *dst = tot > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * tot) : NULL;
    exp_copy_vals(dst, sa->elems, sa->len);
    exp_copy_vals(dst + sa->len, sb->elems, sb->len);
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = tot; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_list_slice(ExpVal lv, ExpVal sv, ExpVal ev) {
    ExpSeq *s = exp_as_list(lv);
    int64_t st = sv.v.i, en = ev.v.i;
    if (st < 0 || en < st || (uint64_t)en > s->len) {
        exp_defect("index_bounds", "list slice out of bounds");
    }
    return exp_seq_make(VAL_LIST, s->elems + st, (size_t)(en - st));
}
static ExpVal exp_list_push(ExpVal lv, ExpVal nv) {
    ExpSeq *s = exp_as_list(lv);
    size_t nl = s->len + 1;
    ExpVal *dst = (ExpVal *)exp_xmalloc(sizeof(ExpVal) * nl);
    if (s->len > 0) memcpy(dst, s->elems, sizeof(ExpVal) * s->len);
    dst[s->len] = nv;
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = nl; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_seq_pop_res(const ExpSeq *s, int mode, int tag) {
    if (mode == 0) return s->len == 0 ? exp_none() : exp_some(s->elems[s->len - 1]);
    if (mode == 2) {
        if (s->len == 0) return exp_none();
        ExpVal rest = exp_seq_make((ExpValKind)tag, s->elems, s->len - 1);
        ExpVal pair[2] = { rest, s->elems[s->len - 1] };
        return exp_some(exp_tup_new(pair, 2));
    }
    size_t nl = s->len > 0 ? s->len - 1 : 0;
    ExpVal rest = exp_seq_make((ExpValKind)tag, s->elems, nl);
    ExpVal popv = s->len > 0 ? exp_some(s->elems[s->len - 1]) : exp_none();
    ExpVal pair[2] = { rest, popv };
    return exp_tup_new(pair, 2);
}
static ExpVal exp_list_reverse(ExpVal lv) {
    ExpSeq *s = exp_as_list(lv);
    ExpVal *dst = s->len > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * s->len) : NULL;
    for (size_t i = 0; i < s->len; i++) dst[i] = s->elems[s->len - 1 - i];
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = s->len; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_list_contains(ExpVal lv, ExpVal target) {
    ExpSeq *s = exp_as_list(lv);
    for (size_t i = 0; i < s->len; i++) if (exp_val_eq(s->elems[i], target)) return exp_bool(true);
    return exp_bool(false);
}
static ExpVal exp_list_index_of(ExpVal lv, ExpVal target, bool as_opt) {
    ExpSeq *s = exp_as_list(lv);
    int64_t found = -1;
    for (size_t i = 0; i < s->len; i++) {
        if (exp_val_eq(s->elems[i], target)) { found = (int64_t)i; break; }
    }
    if (as_opt) return found < 0 ? exp_none() : exp_some(exp_int(found));
    return exp_int(found);
}
static ExpVal exp_list_zip(ExpVal a, ExpVal b) {
    ExpSeq *sa = exp_as_list(a), *sb = exp_as_list(b);
    size_t n = sa->len < sb->len ? sa->len : sb->len;
    ExpVal *dst = n > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * n) : NULL;
    for (size_t i = 0; i < n; i++) {
        ExpVal p[2] = { sa->elems[i], sb->elems[i] };
        dst[i] = exp_tup_new(p, 2);
    }
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = n; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_list_sort_impl(ExpVal lv, bool has_cmp, ExpVal cmp_fn) {
    ExpSeq *s = exp_as_list(lv);
    size_t n = s->len;
    ExpVal *dst = n > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * n) : NULL;
    if (n > 0) memcpy(dst, s->elems, sizeof(ExpVal) * n);
    if (n > 1) {
        ExpVal *buf = (ExpVal *)exp_xmalloc(sizeof(ExpVal) * n);
        for (size_t w = 1; w < n; w *= 2) {
            for (size_t left = 0; left < n; left += w * 2) {
                size_t mid = left + w < n ? left + w : n;
                size_t right = left + w * 2 < n ? left + w * 2 : n;
                size_t i = left, j = mid, k = left;
                while (i < mid && j < right) {
                    int64_t c = 0;
                    if (has_cmp) {
                        ExpVal pair[2] = { dst[i], dst[j] };
                        ExpVal rv = exp_call_closure(cmp_fn, pair, 2, NULL, 0);
                        if (exp_fail_active) { free(buf); free(dst); return exp_unit(); }
                        c = rv.v.i;
                    } else {
                        c = exp_val_cmp(dst[i], dst[j]);
                    }
                    buf[k++] = (c <= 0) ? dst[i++] : dst[j++];
                }
                while (i < mid) buf[k++] = dst[i++];
                while (j < right) buf[k++] = dst[j++];
                memcpy(dst + left, buf + left, sizeof(ExpVal) * (right - left));
            }
        }
        free(buf);
    }
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = n; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_list_map(ExpVal lv, ExpVal fn) {
    ExpSeq *s = exp_as_list(lv);
    ExpVal *dst = s->len > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * s->len) : NULL;
    for (size_t i = 0; i < s->len; i++) {
        dst[i] = exp_call_closure(fn, &s->elems[i], 1, NULL, 0);
        if (exp_fail_active) { free(dst); return exp_unit(); }
    }
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = s->len; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_list_filter(ExpVal lv, ExpVal fn) {
    ExpSeq *s = exp_as_list(lv);
    ExpVal *dst = s->len > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * s->len) : NULL;
    size_t out_n = 0;
    for (size_t i = 0; i < s->len; i++) {
        ExpVal keep = exp_call_closure(fn, &s->elems[i], 1, NULL, 0);
        if (exp_fail_active) { free(dst); return exp_unit(); }
        if (keep.v.b) dst[out_n++] = s->elems[i];
    }
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = out_n; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_list_fold(ExpVal lv, ExpVal acc, ExpVal fn) {
    ExpSeq *s = exp_as_list(lv);
    for (size_t i = 0; i < s->len; i++) {
        ExpVal pair[2] = { acc, s->elems[i] };
        acc = exp_call_closure(fn, pair, 2, NULL, 0);
        if (exp_fail_active) return exp_unit();
    }
    return acc;
}
static ExpVal exp_list_each(ExpVal lv, ExpVal fn) {
    ExpSeq *s = exp_as_list(lv);
    for (size_t i = 0; i < s->len; i++) {
        (void)exp_call_closure(fn, &s->elems[i], 1, NULL, 0);
        if (exp_fail_active) return exp_unit();
    }
    return exp_unit();
}
static ExpVal exp_list_any(ExpVal lv, ExpVal fn) {
    ExpSeq *s = exp_as_list(lv);
    for (size_t i = 0; i < s->len; i++) {
        ExpVal rv = exp_call_closure(fn, &s->elems[i], 1, NULL, 0);
        if (exp_fail_active) return exp_unit();
        if (rv.v.b) return exp_bool(true);
    }
    return exp_bool(false);
}
static ExpVal exp_list_all(ExpVal lv, ExpVal fn) {
    ExpSeq *s = exp_as_list(lv);
    for (size_t i = 0; i < s->len; i++) {
        ExpVal rv = exp_call_closure(fn, &s->elems[i], 1, NULL, 0);
        if (exp_fail_active) return exp_unit();
        if (!rv.v.b) return exp_bool(false);
    }
    return exp_bool(true);
}
static ExpVal exp_list_flat_map(ExpVal lv, ExpVal fn) {
    ExpSeq *s = exp_as_list(lv);
    size_t cap = 8, len = 0;
    ExpVal *dst = (ExpVal *)exp_xmalloc(sizeof(ExpVal) * cap);
    for (size_t i = 0; i < s->len; i++) {
        ExpVal sub = exp_call_closure(fn, &s->elems[i], 1, NULL, 0);
        if (exp_fail_active) { free(dst); return exp_unit(); }
        ExpSeq *ss = exp_as_list(sub);
        if (len + ss->len > cap) {
            while (len + ss->len > cap) cap *= 2;
            dst = (ExpVal *)exp_xrealloc(dst, sizeof(ExpVal) * cap);
        }
        if (ss->len > 0) memcpy(dst + len, ss->elems, sizeof(ExpVal) * ss->len);
        len += ss->len;
    }
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = len; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_vec_get(ExpVal vv, ExpVal iv, bool opt) {
    ExpSeq *s = exp_as_vec(vv);
    int64_t idx = iv.v.i;
    if (idx < 0 || (uint64_t)idx >= s->len) {
        if (opt) return exp_none();
        exp_defect("index_bounds", "vector index out of bounds");
    }
    return opt ? exp_some(s->elems[idx]) : s->elems[idx];
}
static ExpVal exp_vec_set(ExpVal vv, ExpVal iv, ExpVal nv) {
    ExpSeq *s = exp_as_vec(vv);
    int64_t idx = iv.v.i;
    if (idx < 0 || (uint64_t)idx >= s->len) {
        exp_defect("index_bounds", "vector set out of bounds");
    }
    ExpVal r = exp_seq_make(VAL_VEC, s->elems, s->len);
    ((ExpSeq *)r.v.p)->elems[idx] = nv;
    return r;
}
static ExpVal exp_vec_push(ExpVal vv, ExpVal nv) {
    ExpSeq *s = exp_as_vec(vv);
    size_t nl = s->len + 1;
    ExpVal *dst = (ExpVal *)exp_xmalloc(sizeof(ExpVal) * nl);
    if (s->len > 0) memcpy(dst, s->elems, sizeof(ExpVal) * s->len);
    dst[s->len] = nv;
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = nl; sq->elems = dst;
    ExpVal r; r.tag = VAL_VEC; r.v.p = sq; return r;
}
static ExpVal exp_vec_slice(ExpVal vv, ExpVal sv, ExpVal ev) {
    ExpSeq *s = exp_as_vec(vv);
    int64_t st = sv.v.i, en = ev.v.i;
    if (st < 0 || en < st || (uint64_t)en > s->len) {
        exp_defect("index_bounds", "vector slice out of bounds");
    }
    return exp_seq_make(VAL_VEC, s->elems + st, (size_t)(en - st));
}
`

@(private = "file")
RT_MAP_STR_BYTES :: `static ExpMap *exp_as_map(ExpVal v) {
    if (v.tag != VAL_MAP || !v.v.p) exp_defect("unreachable", "expected map value");
    return (ExpMap *)v.v.p;
}
static bool exp_map_find(const ExpMapEntry *e, size_t n, ExpVal key, size_t *out_pos) {
    size_t lo = 0, hi = n;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        int64_t c = exp_val_cmp(e[mid].key, key);
        if (c == 0) { *out_pos = mid; return true; }
        if (c < 0) lo = mid + 1; else hi = mid;
    }
    *out_pos = lo;
    return false;
}
static ExpVal exp_map_make(ExpMapEntry *entries, size_t len) {
    ExpMap *m = (ExpMap *)exp_xmalloc(sizeof(ExpMap));
    m->len = len; m->entries = entries;
    ExpVal r; r.tag = VAL_MAP; r.v.p = m; return r;
}
static ExpVal exp_map_set_raw(const ExpMapEntry *src, size_t n, ExpVal key, ExpVal val) {
    size_t pos = 0;
    if (exp_map_find(src, n, key, &pos)) {
        ExpMapEntry *dst = (ExpMapEntry *)exp_xmalloc(sizeof(ExpMapEntry) * n);
        memcpy(dst, src, sizeof(ExpMapEntry) * n);
        dst[pos].val = val;
        return exp_map_make(dst, n);
    }
    ExpMapEntry *dst = (ExpMapEntry *)exp_xmalloc(sizeof(ExpMapEntry) * (n + 1));
    if (pos > 0) memcpy(dst, src, sizeof(ExpMapEntry) * pos);
    dst[pos].key = key; dst[pos].val = val;
    if (pos < n) memcpy(dst + pos + 1, src + pos, sizeof(ExpMapEntry) * (n - pos));
    return exp_map_make(dst, n + 1);
}
static ExpVal exp_map_new(const ExpVal *kv, size_t npairs) {
    ExpVal m = exp_map_make(NULL, 0);
    for (size_t i = 0; i < npairs; i++) {
        ExpMap *cur = (ExpMap *)m.v.p;
        m = exp_map_set_raw(cur->entries, cur->len, kv[i * 2], kv[i * 2 + 1]);
    }
    return m;
}
static ExpVal exp_map_get(ExpVal mv, ExpVal key, bool opt) {
    ExpMap *m = exp_as_map(mv);
    size_t pos = 0;
    if (!exp_map_find(m->entries, m->len, key, &pos)) {
        if (opt) return exp_none();
        exp_defect("missing_key", "map key not found");
    }
    return opt ? exp_some(m->entries[pos].val) : m->entries[pos].val;
}
static ExpVal exp_map_set(ExpVal mv, ExpVal key, ExpVal val) {
    ExpMap *m = exp_as_map(mv);
    return exp_map_set_raw(m->entries, m->len, key, val);
}
static ExpVal exp_map_delete(ExpVal mv, ExpVal key) {
    ExpMap *m = exp_as_map(mv);
    size_t pos = 0;
    if (!exp_map_find(m->entries, m->len, key, &pos)) return mv;
    size_t nl = m->len - 1;
    ExpMapEntry *dst = nl > 0 ? (ExpMapEntry *)exp_xmalloc(sizeof(ExpMapEntry) * nl) : NULL;
    if (pos > 0) memcpy(dst, m->entries, sizeof(ExpMapEntry) * pos);
    if (pos + 1 < m->len) memcpy(dst + pos, m->entries + pos + 1, sizeof(ExpMapEntry) * (nl - pos));
    return exp_map_make(dst, nl);
}
static ExpVal exp_map_contains(ExpVal mv, ExpVal key) {
    ExpMap *m = exp_as_map(mv); size_t pos = 0;
    return exp_bool(exp_map_find(m->entries, m->len, key, &pos));
}
static ExpVal exp_map_proj(ExpVal mv, int mode) {
    ExpMap *m = exp_as_map(mv);
    ExpVal *dst = m->len > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * m->len) : NULL;
    for (size_t i = 0; i < m->len; i++) {
        if (mode == 0) dst[i] = m->entries[i].key;
        else if (mode == 1) dst[i] = m->entries[i].val;
        else { ExpVal p[2] = { m->entries[i].key, m->entries[i].val }; dst[i] = exp_tup_new(p, 2); }
    }
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = m->len; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_map_merge(ExpVal a, ExpVal b) {
    ExpMap *mb = exp_as_map(b);
    ExpVal cur = a;
    for (size_t i = 0; i < mb->len; i++) {
        cur = exp_map_set(cur, mb->entries[i].key, mb->entries[i].val);
    }
    return cur;
}
static ExpVal exp_map_from_list(ExpVal lv) {
    ExpSeq *s = exp_as_list(lv);
    ExpVal cur = exp_map_make(NULL, 0);
    for (size_t i = 0; i < s->len; i++) {
        ExpVal k = exp_tup_get(s->elems[i], 0);
        ExpVal v = exp_tup_get(s->elems[i], 1);
        cur = exp_map_set(cur, k, v);
    }
    return cur;
}

static ExpStr *exp_as_str(ExpVal v) {
    if (v.tag != VAL_STR || !v.v.p) exp_defect("unreachable", "expected string value");
    return (ExpStr *)v.v.p;
}
static ExpVal exp_str_concat(const ExpVal *parts, size_t n) {
    ExpSB sb; exp_sb_init(&sb);
    for (size_t i = 0; i < n; i++) {
        if (parts[i].tag == VAL_STR) {
            ExpStr *s = (ExpStr *)parts[i].v.p;
            exp_sb_push(&sb, s->data, s->len);
        } else {
            exp_write_val_show_depth(&sb, parts[i], false, 0);
        }
    }
    return exp_sb_finish(&sb);
}
static int64_t exp_memfind(const char *hay, size_t hlen, const char *ndl, size_t nlen) {
    if (nlen == 0) return 0;
    if (nlen > hlen) return -1;
    for (size_t i = 0; i + nlen <= hlen; i++) {
        if (memcmp(hay + i, ndl, nlen) == 0) return (int64_t)i;
    }
    return -1;
}
static ExpVal exp_str_contains(ExpVal a, ExpVal b) {
    ExpStr *sa = exp_as_str(a), *sb = exp_as_str(b);
    return exp_bool(exp_memfind(sa->data, sa->len, sb->data, sb->len) >= 0);
}
static ExpVal exp_str_starts_with(ExpVal a, ExpVal b) {
    ExpStr *sa = exp_as_str(a), *sb = exp_as_str(b);
    return exp_bool(sb->len <= sa->len && memcmp(sa->data, sb->data, sb->len) == 0);
}
static ExpVal exp_str_ends_with(ExpVal a, ExpVal b) {
    ExpStr *sa = exp_as_str(a), *sb = exp_as_str(b);
    return exp_bool(
        sb->len <= sa->len && memcmp(sa->data + sa->len - sb->len, sb->data, sb->len) == 0
    );
}
static ExpVal exp_str_index_of(ExpVal a, ExpVal b, bool as_opt) {
    ExpStr *sa = exp_as_str(a), *sb = exp_as_str(b);
    int64_t off = exp_memfind(sa->data, sa->len, sb->data, sb->len);
    int64_t ri = off >= 0 ? (int64_t)exp_utf8_rune_count(sa->data, (size_t)off) : -1;
    if (as_opt) return ri < 0 ? exp_none() : exp_some(exp_int(ri));
    return exp_int(ri);
}
static ExpVal exp_str_slice(ExpVal sv, ExpVal stv, ExpVal env) {
    ExpStr *s = exp_as_str(sv);
    int64_t st = stv.v.i, en = env.v.i;
    int64_t rc = (int64_t)exp_utf8_rune_count(s->data, s->len);
    if (st < 0 || en < st || en > rc) exp_defect("index_bounds", "string slice out of bounds");
    size_t b_st = 0, b_en = 0, pos = 0; int64_t idx = 0;
    while (pos < s->len && idx < en) {
        if (idx == st) b_st = pos;
        uint32_t cp = 0; size_t w = exp_utf8_decode(s->data + pos, s->len - pos, &cp);
        pos += w > 0 ? w : 1; idx++;
    }
    if (st == en) b_st = pos;
    b_en = pos;
    return exp_str_from_buf(s->data + b_st, b_en - b_st);
}
static bool exp_is_space_cp(uint32_t cp) {
    return cp == ' ' || (cp >= '\t' && cp <= '\r') || cp == 0x85 || cp == 0xA0 ||
        (cp >= 0x2000 && cp <= 0x200A) || cp == 0x2028 || cp == 0x2029 ||
        cp == 0x202F || cp == 0x205F || cp == 0x3000;
}
static ExpVal exp_str_trim(ExpVal sv) {
    ExpStr *s = exp_as_str(sv);
    size_t st = 0;
    while (st < s->len) {
        uint32_t cp = 0; size_t w = exp_utf8_decode(s->data + st, s->len - st, &cp);
        if (!exp_is_space_cp(cp)) break;
        st += w > 0 ? w : 1;
    }
    size_t en = st, pos = st;
    while (pos < s->len) {
        uint32_t cp = 0; size_t w = exp_utf8_decode(s->data + pos, s->len - pos, &cp);
        size_t next = pos + (w > 0 ? w : 1);
        if (!exp_is_space_cp(cp)) en = next;
        pos = next;
    }
    return exp_str_from_buf(s->data + st, en - st);
}
static ExpVal exp_str_case(ExpVal sv, bool upper) {
    ExpStr *s = exp_as_str(sv);
    ExpSB sb; exp_sb_init(&sb);
    size_t pos = 0;
    while (pos < s->len) {
        uint32_t cp = 0; size_t w = exp_utf8_decode(s->data + pos, s->len - pos, &cp);
        pos += w > 0 ? w : 1;
        if (upper && cp >= 'a' && cp <= 'z') cp -= 32;
        else if (!upper && cp >= 'A' && cp <= 'Z') cp += 32;
        char enc[4]; size_t ew = exp_utf8_encode(cp, enc);
        exp_sb_push(&sb, enc, ew);
    }
    return exp_sb_finish(&sb);
}
static ExpVal exp_str_split(ExpVal sv, ExpVal sepv) {
    ExpStr *s = exp_as_str(sv), *sep = exp_as_str(sepv);
    if (sep->len == 0) {
        size_t rc = exp_utf8_rune_count(s->data, s->len);
        ExpVal *dst = rc > 0 ? (ExpVal *)exp_xmalloc(sizeof(ExpVal) * rc) : NULL;
        size_t pos = 0, idx = 0;
        while (pos < s->len) {
            uint32_t cp = 0; size_t w = exp_utf8_decode(s->data + pos, s->len - pos, &cp);
            size_t step = w > 0 ? w : 1;
            dst[idx++] = exp_str_from_buf(s->data + pos, step);
            pos += step;
        }
        ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
        sq->len = rc; sq->elems = dst;
        ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
    }
    size_t cnt = 1, scan = 0;
    for (;;) {
        int64_t off = exp_memfind(s->data + scan, s->len - scan, sep->data, sep->len);
        if (off < 0) break;
        cnt++; scan += (size_t)off + sep->len;
    }
    ExpVal *dst = (ExpVal *)exp_xmalloc(sizeof(ExpVal) * cnt);
    size_t pos = 0;
    for (size_t i = 0; i < cnt; i++) {
        int64_t off = exp_memfind(s->data + pos, s->len - pos, sep->data, sep->len);
        size_t en = off >= 0 ? (pos + (size_t)off) : s->len;
        dst[i] = exp_str_from_buf(s->data + pos, en - pos);
        pos = en + sep->len;
    }
    ExpSeq *sq = (ExpSeq *)exp_xmalloc(sizeof(ExpSeq));
    sq->len = cnt; sq->elems = dst;
    ExpVal r; r.tag = VAL_LIST; r.v.p = sq; return r;
}
static ExpVal exp_str_join(ExpVal a, ExpVal b) {
    ExpVal lv = a.tag == VAL_LIST ? a : b;
    ExpVal sv = a.tag == VAL_LIST ? b : a;
    ExpSeq *sq = exp_as_list(lv);
    ExpStr *sep = sv.tag == VAL_STR ? (ExpStr *)sv.v.p : NULL;
    ExpSB sb; exp_sb_init(&sb);
    for (size_t i = 0; i < sq->len; i++) {
        if (i > 0 && sep) exp_sb_push(&sb, sep->data, sep->len);
        if (sq->elems[i].tag == VAL_STR) {
            ExpStr *es = (ExpStr *)sq->elems[i].v.p;
            exp_sb_push(&sb, es->data, es->len);
        } else {
            exp_write_val_show_depth(&sb, sq->elems[i], false, 0);
        }
    }
    return exp_sb_finish(&sb);
}
static ExpVal exp_str_replace(ExpVal sv, ExpVal ov, ExpVal rv) {
    ExpStr *s = exp_as_str(sv), *old = exp_as_str(ov), *rep = exp_as_str(rv);
    if (old->len == 0) return sv;
    ExpSB sb; exp_sb_init(&sb);
    size_t pos = 0;
    for (;;) {
        int64_t off = exp_memfind(s->data + pos, s->len - pos, old->data, old->len);
        if (off < 0) { exp_sb_push(&sb, s->data + pos, s->len - pos); break; }
        exp_sb_push(&sb, s->data + pos, (size_t)off);
        exp_sb_push(&sb, rep->data, rep->len);
        pos += (size_t)off + old->len;
    }
    return exp_sb_finish(&sb);
}
static ExpVal exp_str_to_int(ExpVal sv) {
    ExpStr *s = exp_as_str(sv);
    if (s->len == 0) return exp_none();
    size_t pos = 0; bool neg = false;
    if (s->data[pos] == '-') { neg = true; pos++; }
    else if (s->data[pos] == '+') { pos++; }
    if (pos >= s->len) return exp_none();
    uint64_t lim = neg ? ((uint64_t)INT64_MAX + 1ULL) : (uint64_t)INT64_MAX;
    uint64_t acc = 0;
    while (pos < s->len) {
        char c = s->data[pos++];
        if (c < '0' || c > '9') return exp_none();
        uint64_t d = (uint64_t)(c - '0');
        if (acc > (lim - d) / 10ULL) return exp_none();
        acc = acc * 10ULL + d;
    }
    if (neg) {
        if (acc == (uint64_t)INT64_MAX + 1ULL) return exp_some(exp_int(INT64_MIN));
        return exp_some(exp_int(-(int64_t)acc));
    }
    return exp_some(exp_int((int64_t)acc));
}
static ExpVal exp_str_to_float(ExpVal sv) {
    ExpStr *s = exp_as_str(sv);
    if (s->len == 0) return exp_none();
    if (s->data[0] == ' ' || s->data[0] == '\t' || s->data[0] == '\n' || s->data[0] == '\r') {
        return exp_none();
    }
    if (memchr(s->data, '\0', s->len) != NULL) return exp_none();
    char *end = NULL;
    double v = strtod(s->data, &end);
    if (end != s->data + s->len) return exp_none();
    return exp_some(exp_float(v));
}
static ExpVal exp_bytes_to_str(ExpVal bv, bool as_opt) {
    if (bv.tag != VAL_BYTES || !bv.v.p) exp_defect("unreachable", "expected bytes value");
    ExpBytes *b = (ExpBytes *)bv.v.p;
    if (!exp_utf8_valid(b->data, b->len)) {
        if (as_opt) return exp_none();
        exp_defect("panic", "invalid utf-8 bytes");
    }
    ExpVal s = exp_str_from_buf((const char *)b->data, b->len);
    return as_opt ? exp_some(s) : s;
}
static ExpVal exp_str_to_bytes(ExpVal sv) {
    ExpStr *s = exp_as_str(sv);
    return exp_bytes_from_buf((const uint8_t *)s->data, s->len);
}
static ExpVal exp_bytes_new(const ExpVal *args, size_t nargs) {
    if (nargs == 0) return exp_bytes_from_buf(NULL, 0);
    if (nargs == 1 && args[0].tag == VAL_LIST) {
        ExpSeq *sq = exp_as_list(args[0]);
        ExpBytes *b = (ExpBytes *)exp_xmalloc(sizeof(ExpBytes));
        b->len = sq->len;
        b->data = sq->len > 0 ? (uint8_t *)exp_xmalloc(sq->len) : NULL;
        for (size_t i = 0; i < sq->len; i++) b->data[i] = (uint8_t)(sq->elems[i].v.i & 0xFF);
        ExpVal r; r.tag = VAL_BYTES; r.v.p = b; return r;
    }
    if (nargs == 1 && args[0].tag == VAL_INT) {
        int64_t n = args[0].v.i;
        if (n < 0 || n > (int64_t)UINT32_MAX) exp_defect("index_bounds", "invalid bytes length");
        ExpBytes *b = (ExpBytes *)exp_xmalloc(sizeof(ExpBytes));
        b->len = (size_t)n;
        b->data = n > 0 ? (uint8_t *)exp_xcalloc((size_t)n, 1) : NULL;
        ExpVal r; r.tag = VAL_BYTES; r.v.p = b; return r;
    }
    ExpBytes *b = (ExpBytes *)exp_xmalloc(sizeof(ExpBytes));
    b->len = nargs;
    b->data = (uint8_t *)exp_xmalloc(nargs);
    for (size_t i = 0; i < nargs; i++) b->data[i] = (uint8_t)(args[i].v.i & 0xFF);
    ExpVal r; r.tag = VAL_BYTES; r.v.p = b; return r;
}
static ExpVal exp_bytes_get(ExpVal bv, ExpVal iv, bool as_opt) {
    if (bv.tag != VAL_BYTES || !bv.v.p) exp_defect("unreachable", "expected bytes value");
    ExpBytes *b = (ExpBytes *)bv.v.p;
    int64_t idx = iv.v.i;
    if (idx < 0 || (uint64_t)idx >= b->len) {
        if (as_opt) return exp_none();
        exp_defect("index_bounds", "bytes index out of bounds");
    }
    ExpVal r = exp_int((int64_t)b->data[idx]);
    return as_opt ? exp_some(r) : r;
}
static ExpVal exp_bytes_set(ExpVal bv, ExpVal iv, ExpVal nv) {
    if (bv.tag != VAL_BYTES || !bv.v.p) exp_defect("unreachable", "expected bytes value");
    ExpBytes *b = (ExpBytes *)bv.v.p;
    int64_t idx = iv.v.i;
    if (idx < 0 || (uint64_t)idx >= b->len) exp_defect("index_bounds", "bytes set out of bounds");
    ExpVal r = exp_bytes_from_buf(b->data, b->len);
    ((ExpBytes *)r.v.p)->data[idx] = (uint8_t)(nv.v.i & 0xFF);
    return r;
}
static ExpVal exp_bytes_slice(ExpVal bv, ExpVal sv, ExpVal ev) {
    if (bv.tag != VAL_BYTES || !bv.v.p) exp_defect("unreachable", "expected bytes value");
    ExpBytes *b = (ExpBytes *)bv.v.p;
    int64_t st = sv.v.i, en = ev.v.i;
    if (st < 0 || en < st || (uint64_t)en > b->len) {
        exp_defect("index_bounds", "bytes slice out of bounds");
    }
    return exp_bytes_from_buf(b->data + st, (size_t)(en - st));
}
static ExpVal exp_bytes_concat(ExpVal a, ExpVal b) {
    if (a.tag != VAL_BYTES || b.tag != VAL_BYTES) exp_defect("unreachable", "expected bytes");
    ExpBytes *ba = (ExpBytes *)a.v.p, *bb = (ExpBytes *)b.v.p;
    size_t tot = ba->len + bb->len;
    uint8_t *dst = tot > 0 ? (uint8_t *)exp_xmalloc(tot) : NULL;
    if (ba->len > 0) memcpy(dst, ba->data, ba->len);
    if (bb->len > 0) memcpy(dst + ba->len, bb->data, bb->len);
    ExpBytes *nb = (ExpBytes *)exp_xmalloc(sizeof(ExpBytes));
    nb->len = tot; nb->data = dst;
    ExpVal r; r.tag = VAL_BYTES; r.v.p = nb; return r;
}
`

@(private = "file")
RT_ITER :: `typedef struct {
    ExpVal coll;
    size_t idx;
    int64_t cur_i64;
    int64_t end_i64;
    bool inclusive;
    bool done;
} ExpIter;

static ExpIter exp_iter_init(ExpVal coll) {
    ExpIter it;
    memset(&it, 0, sizeof(it));
    it.coll = coll;
    if (coll.tag == VAL_RANGE && coll.v.p) {
        ExpRange *r = (ExpRange *)coll.v.p;
        it.cur_i64 = r->start;
        it.end_i64 = r->end;
        it.inclusive = r->inclusive;
        it.done = r->inclusive ? (r->start > r->end) : (r->start >= r->end);
    }
    return it;
}

static bool exp_iter_next(ExpIter *it, ExpVal *out) {
    switch ((ExpValKind)it->coll.tag) {
    case VAL_LIST: case VAL_VEC: {
        ExpSeq *sq = (ExpSeq *)it->coll.v.p;
        if (!sq || it->idx >= sq->len) return false;
        *out = sq->elems[it->idx++];
        return true;
    }
    case VAL_BYTES: {
        ExpBytes *b = (ExpBytes *)it->coll.v.p;
        if (!b || it->idx >= b->len) return false;
        *out = exp_int((int64_t)b->data[it->idx++]);
        return true;
    }
    case VAL_MAP: {
        ExpMap *m = (ExpMap *)it->coll.v.p;
        if (!m || it->idx >= m->len) return false;
        ExpVal p[2] = { m->entries[it->idx].key, m->entries[it->idx].val };
        it->idx++;
        *out = exp_tup_new(p, 2);
        return true;
    }
    case VAL_STR: {
        ExpStr *s = (ExpStr *)it->coll.v.p;
        if (!s || it->idx >= s->len) return false;
        uint32_t cp = 0;
        size_t w = exp_utf8_decode(s->data + it->idx, s->len - it->idx, &cp);
        size_t step = w > 0 ? w : 1;
        *out = exp_str_from_buf(s->data + it->idx, step);
        it->idx += step;
        return true;
    }
    case VAL_RANGE: {
        if (it->done) return false;
        *out = exp_int(it->cur_i64);
        if ((it->inclusive && it->cur_i64 >= it->end_i64) ||
            (!it->inclusive && it->cur_i64 + 1 >= it->end_i64)) {
            it->done = true;
        } else {
            it->cur_i64 += 1;
        }
        return true;
    }
    default:
        return false;
    }
}
`

@(private = "package")
emit_runtime_data :: proc(out: ^base.Byte_Builder) -> bool {
	return base.push_string(out, RT_AGG) &&
		base.push_string(out, RT_CALL_EFF) &&
		base.push_string(out, RT_LIST_VEC) &&
		base.push_string(out, RT_MAP_STR_BYTES) &&
		base.push_string(out, RT_ITER)
}

@(private = "package")
emit_full_c_runtime :: proc(out: ^base.Byte_Builder) -> (u32, u32, bool) {
	start_bytes := out.len_bytes
	ok := emit_runtime_core(out) && emit_runtime_fmt(out) && emit_runtime_data(out)
	if !ok {
		return 0, 0, false
	}
	return 1, out.len_bytes - start_bytes, true
}
