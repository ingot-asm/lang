// ============================================================================
//  Blade expressions — a recursive-descent parser that evaluates a PHP
//  expression subset as it reads it (no AST). Contract: framework/View/ENGINE.md
//
//    (t,a,b) _lang_expr_eval(ptr, len)        one expression, trailing input = error
//    void    _lang_expr_exec(ptr, len)        @php: statements separated by ';'
//    void    _lang_expr_assign(lv_ptr, lv_len, t,a,b)   store through an lvalue
//    (t,a,b) _lang_closure_call(CLOSURE*, argv, argc)   D5: run an arrow function
//    (t,a,b) _lang_exc_class_name(EXC*)               get_class() of an exception
//                                        (_core_val_call: Support/Dispatch)
//
//  Local conventions
//    x27 = cursor, x28 = end of input. They are the parser's "globals": the
//    internal parse functions (PRO/EPI frames) advance x27 and never restore
//    it. Functions that must preserve the cursor (the public entry points,
//    Lx_eval_span, Lx_store_lv) use ENTER/LEAVE, which save x19-x28.
//    Values travel in x0-x2 (type, a, b) like everywhere else in the engine.
//
//  Short-circuiting parses the untaken side with _expr_skip raised: nothing
//  is called, stored or allocated, every result is null.
// ============================================================================
.include "ingot.inc"

.equ MAX_DEPTH, 512                 /* ~2 per nesting level of ( ) */
.equ MAX_ARGS,  16

SECTION_DATA
.p2align 3

SECTION_CSTRING
l_x_eol:    .byte 10, 0
l_x_scalar: .asciz "scalar"
l_x_empty:  .byte 0
l_x_error:  .asciz "Error"
l_x_cnf1:   .asciz "Class \""
l_x_cnf2:   .asciz "\" not found"
l_xc_inf: .asciz "inf"
l_xc_nan: .asciz "nan"
l_xc_m_pi: .asciz "m_pi"
l_xc_m_e: .asciz "m_e"
l_xc_m_sqrt2: .asciz "m_sqrt2"
l_xc_m_pi_2: .asciz "m_pi_2"
l_xc_m_pi_4: .asciz "m_pi_4"
l_xc_m_1_pi: .asciz "m_1_pi"
l_xc_m_2_pi: .asciz "m_2_pi"
l_xc_m_ln2: .asciz "m_ln2"
l_xc_m_ln10: .asciz "m_ln10"
l_xc_m_log2e: .asciz "m_log2e"
l_xc_m_log10e: .asciz "m_log10e"
l_xc_m_sqrt1_2: .asciz "m_sqrt1_2"
l_xc_php_float_epsilon: .asciz "php_float_epsilon"
l_xc_php_float_max: .asciz "php_float_max"
l_xc_php_float_min: .asciz "php_float_min"
l_xc_php_float_dig: .asciz "php_float_dig"
l_xc_php_int_min: .asciz "php_int_min"
l_xc_php_int_size: .asciz "php_int_size"
l_xc_sort_regular: .asciz "sort_regular"           // D6
l_xc_sort_numeric: .asciz "sort_numeric"
l_xc_sort_string: .asciz "sort_string"
l_xc_af_both: .asciz "array_filter_use_both"
l_xc_af_key: .asciz "array_filter_use_key"
l_xc_php_round_half_up: .asciz "php_round_half_up"
l_xc_php_round_half_down: .asciz "php_round_half_down"
l_xc_php_round_half_even: .asciz "php_round_half_even"
l_xc_php_round_half_odd: .asciz "php_round_half_odd"

SECTION_DATA
.p2align 3
// float and int constants: name, type, value (names compare case-insensitively)
l_x_consts:
    .quad l_xc_inf, 9, 0x7ff0000000000000
    .quad l_xc_nan, 9, 0x7ff8000000000000
    .quad l_xc_m_pi, 9, 0x400921fb54442d18
    .quad l_xc_m_e, 9, 0x4005bf0a8b145769
    .quad l_xc_m_sqrt2, 9, 0x3ff6a09e667f3bcd
    .quad l_xc_m_pi_2, 9, 0x3ff921fb54442d18
    .quad l_xc_m_pi_4, 9, 0x3fe921fb54442d18
    .quad l_xc_m_1_pi, 9, 0x3fd45f306dc9c883
    .quad l_xc_m_2_pi, 9, 0x3fe45f306dc9c883
    .quad l_xc_m_ln2, 9, 0x3fe62e42fefa39ef
    .quad l_xc_m_ln10, 9, 0x40026bb1bbb55516
    .quad l_xc_m_log2e, 9, 0x3ff71547652b82fe
    .quad l_xc_m_log10e, 9, 0x3fdbcb7b1526e50e
    .quad l_xc_m_sqrt1_2, 9, 0x3fe6a09e667f3bcd
    .quad l_xc_php_float_epsilon, 9, 0x3cb0000000000000
    .quad l_xc_php_float_max, 9, 0x7fefffffffffffff
    .quad l_xc_php_float_min, 9, 0x10000000000000
    .quad l_xc_php_float_dig, 2, 0xf
    .quad l_xc_php_int_min, 2, 0x8000000000000000
    .quad l_xc_php_int_size, 2, 0x8
    .quad l_xc_php_round_half_up, 2, 0x1
    .quad l_xc_php_round_half_down, 2, 0x2
    .quad l_xc_php_round_half_even, 2, 0x3
    .quad l_xc_php_round_half_odd, 2, 0x4
    .quad l_xc_sort_regular, 2, 0
    .quad l_xc_sort_numeric, 2, 1
    .quad l_xc_sort_string, 2, 2
    .quad l_xc_af_both, 2, 1
    .quad l_xc_af_key, 2, 2
    .quad 0

