(* A display-only subset of evaluated mathematics. Keep every subtree held,
   including the bodies and iterators of unfinished calculus operations. *)
Begin["WolframLanguageForJupyter`Private`Math`"];

reject[] := Throw[<||>, unsupported];
require[test_] := If[!TrueQ[test], reject[]];
args[h_HoldComplete] := Table[Extract[h, {i}, HoldComplete], {i, Length[h]}];
items[HoldComplete[{a___}]] := args[HoldComplete[a]];
items[_] := reject[];

bundle[h_HoldComplete] := If[MatchQ[h, HoldComplete[_Integer | _Real | _String | _Association | _Short | _Hold | _HoldForm | _HoldComplete]] ||
    (MatchQ[h, HoldComplete[_Symbol]] && !KeyExistsQ[constants, h]), <||>,
    TimeConstrained[format[h], 1, <||>]
];

(* A computed widget answer has already passed its operation-specific check.
   Render even integer zero and map exactly one private letter, only here. *)
widgetBundle[h_HoldComplete] := Block[{constants = Append[constants,
        HoldComplete[WolframLanguageForJupyter`Private`exactX] -> "x"]},
    TimeConstrained[format[h], 1, <||>]
];

format[h_] := Catch[Module[{s},
    require[LeafCount[h] <= 512 && Depth[h] <= 24 && ByteCount[h] <= 65536];
    s = display[h];
    (* ASCII only, including the four display delimiters in the client budget. *)
    require[StringQ[s] && 0 < StringLength[s] <= 4092];
    <|"text/latex" -> "$$" <> s <> "$$"|>
], unsupported];

constants = <|HoldComplete[Pi] -> "\\pi", HoldComplete[E] -> "\\mathrm{e}",
    HoldComplete[GoldenRatio] -> "\\mathrm{GoldenRatio}", HoldComplete[EulerGamma] -> "\\mathrm{EulerGamma}"|>;
greek = <|"α" -> "alpha", "β" -> "beta", "γ" -> "gamma", "δ" -> "delta", "ε" -> "epsilon",
    "ζ" -> "zeta", "η" -> "eta", "θ" -> "theta", "ι" -> "iota", "κ" -> "kappa", "λ" -> "lambda",
    "μ" -> "mu", "ν" -> "nu", "ξ" -> "xi", "ρ" -> "rho", "σ" -> "sigma", "τ" -> "tau",
    "υ" -> "upsilon", "φ" -> "phi", "χ" -> "chi", "ψ" -> "psi", "ω" -> "omega"|>;

(* _Symbol also matches Symbol[code]. Even Context and UpValues can dispatch
   upvalues. Check with Engine 15's HoldAllComplete probe first; it doesn't
   count Format or MakeBoxes rules, which need a separate held check. *)
canInspect = MemberQ[Attributes[System`Private`HasAnyEvaluationsQ], HoldAllComplete];
identifier[HoldComplete[s : Except[Symbol[___], _Symbol]]] := Module[{id},
    require[canInspect && System`Private`HasAnyEvaluationsQ[s] === False &&
        Context[Unevaluated[s]] === "Global`" && Attributes[s] === {} && FormatValues[s] === {}];
    id = SymbolName[Unevaluated[s]];
    If[KeyExistsQ[greek, id], Return["\\" <> greek[id]]];
    require[1 <= StringLength[id] <= 16 && StringMatchQ[id, RegularExpression["[A-Za-z][A-Za-z0-9]*"]]];
    If[StringLength[id] == 1, id, "\\mathit{" <> id <> "}"]
];
identifier[_] := reject[];

integer[n_] := (require[IntegerLength[n] <= 100]; If[n < 0, "-", ""] <> IntegerString[Abs[n]]);
(* SameQ tolerates a last-bit difference for machine reals. Compare the
   actual binary digits before presenting rounded decimal matrix entries. *)
