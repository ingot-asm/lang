// ============================================================================
//  lang/tvars.inc — per-thread state of Lang (Core): expressions, statements, the scope stack, helpers.
//  TVAR name, size[, align]: one copy per thread at context + T<name> (zero at
//  thread start). The build merges the selected modules' files, in layer
//  order, into build/<target>/tvars.inc (tools/modules.sh): scalars (no
//  align argument) first, so TLDG/TSTG reach them, then the arrays.
//  Line-start // comments and trailing /* */ comments only.
// ============================================================================
TVAR _val_exc_obj, 8             /* D6: the EXC* being thrown (valid while its class/msg are the pending error) */
TVAR _stmt_lvl, 8                /* D6: break/continue level of the pending break/continue */
TVAR _expr_skip, 8
TVAR _expr_depth, 8
TVAR _view_var_count, 8
TVAR _view_frame_base, 8
TVAR _view_shared_count, 8
TVAR _view_iso_base, 8
TVAR _h_spec, 48, 16
TVAR _h_sb, 24, 16
TVAR _h_numbuf, 96, 16
TVAR _var_overflow, 24, 16
TVAR _stmt_ret, 24, 16           /* D6: the value of the pending `return` */
TVAR _view_vars, 81920, 16