// ---------------------------------------------------------------------------
//  Macros
// ---------------------------------------------------------------------------
// frame that keeps x19-x26 (but not the cursor x27/x28)
.macro PRO
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    stp x21, x22, [sp, #32]
    stp x23, x24, [sp, #48]
    stp x25, x26, [sp, #64]
.endm

.macro EPI
    ldp x19, x20, [sp, #16]
    ldp x21, x22, [sp, #32]
    ldp x23, x24, [sp, #48]
    ldp x25, x26, [sp, #64]
    ldp x29, x30, [sp], #80
    ret
.endm

// \w = byte at cursor + \off, or 0 past the end (clobbers x16)
.macro PEEK w, off
    add x16, x27, #\off
    cmp x16, x28
    b.hs Lpk0_\@
    ldrb \w, [x16]
    b Lpk1_\@
Lpk0_\@:
    mov \w, #0
Lpk1_\@:
.endm

.macro SKIP_ON
    TLA x9, T_expr_skip
    mov x10, #1
    str x10, [x9]
.endm

.macro SKIP_OFF
    TLA x9, T_expr_skip
    str xzr, [x9]
.endm

// branch to \label if the skip flag is up
.macro IF_SKIP label
    TLDG x9, T_expr_skip
    cbnz x9, \label
.endm

.macro ERR msg
    LSTR x0, "\msg"
    bl _core_val_set_error
.endm

.macro NULL3
    mov x0, #V_NULL
    mov x1, #0
    mov x2, #0
.endm

.macro SAVE3                       // x19..x21 = x0..x2
    mov x19, x0
    mov x20, x1
    mov x21, x2
.endm

.macro LOAD3                       // x0..x2 = x19..x21
    mov x0, x19
    mov x1, x20
    mov x2, x21
.endm

// operator matchers: if the input is at \text, consume \n bytes and return
// the handler \handler (OPM) / return "no operator" (OPX)
.macro OPM text, n, handler
    LSTR x0, "\text"
    bl Lx_at
    cbz x0, Lom\@
    add x27, x27, #\n
    adr x0, \handler
    b 9f
Lom\@:
.endm

.macro OPX text
    LSTR x0, "\text"
    bl Lx_at
    cbnz x0, 8f
.endm

// ===========================================================================
//  Public entry points
// ===========================================================================

// (t,a,b) _lang_expr_eval(ptr, len)
FN _lang_expr_eval
    ENTER
    mov x27, x0
    add x28, x0, x1
    TLDG x19, T_expr_skip
    SKIP_OFF
    bl Lx_or
    mov x20, x0
    mov x21, x1
    mov x22, x2
    bl Lx_ws
    cmp x27, x28
    b.hs 1f
    ERR "syntax error, unexpected input after expression"
1:  TSTG x19, T_expr_skip, x9
    TLDG x9, T_val_error
    cbnz x9, 2f
    cmp x20, #V_UNDEF
    b.eq 2f
    mov x0, x20
    mov x1, x21
    mov x2, x22
    LEAVE
2:  NULL3
    LEAVE

// void _lang_expr_exec(ptr, len)
// D6: statements (if, loops, try, return …) run by Ls_stmt; a `return` or a
// stray break/continue ends the block.
FN _lang_expr_exec
    ENTER
    mov x27, x0
    add x28, x0, x1
    TLDG x19, T_expr_skip
    SKIP_OFF
1:  bl Lx_ws
    cmp x27, x28
    b.hs 9f
    TLDG x9, T_val_error
    cbnz x9, 9f
    bl Ls_stmt
    cbz x0, 1b
9:  TSTG x19, T_expr_skip, x9
    LEAVE

// void _lang_expr_assign(lv_ptr, lv_len, t, a, b)
FN _lang_expr_assign
    ENTER
    TLDG x19, T_expr_skip
    SKIP_OFF
    add x1, x0, x1
    bl Lx_store_lv
    TSTG x19, T_expr_skip, x9
    LEAVE

// ===========================================================================
//  Lexical helpers (leaf functions unless noted)
// ===========================================================================

// skip whitespace and comments (// …, # …, /* … */)
Lx_ws:
1:  cmp x27, x28
    b.hs 9f
    ldrb w9, [x27]
    cmp w9, #32
    b.eq 2f
    sub w10, w9, #9                 // \t \n \v \f \r
    cmp w10, #4
    b.ls 2f
    cmp w9, #47                     // '/'
    b.eq 3f
    cmp w9, #35                     // '#'
    b.eq 5f
9:  ret
2:  add x27, x27, #1
    b 1b
3:  add x10, x27, #1
    cmp x10, x28
    b.hs 9b
    ldrb w11, [x10]
    cmp w11, #47
    b.eq 7f
    cmp w11, #42                    // '*'
    b.ne 9b
    add x27, x27, #2
4:  cmp x27, x28                    // inside /* */
    b.hs 9b
    ldrb w9, [x27], #1
    cmp w9, #42
    b.ne 4b
    cmp x27, x28
    b.hs 9b
    ldrb w9, [x27]
    cmp w9, #47
    b.ne 4b
    add x27, x27, #1
    b 1b
5:  add x10, x27, #1                // '#[' is an attribute, not a comment
    cmp x10, x28
    b.hs 7f
    ldrb w11, [x10]
    cmp w11, #91
    b.eq 9b
7:  cmp x27, x28                    // to the end of the line
    b.hs 9b
    ldrb w9, [x27], #1
    cmp w9, #10
    b.ne 7b
    b 1b

// bool Lx_at(cstr) — does the input at the cursor start with cstr?
Lx_at:
    mov x10, x27
1:  ldrb w9, [x0], #1
    cbz w9, 2f
    cmp x10, x28
    b.hs 3f
    ldrb w11, [x10], #1
    cmp w9, w11
    b.ne 3f
    b 1b
2:  mov x0, #1
    ret
3:  mov x0, #0
    ret

// bool Lx_isid0(ch) — can ch start an identifier?
Lx_isid0:
    orr w1, w0, #0x20
    sub w1, w1, #97
    cmp w1, #25
    b.ls 1f
    cmp w0, #95
    b.eq 1f
    cmp w0, #128
    b.hs 1f
    mov x0, #0
    ret
1:  mov x0, #1
    ret

// (ptr, len) Lx_name() / Lx_qname() — identifier at the cursor (len 0 if
// none); Lx_qname also accepts namespace separators '\'.
Lx_name:
    mov x12, #0
    b 0f
Lx_qname:
    mov x12, #1
0:  mov x0, x27
    mov x10, x27
1:  cmp x10, x28
    b.hs 8f
    ldrb w9, [x10]
    orr w11, w9, #0x20
    sub w11, w11, #97
    cmp w11, #25
    b.ls 2f
    cmp w9, #95
    b.eq 2f
    cmp w9, #128
    b.hs 2f
    cmp w9, #92
    b.ne 3f
    cbz x12, 8f
    b 2f
3:  sub w11, w9, #48
    cmp w11, #9
    b.hi 8f
    cmp x10, x0                     // no leading digit
    b.eq 8f
2:  add x10, x10, #1
    b 1b
8:  sub x1, x10, x0
    mov x27, x10
    ret

// bool Lx_ieq(ptr, len, lower_cstr) — ASCII case-insensitive equality
Lx_ieq:
1:  ldrb w4, [x2], #1
    cbz w4, 3f
    cbz x1, 4f
    ldrb w3, [x0], #1
    sub w5, w3, #65
    cmp w5, #25
    b.hi 2f
    add w3, w3, #32
2:  cmp w3, w4
    b.ne 4f
    sub x1, x1, #1
    b 1b
3:  cmp x1, #0
    cset x0, eq
    ret
4:  mov x0, #0
    ret

// bool Lx_kw(lower_cstr) — consume the keyword if it is the next word
Lx_kw:
    PRO
    mov x19, x0
    bl Lx_ws
    mov x20, x27
    bl Lx_name
    cbz x1, 8f
    mov x2, x19
    bl Lx_ieq
    cbnz x0, 9f
8:  mov x27, x20
    mov x0, #0
9:  EPI

// bool Lx_expect(ch) — consume ch (after whitespace) or set a syntax error
Lx_expect:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov w19, w0
    bl Lx_ws
    PEEK w9, 0
    cmp w9, w19
    b.ne 1f
    add x27, x27, #1
    mov x0, #1
    b 9f
1:  ERR "syntax error, unexpected token"
    mov x0, #0
9:  ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// (t,a,b) Lx_put(slot, t, a, b) — store a copy of a value into a slot:
// undefined becomes null, an array loses its owner (copy-on-write).
Lx_put:
    cmp x1, #V_UNDEF
    b.ne 1f
    mov x1, #V_NULL
    mov x2, #0
    mov x3, #0
1:  cmp x1, #V_ARRAY
    b.ne 2f
    str xzr, [x2, #ARR_OWNER]
2:  stp x1, x2, [x0]
    str x3, [x0, #16]
    mov x0, x1
    mov x1, x2
    mov x2, x3
    ret

// (t,a,b) Lx_readvar(name_ptr, name_len)
Lx_readvar:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _lang_var_find
    cbz x0, 1f
    ldr x1, [x0, #8]
    ldr x2, [x0, #16]
    ldr x0, [x0]
    b 9f
1:  mov x0, #V_UNDEF
    mov x1, #0
    mov x2, #0
9:  ldp x29, x30, [sp], #16
    ret

// ===========================================================================
//  Precedence levels, loosest first
// ===========================================================================

// or — the top level; also guards the recursion depth
Lx_or:
    PRO
    TLA x9, T_expr_depth
    ldr x10, [x9]
    add x10, x10, #1
    str x10, [x9]
    cmp x10, #MAX_DEPTH
    b.hi 8f
    adr x0, Lx_xor
    mov x1, #1
    adr x2, Lm_or
    bl Lx_sc
    b 9f
8:  ERR "expression nested too deeply"
    NULL3
9:  TLA x9, T_expr_depth
    ldr x10, [x9]
    sub x10, x10, #1
    str x10, [x9]
    EPI

Lx_xor:
    PRO
    bl Lx_andk
    SAVE3
1:  LSTR x0, "xor"
    bl Lx_kw
    cbz x0, 9f
    bl Lx_andk
    IF_SKIP 2f
    mov x22, x0
    mov x23, x1
    mov x24, x2
    LOAD3
    bl _core_val_truthy
    cmp x0, #0
    cset x25, ne
    mov x0, x22
    mov x1, x23
    mov x2, x24
    bl _core_val_truthy
    cmp x0, #0
    cset x0, ne
    eor x20, x0, x25
    mov x19, #V_BOOL
    mov x21, #0
    b 1b
2:  mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
    b 1b
9:  LOAD3
    EPI

Lx_andk:
    adr x0, Lx_tern
    mov x1, #0
    adr x2, Lm_andkw
    b Lx_sc

// ternary  c ? x : y   and   c ?: y
// (assignment is handled where its lvalue starts, in Lx_var)
Lx_tern:
    PRO
    bl Lx_coal
    SAVE3
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #63                     // '?'
    b.ne 9f
    PEEK w9, 1
    cmp w9, #63
    b.eq 9f
    add x27, x27, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #58                     // ':' — the short ternary
    b.eq 5f
    IF_SKIP 4f
    LOAD3
    bl _core_val_truthy
    cbz x0, 3f
    bl Lx_or                        // taken: middle
    SAVE3
    mov w0, #58
    bl Lx_expect
    SKIP_ON
    bl Lx_coal
    SKIP_OFF
    b 1b
3:  SKIP_ON                         // not taken: else
    bl Lx_or
    SKIP_OFF
    mov w0, #58
    bl Lx_expect
    bl Lx_coal
    SAVE3
    b 1b
4:  bl Lx_or                        // skipping both
    mov w0, #58
    bl Lx_expect
    bl Lx_coal
    b 6f
5:  add x27, x27, #1
    IF_SKIP 7f
    LOAD3
    bl _core_val_truthy
    cbz x0, 51f
    SKIP_ON
    bl Lx_coal
    SKIP_OFF
    b 1b
51: bl Lx_coal
    SAVE3
    b 1b
7:  bl Lx_coal
6:  mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
    b 1b
9:  LOAD3
    EPI

// a ?? b  (right-associative)
Lx_coal:
    PRO
    bl Lx_lor
    SAVE3
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #63
    b.ne 9f
    PEEK w9, 1
    cmp w9, #63
    b.ne 9f
    PEEK w9, 2
    cmp w9, #61                     // '??=' is an assignment
    b.eq 9f
    add x27, x27, #2
    IF_SKIP 4f
    cmp x19, #V_NULL
    b.le 3f
    SKIP_ON
    bl Lx_coal
    SKIP_OFF
    b 9f
3:  bl Lx_coal
    SAVE3
    b 9f
4:  bl Lx_coal
    mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
9:  LOAD3
    EPI

Lx_lor:
    adr x0, Lx_land
    mov x1, #1
    adr x2, Lm_oror
    b Lx_sc

Lx_land:
    adr x0, Lx_eq
    mov x1, #0
    adr x2, Lm_andand
    b Lx_sc

Lx_eq:
    adr x0, Lx_rel
    adr x1, Lm_eq
    b Lx_bin

Lx_rel:
    adr x0, Lx_cat
    adr x1, Lm_rel
    b Lx_bin

Lx_cat:
    adr x0, Lx_add
    adr x1, Lm_cat
    b Lx_bin

Lx_add:
    adr x0, Lx_mul
    adr x1, Lm_add
    b Lx_bin

Lx_mul:
    adr x0, Lx_unary
    adr x1, Lm_mul
    b Lx_bin

// (t,a,b) Lx_sc(next, is_or, matcher) — short-circuit logic, result bool.
// matcher() consumes the operator and returns 1, or returns 0.
Lx_sc:
    PRO
    mov x23, x0
    mov x24, x1
    mov x25, x2
    blr x23
    SAVE3
1:  blr x25
    cbz x0, 9f
    IF_SKIP 5f
    LOAD3
    bl _core_val_truthy
    cmp x0, #0
    cset x0, ne
    cmp x0, x24                     // true for or / false for and decides
    b.eq 4f
    blr x23
    bl _core_val_truthy
    cmp x0, #0
    cset x20, ne
    mov x19, #V_BOOL
    mov x21, #0
    b 1b
4:  SKIP_ON
    blr x23
    SKIP_OFF
    mov x19, #V_BOOL
    mov x20, x24
    mov x21, #0
    b 1b
5:  blr x23
    mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
    b 1b
9:  LOAD3
    EPI

// (t,a,b) Lx_bin(next, matcher) — left-associative binary operators.
// matcher() consumes the operator and returns its handler
// (t,a,b) handler(t1,a1,b1, t2,a2,b2), or 0.
Lx_bin:
    PRO
    mov x23, x0
    mov x24, x1
    blr x23
    SAVE3
1:  blr x24
    cbz x0, 9f
    mov x25, x0
    blr x23
    IF_SKIP 2f
    mov x3, x0
    mov x4, x1
    mov x5, x2
    LOAD3
    blr x25
    SAVE3
    b 1b
2:  mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
    b 1b
9:  LOAD3
    EPI

// unary ! - + @ and casts; operand binds tighter than * / %, looser than **
Lx_unary:
    PRO
    TLA x9, T_expr_depth
    ldr x10, [x9]
    add x10, x10, #1
    str x10, [x9]
    cmp x10, #MAX_DEPTH
    b.hi Lu_deep
    bl Lx_ws
    PEEK w9, 0
    PEEK w10, 1
    cmp w9, w10                     // ++ / -- : prefix inc/dec (a primary)
    b.ne 1f
    cmp w9, #45
    b.eq Lu_pow
    cmp w9, #43
    b.eq Lu_pow
1:  cmp w9, #33                     // !
    b.eq Lu_not
    cmp w9, #45                     // -
    b.eq Lu_neg
    cmp w9, #43                     // +
    b.eq Lu_pos
    cmp w9, #64                     // @
    b.eq Lu_at
    cmp w9, #40                     // ( — maybe a cast
    b.eq Lu_paren
Lu_pow:
    bl Lx_pow
    b Lu_out
Lu_not:
    add x27, x27, #1
    bl Lx_unary
    IF_SKIP Lu_null
    bl _core_val_truthy
    cmp x0, #0
    cset x1, eq
    mov x0, #V_BOOL
    mov x2, #0
    b Lu_out
Lu_neg:
    add x27, x27, #1
    bl Lx_unary
    IF_SKIP Lu_null
    mov x3, #V_INT                  // PHP compiles -x as x * -1
    mov x4, #-1
    mov x5, #0
    bl _core_val_mul
    b Lu_out
Lu_pos:
    add x27, x27, #1
    bl Lx_unary
    IF_SKIP Lu_null
    mov x3, #V_INT                  // and +x as x * 1
    mov x4, #1
    mov x5, #0
    bl _core_val_mul
    b Lu_out
Lu_at:
    add x27, x27, #1
    bl Lx_unary
    b Lu_out
Lu_paren:
    mov x19, x27
    add x27, x27, #1
    bl Lx_ws
    bl Lx_name
    cbz x1, Lu_restore
    mov x20, x0
    mov x21, x1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #41                     // )
    b.ne Lu_restore
    mov x22, #1
    mov x0, x20
    mov x1, x21
    LSTR x2, "int"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x0, x20
    mov x1, x21
    LSTR x2, "integer"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x22, #6
    mov x0, x20
    mov x1, x21
    LSTR x2, "float"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x0, x20
    mov x1, x21
    LSTR x2, "double"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x22, #2
    mov x0, x20
    mov x1, x21
    LSTR x2, "string"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x22, #3
    mov x0, x20
    mov x1, x21
    LSTR x2, "bool"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x0, x20
    mov x1, x21
    LSTR x2, "boolean"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x22, #4
    mov x0, x20
    mov x1, x21
    LSTR x2, "array"
    bl Lx_ieq
    cbnz x0, Lu_cast
    mov x22, #5
    mov x0, x20
    mov x1, x21
    LSTR x2, "object"
    bl Lx_ieq
    cbnz x0, Lu_cast
Lu_restore:
    mov x27, x19
    b Lu_pow
Lu_cast:
    add x27, x27, #1                // )
    bl Lx_unary
    IF_SKIP Lu_null
    cmp x22, #1
    b.ne 6f
    bl _core_val_to_int
    mov x1, x0
    mov x0, #V_INT
    mov x2, #0
    b Lu_out
6:  cmp x22, #6
    b.ne 1f
    bl _core_val_to_float
    mov x1, x0
    mov x0, #V_FLOAT
    mov x2, #0
    b Lu_out
1:  cmp x22, #2
    b.ne 2f
    bl _core_val_to_str
    mov x2, x1
    mov x1, x0
    mov x0, #V_STR
    b Lu_out
2:  cmp x22, #3
    b.ne 3f
    bl _core_val_truthy
    cmp x0, #0
    cset x1, ne
    mov x0, #V_BOOL
    mov x2, #0
    b Lu_out
3:  cmp x22, #4
    b.ne 4f
    bl Lx_to_array
    b Lu_out
4:  bl Lx_to_object
    b Lu_out
Lu_deep:
    ERR "expression nested too deeply"
Lu_null:
    NULL3
Lu_out:
    TLA x9, T_expr_depth
    ldr x10, [x9]
    sub x10, x10, #1
    str x10, [x9]
    EPI

// a ** b — right-associative, binds tighter than unary minus on its left
Lx_pow:
    PRO
    bl Lx_post
    SAVE3
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #42
    b.ne 9f
    PEEK w9, 1
    cmp w9, #42
    b.ne 9f
    PEEK w9, 2
    cmp w9, #61                     // **=
    b.eq 9f
    add x27, x27, #2
    bl Lx_unary
    IF_SKIP 2f
    mov x3, x0
    mov x4, x1
    mov x5, x2
    LOAD3
    bl _core_val_pow
    SAVE3
    b 9f
2:  mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
9:  LOAD3
    EPI

// postfix: [expr]  ->name  ?->name  ->name(args)
Lx_post:
    PRO
    bl Lx_primary
    SAVE3
    mov x22, #0                     // 1 = a ?-> raised the skip flag
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #40                     // ( — D5: calling the value ($f(...))
    b.ne 10f
    LOAD3
    bl Lx_vcall
    SAVE3
    b 1b
10: cmp w9, #91                     // [
    b.eq 2f
    cmp w9, #45                     // ->
    b.ne 11f
    PEEK w10, 1
    cmp w10, #62
    b.ne 9f
    add x27, x27, #2
    mov x23, #0
    b 3f
11: cmp w9, #63                     // ?->
    b.ne 9f
    PEEK w10, 1
    cmp w10, #45
    b.ne 9f
    PEEK w10, 2
    cmp w10, #62
    b.ne 9f
    add x27, x27, #3
    mov x23, #1
    b 3f
2:  add x27, x27, #1
    bl Lx_or
    mov x24, x0
    mov x25, x1
    mov x26, x2
    mov w0, #93                     // ]
    bl Lx_expect
    IF_SKIP 21f
    mov x3, x24
    mov x4, x25
    mov x5, x26
    LOAD3
    bl _core_val_index
    SAVE3
    b 1b
21: mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
    b 1b
3:  bl Lx_ws
    bl Lx_name
    cbz x1, 8f
    mov x24, x0
    mov x25, x1
    cbz x23, 4f
    IF_SKIP 4f
    cmp x19, #V_NULL
    b.gt 4f
    SKIP_ON                         // null?->… : the rest of the chain is null
    mov x22, #1
4:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #40                     // (
    b.ne 5f
    LOAD3
    mov x3, x24
    mov x4, x25
    bl Lx_mcall
    SAVE3
    b 1b
5:  IF_SKIP 21b
    LOAD3
    mov x3, x24
    mov x4, x25
    bl _core_val_prop
    SAVE3
    b 1b
8:  ERR "syntax error, expected a property name"
9:  cbz x22, 91f
    SKIP_OFF
    mov x19, #V_NULL
    mov x20, #0
    mov x21, #0
91: LOAD3
    EPI

// ===========================================================================
//  Primary expressions
// ===========================================================================
Lx_primary:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    TLDG x9, T_val_error
    cbnz x9, Lp_null
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #36                     // $
    b.eq Lp_var
    sub w10, w9, #48
    cmp w10, #9
    b.ls Lp_num
    cmp w9, #46                     // .5
    b.ne 1f
    PEEK w10, 1
    sub w10, w10, #48
    cmp w10, #9
    b.ls Lp_num
    PEEK w9, 0
1:  cmp w9, #39                     // '
    b.eq Lp_sq
    cmp w9, #34                     // "
    b.eq Lp_dq
    cmp w9, #91                     // [
    b.eq Lp_arr
    cmp w9, #40                     // (
    b.eq Lp_paren
    cmp w9, #43                     // ++$v
    b.eq Lp_inc
    cmp w9, #45                     // --$v
    b.eq Lp_inc
    cmp w9, #92                     // \Name
    b.eq Lp_name
    mov w0, w9
    bl Lx_isid0
    cbnz x0, Lp_name
    ERR "syntax error, unexpected token"
Lp_null:
    NULL3
    b Lp_ret
Lp_var:
    bl Lx_var
    b Lp_ret
Lp_num:
    bl Lx_num
    b Lp_ret
Lp_sq:
    bl Lx_sq
    b Lp_ret
Lp_dq:
    bl Lx_dq
    b Lp_ret
Lp_arr:
    mov w0, #93
    bl Lx_arrlit
    b Lp_ret
Lp_paren:
    add x27, x27, #1
    bl Lx_or
    stp x0, x1, [sp, #-16]!
    str x2, [sp, #-16]!
    mov w0, #41
    bl Lx_expect
    ldr x2, [sp], #16
    ldp x0, x1, [sp], #16
    b Lp_ret
Lp_inc:
    PEEK w10, 1
    cmp w10, w9
    b.ne 1f
    bl Lx_preinc
    b Lp_ret
1:  ERR "syntax error, unexpected token"
    b Lp_null
Lp_name:
    bl Lx_namex
Lp_ret:
    ldp x29, x30, [sp], #16
    ret

// $var — a read, or an assignment when an assignment operator follows the
// lvalue ($var then any [expr] [] ->name).
Lx_var:
    PRO
    mov x22, x27                    // lvalue start ('$')
    add x27, x27, #1
    bl Lx_name
    cbz x1, Lv_syntax
    mov x19, x0
    mov x20, x1
    bl Lx_probe
    cbnz x0, Lv_assign
    IF_SKIP Lv_null
    mov x0, x19
    mov x1, x20
    bl Lx_readvar
    EPI
Lv_syntax:
    ERR "syntax error, expected a variable name"
Lv_null:
    NULL3
    EPI
Lv_assign:
    mov x23, x0                     // operator
    mov x24, x1                     // lvalue end
    cmp x23, #10
    b.hs Lv_postinc
    IF_SKIP Lv_skip
    cmp x23, #9
    b.eq Lv_coal
    bl Lx_tern
    SAVE3
    cmp x23, #1
    b.eq Lv_store
    mov x0, x22                     // compound: current value op rhs
    mov x1, x24
    bl Lx_eval_span
    mov x3, x19
    mov x4, x20
    mov x5, x21
    cmp x23, #2
    b.ne 1f
    bl _core_val_add
    b 7f
1:  cmp x23, #3
    b.ne 2f
    bl _core_val_sub
    b 7f
2:  cmp x23, #4
    b.ne 3f
    bl _core_val_mul
    b 7f
3:  cmp x23, #5
    b.ne 4f
    bl _core_val_div
    b 7f
4:  cmp x23, #6
    b.ne 5f
    bl _core_val_concat
    b 7f
5:  cmp x23, #7
    b.ne 6f
    bl _core_val_mod
    b 7f
6:  bl _core_val_pow
7:  SAVE3
Lv_store:
    TLDG x9, T_val_error
    cbnz x9, Lv_null
    mov x0, x22
    mov x1, x24
    mov x2, x19
    mov x3, x20
    mov x4, x21
    bl Lx_store_lv
    cmp x19, #V_UNDEF
    b.ne 8f
    b Lv_null
8:  LOAD3
    EPI
Lv_coal:
    mov x0, x22
    mov x1, x24
    bl Lx_eval_span
    cmp x0, #V_NULL
    b.le 1f
    SAVE3
    SKIP_ON
    bl Lx_tern
    SKIP_OFF
    LOAD3
    EPI
1:  bl Lx_tern
    SAVE3
    b Lv_store
Lv_skip:
    bl Lx_tern
    b Lv_null
Lv_postinc:                         // $lv++ / $lv-- : store new, yield old
    IF_SKIP Lv_null
    mov x0, x22
    mov x1, x24
    bl Lx_eval_span
    SAVE3
    mov x3, x23
    bl Lx_incdec
    TLDG x9, T_val_error
    cbnz x9, Lv_null
    mov x2, x0
    mov x3, x1
    mov x4, x2
    mov x0, x22
    mov x1, x24
    bl Lx_store_lv
    LOAD3
    EPI

// (t,a,b) Lx_preinc() — at "++" or "--" followed by an lvalue: store the
// new value and yield it.
Lx_preinc:
    PRO
    PEEK w9, 0
    mov x23, #10
    cmp w9, #43
    b.eq 1f
    mov x23, #11
1:  add x27, x27, #2
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #36
    b.ne 8f
    mov x22, x27                    // lvalue start
    add x27, x27, #1
    bl Lx_name
    cbz x1, 8f
    bl Lx_probe
    cbnz x0, 8f                     // ++$v = … / ++$v++
    mov x24, x1
    mov x27, x24                    // past the lvalue chain
    IF_SKIP 9f
    mov x0, x22
    mov x1, x24
    bl Lx_eval_span
    mov x3, x23
    bl Lx_incdec
    TLDG x9, T_val_error
    cbnz x9, 9f
    SAVE3
    mov x2, x0
    mov x3, x1
    mov x4, x2
    mov x0, x22
    mov x1, x24
    bl Lx_store_lv
    LOAD3
    EPI
8:  ERR "syntax error, ++/-- needs a variable"
9:  NULL3
    EPI

// (t,a,b) Lx_incdec(t,a,b, op) — the value after ++ (op 10) or -- (op 11)
Lx_incdec:
    PRO
    mov x23, x3
    cmp x0, #V_NULL
    b.gt 2f
    cmp x23, #10                    // null++ = 1, null-- = null
    b.ne 1f
    mov x0, #V_INT
    mov x1, #1
    mov x2, #0
    EPI
1:  NULL3
    EPI
2:  cmp x0, #V_BOOL                 // bools: no effect
    b.ne 3f
    EPI
3:  cmp x0, #V_INT
    b.eq 5f
    cmp x0, #V_FLOAT
    b.eq 5f
    cmp x0, #V_STR
    b.ne 7f
    SAVE3
    mov x0, x1
    mov x1, x2
    bl _core_val_is_numeric
    cbz x0, 6f
    LOAD3
5:  mov x3, #V_INT
    mov x4, #1
    mov x5, #0
    cmp x23, #10
    b.ne 51f
    bl _core_val_add
    EPI
51: bl _core_val_sub
    EPI
6:  ERR "Unsupported: string increment/decrement"
    b 8f
7:  ERR "Unsupported operand type for ++/--"
8:  NULL3
    EPI

// (op, lv_end) Lx_probe() — after "$name": scan an lvalue chain (skip mode)
// and an assignment operator. op: 0 none (cursor restored), 1 =, 2 +=, 3 -=,
// 4 *=, 5 /=, 6 .=, 7 %=, 8 **=, 9 ??=, 10 ++, 11 -- (operator consumed).
// With op 0, lv_end is still the end of the chain read.
Lx_probe:
    PRO
    mov x19, x27
    mov x21, x27                    // lvalue end (until the chain is read)
    TLDG x20, T_expr_skip
    SKIP_ON
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #91                     // [
    b.ne 3f
    add x27, x27, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #93
    b.eq 2f
    bl Lx_or
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #93
    b.ne 8f
2:  add x27, x27, #1
    b 1b
3:  cmp w9, #45                     // ->name (not a method call)
    b.ne 4f
    PEEK w10, 1
    cmp w10, #62
    b.ne 4f
    add x27, x27, #2
    bl Lx_ws
    bl Lx_name
    cbz x1, 8f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.eq 8f
    b 1b
4:  mov x21, x27                    // lvalue end
    PEEK w9, 0
    PEEK w10, 1
    PEEK w11, 2
    mov x22, #1
    mov x23, #1
    cmp w9, #61                     // '=' but not '==' / '=>'
    b.ne 41f
    cmp w10, #61
    b.eq 8f
    cmp w10, #62
    b.eq 8f
    b 7f
41: mov x23, #2
    cmp w10, #61
    b.ne 45f
    mov x22, #2
    cmp w9, #43                     // +=
    b.eq 7f
    mov x22, #3
    cmp w9, #45                     // -=
    b.eq 7f
    mov x22, #4
    cmp w9, #42                     // *=
    b.eq 7f
    mov x22, #5
    cmp w9, #47                     // /=
    b.eq 7f
    mov x22, #6
    cmp w9, #46                     // .=
    b.eq 7f
    mov x22, #7
    cmp w9, #37                     // %=
    b.eq 7f
    b 8f
45: cmp w9, w10                     // ++ / -- (postfix)
    b.ne 47f
    mov x23, #2
    mov x22, #10
    cmp w9, #43
    b.eq 7f
    mov x22, #11
    cmp w9, #45
    b.eq 7f
47: cmp w11, #61
    b.ne 8f
    mov x23, #3
    mov x22, #8
    cmp w9, #42                     // **=
    b.ne 46f
    cmp w10, #42
    b.eq 7f
46: mov x22, #9
    cmp w9, #63                     // ??=
    b.ne 8f
    cmp w10, #63
    b.eq 7f
    b 8f
7:  add x27, x27, x23
    mov x0, x22
    mov x1, x21
    b 9f
8:  mov x27, x19
    mov x0, #0
    mov x1, x21
9:  TLA x9, T_expr_skip
    str x20, [x9]
    EPI

// (t,a,b) Lx_eval_span(start, end) — evaluate a source range (cursor kept)
Lx_eval_span:
    ENTER
    mov x27, x0
    mov x28, x1
    bl Lx_or
    cmp x0, #V_UNDEF
    b.ne 1f
    NULL3
1:  LEAVE

// void Lx_store_lv(start, end, t, a, b) — store through the lvalue written
// in [start, end): $v, then any [expr] [] ->name (cursor kept).
Lx_store_lv:
    ENTER
    mov x27, x0
    mov x28, x1
    mov x19, x2
    mov x20, x3
    mov x21, x4
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #91                     // D6: [$a, 'k' => $b] destructuring
    b.eq Lx_list_lv
    cmp w9, #36
    b.ne Ls_syntax
    add x27, x27, #1
    bl Lx_name
    cbz x1, Ls_syntax
    mov x22, x0
    mov x23, x1
    bl _lang_var_find
    mov x24, x0                     // visible binding (maybe a parent frame's)
    mov x0, x22
    mov x1, x23
    bl _lang_var_slot
    mov x25, x0                     // binding in the current frame
    cbz x25, Ls_full
    bl Lx_ws
    cmp x27, x28
    b.hs Ls_final
    // writing into a parent's variable: start from a copy of its value
    cbz x24, Ls_loop
    cmp x24, x25
    b.eq Ls_loop
    mov x0, x25
    ldr x1, [x24]
    ldr x2, [x24, #8]
    ldr x3, [x24, #16]
    bl Lx_put
Ls_loop:
    bl Lx_ws
    cmp x27, x28
    b.hs Ls_final
    TLDG x9, T_val_error
    cbnz x9, Ls_out
    PEEK w9, 0
    cmp w9, #91                     // [
    b.eq Ls_index
    cmp w9, #45                     // ->
    b.ne Ls_syntax
    PEEK w10, 1
    cmp w10, #62
    b.ne Ls_syntax
    add x27, x27, #2
    bl Lx_ws
    bl Lx_name
    cbz x1, Ls_syntax
    mov x22, x0
    mov x23, x1
    ldr x9, [x25]
    cmp x9, #V_ARRAY
    b.ne Ls_propbad
    ldr x0, [x25, #8]
    ldr x10, [x0, #ARR_FLAGS]
    tbz x10, #0, Ls_propbad         // objects are handles: no copy-on-write
    mov x1, #V_STR
    mov x2, x22
    mov x3, x23
    bl _core_arr_slot
    mov x25, x0
    b Ls_loop
Ls_index:
    add x27, x27, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #93
    b.ne 2f
    add x27, x27, #1                // []
    mov x0, x25
    bl Lx_vivify
    cbz x0, Ls_out
    bl _core_arr_push
    mov x25, x0
    b Ls_loop
2:  bl Lx_or
    mov x22, x0
    mov x23, x1
    mov x24, x2
    cmp x22, #V_NULL
    b.ge 3f
    mov x22, #V_NULL
3:  mov w0, #93
    bl Lx_expect
    cbz x0, Ls_out
    mov x0, x25
    bl Lx_vivify
    cbz x0, Ls_out
    mov x1, x22
    mov x2, x23
    mov x3, x24
    bl _core_arr_slot
    mov x25, x0
    b Ls_loop
Ls_final:
    TLDG x9, T_val_error
    cbnz x9, Ls_out
    mov x0, x25
    mov x1, x19
    mov x2, x20
    mov x3, x21
    bl Lx_put
Ls_out:
    LEAVE
Ls_syntax:
    ERR "syntax error in assignment target"
    b Ls_out

// (in Lx_store_lv's frame) [lvalue, key => lvalue, , …]: each element
// stores the value's entry at its key (positions count from 0; missing:
// null, as PHP after its warning)
//   x22 position  x23 element start  x24 element end  x25/x26 the lvalue
//   [sp] the key
Lx_list_lv:
    sub sp, sp, #32
    add x27, x27, #1
    mov x22, #0
1:  bl Lx_ws
    cmp x27, x28
    b.hs 9f
    PEEK w9, 0
    cmp w9, #93                     // ]
    b.eq 9f
    cmp w9, #44                     // , (a skipped position)
    b.ne 2f
    add x22, x22, #1
    add x27, x27, #1
    b 1b
2:  mov x23, x27
    mov w0, #44
    bl Ls_scan_to
    mov x24, x27
    mov x25, x23                    // keyed?
    mov x26, x24
    str x28, [sp, #24]
    mov x28, x24
    mov x27, x23
    mov w0, #61
    bl Ls_scan_to
    cmp x27, x24
    b.hs 3f
    PEEK w9, 1
    cmp w9, #62
    b.ne 3f
    add x25, x27, #2
    mov x28, x27
    mov x27, x23
    bl Lx_or
    stp x0, x1, [sp]
    str x2, [sp, #16]
    b 4f
3:  mov x9, #V_INT
    stp x9, x22, [sp]
    str xzr, [sp, #16]
    add x22, x22, #1
4:  ldr x28, [sp, #24]
    TLDG x9, T_val_error
    cbnz x9, 9f
    mov x0, #V_NULL                 // the value's entry
    mov x1, #0
    mov x2, #0
    cmp x19, #V_ARRAY
    b.ne 5f
    mov x0, x20
    ldp x1, x2, [sp]
    ldr x3, [sp, #16]
    bl _core_arr_find
    mov x9, x0
    mov x0, #V_NULL
    mov x1, #0
    mov x2, #0
    cbz x9, 5f
    ldp x0, x1, [x9]
    ldr x2, [x9, #16]
5:  mov x4, x2
    mov x3, x1
    mov x2, x0
    mov x0, x25
    mov x1, x26
    bl Lx_store_lv
    TLDG x9, T_val_error
    cbnz x9, 9f
    mov x27, x24
    PEEK w9, 0
    cmp w9, #44
    b.ne 9f
    add x27, x27, #1
    b 1b
9:  add sp, sp, #32
    b Ls_out
Ls_full:
    ERR "too many view variables"
    b Ls_out
Ls_propbad:
    ERR "Attempt to assign property on non-object"
    b Ls_out

// ARR* Lx_vivify(slot) — the array in a slot, ready to be written: cloned
// if shared (copy-on-write), created if the slot is null/false. 0 = error.
Lx_vivify:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    ldr x9, [x19]
    cmp x9, #V_ARRAY
    b.ne 2f
    ldr x10, [x19, #8]
    ldr x11, [x10, #ARR_FLAGS]
    tbnz x11, #0, 6f
    mov x0, x19
    bl _core_arr_cow
    b 9f
2:  cmp x9, #V_NULL
    b.le 3f
    cmp x9, #V_BOOL
    b.ne 7f
    ldr x10, [x19, #8]
    cbnz x10, 7f
3:  mov x0, #4
    bl _core_arr_new
    cbz x0, 9f
    mov x9, #V_ARRAY
    stp x9, x0, [x19]
    str xzr, [x19, #16]
    str x19, [x0, #ARR_OWNER]
    b 9f
6:  ERR "Cannot use object of type stdClass as array"
    mov x0, #0
    b 9f
7:  ERR "Cannot use a scalar value as an array"
    mov x0, #0
9:  ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// number literal: decimal, 0x hex, 0b binary, 0o / leading-0 octal, '_'
// separators; floats 1.5 .5 1. 1e3 1_000.5 1E-3; an integer literal past
// int64 is a float (decimal: strtod; others: accumulated as a double)
Lx_num:
    PRO
    mov x21, x27                    // start
    mov x19, #0
    mov x20, #10
    mov x22, #0                     // int64 overflow
    mov x23, #0                     // the value as a double (bits)
    mov x24, #0                     // leading-0 octal (may still be a float)
    mov x25, #0                     // ... with an 8 or 9 in it
    PEEK w9, 0
    cmp w9, #48
    b.ne 2f
    PEEK w10, 1
    orr w11, w10, #0x20
    cmp w11, #120                   // x
    b.ne 11f
    mov x20, #16
    add x27, x27, #2
    b 2f
11: cmp w11, #98                    // b
    b.ne 12f
    mov x20, #2
    add x27, x27, #2
    b 2f
12: cmp w11, #111                   // o
    b.ne 13f
    mov x20, #8
    add x27, x27, #2
    b 2f
13: sub w12, w10, #48
    cmp w12, #9
    b.hi 2f
    mov x20, #8
    mov x24, #1
2:  PEEK w9, 0
    cmp w9, #95                     // _
    b.ne 3f
    add x27, x27, #1
    b 2b
3:  sub w10, w9, #48
    cmp w10, #9
    b.ls 4f
    orr w10, w9, #0x20
    sub w10, w10, #87               // a → 10
    cmp w10, #10
    b.lo 5f
    cmp w10, #35
    b.hi 5f
4:  cmp x10, x20
    b.lo 41f
    cbz x24, 5f                     // 08 / 09: only valid before . or e
    cmp w10, #10
    b.hs 5f
    mov x25, #1
    add x27, x27, #1
    b 2b
41: umulh x11, x19, x20             // value * base + digit, unsigned
    mul x12, x19, x20
    adds x12, x12, x10
    cinc x11, x11, cs
    cmp x11, #0
    ccmp x12, #0, #8, eq
    b.ge 42f                        // still below 2^63
    mov x22, #1
42: mov x19, x12
    ucvtf d1, x20                   // double = double * base + digit
    fmov d0, x23
    fmul d0, d0, d1
    ucvtf d1, x10
    fadd d0, d0, d1
    fmov x23, d0
    add x27, x27, #1
    b 2b
5:  cmp x20, #10                    // . or e: a float (decimal / leading 0)
    b.eq 51f
    cbz x24, 7f
51: PEEK w9, 0
    cmp w9, #46                     // .
    b.ne 54f
    PEEK w10, 1
    sub w11, w10, #48
    cmp w11, #9
    b.ls 52f
    cmp w10, #46                    // "1." — unless a name, string or
    b.eq 7f                         // variable follows (concatenation)
    cmp w10, #36
    b.eq 7f
    cmp w10, #39
    b.eq 7f
    cmp w10, #34
    b.eq 7f
    cmp w10, #95
    b.eq 7f
    orr w11, w10, #0x20
    cmp w11, #101                   // "1.e3" is a float
    b.ne 521f
    PEEK w12, 2
    cmp w12, #43
    b.eq 522f
    cmp w12, #45
    b.ne 523f
522: PEEK w12, 3
523: sub w12, w12, #48
    cmp w12, #9
    b.ls 52f
521: sub w11, w11, #97
    cmp w11, #25
    b.ls 7f
    cmp w10, #127
    b.hi 7f
52: add x27, x27, #1
53: PEEK w9, 0                      // fraction digits
    cmp w9, #95
    b.eq 531f
    sub w10, w9, #48
    cmp w10, #9
    b.hi 54f
531: add x27, x27, #1
    b 53b
54: orr w9, w9, #0x20               // exponent
    cmp w9, #101
    b.ne 56f
    PEEK w10, 1
    mov x11, #1
    cmp w10, #43
    b.eq 541f
    cmp w10, #45
    b.ne 542f
541: PEEK w10, 2
    mov x11, #2
542: sub w10, w10, #48
    cmp w10, #9
    b.hi 56f
    add x27, x27, x11
55: PEEK w9, 0
    cmp w9, #95
    b.eq 551f
    sub w10, w9, #48
    cmp w10, #9
    b.hi 56f
551: add x27, x27, #1
    b 55b
56: mov x10, x21                    // a '.' or 'e' in the token: a float
57: cmp x10, x27
    b.hs 7f
    ldrb w11, [x10], #1
    cmp w11, #46
    b.eq 60f
    orr w11, w11, #0x20
    cmp w11, #101
    b.eq 60f
    b 57b
60: sub x0, x27, x21                // strtod on the digits without '_'
    add x0, x0, #1
    bl _core_arena_alloc
    cbz x0, 8f
    mov x9, x0
    mov x10, x21
61: cmp x10, x27
    b.hs 62f
    ldrb w11, [x10], #1
    cmp w11, #95
    b.eq 61b
    strb w11, [x9], #1
    b 61b
62: sub x1, x9, x0
    bl _math_flt_strtod
    mov x1, x0
    mov x0, #V_FLOAT
    mov x2, #0
    EPI
7:  cbz x25, 71f                    // octal with a stray 8 / 9
    ERR "Invalid numeric literal"
    b 8f
71: cbz x22, 8f
    cmp x20, #10
    b.eq 60b
    mov x0, #V_FLOAT                // past int64 in hex / octal / binary
    mov x1, x23
    mov x2, #0
    EPI
8:  mov x0, #V_INT
    mov x1, x19
    mov x2, #0
    EPI

// '…' — escapes \' and \\ only
Lx_sq:
    PRO
    add x27, x27, #1
    mov x19, x27
    mov x21, #0
1:  cmp x27, x28
    b.hs 8f
    ldrb w9, [x27]
    cmp w9, #39
    b.eq 3f
    cmp w9, #92
    b.ne 2f
    PEEK w10, 1
    cmp w10, #39
    b.eq 15f
    cmp w10, #92
    b.ne 2f
15: mov x21, #1
    add x27, x27, #2
    b 1b
2:  add x27, x27, #1
    b 1b
3:  sub x20, x27, x19
    add x27, x27, #1
    IF_SKIP 9f
    cbnz x21, 4f
    mov x0, #V_STR
    mov x1, x19
    mov x2, x20
    EPI
4:  mov x0, x20
    bl _core_arena_alloc
    cbz x0, 7f
    mov x22, x0
    mov x23, x0
    mov x24, x19
    add x25, x19, x20
5:  cmp x24, x25
    b.hs 6f
    ldrb w9, [x24], #1
    cmp w9, #92
    b.ne 55f
    cmp x24, x25
    b.hs 55f
    ldrb w10, [x24]
    cmp w10, #39
    b.eq 54f
    cmp w10, #92
    b.ne 55f
54: mov w9, w10
    add x24, x24, #1
55: strb w9, [x23], #1
    b 5b
6:  mov x0, #V_STR
    mov x1, x22
    sub x2, x23, x22
    EPI
7:  ERR "out of memory"
    b 9f
8:  ERR "syntax error, unterminated string"
9:  NULL3
    EPI

// "…" — escapes and interpolation. While building, the cursor walks the
// string contents (x28 = closing quote) so {$expr} can use the parser.
//   x19 segment start, x20 write ptr, x21/x22 result so far, x23 resume, x24 end
.macro DQ_APPEND                    // append (x0 ptr, x1 len) to x21/x22
    cbz x1, Lda1_\@
    cbnz x22, Lda0_\@
    mov x21, x0
    mov x22, x1
    b Lda1_\@
Lda0_\@:
    mov x4, x0
    mov x5, x1
    mov x3, #V_STR
    mov x0, #V_STR
    mov x1, x21
    mov x2, x22
    bl _core_val_concat
    mov x21, x1
    mov x22, x2
Lda1_\@:
.endm

.macro DQ_FLUSH
    mov x0, x19
    sub x1, x20, x19
    mov x19, x20
    DQ_APPEND
.endm

Lx_dq:
    PRO
    add x27, x27, #1
    mov x19, x27
    mov x21, #0                     // saw \ or $ ?
1:  cmp x27, x28
    b.hs Ldq_unterm
    ldrb w9, [x27]
    cmp w9, #34
    b.eq 3f
    cmp w9, #92
    b.ne 2f
    mov x21, #1
    add x27, x27, #2
    b 1b
2:  cmp w9, #36
    b.ne 21f
    mov x21, #1
21: add x27, x27, #1
    b 1b
3:  mov x20, x27                    // closing quote
    add x27, x27, #1
    IF_SKIP Ldq_null
    cbnz x21, 4f
    mov x0, #V_STR
    mov x1, x19
    sub x2, x20, x19
    EPI
4:  mov x23, x27
    mov x24, x28
    mov x27, x19
    mov x28, x20
    sub x0, x20, x19
    add x0, x0, #1
    bl _core_arena_alloc
    cbz x0, Ldq_oom
    mov x19, x0
    mov x20, x0
    mov x21, x0
    mov x22, #0
Ldq_loop:
    cmp x27, x28
    b.hs Ldq_done
    ldrb w9, [x27]
    cmp w9, #92
    b.eq Ldq_esc
    cmp w9, #36
    b.eq Ldq_dollar
    cmp w9, #123                    // {$
    b.eq Ldq_brace
Ldq_lit:
    strb w9, [x20], #1
    add x27, x27, #1
    b Ldq_loop
Ldq_brace:
    PEEK w10, 1
    cmp w10, #36
    b.ne Ldq_lit
    DQ_FLUSH
    add x27, x27, #1
    bl Lx_or
    bl _core_val_to_str
    mov x25, x0
    mov x26, x1
    mov w0, #125                    // }
    bl Lx_expect
    mov x0, x25
    mov x1, x26
    DQ_APPEND
    b Ldq_loop
Ldq_dollar:
    PEEK w0, 1
    bl Lx_isid0
    mov w9, #36
    cbz x0, Ldq_lit
    DQ_FLUSH
    bl Lx_dq_var
    bl _core_val_to_str
    DQ_APPEND
    b Ldq_loop
Ldq_esc:
    PEEK w10, 1
    mov w11, #10
    cmp w10, #110                   // n
    b.eq 2f
    mov w11, #9
    cmp w10, #116                   // t
    b.eq 2f
    mov w11, #13
    cmp w10, #114                   // r
    b.eq 2f
    mov w11, #11
    cmp w10, #118                   // v
    b.eq 2f
    mov w11, #27
    cmp w10, #101                   // e
    b.eq 2f
    mov w11, #12
    cmp w10, #102                   // f
    b.eq 2f
    mov w11, #92
    cmp w10, #92
    b.eq 2f
    mov w11, #36
    cmp w10, #36
    b.eq 2f
    mov w11, #34
    cmp w10, #34
    b.eq 2f
    cmp w10, #120                   // \xHH
    b.eq 4f
    cmp w10, #117                   // \u{hex}
    b.eq 5f
    sub w12, w10, #48               // \ooo
    cmp w12, #7
    b.ls 3f
1:  mov w9, #92                     // unknown: keep the backslash
    b Ldq_lit
2:  strb w11, [x20], #1
    add x27, x27, #2
    b Ldq_loop
3:  add x27, x27, #1
    mov w11, #0
    mov x13, #0
31: cmp x13, #3
    b.hs 32f
    PEEK w10, 0
    sub w12, w10, #48
    cmp w12, #7
    b.hi 32f
    add w11, w12, w11, lsl #3
    add x27, x27, #1
    add x13, x13, #1
    b 31b
32: strb w11, [x20], #1
    b Ldq_loop
4:  PEEK w10, 2
    bl Ldq_hexval
    cmp w12, #15
    b.hi 1b
    add x27, x27, #2
    mov w11, #0
    mov x13, #0
41: cmp x13, #2
    b.hs 42f
    PEEK w10, 0
    bl Ldq_hexval
    cmp w12, #15
    b.hi 42f
    add w11, w12, w11, lsl #4
    add x27, x27, #1
    add x13, x13, #1
    b 41b
42: strb w11, [x20], #1
    b Ldq_loop
5:  PEEK w10, 2
    cmp w10, #123
    b.ne 1b
    mov x14, x27                    // to rewind on a malformed escape
    add x27, x27, #3
    mov w11, #0
    mov x13, #0
51: PEEK w10, 0
    cmp w10, #125
    b.eq 52f
    bl Ldq_hexval
    cmp w12, #15
    b.hi 59f
    add w11, w12, w11, lsl #4
    add x27, x27, #1
    add x13, x13, #1
    cmp x13, #6
    b.hi 59f
    b 51b
52: cbz x13, 59f
    add x27, x27, #1                // }
    mov w12, #0x110000
    cmp w11, w12
    b.hs 59f
    cmp w11, #0x80                  // UTF-8 encode
    b.hs 53f
    strb w11, [x20], #1
    b Ldq_loop
53: cmp w11, #0x800
    b.hs 54f
    lsr w12, w11, #6
    orr w12, w12, #0xc0
    strb w12, [x20], #1
    b 57f
54: cmp w11, #0x10000
    b.hs 55f
    lsr w12, w11, #12
    orr w12, w12, #0xe0
    strb w12, [x20], #1
    b 56f
55: lsr w12, w11, #18
    orr w12, w12, #0xf0
    strb w12, [x20], #1
    lsr w12, w11, #12
    and w12, w12, #0x3f
    orr w12, w12, #0x80
    strb w12, [x20], #1
56: lsr w12, w11, #6
    and w12, w12, #0x3f
    orr w12, w12, #0x80
    strb w12, [x20], #1
57: and w12, w11, #0x3f
    orr w12, w12, #0x80
    strb w12, [x20], #1
    b Ldq_loop
59: mov x27, x14
    ERR "Invalid UTF-8 codepoint escape sequence"
    b Ldq_done
Ldq_done:
    DQ_FLUSH
    mov x27, x23
    mov x28, x24
    mov x0, #V_STR
    mov x1, x21
    mov x2, x22
    EPI
Ldq_oom:
    mov x27, x23
    mov x28, x24
    ERR "out of memory"
    b Ldq_null
Ldq_unterm:
    ERR "syntax error, unterminated string"
Ldq_null:
    NULL3
    EPI

// w12 = hex value of w10, or > 15 (leaf, clobbers w12 only)
Ldq_hexval:
    sub w12, w10, #48
    cmp w12, #9
    b.ls 1f
    orr w12, w10, #0x20
    sub w12, w12, #87
    cmp w12, #10
    b.hs 1f
    mov w12, #99
1:  ret

// (t,a,b) Lx_dq_var() — simple interpolation at '$': $name, $name[key],
// $name->prop. key: digits, -digits, bare word, or $var.
Lx_dq_var:
    PRO
    add x27, x27, #1
    bl Lx_name
    bl Lx_readvar
    SAVE3
    PEEK w9, 0
    cmp w9, #91
    b.eq 2f
    cmp w9, #45
    b.ne 9f
    PEEK w9, 1
    cmp w9, #62
    b.ne 9f
    PEEK w0, 2
    bl Lx_isid0
    cbz x0, 9f
    add x27, x27, #2
    bl Lx_name
    mov x3, x0
    mov x4, x1
    LOAD3
    bl _core_val_prop
    SAVE3
    b 9f
2:  add x27, x27, #1
    PEEK w9, 0
    cmp w9, #36
    b.ne 3f
    add x27, x27, #1
    bl Lx_name
    bl Lx_readvar
    b 6f
3:  mov x22, #0                     // negative?
    cmp w9, #45
    b.ne 31f
    mov x22, #1
    add x27, x27, #1
    PEEK w9, 0
31: sub w10, w9, #48
    cmp w10, #9
    b.hi 5f
    mov x23, #0
    mov x24, #10
4:  PEEK w9, 0
    sub w10, w9, #48
    cmp w10, #9
    b.hi 41f
    madd x23, x23, x24, x10
    add x27, x27, #1
    b 4b
41: cbz x22, 42f
    neg x23, x23
42: mov x0, #V_INT
    mov x1, x23
    mov x2, #0
    b 6f
5:  bl Lx_name
    cbz x1, 8f
    mov x2, x1
    mov x1, x0
    mov x0, #V_STR
6:  mov x22, x0
    mov x23, x1
    mov x24, x2
    PEEK w9, 0
    cmp w9, #93
    b.ne 8f
    add x27, x27, #1
    mov x3, x22
    mov x4, x23
    mov x5, x24
    LOAD3
    bl _core_val_index
    SAVE3
    b 9f
8:  ERR "syntax error in string interpolation"
9:  LOAD3
    EPI

// [ … ] or array( … ): cursor at the opening bracket; w0 = closing char
Lx_arrlit:
    PRO
    mov w19, w0
    add x27, x27, #1
    mov x20, #0
    IF_SKIP 1f
    mov x0, #4
    bl _core_arr_new
    mov x20, x0
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, w19
    b.eq 8f
    bl Lx_or
    mov x21, x0
    mov x22, x1
    mov x23, x2
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #61                     // =>
    b.ne 4f
    PEEK w9, 1
    cmp w9, #62
    b.ne 4f
    add x27, x27, #2
    bl Lx_or
    mov x24, x0
    mov x25, x1
    mov x26, x2
    cbz x20, 5f
    cmp x21, #V_NULL
    b.ge 3f
    mov x21, #V_NULL
3:  mov x0, x20
    mov x1, x21
    mov x2, x22
    mov x3, x23
    bl _core_arr_slot
    mov x1, x24
    mov x2, x25
    mov x3, x26
    bl Lx_put
    b 5f
4:  cbz x20, 5f
    mov x0, x20
    bl _core_arr_push
    mov x1, x21
    mov x2, x22
    mov x3, x23
    bl Lx_put
5:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #44                     // ,
    b.ne 6f
    add x27, x27, #1
    b 1b
6:  cmp w9, w19
    b.eq 8f
    ERR "syntax error in array literal"
    b 9f
8:  add x27, x27, #1
9:  cbz x20, 91f
    mov x0, #V_ARRAY
    mov x1, x20
    mov x2, #0
    EPI
91: NULL3
    EPI

// names: true/false/null, constants, isset/empty/array(…), function calls,
// Class::method(…) (namespace prefixes are dropped: \Illuminate\Support\Str → Str)
Lx_namex:
    PRO
    bl Lx_qname
    add x9, x0, x1
    mov x19, x0
1:  cmp x0, x9                      // strip up to the last '\'
    b.hs 2f
    ldrb w10, [x0], #1
    cmp w10, #92
    b.ne 1b
    mov x19, x0
    b 1b
2:  sub x20, x9, x19
    cbz x20, Ln_syntax
    PEEK w9, 0
    cmp w9, #58                     // Class::method
    b.ne 3f
    PEEK w9, 1
    cmp w9, #58
    b.ne 3f
    add x27, x27, #2
    bl Lx_name
    cbz x1, Ln_syntax
    add x9, x0, x1
    sub x20, x9, x19
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.eq Ln_call
    ERR "class constants are not supported"
    b Ln_null
3:  mov x0, x19                     // D6: new, throw, static
    mov x1, x20
    LSTR x2, "new"
    bl Lx_ieq
    cbz x0, 31f
    bl Lx_new
    EPI
31: mov x0, x19
    mov x1, x20
    LSTR x2, "throw"
    bl Lx_ieq
    cbz x0, 32f
    bl Lx_throw
    EPI
32: mov x0, x19
    mov x1, x20
    LSTR x2, "static"
    bl Lx_ieq
    cbz x0, 33f
    bl Lx_static
    EPI
33: bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.eq Ln_callish
    mov x0, x19
    mov x1, x20
    LSTR x2, "true"
    bl Lx_ieq
    cbz x0, 4f
    mov x1, #1
    b Ln_bool
4:  mov x0, x19
    mov x1, x20
    LSTR x2, "false"
    bl Lx_ieq
    cbz x0, 5f
    mov x1, #0
    b Ln_bool
5:  mov x0, x19
    mov x1, x20
    LSTR x2, "null"
    bl Lx_ieq
    cbnz x0, Ln_null
    mov x0, x19
    mov x1, x20
    LSTR x2, "php_eol"
    bl Lx_ieq
    cbz x0, 6f
    mov x0, #V_STR
    LA x1, l_x_eol
    mov x2, #1
    EPI
6:  mov x0, x19
    mov x1, x20
    LSTR x2, "php_int_max"
    bl Lx_ieq
    cbz x0, 7f
    mov x1, #-1
    lsr x1, x1, #1
    b Ln_int
7:  mov x21, #0
    mov x0, x19
    mov x1, x20
    LSTR x2, "str_pad_left"
    bl Lx_ieq
    cbnz x0, 71f
    mov x21, #1
    mov x0, x19
    mov x1, x20
    LSTR x2, "str_pad_right"
    bl Lx_ieq
    cbnz x0, 71f
    mov x21, #2
    mov x0, x19
    mov x1, x20
    LSTR x2, "str_pad_both"
    bl Lx_ieq
    cbnz x0, 71f
    LA x21, l_x_consts
72: ldr x2, [x21]
    cbz x2, 73f
    mov x0, x19
    mov x1, x20
    bl Lx_ieq
    cbnz x0, 74f
    add x21, x21, #24
    b 72b
74: ldp x0, x1, [x21, #8]
    mov x2, #0
    EPI
73: ERR "Undefined constant"
    b Ln_null
71: mov x1, x21
Ln_int:
    mov x0, #V_INT
    mov x2, #0
    EPI
Ln_bool:
    mov x0, #V_BOOL
    mov x2, #0
    EPI
Ln_callish:
    mov x0, x19
    mov x1, x20
    LSTR x2, "fn"
    bl Lx_ieq
    cbz x0, 0f
    bl Lx_arrow
    EPI
0:  mov x0, x19
    mov x1, x20
    LSTR x2, "function"
    bl Lx_ieq
    cbz x0, 0f
    bl Lx_closure
    EPI
0:  mov x0, x19
    mov x1, x20
    LSTR x2, "isset"
    bl Lx_ieq
    cbz x0, 1f
    bl Lx_isset
    EPI
1:  mov x0, x19
    mov x1, x20
    LSTR x2, "empty"
    bl Lx_ieq
    cbz x0, 2f
    bl Lx_empty
    EPI
2:  mov x0, x19
    mov x1, x20
    LSTR x2, "array"
    bl Lx_ieq
    cbz x0, Ln_call
    mov w0, #41
    bl Lx_arrlit
    EPI
Ln_call:
    mov x0, x19
    mov x1, x20
    bl Lx_fcall
    EPI
Ln_syntax:
    ERR "syntax error, unexpected token"
Ln_null:
    NULL3
    EPI

// isset(a, b, …) — true when every argument is set and not null
Lx_isset:
    PRO
    add x27, x27, #1
    mov x19, #1
1:  bl Lx_or
    cmp x0, #V_NULL
    b.gt 2f
    mov x19, #0
2:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #44
    b.ne 3f
    add x27, x27, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #41
    b.eq 8f
    b 1b
3:  cmp w9, #41
    b.eq 8f
    ERR "syntax error in isset()"
    b 9f
8:  add x27, x27, #1
9:  IF_SKIP 91f
    mov x0, #V_BOOL
    mov x1, x19
    mov x2, #0
    EPI
91: NULL3
    EPI

// empty(x)
Lx_empty:
    PRO
    add x27, x27, #1
    bl Lx_or
    SAVE3
    mov w0, #41
    bl Lx_expect
    IF_SKIP 9f
    LOAD3
    bl _core_val_truthy
    cmp x0, #0
    cset x1, eq
    mov x0, #V_BOOL
    mov x2, #0
    EPI
9:  NULL3
    EPI

// argc Lx_args(argv) — parse "( a, b, … )" into consecutive slots
Lx_args:
    PRO
    mov x19, x0
    mov x20, #0
    add x27, x27, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #41
    b.eq 8f
1:  bl Lx_or
    IF_SKIP 2f
    cmp x20, #MAX_ARGS
    b.hs 15f
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x9, #SLOT_SIZE
    madd x0, x20, x9, x19
    bl Lx_put
    b 2f
15: ERR "too many arguments"
2:  add x20, x20, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #44
    b.ne 3f
    add x27, x27, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #41
    b.eq 8f
    b 1b
3:  cmp w9, #41
    b.eq 8f
    ERR "syntax error in argument list"
    b 9f
8:  add x27, x27, #1
9:  mov x0, x20
    cmp x0, #MAX_ARGS
    b.ls 91f
    mov x0, #MAX_ARGS
91: EPI

// (t,a,b) Lx_fcall(name_ptr, name_len) — cursor at '('
Lx_fcall:
    PRO
    mov x19, x0
    mov x20, x1
    mov x21, x27                    // D6: name(...) — a first-class callable
    add x27, x27, #1
    bl Lx_ws
    LSTR x0, "..."
    bl Lx_at
    cbz x0, 1f
    add x27, x27, #3
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #41
    b.ne 1f
    add x27, x27, #1
    IF_SKIP 2f
    mov x0, x19
    mov x1, x20
    bl Lx_named_closure
    EPI
2:  NULL3
    EPI
1:  mov x27, x21
    sub sp, sp, #(MAX_ARGS * SLOT_SIZE)
    mov x0, sp
    bl Lx_args
    mov x21, x0
    IF_SKIP 9f
    TLDG x9, T_val_error
    cbnz x9, 9f
    mov x0, x19
    mov x1, x20
    mov x2, sp
    mov x3, x21
    bl _core_call_function
    b 10f
9:  NULL3
10: add sp, sp, #(MAX_ARGS * SLOT_SIZE)
    EPI

// (t,a,b) Lx_mcall(t,a,b receiver, name_ptr, name_len) — cursor at '('
Lx_mcall:
    PRO
    sub sp, sp, #(MAX_ARGS * SLOT_SIZE + 32)
    mov x19, x3
    mov x20, x4
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x0, sp
    bl Lx_put                       // receiver slot at [sp]
    add x0, sp, #32
    bl Lx_args
    mov x21, x0
    IF_SKIP 9f
    TLDG x9, T_val_error
    cbnz x9, 9f
    mov x0, sp
    mov x1, x19
    mov x2, x20
    add x3, sp, #32
    mov x4, x21
    bl _core_call_method
    b 10f
9:  NULL3
10: add sp, sp, #(MAX_ARGS * SLOT_SIZE + 32)
    EPI

// (t,a,b) Lx_vcall(t,a,b callee) — cursor at '(': $f(...), (fn ...)(...)
Lx_vcall:
    PRO
    sub sp, sp, #(MAX_ARGS * SLOT_SIZE + 32)
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x0, sp
    bl Lx_put                       // the callee at [sp]
    add x0, sp, #32
    bl Lx_args
    mov x21, x0
    IF_SKIP 9f
    TLDG x9, T_val_error
    cbnz x9, 9f
    ldp x0, x1, [sp]
    ldr x2, [sp, #16]
    add x3, sp, #32
    mov x4, x21
    bl _core_val_call
    b 10f
9:  NULL3
10: add sp, sp, #(MAX_ARGS * SLOT_SIZE + 32)
    EPI

// cstr _lang_exc_class_name(EXC*) — leaf: an exception's class (get_class(),
// the OBJ_EXCEPTION class record's CLS_NAMEOF; Lang/registry.s)
FN _lang_exc_class_name
    ldr x0, [x0, #EX_CLASS]
    ret

// n Lx_params(buf) — D6 (from Lx_arrow): cursor at '(': the parameter list
// into CLP_SIZE records at buf. Type hints, ?, |, & are skipped; defaults
// are parsed with the skip flag up and kept as source. Cursor after ')'.
// n = -1 on a syntax error (the caller reports it) or too many parameters.
//   x19 count  x20 default start  x21 buf  x26 the caller's skip flag
Lx_params:
    PRO
    mov x21, x0
    TLDG x26, T_expr_skip
    add x27, x27, #1                // (
    mov x19, #0
    mov x22, #0                     // D6: `...` read (variadic)
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #41                     // )
    b.eq 5f
2:  bl Lx_ws                        // type hints, ?, |, &
    PEEK w9, 0
    cmp w9, #36                     // $
    b.eq 3f
    cmp w9, #63                     // ?
    b.eq 21f
    cmp w9, #124                    // |
    b.eq 21f
    cmp w9, #38                     // &
    b.eq 21f
    cmp w9, #46                     // ... (D6: variadic: CLP_DEF = -1)
    b.eq 22f
    mov w0, w9
    bl Lx_isid0
    cbz x0, 80f
    bl Lx_qname
    b 2b
21: add x27, x27, #1
    b 2b
22: PEEK w9, 1
    cmp w9, #46
    b.ne 80f
    PEEK w9, 2
    cmp w9, #46
    b.ne 80f
    add x27, x27, #3
    mov x22, #1
    b 2b
3:  add x27, x27, #1
    bl Lx_name
    cbz x1, 80f
    cmp x19, #CL_MAXP
    b.hs 81f
    mov x9, #CLP_SIZE
    madd x9, x19, x9, x21
    stp x0, x1, [x9, #CLP_NAME]
    stp xzr, xzr, [x9, #CLP_DEF]
    cbz x22, 31f
    mov x10, #-1
    str x10, [x9, #CLP_DEF]
    mov x22, #0
31: add x19, x19, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #61                     // = (a default)
    b.ne 4f
    PEEK w10, 1
    cmp w10, #62
    b.eq 4f
    add x27, x27, #1
    bl Lx_ws
    mov x20, x27
    SKIP_ON
    bl Lx_or
    TSTG x26, T_expr_skip, x9
    sub x9, x19, #1
    mov x10, #CLP_SIZE
    madd x9, x9, x10, x21
    sub x10, x27, x20
    stp x20, x10, [x9, #CLP_DEF]
    bl Lx_ws
4:  PEEK w9, 0
    cmp w9, #44                     // ,
    b.ne 41f
    add x27, x27, #1
    b 1b
41: cmp w9, #41
    b.ne 80f
5:  add x27, x27, #1                // )
    mov x0, x19
    EPI
81: ERR "too many parameters"
80: mov x0, #-1
    EPI

// (t,a,b) Lx_arrow() — `fn` was read, cursor at '(': an arrow function.
// Parameters (type hints, & and a return type are skipped; defaults are
// kept as source), then `=>` and the body, parsed with the skip flag up and
// kept as source. The variables the body mentions ($name, also inside
// strings) are captured by value now, as PHP does.
//   x19 parameters  x20 body start  x21 body length  x22 captures
//   x26 the caller's skip flag   params staged at [sp]
Lx_arrow:
    PRO
    sub sp, sp, #(CL_MAXP * CLP_SIZE)
    TLDG x26, T_expr_skip
    mov x0, sp
    bl Lx_params
    tbnz x0, #63, 80f
    mov x19, x0
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #58                     // : return type
    b.ne 6f
    add x27, x27, #1
51: bl Lx_ws
    PEEK w9, 0
    cmp w9, #61                     // =>
    b.eq 6f
    cmp w9, #63
    b.eq 52f
    cmp w9, #124
    b.eq 52f
    mov w0, w9
    bl Lx_isid0
    cbz x0, 80f
    bl Lx_qname
    b 51b
52: add x27, x27, #1
    b 51b
6:  LSTR x0, "=>"
    bl Lx_at
    cbz x0, 80f
    add x27, x27, #2
    bl Lx_ws
    mov x20, x27                    // the body
    SKIP_ON
    bl Lx_or
    TSTG x26, T_expr_skip, x9
    sub x21, x27, x20
    cbnz x26, 90f                   // skipped: nothing is made
    TLDG x9, T_val_error
    cbnz x9, 90f
    // --- the closure record ---
    mov x9, #CLP_SIZE
    mul x0, x19, x9
    add x0, x0, #CL_SIZE
    bl _core_arena_alloc
    cbz x0, 82f
    mov x23, x0
    stp x20, x21, [x23, #CL_BODY]
    add x9, x23, #CL_SIZE
    stp x19, x9, [x23, #CL_NP]
    str xzr, [x23, #CL_CAPS]
    mov x10, #CLK_ARROW
    str x10, [x23, #CL_KIND]
    mov x10, #CLP_SIZE              // copy the parameters
    mul x10, x19, x10
    mov x11, #0
7:  cmp x11, x10
    b.hs 71f
    ldr x12, [sp, x11]
    str x12, [x9, x11]
    add x11, x11, #8
    b 7b
71: // --- captures: every $name in the body that is bound now ---
    mov x24, x20                    // scan cursor
    add x25, x20, x21               // end
72: cmp x24, x25
    b.hs 79f
    ldrb w9, [x24], #1
    cmp w9, #36
    b.ne 72b
    cmp x24, x25
    b.hs 79f
    ldrb w0, [x24]
    bl Lx_isid0
    cbz x0, 72b
    mov x21, x24                    // the name: x21 .. x24
73: add x24, x24, #1
    cmp x24, x25
    b.hs 74f
    ldrb w9, [x24]
    orr w10, w9, #0x20
    sub w10, w10, #97
    cmp w10, #25
    b.ls 73b
    sub w10, w9, #48
    cmp w10, #9
    b.ls 73b
    cmp w9, #95
    b.eq 73b
    cmp w9, #128
    b.hs 73b
74: sub x22, x24, x21               // length
    mov x0, x21                     // $this is never captured
    mov x1, x22
    LSTR x2, "this"
    bl Lx_ieq
    cbnz x0, 72b
    mov x9, #0                      // a parameter?
75: cmp x9, x19
    b.hs 76f
    ldr x10, [x23, #CL_PARAMS]
    mov x11, #CLP_SIZE
    madd x10, x9, x11, x10
    ldp x0, x1, [x10, #CLP_NAME]
    cmp x1, x22
    b.ne 751f
    stp x9, x10, [sp, #-16]!
    mov x1, x21
    mov x2, x22
    bl _core_mem_eq
    ldp x9, x10, [sp], #16
    cbnz x0, 72b
751: add x9, x9, #1
    b 75b
76: mov x0, x21
    mov x1, x22
    bl _lang_var_find
    cbz x0, 72b
    ldr x9, [x0]
    cmn x9, #1                      // V_UNDEF
    b.eq 72b
    stp x0, xzr, [sp, #-16]!
    ldr x0, [x23, #CL_CAPS]
    cbnz x0, 77f
    mov x0, #4
    bl _core_arr_new
    str x0, [x23, #CL_CAPS]
77: mov x1, #V_STR
    mov x2, x21
    mov x3, x22
    bl _core_arr_slot
    ldp x9, xzr, [sp], #16
    ldp x1, x2, [x9]
    ldr x3, [x9, #16]
    bl Lx_put
    b 72b
79: mov x0, #V_OBJECT
    mov x1, #OBJ_CLOSURE
    mov x2, x23
    b 99f
80: ERR "syntax error in arrow function"
    b 90f
81: ERR "too many parameters"
    b 90f
82: ERR "Out of memory"
90: NULL3
99: add sp, sp, #(CL_MAXP * CLP_SIZE)
    EPI

// (t,a,b) _lang_closure_call(CLOSURE*, argv, argc) — a frame that sees only the
// captured variables and the parameters (plus View::share()d data), the
// body evaluated in it
FN _lang_closure_call
    ENTER
    mov x19, x0
    mov x20, x1
    mov x21, x2
    ldr x9, [x19, #CL_KIND]         // D6: strlen(...) calls the function
    cmp x9, #CLK_NAMED
    b.ne 0f
    ldp x0, x1, [x19, #CL_BODY]
    mov x2, x20
    mov x3, x21
    bl _core_call_function
    LEAVE
0:  bl _lang_view_frame_push_isolated
    mov x22, x0
    mov x23, x1
    ldr x24, [x19, #CL_CAPS]        // captured variables
    cbz x24, 3f
    ldr x25, [x24, #ARR_ENTRIES]
    ldr x26, [x24, #ARR_COUNT]
1:  cbz x26, 3f
    ldr x9, [x25, #ENT_KEY]
    cmp x9, #V_STR
    b.ne 2f
    ldr x9, [x25, #ENT_VAL]         // D6: use (&$x) — share the cell
    cmp x9, #V_REF
    b.ne 11f
    ldp x0, x1, [x25, #ENT_KEY + 8]
    ldr x2, [x25, #ENT_VAL + 8]
    bl _lang_var_bind_ref
    b 2f
11: ldp x0, x1, [x25, #ENT_KEY + 8]
    bl _lang_var_slot
    ldp x1, x2, [x25, #ENT_VAL]
    ldr x3, [x25, #ENT_VAL + 16]
    bl Lx_put
2:  add x25, x25, #ENT_SIZE
    sub x26, x26, #1
    b 1b
3:  mov x24, #0                     // parameters
4:  ldr x9, [x19, #CL_NP]
    cmp x24, x9
    b.hs 7f
    ldr x25, [x19, #CL_PARAMS]
    mov x9, #CLP_SIZE
    madd x25, x24, x9, x25
    ldr x9, [x25, #CLP_DEF]         // D6: ...$rest: the other arguments
    cmn x9, #1
    b.eq 60f
    cmp x24, x21
    b.hs 5f
    mov x9, #SLOT_SIZE              // the argument
    madd x26, x24, x9, x20
    ldp x0, x1, [x25, #CLP_NAME]
    bl _lang_var_slot
    ldp x1, x2, [x26]
    ldr x3, [x26, #16]
    bl Lx_put
    b 6f
5:  ldp x0, x1, [x25, #CLP_DEF]     // its default
    cbz x0, 8f
    bl _lang_expr_eval
    mov x26, x0
    mov x27, x1
    mov x28, x2
    ldp x0, x1, [x25, #CLP_NAME]
    bl _lang_var_slot
    mov x1, x26
    mov x2, x27
    mov x3, x28
    bl Lx_put
6:  add x24, x24, #1
    b 4b
60: mov x0, #0
    bl _core_arr_new
    mov x26, x0
61: cmp x24, x21
    b.hs 62f
    mov x0, x26
    bl _core_arr_push
    mov x9, #SLOT_SIZE
    madd x9, x24, x9, x20
    ldp x1, x2, [x9]
    ldr x3, [x9, #16]
    bl Lx_put
    add x24, x24, #1
    b 61b
62: ldp x0, x1, [x25, #CLP_NAME]
    bl _lang_var_slot
    mov x1, #V_ARRAY
    mov x2, x26
    mov x3, #0
    bl Lx_put
7:  ldp x0, x1, [x19, #CL_BODY]
    ldr x9, [x19, #CL_KIND]         // D6: a { body } runs as statements
    cbnz x9, 71f
    bl _lang_expr_eval
    b 72f
71: bl Ls_run_body
72: mov x24, x0
    mov x25, x1
    mov x26, x2
    b 9f
8:  LSTR x0, "ArgumentCountError"   // PHP adds "passed in <file> on line <n>"
    LSTR x1, "Too few arguments to function {closure}()"
    bl _core_val_throw
    mov x24, #V_NULL
    mov x25, #0
    mov x26, #0
9:  mov x0, x22
    mov x1, x23
    bl _lang_view_frame_pop_isolated
    mov x0, x24
    mov x1, x25
    mov x2, x26
    LEAVE

// (array) cast
Lx_to_array:
    PRO
    cmp x0, #V_ARRAY
    b.ne 2f
    ldr x9, [x1, #ARR_FLAGS]
    tbz x9, #0, 9f                  // already a plain array
    mov x0, x1
    bl _core_arr_clone
    ldr x9, [x0, #ARR_FLAGS]
    and x9, x9, #-2
    str x9, [x0, #ARR_FLAGS]
    mov x1, x0
    b 8f
2:  SAVE3
    mov x0, #1
    bl _core_arr_new
    mov x22, x0
    cmp x19, #V_NULL
    b.le 7f
    bl _core_arr_push
    mov x1, x19
    mov x2, x20
    mov x3, x21
    bl Lx_put
7:  mov x1, x22
8:  mov x0, #V_ARRAY
    mov x2, #0
9:  EPI

// (object) cast — a stdClass is an array with ARRF_OBJECT
Lx_to_object:
    PRO
    cmp x0, #V_ARRAY
    b.ne 2f
    ldr x9, [x1, #ARR_FLAGS]
    tbnz x9, #0, 9f                 // already an object
    mov x0, x1
    bl _core_arr_clone
    b 6f
2:  SAVE3
    mov x0, #1
    bl _core_arr_new
    mov x22, x0
    cmp x19, #V_NULL
    b.le 5f
    mov x1, #V_STR
    LA x2, l_x_scalar
    mov x3, #6
    bl _core_arr_slot
    mov x1, x19
    mov x2, x20
    mov x3, x21
    bl Lx_put
5:  mov x0, x22
6:  ldr x9, [x0, #ARR_FLAGS]
    orr x9, x9, #ARRF_OBJECT
    str x9, [x0, #ARR_FLAGS]
    mov x1, x0
    mov x0, #V_ARRAY
    mov x2, #0
9:  EPI

// ===========================================================================
//  Operator matchers and handlers
// ===========================================================================
Lm_or:
    LSTR x0, "or"
    b Lx_kw

Lm_andkw:
    LSTR x0, "and"
    b Lx_kw

Lm_oror:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lx_ws
    LSTR x0, "||"
    bl Lx_at
    cbz x0, 9f
    add x27, x27, #2
9:  ldp x29, x30, [sp], #16
    ret

Lm_andand:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lx_ws
    LSTR x0, "&&"
    bl Lx_at
    cbz x0, 9f
    add x27, x27, #2
9:  ldp x29, x30, [sp], #16
    ret

Lm_eq:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lx_ws
    OPM "===", 3, Lo_id
    OPM "!==", 3, Lo_nid
    OPM "==", 2, Lo_eq
    OPM "!=", 2, Lo_ne
    OPM "<=>", 3, Lo_cmp
    OPM "<>", 2, Lo_ne
8:  mov x0, #0
9:  ldp x29, x30, [sp], #16
    ret

Lm_rel:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lx_ws
    OPX "<=>"
    OPX "<>"
    OPX "<<"
    OPM "<=", 2, Lo_le
    OPM "<", 1, Lo_lt
    OPX ">>"
    OPM ">=", 2, Lo_ge
    OPM ">", 1, Lo_gt
8:  mov x0, #0
9:  ldp x29, x30, [sp], #16
    ret

Lm_cat:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lx_ws
    OPX ".="
    OPX ".."
    OPM ".", 1, Lo_concat
8:  mov x0, #0
9:  ldp x29, x30, [sp], #16
    ret

Lm_add:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lx_ws
    OPX "++"
    OPX "+="
    OPM "+", 1, Lo_add
    OPX "--"
    OPX "-="
    OPX "->"
    OPM "-", 1, Lo_sub
8:  mov x0, #0
9:  ldp x29, x30, [sp], #16
    ret

Lm_mul:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lx_ws
    OPX "**"
    OPX "*="
    OPM "*", 1, Lo_mul
    OPX "/="
    OPM "/", 1, Lo_div
    OPX "%="
    OPM "%", 1, Lo_mod
8:  mov x0, #0
9:  ldp x29, x30, [sp], #16
    ret

Lo_add:    b _core_val_add
Lo_sub:    b _core_val_sub
Lo_mul:    b _core_val_mul
Lo_div:    b _core_val_div
Lo_mod:    b _core_val_mod
Lo_concat: b _core_val_concat

Lo_eq:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_loose_eq
    b Lo_bool
Lo_ne:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_loose_eq
    cmp x0, #0
    cset x0, eq
    b Lo_bool
Lo_id:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_strict_eq
    b Lo_bool
Lo_nid:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_strict_eq
    cmp x0, #0
    cset x0, eq
    b Lo_bool
Lo_cmp:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_compare
    sxtw x1, w0
    mov x0, #V_INT
    mov x2, #0
    ldp x29, x30, [sp], #16
    ret
// leaf: (x0..x2) <-> (x3..x5)
Lo_swap:
    mov x9, x0
    mov x10, x1
    mov x11, x2
    mov x0, x3
    mov x1, x4
    mov x2, x5
    mov x3, x9
    mov x4, x10
    mov x5, x11
    ret
Lo_lt:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_compare
    cmp w0, #0
    cset x0, lt
    b Lo_bool
Lo_le:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _core_val_compare
    cmp w0, #0
    cset x0, le
    b Lo_bool
Lo_gt:                              // a > b is b < a (PHP swaps the operands)
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lo_swap
    bl _core_val_compare
    cmp w0, #0
    cset x0, lt
    b Lo_bool
Lo_ge:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl Lo_swap
    bl _core_val_compare
    cmp w0, #0
    cset x0, le
Lo_bool:
    cmp x0, #0
    cset x1, ne
    mov x0, #V_BOOL
    mov x2, #0
    ldp x29, x30, [sp], #16
    ret

// ===========================================================================
//  D6: closures with a body, new, throw, exceptions
// ===========================================================================

.equ CL_PBUF, (CL_MAXP * CLP_SIZE)  /* staged parameters */
.equ CL_UBUF, (CL_MAXP * 24)        /* staged use (…) entries: name, len, by-ref */

// (t,a,b) Lx_closure() — `function` was read, cursor at '(': a closure with
// a { body }. Parameters as Lx_params, then `use ($a, &$b)`, an optional
// return type, and the body (kept as source; its end found lexically).
// use ($a) copies the value now (as PHP); use (&$b) turns the binding into
// a reference whose cell the closure shares (_lang_var_make_ref).
//   x19 parameters  x20 body start  x21 body length  x22 use count
//   x23 record  x26 the caller's skip flag
Lx_closure:
    PRO
    sub sp, sp, #(CL_PBUF + CL_UBUF)
    TLDG x26, T_expr_skip
    mov x0, sp
    bl Lx_params
    tbnz x0, #63, 80f
    mov x19, x0
    mov x22, #0
    LSTR x0, "use"
    bl Lx_kw
    cbz x0, 3f
    mov w0, #40
    bl Lx_expect
    cbz x0, 90f
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #41                     // )
    b.eq 2f
    mov x23, #0
    cmp w9, #38                     // &
    b.ne 11f
    mov x23, #1
    add x27, x27, #1
    bl Lx_ws
    PEEK w9, 0
11: cmp w9, #36                     // $
    b.ne 80f
    add x27, x27, #1
    bl Lx_name
    cbz x1, 80f
    cmp x22, #CL_MAXP
    b.hs 81f
    mov x9, #24
    mul x9, x22, x9
    add x9, x9, #CL_PBUF
    add x9, sp, x9
    stp x0, x1, [x9]
    str x23, [x9, #16]
    add x22, x22, #1
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #44                     // ,
    b.ne 12f
    add x27, x27, #1
    b 1b
12: cmp w9, #41
    b.ne 80f
2:  add x27, x27, #1                // )
3:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #58                     // : return type
    b.ne 5f
    add x27, x27, #1
4:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #123                    // {
    b.eq 5f
    cmp w9, #63
    b.eq 41f
    cmp w9, #124
    b.eq 41f
    mov w0, w9
    bl Lx_isid0
    cbz x0, 80f
    bl Lx_qname
    b 4b
41: add x27, x27, #1
    b 4b
5:  PEEK w9, 0
    cmp w9, #123
    b.ne 80f
    mov x20, x27                    // the body, braces included
    bl Ls_match
    sub x21, x27, x20
    cbnz x26, 90f                   // skipped: nothing is made
    TLDG x9, T_val_error
    cbnz x9, 90f
    mov x9, #CLP_SIZE               // --- the closure record ---
    mul x0, x19, x9
    add x0, x0, #CL_SIZE
    bl _core_arena_alloc
    cbz x0, 82f
    mov x23, x0
    stp x20, x21, [x23, #CL_BODY]
    add x9, x23, #CL_SIZE
    stp x19, x9, [x23, #CL_NP]
    str xzr, [x23, #CL_CAPS]
    mov x10, #CLK_BODY
    str x10, [x23, #CL_KIND]
    mov x10, #CLP_SIZE              // copy the parameters
    mul x10, x19, x10
    mov x11, #0
6:  cmp x11, x10
    b.hs 7f
    ldr x12, [sp, x11]
    str x12, [x9, x11]
    add x11, x11, #8
    b 6b
7:  mov x24, #0                     // --- the use (…) list ---
71: cmp x24, x22
    b.hs 79f
    mov x9, #24
    mul x9, x24, x9
    add x9, x9, #CL_PBUF
    add x25, sp, x9
    ldr x0, [x23, #CL_CAPS]
    cbnz x0, 72f
    mov x0, #4
    bl _core_arr_new
    str x0, [x23, #CL_CAPS]
72: mov x1, #V_STR
    ldp x2, x3, [x25]
    bl _core_arr_slot
    mov x21, x0                     // its slot in CL_CAPS
    ldr x9, [x25, #16]
    cbz x9, 73f
    ldp x0, x1, [x25]               // by reference
    bl _lang_var_make_ref
    mov x9, #V_REF
    stp x9, x0, [x21]
    str xzr, [x21, #16]
    b 74f
73: ldp x0, x1, [x25]               // by value (undefined → null)
    bl Lx_readvar
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x0, x21
    bl Lx_put
74: add x24, x24, #1
    b 71b
79: mov x0, #V_OBJECT
    mov x1, #OBJ_CLOSURE
    mov x2, x23
    b 99f
80: ERR "syntax error in closure"
    b 90f
81: ERR "too many parameters"
    b 90f
82: ERR "Out of memory"
90: NULL3
99: add sp, sp, #(CL_PBUF + CL_UBUF)
    EPI

// (t,a,b) Lx_named_closure(name_ptr, name_len) — `strlen(...)`: a Closure
// that calls the named function
Lx_named_closure:
    PRO
    mov x19, x0
    mov x20, x1
    mov x0, #CL_SIZE
    bl _core_arena_alloc
    cbz x0, 9f
    stp x19, x20, [x0, #CL_BODY]
    stp xzr, xzr, [x0, #CL_NP]
    str xzr, [x0, #CL_CAPS]
    mov x9, #CLK_NAMED
    str x9, [x0, #CL_KIND]
    mov x2, x0
    mov x0, #V_OBJECT
    mov x1, #OBJ_CLOSURE
    EPI
9:  ERR "Out of memory"
    NULL3
    EPI

// (t,a,b) Lx_static() — `static` was read: static function () … / static fn
Lx_static:
    PRO
    bl Lx_ws
    bl Lx_name
    mov x19, x0
    mov x20, x1
    cbz x1, 8f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.ne 8f
    mov x0, x19
    mov x1, x20
    LSTR x2, "function"
    bl Lx_ieq
    cbz x0, 1f
    bl Lx_closure
    EPI
1:  mov x0, x19
    mov x1, x20
    LSTR x2, "fn"
    bl Lx_ieq
    cbz x0, 8f
    bl Lx_arrow
    EPI
8:  ERR "syntax error, unexpected token"
    NULL3
    EPI

// (t,a,b) Lx_throw() — `throw` was read: throw <expr> (an expression in PHP
// 8; its operand extends as far as possible). The value must be an
// exception object; it becomes the pending error (T_val_exc_obj keeps the
// object for a later catch).
Lx_throw:
    PRO
    bl Lx_or
    IF_SKIP 9f
    TLDG x9, T_val_error
    cbnz x9, 9f
    cmp x0, #V_OBJECT
    b.ne 8f
    cmp x1, #OBJ_EXCEPTION
    b.ne 8f
    mov x19, x2
    ldr x0, [x19, #EX_CLASS]
    ldr x1, [x19, #EX_MSG]
    bl _core_val_throw
    TSTG x19, T_val_exc_obj, x9
    b 9f
8:  LA x0, l_x_error
    LSTR x1, "Can only throw objects"
    bl _core_val_throw
9:  NULL3
    EPI

// (t,a,b) Lx_new() — `new` was read: new Class[(args)]. The exception
// classes of Lang/exceptions.s ($message, $code, $previous), stdClass and
// Illuminate\Support\Collection; other names throw Error 'Class "X" not
// found' (names are resolved as written, against the global namespace).
//   x19 name  x20 its length  x21 argc  args at [sp]
Lx_new:
    PRO
    sub sp, sp, #(MAX_ARGS * SLOT_SIZE)
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #92                     // \Fully\Qualified
    b.ne 1f
    add x27, x27, #1
1:  bl Lx_qname
    cbz x1, 80f
    mov x19, x0
    mov x20, x1
    mov x21, #0
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.ne 2f
    mov x0, sp
    bl Lx_args
    mov x21, x0
2:  IF_SKIP 90f
    TLDG x9, T_val_error
    cbnz x9, 90f
    mov x0, x19
    mov x1, x20
    bl _lang_exc_find
    cbz x0, 3f
    ldr x0, [x0, #EXT_NAME]
    mov x1, sp
    mov x2, x21
    bl _lang_exc_new
    b 99f
3:  mov x0, x19
    mov x1, x20
    LSTR x2, "stdclass"
    bl Lx_ieq
    cbz x0, 4f
    mov x0, #0
    bl _core_arr_new
    ldr x9, [x0, #ARR_FLAGS]
    orr x9, x9, #ARRF_OBJECT
    str x9, [x0, #ARR_FLAGS]
    mov x1, x0
    mov x0, #V_ARRAY
    mov x2, #0
    b 99f
4:  REG_BOUNDS x6, x7, arrclass    // an array class (ARRAY_CLASS): Collection
46: cmp x6, x7                      // (Lx_ieq leaves x6 and x7 alone)
    b.hs 5f
    mov x0, x19
    mov x1, x20
    ldr x2, [x6, #AC_LCNAME]
    bl Lx_ieq
    cbnz x0, 47f
    add x6, x6, #AC_SIZE
    b 46b
47: mov x0, sp
    mov x1, x21
    ldr x9, [x6, #AC_NEW]
    blr x9
    b 99f
5:  add x0, x20, #20                // Error: Class "X" not found
    bl _core_arena_alloc
    cbz x0, 90f
    mov x22, x0
    LA x1, l_x_cnf1
    bl _core_buf_cstr
    mov x1, x19
    mov x2, x20
    bl _core_mem_copy
    LA x1, l_x_cnf2
    bl _core_buf_cstr
    strb wzr, [x0]
    LA x0, l_x_error
    mov x1, x22
    bl _core_val_throw
    b 90f
80: ERR "syntax error, expected a class name"
90: NULL3
99: add sp, sp, #(MAX_ARGS * SLOT_SIZE)
    EPI

// bool Lx_ieqc(ptr, len, cstr) — leaf; ASCII case-insensitive equality,
// both sides folded
Lx_ieqc:
1:  ldrb w4, [x2], #1
    cbz w4, 3f
    cbz x1, 4f
    ldrb w3, [x0], #1
    sub w5, w3, #65
    cmp w5, #25
    add w6, w3, #32
    csel w3, w6, w3, ls
    sub w5, w4, #65
    cmp w5, #25
    add w6, w4, #32
    csel w4, w6, w4, ls
    cmp w3, w4
    b.ne 4f
    sub x1, x1, #1
    b 1b
3:  cmp x1, #0
    cset x0, eq
    ret
4:  mov x0, #0
    ret

// entry _lang_exc_find(name_ptr, name_len) — the class's row in _lang_exc_classes
// (Lang/exceptions.s), or 0
FN _lang_exc_find
    PRO
    mov x19, x0
    mov x20, x1
    LA x21, _lang_exc_classes
1:  ldr x2, [x21, #EXT_NAME]
    cbz x2, 8f
    mov x0, x19
    mov x1, x20
    bl Lx_ieqc
    cbnz x0, 9f
    add x21, x21, #EXT_SIZE
    b 1b
8:  mov x0, #0
    EPI
9:  mov x0, x21
    EPI

// bool _lang_exc_is_a(class_cstr, name_ptr, name_len) — is the class (0 = an
// engine error, taken as Error) the named class or one of its descendants?
FN _lang_exc_is_a
    PRO
    mov x19, x0
    mov x20, x1
    mov x21, x2
    cbnz x19, 1f
    LA x19, l_x_error
1:  mov x0, x20
    mov x1, x21
    mov x2, x19
    bl Lx_ieqc
    cbnz x0, 9f
    mov x0, x19
    bl _core_str_len
    mov x1, x0
    mov x0, x19
    bl _lang_exc_find
    cbz x0, 9f
    ldr x19, [x0, #EXT_PARENT]
    cbnz x19, 1b
    mov x0, #0
9:  EPI

// EXC* _lang_exc_current() — the pending error as an exception object: the
// thrown object itself when there is one, else a new one (class Error for
// an engine error)
FN _lang_exc_current
    PRO
    TLDG x19, T_val_exc
    TLDG x20, T_val_error
    TLDG x21, T_val_exc_obj
    cbz x21, 1f
    ldr x9, [x21, #EX_CLASS]
    cmp x9, x19
    b.ne 1f
    ldr x9, [x21, #EX_MSG]
    cmp x9, x20
    b.ne 1f
    mov x0, x21
    EPI
1:  cbnz x19, 2f
    LA x19, l_x_error
2:  cbnz x20, 3f
    LA x20, l_x_empty
3:  mov x0, #EX_SIZE
    bl _core_arena_alloc
    cbz x0, 9f
    mov x21, x0
    stp x19, x20, [x21, #EX_CLASS]
    mov x0, x20
    bl _core_str_len
    str x0, [x21, #EX_MLEN]
    mov x9, #V_INT
    stp x9, xzr, [x21, #EX_CODE]
    str xzr, [x21, #EX_CODE + 16]
    stp xzr, xzr, [x21, #EX_PREV]
    str xzr, [x21, #EX_PREV + 16]
    mov x0, x21
9:  EPI

// (t,a,b) _lang_exc_new(class_cstr, argv, argc) — new <Exception>($message = "",
// $code = 0, $previous = null)
FN _lang_exc_new
    PRO
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x0, #EX_SIZE
    bl _core_arena_alloc
    cbz x0, 9f
    mov x22, x0
    str x19, [x22, #EX_CLASS]
    LA x0, l_x_empty
    mov x1, #0
    cbz x21, 1f
    ldp x0, x1, [x20]
    ldr x2, [x20, #16]
    bl _core_val_to_str
    bl _core_arena_dup
    cbnz x0, 1f
    LA x0, l_x_empty
    mov x1, #0
1:  stp x0, x1, [x22, #EX_MSG]
    mov x9, #V_INT
    stp x9, xzr, [x22, #EX_CODE]
    str xzr, [x22, #EX_CODE + 16]
    cmp x21, #2
    b.lo 2f
    ldp x9, x10, [x20, #SLOT_SIZE]
    ldr x11, [x20, #SLOT_SIZE + 16]
    stp x9, x10, [x22, #EX_CODE]
    str x11, [x22, #EX_CODE + 16]
2:  stp xzr, xzr, [x22, #EX_PREV]
    str xzr, [x22, #EX_PREV + 16]
    cmp x21, #3
    b.lo 3f
    ldp x9, x10, [x20, #(2 * SLOT_SIZE)]
    ldr x11, [x20, #(2 * SLOT_SIZE + 16)]
    stp x9, x10, [x22, #EX_PREV]
    str x11, [x22, #EX_PREV + 16]
3:  mov x0, #V_OBJECT
    mov x1, #OBJ_EXCEPTION
    mov x2, x22
    EPI
9:  ERR "Out of memory"
    NULL3
    EPI

// ===========================================================================
//  D6: statements — closure bodies and @php blocks
//
//  Statements run straight from the source like expressions. Ls_stmt runs
//  one and returns a completion code; constructs that may have to resume
//  after an inner statement (blocks, loops, if/else chains, try) find the
//  extent of their parts lexically first (Ls_match / Ls_scan_to /
//  Ls_skip_stmt: brackets, strings and comments), so a statement that
//  stops early (break, continue, return, an exception) never leaves the
//  cursor stranded.
// ===========================================================================

.equ SC_NORMAL, 0                   /* cursor after the statement */
.equ SC_BREAK,  1                   /* T_stmt_lvl = levels still to leave */
.equ SC_CONT,   2
.equ SC_RET,    3                   /* T_stmt_ret = the value */
.equ SC_ERR,    4                   /* an error / exception is pending */

// branch to \target when the identifier at (x20, x21) is \word
.macro IFKW word, target
    mov x0, x20
    mov x1, x21
    LSTR x2, "\word"
    bl Lx_ieq
    cbnz x0, \target
.endm

// void Ls_str() — leaf; at a quote: past the closing one (\ escapes)
Ls_str:
    ldrb w10, [x27], #1
1:  cmp x27, x28
    b.hs 9f
    ldrb w9, [x27], #1
    cmp w9, #92
    b.ne 2f
    cmp x27, x28
    b.hs 9f
    add x27, x27, #1
    b 1b
2:  cmp w9, w10
    b.ne 1b
9:  ret

// void Ls_match() — at an opening bracket ( [ {: past its matching closer
Ls_match:
    PRO
    mov x19, #0                     // depth
1:  cmp x27, x28
    b.hs 9f
    ldrb w9, [x27]
    cmp w9, #39
    b.eq 3f
    cmp w9, #34
    b.eq 3f
    cmp w9, #47
    b.eq 4f
    cmp w9, #35
    b.eq 4f
    cmp w9, #40
    b.eq 5f
    cmp w9, #91
    b.eq 5f
    cmp w9, #123
    b.eq 5f
    cmp w9, #41
    b.eq 6f
    cmp w9, #93
    b.eq 6f
    cmp w9, #125
    b.eq 6f
2:  add x27, x27, #1
    b 1b
3:  bl Ls_str
    b 1b
4:  mov x20, x27                    // a comment?
    bl Lx_ws
    cmp x27, x20
    b.eq 2b
    b 1b
5:  add x19, x19, #1
    b 2b
6:  add x27, x27, #1
    subs x19, x19, #1
    b.gt 1b
9:  EPI

// void Ls_scan_to(ch) — to the first ch outside brackets, strings and
// comments (not consumed), or to an unmatched closing bracket / the end
Ls_scan_to:
    PRO
    mov w20, w0
    mov x19, #0
1:  cmp x27, x28
    b.hs 9f
    ldrb w9, [x27]
    cbnz x19, 11f
    cmp w9, w20
    b.eq 9f
11: cmp w9, #39
    b.eq 3f
    cmp w9, #34
    b.eq 3f
    cmp w9, #47
    b.eq 4f
    cmp w9, #35
    b.eq 4f
    cmp w9, #40
    b.eq 5f
    cmp w9, #91
    b.eq 5f
    cmp w9, #123
    b.eq 5f
    cmp w9, #41
    b.eq 6f
    cmp w9, #93
    b.eq 6f
    cmp w9, #125
    b.eq 6f
2:  add x27, x27, #1
    b 1b
3:  bl Ls_str
    b 1b
4:  mov x21, x27
    bl Lx_ws
    cmp x27, x21
    b.eq 2b
    b 1b
5:  add x19, x19, #1
    b 2b
6:  cbz x19, 9f
    sub x19, x19, #1
    b 2b
9:  EPI

// void Ls_skip_stmt() — past one statement, without running it
Ls_skip_stmt:
    PRO
    bl Lx_ws
    cmp x27, x28
    b.hs 99f
    PEEK w9, 0
    cmp w9, #123
    b.ne 1f
    bl Ls_match
    b 99f
1:  cmp w9, #59
    b.ne 2f
    add x27, x27, #1
    b 99f
2:  mov x19, x27
    bl Lx_name
    cbz x1, 80f
    mov x20, x0
    mov x21, x1
    IFKW "if", 10f
    IFKW "while", 20f
    IFKW "for", 20f
    IFKW "foreach", 20f
    IFKW "switch", 20f
    IFKW "do", 30f
    IFKW "try", 40f
    b 80f
10: bl Ls_skip_paren_stmt
11: LSTR x0, "elseif"
    bl Lx_kw
    cbz x0, 12f
    bl Ls_skip_paren_stmt
    b 11b
12: LSTR x0, "else"
    bl Lx_kw
    cbz x0, 99f
    bl Ls_skip_stmt
    b 99f
20: bl Ls_skip_paren_stmt
    b 99f
30: bl Ls_skip_stmt
    LSTR x0, "while"
    bl Lx_kw
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.ne 31f
    bl Ls_match
31: bl Lx_ws
    PEEK w9, 0
    cmp w9, #59
    b.ne 99f
    add x27, x27, #1
    b 99f
40: bl Ls_skip_brace
41: LSTR x0, "catch"
    bl Lx_kw
    cbz x0, 42f
    bl Ls_skip_paren
    bl Ls_skip_brace
    b 41b
42: LSTR x0, "finally"
    bl Lx_kw
    cbz x0, 99f
    bl Ls_skip_brace
    b 99f
80: mov x27, x19                    // an expression statement
    mov w0, #59
    bl Ls_scan_to
    PEEK w9, 0
    cmp w9, #59
    b.ne 99f
    add x27, x27, #1
99: EPI

// void Ls_skip_paren() / Ls_skip_brace() — past a ( … ) / { … } if one is next
Ls_skip_paren:
    mov w0, #40
    b 1f
Ls_skip_brace:
    mov w0, #123
1:  PRO
    mov w19, w0
    bl Lx_ws
    PEEK w9, 0
    cmp w9, w19
    b.ne 9f
    bl Ls_match
9:  EPI

// void Ls_skip_paren_stmt() — past "( … ) statement"
Ls_skip_paren_stmt:
    PRO
    bl Ls_skip_paren
    bl Ls_skip_stmt
    EPI

// code Ls_block() — cursor at '{': run the block's statements; the cursor
// ends after its '}' whatever the outcome
Ls_block:
    PRO
    mov x22, x28
    mov x20, x27
    bl Ls_match
    mov x19, x27                    // after the '}'
    ldrb w9, [x27, #-1]
    cmp w9, #125
    b.ne 7f
    cmp x19, x20
    b.ls 7f
    add x27, x20, #1
    sub x28, x19, #1                // statements end at the '}'
1:  bl Lx_ws
    cmp x27, x28
    b.hs 8f
    bl Ls_stmt
    cbnz x0, 9f
    TLDG x9, T_val_error
    cbz x9, 1b
    mov x0, #SC_ERR
    b 9f
7:  ERR "syntax error, unexpected end of file"
    mov x0, #SC_ERR
    b 9f
8:  mov x0, #SC_NORMAL
9:  mov x27, x19
    mov x28, x22
    EPI

// (t,a,b) Ls_run_body(ptr, len) — a closure's { body }: the value of its
// `return`, or null
Ls_run_body:
    ENTER
    mov x27, x0
    add x28, x0, x1
    TLDG x19, T_expr_skip
    SKIP_OFF
    bl Ls_block
    TSTG x19, T_expr_skip, x9
    cmp x0, #SC_RET
    b.ne 1f
    TLA x9, T_stmt_ret
    ldp x0, x1, [x9]
    ldr x2, [x9, #16]
    LEAVE
1:  cbz x0, 2f
    cmp x0, #SC_CONT
    b.hi 2f
    ERR "'break' not in the 'loop' or 'switch' context"
2:  NULL3
    LEAVE

// code Ls_stmt() — run one statement (see above for the codes)
Ls_stmt:
    PRO
    bl Lx_ws
    cmp x27, x28
    b.hs 90f
    PEEK w9, 0
    cmp w9, #59                     // ;
    b.ne 1f
    add x27, x27, #1
    b 90f
1:  cmp w9, #123                    // { block }
    b.ne 2f
    bl Ls_block
    EPI
2:  mov x19, x27
    bl Lx_name
    cbz x1, 50f
    mov x20, x0
    mov x21, x1
    IFKW "if", 10f
    IFKW "foreach", 11f
    IFKW "while", 12f
    IFKW "for", 13f
    IFKW "do", 14f
    IFKW "return", 15f
    IFKW "break", 16f
    IFKW "continue", 17f
    IFKW "try", 18f
    b 50f
10: bl Ls_if
    EPI
11: bl Ls_foreach
    EPI
12: bl Ls_while
    EPI
13: bl Ls_for
    EPI
14: bl Ls_do
    EPI
15: bl Ls_return
    EPI
16: mov x0, #SC_BREAK
    bl Ls_brkc
    EPI
17: mov x0, #SC_CONT
    bl Ls_brkc
    EPI
18: bl Ls_try
    EPI
50: mov x27, x19                    // an expression statement
    bl Lx_or
    TLDG x9, T_val_error
    cbnz x9, 94f
    bl Lx_ws
    cmp x27, x28
    b.hs 90f
    PEEK w9, 0
    cmp w9, #59
    b.ne 51f
    add x27, x27, #1
    b 90f
51: ERR "syntax error, expected ';'"
94: mov x0, #SC_ERR
    EPI
90: mov x0, #SC_NORMAL
    EPI

// truth Ls_cond() — "( expr )": 1/0, or -1 when an error is pending
Ls_cond:
    PRO
    mov w0, #40
    bl Lx_expect
    cbz x0, 9f
    bl Lx_or
    SAVE3
    mov w0, #41
    bl Lx_expect
    TLDG x9, T_val_error
    cbnz x9, 9f
    LOAD3
    bl _core_val_truthy
    cmp x0, #0
    cset x0, ne
    EPI
9:  mov x0, #-1
    EPI

// action Ls_loopctl(code) — leaf; after a loop body: -1 next iteration,
// 0 leave the loop normally, else the code to propagate
Ls_loopctl:
    cbz x0, 8f
    cmp x0, #SC_CONT
    b.hi 9f
    TLDG x9, T_stmt_lvl
    cmp x9, #1
    b.le 1f
    sub x9, x9, #1                  // break 2 / continue 2: an outer loop's
    TSTG x9, T_stmt_lvl, x10
    ret
1:  cmp x0, #SC_BREAK
    b.ne 8f
    mov x0, #0
    ret
8:  mov x0, #-1
9:  ret

// if (c) s [elseif (c) s]* [else s]
Ls_if:
    PRO
1:  bl Ls_cond
    tbnz x0, #63, 94f
    cbz x0, 5f
    bl Ls_stmt
    cbnz x0, 99f
2:  LSTR x0, "elseif"               // skip the rest of the chain
    bl Lx_kw
    cbz x0, 3f
    bl Ls_skip_paren_stmt
    b 2b
3:  LSTR x0, "else"
    bl Lx_kw
    cbz x0, 90f
    bl Ls_skip_stmt
    b 90f
5:  bl Ls_skip_stmt
    LSTR x0, "elseif"
    bl Lx_kw
    cbnz x0, 1b
    LSTR x0, "else"
    bl Lx_kw
    cbz x0, 90f
    bl Ls_stmt                      // (else if … is an if statement)
    b 99f
90: mov x0, #SC_NORMAL
    b 99f
94: mov x0, #SC_ERR
99: EPI

// while (c) s
//   x19 '('  x20 body  x21 after the body
Ls_while:
    PRO
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.ne 93f
    mov x19, x27
    bl Ls_match
    mov x20, x27
    bl Ls_skip_stmt
    mov x21, x27
1:  mov x27, x19
    bl Ls_cond
    tbnz x0, #63, 94f
    cbz x0, 90f
    mov x27, x20
    bl Ls_stmt
    bl Ls_loopctl
    tbnz x0, #63, 1b
    cbnz x0, 99f
90: mov x27, x21
    mov x0, #SC_NORMAL
    b 99f
93: ERR "syntax error, unexpected token"
94: mov x0, #SC_ERR
99: EPI

// do s while (c);
//   x19 '('  x20 body  x21 after the statement
Ls_do:
    PRO
    bl Lx_ws
    mov x20, x27
    bl Ls_skip_stmt
    LSTR x0, "while"
    bl Lx_kw
    cbz x0, 93f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #40
    b.ne 93f
    mov x19, x27
    bl Ls_match
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #59
    b.ne 93f
    add x27, x27, #1
    mov x21, x27
1:  mov x27, x20
    bl Ls_stmt
    bl Ls_loopctl
    tbnz x0, #63, 2f
    cbnz x0, 99f
    b 90f
2:  mov x27, x19
    bl Ls_cond
    tbnz x0, #63, 94f
    cbnz x0, 1b
90: mov x27, x21
    mov x0, #SC_NORMAL
    b 99f
93: ERR "syntax error, unexpected token"
94: mov x0, #SC_ERR
99: EPI

// (t,a,b, any) Ls_exprs(term) — "e1, e2, … term": the last value, any = 0
// when the list is empty; the terminator is consumed
Ls_exprs:
    PRO
    mov w22, w0
    mov x23, #0
    NULL3
    SAVE3
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, w22
    b.eq 8f
    bl Lx_or
    SAVE3
    mov x23, #1
    TLDG x9, T_val_error
    cbnz x9, 9f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #44
    b.ne 2f
    add x27, x27, #1
    b 1b
2:  cmp w9, w22
    b.eq 8f
    ERR "syntax error, unexpected token"
    b 9f
8:  add x27, x27, #1
9:  LOAD3
    mov x3, x23
    EPI

// for (init; cond; step) s
//   x19 cond  x22 step  x20 body  x21 after the body
Ls_for:
    PRO
    mov w0, #40
    bl Lx_expect
    cbz x0, 94f
    mov w0, #59
    bl Ls_exprs
    TLDG x9, T_val_error
    cbnz x9, 94f
    mov x19, x27
    mov w0, #59
    bl Ls_scan_to
    PEEK w9, 0
    cmp w9, #59
    b.ne 93f
    add x27, x27, #1
    mov x22, x27
    mov w0, #41
    bl Ls_scan_to
    PEEK w9, 0
    cmp w9, #41
    b.ne 93f
    add x27, x27, #1
    mov x20, x27
    bl Ls_skip_stmt
    mov x21, x27
1:  mov x27, x19
    mov w0, #59
    bl Ls_exprs
    mov x23, x3
    TLDG x9, T_val_error
    cbnz x9, 94f
    cbz x23, 2f                     // no condition: true
    bl _core_val_truthy
    cbz x0, 90f
2:  mov x27, x20
    bl Ls_stmt
    bl Ls_loopctl
    tbnz x0, #63, 3f
    cbnz x0, 99f
    b 90f
3:  mov x27, x22
    mov w0, #41
    bl Ls_exprs
    TLDG x9, T_val_error
    cbnz x9, 94f
    b 1b
90: mov x27, x21
    mov x0, #SC_NORMAL
    b 99f
93: ERR "syntax error, unexpected token"
94: mov x0, #SC_ERR
99: EPI

// foreach (expr as [$k =>] $v) s — over an array (a snapshot: the array
// loses its owner, so writes made by the body copy it) or an object's items
//   x19..x20 value target  x21..x22 key target (x21 0: none)  x23 body
//   x24 after the body  x25 ARR*  x26 index  [sp] the subject  [sp+24] entry
Ls_foreach:
    PRO
    sub sp, sp, #32
    mov w0, #40
    bl Lx_expect
    cbz x0, 94f
    bl Lx_or
    stp x0, x1, [sp]
    str x2, [sp, #16]
    TLDG x9, T_val_error
    cbnz x9, 94f
    LSTR x0, "as"
    bl Lx_kw
    cbz x0, 93f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #38
    b.eq 95f
    mov x19, x27
    mov w0, #61                     // the '=' of =>
    bl Ls_scan_to
    mov x20, x27
    mov x21, #0
    PEEK w9, 0
    cmp w9, #61
    b.ne 1f
    PEEK w10, 1
    cmp w10, #62
    b.ne 93f
    mov x21, x19                    // that was the key
    mov x22, x20
    add x27, x27, #2
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #38
    b.eq 95f
    mov x19, x27
    mov w0, #41
    bl Ls_scan_to
    mov x20, x27
1:  PEEK w9, 0
    cmp w9, #41
    b.ne 93f
    add x27, x27, #1
    mov x23, x27
    bl Ls_skip_stmt
    mov x24, x27
    ldr x9, [sp]
    cmp x9, #V_ARRAY
    b.ne 90f                        // PHP warns and skips the loop
    ldr x25, [sp, #8]
    ldr x9, [x25, #ARR_FLAGS]
    tst x9, #ARRF_OBJMASK
    b.ne 2f
    str xzr, [x25, #ARR_OWNER]
2:  mov x26, #0
3:  ldr x9, [x25, #ARR_COUNT]
    cmp x26, x9
    b.hs 90f
    ldr x10, [x25, #ARR_ENTRIES]
    mov x11, #ENT_SIZE
    madd x10, x26, x11, x10
    str x10, [sp, #24]
    add x26, x26, #1
    cbz x21, 4f
    mov x0, x21
    mov x1, x22
    ldp x2, x3, [x10, #ENT_KEY]
    ldr x4, [x10, #ENT_KEY + 16]
    bl Lx_store_lv
    ldr x10, [sp, #24]
4:  mov x0, x19
    mov x1, x20
    ldp x2, x3, [x10, #ENT_VAL]
    ldr x4, [x10, #ENT_VAL + 16]
    bl Lx_store_lv
    TLDG x9, T_val_error
    cbnz x9, 94f
    mov x27, x23
    bl Ls_stmt
    bl Ls_loopctl
    tbnz x0, #63, 3b
    cbnz x0, 99f
90: mov x27, x24
    mov x0, #SC_NORMAL
    b 99f
95: ERR "foreach by reference is not supported"
    b 94f
93: ERR "syntax error, unexpected token"
94: mov x0, #SC_ERR
99: add sp, sp, #32
    EPI

// return [expr];
Ls_return:
    PRO
    NULL3
    SAVE3
    bl Lx_ws
    cmp x27, x28
    b.hs 2f
    PEEK w9, 0
    cmp w9, #59
    b.eq 1f
    bl Lx_or
    SAVE3
    TLDG x9, T_val_error
    cbnz x9, 94f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #59
    b.ne 2f
1:  add x27, x27, #1
2:  TLA x0, T_stmt_ret
    mov x1, x19
    mov x2, x20
    mov x3, x21
    bl Lx_put
    mov x0, #SC_RET
    EPI
94: mov x0, #SC_ERR
    EPI

// code Ls_brkc(code) — break [n]; / continue [n];
Ls_brkc:
    PRO
    mov x19, x0
    mov x20, #1
    bl Lx_ws
    PEEK w9, 0
    sub w10, w9, #48
    cmp w10, #9
    b.hi 1f
    bl Lx_num
    mov x20, x1
    cmp x20, #1
    b.ge 1f
    mov x20, #1
1:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #59
    b.ne 2f
    add x27, x27, #1
2:  TSTG x20, T_stmt_lvl, x9
    mov x0, x19
    EPI

// try { … } [catch (A|B $e) { … }]* [finally { … }]
//   x19 code  x20 1 once a catch ran  x21 this catch matches
//   x22/x23 the catch variable  [sp] the pending state across finally
Ls_try:
    PRO
    sub sp, sp, #64
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #123
    b.ne 93f
    bl Ls_block
    mov x19, x0
    mov x20, #0
1:  LSTR x0, "catch"
    bl Lx_kw
    cbz x0, 5f
    mov w0, #40
    bl Lx_expect
    cbz x0, 94f
    mov x21, #0
2:  bl Lx_ws
    PEEK w9, 0
    cmp w9, #92
    b.ne 21f
    add x27, x27, #1
21: bl Lx_qname
    cbz x1, 93f
    cmp x19, #SC_ERR
    b.ne 22f
    cbnz x20, 22f
    cbnz x21, 22f
    mov x2, x1
    mov x1, x0
    TLDG x0, T_val_exc
    bl _lang_exc_is_a
    mov x21, x0
22: bl Lx_ws
    PEEK w9, 0
    cmp w9, #124                    // |
    b.ne 23f
    add x27, x27, #1
    b 2b
23: mov x22, #0
    cmp w9, #36                     // $e (optional since PHP 8)
    b.ne 24f
    add x27, x27, #1
    bl Lx_name
    mov x22, x0
    mov x23, x1
24: mov w0, #41
    bl Lx_expect
    cbz x0, 94f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #123
    b.ne 93f
    cbz x21, 3f
    mov x20, #1                     // this catch handles it
    bl _lang_exc_current
    mov x24, x0
    bl _core_val_clear_error
    cbz x22, 25f
    mov x0, x22
    mov x1, x23
    bl _lang_var_slot
    mov x1, #V_OBJECT
    mov x2, #OBJ_EXCEPTION
    mov x3, x24
    bl Lx_put
25: bl Ls_block
    mov x19, x0
    b 1b
3:  bl Ls_match
    b 1b
5:  LSTR x0, "finally"
    bl Lx_kw
    cbz x0, 90f
    bl Lx_ws
    PEEK w9, 0
    cmp w9, #123
    b.ne 93f
    TLDG x9, T_val_error            // keep what is pending
    TLDG x10, T_val_exc
    stp x9, x10, [sp]
    TLDG x9, T_val_exc_obj
    TLDG x10, T_stmt_lvl
    stp x9, x10, [sp, #16]
    TLA x9, T_stmt_ret
    ldp x10, x11, [x9]
    ldr x12, [x9, #16]
    stp x10, x11, [sp, #32]
    str x12, [sp, #48]
    bl _core_val_clear_error
    bl Ls_block
    cbnz x0, 99f                    // the finally block's own outcome wins
    ldp x9, x10, [sp]
    TSTG x9, T_val_error, x11
    TSTG x10, T_val_exc, x11
    ldp x9, x10, [sp, #16]
    TSTG x9, T_val_exc_obj, x11
    TSTG x10, T_stmt_lvl, x11
    TLA x9, T_stmt_ret
    ldp x10, x11, [sp, #32]
    ldr x12, [sp, #48]
    stp x10, x11, [x9]
    str x12, [x9, #16]
90: mov x0, x19
    b 99f
93: ERR "syntax error, unexpected token"
94: mov x0, #SC_ERR
99: add sp, sp, #64
    EPI
