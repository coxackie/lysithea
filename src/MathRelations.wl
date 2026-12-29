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
system[eqs_] := (require[2 <= Length[eqs] <= 12]; rows["aligned", relation[#, True] & /@ eqs]);

domains = <|HoldComplete[Reals] -> "R", HoldComplete[Integers] -> "Z", HoldComplete[Complexes] -> "C"|>;
condition[HoldComplete[Element[x_, domain_]]] := tex[HoldComplete[x], 0] <> " \\in \\mathbb{" <>
    Lookup[domains, HoldComplete[domain], reject[]] <> "}";
condition[HoldComplete[Not[a_]]] := "\\neg " <> wrap[condition[HoldComplete[a]], True];
condition[HoldComplete[And[a__]]] := connective[HoldComplete[a], " \\wedge "];
condition[HoldComplete[Or[a__]]] := connective[HoldComplete[a], " \\vee "];
condition[h_] := relation[h, False];
connective[h_, separator_] := (
    require[2 <= Length[h] <= 12];
    StringRiffle[wrap[condition[#], MatchQ[#, HoldComplete[_And | _Or]]] & /@ args[h], separator]
);

(* A guard belongs to the value, even inside a relation or a rule. *)
conditional[HoldComplete[ConditionalExpression[value_, test_]]] :=
    tex[HoldComplete[value], 0] <> " \\quad \\mathrm{if}\\; " <> condition[HoldComplete[test]];
conditional[_] := reject[];
display[h : HoldComplete[_ConditionalExpression]] := conditional[h];
tex[h : HoldComplete[_ConditionalExpression], _] := wrap[conditional[h], True];
tex[HoldComplete[C[n_]], _] := With[{index = order[HoldComplete[n]]},
    require[index > 0]; "C_{" <> integer[index] <> "}"
];

(* Match immediate rules under hold. Alternatives must bind the same distinct
   targets in order; keep both list levels visible, even for one solution. *)
target[HoldComplete[(f_Symbol)[x_Symbol]]] := unknown[HoldComplete[f]] <> "(" <> identifier[HoldComplete[x]] <> ")";
target[h_] := identifier[h];
binding[HoldComplete[Rule[l_, r_]]] := {HoldComplete[l], target[HoldComplete[l]] <> " \\to " <> tex[HoldComplete[r], 0]};
binding[_] := reject[];
braces[parts_] := "\\{" <> StringRiffle[parts, ", "] <> "\\}";
solutions[sets_] := Module[{rules, keys},
    require[1 <= Length[sets] <= 12];
    rules = items /@ sets;
    require[AllTrue[rules, 1 <= Length[#] <= 12 &]];
    rules = Map[binding, rules, {2}];
    keys = rules[[All, All, 1]];
    require[SameQ @@ keys && DuplicateFreeQ[First[keys]]];
    braces[braces /@ rules[[All, All, 2]]]
];

display[h : HoldComplete[{_List, ___}]] :=
    If[MatchQ[h, HoldComplete[{{__Rule}..}]], solutions[items[h]], matrix[items[h]]];
display[h : HoldComplete[{__}]] := system[items[h]];
display[h : HoldComplete[And[a__]]] := With[{eqs = args[HoldComplete[a]]},
    If[MemberQ[eqs, HoldComplete[_And | _Or | _Not | _Element]], condition[h], system[eqs]]
];
display[h : HoldComplete[_Or | _Not | _Element | _Equal | _Unequal | _Less | _Greater | _LessEqual | _GreaterEqual | _Inequality]] :=
    condition[h];
