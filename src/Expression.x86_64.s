# ============================================================================
#  Blade expressions — a recursive-descent parser that evaluates a PHP
#  expression subset as it reads it (no AST). Contract: framework/View/ENGINE.md
#  x86-64 port of Expression.arm64.s (same structure, labels and messages).
#
#    (t,a,b) _lang_expr_eval(ptr, len)        one expression, trailing input = error
#    void    _lang_expr_exec(ptr, len)        @php: statements separated by ';'
#    void    _lang_expr_assign(lv_ptr, lv_len, t,a,b)   store through an lvalue
#    (t,a,b) _lang_closure_call(CLOSURE*, argv, argc)   D5: run an arrow function
#    (t,a,b) _lang_exc_class_name(EXC*)               get_class() of an exception
#                                        (_core_val_call: Support/Dispatch)
#
#  Local conventions
#    r15 = cursor, r14 = end of input (arm64: x27/x28). They are the parser's
#    "globals": the internal parse functions (PRO/EPI frames) advance r15 and
#    never restore it. Functions that must preserve the cursor (the public
#    entry points, Lx_eval_span, Lx_store_lv) use FULL/FULLEPI, which also
#    save r14/r15.
#    arm64 x19/x20/x21 -> rbx/r12/r13; x22..x26 -> frame slots [rbp+X22..X26].
#    Scratch: r8-r10 (arm64 w9-w11), r11 (PEEK).
#    Values travel in rax, rdx, rcx (results) and rdi, rsi, rdx (arguments).
#
#  Short-circuiting parses the untaken side with _expr_skip raised: nothing
#  is called, stored or allocated, every result is null.
# ============================================================================
.include "ingot.inc"

.equ MAX_DEPTH, 512                 /* ~2 per nesting level of ( ) */
.equ MAX_ARGS,  16

# frame slots (PRO and FULL frames share the layout)
.equ X22, -32
.equ X23, -40
.equ X24, -48
.equ X25, -56
.equ X26, -64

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
l_xc_sort_regular: .asciz "sort_regular"           # D6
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
# float and int constants: name, type, value (names compare case-insensitively)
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

# ---------------------------------------------------------------------------
#  Macros
# ---------------------------------------------------------------------------
# frame that keeps rbx, r12, r13 + five qword slots (not the cursor r14/r15)
.macro PRO
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    sub rsp, 40
.endm

.macro EPI
    lea rsp, [rbp - 24]
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.endm

# PRO + the cursor registers
.macro FULL
    PRO
    push r14
    push r15
.endm

.macro FULLEPI
    lea rsp, [rbp - 80]
    pop r15
    pop r14
    EPI
.endm

# \reg (32-bit) = byte at cursor + \off, or 0 past the end (clobbers r11)
.macro PEEK reg, off
    lea r11, [r15 + \off]
    cmp r11, r14
    jae Lpk0_\@
    movzx \reg, byte ptr [r11]
    jmp Lpk1_\@
Lpk0_\@:
    xor \reg, \reg
Lpk1_\@:
.endm

.macro SKIP_ON
    mov qword ptr fs:[T_expr_skip], 1
.endm

.macro SKIP_OFF
    mov qword ptr fs:[T_expr_skip], 0
.endm

# jump to \label if the skip flag is up (flags only)
.macro IF_SKIP label
    cmp qword ptr fs:[T_expr_skip], 0
    jne \label
.endm

# jump to \label if an error is pending (flags only)
.macro IF_ERR label
    cmp qword ptr fs:[T_val_error], 0
    jne \label
.endm

.macro ERR msg
    LSTR rdi, "\msg"
    call _core_val_set_error
.endm

.macro NULL3
    mov eax, V_NULL
    xor edx, edx
    xor ecx, ecx
.endm

.macro CLR3                         # rbx..r13 = null
    mov ebx, V_NULL
    xor r12d, r12d
    xor r13d, r13d
.endm

.macro SAVE3                        # rbx, r12, r13 = result
    mov rbx, rax
    mov r12, rdx
    mov r13, rcx
.endm

.macro LOAD3                        # result = rbx, r12, r13
    mov rax, rbx
    mov rdx, r12
    mov rcx, r13
.endm

.macro ARG3                         # first operand (rdi, rsi, rdx) = rbx, r12, r13
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
.endm

.macro RES2ARG                      # first operand = the result just returned
    mov rdi, rax
    mov rsi, rdx
    mov rdx, rcx
.endm

.macro RES2B                        # second operand (rcx, r8, r9) = result
    mov r9, rcx
    mov r8, rdx
    mov rcx, rax
.endm

# rax = (setcc) 0/1 from the last test
.macro BOOLNZ reg8, reg32           # reg = (rax != 0)
    test rax, rax
    setne \reg8
    movzx \reg32, \reg8
.endm

.macro BOOLZ reg8, reg32            # reg = (rax == 0)
    test rax, rax
    sete \reg8
    movzx \reg32, \reg8
.endm

# operator matchers: if the input is at \text, consume \n bytes and return
# the handler \handler (OPM) / return "no operator" (OPX)
.macro OPM text, n, handler
    LSTR rdi, "\text"
    call Lx_at
    test rax, rax
    jz Lom\@
    add r15, \n
    lea rax, [rip + \handler]
    jmp 9f
Lom\@:
.endm

.macro OPX text
    LSTR rdi, "\text"
    call Lx_at
    test rax, rax
    jnz 8f
.endm

# rax = Lx_ieq(r12, r13, "\text")  — the (ptr, len) in r12/r13
.macro IEQ_R12 text
    mov rdi, r12
    mov rsi, r13
    LSTR rdx, "\text"
    call Lx_ieq
.endm

# rax = Lx_ieq(rbx, r12, "\text")
.macro IEQ_RBX text
    mov rdi, rbx
    mov rsi, r12
    LSTR rdx, "\text"
    call Lx_ieq
.endm

# ===========================================================================
#  Public entry points
# ===========================================================================

# (t,a,b) _lang_expr_eval(ptr, len)
FN _lang_expr_eval
    FULL
    mov r15, rdi
    lea r14, [rdi + rsi]
    mov rbx, qword ptr fs:[T_expr_skip]
    SKIP_OFF
    call Lx_or
    mov r12, rax
    mov r13, rdx
    mov qword ptr [rbp + X22], rcx
    call Lx_ws
    cmp r15, r14
    jae 1f
    ERR "syntax error, unexpected input after expression"
1:  mov qword ptr fs:[T_expr_skip], rbx
    IF_ERR 2f
    cmp r12, V_UNDEF
    je 2f
    mov rax, r12
    mov rdx, r13
    mov rcx, qword ptr [rbp + X22]
    FULLEPI
2:  NULL3
    FULLEPI

# void _lang_expr_exec(ptr, len)
# D6: statements (if, loops, try, return ...) run by Ls_stmt; a `return` or a
# stray break/continue ends the block.
FN _lang_expr_exec
    FULL
    mov r15, rdi
    lea r14, [rdi + rsi]
    mov rbx, qword ptr fs:[T_expr_skip]
    SKIP_OFF
1:  call Lx_ws
    cmp r15, r14
    jae 9f
    IF_ERR 9f
    call Ls_stmt
    test rax, rax
    jz 1b
9:  mov qword ptr fs:[T_expr_skip], rbx
    FULLEPI

# void _lang_expr_assign(lv_ptr, lv_len, t, a, b)
FN _lang_expr_assign
    FULL
    mov rbx, qword ptr fs:[T_expr_skip]
    SKIP_OFF
    add rsi, rdi
    call Lx_store_lv
    mov qword ptr fs:[T_expr_skip], rbx
    FULLEPI

# ===========================================================================
#  Lexical helpers (leaf functions unless noted)
# ===========================================================================

# skip whitespace and comments (// …, # …, /* … */) — clobbers r8-r10
Lx_ws:
1:  cmp r15, r14
    jae 9f
    movzx r8d, byte ptr [r15]
    cmp r8d, 32
    je 2f
    lea r9d, [r8 - 9]               # \t \n \v \f \r
    cmp r9d, 4
    jbe 2f
    cmp r8d, 47                     # '/'
    je 3f
    cmp r8d, 35                     # '#'
    je 5f
9:  ret
2:  inc r15
    jmp 1b
3:  lea r9, [r15 + 1]
    cmp r9, r14
    jae 9b
    movzx r10d, byte ptr [r9]
    cmp r10d, 47
    je 7f
    cmp r10d, 42                    # '*'
    jne 9b
    add r15, 2
4:  cmp r15, r14                    # inside /* */
    jae 9b
    movzx r8d, byte ptr [r15]
    inc r15
    cmp r8d, 42
    jne 4b
    cmp r15, r14
    jae 9b
    movzx r8d, byte ptr [r15]
    cmp r8d, 47
    jne 4b
    inc r15
    jmp 1b
5:  lea r9, [r15 + 1]               # '#[' is an attribute, not a comment
    cmp r9, r14
    jae 7f
    movzx r10d, byte ptr [r9]
    cmp r10d, 91
    je 9b
7:  cmp r15, r14                    # to the end of the line
    jae 9b
    movzx r8d, byte ptr [r15]
    inc r15
    cmp r8d, 10
    jne 7b
    jmp 1b

# bool Lx_at(cstr) — does the input at the cursor start with cstr?
Lx_at:
    mov r9, r15
1:  movzx r8d, byte ptr [rdi]
    inc rdi
    test r8d, r8d
    jz 2f
    cmp r9, r14
    jae 3f
    movzx r10d, byte ptr [r9]
    inc r9
    cmp r8d, r10d
    jne 3f
    jmp 1b
2:  mov eax, 1
    ret
3:  xor eax, eax
    ret

# bool Lx_isid0(ch) — can ch start an identifier?
Lx_isid0:
    mov eax, edi
    or eax, 0x20
    sub eax, 97
    cmp eax, 25
    jbe 1f
    cmp edi, 95
    je 1f
    cmp edi, 128
    jae 1f
    xor eax, eax
    ret
1:  mov eax, 1
    ret

# (ptr, len) Lx_name() / Lx_qname() — identifier at the cursor (len 0 if
# none); Lx_qname also accepts namespace separators '\'. Clobbers r8-r11.
Lx_name:
    xor r11d, r11d
    jmp 0f
Lx_qname:
    mov r11d, 1
0:  mov rax, r15
    mov r9, r15
1:  cmp r9, r14
    jae 8f
    movzx r8d, byte ptr [r9]
    mov r10d, r8d
    or r10d, 0x20
    sub r10d, 97
    cmp r10d, 25
    jbe 2f
    cmp r8d, 95
    je 2f
    cmp r8d, 128
    jae 2f
    cmp r8d, 92
    jne 3f
    test r11, r11
    jz 8f
    jmp 2f
3:  lea r10d, [r8 - 48]
    cmp r10d, 9
    ja 8f
    cmp r9, rax                     # no leading digit
    je 8f
2:  inc r9
    jmp 1b
8:  mov rdx, r9
    sub rdx, rax
    mov r15, r9
    ret

# bool Lx_ieq(ptr, len, lower_cstr) — ASCII case-insensitive equality
Lx_ieq:
1:  movzx r8d, byte ptr [rdx]
    inc rdx
    test r8d, r8d
    jz 3f
    test rsi, rsi
    jz 4f
    movzx r9d, byte ptr [rdi]
    inc rdi
    lea r10d, [r9 - 65]
    cmp r10d, 25
    ja 2f
    add r9d, 32
2:  cmp r9d, r8d
    jne 4f
    dec rsi
    jmp 1b
3:  xor eax, eax
    test rsi, rsi
    sete al
    ret
4:  xor eax, eax
    ret

# bool Lx_kw(lower_cstr) — consume the keyword if it is the next word
Lx_kw:
    PRO
    mov rbx, rdi
    call Lx_ws
    mov r12, r15
    call Lx_name
    test rdx, rdx
    jz 8f
    mov rdi, rax
    mov rsi, rdx
    mov rdx, rbx
    call Lx_ieq
    test rax, rax
    jnz 9f
8:  mov r15, r12
    xor eax, eax
9:  EPI

# bool Lx_expect(ch) — consume ch (after whitespace) or set a syntax error
Lx_expect:
    push rbx
    mov ebx, edi
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, ebx
    jne 1f
    inc r15
    mov eax, 1
    jmp 9f
1:  ERR "syntax error, unexpected token"
    xor eax, eax
9:  pop rbx
    ret

# (t,a,b) Lx_put(slot, t, a, b) — store a copy of a value into a slot:
# undefined becomes null, an array loses its owner (copy-on-write).
Lx_put:
    cmp rsi, V_UNDEF
    jne 1f
    mov esi, V_NULL
    xor edx, edx
    xor ecx, ecx
1:  cmp rsi, V_ARRAY
    jne 2f
    mov qword ptr [rdx + ARR_OWNER], 0
2:  mov qword ptr [rdi], rsi
    mov qword ptr [rdi + 8], rdx
    mov qword ptr [rdi + 16], rcx
    mov rax, rsi
    ret

# (t,a,b) Lx_readvar(name_ptr, name_len)
Lx_readvar:
    push rbp
    call _lang_var_find
    test rax, rax
    jz 1f
    mov rdx, qword ptr [rax + 8]
    mov rcx, qword ptr [rax + 16]
    mov rax, qword ptr [rax]
    jmp 9f
1:  mov rax, V_UNDEF
    xor edx, edx
    xor ecx, ecx
9:  pop rbp
    ret

# ===========================================================================
#  Precedence levels, loosest first
# ===========================================================================

# or — the top level; also guards the recursion depth
Lx_or:
    PRO
    inc qword ptr fs:[T_expr_depth]
    cmp qword ptr fs:[T_expr_depth], MAX_DEPTH
    ja 8f
    lea rdi, [rip + Lx_xor]
    mov esi, 1
    lea rdx, [rip + Lm_or]
    call Lx_sc
    jmp 9f
8:  ERR "expression nested too deeply"
    NULL3
9:  dec qword ptr fs:[T_expr_depth]
    EPI

Lx_xor:
    PRO
    call Lx_andk
    SAVE3
1:  LSTR rdi, "xor"
    call Lx_kw
    test rax, rax
    jz 9f
    call Lx_andk
    IF_SKIP 2f
    mov qword ptr [rbp + X22], rax
    mov qword ptr [rbp + X23], rdx
    mov qword ptr [rbp + X24], rcx
    ARG3
    call _core_val_truthy
    BOOLNZ al, eax
    mov qword ptr [rbp + X25], rax
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X23]
    mov rdx, qword ptr [rbp + X24]
    call _core_val_truthy
    BOOLNZ al, eax
    xor rax, qword ptr [rbp + X25]
    mov r12, rax
    mov ebx, V_BOOL
    xor r13d, r13d
    jmp 1b
2:  CLR3
    jmp 1b
9:  LOAD3
    EPI

Lx_andk:
    lea rdi, [rip + Lx_tern]
    xor esi, esi
    lea rdx, [rip + Lm_andkw]
    jmp Lx_sc

# ternary  c ? x : y   and   c ?: y
# (assignment is handled where its lvalue starts, in Lx_var)
Lx_tern:
    PRO
    call Lx_coal
    SAVE3
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 63                     # '?'
    jne 9f
    PEEK r8d, 1
    cmp r8d, 63
    je 9f
    inc r15
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 58                     # ':' — the short ternary
    je 5f
    IF_SKIP 4f
    ARG3
    call _core_val_truthy
    test rax, rax
    jz 3f
    call Lx_or                      # taken: middle
    SAVE3
    mov edi, 58
    call Lx_expect
    SKIP_ON
    call Lx_coal
    SKIP_OFF
    jmp 1b
3:  SKIP_ON                         # not taken: else
    call Lx_or
    SKIP_OFF
    mov edi, 58
    call Lx_expect
    call Lx_coal
    SAVE3
    jmp 1b
4:  call Lx_or                      # skipping both
    mov edi, 58
    call Lx_expect
    call Lx_coal
    jmp 6f
5:  inc r15
    IF_SKIP 7f
    ARG3
    call _core_val_truthy
    test rax, rax
    jz 51f
    SKIP_ON
    call Lx_coal
    SKIP_OFF
    jmp 1b
51: call Lx_coal
    SAVE3
    jmp 1b
7:  call Lx_coal
6:  CLR3
    jmp 1b
9:  LOAD3
    EPI

# a ?? b  (right-associative)
Lx_coal:
    PRO
    call Lx_lor
    SAVE3
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 63
    jne 9f
    PEEK r8d, 1
    cmp r8d, 63
    jne 9f
    PEEK r8d, 2
    cmp r8d, 61                     # '??=' is an assignment
    je 9f
    add r15, 2
    IF_SKIP 4f
    cmp rbx, V_NULL
    jle 3f
    SKIP_ON
    call Lx_coal
    SKIP_OFF
    jmp 9f
3:  call Lx_coal
    SAVE3
    jmp 9f
4:  call Lx_coal
    CLR3
9:  LOAD3
    EPI

Lx_lor:
    lea rdi, [rip + Lx_land]
    mov esi, 1
    lea rdx, [rip + Lm_oror]
    jmp Lx_sc

