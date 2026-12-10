// ============================================================================
//  D6: the PHP exception classes the engine knows: name → parent. Shared by
//  every target. `new X(...)`, `throw`, `catch (X $e)` (Lang/Expression) and
//  get_class() use it; names are fully qualified (as get_class() prints them)
//  and compare case-insensitively. Throwable (an interface) is the root.
//  Layout: EXT_NAME (cstr), EXT_PARENT (the parent's name cstr, 0 for the root).
// ============================================================================
.include "ingot.inc"

    SECTION_CSTRING
l_exc_0: .asciz "Throwable"
l_exc_1: .asciz "Exception"
l_exc_2: .asciz "Error"
l_exc_3: .asciz "ErrorException"
l_exc_4: .asciz "TypeError"
l_exc_5: .asciz "ValueError"
l_exc_6: .asciz "ArithmeticError"
l_exc_7: .asciz "DivisionByZeroError"
l_exc_8: .asciz "ArgumentCountError"
l_exc_9: .asciz "UnhandledMatchError"
l_exc_10: .asciz "JsonException"
l_exc_11: .asciz "LogicException"
l_exc_12: .asciz "BadFunctionCallException"
l_exc_13: .asciz "BadMethodCallException"
l_exc_14: .asciz "DomainException"
l_exc_15: .asciz "InvalidArgumentException"
l_exc_16: .asciz "LengthException"
l_exc_17: .asciz "OutOfRangeException"
l_exc_18: .asciz "RuntimeException"
l_exc_19: .asciz "OutOfBoundsException"
l_exc_20: .asciz "OverflowException"
l_exc_21: .asciz "RangeException"
l_exc_22: .asciz "UnderflowException"
l_exc_23: .asciz "UnexpectedValueException"
l_exc_24: .asciz "PDOException"
l_exc_25: .asciz "Illuminate\\Database\\QueryException"
l_exc_26: .asciz "Illuminate\\Database\\UniqueConstraintViolationException"
l_exc_27: .asciz "Illuminate\\Database\\DeadlockException"
l_exc_28: .asciz "Illuminate\\Database\\LostConnectionException"
l_exc_29: .asciz "Illuminate\\Database\\MultipleColumnsSelectedException"
l_exc_30: .asciz "Illuminate\\Database\\MultipleRecordsFoundException"
l_exc_31: .asciz "Illuminate\\Database\\RecordNotFoundException"
l_exc_32: .asciz "Illuminate\\Database\\RecordsNotFoundException"
l_exc_33: .asciz "Illuminate\\Database\\SQLiteDatabaseDoesNotExistException"
l_exc_34: .asciz "Illuminate\\Support\\ItemNotFoundException"
l_exc_35: .asciz "Illuminate\\Support\\MultipleItemsFoundException"

    SECTION_CONST
    .p2align 3
    .globl _lang_exc_classes
_lang_exc_classes:
    .quad l_exc_0, 0
    .quad l_exc_1, l_exc_0
    .quad l_exc_2, l_exc_0
    .quad l_exc_3, l_exc_1
    .quad l_exc_4, l_exc_2
    .quad l_exc_5, l_exc_2
    .quad l_exc_6, l_exc_2
    .quad l_exc_7, l_exc_6
    .quad l_exc_8, l_exc_4
    .quad l_exc_9, l_exc_2
    .quad l_exc_10, l_exc_1
    .quad l_exc_11, l_exc_1
    .quad l_exc_12, l_exc_11
    .quad l_exc_13, l_exc_12
    .quad l_exc_14, l_exc_11
    .quad l_exc_15, l_exc_11
    .quad l_exc_16, l_exc_11
    .quad l_exc_17, l_exc_11
    .quad l_exc_18, l_exc_1
    .quad l_exc_19, l_exc_18
    .quad l_exc_20, l_exc_18
    .quad l_exc_21, l_exc_18
    .quad l_exc_22, l_exc_18
    .quad l_exc_23, l_exc_18
    .quad l_exc_24, l_exc_18
    .quad l_exc_25, l_exc_24
    .quad l_exc_26, l_exc_25
    .quad l_exc_27, l_exc_24
    .quad l_exc_28, l_exc_11
    .quad l_exc_29, l_exc_18
    .quad l_exc_30, l_exc_18
    .quad l_exc_31, l_exc_18
    .quad l_exc_32, l_exc_18
    .quad l_exc_33, l_exc_15
    .quad l_exc_34, l_exc_18
    .quad l_exc_35, l_exc_18
    .quad 0, 0
    SECTION_TEXT