real[n_] := Module[{digits, k, s},
    require[MachineNumberQ[n]];
    If[n == 0, Return["0.0"]];
    {digits, k} = RealDigits[Abs[n]];
    require[-6 <= k <= 16 && RealDigits[N[FromDigits[{digits, k}]], 2, 53] === RealDigits[Abs[n], 2, 53]];
    s = StringTrim[IntegerString[FromDigits[digits]], "0"..];
    If[n < 0, "-", ""] <> Which[
        k <= 0, "0." <> StringRepeat["0", -k] <> s,
        (* Don't make a machine coefficient look like an exact integer. *)
        k >= StringLength[s], StringPadRight[s, k, "0"] <> ".0",
        True, StringInsert[s, ".", k + 1]
    ]
];

wrap[s_, needed_] := If[needed, "\\left(" <> s <> "\\right)", s];
frac[a_, b_] := "\\frac{" <> a <> "}{" <> b <> "}";

(* Precedence: sum 1, product 2, power 3. Unwrap only genuine numeric atoms,
   never e.g. Integer[code] or Rational[code, 2] in an inactive expression. *)
tex[HoldComplete[n_Integer], outer_] /; AtomQ[Unevaluated[n]] := wrap[integer[n], n < 0 && outer >= 3];
tex[HoldComplete[n_Real], outer_] /; AtomQ[Unevaluated[n]] := wrap[real[n], n < 0 && outer >= 3];
tex[h : HoldComplete[_Symbol], _] := Lookup[constants, h, identifier[h]];
tex[HoldComplete[z_Complex], outer_] /; AtomQ[Unevaluated[z]] := Module[
    {a = Re[z], b = Im[z], im, prefix},
    im = If[Abs[b] === 1, "", With[{c = Abs[b]}, tex[HoldComplete[c], 2]] <> "\\,"] <> "\\mathrm{i}";
    If[a === 0, Return[wrap[If[b < 0, "-", ""] <> im, outer >= 3 && b =!= 1]]];
    prefix = With[{r = a}, tex[HoldComplete[r], 1]];
    wrap[prefix <> If[b < 0, " - ", " + "] <> im, outer > 1]
];
tex[HoldComplete[DirectedInfinity[1]], _] := "\\infty";
tex[HoldComplete[DirectedInfinity[-1]], outer_] := wrap["-\\infty", outer >= 3];
sumTerms[terms_, outer_] := wrap[First[terms] <> StringJoin[
    If[StringStartsQ[#, "-"], " - " <> StringDrop[#, 1], " + " <> #] & /@ Rest[terms]], outer > 1];
tex[HoldComplete[Plus[a__]], outer_] := sumTerms[tex[#, 1] & /@ args[HoldComplete[a]], outer];

(* Wolfram stores division as a rational coefficient and/or negative powers.
   Split these structurally, without evaluating Numerator on a symbolic value. *)
negative[HoldComplete[n : (_Integer | _Rational)]] /; AtomQ[Unevaluated[n]] := n < 0;
negative[_] := False;
split[HoldComplete[r_Rational]] /; AtomQ[Unevaluated[r]] :=
    With[{n = Numerator[r], d = Denominator[r]}, {HoldComplete[n], HoldComplete[d]}];
split[HoldComplete[Power[x_, p_]]] /; negative[HoldComplete[p]] := With[{e = -p},
    {HoldComplete[1], If[e == 1, HoldComplete[x], HoldComplete[Power[x, e]]]}
];
split[h_] := {h, HoldComplete[1]};

multiply[{}] := "1";
multiply[{h_}] := tex[h, 0];
multiply[factors_] := StringRiffle[tex[#, 2] & /@ factors, " \\cdot "];
product[factors_, outer_] := Module[{top, bottom, sign = "", s},
    {top, bottom} = DeleteCases[#, HoldComplete[1]] & /@ Transpose[split /@ factors];
    (* Only a negative coefficient can be pulled out, not a leading minus
       inside a sum such as (-1 + x)/2. *)
    If[top =!= {} && negative[First[top]],
        sign = "-";
        top[[1]] = Replace[First[top], HoldComplete[n_] :> With[{p = -n}, HoldComplete[p]]];
        If[First[top] === HoldComplete[1], top = Rest[top]]
    ];
    s = If[bottom === {} && Length[top] == 1, tex[First[top], 2], multiply[top]];
    If[bottom =!= {}, s = frac[s, multiply[bottom]]];
    wrap[sign <> s, outer >= 3]
];
tex[h : HoldComplete[r_Rational], outer_] /; AtomQ[Unevaluated[r]] := product[{h}, outer];
tex[HoldComplete[Times[a__]], outer_] := product[args[HoldComplete[a]], outer];
tex[h : HoldComplete[Power[_, p_]], outer_] /; negative[HoldComplete[p]] := product[{h}, outer];
radical[x_, d_] := "\\sqrt" <> If[d == 2, "", "[" <> integer[d] <> "]"] <> "{" <> tex[x, 0] <> "}";
(* An odd principal power is not the real root Surd on negative inputs. *)
tex[HoldComplete[Power[x_, Rational[1, 2]]], _] := radical[HoldComplete[x], 2];
tex[HoldComplete[Surd[x_, d_Integer]], _] /; AtomQ[Unevaluated[d]] && 2 <= d <= 99 := radical[HoldComplete[x], d];
tex[HoldComplete[Power[x_, p_]], outer_] :=
    wrap[tex[HoldComplete[x], 3] <> "^{" <> tex[HoldComplete[p], 0] <> "}", outer >= 3];

functions = <|HoldComplete[Sin] -> "\\sin", HoldComplete[Cos] -> "\\cos", HoldComplete[Tan] -> "\\tan",
    HoldComplete[Sec] -> "\\sec", HoldComplete[Csc] -> "\\csc", HoldComplete[Cot] -> "\\cot",
    HoldComplete[ArcSin] -> "\\arcsin", HoldComplete[ArcCos] -> "\\arccos", HoldComplete[ArcTan] -> "\\arctan",
    HoldComplete[Sinh] -> "\\sinh", HoldComplete[Cosh] -> "\\cosh", HoldComplete[Tanh] -> "\\tanh",
    HoldComplete[ArcSinh] -> "\\mathrm{arcsinh}", HoldComplete[ArcCosh] -> "\\mathrm{arccosh}",
    HoldComplete[ArcTanh] -> "\\mathrm{arctanh}", HoldComplete[ArcCot] -> "\\mathrm{arccot}",
    HoldComplete[Exp] -> "\\exp", HoldComplete[Log] -> "\\log", HoldComplete[Gamma] -> "\\Gamma",
    HoldComplete[Erf] -> "\\mathrm{erf}", HoldComplete[Erfc] -> "\\mathrm{erfc}", HoldComplete[Zeta] -> "\\zeta",
    HoldComplete[SinIntegral] -> "\\mathrm{Si}", HoldComplete[CosIntegral] -> "\\mathrm{Ci}",
    HoldComplete[Re] -> "\\mathrm{Re}", HoldComplete[Im] -> "\\mathrm{Im}",
    HoldComplete[DiracDelta] -> "\\delta",
    HoldComplete[EllipticK] -> "\\mathrm{EllipticK}", HoldComplete[EllipticE] -> "\\mathrm{EllipticE}"|>;
indexed = <|HoldComplete[BesselJ] -> "J", HoldComplete[BesselY] -> "Y", HoldComplete[BesselI] -> "I",
    HoldComplete[BesselK] -> "K", HoldComplete[HermiteH] -> "H", HoldComplete[LegendreP] -> "P"|>;

(* Allow ordinary unknown functions such as f(x) in integrals and ODEs,
   not general notebook heads, formatting wrappers or executable constructs. *)
unknown[h_] := With[{id = identifier[h]}, require[StringLength[id] == 1]; id];
call[op_, arguments_] := op <> "(" <> StringRiffle[tex[#, 0] & /@ arguments, ", "] <> ")";
tex[HoldComplete[Abs[x_]], _] := "\\left|" <> tex[HoldComplete[x], 0] <> "\\right|";
tex[HoldComplete[Conjugate[x_]], _] := "\\overline{" <> tex[HoldComplete[x], 0] <> "}";
tex[HoldComplete[(op : Factorial | Factorial2)[x_]], _] :=
    wrap[tex[HoldComplete[x], 3], MatchQ[HoldComplete[x], HoldComplete[_Factorial | _Factorial2]]] <>
        If[HoldComplete[op] === HoldComplete[Factorial], "!", "!!"];
tex[HoldComplete[Subscript[x_Symbol, n_]], _] := identifier[HoldComplete[x]] <> "_{" <> tex[HoldComplete[n], 0] <> "}";
(* Superscript is presentation, not Power. Don't equate them inside an expression. *)
display[HoldComplete[Superscript[x_Symbol, n_]]] := identifier[HoldComplete[x]] <> "^{" <> tex[HoldComplete[n], 0] <> "}";
tex[HoldComplete[HarmonicNumber[n_]], _] := "H_{" <> tex[HoldComplete[n], 0] <> "}";
tex[HoldComplete[EllipticF[phi_, m_]], _] := call["\\mathrm{EllipticF}", {HoldComplete[phi], HoldComplete[m]}];
tex[HoldComplete[Gamma[a_, x_]], _] := call["\\Gamma", {HoldComplete[a], HoldComplete[x]}];
tex[HoldComplete[Hypergeometric2F1[a_, b_, c_, x_]], _] :=
    call["{}_{2}F_{1}", args[HoldComplete[a, b, c, x]]];
tex[HoldComplete[Binomial[n_, k_]], _] := "\\binom{" <> tex[HoldComplete[n], 0] <> "}{" <> tex[HoldComplete[k], 0] <> "}";
tex[HoldComplete[Log[b_, x_]], _] := call["\\log_{" <> tex[HoldComplete[b], 0] <> "}", {HoldComplete[x]}];
(* Wolfram ArcTan[x,y] uses the opposite argument order to atan2. *)
tex[HoldComplete[ArcTan[x_, y_]], _] := call["\\mathrm{atan2}", {HoldComplete[y], HoldComplete[x]}];
functionCall[HoldComplete[(f_Symbol)[a__]]] := Module[{op = HoldComplete[f], inputs = args[HoldComplete[a]]},
    require[Length[inputs] <= 4];
    If[Length[inputs] == 2 && KeyExistsQ[indexed, op],
        call[indexed[op] <> "_{" <> tex[First[inputs], 0] <> "}", Rest[inputs]],
        call[If[Length[inputs] == 1, Lookup[functions, op, unknown[op]], unknown[op]], inputs]]
];
functionCall[_] := reject[];


order[HoldComplete[n_Integer]] /; AtomQ[Unevaluated[n]] && 0 <= n <= 99 := n;
order[_] := reject[];
tex[HoldComplete[Derivative[n__][f_Symbol][a__]], _] := Module[{orders, inputs, mark},
    orders = order /@ args[HoldComplete[n]];
    inputs = args[HoldComplete[a]];
    require[Length[orders] == Length[inputs] <= 4 && Total[orders] > 0];
    mark = Switch[orders, {1}, "\\prime", {2}, "\\prime\\prime",
        _, "(" <> StringRiffle[integer /@ orders, ","] <> ")"];
    call[unknown[HoldComplete[f]] <> "^{" <> mark <> "}", inputs]
];


rows[env_, lines_] := "\\begin{" <> env <> "}" <> StringRiffle[lines, " \\\\ "] <> "\\end{" <> env <> "}";
branch[HoldComplete[{value_, test_}]] := tex[HoldComplete[value], 0] <> " & " <> condition[HoldComplete[test]];
branch[_] := reject[];
tex[HoldComplete[Piecewise[choices_List, default_:0]], outer_] := Module[{pairs = items[HoldComplete[choices]]},
    require[1 <= Length[pairs] <= 12];
    wrap[rows["cases", Append[branch /@ pairs, tex[HoldComplete[default], 0] <> " & \\mathrm{otherwise}"]], outer > 0]
];
tex[h_, _] := functionCall[h];

(* A flat vector needs explicit presentation intent. Never promote arbitrary data. *)
vector[values_] := (require[1 <= Length[values] <= 10]; tex[#, 0] & /@ values);
matrix[lines_] := Module[{cells},
    require[1 <= Length[lines] <= 10];
    cells = items /@ lines;
    require[SameQ @@ (Length /@ cells) && 1 <= Length[First[cells]] <= 10];
    rows["pmatrix", (StringRiffle[tex[#, 0] & /@ #, " & "] &) /@ cells]
];
tex[HoldComplete[Inactive[Norm][v_List]], _] :=
    "\\left\\Vert(" <> StringRiffle[vector[items[HoldComplete[v]]], ", "] <> ")\\right\\Vert";
tex[HoldComplete[Inactive[Det][m_List]], outer_] := With[{lines = items[HoldComplete[m]]},
    require[lines =!= {} && Length[items[First[lines]]] == Length[lines]];
    wrap["\\det " <> matrix[lines], outer >= 3]
];
display[HoldComplete[MatrixForm[m_List]]] := With[{values = items[HoldComplete[m]]},
    If[MemberQ[values, HoldComplete[_List]], matrix[values], rows["pmatrix", vector[values]]]
];

Get[FileNameJoin[{DirectoryName[$InputFileName], "MathCalculus.wl"}]];
Get[FileNameJoin[{DirectoryName[$InputFileName], "MathRelations.wl"}]];
display[h_] := tex[h, 0];

End[];
