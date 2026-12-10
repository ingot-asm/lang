// ============================================================================
//  The variable scope stack — the variables expressions read and write
//  (moved from View/Blade in phase R: Lang below View). Per thread, in TLS
//  (T_view_vars, VAR_* in view.inc); View/Blade's _view_reset empties it.
//
//    slot  _lang_var_find(name_ptr, name_len)        newest visible binding, or 0
//    slot  _lang_var_slot(name_ptr, name_len)        the current frame's, created
//    cell  _lang_var_make_ref(name_ptr, name_len)    D6: use (&$x)
//    void  _lang_var_bind_ref(name_ptr, name_len, cell)
//    saved _lang_view_frame_push() / _lang_view_frame_pop(saved)
//    (saved, saved_iso) _lang_view_frame_push_isolated() / _lang_view_frame_pop_isolated(…)
//    void  _lang_view_share_mark()                   View::share(): visible everywhere
// ============================================================================
.include "ingot.inc"

SECTION_TEXT
// slot _lang_var_find(name_ptr, name_len) — newest binding of the name, or 0.
// Below an isolated frame (@each, components) only shared variables show.
FN _lang_var_find
    ENTER
    mov x19, x0
    mov x20, x1
    TLDG x21, T_view_var_count
    TLA x22, T_view_vars
    TLDG x24, T_view_iso_base
    TLDG x25, T_view_shared_count
1:  cbz x21, 8f
    cmp x21, x24
    b.ne 2f
    cbz x24, 2f
    cmp x25, x24                    // jump down to the shared variables
    csel x21, x25, x24, lo
    mov x24, #0
    cbz x21, 8f
