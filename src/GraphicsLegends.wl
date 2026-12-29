(* One static column to the right of an already evaluated Graphics. *)
Begin["WolframLanguageForJupyter`Graphics`"];

(* Keep each item held until its literal shape is known. A held expression
   with head Integer, Real, Rational or String need not be an atom. *)
legendItems[args_HoldComplete] := (
    require[1 <= Length[args] <= 16];
    Table[Extract[args, {i}, HoldComplete], {i, Length[args]}]
);
legendNumber[HoldComplete[n : (_Integer | _Real | _Rational)], lo_, hi_] := (
    require[AtomQ[Unevaluated[n]]]; bounded[n, lo, hi]
);
legendNumber[___] := reject[];
legendColor[HoldComplete[RGBColor[r_, g_, b_]]] := RGBColor @@
    (legendNumber[#, 0, 1] & /@ {HoldComplete[r], HoldComplete[g], HoldComplete[b]});
legendColor[_] := reject[];
legendLabel[h : HoldComplete[_String]] := With[{text = heldText[h, 32]},
    require[StringTrim[text] =!= ""]; text
];
legendLabel[_] := reject[];

legendLine[HoldComplete[Directive[Opacity[a_], c_RGBColor, AbsoluteThickness[w_]]]] :=
    legendLine[HoldComplete[Directive[Opacity[a], AbsoluteThickness[w], c]]];
legendLine[HoldComplete[Directive[PointSize[d_], c_RGBColor, AbsoluteThickness[w_]]]] := (
    legendNumber[HoldComplete[d], 0, 1];
    legendLine[HoldComplete[Directive[Opacity[1], AbsoluteThickness[w], c]]]
);
legendLine[HoldComplete[Directive[Opacity[a_], AbsoluteThickness[w_], c_]]] := With[
    {opacity = legendNumber[HoldComplete[a], 0, 1], width = legendNumber[HoldComplete[w], 0, 10],
     color = legendColor[HoldComplete[c]]},
    directive[initialStyle[28], Directive[Opacity[opacity], AbsoluteThickness[width], color]]
];
legendLine[h_] := directive[initialStyle[28], legendColor[h]];
legendTile[color_, y_, height_] := "<rect x=\"120\" y=\"" <> number[y] <> "\" width=\"140\" height=\"" <>
    number[height] <> "\" shape-rendering=\"crispEdges\"" <> fill[directive[initialStyle[14], color]] <> "/>";

legendColumn[lines_, keys_, labels_] := Module[{n = Length[keys], x = If[lines, 480, 340], y},
    require[Length[labels] == n];
    {{x/10 + 12 + 12 Max[StringLength /@ labels], 12 + 22 n}, StringJoin[Table[
        y = 170 + 220 (i - 1);
        If[lines, element[{Line, {{120, y}, {400, y}}, legendLine[keys[[i]]]}, Identity],
            legendTile[legendColor[keys[[i]]], y - 70, 140]] <>
        caption[labels[[i]], x, y + 40, "start", 120], {i, n}]]}
];

(* Sample only our validated RGB stops, never a supplied colour function.
   The first stop is at the bottom. Solid strips need no SVG IDs or URLs. *)
legendStop[colors_List, t_] := Blend[colors, t];
legendStop[Automatic, t_] := RGBColor @@ labRGB[Blend["WL14DefaultDensityGradient", t]];
legendBar[colors_, lo_, hi_] := Module[{labels, y},
    require[(colors === Automatic || Length[colors] >= 2) && hi - lo > 10^-12];
    labels = numericText /@ {hi, (lo + hi)/2, lo};
    require[DuplicateFreeQ[labels]];
    {{48 + 8 Max[StringLength /@ labels], 121}, StringJoin[
        Table[legendTile[legendStop[colors, (100 - i)/100.], 100 + 10 i, 10], {i, 0, 100}],
        Table[y = 105 + 500 (i - 1);
            segment[260, y, 310, y] <> caption[labels[[i]], 360, y + 40, "start"], {i, 3}]]}
];

(* PlotLegends emits this exact placement, formatter and option sequence. *)
legendSpec[HoldComplete[Placed[LineLegend[{keys__}, {labels__}, LegendMarkers -> None,
        LabelStyle -> {}, LegendLayout -> "Column"], After, Identity]]] :=
    legendSpec[HoldComplete[LineLegend[{keys}, {labels}]]];
legendSpec[HoldComplete[Placed[LineLegend[{keys__}, {labels__}, LegendMarkers -> {{False, Automatic}..},
        Joined -> {True..}, LabelStyle -> {}, LegendLayout -> "Column"], After, Identity]]] :=
    legendSpec[HoldComplete[LineLegend[{keys}, {labels}]]];
legendSpec[HoldComplete[(kind : LineLegend | SwatchLegend)[{keys__}, {labels__}]]] :=
    legendColumn[kind === LineLegend, legendItems[HoldComplete[keys]], legendLabel /@ legendItems[HoldComplete[labels]]];
(* Match known descriptors under hold, never call a kernel-supplied function. *)
legendSpec[HoldComplete[Placed[BarLegend[{gradient : (Function[GrayLevel[Slot[1]]] |
        Function[Blend["WL14DefaultDensityGradient", Slot[1]]]), {lo_, hi_}},
        LabelStyle -> {}, LegendLayout -> "Column", LegendMarkerSize -> 225, ScalingFunctions -> {Identity, Identity},
        Charting`AxisLabel -> None, Charting`TickSide -> Right, ColorFunctionScaling -> True], After, Identity]]] :=
    legendBar[If[HoldComplete[gradient] === HoldComplete[Function[GrayLevel[Slot[1]]]],
        {RGBColor[0, 0, 0], RGBColor[1, 1, 1]}, Automatic],
        legendNumber[HoldComplete[lo], -10^9, 10^9], legendNumber[HoldComplete[hi], -10^9, 10^9]];
legendSpec[HoldComplete[BarLegend[{{colors__}, {lo_, hi_}}]]] :=
    legendBar[legendColor /@ legendItems[HoldComplete[colors]],
        legendNumber[HoldComplete[lo], -10^9, 10^9], legendNumber[HoldComplete[hi], -10^9, 10^9]];
legendSpec[_] := reject[];

(* Keep the core SVG (including its canvas and clipping) intact. Its outer
   dimensions are pixels; the enclosing viewBox uses tenths of a pixel. *)
legendFrame[plot : {{w_, h_}, _}, {{kw_, kh_}, key_}] := With[{height = Max[h, kh]},
    layoutBox[{w + kw, height}, placeBox[plot, {0, (height - h)/2}] <>
        viewport[canvas[Automatic] <> viewport[key, {0, 5 (height - kh)}, 10 {kw, kh}], {10 w, 0}, 10 {kw, height}]]
];

layoutNode[HoldComplete[Legended[g_, legend_]]] := Module[{spec = HoldComplete[legend], key},
    require[LeafCount[spec] <= 512 && Depth[spec] <= 12 && ByteCount[spec] <= 65536];
    key = legendSpec[spec];
    legendFrame[layoutChild[HoldComplete[g]], key]
];

End[];