Lx_land:
    lea rdi, [rip + Lx_eq]
    xor esi, esi
    lea rdx, [rip + Lm_andand]
    jmp Lx_sc

Lx_eq:
    lea rdi, [rip + Lx_rel]
    lea rsi, [rip + Lm_eq]
    jmp Lx_bin

Lx_rel:
    lea rdi, [rip + Lx_cat]
    lea rsi, [rip + Lm_rel]
    jmp Lx_bin

Lx_cat:
    lea rdi, [rip + Lx_add]
    lea rsi, [rip + Lm_cat]
    jmp Lx_bin

Lx_add:
    lea rdi, [rip + Lx_mul]
    lea rsi, [rip + Lm_add]
    jmp Lx_bin

Lx_mul:
    lea rdi, [rip + Lx_unary]
    lea rsi, [rip + Lm_mul]
    jmp Lx_bin

# (t,a,b) Lx_sc(next, is_or, matcher) — short-circuit logic, result bool.
# matcher() consumes the operator and returns 1, or returns 0.
Lx_sc:
    PRO
    mov qword ptr [rbp + X23], rdi
    mov qword ptr [rbp + X24], rsi
    mov qword ptr [rbp + X25], rdx
    call qword ptr [rbp + X23]
    SAVE3
1:  call qword ptr [rbp + X25]
    test rax, rax
    jz 9f
    IF_SKIP 5f
    ARG3
    call _core_val_truthy
    BOOLNZ al, eax
    cmp rax, qword ptr [rbp + X24]  # true for or / false for and decides
    je 4f
    call qword ptr [rbp + X23]
    RES2ARG
    call _core_val_truthy
    BOOLNZ al, eax
    mov r12, rax
    mov ebx, V_BOOL
    xor r13d, r13d
    jmp 1b
4:  SKIP_ON
    call qword ptr [rbp + X23]
    SKIP_OFF
    mov ebx, V_BOOL
    mov r12, qword ptr [rbp + X24]
    xor r13d, r13d
    jmp 1b
5:  call qword ptr [rbp + X23]
    CLR3
    jmp 1b
9:  LOAD3
    EPI

# (t,a,b) Lx_bin(next, matcher) — left-associative binary operators.
# matcher() consumes the operator and returns its handler
# (t,a,b) handler(t1,a1,b1, t2,a2,b2), or 0.
Lx_bin:
    PRO
    mov qword ptr [rbp + X23], rdi
    mov qword ptr [rbp + X24], rsi
    call qword ptr [rbp + X23]
    SAVE3
1:  call qword ptr [rbp + X24]
    test rax, rax
    jz 9f
    mov qword ptr [rbp + X25], rax
    call qword ptr [rbp + X23]
    IF_SKIP 2f
    RES2B
    ARG3
    call qword ptr [rbp + X25]
    SAVE3
    jmp 1b
2:  CLR3
    jmp 1b
9:  LOAD3
    EPI

# unary ! - + @ and casts; operand binds tighter than * / %, looser than **
Lx_unary:
    PRO
    inc qword ptr fs:[T_expr_depth]
    cmp qword ptr fs:[T_expr_depth], MAX_DEPTH
    ja Lu_deep
    call Lx_ws
    PEEK r8d, 0
    PEEK r9d, 1
    cmp r8d, r9d                    # ++ / -- : prefix inc/dec (a primary)
    jne 1f
    cmp r8d, 45
    je Lu_pow
    cmp r8d, 43
    je Lu_pow
1:  cmp r8d, 33                     # !
    je Lu_not
    cmp r8d, 45                     # -
    je Lu_neg
    cmp r8d, 43                     # +
    je Lu_pos
    cmp r8d, 64                     # @
    je Lu_at
    cmp r8d, 40                     # ( — maybe a cast
    je Lu_paren
Lu_pow:
    call Lx_pow
    jmp Lu_out
Lu_not:
    inc r15
    call Lx_unary
    IF_SKIP Lu_null
    RES2ARG
    call _core_val_truthy
    BOOLZ dl, edx
    mov eax, V_BOOL
    xor ecx, ecx
    jmp Lu_out
Lu_neg:
    inc r15
    call Lx_unary
    IF_SKIP Lu_null
    RES2ARG
    mov ecx, V_INT                  # PHP compiles -x as x * -1
    mov r8, -1
    xor r9d, r9d
    call _core_val_mul
    jmp Lu_out
Lu_pos:
    inc r15
    call Lx_unary
    IF_SKIP Lu_null
    RES2ARG
    mov ecx, V_INT                  # and +x as x * 1
    mov r8d, 1
    xor r9d, r9d
    call _core_val_mul
    jmp Lu_out
Lu_at:
    inc r15
    call Lx_unary
    jmp Lu_out
Lu_paren:
    mov rbx, r15
    inc r15
    call Lx_ws
    call Lx_name
    test rdx, rdx
    jz Lu_restore
    mov r12, rax
    mov r13, rdx
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 41                     # )
    jne Lu_restore
    mov qword ptr [rbp + X22], 1
    IEQ_R12 "int"
    test rax, rax
    jnz Lu_cast
    IEQ_R12 "integer"
    test rax, rax
    jnz Lu_cast
    mov qword ptr [rbp + X22], 6
    IEQ_R12 "float"
    test rax, rax
    jnz Lu_cast
    IEQ_R12 "double"
    test rax, rax
    jnz Lu_cast
    mov qword ptr [rbp + X22], 2
    IEQ_R12 "string"
    test rax, rax
    jnz Lu_cast
    mov qword ptr [rbp + X22], 3
    IEQ_R12 "bool"
    test rax, rax
    jnz Lu_cast
    IEQ_R12 "boolean"
    test rax, rax
    jnz Lu_cast
    mov qword ptr [rbp + X22], 4
    IEQ_R12 "array"
    test rax, rax
    jnz Lu_cast
    mov qword ptr [rbp + X22], 5
    IEQ_R12 "object"
    test rax, rax
    jnz Lu_cast
Lu_restore:
    mov r15, rbx
    jmp Lu_pow
Lu_cast:
    inc r15                         # )
    call Lx_unary
    IF_SKIP Lu_null
    RES2ARG
    cmp qword ptr [rbp + X22], 1
    jne 6f
    call _core_val_to_int
    mov rdx, rax
    mov eax, V_INT
    xor ecx, ecx
    jmp Lu_out
6:  cmp qword ptr [rbp + X22], 6
    jne 1f
    call _core_val_to_float
    mov rdx, rax
    mov eax, V_FLOAT
    xor ecx, ecx
    jmp Lu_out
1:  cmp qword ptr [rbp + X22], 2
    jne 2f
    call _core_val_to_str
    mov rcx, rdx
    mov rdx, rax
    mov eax, V_STR
    jmp Lu_out
2:  cmp qword ptr [rbp + X22], 3
    jne 3f
    call _core_val_truthy
    BOOLNZ dl, edx
    mov eax, V_BOOL
    xor ecx, ecx
    jmp Lu_out
3:  cmp qword ptr [rbp + X22], 4
    jne 4f
    call Lx_to_array
    jmp Lu_out
4:  call Lx_to_object
    jmp Lu_out
Lu_deep:
    ERR "expression nested too deeply"
Lu_null:
    NULL3
Lu_out:
    dec qword ptr fs:[T_expr_depth]
    EPI

# a ** b — right-associative, binds tighter than unary minus on its left
Lx_pow:
    PRO
    call Lx_post
    SAVE3
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 42
    jne 9f
    PEEK r8d, 1
    cmp r8d, 42
    jne 9f
    PEEK r8d, 2
    cmp r8d, 61                     # **=
    je 9f
    add r15, 2
    call Lx_unary
    IF_SKIP 2f
    RES2B
    ARG3
    call _core_val_pow
    SAVE3
    jmp 9f
2:  CLR3
9:  LOAD3
    EPI

# postfix: [expr]  ->name  ?->name  ->name(args)
#   X22 = 1 if a ?-> raised the skip flag, X23 = this access is ?->,
#   X24..X26 = index value / property name
Lx_post:
    PRO
    call Lx_primary
    SAVE3
    mov qword ptr [rbp + X22], 0
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40                     # ( — D5: calling the value ($f(...))
    jne 10f
    ARG3
    call Lx_vcall
    SAVE3
    jmp 1b
10: cmp r8d, 91                     # [
    je 2f
    cmp r8d, 45                     # ->
    jne 11f
    PEEK r9d, 1
    cmp r9d, 62
    jne 9f
    add r15, 2
    mov qword ptr [rbp + X23], 0
    jmp 3f
11: cmp r8d, 63                     # ?->
    jne 9f
    PEEK r9d, 1
    cmp r9d, 45
    jne 9f
    PEEK r9d, 2
    cmp r9d, 62
    jne 9f
    add r15, 3
    mov qword ptr [rbp + X23], 1
    jmp 3f
2:  inc r15
    call Lx_or
    mov qword ptr [rbp + X24], rax
    mov qword ptr [rbp + X25], rdx
    mov qword ptr [rbp + X26], rcx
    mov edi, 93                     # ]
    call Lx_expect
    IF_SKIP 21f
    mov rcx, qword ptr [rbp + X24]
    mov r8, qword ptr [rbp + X25]
    mov r9, qword ptr [rbp + X26]
    ARG3
    call _core_val_index
    SAVE3
    jmp 1b
21: CLR3
    jmp 1b
3:  call Lx_ws
    call Lx_name
    test rdx, rdx
    jz 8f
    mov qword ptr [rbp + X24], rax
    mov qword ptr [rbp + X25], rdx
    cmp qword ptr [rbp + X23], 0
    je 4f
    IF_SKIP 4f
    cmp rbx, V_NULL
    jg 4f
    SKIP_ON                         # null?->… : the rest of the chain is null
    mov qword ptr [rbp + X22], 1
4:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40                     # (
    jne 5f
    ARG3
    mov rcx, qword ptr [rbp + X24]
    mov r8, qword ptr [rbp + X25]
    call Lx_mcall
    SAVE3
    jmp 1b
5:  IF_SKIP 21b
    ARG3
    mov rcx, qword ptr [rbp + X24]
    mov r8, qword ptr [rbp + X25]
    call _core_val_prop
    SAVE3
    jmp 1b
8:  ERR "syntax error, expected a property name"
9:  cmp qword ptr [rbp + X22], 0
    je 91f
    SKIP_OFF
    CLR3
91: LOAD3
    EPI

# ===========================================================================
#  Primary expressions
# ===========================================================================
Lx_primary:
    push rbp
    mov rbp, rsp
    IF_ERR Lp_null
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 36                     # $
    je Lp_var
    lea r9d, [r8 - 48]
    cmp r9d, 9
    jbe Lp_num
    cmp r8d, 46                     # .5
    jne 1f
    PEEK r9d, 1
    sub r9d, 48
    cmp r9d, 9
    jbe Lp_num
1:  cmp r8d, 39                     # '
    je Lp_sq
    cmp r8d, 34                     # "
    je Lp_dq
    cmp r8d, 91                     # [
    je Lp_arr
    cmp r8d, 40                     # (
    je Lp_paren
    cmp r8d, 43                     # ++$v
    je Lp_inc
    cmp r8d, 45                     # --$v
    je Lp_inc
    cmp r8d, 92                     # \Name
    je Lp_name
    mov edi, r8d
    call Lx_isid0
    test rax, rax
    jnz Lp_name
    ERR "syntax error, unexpected token"
Lp_null:
    NULL3
    jmp Lp_ret
Lp_var:
    call Lx_var
    jmp Lp_ret
Lp_num:
    call Lx_num
    jmp Lp_ret
Lp_sq:
    call Lx_sq
    jmp Lp_ret
Lp_dq:
    call Lx_dq
    jmp Lp_ret
Lp_arr:
    mov edi, 93
    call Lx_arrlit
    jmp Lp_ret
Lp_paren:
    inc r15
    call Lx_or
    push rax
    push rdx
    push rcx
    sub rsp, 8
    mov edi, 41
    call Lx_expect
    add rsp, 8
    pop rcx
    pop rdx
    pop rax
    jmp Lp_ret
Lp_inc:
    PEEK r9d, 1
    cmp r9d, r8d
    jne 1f
    call Lx_preinc
    jmp Lp_ret
1:  ERR "syntax error, unexpected token"
    jmp Lp_null
Lp_name:
    call Lx_namex
Lp_ret:
    pop rbp
    ret

# $var — a read, or an assignment when an assignment operator follows the
# lvalue ($var then any [expr] [] ->name).
#   X22 = lvalue start, X23 = operator, X24 = lvalue end
Lx_var:
    PRO
    mov qword ptr [rbp + X22], r15  # lvalue start ('$')
    inc r15
    call Lx_name
    test rdx, rdx
    jz Lv_syntax
    mov rbx, rax
    mov r12, rdx
    call Lx_probe
    test rax, rax
    jnz Lv_assign
    IF_SKIP Lv_null
    mov rdi, rbx
    mov rsi, r12
    call Lx_readvar
    EPI
Lv_syntax:
    ERR "syntax error, expected a variable name"
Lv_null:
    NULL3
    EPI
Lv_assign:
    mov qword ptr [rbp + X23], rax  # operator
    mov qword ptr [rbp + X24], rdx  # lvalue end
    cmp rax, 10
    jae Lv_postinc
    IF_SKIP Lv_skip
    cmp qword ptr [rbp + X23], 9
    je Lv_coal
    call Lx_tern
    SAVE3
    cmp qword ptr [rbp + X23], 1
    je Lv_store
    mov rdi, qword ptr [rbp + X22]  # compound: current value op rhs
    mov rsi, qword ptr [rbp + X24]
    call Lx_eval_span
    RES2ARG
    mov rcx, rbx
    mov r8, r12
    mov r9, r13
    cmp qword ptr [rbp + X23], 2
    jne 1f
    call _core_val_add
    jmp 7f
1:  cmp qword ptr [rbp + X23], 3
    jne 2f
    call _core_val_sub
    jmp 7f
2:  cmp qword ptr [rbp + X23], 4
    jne 3f
    call _core_val_mul
    jmp 7f
3:  cmp qword ptr [rbp + X23], 5
    jne 4f
    call _core_val_div
    jmp 7f
4:  cmp qword ptr [rbp + X23], 6
    jne 5f
    call _core_val_concat
    jmp 7f
5:  cmp qword ptr [rbp + X23], 7
    jne 6f
    call _core_val_mod
    jmp 7f
6:  call _core_val_pow
7:  SAVE3
Lv_store:
    IF_ERR Lv_null
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X24]
    mov rdx, rbx
    mov rcx, r12
    mov r8, r13
    call Lx_store_lv
    cmp rbx, V_UNDEF
    jne 8f
    jmp Lv_null
8:  LOAD3
    EPI
Lv_coal:
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X24]
    call Lx_eval_span
    cmp rax, V_NULL
    jle 1f
    SAVE3
    SKIP_ON
    call Lx_tern
    SKIP_OFF
    LOAD3
    EPI
1:  call Lx_tern
    SAVE3
    jmp Lv_store
Lv_skip:
    call Lx_tern
    jmp Lv_null
Lv_postinc:                         # $lv++ / $lv-- : store new, yield old
    IF_SKIP Lv_null
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X24]
    call Lx_eval_span
    SAVE3
    RES2ARG
    mov rcx, qword ptr [rbp + X23]
    call Lx_incdec
    IF_ERR Lv_null
    mov r8, rcx
    mov rcx, rdx
    mov rdx, rax
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X24]
    call Lx_store_lv
    LOAD3
    EPI

# (t,a,b) Lx_preinc() — at "++" or "--" followed by an lvalue: store the
# new value and yield it.   X22 = lvalue start, X23 = op, X24 = lvalue end
Lx_preinc:
    PRO
    PEEK r8d, 0
    mov qword ptr [rbp + X23], 10
    cmp r8d, 43
    je 1f
    mov qword ptr [rbp + X23], 11
1:  add r15, 2
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 36
    jne 8f
    mov qword ptr [rbp + X22], r15  # lvalue start
    inc r15
    call Lx_name
    test rdx, rdx
    jz 8f
    call Lx_probe
    test rax, rax
    jnz 8f                          # ++$v = … / ++$v++
    mov qword ptr [rbp + X24], rdx
    mov r15, rdx                    # past the lvalue chain
    IF_SKIP 9f
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X24]
    call Lx_eval_span
    RES2ARG
    mov rcx, qword ptr [rbp + X23]
    call Lx_incdec
    IF_ERR 9f
    SAVE3
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X24]
    mov rdx, rbx
    mov rcx, r12
    mov r8, r13
    call Lx_store_lv
    LOAD3
    EPI
8:  ERR "syntax error, ++/-- needs a variable"
9:  NULL3
    EPI

# (t,a,b) Lx_incdec(t,a,b, op) — the value after ++ (op 10) or -- (op 11)
#   X23 = op
Lx_incdec:
    PRO
    mov qword ptr [rbp + X23], rcx
    cmp rdi, V_NULL
    jg 2f
    cmp rcx, 10                     # null++ = 1, null-- = null
    jne 1f
    mov eax, V_INT
    mov edx, 1
    xor ecx, ecx
    EPI
