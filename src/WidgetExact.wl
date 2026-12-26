(* Exact panels. Notebook syntax only selects a closed template;
   no expression, function or symbol from it is stored in the callback plan. *)
Begin["WolframLanguageForJupyter`Private`"];

exactBodies = <|
    "sin" -> HoldComplete[D[Sin[Global`a Global`x], Global`x]],
    "cos" -> HoldComplete[D[Cos[Global`a Global`x], Global`x]],
    "exp" -> HoldComplete[D[Exp[Global`a Global`x], Global`x]],
    "cube" -> HoldComplete[Expand[(Global`x + Global`a)^3]],
    "eighth" -> HoldComplete[Expand[(Global`x + Global`a)^8]],
    "integral" -> HoldComplete[Integrate[Sin[Global`a Global`x], Global`x]],
    "sineColumn" -> HoldComplete[Column[{D[Sin[Global`a Global`x], Global`x],
        Integrate[Sin[Global`a Global`x], Global`x], Plot[Sin[Global`a Global`x], {Global`x, 0, 2 Pi}]}]],
    "cubicColumn" -> HoldComplete[Column[{Global`a^2, Expand[(Global`x + Global`a)^3],
        Plot[(Global`x + Global`a)^3, {Global`x, -5, 5}]}]]|>;

(* Inspect held option tables, never Options: even an immediate option's
   symbol may have acquired a delayed definition since SetOptions. *)
exactDefaults[] := {DefaultValues /@ {D, Expand, Integrate, Simplify, Factor, Solve, Limit, Sum, Series},
    OwnValues[$Assumptions]};
initialExactDefaults = exactDefaults[];
exactClean[] := MemberQ[Attributes[System`Private`HasAnyEvaluationsQ], HoldAllComplete] &&
    System`Private`HasAnyEvaluationsQ[exactX] === False && Attributes[exactX] === {} &&
    exactDefaults[] === initialExactDefaults;

(* Specializing a generic primitive at zero is not equivalent to integrating
   the specialized function. Only positive exact grids may reach Integrate. *)
exactMinimum["integral" | "sineColumn"] := 1;
exactMinimum[_] := -10;
exactEnvironment[tag_] := exactClean[] && (!MemberQ[{"sineColumn", "cubicColumn"}, tag] ||
    widgetPlotDefaults[] === initialWidgetPlotDefaults);

exactPlan[HoldComplete[Manipulate[body_, {Global`a, min_, max_, 1}]]] := Module[
    {held = HoldComplete[body], tag, lo, hi},
    tag = SelectFirst[Keys[exactBodies], exactBodies[#] === held &];
    widgetRequire[StringQ[tag]];
    {lo, hi} = widgetNumber /@ {HoldComplete[min], HoldComplete[max]};
    widgetRequire[IntegerQ[lo] && IntegerQ[hi] && exactMinimum[tag] <= lo < hi <= 10 && exactEnvironment[tag]];
    <|"exact" -> tag, "min" -> lo, "max" -> hi, "manual" -> False,
      "controls" -> {widgetSlider["a", lo, lo, hi, 1, False]}|>
];
exactPlan[_] := Throw[$Failed, badWidget];

(* Bind the exact value before calling the Engine. The second member is an
   independent postcondition, not a substitute answer if computation fails. *)
exactPair["sin", n_] := {D[Sin[n exactX], exactX], n Cos[n exactX]};
exactPair["cos", n_] := {D[Cos[n exactX], exactX], -n Sin[n exactX]};
exactPair["exp", n_] := {D[Exp[n exactX], exactX], n Exp[n exactX]};
exactPair["integral", n_Integer] /; 1 <= n <= 10 := {Integrate[Sin[n exactX], exactX], -Cos[n exactX]/n};
exactPair["square", n_] := {n^2, n n};
exactPair[tag : ("cube" | "eighth"), n_] := With[{m = If[tag === "cube", 3, 8]},
    {Expand[(exactX + n)^m],
     exactX^m + Total[Table[Binomial[m, i] exactX^i n^(m - i), {i, 0, m - 1}]]}
];
exactPair[_, _] := Throw[$Failed, badWidget];

exactAnswer[tag_, n_] := Module[{answer, expected},
    {answer, expected} = exactPair[tag, n];
    widgetRequire[answer === expected];
    With[{result = answer}, HoldComplete[result]]
];
exactResult[plan_, {n_Integer}] := With[{tag = plan["exact"]},
    widgetRequire[IntegerQ[n] && exactMinimum[tag] <= plan["min"] <= n <= plan["max"] <= 10 && exactEnvironment[tag]];
    Switch[tag,
        "sineColumn", {exactAnswer["sin", n], exactAnswer["integral", n]},
        "cubicColumn", {exactAnswer["square", n], exactAnswer["cube", n]},
        _, exactAnswer[tag, n]
    ]
];
exactResult[_, _] := Throw[$Failed, badWidget];

(* Only canonical terms from the identities above. No OutputForm,
   machine conversion or notebook formatting rules. *)
exactPlain[HoldComplete[n : Except[Integer[___], _Integer]]] := (
    widgetRequire[Abs[n] <= 10^9]; If[n < 0, "-", ""] <> IntegerString[Abs[n]]
);
exactPlain[HoldComplete[exactX]] := "x";
exactPlain[HoldComplete[Power[exactX, n : (2 | 3 | 4 | 5 | 6 | 7 | 8)]]] := "x^" <> IntegerString[n];
exactPlain[HoldComplete[Power[E, arg_]]] := "Exp[" <> exactPlain[HoldComplete[arg]] <> "]";
exactPlain[HoldComplete[Sin[arg_]]] := "Sin[" <> exactPlain[HoldComplete[arg]] <> "]";
exactPlain[HoldComplete[Cos[arg_]]] := "Cos[" <> exactPlain[HoldComplete[arg]] <> "]";
exactPlain[HoldComplete[Times[q_Rational, Cos[arg_]]]] /; AtomQ[Unevaluated[q]] := (
    widgetRequire[Numerator[q] == -1 && 2 <= Denominator[q] <= 10];
    "-Cos[" <> exactPlain[HoldComplete[arg]] <> "]/" <> IntegerString[Denominator[q]]
);
exactPlain[HoldComplete[Times[-1, arg_]]] := "-" <> exactPlain[HoldComplete[arg]];
exactPlain[HoldComplete[Times[args__]]] := StringRiffle[exactPlain /@ heldArgs[HoldComplete[args]], " "];
exactPlain[HoldComplete[Plus[args__]]] := StringReplace[
    StringRiffle[exactPlain /@ heldArgs[HoldComplete[args]], " + "], " + -" -> " - "];
exactPlain[_] := Throw[$Failed, badWidget];

exactBundle[h_HoldComplete] := Module[{plain, tex},
    widgetRequire[LeafCount[h] <= 128 && Depth[h] <= 20 && ByteCount[h] <= 16384];
    plain = exactPlain[h];
    tex = WolframLanguageForJupyter`Private`Math`widgetBundle[h];
    widgetRequire[StringLength[plain] <= 1024 && StringQ[tex["text/latex"]] && StringLength[tex["text/latex"]] <= 1024];
    Append[tex, "text/plain" -> plain]
];

(* Never render a notebook Column or its children. The entire frame shares
   one checked snapshot, one outer budget and one commit to the Output. *)
exactFrame[plan_, values_] := Module[{answers = exactResult[plan, values], n, first, second, plot,
        digits, function, lines, summary, html, records},
    If[!ListQ[answers], Return[widgetFrame[exactBundle[answers]]]];
    n = First[values];
    {first, second} = exactBundle /@ answers;
    digits = IntegerString[Abs[n]];
    Switch[plan["exact"],
        "sineColumn",
            plot = fixedWidgetPlot[Sin[#2 #1] &, {0, N[2 Pi]}, {n}];
            function = If[n == 1, "Sin[x]", "Sin[" <> digits <> " x]"];
            lines = {"Derivative: " <> first["text/plain"], "Antiderivative: " <> second["text/plain"],
                "Plot: " <> function <> ", x in [0, 2 Pi]"},
        "cubicColumn",
            plot = fixedWidgetPlot[(#1 + #2)^3 &, {-5, 5}, {n}];
            function = If[n == 0, "x^3", "(x " <> If[n < 0, "- ", "+ "] <> digits <> ")^3"];
            lines = {"a^2: " <> first["text/plain"], "Expansion: " <> second["text/plain"],
                "Plot: " <> function <> ", x in [-5, 5]"},
        _, Throw[$Failed, badWidget]
    ];
    records = widgetDisplay /@ {first, second, plot};
    widgetRequire[ByteCount[records] <= 8 2^20];
    summary = StringRiffle[Prepend[lines, "a = " <> If[n < 0, "-", ""] <> digits], "\n"];
    (* Pandoc's HTML writer otherwise selects the widget-view JSON over plain text. *)
    html = "<pre>" <> StringReplace[summary, {"&" -> "&amp;", "<" -> "&lt;", ">" -> "&gt;"}] <> "</pre>";
    <|"static" -> <|"text/plain" -> summary, "text/html" -> html|>, "outputs" -> records|>
];

End[];
