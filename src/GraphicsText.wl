(* Short, single-line cells in mixed graphics layouts. Keep the evaluated
   operands held; share M9's checked decimal spelling and bare letters. *)
Begin["WolframLanguageForJupyter`Graphics`"];

mixedTerm[HoldComplete[n_Integer]] /; AtomQ[Unevaluated[n]] := WolframLanguageForJupyter`Private`Math`integer[n];
mixedTerm[HoldComplete[n_Real]] /; AtomQ[Unevaluated[n]] := WolframLanguageForJupyter`Private`Math`real[n];
mixedTerm[HoldComplete[q_Rational]] /; AtomQ[Unevaluated[q]] :=
    WolframLanguageForJupyter`Private`Math`integer[Numerator[q]] <> "/" <>
    WolframLanguageForJupyter`Private`Math`integer[Denominator[q]];
mixedTerm[HoldComplete[Pi]] := "π";
mixedTerm[HoldComplete[E]] := "E";
mixedTerm[h : HoldComplete[_Symbol]] := WolframLanguageForJupyter`Private`Math`unknown[h];
mixedTerm[HoldComplete[Sin[x_]]] := "sin(" <> mixedTerm[HoldComplete[x]] <> ")";
mixedTerm[HoldComplete[Cos[x_]]] := "cos(" <> mixedTerm[HoldComplete[x]] <> ")";
mixedTerm[HoldComplete[Tan[x_]]] := "tan(" <> mixedTerm[HoldComplete[x]] <> ")";
mixedTerm[HoldComplete[Power[x_, n_Integer]]] /; AtomQ[Unevaluated[n]] := Module[{s},
    require[-9 <= n <= 9];
    s = mixedTerm[HoldComplete[x]];
    If[!MatchQ[HoldComplete[x], HoldComplete[_Symbol | _Integer | _Real | _Sin | _Cos | _Tan]] || StringStartsQ[s, "-"],
        s = "(" <> s <> ")"];
    Switch[n, -1, "1/" <> s, 2, s <> "²", 3, s <> "³", _, s <> "^" <> number[n]]
];
mixedFactor[h : HoldComplete[_Plus]] := "(" <> mixedTerm[h] <> ")";
mixedFactor[h_] := mixedTerm[h];
mixedTerm[HoldComplete[Times[a__]]] := StringReplace[
    StringRiffle[mixedFactor /@ WolframLanguageForJupyter`Private`Math`args[HoldComplete[a]], " · "],
    {StartOfString ~~ "-1 · " -> "-", StartOfString ~~ "1 · " -> ""}];
mixedTerm[HoldComplete[Plus[a__]]] := StringReplace[
    StringRiffle[mixedTerm /@ WolframLanguageForJupyter`Private`Math`args[HoldComplete[a]], " + "], " + -" -> " - "];
mixedTerm[_] := reject[];

mixedLabel[HoldComplete[Text[v_]], base_] := mixedLabel[HoldComplete[v], base];
(* Let the axis label reader validate only the style, never the formula. *)
mixedLabel[HoldComplete[Style[v_, items__]], base_] :=
    mixedLabel[HoldComplete[v], labelData[HoldComplete[Style["", items]], 0, base]];
mixedLabel[h : HoldComplete[_String], base_] := labelData[h, 96, base];
mixedLabel[h_, base_] := Append[base, "text" -> Catch[mixedTerm[h], WolframLanguageForJupyter`Private`Math`unsupported,
    reject[] &]];

(* Approximate sans-serif advances in hundredths of an em. Reserve the spaces
   at run boundaries too, e.g. the trailing space in a Row prefix. *)
layoutGlyph[c_] := Which[
    StringContainsQ[" .,:;|'ijlI·", c], 34,
    StringContainsQ["!frt-()/²³", c], 44,
    StringContainsQ["mwMW@%", c], 100,
    StringMatchQ[c, RegularExpression["[a-z0-9]"]], 64,
    StringMatchQ[c, RegularExpression["[ -~]"]], 85,
    True, 110
];
layoutText[h_HoldComplete] := Module[{s, font, units, width, height},
    require[LeafCount[h] <= 64 && Depth[h] <= 12 && ByteCount[h] <= 16384];
    s = mixedLabel[h, <|"color" -> "#343434", "opacity" -> 1, "font" -> 140|>];
    require[StringQ[s["text"]] && StringLength[s["text"]] <= 96];
    If[s["text"] === "", Return[layoutBox[{1, 1}, ""]]];
    font = s["font"];
    units = Total[layoutGlyph /@ Characters[s["text"]]];
    width = Ceiling[font (30 + units If[TrueQ[s["bold"]], 1.12, 1])/1000];
    height = Ceiling[3 font/20];
    require[width <= 2048];
    layoutBox[{width, height}, "<g xml:space=\"preserve\">" <>
        labelInk[s, 5 width, 5 height + font/3, "middle"] <> "</g>"]
];

End[];
