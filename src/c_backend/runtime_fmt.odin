package c_backend

import "exp:base"

@(private = "file")
RT_SB_UTF8 :: `typedef struct { char *data; size_t len; size_t cap; } ExpSB;

static void exp_sb_init(ExpSB *sb) {
    sb->cap = 64; sb->len = 0;
    sb->data = (char *)exp_xmalloc(sb->cap);
    sb->data[0] = '\0';
}
static void exp_sb_grow(ExpSB *sb, size_t add) {
    if (sb->len + add + 1 <= sb->cap) return;
    size_t nc = sb->cap * 2;
    while (nc < sb->len + add + 1) nc *= 2;
    sb->data = (char *)exp_xrealloc(sb->data, nc);
    sb->cap = nc;
}
static void exp_sb_push(ExpSB *sb, const char *s, size_t n) {
    if (n == 0) return;
    exp_sb_grow(sb, n);
    memcpy(sb->data + sb->len, s, n);
    sb->len += n;
    sb->data[sb->len] = '\0';
}
static void exp_sb_cstr(ExpSB *sb, const char *s) { exp_sb_push(sb, s, strlen(s)); }
static void exp_sb_ch(ExpSB *sb, char c) { exp_sb_push(sb, &c, 1); }
static void exp_sb_rep(ExpSB *sb, char c, size_t n) {
    if (n == 0) return;
    exp_sb_grow(sb, n);
    memset(sb->data + sb->len, c, n);
    sb->len += n;
    sb->data[sb->len] = '\0';
}
static void exp_sb_i64(ExpSB *sb, int64_t v) {
    char b[32]; int n = snprintf(b, sizeof(b), "%" PRId64, v);
    if (n > 0) exp_sb_push(sb, b, (size_t)n);
}
static void exp_sb_u64(ExpSB *sb, uint64_t v) {
    char b[32]; int n = snprintf(b, sizeof(b), "%" PRIu64, v);
    if (n > 0) exp_sb_push(sb, b, (size_t)n);
}
static ExpVal exp_sb_finish(ExpSB *sb) {
    ExpVal r = exp_str_from_buf(sb->data, sb->len);
    free(sb->data); sb->data = NULL; sb->len = sb->cap = 0;
    return r;
}

static size_t exp_utf8_decode(const char *s, size_t len, uint32_t *cp) {
    if (len == 0) { *cp = 0; return 0; }
    uint8_t c0 = (uint8_t)s[0];
    if (c0 < 0x80) { *cp = c0; return 1; }
    if ((c0 & 0xE0) == 0xC0 && len >= 2) {
        uint8_t c1 = (uint8_t)s[1];
        if ((c1 & 0xC0) == 0x80) {
            uint32_t r = ((uint32_t)(c0 & 0x1F) << 6) | (uint32_t)(c1 & 0x3F);
            if (r >= 0x80) { *cp = r; return 2; }
        }
    } else if ((c0 & 0xF0) == 0xE0 && len >= 3) {
        uint8_t c1 = (uint8_t)s[1], c2 = (uint8_t)s[2];
        if ((c1 & 0xC0) == 0x80 && (c2 & 0xC0) == 0x80) {
            uint32_t r = ((uint32_t)(c0 & 0x0F) << 12) |
                ((uint32_t)(c1 & 0x3F) << 6) | (uint32_t)(c2 & 0x3F);
            if (r >= 0x800 && !(r >= 0xD800 && r <= 0xDFFF)) { *cp = r; return 3; }
        }
    } else if ((c0 & 0xF8) == 0xF0 && len >= 4) {
        uint8_t c1 = (uint8_t)s[1], c2 = (uint8_t)s[2], c3 = (uint8_t)s[3];
        if ((c1 & 0xC0) == 0x80 && (c2 & 0xC0) == 0x80 && (c3 & 0xC0) == 0x80) {
            uint32_t r = ((uint32_t)(c0 & 0x07) << 18) | ((uint32_t)(c1 & 0x3F) << 12) |
                ((uint32_t)(c2 & 0x3F) << 6) | (uint32_t)(c3 & 0x3F);
            if (r >= 0x10000 && r <= 0x10FFFF) { *cp = r; return 4; }
        }
    }
    *cp = 0xFFFD;
    return 1;
}

static size_t exp_utf8_encode(uint32_t cp, char out[4]) {
    if (cp < 0x80) { out[0] = (char)cp; return 1; }
    if (cp < 0x800) {
        out[0] = (char)(0xC0 | (cp >> 6));
        out[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        out[0] = (char)(0xE0 | (cp >> 12));
        out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | (cp >> 18));
    out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    out[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

static bool exp_utf8_valid(const uint8_t *s, size_t len) {
    size_t pos = 0;
    while (pos < len) {
        uint8_t c0 = s[pos];
        if (c0 < 0x80) { pos += 1; continue; }
        if ((c0 & 0xE0) == 0xC0) {
            if (pos + 2 > len) return false;
            uint8_t c1 = s[pos + 1];
            if ((c1 & 0xC0) != 0x80) return false;
            uint32_t r = ((uint32_t)(c0 & 0x1F) << 6) | (uint32_t)(c1 & 0x3F);
            if (r < 0x80) return false;
            pos += 2;
        } else if ((c0 & 0xF0) == 0xE0) {
            if (pos + 3 > len) return false;
            uint8_t c1 = s[pos + 1], c2 = s[pos + 2];
            if ((c1 & 0xC0) != 0x80 || (c2 & 0xC0) != 0x80) return false;
            uint32_t r = ((uint32_t)(c0 & 0x0F) << 12) |
                ((uint32_t)(c1 & 0x3F) << 6) | (uint32_t)(c2 & 0x3F);
            if (r < 0x800 || (r >= 0xD800 && r <= 0xDFFF)) return false;
            pos += 3;
        } else if ((c0 & 0xF8) == 0xF0) {
            if (pos + 4 > len) return false;
            uint8_t c1 = s[pos + 1], c2 = s[pos + 2], c3 = s[pos + 3];
            if ((c1 & 0xC0) != 0x80 || (c2 & 0xC0) != 0x80 || (c3 & 0xC0) != 0x80) return false;
            uint32_t r = ((uint32_t)(c0 & 0x07) << 18) | ((uint32_t)(c1 & 0x3F) << 12) |
                ((uint32_t)(c2 & 0x3F) << 6) | (uint32_t)(c3 & 0x3F);
            if (r < 0x10000 || r > 0x10FFFF) return false;
            pos += 4;
        } else {
            return false;
        }
    }
    return true;
}

static size_t exp_utf8_rune_count(const char *s, size_t len) {
    size_t pos = 0, cnt = 0;
    while (pos < len) {
        uint32_t cp = 0;
        size_t w = exp_utf8_decode(s + pos, len - pos, &cp);
        pos += w > 0 ? w : 1;
        cnt += 1;
    }
    return cnt;
}
`

