(* A scalar result or a typeset formula, never a general Wolfram formatter. *)
Begin["`Private`"];

widgetMathPlan[held_HoldComplete, parameters_List] := Module[
    {body = held, formatted, sides, letters, slots},
    widgetRequire[LeafCount[held] <= 128 && Depth[held] <= 20 && ByteCount[held] <= 16384];
    widgetRequire[1 <= Length[parameters] <= widgetMaxParameters && DuplicateFreeQ[parameters]];

    formatted = MatchQ[body, HoldComplete[(TraditionalForm | TeXForm)[_]]];
    If[formatted, body = Extract[body, {1, 1}, HoldComplete]];
    sides = Replace[body, {
        HoldComplete[Equal[l_, r_]] :> {HoldComplete[l], HoldComplete[r]},
        _ :> {body}
    }];
    letters = {HoldComplete[Global`x], HoldComplete[Global`y], HoldComplete[Global`z], HoldComplete[Global`t]};
    Scan[checkFormula[#, Join[parameters, letters]] &, sides];

    (* Only after validation introduce slots and literal display letters. A control
       named x takes precedence over the free x. No Global symbol survives. *)
    slots = Slot /@ Range[Length[parameters]];
    sides = widgetReplace[sides, parameters, slots];
    widgetRequire[AllTrue[slots, !FreeQ[sides, #] &]];
    sides = widgetReplace[sides, letters, {"x", "y", "z", "t"}];
    <|"sides" -> sides, "slots" -> slots, "formatted" -> formatted|>
];

(* Evaluate only checked scalar nodes, bottom up. Even a constant base is a
   machine real before Power sees it; its exponent stays a small integer. *)
mathUnary[HoldComplete[f : (Sin | Cos | Tan | Exp | Log | Sqrt | Abs)]] := f;
mathUnary[_] := Throw[$Failed, badWidget];
mathFinite[n_] := With[{v = N[n]}, widgetRequire[Head[v] === Real && MachineNumberQ[v]]; v];
mathScalar[HoldComplete[c : (Pi | E)]] := N[c];
mathScalar[HoldComplete[Power[x_, e_Integer]]] :=
    mathFinite[mathScalar[HoldComplete[x]]^widgetNumber[HoldComplete[e]]];
mathScalar[HoldComplete[(f : (Plus | Times))[args__]]] :=
    mathFinite[f @@ (mathScalar /@ heldArgs[HoldComplete[args]])];
mathScalar[HoldComplete[f_[x_]]] := mathFinite[mathUnary[HoldComplete[f]][mathScalar[HoldComplete[x]]]];
mathScalar[h_] := N[widgetNumber[h]];

(* Twelve significant digits, without MakeBoxes, NumberForm options or user formats. *)
mathNumber[n_, tex_] := Module[{m, k, digits, exponent = ""},
    If[n == 0, Return["0"]];
    {m, k} = MantissaExponent[Abs[N[n]]];
    digits = IntegerString[Round[10^12 m]];
    If[StringLength[digits] > 12, k++];
    digits = StringReplace[digits, "0".. ~~ EndOfString -> ""];
    If[!(-4 <= k <= 12),
        exponent = If[k < 1, "-", ""] <> IntegerString[Abs[k - 1]];
        exponent = If[tex, " \\times 10^{" <> exponent <> "}", "*^" <> exponent];
        k = 1
    ];
    If[n < 0, "-", ""] <> Which[
        k <= 0, "0." <> StringPadLeft[digits, StringLength[digits] - k, "0"],
        k >= StringLength[digits], StringPadRight[digits, k, "0"],
        True, StringInsert[digits, ".", k + 1]
    ] <> exponent
];

(* Print the held structure, not its evaluation: in particular Equal never
   turns into True/False. Precedence increases from sum to product to power. *)
mathText[HoldComplete[Pi], tex_, _] := If[tex, "\\pi", "Pi"];
mathText[HoldComplete[E], tex_, _] := If[tex, "e", "E"];
mathText[HoldComplete[c : ("x" | "y" | "z" | "t")], _, _] := c;
mathText[HoldComplete[Plus[args__]], tex_, outer_] := Module[{s},
    s = StringRiffle[mathText[#, tex, 1] & /@ heldArgs[HoldComplete[args]], " + "];
    s = StringReplace[s, " + -" -> " - "];
    If[outer > 1, "(" <> s <> ")", s]
];
mathText[HoldComplete[Times[args__]], tex_, outer_] := Module[{parts, sep = If[tex, " \\cdot ", " * "], s},
    parts = mathText[#, tex, 2] & /@ heldArgs[HoldComplete[args]];
    s = First[parts];
    If[Length[parts] > 1,
        s = If[s === "-1", "-", s <> sep] <>
            StringRiffle[If[StringStartsQ[#, "-"], "(" <> # <> ")", #] & /@ Rest[parts], sep]
    ];
    If[outer > 2, "(" <> s <> ")", s]
];
mathText[HoldComplete[Power[x_, e_Integer]], tex_, outer_] := Module[{base, power, s},
    base = mathText[HoldComplete[x], tex, 3];
    power = mathNumber[widgetNumber[HoldComplete[e]], tex];
    s = base <> "^" <> If[tex, "{" <> power <> "}", power];
    If[outer >= 3, "(" <> s <> ")", s]
];
mathText[HoldComplete[f_[x_]], tex_, _] := With[
    {op = mathUnary[HoldComplete[f]], arg = mathText[HoldComplete[x], tex, 0]},
    If[tex,
        Switch[op, Sqrt, "\\sqrt{" <> arg <> "}", Abs, "\\left|" <> arg <> "\\right|",
            _, "\\" <> ToLowerCase[SymbolName[op]] <> "(" <> arg <> ")"],
        SymbolName[op] <> "[" <> arg <> "]"
    ]
];
mathText[h_, tex_, outer_] := With[{s = mathNumber[widgetNumber[h], tex]},
    If[outer >= 3 && (StringStartsQ[s, "-"] || StringContainsQ[s, "\\times"]), "(" <> s <> ")", s]
];

widgetMath[plan_, values_] := Catch[Module[{slots, sides, scalar, plain, latex},
    widgetRequire[AssociationQ[plan] && ListQ[values]];
    slots = plan["slots"];
    widgetRequire[1 <= Length[values] <= widgetMaxParameters && slots === (Slot /@ Range[Length[values]])];
    Scan[widgetNumber[HoldComplete[#]] &, values];
    sides = plan["sides"] /. MapThread[Rule, {slots, values}];
    widgetRequire[MatchQ[sides, {HoldComplete[_]} | {HoldComplete[_], HoldComplete[_]}] && BooleanQ[plan["formatted"]]];
    If[Length[sides] == 1 && FreeQ[sides, _String],
        scalar = mathScalar[First[sides]];
        plain = mathNumber[scalar, False];
        If[!plan["formatted"], Return[<|"text/plain" -> plain|>]];
        latex = mathNumber[scalar, True],
        plain = StringRiffle[mathText[#, False, 0] & /@ sides, " == "];
        latex = StringRiffle[mathText[#, True, 0] & /@ sides, " = "]
    ];
    widgetRequire[StringLength[latex] <= 4092];
    <|"text/plain" -> plain, "text/latex" -> "$$" <> latex <> "$$"|>
], badWidget];

End[];