1:  NULL3
    EPI
2:  cmp rdi, V_BOOL                 # bools: no effect
    jne 3f
    mov rax, rdi
    mov rcx, rdx
    mov rdx, rsi
    EPI
3:  cmp rdi, V_INT
    je 5f
    cmp rdi, V_FLOAT
    je 5f
    cmp rdi, V_STR
    jne 7f
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, rsi
    mov rsi, r13
    call _core_val_is_numeric
    test rax, rax
    jz 6f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
5:  mov ecx, V_INT
    mov r8d, 1
    xor r9d, r9d
    cmp qword ptr [rbp + X23], 10
    jne 51f
    call _core_val_add
    EPI
51: call _core_val_sub
    EPI
6:  ERR "Unsupported: string increment/decrement"
    jmp 8f
7:  ERR "Unsupported operand type for ++/--"
8:  NULL3
    EPI

# (op, lv_end) Lx_probe() — after "$name": scan an lvalue chain (skip mode)
# and an assignment operator. op: 0 none (cursor restored), 1 =, 2 +=, 3 -=,
# 4 *=, 5 /=, 6 .=, 7 %=, 8 **=, 9 ??=, 10 ++, 11 -- (operator consumed).
# With op 0, lv_end is still the end of the chain read.
Lx_probe:
    PRO
    mov rbx, r15
    mov r13, r15                    # lvalue end (until the chain is read)
    mov r12, qword ptr fs:[T_expr_skip]
    SKIP_ON
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 91                     # [
    jne 3f
    inc r15
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 93
    je 2f
    call Lx_or
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 93
    jne 8f
2:  inc r15
    jmp 1b
3:  cmp r8d, 45                     # ->name (not a method call)
    jne 4f
    PEEK r9d, 1
    cmp r9d, 62
    jne 4f
    add r15, 2
    call Lx_ws
    call Lx_name
    test rdx, rdx
    jz 8f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    je 8f
    jmp 1b
4:  mov r13, r15                    # lvalue end
    PEEK r8d, 0
    PEEK r9d, 1
    PEEK r10d, 2
    mov eax, 1                      # op
    mov ecx, 1                      # operator length
    cmp r8d, 61                     # '=' but not '==' / '=>'
    jne 41f
    cmp r9d, 61
    je 8f
    cmp r9d, 62
    je 8f
    jmp 7f
41: mov ecx, 2
    cmp r9d, 61
    jne 45f
    mov eax, 2
    cmp r8d, 43                     # +=
    je 7f
    mov eax, 3
    cmp r8d, 45                     # -=
    je 7f
    mov eax, 4
    cmp r8d, 42                     # *=
    je 7f
    mov eax, 5
    cmp r8d, 47                     # /=
    je 7f
    mov eax, 6
    cmp r8d, 46                     # .=
    je 7f
    mov eax, 7
    cmp r8d, 37                     # %=
    je 7f
    jmp 8f
45: cmp r8d, r9d                    # ++ / -- (postfix)
    jne 47f
    mov ecx, 2
    mov eax, 10
    cmp r8d, 43
    je 7f
    mov eax, 11
    cmp r8d, 45
    je 7f
47: cmp r10d, 61
    jne 8f
    mov ecx, 3
    mov eax, 8
    cmp r8d, 42                     # **=
    jne 46f
    cmp r9d, 42
    je 7f
46: mov eax, 9
    cmp r8d, 63                     # ??=
    jne 8f
    cmp r9d, 63
    je 7f
    jmp 8f
7:  add r15, rcx
    mov rdx, r13
    jmp 9f
8:  mov r15, rbx
    xor eax, eax
    mov rdx, r13
9:  mov qword ptr fs:[T_expr_skip], r12
    EPI

# (t,a,b) Lx_eval_span(start, end) — evaluate a source range (cursor kept)
Lx_eval_span:
    FULL
    mov r15, rdi
    mov r14, rsi
    call Lx_or
    cmp rax, V_UNDEF
    jne 1f
    NULL3
1:  FULLEPI

# void Lx_store_lv(start, end, t, a, b) — store through the lvalue written
# in [start, end): $v, then any [expr] [] ->name (cursor kept).
#   rbx/r12/r13 = value, X22/X23 = name or key, X24 = visible binding or key b,
#   X25 = slot being written
Lx_store_lv:
    FULL
    mov r15, rdi
    mov r14, rsi
    mov rbx, rdx
    mov r12, rcx
    mov r13, r8
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 91                     # D6: [$a, 'k' => $b] destructuring
    je Lx_list_lv
    cmp r8d, 36
    jne Ls_syntax
    inc r15
    call Lx_name
    test rdx, rdx
    jz Ls_syntax
    mov qword ptr [rbp + X22], rax
    mov qword ptr [rbp + X23], rdx
    mov rdi, rax
    mov rsi, rdx
    call _lang_var_find
    mov qword ptr [rbp + X24], rax  # visible binding (maybe a parent frame's)
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X23]
    call _lang_var_slot
    mov qword ptr [rbp + X25], rax  # binding in the current frame
    test rax, rax
    jz Ls_full
    call Lx_ws
    cmp r15, r14
    jae Ls_final
    # writing into a parent's variable: start from a copy of its value
    mov rax, qword ptr [rbp + X24]
    test rax, rax
    jz Ls_loop
    cmp rax, qword ptr [rbp + X25]
    je Ls_loop
    mov rdi, qword ptr [rbp + X25]
    mov rsi, qword ptr [rax]
    mov rdx, qword ptr [rax + 8]
    mov rcx, qword ptr [rax + 16]
    call Lx_put
Ls_loop:
    call Lx_ws
    cmp r15, r14
    jae Ls_final
    IF_ERR Ls_out
    PEEK r8d, 0
    cmp r8d, 91                     # [
    je Ls_index
    cmp r8d, 45                     # ->
    jne Ls_syntax
    PEEK r9d, 1
    cmp r9d, 62
    jne Ls_syntax
    add r15, 2
    call Lx_ws
    call Lx_name
    test rdx, rdx
    jz Ls_syntax
    mov qword ptr [rbp + X22], rax
    mov qword ptr [rbp + X23], rdx
    mov rax, qword ptr [rbp + X25]
    cmp qword ptr [rax], V_ARRAY
    jne Ls_propbad
    mov rdi, qword ptr [rax + 8]
    test qword ptr [rdi + ARR_FLAGS], 1
    jz Ls_propbad                   # objects are handles: no copy-on-write
    mov esi, V_STR
    mov rdx, qword ptr [rbp + X22]
    mov rcx, qword ptr [rbp + X23]
    call _core_arr_slot
    mov qword ptr [rbp + X25], rax
    jmp Ls_loop
Ls_index:
    inc r15
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 93
    jne 2f
    inc r15                         # []
    mov rdi, qword ptr [rbp + X25]
    call Lx_vivify
    test rax, rax
    jz Ls_out
    mov rdi, rax
    call _core_arr_push
    mov qword ptr [rbp + X25], rax
    jmp Ls_loop
2:  call Lx_or
    mov qword ptr [rbp + X22], rax
    mov qword ptr [rbp + X23], rdx
    mov qword ptr [rbp + X24], rcx
    cmp rax, V_NULL
    jge 3f
    mov qword ptr [rbp + X22], V_NULL
3:  mov edi, 93
    call Lx_expect
    test rax, rax
    jz Ls_out
    mov rdi, qword ptr [rbp + X25]
    call Lx_vivify
    test rax, rax
    jz Ls_out
    mov rdi, rax
    mov rsi, qword ptr [rbp + X22]
    mov rdx, qword ptr [rbp + X23]
    mov rcx, qword ptr [rbp + X24]
    call _core_arr_slot
    mov qword ptr [rbp + X25], rax
    jmp Ls_loop
Ls_final:
    IF_ERR Ls_out
    mov rdi, qword ptr [rbp + X25]
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r13
    call Lx_put
Ls_out:
    FULLEPI
Ls_syntax:
    ERR "syntax error in assignment target"
    jmp Ls_out

# (in Lx_store_lv's frame) [lvalue, key => lvalue, , ...]: each element
# stores the value's entry at its key (positions count from 0; missing:
# null, as PHP after its warning)
#   X22 position  X23 element start  X24 element end  X25/X26 the lvalue
#   [rsp] the key  [rsp+24] the saved end of input
Lx_list_lv:
    sub rsp, 32
    inc r15
    mov qword ptr [rbp + X22], 0
1:  call Lx_ws
    cmp r15, r14
    jae 9f
    PEEK r8d, 0
    cmp r8d, 93                     # ]
    je 9f
    cmp r8d, 44                     # , (a skipped position)
    jne 2f
    inc qword ptr [rbp + X22]
    inc r15
    jmp 1b
2:  mov qword ptr [rbp + X23], r15
    mov edi, 44
    call Ls_scan_to
    mov qword ptr [rbp + X24], r15
    mov rax, qword ptr [rbp + X23]  # keyed?
    mov qword ptr [rbp + X25], rax
    mov qword ptr [rbp + X26], r15
    mov qword ptr [rsp + 24], r14
    mov r14, r15
    mov r15, rax
    mov edi, 61
    call Ls_scan_to
    cmp r15, qword ptr [rbp + X24]
    jae 3f
    PEEK r8d, 1
    cmp r8d, 62
    jne 3f
    lea rax, [r15 + 2]
    mov qword ptr [rbp + X25], rax
    mov r14, r15
    mov r15, qword ptr [rbp + X23]
    call Lx_or
    mov qword ptr [rsp], rax
    mov qword ptr [rsp + 8], rdx
    mov qword ptr [rsp + 16], rcx
    jmp 4f
3:  mov qword ptr [rsp], V_INT
    mov rax, qword ptr [rbp + X22]
    mov qword ptr [rsp + 8], rax
    mov qword ptr [rsp + 16], 0
    inc qword ptr [rbp + X22]
4:  mov r14, qword ptr [rsp + 24]
    IF_ERR 9f
    mov edx, V_NULL                 # the value's entry
    xor ecx, ecx
    xor r8d, r8d
    cmp rbx, V_ARRAY
    jne 5f
    mov rdi, r12
    mov rsi, qword ptr [rsp]
    mov rdx, qword ptr [rsp + 8]
    mov rcx, qword ptr [rsp + 16]
    call _core_arr_find
    mov edx, V_NULL
    xor ecx, ecx
    xor r8d, r8d
    test rax, rax
    jz 5f
    mov rdx, qword ptr [rax]
    mov rcx, qword ptr [rax + 8]
    mov r8, qword ptr [rax + 16]
5:  mov rdi, qword ptr [rbp + X25]
    mov rsi, qword ptr [rbp + X26]
    call Lx_store_lv
    IF_ERR 9f
    mov r15, qword ptr [rbp + X24]
    PEEK r8d, 0
    cmp r8d, 44
    jne 9f
    inc r15
    jmp 1b
9:  add rsp, 32
    jmp Ls_out
Ls_full:
    ERR "too many view variables"
    jmp Ls_out
Ls_propbad:
    ERR "Attempt to assign property on non-object"
    jmp Ls_out

# ARR* Lx_vivify(slot) — the array in a slot, ready to be written: cloned
# if shared (copy-on-write), created if the slot is null/false. 0 = error.
Lx_vivify:
    push rbx
    mov rbx, rdi
    mov r8, qword ptr [rbx]
    cmp r8, V_ARRAY
    jne 2f
    mov r9, qword ptr [rbx + 8]
    test qword ptr [r9 + ARR_FLAGS], 1
    jnz 6f
    mov rdi, rbx
    call _core_arr_cow
    jmp 9f
2:  cmp r8, V_NULL
    jle 3f
    cmp r8, V_BOOL
    jne 7f
    cmp qword ptr [rbx + 8], 0
    jne 7f
3:  mov edi, 4
    call _core_arr_new
    test rax, rax
    jz 9f
    mov qword ptr [rbx], V_ARRAY
    mov qword ptr [rbx + 8], rax
    mov qword ptr [rbx + 16], 0
    mov qword ptr [rax + ARR_OWNER], rbx
    jmp 9f
6:  ERR "Cannot use object of type stdClass as array"
    xor eax, eax
    jmp 9f
7:  ERR "Cannot use a scalar value as an array"
    xor eax, eax
9:  pop rbx
    ret

# number literal: decimal, 0x hex, 0b binary, 0o / leading-0 octal, '_'
# separators; floats 1.5 .5 1. 1e3 1_000.5 1E-3; an integer literal past
# int64 is a float (decimal: strtod; others: accumulated as a double)
#   rbx value, r12 base, r13 start; X22 int64 overflow, X23 the value as a
#   double (bits), X24 leading-0 octal (may still be a float), X25 ... with
#   an 8 or 9 in it
Lx_num:
    PRO
    mov r13, r15
    xor ebx, ebx
    mov r12d, 10
    mov qword ptr [rbp + X22], 0
    mov qword ptr [rbp + X23], 0
    mov qword ptr [rbp + X24], 0
    mov qword ptr [rbp + X25], 0
    PEEK r8d, 0
    cmp r8d, 48
    jne 2f
    PEEK r9d, 1
    mov r10d, r9d
    or r10d, 0x20
    cmp r10d, 120                   # x
    jne 11f
    mov r12d, 16
    add r15, 2
    jmp 2f
11: cmp r10d, 98                    # b
    jne 12f
    mov r12d, 2
    add r15, 2
    jmp 2f
12: cmp r10d, 111                   # o
    jne 13f
    mov r12d, 8
    add r15, 2
    jmp 2f
13: lea r10d, [r9 - 48]
    cmp r10d, 9
    ja 2f
    mov r12d, 8
    mov qword ptr [rbp + X24], 1
2:  PEEK r8d, 0
    cmp r8d, 95                     # _
    jne 3f
    inc r15
    jmp 2b
3:  lea r9d, [r8 - 48]
    cmp r9d, 9
    jbe 4f
    mov r9d, r8d
    or r9d, 0x20
    sub r9d, 87                     # a → 10
    cmp r9d, 10
    jb 5f
    cmp r9d, 35
    ja 5f
4:  cmp r9, r12
    jb 41f
    cmp qword ptr [rbp + X24], 0    # 08 / 09: only valid before . or e
    je 5f
    cmp r9d, 10
    jae 5f
    mov qword ptr [rbp + X25], 1
    inc r15
    jmp 2b
41: mov rax, rbx                    # value * base + digit, unsigned
    mul r12
    add rax, r9
    adc rdx, 0
    test rdx, rdx
    jnz 43f
    test rax, rax
    jns 42f                         # still below 2^63
43: mov qword ptr [rbp + X22], 1
42: mov rbx, rax
    cvtsi2sd xmm1, r12              # double = double * base + digit
    movq xmm0, qword ptr [rbp + X23]
    mulsd xmm0, xmm1
    cvtsi2sd xmm1, r9
    addsd xmm0, xmm1
    movq qword ptr [rbp + X23], xmm0
    inc r15
    jmp 2b
5:  cmp r12, 10                     # . or e: a float (decimal / leading 0)
    je 51f
    cmp qword ptr [rbp + X24], 0
    je 7f
51: PEEK r8d, 0
    cmp r8d, 46                     # .
    jne 54f
    PEEK r9d, 1
    lea r10d, [r9 - 48]
    cmp r10d, 9
    jbe 52f
    cmp r9d, 46                     # "1." — unless a name, string or
    je 7f                           # variable follows (concatenation)
    cmp r9d, 36
    je 7f
    cmp r9d, 39
    je 7f
    cmp r9d, 34
    je 7f
    cmp r9d, 95
    je 7f
    mov r10d, r9d
    or r10d, 0x20
    cmp r10d, 101                   # "1.e3" is a float
    jne 521f
    PEEK eax, 2
    cmp eax, 43
    je 522f
    cmp eax, 45
    jne 523f
522: PEEK eax, 3
523: sub eax, 48
    cmp eax, 9
    jbe 52f
521: sub r10d, 97
    cmp r10d, 25
    jbe 7f
    cmp r9d, 127
    ja 7f
52: inc r15
53: PEEK r8d, 0                     # fraction digits
    cmp r8d, 95
    je 531f
    lea r9d, [r8 - 48]
    cmp r9d, 9
    ja 54f
531: inc r15
    jmp 53b
54: or r8d, 0x20                    # exponent
    cmp r8d, 101
    jne 56f
    PEEK r9d, 1
    mov ecx, 1
    cmp r9d, 43
    je 541f
    cmp r9d, 45
    jne 542f
541: PEEK r9d, 2
    mov ecx, 2
542: sub r9d, 48
    cmp r9d, 9
    ja 56f
    add r15, rcx
55: PEEK r8d, 0
    cmp r8d, 95
    je 551f
    lea r9d, [r8 - 48]
    cmp r9d, 9
    ja 56f
551: inc r15
    jmp 55b
56: mov r10, r13                    # a '.' or 'e' in the token: a float
57: cmp r10, r15
    jae 7f
    movzx eax, byte ptr [r10]
    inc r10
    cmp eax, 46
    je 60f
    or eax, 0x20
    cmp eax, 101
    je 60f
    jmp 57b