@(private = "file")
RT_FLOAT_FMT :: `static void exp_mul_limbs(uint32_t *limbs, int *n, uint64_t factor) {
    const uint64_t BASE = 1000000000ULL;
    uint64_t carry = 0;
    int cnt = *n;
    for (int i = 0; i < cnt; i++) {
        uint64_t prod = (uint64_t)limbs[i] * factor + carry;
        limbs[i] = (uint32_t)(prod % BASE);
        carry = prod / BASE;
    }
    while (carry > 0) {
        limbs[cnt++] = (uint32_t)(carry % BASE);
        carry /= BASE;
    }
    *n = cnt;
}

static void exp_f64_to_exact_decimal(double abs_v, char *digits_out, int *out_nd, int *out_dp) {
    const uint64_t BASE = 1000000000ULL;
    uint64_t bits = exp_f64_to_u64(abs_v);
    int raw_exp = (int)((bits >> 52) & 0x7FFu);
    uint64_t frac = bits & ((1ULL << 52) - 1ULL);
    uint64_t mant = (raw_exp == 0) ? frac : ((1ULL << 52) | frac);
    int exp2 = (raw_exp == 0) ? -1074 : (raw_exp - 1075);
    while ((mant & 1ULL) == 0) { mant >>= 1; exp2 += 1; }
    uint32_t limbs[96];
    int n_limbs = 0;
    uint64_t rem = mant;
    while (rem > 0) { limbs[n_limbs++] = (uint32_t)(rem % BASE); rem /= BASE; }
    int dp_shift = 0;
    if (exp2 > 0) {
        int e = exp2;
        while (e > 0) {
            int step = e < 29 ? e : 29;
            exp_mul_limbs(limbs, &n_limbs, 1ULL << step);
            e -= step;
        }
    } else if (exp2 < 0) {
        int e = -exp2;
        dp_shift = exp2;
        while (e > 0) {
            int step = e < 13 ? e : 13;
            uint64_t f = 1;
            for (int k = 0; k < step; k++) f *= 5;
            exp_mul_limbs(limbs, &n_limbs, f);
            e -= step;
        }
    }
    int nd = 0;
    char top_buf[12];
    int top_len = 0;
    uint32_t top_v = limbs[n_limbs - 1];
    while (top_v > 0) { top_buf[top_len++] = (char)('0' + (top_v % 10)); top_v /= 10; }
    for (int i = top_len - 1; i >= 0; i--) digits_out[nd++] = top_buf[i];
    for (int li = n_limbs - 2; li >= 0; li--) {
        uint32_t v = limbs[li];
        for (int pos = 8; pos >= 0; pos--) {
            digits_out[nd + pos] = (char)('0' + (v % 10));
            v /= 10;
        }
        nd += 9;
    }
    int dp = nd + dp_shift;
    while (nd > 1 && digits_out[nd - 1] == '0') nd -= 1;
    *out_nd = nd;
    *out_dp = dp;
}

static int exp_round_half_away(char *digits, int nd, int *dp, int keep) {
    if (keep < 0) return 0;
    if (keep == 0) {
        if (nd > 0 && digits[0] >= '5') { digits[0] = '1'; *dp += 1; return 1; }
        return 0;
    }
    if (keep >= nd) return nd;
    if (digits[keep] < '5') return keep;
    for (int i = keep - 1; i >= 0; i--) {
        if (digits[i] < '9') { digits[i] += 1; return keep; }
        digits[i] = '0';
    }
    digits[0] = '1';
    *dp += 1;
    return 1;
}

static void exp_write_float_fixed(ExpSB *sb, double abs_v, int prec) {
    if (abs_v == 0.0) {
        exp_sb_ch(sb, '0');
        if (prec > 0) { exp_sb_ch(sb, '.'); exp_sb_rep(sb, '0', (size_t)prec); }
        return;
    }
    char digits[1024];
    int nd = 0, dp = 0;
    exp_f64_to_exact_decimal(abs_v, digits, &nd, &dp);
    int rd = exp_round_half_away(digits, nd, &dp, dp + prec);
    if (rd == 0) {
        exp_sb_ch(sb, '0');
        if (prec > 0) { exp_sb_ch(sb, '.'); exp_sb_rep(sb, '0', (size_t)prec); }
        return;
    }
    if (dp <= 0) {
        exp_sb_cstr(sb, "0.");
        exp_sb_rep(sb, '0', (size_t)(-dp));
        exp_sb_push(sb, digits, (size_t)rd);
        int trail = prec - (-dp) - rd;
        if (trail > 0) exp_sb_rep(sb, '0', (size_t)trail);
        return;
    }
    if (dp <= rd) {
        exp_sb_push(sb, digits, (size_t)dp);
    } else {
        exp_sb_push(sb, digits, (size_t)rd);
        exp_sb_rep(sb, '0', (size_t)(dp - rd));
    }
    if (prec == 0) return;
    exp_sb_ch(sb, '.');
    if (dp < rd) {
        int frac_n = rd - dp;
        exp_sb_push(sb, digits + dp, (size_t)frac_n);
        if (prec > frac_n) exp_sb_rep(sb, '0', (size_t)(prec - frac_n));
    } else {
        exp_sb_rep(sb, '0', (size_t)prec);
    }
}

static void exp_write_float_exp(ExpSB *sb, double abs_v, int prec, bool upper) {
    char ec = upper ? 'E' : 'e';
    if (abs_v == 0.0) {
        exp_sb_ch(sb, '0');
        if (prec > 0) { exp_sb_ch(sb, '.'); exp_sb_rep(sb, '0', (size_t)prec); }
        exp_sb_ch(sb, ec); exp_sb_cstr(sb, "+0");
        return;
    }
    char digits[1024];
    int nd = 0, dp = 0;
    exp_f64_to_exact_decimal(abs_v, digits, &nd, &dp);
    int rd = exp_round_half_away(digits, nd, &dp, prec + 1);
    exp_sb_ch(sb, digits[0]);
    if (prec > 0) {
        exp_sb_ch(sb, '.');
        if (rd > 1) exp_sb_push(sb, digits + 1, (size_t)(rd - 1));
        int trail = prec - (rd - 1);
        if (trail > 0) exp_sb_rep(sb, '0', (size_t)trail);
    }
    int ev = dp - 1;
    exp_sb_ch(sb, ec);
    exp_sb_ch(sb, ev >= 0 ? '+' : '-');
    exp_sb_u64(sb, (uint64_t)(ev >= 0 ? ev : -ev));
}

static void exp_write_float_canonical(ExpSB *sb, double raw_v) {
    double v = exp_canon_f64(raw_v);
    if (isnan(v)) { exp_sb_cstr(sb, "NaN"); return; }
    if (isinf(v)) { exp_sb_cstr(sb, v < 0 ? "-Infinity" : "Infinity"); return; }
    if (exp_f64_to_u64(v) == 0x8000000000000000ULL) { exp_sb_cstr(sb, "-0"); return; }
    if (v == 0.0) { exp_sb_ch(sb, '0'); return; }
    double abs_v = v;
    if (v < 0.0) { exp_sb_ch(sb, '-'); abs_v = -v; }
    char sci[64];
    sci[0] = '\0';
    for (int p = 0; p <= 16; p++) {
        snprintf(sci, sizeof(sci), "%.*e", p, abs_v);
        if (strtod(sci, NULL) == abs_v) break;
    }
    char digits[64];
    int k = 0;
    size_t exp_pos = strlen(sci);
    for (size_t i = 0; sci[i] != '\0'; i++) {
        if (sci[i] == 'e' || sci[i] == 'E') { exp_pos = i; break; }
        if (sci[i] >= '0' && sci[i] <= '9' && k < 63) digits[k++] = sci[i];
    }
    while (k > 1 && digits[k - 1] == '0') k--;
    int ev = 0;
    if (sci[exp_pos] != '\0') ev = atoi(sci + exp_pos + 1);
    int n = ev + 1;
    if (k <= n && n <= 21) {
        exp_sb_push(sb, digits, (size_t)k);
        exp_sb_rep(sb, '0', (size_t)(n - k));
        return;
    }
    if (0 < n && n <= 21) {
        exp_sb_push(sb, digits, (size_t)n);
        exp_sb_ch(sb, '.');
        exp_sb_push(sb, digits + n, (size_t)(k - n));
        return;
    }
    if (-6 < n && n <= 0) {
        exp_sb_cstr(sb, "0.");
        exp_sb_rep(sb, '0', (size_t)(-n));
        exp_sb_push(sb, digits, (size_t)k);
        return;
    }
    exp_sb_ch(sb, digits[0]);
    if (k > 1) { exp_sb_ch(sb, '.'); exp_sb_push(sb, digits + 1, (size_t)(k - 1)); }
    int e_out = n - 1;
    exp_sb_ch(sb, 'e');
    exp_sb_ch(sb, e_out >= 0 ? '+' : '-');
    exp_sb_u64(sb, (uint64_t)(e_out >= 0 ? e_out : -e_out));
}
`

