program SubroutinesDemo;

{ Procedure with pass-by-reference (var) }
procedure Swap(var A, B: integer);
var
  Temp: integer;
begin
  Temp := A;
  A := B;
  B := Temp;
end;

{ Function returning a value }
function Factorial(N: integer): longint;
var
  i: integer;
  Res: longint;
begin
  Res := 1;
  for i := 2 to N do
    Res := Res * i;
  Factorial := Res; { Assign return value to function name (or Result in modern modes) }
end;

var
  X, Y: integer;

begin
  X := 10;
  Y := 25;
  Swap(X, Y);
  writeln('After swap: X = ', X, ', Y = ', Y);
  writeln('5! = ', Factorial(5));
end.
