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
   upvalues. Check for definitions first with Engine 15's HoldAllComplete probe. *)
canInspect = MemberQ[Attributes[System`Private`HasAnyEvaluationsQ], HoldAllComplete];
identifier[HoldComplete[s : Except[Symbol[___], _Symbol]]] := Module[{id},
    require[canInspect && System`Private`HasAnyEvaluationsQ[s] === False &&
        Context[Unevaluated[s]] === "Global`" && Attributes[s] === {}];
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
tex[HoldComplete[Complex[0, 1]], _] := "\\mathrm{i}";
tex[HoldComplete[Complex[0, -1]], outer_] := wrap["-\\mathrm{i}", outer >= 3];
tex[HoldComplete[DirectedInfinity[1]], _] := "\\infty";
tex[HoldComplete[DirectedInfinity[-1]], outer_] := wrap["-\\infty", outer >= 3];
tex[HoldComplete[Plus[a__]], outer_] := Module[{terms = tex[#, 1] & /@ args[HoldComplete[a]]},
    wrap[First[terms] <> StringJoin[If[StringStartsQ[#, "-"], " - " <> StringDrop[#, 1], " + " <> #] & /@
        Rest[terms]], outer > 1]
];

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
    HoldComplete[SinIntegral] -> "\\mathrm{Si}", HoldComplete[CosIntegral] -> "\\mathrm{Ci}"|>;

(* Allow ordinary unknown functions such as f(x) in integrals and ODEs,
   not general notebook heads, formatting wrappers or executable constructs. *)
unknown[h_] := With[{id = identifier[h]}, require[StringLength[id] == 1]; id];
call[op_, arguments_] := op <> "(" <> StringRiffle[tex[#, 0] & /@ arguments, ", "] <> ")";
tex[HoldComplete[Abs[x_]], _] := "\\left|" <> tex[HoldComplete[x], 0] <> "\\right|";
tex[HoldComplete[Factorial[x_]], _] := wrap[tex[HoldComplete[x], 3], MatchQ[HoldComplete[x], HoldComplete[_Factorial]]] <> "!";
tex[HoldComplete[Binomial[n_, k_]], _] := "\\binom{" <> tex[HoldComplete[n], 0] <> "}{" <> tex[HoldComplete[k], 0] <> "}";
tex[HoldComplete[Log[b_, x_]], _] := call["\\log_{" <> tex[HoldComplete[b], 0] <> "}", {HoldComplete[x]}];
(* Wolfram ArcTan[x,y] uses the opposite argument order to atan2. *)
tex[HoldComplete[ArcTan[x_, y_]], _] := call["\\mathrm{atan2}", {HoldComplete[y], HoldComplete[x]}];
functionCall[HoldComplete[(f_Symbol)[a__]]] := Module[{op = HoldComplete[f], inputs = args[HoldComplete[a]]},
    require[Length[inputs] <= 4];
    call[If[Length[inputs] == 1, Lookup[functions, op, unknown[op]], unknown[op]], inputs]
];
functionCall[_] := reject[];

limits[v_, low_, high_] := "_{" <> v <> tex[low, 0] <> "}^{" <> tex[high, 0] <> "} ";
tex[HoldComplete[(Sum | Inactive[Sum])[a_, {v_, lo_, hi_}]], outer_] :=
    wrap["\\sum" <> limits[identifier[HoldComplete[v]] <> " = ", HoldComplete[lo], HoldComplete[hi]] <>
        tex[HoldComplete[a], 2], outer > 1];
tex[HoldComplete[(Integrate | Inactive[Integrate])[a_, {v_, lo_, hi_}]], outer_] :=
    wrap["\\int" <> limits["", HoldComplete[lo], HoldComplete[hi]] <> tex[HoldComplete[a], 2] <>
        "\\,\\mathrm{d}" <> identifier[HoldComplete[v]], outer > 1];
tex[HoldComplete[(Integrate | Inactive[Integrate])[a_, v_Symbol]], outer_] :=
    wrap["\\int " <> tex[HoldComplete[a], 2] <> "\\,\\mathrm{d}" <> identifier[HoldComplete[v]], outer > 1];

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
differential[a_, v_, n_] := Module[{power},
    require[n > 0];
    power = If[n == 1, "", "^{" <> integer[n] <> "}"];
    frac["\\mathrm{d}" <> power, "\\mathrm{d}" <> identifier[v] <> power] <> wrap[tex[a, 0], True]
];
tex[HoldComplete[Inactive[D][a_, v_Symbol]], outer_] :=
    wrap[differential[HoldComplete[a], HoldComplete[v], 1], outer >= 3];
tex[HoldComplete[Inactive[D][a_, {v_, n_}]], outer_] :=
    wrap[differential[HoldComplete[a], HoldComplete[v], order[HoldComplete[n]]], outer >= 3];

relations = <|HoldComplete[Equal] -> "=", HoldComplete[Unequal] -> "\\neq", HoldComplete[Less] -> "<",
    HoldComplete[Greater] -> ">", HoldComplete[LessEqual] -> "\\leq", HoldComplete[GreaterEqual] -> "\\geq"|>;
relation[HoldComplete[(op_Symbol)[a_, b_, more___]], align_] := Module[{symbol, sides},
    symbol = Lookup[relations, HoldComplete[op], reject[]];
    sides = tex[#, 0] & /@ args[HoldComplete[a, b, more]];
    require[Length[sides] == 2 || HoldComplete[op] =!= HoldComplete[Unequal]];
    First[sides] <> If[align, " &", " "] <> symbol <> " " <> StringRiffle[Rest[sides], " " <> symbol <> " "]
];
relation[HoldComplete[Inequality[a_, l_, b_, r_, c_]], align_] :=
    relation[HoldComplete[l[a, b]], align] <> " " <> Lookup[relations, HoldComplete[r], reject[]] <>
        " " <> tex[HoldComplete[c], 0];
relation[_, _] := reject[];
condition[HoldComplete[And[a__]]] := StringRiffle[relation[#, False] & /@ args[HoldComplete[a]], ", "];
condition[h_] := relation[h, False];

rows[env_, lines_] := "\\begin{" <> env <> "}" <> StringRiffle[lines, " \\\\ "] <> "\\end{" <> env <> "}";
branch[HoldComplete[{value_, test_}]] := tex[HoldComplete[value], 0] <> " & " <> condition[HoldComplete[test]];
branch[_] := reject[];
tex[HoldComplete[Piecewise[choices_List, default_:0]], outer_] := Module[{pairs = items[HoldComplete[choices]]},
    require[1 <= Length[pairs] <= 12];
    wrap[rows["cases", Append[branch /@ pairs, tex[HoldComplete[default], 0] <> " & \\mathrm{otherwise}"]], outer > 0]
];
tex[h_, _] := functionCall[h];

(* Lists are displayable only as complete systems or rectangular scalar matrices.
   In particular, never recursively promote a vector, a rule list or a ragged row. *)
system[eqs_] := (require[2 <= Length[eqs] <= 12]; rows["aligned", relation[#, True] & /@ eqs]);
matrix[lines_] := Module[{cells},
    require[1 <= Length[lines] <= 10];
    cells = items /@ lines;
    require[SameQ @@ (Length /@ cells) && 1 <= Length[First[cells]] <= 10];
    rows["pmatrix", (StringRiffle[tex[#, 0] & /@ #, " & "] &) /@ cells]
];
display[HoldComplete[MatrixForm[m_List]]] := matrix[items[HoldComplete[m]]];
display[h : HoldComplete[{_List, ___}]] := matrix[items[h]];
display[h : HoldComplete[{__}]] := system[items[h]];
display[HoldComplete[And[a__]]] := system[args[HoldComplete[a]]];
display[h : HoldComplete[_Equal | _Unequal | _Less | _Greater | _LessEqual | _GreaterEqual | _Inequality]] := relation[h, False];
display[h_] := tex[h, 0];

End[];