60: mov rdi, r15                    # strtod on the digits without '_'
    sub rdi, r13
    inc rdi
    call _core_arena_alloc
    test rax, rax
    jz 8f
    mov r9, rax
    mov r10, r13
61: cmp r10, r15
    jae 62f
    movzx ecx, byte ptr [r10]
    inc r10
    cmp ecx, 95
    je 61b
    mov byte ptr [r9], cl
    inc r9
    jmp 61b
62: mov rdi, rax
    mov rsi, r9
    sub rsi, rax
    call _math_flt_strtod
    mov rdx, rax
    mov eax, V_FLOAT
    xor ecx, ecx
    EPI
7:  cmp qword ptr [rbp + X25], 0    # octal with a stray 8 / 9
    je 71f
    ERR "Invalid numeric literal"
    jmp 8f
71: cmp qword ptr [rbp + X22], 0
    je 8f
    cmp r12, 10
    je 60b
    mov eax, V_FLOAT                # past int64 in hex / octal / binary
    mov rdx, qword ptr [rbp + X23]
    xor ecx, ecx
    EPI
8:  mov eax, V_INT
    mov rdx, rbx
    xor ecx, ecx
    EPI

# '…' — escapes \' and \\ only
#   rbx = start, r12 = length, r13 = saw an escape
Lx_sq:
    PRO
    inc r15
    mov rbx, r15
    xor r13d, r13d
1:  cmp r15, r14
    jae 8f
    movzx r8d, byte ptr [r15]
    cmp r8d, 39
    je 3f
    cmp r8d, 92
    jne 2f
    PEEK r9d, 1
    cmp r9d, 39
    je 15f
    cmp r9d, 92
    jne 2f
15: mov r13d, 1
    add r15, 2
    jmp 1b
2:  inc r15
    jmp 1b
3:  mov r12, r15
    sub r12, rbx
    inc r15
    IF_SKIP 9f
    test r13, r13
    jnz 4f
    mov eax, V_STR
    mov rdx, rbx
    mov rcx, r12
    EPI
4:  mov rdi, r12
    call _core_arena_alloc
    test rax, rax
    jz 7f
    mov r8, rax                     # base
    mov r9, rax                     # write
    mov r10, rbx                    # read
    lea r11, [rbx + r12]            # end
5:  cmp r10, r11
    jae 6f
    movzx edx, byte ptr [r10]
    inc r10
    cmp edx, 92
    jne 55f
    cmp r10, r11
    jae 55f
    movzx ecx, byte ptr [r10]
    cmp ecx, 39
    je 54f
    cmp ecx, 92
    jne 55f
54: mov edx, ecx
    inc r10
55: mov byte ptr [r9], dl
    inc r9
    jmp 5b
6:  mov eax, V_STR
    mov rdx, r8
    mov rcx, r9
    sub rcx, r8
    EPI
7:  ERR "out of memory"
    jmp 9f
8:  ERR "syntax error, unterminated string"
9:  NULL3
    EPI

# "…" — escapes and interpolation. While building, the cursor walks the
# string contents (r14 = closing quote) so {$expr} can use the parser.
#   rbx segment start, r12 write ptr, r13/[X22] result so far,
#   X23 resume, X24 end, X25/X26 temporaries
.macro DQ_APPEND                    # append (rax ptr, rdx len) to r13/[X22]
    test rdx, rdx
    jz Lda1_\@
    cmp qword ptr [rbp + X22], 0
    jne Lda0_\@
    mov r13, rax
    mov qword ptr [rbp + X22], rdx
    jmp Lda1_\@
Lda0_\@:
    mov r8, rax
    mov r9, rdx
    mov ecx, V_STR
    mov edi, V_STR
    mov rsi, r13
    mov rdx, qword ptr [rbp + X22]
    call _core_val_concat
    mov r13, rdx
    mov qword ptr [rbp + X22], rcx
Lda1_\@:
.endm

.macro DQ_FLUSH
    mov rax, rbx
    mov rdx, r12
    sub rdx, rbx
    mov rbx, r12
    DQ_APPEND
.endm

Lx_dq:
    PRO
    inc r15
    mov rbx, r15
    xor r13d, r13d                  # saw \ or $ ?
1:  cmp r15, r14
    jae Ldq_unterm
    movzx r8d, byte ptr [r15]
    cmp r8d, 34
    je 3f
    cmp r8d, 92
    jne 2f
    mov r13d, 1
    add r15, 2
    jmp 1b
2:  cmp r8d, 36
    jne 21f
    mov r13d, 1
21: inc r15
    jmp 1b
3:  mov r12, r15                    # closing quote
    inc r15
    IF_SKIP Ldq_null
    test r13, r13
    jnz 4f
    mov eax, V_STR
    mov rdx, rbx
    mov rcx, r12
    sub rcx, rbx
    EPI
4:  mov qword ptr [rbp + X23], r15
    mov qword ptr [rbp + X24], r14
    mov r15, rbx
    mov r14, r12
    mov rdi, r12
    sub rdi, rbx
    inc rdi
    call _core_arena_alloc
    test rax, rax
    jz Ldq_oom
    mov rbx, rax
    mov r12, rax
    mov r13, rax
    mov qword ptr [rbp + X22], 0
Ldq_loop:
    cmp r15, r14
    jae Ldq_done
    movzx r8d, byte ptr [r15]
    cmp r8d, 92
    je Ldq_esc
    cmp r8d, 36
    je Ldq_dollar
    cmp r8d, 123                    # {$
    je Ldq_brace
Ldq_lit:
    mov byte ptr [r12], r8b
    inc r12
    inc r15
    jmp Ldq_loop
Ldq_brace:
    PEEK r9d, 1
    cmp r9d, 36
    jne Ldq_lit
    DQ_FLUSH
    inc r15
    call Lx_or
    RES2ARG
    call _core_val_to_str
    mov qword ptr [rbp + X25], rax
    mov qword ptr [rbp + X26], rdx
    mov edi, 125                    # }
    call Lx_expect
    mov rax, qword ptr [rbp + X25]
    mov rdx, qword ptr [rbp + X26]
    DQ_APPEND
    jmp Ldq_loop
Ldq_dollar:
    PEEK edi, 1
    call Lx_isid0
    mov r8d, 36
    test rax, rax
    jz Ldq_lit
    DQ_FLUSH
    call Lx_dq_var
    RES2ARG
    call _core_val_to_str
    DQ_APPEND
    jmp Ldq_loop
# escapes: r9d = char after '\', r10d = byte/codepoint being built,
# edx = digit value, rcx = digit count, rsi = rewind point
Ldq_esc:
    PEEK r9d, 1
    mov r10d, 10
    cmp r9d, 110                    # n
    je 2f
    mov r10d, 9
    cmp r9d, 116                    # t
    je 2f
    mov r10d, 13
    cmp r9d, 114                    # r
    je 2f
    mov r10d, 11
    cmp r9d, 118                    # v
    je 2f
    mov r10d, 27
    cmp r9d, 101                    # e
    je 2f
    mov r10d, 12
    cmp r9d, 102                    # f
    je 2f
    mov r10d, 92
    cmp r9d, 92
    je 2f
    mov r10d, 36
    cmp r9d, 36
    je 2f
    mov r10d, 34
    cmp r9d, 34
    je 2f
    cmp r9d, 120                    # \xHH
    je 4f
    cmp r9d, 117                    # \u{hex}
    je 5f
    lea edx, [r9 - 48]              # \ooo
    cmp edx, 7
    jbe 3f
1:  mov r8d, 92                     # unknown: keep the backslash
    jmp Ldq_lit
2:  mov byte ptr [r12], r10b
    inc r12
    add r15, 2
    jmp Ldq_loop
3:  inc r15
    xor r10d, r10d
    xor ecx, ecx
31: cmp rcx, 3
    jae 32f
    PEEK r9d, 0
    lea edx, [r9 - 48]
    cmp edx, 7
    ja 32f
    shl r10d, 3
    add r10d, edx
    inc r15
    inc rcx
    jmp 31b
32: mov byte ptr [r12], r10b
    inc r12
    jmp Ldq_loop
4:  PEEK r9d, 2
    call Ldq_hexval
    cmp edx, 15
    ja 1b
    add r15, 2
    xor r10d, r10d
    xor ecx, ecx
41: cmp rcx, 2
    jae 42f
    PEEK r9d, 0
    call Ldq_hexval
    cmp edx, 15
    ja 42f
    shl r10d, 4
    add r10d, edx
    inc r15
    inc rcx
    jmp 41b
42: mov byte ptr [r12], r10b
    inc r12
    jmp Ldq_loop
5:  PEEK r9d, 2
    cmp r9d, 123
    jne 1b
    mov rsi, r15                    # to rewind on a malformed escape
    add r15, 3
    xor r10d, r10d
    xor ecx, ecx
51: PEEK r9d, 0
    cmp r9d, 125
    je 52f
    call Ldq_hexval
    cmp edx, 15
    ja 59f
    shl r10d, 4
    add r10d, edx
    inc r15
    inc rcx
    cmp rcx, 6
    ja 59f
    jmp 51b
52: test rcx, rcx
    jz 59f
    inc r15                         # }
    cmp r10d, 0x110000
    jae 59f
    cmp r10d, 0x80                  # UTF-8 encode
    jae 53f
    mov byte ptr [r12], r10b
    inc r12
    jmp Ldq_loop
53: cmp r10d, 0x800
    jae 54f
    mov edx, r10d
    shr edx, 6
    or edx, 0xc0
    mov byte ptr [r12], dl
    inc r12
    jmp 57f
54: cmp r10d, 0x10000
    jae 55f
    mov edx, r10d
    shr edx, 12
    or edx, 0xe0
    mov byte ptr [r12], dl
    inc r12
    jmp 56f
55: mov edx, r10d
    shr edx, 18
    or edx, 0xf0
    mov byte ptr [r12], dl
    inc r12
    mov edx, r10d
    shr edx, 12
    and edx, 0x3f
    or edx, 0x80
    mov byte ptr [r12], dl
    inc r12
56: mov edx, r10d
    shr edx, 6
    and edx, 0x3f
    or edx, 0x80
    mov byte ptr [r12], dl
    inc r12
57: mov edx, r10d
    and edx, 0x3f
    or edx, 0x80
    mov byte ptr [r12], dl
    inc r12
    jmp Ldq_loop
59: mov r15, rsi
    ERR "Invalid UTF-8 codepoint escape sequence"
    jmp Ldq_done
Ldq_done:
    DQ_FLUSH
    mov r15, qword ptr [rbp + X23]
    mov r14, qword ptr [rbp + X24]
    mov eax, V_STR
    mov rdx, r13
    mov rcx, qword ptr [rbp + X22]
    EPI
Ldq_oom:
    mov r15, qword ptr [rbp + X23]
    mov r14, qword ptr [rbp + X24]
    ERR "out of memory"
    jmp Ldq_null
Ldq_unterm:
    ERR "syntax error, unterminated string"
Ldq_null:
    NULL3
    EPI

# edx = hex value of r9d, or > 15 (leaf, clobbers edx only)
Ldq_hexval:
    lea edx, [r9 - 48]
    cmp edx, 9
    jbe 1f
    mov edx, r9d
    or edx, 0x20
    sub edx, 87
    cmp edx, 10
    jae 1f
    mov edx, 99
1:  ret

# (t,a,b) Lx_dq_var() — simple interpolation at '$': $name, $name[key],
# $name->prop. key: digits, -digits, bare word, or $var.
#   X22 = negative flag, then X22..X24 = key value
Lx_dq_var:
    PRO
    inc r15
    call Lx_name
    mov rdi, rax
    mov rsi, rdx
    call Lx_readvar
    SAVE3
    PEEK r8d, 0
    cmp r8d, 91
    je 2f
    cmp r8d, 45
    jne 9f
    PEEK r8d, 1
    cmp r8d, 62
    jne 9f
    PEEK edi, 2
    call Lx_isid0
    test rax, rax
    jz 9f
    add r15, 2
    call Lx_name
    mov rcx, rax
    mov r8, rdx
    ARG3
    call _core_val_prop
    SAVE3
    jmp 9f
2:  inc r15
    PEEK r8d, 0
    cmp r8d, 36
    jne 3f
    inc r15
    call Lx_name
    mov rdi, rax
    mov rsi, rdx
    call Lx_readvar
    jmp 6f
3:  mov qword ptr [rbp + X22], 0    # negative?
    cmp r8d, 45
    jne 31f
    mov qword ptr [rbp + X22], 1
    inc r15
    PEEK r8d, 0
31: lea r9d, [r8 - 48]
    cmp r9d, 9
    ja 5f
    xor eax, eax
4:  PEEK r8d, 0
    lea r9d, [r8 - 48]
    cmp r9d, 9
    ja 41f
    imul rax, rax, 10
    add rax, r9
    inc r15
    jmp 4b
41: cmp qword ptr [rbp + X22], 0
    je 42f
    neg rax
42: mov rdx, rax
    mov eax, V_INT
    xor ecx, ecx
    jmp 6f
5:  call Lx_name
    test rdx, rdx
    jz 8f
    mov rcx, rdx
    mov rdx, rax
    mov eax, V_STR
6:  mov qword ptr [rbp + X22], rax
    mov qword ptr [rbp + X23], rdx
    mov qword ptr [rbp + X24], rcx
    PEEK r8d, 0
    cmp r8d, 93
    jne 8f
    inc r15
    mov rcx, qword ptr [rbp + X22]
    mov r8, qword ptr [rbp + X23]
    mov r9, qword ptr [rbp + X24]
    ARG3
    call _core_val_index
    SAVE3
    jmp 9f
8:  ERR "syntax error in string interpolation"
9:  LOAD3
    EPI

# [ … ] or array( … ): cursor at the opening bracket; edi = closing char
#   rbx = closing char, r12 = ARR* (0 while skipping),
#   r13/X22/X23 = key or value, X24..X26 = value after =>
Lx_arrlit:
    PRO
    mov ebx, edi
    inc r15
    xor r12d, r12d
    IF_SKIP 1f
    mov edi, 4
    call _core_arr_new
    mov r12, rax
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, ebx
    je 8f
    call Lx_or
    mov r13, rax
    mov qword ptr [rbp + X22], rdx
    mov qword ptr [rbp + X23], rcx
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 61                     # =>
    jne 4f
    PEEK r8d, 1
    cmp r8d, 62
    jne 4f
    add r15, 2
    call Lx_or
    mov qword ptr [rbp + X24], rax
    mov qword ptr [rbp + X25], rdx
    mov qword ptr [rbp + X26], rcx
    test r12, r12
    jz 5f
    cmp r13, V_NULL
    jge 3f
    mov r13d, V_NULL
3:  mov rdi, r12
    mov rsi, r13
    mov rdx, qword ptr [rbp + X22]
    mov rcx, qword ptr [rbp + X23]
    call _core_arr_slot
    mov rdi, rax
    mov rsi, qword ptr [rbp + X24]
    mov rdx, qword ptr [rbp + X25]
    mov rcx, qword ptr [rbp + X26]
    call Lx_put
    jmp 5f
4:  test r12, r12
    jz 5f
    mov rdi, r12
    call _core_arr_push
    mov rdi, rax
    mov rsi, r13
    mov rdx, qword ptr [rbp + X22]
    mov rcx, qword ptr [rbp + X23]
    call Lx_put
5:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 44                     # ,
    jne 6f
    inc r15
    jmp 1b
6:  cmp r8d, ebx
    je 8f
    ERR "syntax error in array literal"
    jmp 9f
8:  inc r15
9:  test r12, r12
    jz 91f
    mov eax, V_ARRAY
    mov rdx, r12
    xor ecx, ecx
    EPI
91: NULL3
    EPI

# names: true/false/null, constants, isset/empty/array(…), function calls,
# Class::method(…) (namespace prefixes are dropped: \Illuminate\Support\Str → Str)
#   rbx/r12 = name (ptr, len)
Lx_namex:
    PRO
    call Lx_qname
    lea r8, [rax + rdx]
    mov rbx, rax
1:  cmp rax, r8                     # strip up to the last '\'
    jae 2f
    movzx r9d, byte ptr [rax]
    inc rax
    cmp r9d, 92
    jne 1b
    mov rbx, rax
    jmp 1b
2:  mov r12, r8
    sub r12, rbx
    test r12, r12
    jz Ln_syntax
    PEEK r8d, 0
    cmp r8d, 58                     # Class::method
    jne 3f
    PEEK r8d, 1
    cmp r8d, 58
    jne 3f
    add r15, 2
    call Lx_name
    test rdx, rdx
    jz Ln_syntax
    lea r12, [rax + rdx]
    sub r12, rbx
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    je Ln_call
    ERR "class constants are not supported"
    jmp Ln_null
3:  IEQ_RBX "new"                   # D6: new, throw, static
    test rax, rax
    jz 31f
    call Lx_new
    EPI
31: IEQ_RBX "throw"
    test rax, rax
    jz 32f
    call Lx_throw
    EPI
