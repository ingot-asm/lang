<?php
// D5: arrow functions — parameters, defaults, type hints, by-value capture,
// nesting, calling a value, array_map, ArgumentCountError.
(fn ($x) => $x * 2)(21);
(fn ($a, $b = 10) => $a + $b)(1);
(fn ($a, $b = 10) => $a + $b)(1, 2);
(fn (int $x, ?string $s = null): int => $x + 1)(1);
(fn () => 'none')();
[$y = 3, (fn ($x) => $x + $y)(1)];
[$y = 2, $f = fn () => $y, $y = 9, $f()];
[$f = fn ($x) => fn ($z) => $x . $z, $f('a')('b')];
[$s = 'w', (fn () => "x{$s}y $s")()];
fn () => 1;
true ? 7 : (fn () => nosuch())();
array_map(fn ($x) => $x * 2, [1, 2, 'a' => 3]);
array_map('strtoupper', ['a', 'b']);
array_map(null, [1, 2]);
array_map(fn ($r) => $r * 10, range(1, 3));
[$m = 5, array_map(fn ($v) => $v + $m, [1, 2])];
(fn ($x) => $x / 0)(1);
