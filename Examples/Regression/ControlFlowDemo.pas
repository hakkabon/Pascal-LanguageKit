 program ControlFlowDemo;

var
  i, Sum: integer;
  Grade: char;

begin
  { For loop: calculate sum of 1 to 10 }
  Sum := 0;
  for i := 1 to 10 do
    Sum := Sum + i;
  writeln('Sum 1..10 = ', Sum);

  { Repeat-Until loop: runs at least once }
  i := 5;
  repeat
    write(i, ' ');
    i := i - 1;
  until i = 0;
  writeln;

  { Case statement }
  Grade := 'B';
  case Grade of
    'A': writeln('Excellent');
    'B', 'C': writeln('Good');
    'D': writeln('Needs Improvement');
  else
    writeln('Invalid Grade');
  end;
end.