32: IEQ_RBX "static"
    test rax, rax
    jz 33f
    call Lx_static
    EPI
33: call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    je Ln_callish
    IEQ_RBX "true"
    test rax, rax
    jz 4f
    mov edx, 1
    jmp Ln_bool
4:  IEQ_RBX "false"
    test rax, rax
    jz 5f
    xor edx, edx
    jmp Ln_bool
5:  IEQ_RBX "null"
    test rax, rax
    jnz Ln_null
    IEQ_RBX "php_eol"
    test rax, rax
    jz 6f
    mov eax, V_STR
    lea rdx, [rip + l_x_eol]
    mov ecx, 1
    EPI
6:  IEQ_RBX "php_int_max"
    test rax, rax
    jz 7f
    mov rdx, 0x7fffffffffffffff
    jmp Ln_int
7:  xor r13d, r13d
    IEQ_RBX "str_pad_left"
    test rax, rax
    jnz 71f
    mov r13d, 1
    IEQ_RBX "str_pad_right"
    test rax, rax
    jnz 71f
    mov r13d, 2
    IEQ_RBX "str_pad_both"
    test rax, rax
    jnz 71f
    LA r13, l_x_consts
72: mov rdx, qword ptr [r13]
    test rdx, rdx
    jz 73f
    mov rdi, rbx
    mov rsi, r12
    call Lx_ieq
    test rax, rax
    jnz 74f
    add r13, 24
    jmp 72b
74: mov rax, qword ptr [r13 + 8]
    mov rdx, qword ptr [r13 + 16]
    xor ecx, ecx
    EPI
73: ERR "Undefined constant"
    jmp Ln_null
71: mov rdx, r13
Ln_int:
    mov eax, V_INT
    xor ecx, ecx
    EPI
Ln_bool:
    mov eax, V_BOOL
    xor ecx, ecx
    EPI
Ln_callish:
    IEQ_RBX "fn"
    test rax, rax
    jz 0f
    call Lx_arrow
    EPI
0:  IEQ_RBX "function"
    test rax, rax
    jz 0f
    call Lx_closure
    EPI
0:  IEQ_RBX "isset"
    test rax, rax
    jz 1f
    call Lx_isset
    EPI
1:  IEQ_RBX "empty"
    test rax, rax
    jz 2f
    call Lx_empty
    EPI
2:  IEQ_RBX "array"
    test rax, rax
    jz Ln_call
    mov edi, 41
    call Lx_arrlit
    EPI
Ln_call:
    mov rdi, rbx
    mov rsi, r12
    call Lx_fcall
    EPI
Ln_syntax:
    ERR "syntax error, unexpected token"
Ln_null:
    NULL3
    EPI

# isset(a, b, …) — true when every argument is set and not null
Lx_isset:
    PRO
    inc r15
    mov ebx, 1
1:  call Lx_or
    cmp rax, V_NULL
    jg 2f
    xor ebx, ebx
2:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 44
    jne 3f
    inc r15
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 41
    je 8f
    jmp 1b
3:  cmp r8d, 41
    je 8f
    ERR "syntax error in isset()"
    jmp 9f
8:  inc r15
9:  IF_SKIP 91f
    mov eax, V_BOOL
    mov rdx, rbx
    xor ecx, ecx
    EPI
91: NULL3
    EPI

# empty(x)
Lx_empty:
    PRO
    inc r15
    call Lx_or
    SAVE3
    mov edi, 41
    call Lx_expect
    IF_SKIP 9f
    ARG3
    call _core_val_truthy
    BOOLZ dl, edx
    mov eax, V_BOOL
    xor ecx, ecx
    EPI
9:  NULL3
    EPI

# argc Lx_args(argv) — parse "( a, b, … )" into consecutive slots
Lx_args:
    PRO
    mov rbx, rdi
    xor r12d, r12d
    inc r15
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 41
    je 8f
1:  call Lx_or
    IF_SKIP 2f
    cmp r12, MAX_ARGS
    jae 15f
    imul rdi, r12, SLOT_SIZE
    add rdi, rbx
    mov rsi, rax
    call Lx_put
    jmp 2f
15: ERR "too many arguments"
2:  inc r12
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 44
    jne 3f
    inc r15
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 41
    je 8f
    jmp 1b
3:  cmp r8d, 41
    je 8f
    ERR "syntax error in argument list"
    jmp 9f
8:  inc r15
9:  mov rax, r12
    cmp rax, MAX_ARGS
    jbe 91f
    mov eax, MAX_ARGS
91: EPI

# (t,a,b) Lx_fcall(name_ptr, name_len) — cursor at '('
Lx_fcall:
    PRO
    mov rbx, rdi
    mov r12, rsi
    mov r13, r15                    # D6: name(...) — a first-class callable
    inc r15
    call Lx_ws
    LSTR rdi, "..."
    call Lx_at
    test rax, rax
    jz 1f
    add r15, 3
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 41
    jne 1f
    inc r15
    IF_SKIP 2f
    mov rdi, rbx
    mov rsi, r12
    call Lx_named_closure
    EPI
2:  NULL3
    EPI
1:  mov r15, r13
    sub rsp, MAX_ARGS * SLOT_SIZE
    mov rdi, rsp
    call Lx_args
    mov r13, rax
    IF_SKIP 9f
    IF_ERR 9f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, rsp
    mov rcx, r13
    call _core_call_function
    jmp 10f
9:  NULL3
10: EPI

# (t,a,b) Lx_mcall(t,a,b receiver, name_ptr, name_len) — cursor at '('
Lx_mcall:
    PRO
    sub rsp, MAX_ARGS * SLOT_SIZE + 32
    mov rbx, rcx
    mov r12, r8
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, rsp
    call Lx_put                     # receiver slot at [rsp]
    lea rdi, [rsp + 32]
    call Lx_args
    mov r13, rax
    IF_SKIP 9f
    IF_ERR 9f
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r12
    lea rcx, [rsp + 32]
    mov r8, r13
    call _core_call_method
    jmp 10f
9:  NULL3
10: EPI

# (t,a,b) Lx_vcall(t,a,b callee) — cursor at '(': $f(...), (fn ...)(...)
Lx_vcall:
    PRO
    sub rsp, MAX_ARGS * SLOT_SIZE + 32
    mov rcx, rdx
    mov rdx, rsi
    mov rsi, rdi
    mov rdi, rsp
    call Lx_put                     # the callee at [rsp]
    lea rdi, [rsp + 32]
    call Lx_args
    mov r13, rax
    IF_SKIP 9f
    IF_ERR 9f
    mov rdi, qword ptr [rsp]
    mov rsi, qword ptr [rsp + 8]
    mov rdx, qword ptr [rsp + 16]
    lea rcx, [rsp + 32]
    mov r8, r13
    call _core_val_call
    jmp 10f
9:  NULL3
10: EPI

# cstr _lang_exc_class_name(EXC*) — leaf: an exception's class (get_class(),
# the OBJ_EXCEPTION class record's CLS_NAMEOF; Lang/registry.s)
FN _lang_exc_class_name
    mov rax, qword ptr [rdi + EX_CLASS]
    ret

# n Lx_params(buf) — D6 (from Lx_arrow): cursor at '(': the parameter list
# into CLP_SIZE records at buf. Type hints, ?, |, & are skipped; defaults
# are parsed with the skip flag up and kept as source. Cursor after ')'.
# n = -1 on a syntax error (the caller reports it) or too many parameters.
#   rbx count  r12 default start  r13 buf  X22 `...` read  X26 caller's skip flag
Lx_params:
    PRO
    mov r13, rdi
    mov rax, qword ptr fs:[T_expr_skip]
    mov qword ptr [rbp + X26], rax
    inc r15                         # (
    xor ebx, ebx
    mov qword ptr [rbp + X22], 0    # D6: `...` read (variadic)
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 41                     # )
    je 5f
2:  call Lx_ws                      # type hints, ?, |, &
    PEEK r8d, 0
    cmp r8d, 36                     # $
    je 3f
    cmp r8d, 63                     # ?
    je 21f
    cmp r8d, 124                    # |
    je 21f
    cmp r8d, 38                     # &
    je 21f
    cmp r8d, 46                     # ... (D6: variadic: CLP_DEF = -1)
    je 22f
    mov edi, r8d
    call Lx_isid0
    test rax, rax
    jz 80f
    call Lx_qname
    jmp 2b
21: inc r15
    jmp 2b
22: PEEK r8d, 1
    cmp r8d, 46
    jne 80f
    PEEK r8d, 2
    cmp r8d, 46
    jne 80f
    add r15, 3
    mov qword ptr [rbp + X22], 1
    jmp 2b
3:  inc r15
    call Lx_name
    test rdx, rdx
    jz 80f
    cmp rbx, CL_MAXP
    jae 81f
    imul r9, rbx, CLP_SIZE
    add r9, r13
    mov qword ptr [r9 + CLP_NAME], rax
    mov qword ptr [r9 + CLP_NLEN], rdx
    mov qword ptr [r9 + CLP_DEF], 0
    mov qword ptr [r9 + CLP_DLEN], 0
    cmp qword ptr [rbp + X22], 0
    je 31f
    mov qword ptr [r9 + CLP_DEF], -1
    mov qword ptr [rbp + X22], 0
31: inc rbx
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 61                     # = (a default)
    jne 4f
    PEEK r9d, 1
    cmp r9d, 62
    je 4f
    inc r15
    call Lx_ws
    mov r12, r15
    SKIP_ON
    call Lx_or
    mov rax, qword ptr [rbp + X26]
    mov qword ptr fs:[T_expr_skip], rax
    lea r9, [rbx - 1]
    imul r9, r9, CLP_SIZE
    add r9, r13
    mov qword ptr [r9 + CLP_DEF], r12
    mov rax, r15
    sub rax, r12
    mov qword ptr [r9 + CLP_DLEN], rax
    call Lx_ws
4:  PEEK r8d, 0
    cmp r8d, 44                     # ,
    jne 41f
    inc r15
    jmp 1b
41: cmp r8d, 41
    jne 80f
5:  inc r15                         # )
    mov rax, rbx
    EPI
81: ERR "too many parameters"
80: mov rax, -1
    EPI

# (t,a,b) Lx_arrow() — `fn` was read, cursor at '(': an arrow function.
# Parameters (Lx_params), then `=>` and the body, parsed with the skip flag
# up and kept as source. The variables the body mentions ($name, also inside
# strings) are captured by value now, as PHP does.
#   rbx parameters, r12 body (later: a captured name),
#   r13 body length (later: the name's length); X26 the caller's skip flag,
#   X23 the closure, X24 scan cursor, X25 end, X22 scratch; params at [rsp]
Lx_arrow:
    PRO
    sub rsp, CL_MAXP * CLP_SIZE
    mov rax, qword ptr fs:[T_expr_skip]
    mov qword ptr [rbp + X26], rax
    mov rdi, rsp
    call Lx_params
    test rax, rax
    js 80f
    mov rbx, rax
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 58                     # : return type
    jne 6f
    inc r15
51: call Lx_ws
    PEEK r8d, 0
    cmp r8d, 61                     # =>
    je 6f
    cmp r8d, 63
    je 52f
    cmp r8d, 124
    je 52f
    mov edi, r8d
    call Lx_isid0
    test rax, rax
    jz 80f
    call Lx_qname
    jmp 51b
52: inc r15
    jmp 51b
6:  LSTR rdi, "=>"
    call Lx_at
    test rax, rax
    jz 80f
    add r15, 2
    call Lx_ws
    mov r12, r15                    # the body
    SKIP_ON
    call Lx_or
    mov rax, qword ptr [rbp + X26]
    mov qword ptr fs:[T_expr_skip], rax
    mov r13, r15
    sub r13, r12
    test rax, rax                   # skipped: nothing is made
    jnz 90f
    IF_ERR 90f
    # --- the closure record ---
    imul rdi, rbx, CLP_SIZE
    add rdi, CL_SIZE
    call _core_arena_alloc
    test rax, rax
    jz 82f
    mov qword ptr [rbp + X23], rax
    mov qword ptr [rax + CL_BODY], r12
    mov qword ptr [rax + CL_BLEN], r13
    mov qword ptr [rax + CL_NP], rbx
    lea r9, [rax + CL_SIZE]
    mov qword ptr [rax + CL_PARAMS], r9
    mov qword ptr [rax + CL_CAPS], 0
    mov qword ptr [rax + CL_KIND], CLK_ARROW
    imul r10, rbx, CLP_SIZE         # copy the parameters
    xor ecx, ecx
7:  cmp rcx, r10
    jae 71f
    mov rdx, qword ptr [rsp + rcx]
    mov qword ptr [r9 + rcx], rdx
    add rcx, 8
    jmp 7b
71: # --- captures: every $name in the body that is bound now ---
    mov qword ptr [rbp + X24], r12  # scan cursor
    lea rax, [r12 + r13]
    mov qword ptr [rbp + X25], rax  # end
72: mov r8, qword ptr [rbp + X24]
    cmp r8, qword ptr [rbp + X25]
    jae 79f
    movzx r9d, byte ptr [r8]
    inc r8
    mov qword ptr [rbp + X24], r8
    cmp r9d, 36
    jne 72b
    cmp r8, qword ptr [rbp + X25]
    jae 79f
    movzx edi, byte ptr [r8]
    call Lx_isid0
    test rax, rax
    jz 72b
    mov r12, qword ptr [rbp + X24]  # the name: r12 .. r8
    mov r8, r12
73: inc r8
    cmp r8, qword ptr [rbp + X25]
    jae 74f
    movzx r9d, byte ptr [r8]
    mov r10d, r9d
    or r10d, 0x20
    sub r10d, 97
    cmp r10d, 25
    jbe 73b
    lea r10d, [r9 - 48]
    cmp r10d, 9
    jbe 73b
    cmp r9d, 95
    je 73b
    cmp r9d, 128
    jae 73b
74: mov qword ptr [rbp + X24], r8
    mov r13, r8                     # length
    sub r13, r12
    mov rdi, r12                    # $this is never captured
    mov rsi, r13
    LSTR rdx, "this"
    call Lx_ieq
    test rax, rax
    jnz 72b
    mov qword ptr [rbp + X22], 0    # a parameter?
75: mov rcx, qword ptr [rbp + X22]
    cmp rcx, rbx
    jae 76f
    mov r10, qword ptr [rbp + X23]
    mov r10, qword ptr [r10 + CL_PARAMS]
    imul rcx, rcx, CLP_SIZE
    add r10, rcx
    cmp qword ptr [r10 + CLP_NLEN], r13
    jne 751f
    mov rdi, qword ptr [r10 + CLP_NAME]
    mov rsi, r12
    mov rdx, r13
    call _core_mem_eq
    test rax, rax
    jnz 72b
751: inc qword ptr [rbp + X22]
    jmp 75b
76: mov rdi, r12
    mov rsi, r13
    call _lang_var_find
    test rax, rax
    jz 72b
    cmp qword ptr [rax], V_UNDEF
    je 72b
    mov qword ptr [rbp + X22], rax  # the variable's slot
    mov rax, qword ptr [rbp + X23]
    mov rdi, qword ptr [rax + CL_CAPS]
    test rdi, rdi
    jnz 77f
    mov edi, 4
    call _core_arr_new
    mov rcx, qword ptr [rbp + X23]
    mov qword ptr [rcx + CL_CAPS], rax
    mov rdi, rax
77: mov esi, V_STR
    mov rdx, r12
    mov rcx, r13
    call _core_arr_slot
    mov rdi, rax
    mov r9, qword ptr [rbp + X22]
    mov rsi, qword ptr [r9]
    mov rdx, qword ptr [r9 + 8]
    mov rcx, qword ptr [r9 + 16]
    call Lx_put
    jmp 72b
79: mov eax, V_OBJECT
    mov edx, OBJ_CLOSURE
    mov rcx, qword ptr [rbp + X23]
    jmp 99f
80: ERR "syntax error in arrow function"
    jmp 90f
81: ERR "too many parameters"
    jmp 90f
82: ERR "Out of memory"
90: NULL3
99: EPI

# (t,a,b) _lang_closure_call(CLOSURE*, argv, argc) — a frame that sees only the
# captured variables and the parameters (plus View::share()d data), the
# body evaluated in it
#   rbx closure, r12 argv, r13 argc, r14/r15 loop state;
#   locals: [rsp] / [rsp+8] the saved frame, [rsp+16..40] a value
FN _lang_closure_call
    ENTER 48
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    cmp qword ptr [rbx + CL_KIND], CLK_NAMED    # D6: strlen(...) calls the function
    jne 0f
    mov rdi, qword ptr [rbx + CL_BODY]
    mov rsi, qword ptr [rbx + CL_BLEN]
    mov rdx, r12
    mov rcx, r13
    call _core_call_function
    LEAVE
0:  call _lang_view_frame_push_isolated
    mov qword ptr [rsp], rax
    mov qword ptr [rsp + 8], rdx
    mov r14, qword ptr [rbx + CL_CAPS]  # captured variables
    test r14, r14
    jz 3f
    mov r15, qword ptr [r14 + ARR_COUNT]
    mov r14, qword ptr [r14 + ARR_ENTRIES]