2:  sub x21, x21, #1
    mov x9, #VAR_SIZE
    madd x23, x21, x9, x22
    ldr x9, [x23, #VAR_NLEN]
    cmp x9, x20
    b.ne 1b
    ldr x0, [x23, #VAR_NAME]
    mov x1, x19
    mov x2, x20
    bl _core_mem_eq
    cbz x0, 1b
    add x0, x23, #VAR_SLOT
    ldr x9, [x0]                    // D6: bound by reference → its cell
    cmp x9, #V_REF
    b.ne 9f
    ldr x0, [x0, #SLOT_A]
9:  LEAVE
8:  mov x0, #0
    LEAVE

// slot _lang_var_slot(name_ptr, name_len) — the binding in the current frame,
// created if absent. A new binding starts as a copy of the same name from an
// outer frame (PHP passes an include its parent's variables by value), else null.
FN _lang_var_slot
    ENTER
    mov x19, x0
    mov x20, x1
    TLDG x21, T_view_var_count
    TLDG x24, T_view_frame_base
    TLA x22, T_view_vars
1:  cmp x21, x24
    b.ls 5f
    sub x21, x21, #1
    mov x9, #VAR_SIZE
    madd x23, x21, x9, x22
    ldr x9, [x23, #VAR_NLEN]
    cmp x9, x20
    b.ne 1b
    ldr x0, [x23, #VAR_NAME]
    mov x1, x19
    mov x2, x20
    bl _core_mem_eq
    cbz x0, 1b
    add x0, x23, #VAR_SLOT
    ldr x9, [x0]                    // D6: bound by reference → its cell
    cmp x9, #V_REF
    b.ne 4f
    ldr x0, [x0, #SLOT_A]
4:  LEAVE
5:  mov x0, x19                     // outer binding to copy from?
    mov x1, x20
    bl _lang_var_find
    mov x25, x0
    TLDG x21, T_view_var_count
    cmp x21, #MAX_VARS
    b.hs 9f
    mov x9, #VAR_SIZE
    madd x23, x21, x9, x22
    stp x19, x20, [x23, #VAR_NAME]
    stp xzr, xzr, [x23, #VAR_SLOT]
    str xzr, [x23, #VAR_SLOT + 16]
    cbz x25, 6f
    ldp x9, x10, [x25]
    ldr x11, [x25, #16]
    stp x9, x10, [x23, #VAR_SLOT]
    str x11, [x23, #VAR_SLOT + 16]
    cmp x9, #V_ARRAY                // a copy: neither holder owns it now
    b.ne 6f
    str xzr, [x10, #ARR_OWNER]
6:  add x21, x21, #1
    TSTG x21, T_view_var_count, x9
    add x0, x23, #VAR_SLOT
    LEAVE
9:  TLA x0, T_var_overflow
    stp xzr, xzr, [x0]
    str xzr, [x0, #16]
    LEAVE

// VAR* var_raw(name_ptr, name_len) — the current frame's own binding entry
// (not dereferenced), or 0
var_raw:
    ENTER
    mov x19, x0
    mov x20, x1
    TLDG x21, T_view_var_count
    TLDG x24, T_view_frame_base
    TLA x22, T_view_vars
1:  cmp x21, x24
    b.ls 8f
    sub x21, x21, #1
    mov x9, #VAR_SIZE
    madd x23, x21, x9, x22
    ldr x9, [x23, #VAR_NLEN]
    cmp x9, x20
    b.ne 1b
    ldr x0, [x23, #VAR_NAME]
    mov x1, x19
    mov x2, x20
    bl _core_mem_eq
    cbz x0, 1b
    mov x0, x23
    LEAVE
8:  mov x0, #0
    LEAVE

// VAR* var_raw_make(name_ptr, name_len) — var_raw, the binding created by
// _lang_var_slot first when absent; 0 when the scope stack is full
var_raw_make:
    ENTER
    mov x19, x0
    mov x20, x1
    bl var_raw
    cbnz x0, 9f
    mov x0, x19
    mov x1, x20
    bl _lang_var_slot
    mov x0, x19
    mov x1, x20
    bl var_raw
9:  LEAVE

// cell _lang_var_make_ref(name_ptr, name_len) — D6, `use (&$x)`: the current
// frame's binding of the name becomes a reference (created as null when
// absent); returns its cell, which the closure binds to the same name
FN _lang_var_make_ref
    ENTER
    bl var_raw_make
    cbz x0, 8f
    add x19, x0, #VAR_SLOT
    ldr x9, [x19]
    cmp x9, #V_REF
    b.ne 1f
    ldr x0, [x19, #SLOT_A]
    LEAVE
1:  mov x0, #SLOT_SIZE
    bl _core_arena_alloc
    cbz x0, 8f
    ldp x9, x10, [x19]
    ldr x11, [x19, #16]
    stp x9, x10, [x0]
    str x11, [x0, #16]
    cmp x9, #V_ARRAY                // the cell now owns what the binding owned
    b.ne 2f
    ldr x12, [x10, #ARR_OWNER]
    cmp x12, x19
    b.ne 2f
    str x0, [x10, #ARR_OWNER]
2:  mov x9, #V_REF
    stp x9, x0, [x19]
    str xzr, [x19, #16]
    LEAVE
8:  TLA x0, T_var_overflow          // no room: a throwaway cell
    LEAVE

// void _lang_var_bind_ref(name_ptr, name_len, cell) — D6: bind the name in the
// current frame to a reference cell
FN _lang_var_bind_ref
    ENTER
    mov x21, x2
    bl var_raw_make
    cbz x0, 9f
    mov x9, #V_REF
    stp x9, x21, [x0, #VAR_SLOT]
    str xzr, [x0, #VAR_SLOT + 16]
9:  LEAVE

// saved _lang_view_frame_push() — open a frame (include, component)
FN _lang_view_frame_push
    TLDG x0, T_view_frame_base
    TLDG x9, T_view_var_count
    TSTG x9, T_view_frame_base, x10
    ret

// void _lang_view_frame_pop(saved) — drop the frame's variables
FN _lang_view_frame_pop
    TLDG x9, T_view_frame_base
    TSTG x9, T_view_var_count, x10
    TSTG x0, T_view_frame_base, x10
    ret

// (saved, saved_iso) _lang_view_frame_push_isolated() — a frame that sees only
// the shared variables of the frames below (@each items, components)
FN _lang_view_frame_push_isolated
    TLDG x0, T_view_frame_base
    TLDG x1, T_view_iso_base
    TLDG x9, T_view_var_count
    TSTG x9, T_view_frame_base, x10
    TSTG x9, T_view_iso_base, x10
    ret

// void _lang_view_frame_pop_isolated(saved, saved_iso)
FN _lang_view_frame_pop_isolated
    TLDG x9, T_view_frame_base
    TSTG x9, T_view_var_count, x10
    TSTG x0, T_view_frame_base, x10
    TSTG x1, T_view_iso_base, x10
    ret

// void _lang_view_share_mark() — the variables bound so far are View::share()d:
// isolated frames still see them. Call after binding the shared data.
FN _lang_view_share_mark
    TLDG x9, T_view_var_count
    TSTG x9, T_view_shared_count, x10
    ret

