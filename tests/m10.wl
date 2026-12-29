(* Load exact-fixtures.wl first for the ordinary Engine references, tripwires
   and compact Output JSON envelope. *)
Begin["M10`"];

sample[tag_, n_] := Module[{h = D0`inputs[tag], plan, answer, data, bytes, times, ordinary, automatic, parity},
    If[tag === "Integrate", h = HoldComplete[Manipulate[Integrate[Sin[Global`a Global`x], Global`x],
        {Global`a, 1, 10, 1}]]];
    times = {
        First[AbsoluteTiming[plan = WolframLanguageForJupyter`widgetPlan[h];]],
        First[AbsoluteTiming[answer = WolframLanguageForJupyter`Private`exactResult[plan, {n}];]],
        First[AbsoluteTiming[data = WolframLanguageForJupyter`Private`exactBundle[answer];]],
        First[AbsoluteTiming[bytes = D0`encode[WolframLanguageForJupyter`Private`widgetDisplay[data]];]]
    };
    (* Only on a clean Global`x, outside the measured phases. *)
    ordinary = D0`held[D0`reference[tag, n]];
    automatic = WolframLanguageForJupyter`Private`Math`bundle[ordinary];
    parity = If[ordinary === HoldComplete[0],
        automatic === <||> && data["text/latex"] === "$$0$$",
        StringQ[automatic["text/latex"]] && automatic["text/latex"] === data["text/latex"]];
    ordinary = ordinary /. HoldPattern[Global`x] -> WolframLanguageForJupyter`Private`exactX;
    {n, answer === ordinary, LeafCount[answer], ByteCount[answer], Length[bytes], 10^6 times, parity}
];
measure[tag_] := D0`budget[sample[tag, #] & /@ Prepend[Range[If[tag === "Integrate", 1, -10], 10], 3]];

traps[] := (
    D0`traps[];
    Global`a /: HoldPattern[AtomQ[Global`a]] := (D0`lookups++; True);
    Global`a /: HoldPattern[SymbolName[Global`a]] := (D0`lookups++; "a");
    Global`x /: HoldPattern[Context[Global`x]] := (D0`lookups++; "Global`");
    Global`a /: HoldPattern[{Global`a, ___}] := (D0`hits++; {});
    Global`a /: HoldPattern[Manipulate[Global`a, ___]] := (D0`hits++; 42);
    prior = D0`state[];
);
positive[] := Block[{D0`hits = 0, D0`lookups = 0},
    AtomQ[Global`a]; SymbolName[Global`a]; Context[Global`x];
    {Global`a, 1, 3, 1}; Manipulate[Global`a, {Global`a, 1, 3, 1}];
    {D0`hits, D0`lookups}
];
change[] := (D0`change[]; prior = D0`state[];);
status[] := {prior === D0`state[], D0`hits, D0`lookups};

(* Test-only faults at the trusted computation boundary, not new input syntax. *)
faults[] := (
    WolframLanguageForJupyter`Private`exactPair["sin", 4] := {4, 5};
    WolframLanguageForJupyter`Private`exactPair["sin", 5] := (1/0; {5, 5});
    WolframLanguageForJupyter`Private`exactPair["sin", 6] := (Pause[5]; {6, 6});
    WolframLanguageForJupyter`Private`exactPair["sin", 7] := (Pause[2]; {7, 7});
);

(* Exercise late failures and interrupts without introducing any notebook
   callbacks into the accepted grammar. Install only in the E test session. *)
columnFaults[] := (
    WolframLanguageForJupyter`Private`exactPair["integral", 5] := {0, 1};
    WolframLanguageForJupyter`Private`exactPair["integral", 6] := (phase = 6; Pause[2]; {0, 1});
    WolframLanguageForJupyter`Private`widgetPlot[p_Association, {7}] := $Failed;
    WolframLanguageForJupyter`Private`widgetPlot[p_Association, {8}] := (phase = 8; Pause[2]; $Failed);
    (* Only the checked second answer at 9 loses its LaTeX alternative. *)
    formatFailures = 0;
    With[{h = D0`held[-Cos[9 WolframLanguageForJupyter`Private`exactX]/9]},
        WolframLanguageForJupyter`Private`Math`widgetBundle[h] := (formatFailures++; <||>)];
);

End[];
