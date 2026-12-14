/// Stable compact-Pascal examples shared by parser engines, editors, grammar
/// tools, and mutation campaigns. The corpus deliberately exercises mixed-case
/// reserved words because Pascal source is case-insensitive.
public enum PascalConformanceCorpus {
    public static let accepted: [String] = [
        "program Empty; begin end.",
        "PROGRAM Count(input, output); VAR x: integer; BEGIN x := 1 END.",
        "program Demo; const limit = 10; type index = 1..10; var i: index; begin for i := 1 to limit do i := i + 1 end.",
        "program Procedures; procedure hello; begin end; begin hello end.",
        "program Text; const greeting = 'Hello'; begin { retained comment } end.",
        "program Arrays; type vector = array[1..10] of integer; var v: vector; begin v[1] := 2 end.",
        scopedTooling,
        emptyParameters,
        "program Legacy; var x: integer; procedure Tick; begin end; function Answer: integer; begin Answer := 42 end; begin Tick; Tick(); x := Answer; x := Answer() end.",
        "program HigherOrder; procedure Outer(procedure Callback(); function Value(): integer); begin Callback() end; begin end.",
        "program Strings; var name: string[50]; begin writeln(name:10) end.",
        "program Bounds; var a: array[-2..2] of real; begin a[-2] := 18.5; writeln(a[-2]:0:1) end.",
        "program Cases; var grade: char; begin case grade of 'A', 'B': writeln('Good'); else writeln('Other'); end end.",
    ]

    /// A small end-to-end tooling example: a shadowed variable, captured outer
    /// parameter, nested routine, sibling routine, and file-level use.
    public static let scopedTooling =
        "program Scopes; var count: integer; "
        + "procedure Outer(value: integer); var count: integer; "
        + "procedure Inner(delta: integer); begin count := count + delta end; "
        + "begin count := value; Inner(value); count := 3 end; "
        + "procedure Sibling; begin count := 1 end; "
        + "begin count := 2; Outer(count); Sibling end."

    /// Empty parentheses are supported in both declarations and calls. This
    /// exercises syntax and tooling, not argument-count or result-type checking.
    public static let emptyParameters =
        "program EmptyParameters; var x: integer; "
        + "procedure Tick(); begin end; "
        + "function Answer(): integer; begin Answer := 42 end; "
        + "begin Tick(); x := Answer() end."

    public static let rejected: [String] = [
        "program MissingSemicolon begin end.",
        "program MissingEnd; begin",
        "program MissingExpression; var x: integer; begin x := end.",
        "program InvalidCharacter; begin @ end.",
        "program BadCall; procedure Tick(); begin end; begin Tick(,) end.",
        "program BadFormals; procedure Tick(x: integer;); begin end; begin end.",
    ]

    public static let mutationSeeds: [String] = [
        accepted[1],
        accepted[2],
        accepted[5],
    ]
}
