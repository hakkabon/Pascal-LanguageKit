program DataTypesDemo;

type
  TDay = (Mon, Tue, Wed, Thu, Fri, Sat, Sun);
  TDays = set of TDay;

  TStudent = record
    ID: integer;
    Name: string[50];
    Scores: array[1..3] of real;
  end;

var
  Weekend: TDays;
  Today: TDay;
  Student: TStudent;
  Avg: real;

begin
  { Set membership check }
  Weekend := [Sat, Sun];
  Today := Sat;
  if Today in Weekend then
    writeln('It is the weekend!');

  { Record initialization }
  Student.ID := 101;
  Student.Name := 'Ada Lovelace';
  Student.Scores[1] := 95.5;
  Student.Scores[2] := 98.0;
  Student.Scores[3] := 100.0;

  Avg := (Student.Scores[1] + Student.Scores[2] + Student.Scores[3]) / 3.0;
  writeln(Student.Name, ' (ID ', Student.ID, ') Average: ', Avg:0:2);
end.
