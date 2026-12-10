# ============================================================================
#  The variable scope stack — the variables expressions read and write
#  (moved from View/Blade in phase R: Lang below View). Per thread, in TLS
#  (T_view_vars, VAR_* in view.inc); View/Blade's _view_reset empties it.
#
#    slot  _lang_var_find(name_ptr, name_len)        newest visible binding, or 0
#    slot  _lang_var_slot(name_ptr, name_len)        the current frame's, created
#    cell  _lang_var_make_ref(name_ptr, name_len)    D6: use (&$x)
#    void  _lang_var_bind_ref(name_ptr, name_len, cell)
#    saved _lang_view_frame_push() / _lang_view_frame_pop(saved)
#    (saved, saved_iso) _lang_view_frame_push_isolated() / _lang_view_frame_pop_isolated(…)
#    void  _lang_view_share_mark()                   View::share(): visible everywhere
# ============================================================================
.include "ingot.inc"

SECTION_TEXT
# slot _lang_var_find(name_ptr, name_len) — newest binding of the name, or 0.
# Below an isolated frame (@each, components) only shared variables show.
FN _lang_var_find
    ENTER 16
    mov rbx, rdi
    mov r12, rsi
    TLDG r13, T_view_var_count
    TLA r14, T_view_vars
    TLDG rax, T_view_iso_base
    mov [rsp], rax
    TLDG rax, T_view_shared_count
    mov [rsp + 8], rax
1:  test r13, r13
    jz 8f
    mov rax, [rsp]
    test rax, rax
    jz 2f
    cmp r13, rax
    jne 2f
    mov rcx, [rsp + 8]                  # jump down to the shared variables
    cmp rcx, rax
    cmovb rax, rcx
    mov r13, rax
    mov qword ptr [rsp], 0
    test r13, r13
    jz 8f
2:  dec r13
    imul r15, r13, VAR_SIZE
    add r15, r14
    cmp qword ptr [r15 + VAR_NLEN], r12
    jne 1b
    mov rdi, [r15 + VAR_NAME]
    mov rsi, rbx
    mov rdx, r12
    call _core_mem_eq
    test rax, rax
    jz 1b
    lea rax, [r15 + VAR_SLOT]
    cmp qword ptr [rax], V_REF          # D6: bound by reference -> its cell
    jne 9f
    mov rax, [rax + SLOT_A]
9:  LEAVE
8:  xor eax, eax
    LEAVE

# slot _lang_var_slot(name_ptr, name_len) — the binding in the current frame,
# created if absent. A new binding starts as a copy of the same name from an
# outer frame (PHP passes an include its parent's variables by value), else null.
FN _lang_var_slot
    ENTER 16
    mov rbx, rdi
    mov r12, rsi
    TLDG r13, T_view_var_count
    TLA r14, T_view_vars
1:  TLDG rax, T_view_frame_base
    cmp r13, rax
    jbe 5f
    dec r13
    imul r15, r13, VAR_SIZE
    add r15, r14
    cmp qword ptr [r15 + VAR_NLEN], r12
    jne 1b
    mov rdi, [r15 + VAR_NAME]
    mov rsi, rbx
    mov rdx, r12
    call _core_mem_eq
    test rax, rax
    jz 1b
    lea rax, [r15 + VAR_SLOT]
    cmp qword ptr [rax], V_REF          # D6: bound by reference -> its cell
    jne 4f
    mov rax, [rax + SLOT_A]
4:  LEAVE
5:  mov rdi, rbx                        # outer binding to copy from?
    mov rsi, r12
    call _lang_var_find
    mov [rsp], rax
    TLDG r13, T_view_var_count
    cmp r13, MAX_VARS
    jae 9f
    imul r15, r13, VAR_SIZE
    add r15, r14
    mov [r15 + VAR_NAME], rbx
    mov [r15 + VAR_NLEN], r12
    xor eax, eax
    mov [r15 + VAR_SLOT], rax
    mov [r15 + VAR_SLOT + 8], rax
    mov [r15 + VAR_SLOT + 16], rax
    mov rcx, [rsp]
    test rcx, rcx
    jz 6f
    mov rax, [rcx]
    mov rdx, [rcx + 8]
    mov rsi, [rcx + 16]
    mov [r15 + VAR_SLOT], rax
    mov [r15 + VAR_SLOT + 8], rdx
    mov [r15 + VAR_SLOT + 16], rsi
    cmp rax, V_ARRAY                    # a copy: neither holder owns it now
    jne 6f
    mov qword ptr [rdx + ARR_OWNER], 0
6:  inc r13
    TSTG r13, T_view_var_count
    lea rax, [r15 + VAR_SLOT]
    LEAVE
