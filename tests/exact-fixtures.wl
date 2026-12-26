(* Independent exact-panel fixtures. Keep the reference calculations and
   tripwire counters in a separate context from the code under test. *)
Begin["D0`"];

bodies = <|
    "D" -> HoldComplete[D[Sin[Global`a Global`x], Global`x]],
    "Dcos" -> HoldComplete[D[Cos[Global`a Global`x], Global`x]],
    "Dexp" -> HoldComplete[D[Exp[Global`a Global`x], Global`x]],
    "Expand" -> HoldComplete[Expand[(Global`x + Global`a)^3]],
    "Expand8" -> HoldComplete[Expand[(Global`x + Global`a)^8]],
    "Integrate" -> HoldComplete[Integrate[Sin[Global`a Global`x], Global`x]]|>;
fixture[HoldComplete[b_]] := HoldComplete[Manipulate[b, {Global`a, -10, 10, 1}]];
inputs = fixture /@ bodies;

SetAttributes[budget, HoldAllComplete];
budget[work_, seconds_:4, bytes_:134217728] := Block[{$AllowInternet = False, $Messages = {},
        WolframLanguageForJupyter`Private`$publishOutput = False},
    TimeConstrained[MemoryConstrained[BlockRandom[Quiet[Check[Catch[work, denied], "message"]]],
        bytes, "memory"], seconds, "time"]
];
held[value_] := HoldComplete[value];
encode[record_] := ExportByteArray[<|"comm_id" -> StringRepeat["0", 32], "data" -> <|
    "method" -> "update", "state" -> <|"outputs" -> {record}|>, "buffer_paths" -> {}|>|>,
    "RawJSON", "Compact" -> True];

(* Evaluate on a clean kernel before introducing any sentinel definitions. *)
reference["D", n_] := D[Sin[n Global`x], Global`x];
reference["Dcos", n_] := D[Cos[n Global`x], Global`x];
reference["Dexp", n_] := D[Exp[n Global`x], Global`x];
reference["Expand", n_] := Expand[(Global`x + n)^3];
reference["Expand8", n_] := Expand[(Global`x + n)^8];
reference["Integrate", n_] := Integrate[Sin[n Global`x], Global`x];

traps[] := (
    Global`x[t_] := (hits++; t);
    Global`x /: HoldPattern[Sin[Global`x]] := (hits++; 1);
    Global`a /: HoldPattern[Times[Global`a, Global`x]] := (hits++; 2);
    Global`x /: HoldPattern[SymbolName[Global`x]] := (hits++; "x");
    Global`a /: HoldPattern[Context[Global`a]] := (lookups++; "Global`");
    Format[Global`x, OutputForm] := (hits++; "trap");
    Global`x /: MakeBoxes[Global`x, TraditionalForm] := (hits++; "trap");
    Global`delayed := (hits++; 3);
    Null
);
positive[] := Block[{hits = 0, lookups = 0},
    Global`x[3]; Sin[Global`x]; Global`a Global`x; SymbolName[Global`x]; Context[Global`a];
    ToString[Global`x, OutputForm]; MakeBoxes[Global`x, TraditionalForm]; Global`delayed;
    {hits, lookups}
];
change[] := (Global`a = 77; Global`x := (hits++; 91); Null);
defaults[] := {DefaultValues /@ {D, Expand, Integrate, Simplify, Factor, Solve, Limit, Sum, Series},
    OwnValues[$Assumptions]};
state[] := {OwnValues[Global`a], OwnValues[Global`x], OwnValues[Global`delayed],
    DownValues[Global`x], UpValues[Global`x], UpValues[Global`a], FormatValues[Global`x], defaults[]};

End[];