@(private = "file")
RT_SHOW_FMT :: `static const ExpCtorMeta *exp_find_ctor_meta(uint32_t type_id, uint32_t tag);

static void exp_write_quoted_str(ExpSB *sb, const ExpStr *s) {
    exp_sb_ch(sb, '"');
    for (size_t i = 0; i < s->len; i++) {
        unsigned char c = (unsigned char)s->data[i];
        if (c == '"') exp_sb_cstr(sb, "\\\"");
        else if (c == '\\') exp_sb_cstr(sb, "\\\\");
        else if (c == '\n') exp_sb_cstr(sb, "\\n");
        else if (c == '\r') exp_sb_cstr(sb, "\\r");
        else if (c == '\t') exp_sb_cstr(sb, "\\t");
        else if (c == 0) exp_sb_cstr(sb, "\\0");
        else exp_sb_ch(sb, (char)c);
    }
    exp_sb_ch(sb, '"');
}

static void exp_write_val_show_depth(ExpSB *sb, ExpVal v, bool quote_str, int depth) {
    if (depth >= 256) { exp_sb_cstr(sb, "..."); return; }
    switch ((ExpValKind)v.tag) {
    case VAL_UNIT: exp_sb_cstr(sb, "()"); return;
    case VAL_BOOL: exp_sb_cstr(sb, v.v.b ? "true" : "false"); return;
    case VAL_INT: exp_sb_i64(sb, v.v.i); return;
    case VAL_FLOAT: exp_write_float_canonical(sb, v.v.f); return;
    case VAL_STR: {
        ExpStr *s = (ExpStr *)v.v.p;
        if (quote_str) exp_write_quoted_str(sb, s);
        else exp_sb_push(sb, s->data, s->len);
        return;
    }
    case VAL_BYTES: {
        ExpBytes *b = (ExpBytes *)v.v.p;
        exp_sb_cstr(sb, "Bytes([");
        for (size_t i = 0; i < b->len; i++) {
            if (i > 0) exp_sb_cstr(sb, ", ");
            exp_sb_u64(sb, b->data[i]);
        }
        exp_sb_cstr(sb, "])");
        return;
    }
    case VAL_REC: {
        ExpRec *r = (ExpRec *)v.v.p;
        if (!r || r->len == 0) { exp_sb_cstr(sb, "{}"); return; }
        exp_sb_cstr(sb, "{ ");
        for (size_t i = 0; i < r->len; i++) {
            if (i > 0) exp_sb_cstr(sb, ", ");
            exp_sb_cstr(sb, r->fields[i].name);
            if (r->fields[i].occ > 0) { exp_sb_ch(sb, '$'); exp_sb_u64(sb, r->fields[i].occ); }
            exp_sb_cstr(sb, ": ");
            exp_write_val_show_depth(sb, r->fields[i].val, true, depth + 1);
        }
        exp_sb_cstr(sb, " }");
        return;
    }
    case VAL_TUP: case VAL_LIST: case VAL_VEC: {
        ExpSeq *sq = (ExpSeq *)v.v.p;
        const char *op = v.tag == VAL_TUP ? "(" : (v.tag == VAL_LIST ? "[" : "Vector([");
        const char *cl = v.tag == VAL_TUP ? ")" : (v.tag == VAL_LIST ? "]" : "])");
        exp_sb_cstr(sb, op);
        for (size_t i = 0; sq && i < sq->len; i++) {
            if (i > 0) exp_sb_cstr(sb, ", ");
            exp_write_val_show_depth(sb, sq->elems[i], true, depth + 1);
        }
        exp_sb_cstr(sb, cl);
        return;
    }
    case VAL_VAR: {
        ExpVar *vr = (ExpVar *)v.v.p;
        const ExpCtorMeta *cm = exp_find_ctor_meta(vr->type_id, vr->tag);
        if (cm && cm->name && cm->name[0]) exp_sb_cstr(sb, cm->name);
        else { exp_sb_cstr(sb, "Tag#"); exp_sb_u64(sb, vr->tag); }
        if (vr->len == 0) return;
        exp_sb_ch(sb, '(');
        for (size_t i = 0; i < vr->len; i++) {
            if (i > 0) exp_sb_cstr(sb, ", ");
            if (cm && cm->has_named && i < cm->nfields && cm->field_names) {
                exp_sb_cstr(sb, cm->field_names[i]);
                exp_sb_cstr(sb, ": ");
            }
            exp_write_val_show_depth(sb, vr->fields[i], true, depth + 1);
        }
        exp_sb_ch(sb, ')');
        return;
    }
    case VAL_NONE: exp_sb_cstr(sb, "None"); return;
    case VAL_SOME:
        exp_sb_cstr(sb, "Some(");
        exp_write_val_show_depth(sb, *(ExpVal *)v.v.p, true, depth + 1);
        exp_sb_ch(sb, ')');
        return;
    case VAL_MAP: {
        ExpMap *mp = (ExpMap *)v.v.p;
        if (!mp || mp->len == 0) { exp_sb_cstr(sb, "[:]"); return; }
        exp_sb_ch(sb, '[');
        for (size_t i = 0; i < mp->len; i++) {
            if (i > 0) exp_sb_cstr(sb, ", ");
            exp_write_val_show_depth(sb, mp->entries[i].key, true, depth + 1);
            exp_sb_cstr(sb, ": ");
            exp_write_val_show_depth(sb, mp->entries[i].val, true, depth + 1);
        }
        exp_sb_ch(sb, ']');
        return;
    }
    case VAL_REF:
        exp_sb_cstr(sb, "Ref(#");
        exp_sb_u64(sb, ((ExpRef *)v.v.p)->id);
        exp_sb_ch(sb, ')');
        return;
    case VAL_RANGE: {
        ExpRange *rg = (ExpRange *)v.v.p;
        exp_sb_i64(sb, rg->start);
        exp_sb_cstr(sb, rg->inclusive ? "..=" : "..");
        exp_sb_i64(sb, rg->end);
        return;
    }
    case VAL_ERR:
        exp_sb_cstr(sb, "Error(");
        exp_write_val_show_depth(sb, ((ExpErr *)v.v.p)->payload, true, depth + 1);
        exp_sb_ch(sb, ')');
        return;
    case VAL_CLOSURE: exp_sb_cstr(sb, "<fn>"); return;
    case VAL_DICT: exp_sb_cstr(sb, "<dict>"); return;
    case VAL_HANDLER: exp_sb_cstr(sb, "<handler>"); return;
    case VAL_NIL: exp_sb_cstr(sb, "()"); return;
    }
}

static ExpVal exp_val_show_str(ExpVal v) {
    ExpSB sb; exp_sb_init(&sb);
    exp_write_val_show_depth(&sb, v, false, 0);
    return exp_sb_finish(&sb);
}

static ExpVal exp_print_val(ExpVal v) {
    if (v.tag == VAL_STR) {
        ExpStr *s = (ExpStr *)v.v.p;
        if (s->len > 0) fwrite(s->data, 1, s->len, stdout);
        fputc('\n', stdout);
        return exp_unit();
    }
    ExpSB sb; exp_sb_init(&sb);
    exp_write_val_show_depth(&sb, v, false, 0);
    if (sb.len > 0) fwrite(sb.data, 1, sb.len, stdout);
    fputc('\n', stdout);
    free(sb.data);
    return exp_unit();
}
`