1:  test r15, r15
    jz 3f
    cmp qword ptr [r14 + ENT_KEY], V_STR
    jne 2f
    cmp qword ptr [r14 + ENT_VAL], V_REF    # D6: use (&$x) — share the cell
    jne 11f
    mov rdi, qword ptr [r14 + ENT_KEY + 8]
    mov rsi, qword ptr [r14 + ENT_KEY + 16]
    mov rdx, qword ptr [r14 + ENT_VAL + 8]
    call _lang_var_bind_ref
    jmp 2f
11: mov rdi, qword ptr [r14 + ENT_KEY + 8]
    mov rsi, qword ptr [r14 + ENT_KEY + 16]
    call _lang_var_slot
    mov rdi, rax
    mov rsi, qword ptr [r14 + ENT_VAL]
    mov rdx, qword ptr [r14 + ENT_VAL + 8]
    mov rcx, qword ptr [r14 + ENT_VAL + 16]
    call Lx_put
2:  add r14, ENT_SIZE
    dec r15
    jmp 1b
3:  xor r14d, r14d                  # parameters
4:  cmp r14, qword ptr [rbx + CL_NP]
    jae 7f
    imul r15, r14, CLP_SIZE
    add r15, qword ptr [rbx + CL_PARAMS]
    cmp qword ptr [r15 + CLP_DEF], -1   # D6: ...$rest: the other arguments
    je 60f
    cmp r14, r13
    jae 5f
    mov rdi, qword ptr [r15 + CLP_NAME] # the argument
    mov rsi, qword ptr [r15 + CLP_NLEN]
    call _lang_var_slot
    mov rdi, rax
    imul r8, r14, SLOT_SIZE
    add r8, r12
    mov rsi, qword ptr [r8]
    mov rdx, qword ptr [r8 + 8]
    mov rcx, qword ptr [r8 + 16]
    call Lx_put
    jmp 6f
5:  mov rdi, qword ptr [r15 + CLP_DEF]  # its default
    test rdi, rdi
    jz 8f
    mov rsi, qword ptr [r15 + CLP_DLEN]
    call _lang_expr_eval
    mov qword ptr [rsp + 16], rax
    mov qword ptr [rsp + 24], rdx
    mov qword ptr [rsp + 32], rcx
    mov rdi, qword ptr [r15 + CLP_NAME]
    mov rsi, qword ptr [r15 + CLP_NLEN]
    call _lang_var_slot
    mov rdi, rax
    mov rsi, qword ptr [rsp + 16]
    mov rdx, qword ptr [rsp + 24]
    mov rcx, qword ptr [rsp + 32]
    call Lx_put
6:  inc r14
    jmp 4b
60: xor edi, edi
    call _core_arr_new
    mov qword ptr [rsp + 16], rax
61: cmp r14, r13
    jae 62f
    mov rdi, qword ptr [rsp + 16]
    call _core_arr_push
    mov rdi, rax
    imul r8, r14, SLOT_SIZE
    add r8, r12
    mov rsi, qword ptr [r8]
    mov rdx, qword ptr [r8 + 8]
    mov rcx, qword ptr [r8 + 16]
    call Lx_put
    inc r14
    jmp 61b
62: mov rdi, qword ptr [r15 + CLP_NAME]
    mov rsi, qword ptr [r15 + CLP_NLEN]
    call _lang_var_slot
    mov rdi, rax
    mov esi, V_ARRAY
    mov rdx, qword ptr [rsp + 16]
    xor ecx, ecx
    call Lx_put
7:  mov rdi, qword ptr [rbx + CL_BODY]
    mov rsi, qword ptr [rbx + CL_BLEN]
    cmp qword ptr [rbx + CL_KIND], 0    # D6: a { body } runs as statements
    jne 71f
    call _lang_expr_eval
    jmp 72f
71: call Ls_run_body
72: mov qword ptr [rsp + 16], rax
    mov qword ptr [rsp + 24], rdx
    mov qword ptr [rsp + 32], rcx
    jmp 9f
8:  LSTR rdi, "ArgumentCountError"  # PHP adds "passed in <file> on line <n>"
    LSTR rsi, "Too few arguments to function {closure}()"
    call _core_val_throw
    mov qword ptr [rsp + 16], V_NULL
    mov qword ptr [rsp + 24], 0
    mov qword ptr [rsp + 32], 0
9:  mov rdi, qword ptr [rsp]
    mov rsi, qword ptr [rsp + 8]
    call _lang_view_frame_pop_isolated
    mov rax, qword ptr [rsp + 16]
    mov rdx, qword ptr [rsp + 24]
    mov rcx, qword ptr [rsp + 32]
    LEAVE

# (array) cast
Lx_to_array:
    PRO
    cmp rdi, V_ARRAY
    jne 2f
    test qword ptr [rsi + ARR_FLAGS], 1
    jnz 1f
    mov rax, rdi                    # already a plain array
    mov rcx, rdx
    mov rdx, rsi
    EPI
1:  mov rdi, rsi
    call _core_arr_clone
    and qword ptr [rax + ARR_FLAGS], -2
    mov rdx, rax
    jmp 8f
2:  mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov edi, 1
    call _core_arr_new
    mov qword ptr [rbp + X22], rax
    cmp rbx, V_NULL
    jle 7f
    mov rdi, rax
    call _core_arr_push
    mov rdi, rax
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r13
    call Lx_put
7:  mov rdx, qword ptr [rbp + X22]
8:  mov eax, V_ARRAY
    xor ecx, ecx
    EPI

# (object) cast — a stdClass is an array with ARRF_OBJECT
Lx_to_object:
    PRO
    cmp rdi, V_ARRAY
    jne 2f
    test qword ptr [rsi + ARR_FLAGS], 1
    jz 1f
    mov rax, rdi                    # already an object
    mov rcx, rdx
    mov rdx, rsi
    EPI
1:  mov rdi, rsi
    call _core_arr_clone
    jmp 6f
2:  mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov edi, 1
    call _core_arr_new
    mov qword ptr [rbp + X22], rax
    cmp rbx, V_NULL
    jle 5f
    mov rdi, rax
    mov esi, V_STR
    lea rdx, [rip + l_x_scalar]
    mov ecx, 6
    call _core_arr_slot
    mov rdi, rax
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r13
    call Lx_put
5:  mov rax, qword ptr [rbp + X22]
6:  or qword ptr [rax + ARR_FLAGS], ARRF_OBJECT
    mov rdx, rax
    mov eax, V_ARRAY
    xor ecx, ecx
    EPI

# ===========================================================================
#  Operator matchers and handlers
# ===========================================================================
Lm_or:
    LSTR rdi, "or"
    jmp Lx_kw

Lm_andkw:
    LSTR rdi, "and"
    jmp Lx_kw

Lm_oror:
    push rbp
    call Lx_ws
    LSTR rdi, "||"
    call Lx_at
    test rax, rax
    jz 9f
    add r15, 2
9:  pop rbp
    ret

Lm_andand:
    push rbp
    call Lx_ws
    LSTR rdi, "&&"
    call Lx_at
    test rax, rax
    jz 9f
    add r15, 2
9:  pop rbp
    ret

Lm_eq:
    push rbp
    call Lx_ws
    OPM "===", 3, Lo_id
    OPM "!==", 3, Lo_nid
    OPM "==", 2, Lo_eq
    OPM "!=", 2, Lo_ne
    OPM "<=>", 3, Lo_cmp
    OPM "<>", 2, Lo_ne
8:  xor eax, eax
9:  pop rbp
    ret

Lm_rel:
    push rbp
    call Lx_ws
    OPX "<=>"
    OPX "<>"
    OPX "<<"
    OPM "<=", 2, Lo_le
    OPM "<", 1, Lo_lt
    OPX ">>"
    OPM ">=", 2, Lo_ge
    OPM ">", 1, Lo_gt
8:  xor eax, eax
9:  pop rbp
    ret

Lm_cat:
    push rbp
    call Lx_ws
    OPX ".="
    OPX ".."
    OPM ".", 1, Lo_concat
8:  xor eax, eax
9:  pop rbp
    ret

Lm_add:
    push rbp
    call Lx_ws
    OPX "++"
    OPX "+="
    OPM "+", 1, Lo_add
    OPX "--"
    OPX "-="
    OPX "->"
    OPM "-", 1, Lo_sub
8:  xor eax, eax
9:  pop rbp
    ret

Lm_mul:
    push rbp
    call Lx_ws
    OPX "**"
    OPX "*="
    OPM "*", 1, Lo_mul
    OPX "/="
    OPM "/", 1, Lo_div
    OPX "%="
    OPM "%", 1, Lo_mod
8:  xor eax, eax
9:  pop rbp
    ret

Lo_add:    jmp _core_val_add
Lo_sub:    jmp _core_val_sub
Lo_mul:    jmp _core_val_mul
Lo_div:    jmp _core_val_div
Lo_mod:    jmp _core_val_mod
Lo_concat: jmp _core_val_concat

Lo_eq:
    push rbp
    call _core_val_loose_eq
    jmp Lo_bool
Lo_ne:
    push rbp
    call _core_val_loose_eq
    BOOLZ al, eax
    jmp Lo_bool
Lo_id:
    push rbp
    call _core_val_strict_eq
    jmp Lo_bool
Lo_nid:
    push rbp
    call _core_val_strict_eq
    BOOLZ al, eax
    jmp Lo_bool
Lo_cmp:
    push rbp
    call _core_val_compare
    movsxd rdx, eax
    mov eax, V_INT
    xor ecx, ecx
    pop rbp
    ret
# leaf: (rdi, rsi, rdx) <-> (rcx, r8, r9)
Lo_swap:
    xchg rdi, rcx
    xchg rsi, r8
    xchg rdx, r9
    ret
Lo_lt:
    push rbp
    call _core_val_compare
    cmp eax, 0
    setl al
    movzx eax, al
    jmp Lo_bool
Lo_le:
    push rbp
    call _core_val_compare
    cmp eax, 0
    setle al
    movzx eax, al
    jmp Lo_bool
Lo_gt:                              # a > b is b < a (PHP swaps the operands)
    push rbp
    call Lo_swap
    call _core_val_compare
    cmp eax, 0
    setl al
    movzx eax, al
    jmp Lo_bool
Lo_ge:
    push rbp
    call Lo_swap
    call _core_val_compare
    cmp eax, 0
    setle al
    movzx eax, al
Lo_bool:
    test rax, rax
    setne dl
    movzx edx, dl
    mov eax, V_BOOL
    xor ecx, ecx
    pop rbp
    ret

# ===========================================================================
#  D6: closures with a body, new, throw, exceptions
# ===========================================================================

.equ CL_PBUF, (CL_MAXP * CLP_SIZE)  /* staged parameters */
.equ CL_UBUF, (CL_MAXP * 24)        /* staged use (...) entries: name, len, by-ref */

# (t,a,b) Lx_closure() — `function` was read, cursor at '(': a closure with
# a { body }. Parameters as Lx_params, then `use ($a, &$b)`, an optional
# return type, and the body (kept as source; its end found lexically).
# use ($a) copies the value now (as PHP); use (&$b) turns the binding into
# a reference whose cell the closure shares (_lang_var_make_ref).
#   rbx parameters  r12 body start  r13 body length (later: a CL_CAPS slot)
#   X22 use count  X23 by-ref flag, then the record  X24 use index
#   X25 staged use entry  X26 the caller's skip flag
#   [rsp] parameters (CL_PBUF), [rsp + CL_PBUF] use entries
Lx_closure:
    PRO
    sub rsp, (CL_PBUF + CL_UBUF)
    mov rax, qword ptr fs:[T_expr_skip]
    mov qword ptr [rbp + X26], rax
    mov rdi, rsp
    call Lx_params
    test rax, rax
    js 80f
    mov rbx, rax
    mov qword ptr [rbp + X22], 0
    LSTR rdi, "use"
    call Lx_kw
    test rax, rax
    jz 3f
    mov edi, 40
    call Lx_expect
    test rax, rax
    jz 90f
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 41                     # )
    je 2f
    mov qword ptr [rbp + X23], 0
    cmp r8d, 38                     # &
    jne 11f
    mov qword ptr [rbp + X23], 1
    inc r15
    call Lx_ws
    PEEK r8d, 0
11: cmp r8d, 36                     # $
    jne 80f
    inc r15
    call Lx_name
    test rdx, rdx
    jz 80f
    mov r9, qword ptr [rbp + X22]
    cmp r9, CL_MAXP
    jae 81f
    imul r9, r9, 24
    lea r9, [rsp + r9 + CL_PBUF]
    mov qword ptr [r9], rax
    mov qword ptr [r9 + 8], rdx
    mov r10, qword ptr [rbp + X23]
    mov qword ptr [r9 + 16], r10
    inc qword ptr [rbp + X22]
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 44                     # ,
    jne 12f
    inc r15
    jmp 1b
12: cmp r8d, 41
    jne 80f
2:  inc r15                         # )
3:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 58                     # : return type
    jne 5f
    inc r15
4:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 123                    # {
    je 5f
    cmp r8d, 63
    je 41f
    cmp r8d, 124
    je 41f
    mov edi, r8d
    call Lx_isid0
    test rax, rax
    jz 80f
    call Lx_qname
    jmp 4b
41: inc r15
    jmp 4b
5:  PEEK r8d, 0
    cmp r8d, 123
    jne 80f
    mov r12, r15                    # the body, braces included
    call Ls_match
    mov r13, r15
    sub r13, r12
    cmp qword ptr [rbp + X26], 0    # skipped: nothing is made
    jne 90f
    IF_ERR 90f
    imul rdi, rbx, CLP_SIZE         # --- the closure record ---
    add rdi, CL_SIZE
    call _core_arena_alloc
    test rax, rax
    jz 82f
    mov qword ptr [rbp + X23], rax
    mov qword ptr [rax + CL_BODY], r12
    mov qword ptr [rax + CL_BLEN], r13
    mov qword ptr [rax + CL_NP], rbx
    lea r9, [rax + CL_SIZE]
    mov qword ptr [rax + CL_PARAMS], r9
    mov qword ptr [rax + CL_CAPS], 0
    mov qword ptr [rax + CL_KIND], CLK_BODY
    imul r10, rbx, CLP_SIZE         # copy the parameters
    xor ecx, ecx
6:  cmp rcx, r10
    jae 7f
    mov rdx, qword ptr [rsp + rcx]
    mov qword ptr [r9 + rcx], rdx
    add rcx, 8
    jmp 6b
7:  mov qword ptr [rbp + X24], 0    # --- the use (...) list ---
71: mov rax, qword ptr [rbp + X24]
    cmp rax, qword ptr [rbp + X22]
    jae 79f
    imul rax, rax, 24
    lea rax, [rsp + rax + CL_PBUF]
    mov qword ptr [rbp + X25], rax
    mov rax, qword ptr [rbp + X23]
    mov rdi, qword ptr [rax + CL_CAPS]
    test rdi, rdi
    jnz 72f
    mov edi, 4
    call _core_arr_new
    mov rcx, qword ptr [rbp + X23]
    mov qword ptr [rcx + CL_CAPS], rax
    mov rdi, rax
72: mov r9, qword ptr [rbp + X25]
    mov esi, V_STR
    mov rdx, qword ptr [r9]
    mov rcx, qword ptr [r9 + 8]
    call _core_arr_slot
    mov r13, rax                    # its slot in CL_CAPS
    mov r9, qword ptr [rbp + X25]
    cmp qword ptr [r9 + 16], 0
    je 73f
    mov rdi, qword ptr [r9]         # by reference
    mov rsi, qword ptr [r9 + 8]
    call _lang_var_make_ref
    mov qword ptr [r13], V_REF
    mov qword ptr [r13 + 8], rax
    mov qword ptr [r13 + 16], 0
    jmp 74f
73: mov rdi, qword ptr [r9]         # by value (undefined -> null)
    mov rsi, qword ptr [r9 + 8]
    call Lx_readvar
    mov rdi, r13
    mov rsi, rax
    call Lx_put
74: inc qword ptr [rbp + X24]
    jmp 71b
79: mov eax, V_OBJECT
    mov edx, OBJ_CLOSURE
    mov rcx, qword ptr [rbp + X23]
    jmp 99f
80: ERR "syntax error in closure"
    jmp 90f
81: ERR "too many parameters"
    jmp 90f
82: ERR "Out of memory"
90: NULL3
99: EPI

# (t,a,b) Lx_named_closure(name_ptr, name_len) — `strlen(...)`: a Closure
# that calls the named function
Lx_named_closure:
    PRO
    mov rbx, rdi
    mov r12, rsi
    mov edi, CL_SIZE
    call _core_arena_alloc
    test rax, rax
    jz 9f
    mov qword ptr [rax + CL_BODY], rbx
    mov qword ptr [rax + CL_BLEN], r12
    mov qword ptr [rax + CL_NP], 0
    mov qword ptr [rax + CL_PARAMS], 0
    mov qword ptr [rax + CL_CAPS], 0
    mov qword ptr [rax + CL_KIND], CLK_NAMED
    mov rcx, rax
    mov eax, V_OBJECT
    mov edx, OBJ_CLOSURE
    EPI
