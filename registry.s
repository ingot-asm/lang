// ============================================================================
//  Lang's registrations (include/registry.inc): the generic PHP functions an
//  expression may call (handlers in Helpers.<arch>.s; lookup is
//  case-insensitive, as PHP's is), and the builtin classes Lang owns —
//  closures and exceptions. Other modules register their own helpers:
//  Support (collect, Collection::*), Database (DB::*), Translation (__,
//  trans, trans_choice, app), Auth (auth), Session/Bridge/View (csrf_*, old,
//  session, method_field).
// ============================================================================
.include "ingot.inc"

// types
HELPER "count", _bf_count
HELPER "sizeof", _bf_count
HELPER "is_null", _bf_is_null
HELPER "is_object", _bf_is_object
HELPER "is_callable", _bf_is_callable
HELPER "get_class", _bf_get_class
HELPER "is_array", _bf_is_array
HELPER "is_string", _bf_is_string
HELPER "is_int", _bf_is_int
HELPER "is_integer", _bf_is_int
HELPER "is_bool", _bf_is_bool
HELPER "is_numeric", _bf_is_numeric
HELPER "intval", _bf_intval
HELPER "strval", _bf_strval
HELPER "boolval", _bf_boolval

// arrays
HELPER "in_array", _bf_in_array
HELPER "array_key_exists", _bf_array_key_exists
HELPER "array_keys", _bf_array_keys
HELPER "array_values", _bf_array_values
HELPER "array_merge", _bf_array_merge
HELPER "array_map", _bf_array_map
HELPER "array_slice", _bf_array_slice
HELPER "array_reverse", _bf_array_reverse
HELPER "array_filter", _bf_array_filter
HELPER "array_key_first", _bf_array_key_first
HELPER "array_key_last", _bf_array_key_last
HELPER "array_sum", _bf_array_sum
HELPER "range", _bf_range
HELPER "implode", _bf_implode
HELPER "join", _bf_implode
HELPER "explode", _bf_explode

// strings
HELPER "strtoupper", _bf_strtoupper
HELPER "strtolower", _bf_strtolower
HELPER "ucfirst", _bf_ucfirst
HELPER "lcfirst", _bf_lcfirst
HELPER "ucwords", _bf_ucwords
HELPER "trim", _bf_trim
HELPER "ltrim", _bf_ltrim
HELPER "rtrim", _bf_rtrim
HELPER "str_repeat", _bf_str_repeat
HELPER "strlen", _bf_strlen
HELPER "substr", _bf_substr
HELPER "str_contains", _bf_str_contains
HELPER "str_starts_with", _bf_str_starts_with
HELPER "str_ends_with", _bf_str_ends_with
HELPER "str_replace", _bf_str_replace
HELPER "nl2br", _bf_nl2br
HELPER "e", _bf_e
HELPER "htmlspecialchars", _bf_htmlspecialchars
HELPER "json_encode", _bf_json_encode
HELPER "number_format", _bf_number_format
HELPER "max", _bf_max
HELPER "min", _bf_min
HELPER "abs", _bf_abs
HELPER "floatval", _bf_floatval
HELPER "doubleval", _bf_floatval
HELPER "is_float", _bf_is_float
HELPER "is_double", _bf_is_float
HELPER "round", _bf_round
HELPER "floor", _bf_floor
HELPER "ceil", _bf_ceil
HELPER "fmod", _bf_fmod
HELPER "fdiv", _bf_fdiv
HELPER "intdiv", _bf_intdiv
HELPER "pi", _bf_pi
HELPER "sqrt", _bf_sqrt
HELPER "pow", _bf_pow
HELPER "exp", _bf_exp
HELPER "expm1", _bf_expm1
HELPER "log", _bf_log
HELPER "log10", _bf_log10
HELPER "log1p", _bf_log1p
HELPER "sin", _bf_sin
HELPER "cos", _bf_cos
HELPER "tan", _bf_tan
HELPER "asin", _bf_asin
HELPER "acos", _bf_acos
HELPER "atan", _bf_atan
HELPER "atan2", _bf_atan2
HELPER "sinh", _bf_sinh
HELPER "cosh", _bf_cosh
HELPER "tanh", _bf_tanh
HELPER "asinh", _bf_asinh
HELPER "acosh", _bf_acosh
HELPER "atanh", _bf_atanh
HELPER "hypot", _bf_hypot
HELPER "deg2rad", _bf_deg2rad
HELPER "rad2deg", _bf_rad2deg
HELPER "is_finite", _bf_is_finite
HELPER "is_infinite", _bf_is_infinite
HELPER "is_nan", _bf_is_nan
HELPER "sprintf", _bf_sprintf
HELPER "str_pad", _bf_str_pad
HELPER "strrev", _bf_strrev

// Illuminate\Support\Str
HELPER "Str::limit", _bf_str_limit
HELPER "Str::upper", _bf_strtoupper
HELPER "Str::lower", _bf_strtolower
HELPER "Str::title", _bf_str_title
HELPER "Str::slug", _bf_str_slug
HELPER "Str::plural", _bf_str_plural
HELPER "Str::length", _bf_str_length
HELPER "Str::contains", _bf_str_s_contains
HELPER "Str::startsWith", _bf_str_s_starts_with
HELPER "Str::endsWith", _bf_str_s_ends_with
HELPER "Str::ucfirst", _bf_ucfirst

// Support/Json.<arch>.s
HELPER "json_decode", _fn_json_decode

// --- builtin classes ---------------------------------------------------------
SECTION_CSTRING
l_cls_closure: .asciz "Closure"

OBJ_CLASS OBJ_CLOSURE, l_cls_closure, invoke=_closure_call  /* D5: fn(...) => expr */
OBJ_CLASS OBJ_EXCEPTION, nameof=_exc_class_name             /* D6: catch ($e), new Exception(...) */
METHOD OBJ_EXCEPTION, "getMessage", _exm_get_message
METHOD OBJ_EXCEPTION, "getCode", _exm_get_code
METHOD OBJ_EXCEPTION, "getPrevious", _exm_get_previous
