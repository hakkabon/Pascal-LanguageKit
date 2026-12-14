program FixedArrayDemo;

type
  { Index range can include negative numbers }
  TTemperatureLog = array[-2..2] of real;

var
  Temps: TTemperatureLog;
  DayOffset: integer;
  Total: real;

begin
  Temps[-2] := 18.5;
  Temps[-1] := 19.0;
  Temps[0]  := 21.2; { Today }
  Temps[1]  := 20.8;
  Temps[2]  := 22.0;

  Total := 0.0;
  for DayOffset := -2 to 2 do
  begin
    writeln('Day ', DayOffset:2, ': ', Temps[DayOffset]:0:1, ' C');
    Total := Total + Temps[DayOffset];
  end;

  writeln('5-Day Average: ', (Total / 5.0):0:2, ' C');
end.