@(private = "file")
RT_FMT_SPEC :: `typedef struct {
    uint32_t fill;
    bool has_fill;
    char align;
    char sign;
    bool alt;
    bool zpad;
    bool has_width;
    int width;
    bool has_prec;
    int prec;
    char kind;
} ExpFmtSpec;

static bool exp_parse_fmt_spec(const char *s, size_t n, ExpFmtSpec *sp) {
    memset(sp, 0, sizeof(*sp));
    sp->fill = ' ';
    size_t pos = 0;
    if (n > 0) {
        uint32_t r0 = 0;
        size_t w0 = exp_utf8_decode(s, n, &r0);
        if (w0 < n && (s[w0] == '<' || s[w0] == '^' || s[w0] == '>')) {
            sp->fill = r0; sp->has_fill = true; sp->align = s[w0]; pos = w0 + 1;
        } else if (w0 == 1 && (s[0] == '<' || s[0] == '^' || s[0] == '>')) {
            sp->align = s[0]; pos = 1;
        }
    }
    if (pos < n && (s[pos] == '+' || s[pos] == '-' || s[pos] == ' ')) {
        sp->sign = s[pos++];
    }
    if (pos < n && s[pos] == '#') { sp->alt = true; pos++; }
    if (pos < n && s[pos] == '0') { sp->zpad = true; pos++; }
    if (pos < n && s[pos] >= '0' && s[pos] <= '9') {
        int val = 0;
        while (pos < n && s[pos] >= '0' && s[pos] <= '9') {
            val = val * 10 + (s[pos++] - '0');
            if (val > 32767) return false;
        }
        sp->has_width = true; sp->width = val;
    }
    if (pos < n && s[pos] == '.') {
        pos++;
        if (pos >= n || s[pos] < '0' || s[pos] > '9') return false;
        int val = 0;
        while (pos < n && s[pos] >= '0' && s[pos] <= '9') {
            val = val * 10 + (s[pos++] - '0');
            if (val > 32767) return false;
        }
        sp->has_prec = true; sp->prec = val;
    }
    if (pos < n) {
        char k = s[pos++];
        if (!strchr("xXbBoOeEfFgG?", k)) return false;
        sp->kind = k;
    }
    return pos == n;
}

static void exp_write_int_radix(ExpSB *sb, uint64_t mag, uint64_t radix, bool upper) {
    const char *digs = upper ? "0123456789ABCDEF" : "0123456789abcdef";
    char buf[64]; int pos = 64;
    if (mag == 0) { exp_sb_ch(sb, '0'); return; }
    while (mag > 0) { buf[--pos] = digs[mag % radix]; mag /= radix; }
    exp_sb_push(sb, buf + pos, (size_t)(64 - pos));
}

static void exp_sb_rep_rune(ExpSB *sb, uint32_t cp, int cnt) {
    if (cnt <= 0) return;
    char enc[4]; size_t w = exp_utf8_encode(cp, enc);
    for (int i = 0; i < cnt; i++) exp_sb_push(sb, enc, w);
}

static ExpVal exp_format_val(ExpVal v, const char *spec_s) {
    size_t slen = spec_s ? strlen(spec_s) : 0;
    if (slen == 0) return exp_val_show_str(v);
    ExpFmtSpec sp;
    if (!exp_parse_fmt_spec(spec_s, slen, &sp)) return exp_val_show_str(v);
    ExpSB body; exp_sb_init(&body);
    const char *sign_s = "";
    const char *pref_s = "";
    bool is_num = false, can_zpad = false;
    if (sp.kind == '?') {
        exp_write_val_show_depth(&body, v, true, 0);
    } else if (v.tag == VAL_INT) {
        is_num = true; can_zpad = true;
        int64_t iv = v.v.i;
        bool neg = iv < 0;
        if (neg) sign_s = "-";
        else if (sp.sign == '+') sign_s = "+";
        else if (sp.sign == ' ') sign_s = " ";
        uint64_t mag = neg ? (0ULL - (uint64_t)iv) : (uint64_t)iv;
        uint64_t rad = 10; bool up = false;
        if (sp.kind == 'x') { rad = 16; pref_s = sp.alt ? "0x" : ""; }
        else if (sp.kind == 'X') { rad = 16; up = true; pref_s = sp.alt ? "0X" : ""; }
        else if (sp.kind == 'b') { rad = 2; pref_s = sp.alt ? "0b" : ""; }
        else if (sp.kind == 'B') { rad = 2; pref_s = sp.alt ? "0B" : ""; }
        else if (sp.kind == 'o') { rad = 8; pref_s = sp.alt ? "0o" : ""; }
        else if (sp.kind == 'O') { rad = 8; pref_s = sp.alt ? "0O" : ""; }
        exp_write_int_radix(&body, mag, rad, up);
    } else if (v.tag == VAL_FLOAT) {
        is_num = true;
        double fv = exp_canon_f64(v.v.f);
        if (isnan(fv)) {
            exp_sb_cstr(&body, "NaN");
        } else if (isinf(fv)) {
            if (fv < 0) sign_s = "-";
            else if (sp.sign == '+') sign_s = "+";
            else if (sp.sign == ' ') sign_s = " ";
            exp_sb_cstr(&body, "Infinity");
        } else {
            can_zpad = true;
            bool neg = (exp_f64_to_u64(fv) & 0x8000000000000000ULL) != 0;
            if (neg) sign_s = "-";
            else if (sp.sign == '+') sign_s = "+";
            else if (sp.sign == ' ') sign_s = " ";
            double av = fabs(fv);
            if (sp.kind == 0 && !sp.has_prec) exp_write_float_canonical(&body, av);
            else {
                int pr = sp.has_prec ? sp.prec : 6;
                if (sp.kind == 'e') exp_write_float_exp(&body, av, pr, false);
                else if (sp.kind == 'E') exp_write_float_exp(&body, av, pr, true);
                else if ((sp.kind == 'g' || sp.kind == 'G') && !sp.has_prec) {
                    exp_write_float_canonical(&body, av);
                } else if (sp.kind == 0 || sp.kind == 'f' || sp.kind == 'F' ||
                           sp.kind == 'g' || sp.kind == 'G') {
                    exp_write_float_fixed(&body, av, pr);
                } else {
                    exp_write_float_canonical(&body, av);
                }
            }
        }
    } else {
        exp_write_val_show_depth(&body, v, false, 0);
    }
    size_t blen = body.len;
    if (!is_num && sp.has_prec) {
        size_t pos = 0; int rc = 0;
        while (pos < blen && rc < sp.prec) {
            uint32_t cp = 0; size_t w = exp_utf8_decode(body.data + pos, blen - pos, &cp);
            pos += w > 0 ? w : 1; rc++;
        }
        blen = pos;
    }
    int content_r = (int)(strlen(sign_s) + strlen(pref_s) + exp_utf8_rune_count(body.data, blen));
    ExpSB out; exp_sb_init(&out);
    if (!sp.has_width || content_r >= sp.width) {
        exp_sb_cstr(&out, sign_s); exp_sb_cstr(&out, pref_s);
        exp_sb_push(&out, body.data, blen);
    } else {
        int pad = sp.width - content_r;
        if (sp.zpad && sp.align == 0 && !sp.has_fill && can_zpad) {
            exp_sb_cstr(&out, sign_s); exp_sb_cstr(&out, pref_s);
            exp_sb_rep(&out, '0', (size_t)pad);
            exp_sb_push(&out, body.data, blen);
        } else {
            char al = sp.align ? sp.align : (is_num ? '>' : '<');
            uint32_t fl = sp.has_fill ? sp.fill : (uint32_t)' ';
            if (al == '<') {
                exp_sb_cstr(&out, sign_s); exp_sb_cstr(&out, pref_s);
                exp_sb_push(&out, body.data, blen); exp_sb_rep_rune(&out, fl, pad);
            } else if (al == '^') {
                int lp = pad / 2, rp = pad - lp;
                exp_sb_rep_rune(&out, fl, lp);
                exp_sb_cstr(&out, sign_s); exp_sb_cstr(&out, pref_s);
                exp_sb_push(&out, body.data, blen); exp_sb_rep_rune(&out, fl, rp);
            } else {
                exp_sb_rep_rune(&out, fl, pad);
                exp_sb_cstr(&out, sign_s); exp_sb_cstr(&out, pref_s);
                exp_sb_push(&out, body.data, blen);
            }
        }
    }
    free(body.data);
    return exp_sb_finish(&out);
}
`

@(private = "package")
emit_runtime_fmt :: proc(out: ^base.Byte_Builder) -> bool {
	return base.push_string(out, RT_SB_UTF8) &&
		base.push_string(out, RT_FLOAT_FMT) &&
		base.push_string(out, RT_SHOW_FMT) &&
		base.push_string(out, RT_FMT_SPEC)
}
