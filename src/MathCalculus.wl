(* Loaded inside Math`. Keep operands held, including iterator bounds and options. *)
calculusArgs[h_HoldComplete] := (require[1 <= Length[h] <= 4]; args[h]);
iteratorSpec[HoldComplete[{v_, lo_, hi_}]] :=
    {identifier[HoldComplete[v]], tex[HoldComplete[lo], 0], tex[HoldComplete[hi], 0]};
iteratorSpec[_] := reject[];
limits[op_, {id_, lo_, hi_}] :=
    op <> "_{" <> If[op === "\\int", "", id <> " = "] <> lo <> "}^{" <> hi <> "} ";

(* The first iterator is outermost. Only the trailing differentials run backwards. *)
iterated[op_, a_, h_, outer_] := Module[{specs = iteratorSpec /@ calculusArgs[h], ids, body, suffix},
    ids = First /@ specs;
    require[DuplicateFreeQ[ids]];
    body = tex[a, 2];
    If[op === "\\prod", body = wrap[body, MatchQ[a, HoldComplete[_Times]] || StringStartsQ[body, "-"]]];
    suffix = If[op === "\\int", StringJoin[("\\,\\mathrm{d}" <> #) & /@ Reverse[ids]], ""];
    wrap[StringJoin[limits[op, #] & /@ specs] <> body <> suffix, outer > 1]
];
tex[HoldComplete[(Sum | Inactive[Sum])[a_, specs__List]], outer_] :=
    iterated["\\sum", HoldComplete[a], HoldComplete[specs], outer];
tex[HoldComplete[(Product | Inactive[Product])[a_, specs__List]], outer_] :=
    iterated["\\prod", HoldComplete[a], HoldComplete[specs], outer];
tex[HoldComplete[(Integrate | Inactive[Integrate])[a_, specs__List]], outer_] :=
    iterated["\\int", HoldComplete[a], HoldComplete[specs], outer];
tex[HoldComplete[(Integrate | Inactive[Integrate])[a_, v_Symbol]], outer_] :=
    wrap["\\int " <> tex[HoldComplete[a], 2] <> "\\,\\mathrm{d}" <> identifier[HoldComplete[v]], outer > 1];

derivativeSpec[h : HoldComplete[_Symbol]] := {identifier[h], 1};
derivativeSpec[HoldComplete[{v_, n_}]] := {identifier[HoldComplete[v]], order[HoldComplete[n]]};
derivativeSpec[_] := reject[];
derivativePower[n_] := If[n == 1, "", "^{" <> integer[n] <> "}"];
differential[a_, h_] := Module[{specs = derivativeSpec /@ calculusArgs[h], orders, num, den, factors},
    orders = Last /@ specs;
    require[Min[orders] > 0 && Total[orders] <= 99];
    {num, den} = If[Length[specs] == 1, {"\\mathrm{d}", "\\mathrm{d}"}, {"\\partial", "\\partial "}];
    (* D applies the first differentiation first, i.e. the rightmost operator. *)
    factors = (den <> First[#] <> derivativePower[Last[#]]) & /@ Reverse[specs];
    frac[num <> derivativePower[Total[orders]], StringRiffle[factors, "\\,"]] <> wrap[tex[a, 0], True]
];
tex[HoldComplete[Inactive[D][a_, specs__]], outer_] :=
    wrap[differential[HoldComplete[a], HoldComplete[specs]], outer >= 3];

(* Engine 15 defaults to Reals. Compare held defaults, not live option values.
   Numeric directions describe travel, not the side of the limit point. *)
initialLimitDefaults = DefaultValues[Limit];
limitSide[HoldComplete[]] := (require[DefaultValues[Limit] === initialLimitDefaults &&
    MatchQ[initialLimitDefaults, {RuleDelayed[_, {___, Direction -> Reals, ___}]}]]; "");
limitSide[HoldComplete[Direction -> (Reals | "TwoSided")]] := "";
limitSide[HoldComplete[Direction -> ("FromAbove" | -1)]] := "^{+}";
limitSide[HoldComplete[Direction -> ("FromBelow" | 1)]] := "^{-}";
limitSide[_] := reject[];
tex[HoldComplete[Inactive[Limit][a_, v_ -> point_, opts___]], outer_] := Module[
    {target = HoldComplete[point], side = limitSide[HoldComplete[opts]]},
    require[side === "" || FreeQ[target, _DirectedInfinity]];
    wrap["\\lim_{" <> identifier[HoldComplete[v]] <> " \\to " <> tex[target, If[side === "", 0, 3]] <>
        side <> "} " <> tex[HoldComplete[a], 2], outer > 1]
];

(* Build only held bases and powers for the existing precedence and fraction rules. *)
seriesBase[HoldComplete[v_], HoldComplete[c : (_Integer | _Rational)]] /; AtomQ[Unevaluated[c]] :=
    If[c === 0, HoldComplete[v], With[{offset = -c}, HoldComplete[Plus[v, offset]]]];
seriesBase[HoldComplete[v_], HoldComplete[c_Symbol]] := HoldComplete[Plus[v, Times[-1, c]]];
seriesBase[_, _] := reject[];
seriesPower[HoldComplete[b_], n_] := If[n == 1, HoldComplete[b], HoldComplete[Power[b, n]]];

(* The coefficient list may omit trailing zeros. Its length is not the order. *)
tex[HoldComplete[SeriesData[v_Symbol, center_, {a___}, lo_Integer, hi_Integer, 1]], outer_] := Module[
    {coeffs, base, terms},
    require[AtomQ[Unevaluated[lo]] && AtomQ[Unevaluated[hi]] && -99 <= lo <= hi <= 99 &&
        Length[HoldComplete[a]] <= Min[16, hi - lo]];
    identifier[HoldComplete[v]];
    require[HoldComplete[v] =!= HoldComplete[center]];
    base = seriesBase[HoldComplete[v], HoldComplete[center]];
    coeffs = args[HoldComplete[a]];
    terms = Table[With[{c = coeffs[[i]], n = lo + i - 1},
        Which[c === HoldComplete[0], Nothing, n == 0, tex[c, 2],
            True, product[{c, seriesPower[base, n]}, 1]]], {i, Length[coeffs]}];
    AppendTo[terms, "\\mathcal{O}" <> wrap[tex[seriesPower[base, hi], 0], True]];
    sumTerms[terms, outer]
];