9:  ERR "Out of memory"
    NULL3
    EPI

# (t,a,b) Lx_static() — `static` was read: static function () ... / static fn
Lx_static:
    PRO
    call Lx_ws
    call Lx_name
    mov rbx, rax
    mov r12, rdx
    test rdx, rdx
    jz 8f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    jne 8f
    IEQ_RBX "function"
    test rax, rax
    jz 1f
    call Lx_closure
    EPI
1:  IEQ_RBX "fn"
    test rax, rax
    jz 8f
    call Lx_arrow
    EPI
8:  ERR "syntax error, unexpected token"
    NULL3
    EPI

# (t,a,b) Lx_throw() — `throw` was read: throw <expr> (an expression in PHP
# 8; its operand extends as far as possible). The value must be an
# exception object; it becomes the pending error (T_val_exc_obj keeps the
# object for a later catch).
Lx_throw:
    PRO
    call Lx_or
    IF_SKIP 9f
    IF_ERR 9f
    cmp rax, V_OBJECT
    jne 8f
    cmp rdx, OBJ_EXCEPTION
    jne 8f
    mov rbx, rcx
    mov rdi, qword ptr [rbx + EX_CLASS]
    mov rsi, qword ptr [rbx + EX_MSG]
    call _core_val_throw
    TSTG rbx, T_val_exc_obj
    jmp 9f
8:  LA rdi, l_x_error
    LSTR rsi, "Can only throw objects"
    call _core_val_throw
9:  NULL3
    EPI

# (t,a,b) Lx_new() — `new` was read: new Class[(args)]. The exception
# classes of Lang/exceptions.s ($message, $code, $previous), stdClass and
# Illuminate\Support\Collection; other names throw Error 'Class "X" not
# found' (names are resolved as written, against the global namespace).
#   rbx name  r12 its length  r13 argc  args at [rsp]  X22 the message
Lx_new:
    PRO
    sub rsp, MAX_ARGS * SLOT_SIZE
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 92                     # \Fully\Qualified
    jne 1f
    inc r15
1:  call Lx_qname
    test rdx, rdx
    jz 80f
    mov rbx, rax
    mov r12, rdx
    xor r13d, r13d
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    jne 2f
    mov rdi, rsp
    call Lx_args
    mov r13, rax
2:  IF_SKIP 90f
    IF_ERR 90f
    mov rdi, rbx
    mov rsi, r12
    call _lang_exc_find
    test rax, rax
    jz 3f
    mov rdi, qword ptr [rax + EXT_NAME]
    mov rsi, rsp
    mov rdx, r13
    call _lang_exc_new
    jmp 99f
3:  IEQ_RBX "stdclass"
    test rax, rax
    jz 4f
    xor edi, edi
    call _core_arr_new
    or qword ptr [rax + ARR_FLAGS], ARRF_OBJECT
    mov rdx, rax
    mov eax, V_ARRAY
    xor ecx, ecx
    jmp 99f
4:  REG_BOUNDS rcx, r11, arrclass  # an array class (ARRAY_CLASS): Collection
46: cmp rcx, r11                    # (Lx_ieq leaves rcx and r11 alone)
    jae 5f
    mov rdi, rbx
    mov rsi, r12
    mov rdx, qword ptr [rcx + AC_LCNAME]
    call Lx_ieq
    test rax, rax
    jnz 47f
    add rcx, AC_SIZE
    jmp 46b
47: mov rdi, rsp
    mov rsi, r13
    call qword ptr [rcx + AC_NEW]
    jmp 99f
5:  lea rdi, [r12 + 20]             # Error: Class "X" not found
    call _core_arena_alloc
    test rax, rax
    jz 90f
    mov qword ptr [rbp + X22], rax
    mov rdi, rax
    LA rsi, l_x_cnf1
    call _core_buf_cstr
    mov rdi, rax
    mov rsi, rbx
    mov rdx, r12
    call _core_mem_copy
    mov rdi, rax
    LA rsi, l_x_cnf2
    call _core_buf_cstr
    mov byte ptr [rax], 0
    LA rdi, l_x_error
    mov rsi, qword ptr [rbp + X22]
    call _core_val_throw
    jmp 90f
80: ERR "syntax error, expected a class name"
90: NULL3
99: EPI

# bool Lx_ieqc(ptr, len, cstr) — leaf; ASCII case-insensitive equality,
# both sides folded
Lx_ieqc:
1:  movzx r8d, byte ptr [rdx]
    inc rdx
    test r8d, r8d
    jz 3f
    test rsi, rsi
    jz 4f
    movzx r9d, byte ptr [rdi]
    inc rdi
    lea r10d, [r9 - 65]
    cmp r10d, 25
    ja 2f
    add r9d, 32
2:  lea r10d, [r8 - 65]
    cmp r10d, 25
    ja 21f
    add r8d, 32
21: cmp r9d, r8d
    jne 4f
    dec rsi
    jmp 1b
3:  xor eax, eax
    test rsi, rsi
    sete al
    ret
4:  xor eax, eax
    ret

# entry _lang_exc_find(name_ptr, name_len) — the class's row in _lang_exc_classes
# (Lang/exceptions.s), or 0
FN _lang_exc_find
    PRO
    mov rbx, rdi
    mov r12, rsi
    LA r13, _lang_exc_classes
1:  mov rdx, qword ptr [r13 + EXT_NAME]
    test rdx, rdx
    jz 8f
    mov rdi, rbx
    mov rsi, r12
    call Lx_ieqc
    test rax, rax
    jnz 9f
    add r13, EXT_SIZE
    jmp 1b
8:  xor eax, eax
    EPI
9:  mov rax, r13
    EPI

# bool _lang_exc_is_a(class_cstr, name_ptr, name_len) — is the class (0 = an
# engine error, taken as Error) the named class or one of its descendants?
FN _lang_exc_is_a
    PRO
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    test rbx, rbx
    jnz 1f
    LA rbx, l_x_error
1:  mov rdi, r12
    mov rsi, r13
    mov rdx, rbx
    call Lx_ieqc
    test rax, rax
    jnz 9f
    mov rdi, rbx
    call _core_str_len
    mov rsi, rax
    mov rdi, rbx
    call _lang_exc_find
    test rax, rax
    jz 9f
    mov rbx, qword ptr [rax + EXT_PARENT]
    test rbx, rbx
    jnz 1b
    xor eax, eax
9:  EPI

# EXC* _lang_exc_current() — the pending error as an exception object: the
# thrown object itself when there is one, else a new one (class Error for
# an engine error)
FN _lang_exc_current
    PRO
    TLDG rbx, T_val_exc
    TLDG r12, T_val_error
    TLDG r13, T_val_exc_obj
    test r13, r13
    jz 1f
    cmp qword ptr [r13 + EX_CLASS], rbx
    jne 1f
    cmp qword ptr [r13 + EX_MSG], r12
    jne 1f
    mov rax, r13
    EPI
1:  test rbx, rbx
    jnz 2f
    LA rbx, l_x_error
2:  test r12, r12
    jnz 3f
    LA r12, l_x_empty
3:  mov edi, EX_SIZE
    call _core_arena_alloc
    test rax, rax
    jz 9f
    mov r13, rax
    mov qword ptr [r13 + EX_CLASS], rbx
    mov qword ptr [r13 + EX_MSG], r12
    mov rdi, r12
    call _core_str_len
    mov qword ptr [r13 + EX_MLEN], rax
    mov qword ptr [r13 + EX_CODE], V_INT
    mov qword ptr [r13 + EX_CODE + 8], 0
    mov qword ptr [r13 + EX_CODE + 16], 0
    mov qword ptr [r13 + EX_PREV], 0
    mov qword ptr [r13 + EX_PREV + 8], 0
    mov qword ptr [r13 + EX_PREV + 16], 0
    mov rax, r13
9:  EPI

# (t,a,b) _lang_exc_new(class_cstr, argv, argc) — new <Exception>($message = "",
# $code = 0, $previous = null)
FN _lang_exc_new
    PRO
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov edi, EX_SIZE
    call _core_arena_alloc
    test rax, rax
    jz 9f
    mov qword ptr [rbp + X22], rax
    mov qword ptr [rax + EX_CLASS], rbx
    LA rax, l_x_empty
    xor edx, edx
    test r13, r13
    jz 1f
    mov rdi, qword ptr [r12]
    mov rsi, qword ptr [r12 + 8]
    mov rdx, qword ptr [r12 + 16]
    call _core_val_to_str
    mov rdi, rax
    mov rsi, rdx
    call _core_arena_dup
    test rax, rax
    jnz 1f
    LA rax, l_x_empty
    xor edx, edx
1:  mov r9, qword ptr [rbp + X22]
    mov qword ptr [r9 + EX_MSG], rax
    mov qword ptr [r9 + EX_MLEN], rdx
    mov qword ptr [r9 + EX_CODE], V_INT
    mov qword ptr [r9 + EX_CODE + 8], 0
    mov qword ptr [r9 + EX_CODE + 16], 0
    cmp r13, 2
    jb 2f
    mov rax, qword ptr [r12 + SLOT_SIZE]
    mov rcx, qword ptr [r12 + SLOT_SIZE + 8]
    mov rdx, qword ptr [r12 + SLOT_SIZE + 16]
    mov qword ptr [r9 + EX_CODE], rax
    mov qword ptr [r9 + EX_CODE + 8], rcx
    mov qword ptr [r9 + EX_CODE + 16], rdx
2:  mov qword ptr [r9 + EX_PREV], 0
    mov qword ptr [r9 + EX_PREV + 8], 0
    mov qword ptr [r9 + EX_PREV + 16], 0
    cmp r13, 3
    jb 3f
    mov rax, qword ptr [r12 + (2 * SLOT_SIZE)]
    mov rcx, qword ptr [r12 + (2 * SLOT_SIZE + 8)]
    mov rdx, qword ptr [r12 + (2 * SLOT_SIZE + 16)]
    mov qword ptr [r9 + EX_PREV], rax
    mov qword ptr [r9 + EX_PREV + 8], rcx
    mov qword ptr [r9 + EX_PREV + 16], rdx
3:  mov eax, V_OBJECT
    mov edx, OBJ_EXCEPTION
    mov rcx, r9
    EPI
9:  ERR "Out of memory"
    NULL3
    EPI

# ===========================================================================
#  D6: statements — closure bodies and @php blocks
#
#  Statements run straight from the source like expressions. Ls_stmt runs
#  one and returns a completion code; constructs that may have to resume
#  after an inner statement (blocks, loops, if/else chains, try) find the
#  extent of their parts lexically first (Ls_match / Ls_scan_to /
#  Ls_skip_stmt: brackets, strings and comments), so a statement that
#  stops early (break, continue, return, an exception) never leaves the
#  cursor stranded.
# ===========================================================================

.equ SC_NORMAL, 0                   /* cursor after the statement */
.equ SC_BREAK,  1                   /* T_stmt_lvl = levels still to leave */
.equ SC_CONT,   2
.equ SC_RET,    3                   /* T_stmt_ret = the value */
.equ SC_ERR,    4                   /* an error / exception is pending */

# jump to \target when the identifier at (r12, r13) is \word
.macro IFKW word, target
    mov rdi, r12
    mov rsi, r13
    LSTR rdx, "\word"
    call Lx_ieq
    test rax, rax
    jnz \target
.endm

# void Ls_str() — leaf; at a quote: past the closing one (\ escapes)
Ls_str:
    movzx r10d, byte ptr [r15]
    inc r15
1:  cmp r15, r14
    jae 9f
    movzx r9d, byte ptr [r15]
    inc r15
    cmp r9d, 92
    jne 2f
    cmp r15, r14
    jae 9f
    inc r15
    jmp 1b
2:  cmp r9d, r10d
    jne 1b
9:  ret

# void Ls_match() — at an opening bracket ( [ {: past its matching closer
Ls_match:
    PRO
    xor ebx, ebx                    # depth
1:  cmp r15, r14
    jae 9f
    movzx r8d, byte ptr [r15]
    cmp r8d, 39
    je 3f
    cmp r8d, 34
    je 3f
    cmp r8d, 47
    je 4f
    cmp r8d, 35
    je 4f
    cmp r8d, 40
    je 5f
    cmp r8d, 91
    je 5f
    cmp r8d, 123
    je 5f
    cmp r8d, 41
    je 6f
    cmp r8d, 93
    je 6f
    cmp r8d, 125
    je 6f
2:  inc r15
    jmp 1b
3:  call Ls_str
    jmp 1b
4:  mov r12, r15                    # a comment?
    call Lx_ws
    cmp r15, r12
    je 2b
    jmp 1b
5:  inc rbx
    jmp 2b
6:  inc r15
    dec rbx
    jg 1b
9:  EPI

# void Ls_scan_to(ch) — to the first ch outside brackets, strings and
# comments (not consumed), or to an unmatched closing bracket / the end
Ls_scan_to:
    PRO
    mov r12d, edi
    xor ebx, ebx
1:  cmp r15, r14
    jae 9f
    movzx r8d, byte ptr [r15]
    test rbx, rbx
    jnz 11f
    cmp r8d, r12d
    je 9f
11: cmp r8d, 39
    je 3f
    cmp r8d, 34
    je 3f
    cmp r8d, 47
    je 4f
    cmp r8d, 35
    je 4f
    cmp r8d, 40
    je 5f
    cmp r8d, 91
    je 5f
    cmp r8d, 123
    je 5f
    cmp r8d, 41
    je 6f
    cmp r8d, 93
    je 6f
    cmp r8d, 125
    je 6f
2:  inc r15
    jmp 1b
3:  call Ls_str
    jmp 1b
4:  mov r13, r15
    call Lx_ws
    cmp r15, r13
    je 2b
    jmp 1b
5:  inc rbx
    jmp 2b
6:  test rbx, rbx
    jz 9f
    dec rbx
    jmp 2b
9:  EPI

# void Ls_skip_stmt() — past one statement, without running it
Ls_skip_stmt:
    PRO
    call Lx_ws
    cmp r15, r14
    jae 99f
    PEEK r8d, 0
    cmp r8d, 123
    jne 1f
    call Ls_match
    jmp 99f
1:  cmp r8d, 59
    jne 2f
    inc r15
    jmp 99f
2:  mov rbx, r15
    call Lx_name
    test rdx, rdx
    jz 80f
    mov r12, rax
    mov r13, rdx
    IFKW "if", 10f
    IFKW "while", 20f
    IFKW "for", 20f
    IFKW "foreach", 20f
    IFKW "switch", 20f
    IFKW "do", 30f
    IFKW "try", 40f
    jmp 80f
10: call Ls_skip_paren_stmt
11: LSTR rdi, "elseif"
    call Lx_kw
    test rax, rax
    jz 12f
    call Ls_skip_paren_stmt
    jmp 11b
12: LSTR rdi, "else"
    call Lx_kw
    test rax, rax
    jz 99f
    call Ls_skip_stmt
    jmp 99f
20: call Ls_skip_paren_stmt
    jmp 99f
30: call Ls_skip_stmt
    LSTR rdi, "while"
    call Lx_kw
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    jne 31f
    call Ls_match
31: call Lx_ws
    PEEK r8d, 0
    cmp r8d, 59
    jne 99f
    inc r15
    jmp 99f
40: call Ls_skip_brace
41: LSTR rdi, "catch"
    call Lx_kw
    test rax, rax
    jz 42f
    call Ls_skip_paren
    call Ls_skip_brace
    jmp 41b
42: LSTR rdi, "finally"
    call Lx_kw
    test rax, rax
    jz 99f
    call Ls_skip_brace
    jmp 99f
80: mov r15, rbx                    # an expression statement
    mov edi, 59
    call Ls_scan_to
    PEEK r8d, 0
    cmp r8d, 59
    jne 99f
    inc r15
99: EPI

# void Ls_skip_paren() / Ls_skip_brace() — past a ( ... ) / { ... } if one is next
Ls_skip_paren:
    mov edi, 40
    jmp 1f
Ls_skip_brace:
    mov edi, 123
1:  PRO
    mov ebx, edi
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, ebx
    jne 9f
    call Ls_match
9:  EPI

# void Ls_skip_paren_stmt() — past "( ... ) statement"
Ls_skip_paren_stmt:
    PRO
    call Ls_skip_paren
    call Ls_skip_stmt
    EPI

# code Ls_block() — cursor at '{': run the block's statements; the cursor
# ends after its '}' whatever the outcome
#   rbx after the '}'  r12 the '{'  X22 the saved end of input
Ls_block:
    PRO
    mov qword ptr [rbp + X22], r14
    mov r12, r15
    call Ls_match
    mov rbx, r15                    # after the '}'
    movzx r8d, byte ptr [r15 - 1]
    cmp r8d, 125
    jne 7f
    cmp rbx, r12
    jbe 7f
    lea r15, [r12 + 1]
    lea r14, [rbx - 1]              # statements end at the '}'
