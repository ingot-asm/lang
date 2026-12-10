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
HELPER "count", _lang_bf_count
HELPER "sizeof", _lang_bf_count
HELPER "is_null", _lang_bf_is_null
HELPER "is_object", _lang_bf_is_object
HELPER "is_callable", _lang_bf_is_callable
HELPER "get_class", _lang_bf_get_class
HELPER "is_array", _lang_bf_is_array
HELPER "is_string", _lang_bf_is_string
HELPER "is_int", _lang_bf_is_int
HELPER "is_integer", _lang_bf_is_int
HELPER "is_bool", _lang_bf_is_bool
HELPER "is_numeric", _lang_bf_is_numeric
HELPER "intval", _lang_bf_intval
HELPER "strval", _lang_bf_strval
HELPER "boolval", _lang_bf_boolval

// arrays
HELPER "in_array", _lang_bf_in_array
HELPER "array_key_exists", _lang_bf_array_key_exists
HELPER "array_keys", _lang_bf_array_keys
HELPER "array_values", _lang_bf_array_values
HELPER "array_merge", _lang_bf_array_merge
HELPER "array_map", _lang_bf_array_map
HELPER "array_slice", _lang_bf_array_slice
HELPER "array_reverse", _lang_bf_array_reverse
HELPER "array_filter", _lang_bf_array_filter
HELPER "array_key_first", _lang_bf_array_key_first
HELPER "array_key_last", _lang_bf_array_key_last
HELPER "array_sum", _lang_bf_array_sum
HELPER "range", _lang_bf_range
HELPER "implode", _lang_bf_implode
HELPER "join", _lang_bf_implode
HELPER "explode", _lang_bf_explode

// strings
HELPER "strtoupper", _lang_bf_strtoupper
HELPER "strtolower", _lang_bf_strtolower
HELPER "ucfirst", _lang_bf_ucfirst
HELPER "lcfirst", _lang_bf_lcfirst
HELPER "ucwords", _lang_bf_ucwords
HELPER "trim", _lang_bf_trim
HELPER "ltrim", _lang_bf_ltrim
HELPER "rtrim", _lang_bf_rtrim
HELPER "str_repeat", _lang_bf_str_repeat
HELPER "strlen", _lang_bf_strlen
HELPER "substr", _lang_bf_substr
HELPER "str_contains", _lang_bf_str_contains
HELPER "str_starts_with", _lang_bf_str_starts_with
HELPER "str_ends_with", _lang_bf_str_ends_with
HELPER "str_replace", _lang_bf_str_replace
HELPER "nl2br", _lang_bf_nl2br
HELPER "e", _lang_bf_e
HELPER "htmlspecialchars", _lang_bf_htmlspecialchars
HELPER "json_encode", _lang_bf_json_encode
HELPER "number_format", _lang_bf_number_format
HELPER "max", _lang_bf_max
HELPER "min", _lang_bf_min
HELPER "abs", _lang_bf_abs
HELPER "floatval", _lang_bf_floatval
HELPER "doubleval", _lang_bf_floatval
HELPER "is_float", _lang_bf_is_float
HELPER "is_double", _lang_bf_is_float
HELPER "round", _lang_bf_round
HELPER "floor", _lang_bf_floor
HELPER "ceil", _lang_bf_ceil
HELPER "fmod", _lang_bf_fmod
HELPER "fdiv", _lang_bf_fdiv
HELPER "intdiv", _lang_bf_intdiv
HELPER "pi", _lang_bf_pi
HELPER "sqrt", _lang_bf_sqrt
HELPER "pow", _lang_bf_pow
HELPER "exp", _lang_bf_exp
HELPER "expm1", _lang_bf_expm1
HELPER "log", _lang_bf_log
HELPER "log10", _lang_bf_log10
HELPER "log1p", _lang_bf_log1p
HELPER "sin", _lang_bf_sin
HELPER "cos", _lang_bf_cos
HELPER "tan", _lang_bf_tan
HELPER "asin", _lang_bf_asin
HELPER "acos", _lang_bf_acos
HELPER "atan", _lang_bf_atan
HELPER "atan2", _lang_bf_atan2
HELPER "sinh", _lang_bf_sinh
HELPER "cosh", _lang_bf_cosh
HELPER "tanh", _lang_bf_tanh
HELPER "asinh", _lang_bf_asinh
HELPER "acosh", _lang_bf_acosh
HELPER "atanh", _lang_bf_atanh
HELPER "hypot", _lang_bf_hypot
HELPER "deg2rad", _lang_bf_deg2rad
HELPER "rad2deg", _lang_bf_rad2deg
HELPER "is_finite", _lang_bf_is_finite
HELPER "is_infinite", _lang_bf_is_infinite
HELPER "is_nan", _lang_bf_is_nan
HELPER "sprintf", _lang_bf_sprintf
HELPER "str_pad", _lang_bf_str_pad
HELPER "strrev", _lang_bf_strrev

// Illuminate\Support\Str
HELPER "Str::limit", _lang_bf_str_limit
HELPER "Str::upper", _lang_bf_strtoupper
HELPER "Str::lower", _lang_bf_strtolower
HELPER "Str::title", _lang_bf_str_title
HELPER "Str::slug", _lang_bf_str_slug
HELPER "Str::plural", _lang_bf_str_plural
HELPER "Str::length", _lang_bf_str_length
HELPER "Str::contains", _lang_bf_str_s_contains
HELPER "Str::startsWith", _lang_bf_str_s_starts_with
HELPER "Str::endsWith", _lang_bf_str_s_ends_with
HELPER "Str::ucfirst", _lang_bf_ucfirst

// Support/Json.<arch>.s
HELPER "json_decode", _core_fn_json_decode

// --- builtin classes ---------------------------------------------------------
SECTION_CSTRING
l_cls_closure: .asciz "Closure"

OBJ_CLASS OBJ_CLOSURE, l_cls_closure, invoke=_lang_closure_call  /* D5: fn(...) => expr */
OBJ_CLASS OBJ_EXCEPTION, nameof=_lang_exc_class_name             /* D6: catch ($e), new Exception(...) */
METHOD OBJ_EXCEPTION, "getMessage", _lang_exm_get_message
METHOD OBJ_EXCEPTION, "getCode", _lang_exm_get_code
METHOD OBJ_EXCEPTION, "getPrevious", _lang_exm_get_previous