9:  TLA rax, T_var_overflow
    xor ecx, ecx
    mov [rax], rcx
    mov [rax + 8], rcx
    mov [rax + 16], rcx
    LEAVE

# VAR* var_raw(name_ptr, name_len) — the current frame's own binding entry
# (not dereferenced), or 0
var_raw:
    ENTER
    mov rbx, rdi
    mov r12, rsi
    TLDG r13, T_view_var_count
    TLA r14, T_view_vars
1:  TLDG rax, T_view_frame_base
    cmp r13, rax
    jbe 8f
    dec r13
    imul r15, r13, VAR_SIZE
    add r15, r14
    cmp qword ptr [r15 + VAR_NLEN], r12
    jne 1b
    mov rdi, [r15 + VAR_NAME]
    mov rsi, rbx
    mov rdx, r12
    call _core_mem_eq
    test rax, rax
    jz 1b
    mov rax, r15
    LEAVE
8:  xor eax, eax
    LEAVE

# VAR* var_raw_make(name_ptr, name_len) — var_raw, the binding created by
# _lang_var_slot first when absent; 0 when the scope stack is full
var_raw_make:
    ENTER
    mov rbx, rdi
    mov r12, rsi
    call var_raw
    test rax, rax
    jnz 9f
    mov rdi, rbx
    mov rsi, r12
    call _lang_var_slot
    mov rdi, rbx
    mov rsi, r12
    call var_raw
9:  LEAVE

# cell _lang_var_make_ref(name_ptr, name_len) — D6, `use (&$x)`: the current
# frame's binding of the name becomes a reference (created as null when
# absent); returns its cell, which the closure binds to the same name
FN _lang_var_make_ref
    ENTER
    call var_raw_make
    test rax, rax
    jz 8f
    lea rbx, [rax + VAR_SLOT]
    cmp qword ptr [rbx], V_REF
    jne 1f
    mov rax, [rbx + SLOT_A]
    LEAVE
1:  mov edi, SLOT_SIZE
    call _core_arena_alloc
    test rax, rax
    jz 8f
    mov rcx, [rbx]
    mov rdx, [rbx + 8]
    mov rsi, [rbx + 16]
    mov [rax], rcx
    mov [rax + 8], rdx
    mov [rax + 16], rsi
    cmp rcx, V_ARRAY                    # the cell now owns what the binding owned
    jne 2f
    cmp [rdx + ARR_OWNER], rbx
    jne 2f
    mov [rdx + ARR_OWNER], rax
2:  mov qword ptr [rbx], V_REF
    mov [rbx + 8], rax
    mov qword ptr [rbx + 16], 0
    LEAVE
8:  TLA rax, T_var_overflow             # no room: a throwaway cell
    LEAVE

# void _lang_var_bind_ref(name_ptr, name_len, cell) — D6: bind the name in the
# current frame to a reference cell
FN _lang_var_bind_ref
    ENTER
    mov r13, rdx
    call var_raw_make
    test rax, rax
    jz 9f
    mov qword ptr [rax + VAR_SLOT], V_REF
    mov [rax + VAR_SLOT + 8], r13
    mov qword ptr [rax + VAR_SLOT + 16], 0
9:  LEAVE

# saved _lang_view_frame_push() — open a frame (include, component)
FN _lang_view_frame_push
    TLDG rax, T_view_frame_base
    TLDG rcx, T_view_var_count
    TSTG rcx, T_view_frame_base
    ret

# void _lang_view_frame_pop(saved) — drop the frame's variables
FN _lang_view_frame_pop
    TLDG rcx, T_view_frame_base
    TSTG rcx, T_view_var_count
    TSTG rdi, T_view_frame_base
    ret

# (saved, saved_iso) _lang_view_frame_push_isolated() — a frame that sees only
# the shared variables of the frames below (@each items, components)
FN _lang_view_frame_push_isolated
    TLDG rax, T_view_frame_base
    TLDG rdx, T_view_iso_base
    TLDG rcx, T_view_var_count
    TSTG rcx, T_view_frame_base
    TSTG rcx, T_view_iso_base
    ret

# void _lang_view_frame_pop_isolated(saved, saved_iso)
FN _lang_view_frame_pop_isolated
    TLDG rcx, T_view_frame_base
    TSTG rcx, T_view_var_count
    TSTG rdi, T_view_frame_base
    TSTG rsi, T_view_iso_base
    ret

# void _lang_view_share_mark() — the variables bound so far are View::share()d:
# isolated frames still see them. Call after binding the shared data.
FN _lang_view_share_mark
    TLDG rcx, T_view_var_count
    TSTG rcx, T_view_shared_count
    ret