1:  call Lx_ws
    cmp r15, r14
    jae 8f
    call Ls_stmt
    test rax, rax
    jnz 9f
    IF_ERR 2f
    jmp 1b
2:  mov eax, SC_ERR
    jmp 9f
7:  ERR "syntax error, unexpected end of file"
    mov eax, SC_ERR
    jmp 9f
8:  xor eax, eax
9:  mov r15, rbx
    mov r14, qword ptr [rbp + X22]
    EPI

# (t,a,b) Ls_run_body(ptr, len) — a closure's { body }: the value of its
# `return`, or null
Ls_run_body:
    FULL
    mov r15, rdi
    lea r14, [rdi + rsi]
    TLDG rbx, T_expr_skip
    SKIP_OFF
    call Ls_block
    TSTG rbx, T_expr_skip
    cmp rax, SC_RET
    jne 1f
    TLA r9, T_stmt_ret
    mov rax, qword ptr [r9]
    mov rdx, qword ptr [r9 + 8]
    mov rcx, qword ptr [r9 + 16]
    FULLEPI
1:  test rax, rax
    jz 2f
    cmp rax, SC_CONT
    ja 2f
    ERR "'break' not in the 'loop' or 'switch' context"
2:  NULL3
    FULLEPI

# code Ls_stmt() — run one statement (see above for the codes)
Ls_stmt:
    PRO
    call Lx_ws
    cmp r15, r14
    jae 90f
    PEEK r8d, 0
    cmp r8d, 59                     # ;
    jne 1f
    inc r15
    jmp 90f
1:  cmp r8d, 123                    # { block }
    jne 2f
    call Ls_block
    EPI
2:  mov rbx, r15
    call Lx_name
    test rdx, rdx
    jz 50f
    mov r12, rax
    mov r13, rdx
    IFKW "if", 10f
    IFKW "foreach", 11f
    IFKW "while", 12f
    IFKW "for", 13f
    IFKW "do", 14f
    IFKW "return", 15f
    IFKW "break", 16f
    IFKW "continue", 17f
    IFKW "try", 18f
    jmp 50f
10: call Ls_if
    EPI
11: call Ls_foreach
    EPI
12: call Ls_while
    EPI
13: call Ls_for
    EPI
14: call Ls_do
    EPI
15: call Ls_return
    EPI
16: mov edi, SC_BREAK
    call Ls_brkc
    EPI
17: mov edi, SC_CONT
    call Ls_brkc
    EPI
18: call Ls_try
    EPI
50: mov r15, rbx                    # an expression statement
    call Lx_or
    IF_ERR 94f
    call Lx_ws
    cmp r15, r14
    jae 90f
    PEEK r8d, 0
    cmp r8d, 59
    jne 51f
    inc r15
    jmp 90f
51: ERR "syntax error, expected ';'"
94: mov eax, SC_ERR
    EPI
90: xor eax, eax
    EPI

# truth Ls_cond() — "( expr )": 1/0, or -1 when an error is pending
Ls_cond:
    PRO
    mov edi, 40
    call Lx_expect
    test rax, rax
    jz 9f
    call Lx_or
    SAVE3
    mov edi, 41
    call Lx_expect
    IF_ERR 9f
    ARG3
    call _core_val_truthy
    test rax, rax
    setne al
    movzx eax, al
    EPI
9:  mov rax, -1
    EPI

# action Ls_loopctl(code) — leaf; after a loop body: -1 next iteration,
# 0 leave the loop normally, else the code to propagate
Ls_loopctl:
    mov rax, rdi
    test rax, rax
    jz 8f
    cmp rax, SC_CONT
    ja 9f
    TLDG r9, T_stmt_lvl
    cmp r9, 1
    jle 1f
    dec r9                          # break 2 / continue 2: an outer loop's
    TSTG r9, T_stmt_lvl
    ret
1:  cmp rax, SC_BREAK
    jne 8f
    xor eax, eax
    ret
8:  mov rax, -1
9:  ret

# if (c) s [elseif (c) s]* [else s]
Ls_if:
    PRO
1:  call Ls_cond
    test rax, rax
    js 94f
    jz 5f
    call Ls_stmt
    test rax, rax
    jnz 99f
2:  LSTR rdi, "elseif"              # skip the rest of the chain
    call Lx_kw
    test rax, rax
    jz 3f
    call Ls_skip_paren_stmt
    jmp 2b
3:  LSTR rdi, "else"
    call Lx_kw
    test rax, rax
    jz 90f
    call Ls_skip_stmt
    jmp 90f
5:  call Ls_skip_stmt
    LSTR rdi, "elseif"
    call Lx_kw
    test rax, rax
    jnz 1b
    LSTR rdi, "else"
    call Lx_kw
    test rax, rax
    jz 90f
    call Ls_stmt                    # (else if ... is an if statement)
    jmp 99f
90: xor eax, eax
    jmp 99f
94: mov eax, SC_ERR
99: EPI

# while (c) s
#   rbx '('  r12 body  r13 after the body
Ls_while:
    PRO
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    jne 93f
    mov rbx, r15
    call Ls_match
    mov r12, r15
    call Ls_skip_stmt
    mov r13, r15
1:  mov r15, rbx
    call Ls_cond
    test rax, rax
    js 94f
    jz 90f
    mov r15, r12
    call Ls_stmt
    mov rdi, rax
    call Ls_loopctl
    test rax, rax
    js 1b
    jnz 99f
90: mov r15, r13
    xor eax, eax
    jmp 99f
93: ERR "syntax error, unexpected token"
94: mov eax, SC_ERR
99: EPI

# do s while (c);
#   rbx '('  r12 body  r13 after the statement
Ls_do:
    PRO
    call Lx_ws
    mov r12, r15
    call Ls_skip_stmt
    LSTR rdi, "while"
    call Lx_kw
    test rax, rax
    jz 93f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 40
    jne 93f
    mov rbx, r15
    call Ls_match
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 59
    jne 93f
    inc r15
    mov r13, r15
1:  mov r15, r12
    call Ls_stmt
    mov rdi, rax
    call Ls_loopctl
    test rax, rax
    js 2f
    jnz 99f
    jmp 90f
2:  mov r15, rbx
    call Ls_cond
    test rax, rax
    js 94f
    jnz 1b
90: mov r15, r13
    xor eax, eax
    jmp 99f
93: ERR "syntax error, unexpected token"
94: mov eax, SC_ERR
99: EPI

# (t,a,b, any) Ls_exprs(term) — "e1, e2, ... term": the last value in
# rax/rdx/rcx, r8 (any) = 0 when the list is empty; the terminator is consumed
#   X22 the terminator  X23 any
Ls_exprs:
    PRO
    mov qword ptr [rbp + X22], rdi
    mov qword ptr [rbp + X23], 0
    CLR3
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8, qword ptr [rbp + X22]
    je 8f
    call Lx_or
    SAVE3
    mov qword ptr [rbp + X23], 1
    IF_ERR 9f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 44
    jne 2f
    inc r15
    jmp 1b
2:  cmp r8, qword ptr [rbp + X22]
    je 8f
    ERR "syntax error, unexpected token"
    jmp 9f
8:  inc r15
9:  LOAD3
    mov r8, qword ptr [rbp + X23]
    EPI

# for (init; cond; step) s
#   rbx cond  X22 step  r12 body  r13 after the body  X23 any condition
Ls_for:
    PRO
    mov edi, 40
    call Lx_expect
    test rax, rax
    jz 94f
    mov edi, 59
    call Ls_exprs
    IF_ERR 94f
    mov rbx, r15
    mov edi, 59
    call Ls_scan_to
    PEEK r8d, 0
    cmp r8d, 59
    jne 93f
    inc r15
    mov qword ptr [rbp + X22], r15
    mov edi, 41
    call Ls_scan_to
    PEEK r8d, 0
    cmp r8d, 41
    jne 93f
    inc r15
    mov r12, r15
    call Ls_skip_stmt
    mov r13, r15
1:  mov r15, rbx
    mov edi, 59
    call Ls_exprs
    mov qword ptr [rbp + X23], r8
    IF_ERR 94f
    cmp qword ptr [rbp + X23], 0    # no condition: true
    je 2f
    RES2ARG
    call _core_val_truthy
    test rax, rax
    jz 90f
2:  mov r15, r12
    call Ls_stmt
    mov rdi, rax
    call Ls_loopctl
    test rax, rax
    js 3f
    jnz 99f
    jmp 90f
3:  mov r15, qword ptr [rbp + X22]
    mov edi, 41
    call Ls_exprs
    IF_ERR 94f
    jmp 1b
90: mov r15, r13
    xor eax, eax
    jmp 99f
93: ERR "syntax error, unexpected token"
94: mov eax, SC_ERR
99: EPI

# foreach (expr as [$k =>] $v) s — over an array (a snapshot: the array
# loses its owner, so writes made by the body copy it) or an object's items
#   rbx..r12 value target  r13..X22 key target (r13 0: none)  X23 body
#   X24 after the body  X25 ARR*  X26 index  [rsp] the subject  [rsp+24] entry
Ls_foreach:
    PRO
    sub rsp, 32
    mov edi, 40
    call Lx_expect
    test rax, rax
    jz 94f
    call Lx_or
    mov qword ptr [rsp], rax
    mov qword ptr [rsp + 8], rdx
    mov qword ptr [rsp + 16], rcx
    IF_ERR 94f
    LSTR rdi, "as"
    call Lx_kw
    test rax, rax
    jz 93f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 38
    je 95f
    mov rbx, r15
    mov edi, 61                     # the '=' of =>
    call Ls_scan_to
    mov r12, r15
    xor r13d, r13d
    PEEK r8d, 0
    cmp r8d, 61
    jne 1f
    PEEK r9d, 1
    cmp r9d, 62
    jne 93f
    mov r13, rbx                    # that was the key
    mov qword ptr [rbp + X22], r12
    add r15, 2
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 38
    je 95f
    mov rbx, r15
    mov edi, 41
    call Ls_scan_to
    mov r12, r15
1:  PEEK r8d, 0
    cmp r8d, 41
    jne 93f
    inc r15
    mov qword ptr [rbp + X23], r15
    call Ls_skip_stmt
    mov qword ptr [rbp + X24], r15
    cmp qword ptr [rsp], V_ARRAY
    jne 90f                         # PHP warns and skips the loop
    mov rax, qword ptr [rsp + 8]
    mov qword ptr [rbp + X25], rax
    test qword ptr [rax + ARR_FLAGS], ARRF_OBJMASK
    jnz 2f
    mov qword ptr [rax + ARR_OWNER], 0
2:  mov qword ptr [rbp + X26], 0
3:  mov rax, qword ptr [rbp + X25]
    mov rcx, qword ptr [rbp + X26]
    cmp rcx, qword ptr [rax + ARR_COUNT]
    jae 90f
    imul rcx, rcx, ENT_SIZE
    add rcx, qword ptr [rax + ARR_ENTRIES]
    mov qword ptr [rsp + 24], rcx
    inc qword ptr [rbp + X26]
    test r13, r13
    jz 4f
    mov rdi, r13
    mov rsi, qword ptr [rbp + X22]
    mov rdx, qword ptr [rcx + ENT_KEY]
    mov r8, qword ptr [rcx + ENT_KEY + 16]
    mov rcx, qword ptr [rcx + ENT_KEY + 8]
    call Lx_store_lv
    mov rcx, qword ptr [rsp + 24]
4:  mov rdi, rbx
    mov rsi, r12
    mov rdx, qword ptr [rcx + ENT_VAL]
    mov r8, qword ptr [rcx + ENT_VAL + 16]
    mov rcx, qword ptr [rcx + ENT_VAL + 8]
    call Lx_store_lv
    IF_ERR 94f
    mov r15, qword ptr [rbp + X23]
    call Ls_stmt
    mov rdi, rax
    call Ls_loopctl
    test rax, rax
    js 3b
    jnz 99f
90: mov r15, qword ptr [rbp + X24]
    xor eax, eax
    jmp 99f
95: ERR "foreach by reference is not supported"
    jmp 94f
93: ERR "syntax error, unexpected token"
94: mov eax, SC_ERR
99: EPI

# return [expr];
Ls_return:
    PRO
    CLR3
    call Lx_ws
    cmp r15, r14
    jae 2f
    PEEK r8d, 0
    cmp r8d, 59
    je 1f
    call Lx_or
    SAVE3
    IF_ERR 94f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 59
    jne 2f
1:  inc r15
2:  TLA rdi, T_stmt_ret
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r13
    call Lx_put
    mov eax, SC_RET
    EPI
94: mov eax, SC_ERR
    EPI

# code Ls_brkc(code) — break [n]; / continue [n];
Ls_brkc:
    PRO
    mov rbx, rdi
    mov r12d, 1
    call Lx_ws
    PEEK r8d, 0
    sub r8d, 48
    cmp r8d, 9
    ja 1f
    call Lx_num
    mov r12, rdx
    cmp r12, 1
    jge 1f
    mov r12d, 1
1:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 59
    jne 2f
    inc r15
2:  TSTG r12, T_stmt_lvl
    mov rax, rbx
    EPI

# try { ... } [catch (A|B $e) { ... }]* [finally { ... }]
#   rbx code  r12 1 once a catch ran  r13 this catch matches
#   X22/X23 the catch variable  X24 the exception  [rsp] the pending state
#   across finally
Ls_try:
    PRO
    sub rsp, 64
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 123
    jne 93f
    call Ls_block
    mov rbx, rax
    xor r12d, r12d
1:  LSTR rdi, "catch"
    call Lx_kw
    test rax, rax
    jz 5f
    mov edi, 40
    call Lx_expect
    test rax, rax
    jz 94f
    xor r13d, r13d
2:  call Lx_ws
    PEEK r8d, 0
    cmp r8d, 92
    jne 21f
    inc r15
21: call Lx_qname
    test rdx, rdx
    jz 93f
    cmp rbx, SC_ERR
    jne 22f
    test r12, r12
    jnz 22f
    test r13, r13
    jnz 22f
    mov rsi, rax
    TLDG rdi, T_val_exc
    call _lang_exc_is_a
    mov r13, rax
22: call Lx_ws
    PEEK r8d, 0
    cmp r8d, 124                    # |
    jne 23f
    inc r15
    jmp 2b
23: mov qword ptr [rbp + X22], 0
    cmp r8d, 36                     # $e (optional since PHP 8)
    jne 24f
    inc r15
    call Lx_name
    mov qword ptr [rbp + X22], rax
    mov qword ptr [rbp + X23], rdx
24: mov edi, 41
    call Lx_expect
    test rax, rax
    jz 94f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 123
    jne 93f
    test r13, r13
    jz 3f
    mov r12d, 1                     # this catch handles it
    call _lang_exc_current
    mov qword ptr [rbp + X24], rax
    call _core_val_clear_error
    cmp qword ptr [rbp + X22], 0
    je 25f
    mov rdi, qword ptr [rbp + X22]
    mov rsi, qword ptr [rbp + X23]
    call _lang_var_slot
    mov rdi, rax
    mov esi, V_OBJECT
    mov edx, OBJ_EXCEPTION
    mov rcx, qword ptr [rbp + X24]
    call Lx_put
25: call Ls_block
    mov rbx, rax
    jmp 1b
3:  call Ls_match
    jmp 1b
5:  LSTR rdi, "finally"
    call Lx_kw
    test rax, rax
    jz 90f
    call Lx_ws
    PEEK r8d, 0
    cmp r8d, 123
    jne 93f
    TLDG rax, T_val_error           # keep what is pending
    mov qword ptr [rsp], rax
    TLDG rax, T_val_exc
    mov qword ptr [rsp + 8], rax
    TLDG rax, T_val_exc_obj
    mov qword ptr [rsp + 16], rax
    TLDG rax, T_stmt_lvl
    mov qword ptr [rsp + 24], rax
    TLA r9, T_stmt_ret
    mov rax, qword ptr [r9]
    mov qword ptr [rsp + 32], rax
    mov rax, qword ptr [r9 + 8]
    mov qword ptr [rsp + 40], rax
    mov rax, qword ptr [r9 + 16]
    mov qword ptr [rsp + 48], rax
    call _core_val_clear_error
    call Ls_block
    test rax, rax
    jnz 99f                         # the finally block's own outcome wins
    mov rax, qword ptr [rsp]
    TSTG rax, T_val_error
    mov rax, qword ptr [rsp + 8]
    TSTG rax, T_val_exc
    mov rax, qword ptr [rsp + 16]
    TSTG rax, T_val_exc_obj
    mov rax, qword ptr [rsp + 24]
    TSTG rax, T_stmt_lvl
    TLA r9, T_stmt_ret
    mov rax, qword ptr [rsp + 32]
    mov qword ptr [r9], rax
    mov rax, qword ptr [rsp + 40]
    mov qword ptr [r9 + 8], rax
    mov rax, qword ptr [rsp + 48]
    mov qword ptr [r9 + 16], rax
90: mov rax, rbx
    jmp 99f
93: ERR "syntax error, unexpected token"
94: mov eax, SC_ERR
99: EPI
