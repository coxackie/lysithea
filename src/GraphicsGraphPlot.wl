(* Engine 15 GraphPlot: expand the evaluated straight edges, never the input graph. *)
Begin["WolframLanguageForJupyter`Graphics`"];

graphPlotEdge[{a_, b_}, r_] := Module[{delta = b - a, length},
    length = Norm[delta]; require[length > 2 r];
    delta *= r/length;
    {a + delta, b - delta}
];

(* ImageScaled locates the anchor within the text box, measured from its
   lower left. Keep the displacement in pixels until the plot scale is known. *)
graphPlotLabel[HoldComplete[{Disk[c_List, radius_], Text[name_, pos_, ImageScaled[a_List],
        BaseStyle -> "Graphics"]}], r_] := Module[{center, text, anchor, delta, align, half, shift},
    require[legendNumber[HoldComplete[radius], 0, 10^9] === r];
    center = insetPoint[HoldComplete[c]]; align = insetPoint[HoldComplete[a]];
    {anchor, delta} = Replace[HoldComplete[pos], {
        HoldComplete[Offset[d_List, p_List]] :> {insetPoint[HoldComplete[p]], insetPoint[HoldComplete[d]]},
        HoldComplete[p_List] :> {insetPoint[HoldComplete[p]], {0, 0}}, _ :> reject[]}];
    require[Max[Abs[delta]] <= 2 && Max[Abs[align - 0.5]] <= 0.75 && Max[Abs[anchor - center]] <= 2 r];
    text = graphName[HoldComplete[name]]; half = networkHalf[text, 120]/10;
    shift = delta + (1 - 2 align) half;
    {center, text, anchor, shift, Abs[shift] + half}
];
graphPlotLabel[_, _] := reject[];

layoutNode[HoldComplete[Graphics[GraphicsComplex[pts_List, {
        {edge_Directive, Arrowheads[head_], {links__Arrow}} |
        {Arrowheads[head : Medium], edge_Directive, links__Arrow},
        {style_Directive, disks__Disk}}], opts___]]] :=
    graphPlot[HoldComplete[{pts, {links}}, edge, style], HoldComplete[head], HoldComplete[{disks}], HoldComplete[opts]];

(* Named vertices expand the complex to literal coordinates. *)
layoutNode[HoldComplete[Graphics[{
        {edge_Directive, Arrowheads[head_], {link : Arrow[_List, _]}} |
        {Arrowheads[head : Medium], edge_Directive, link : Arrow[_List, _]},
        {style_Directive, nodes : ({_Disk, _Text}..)}}, opts___]]] :=
    graphPlot[HoldComplete[{None, {link}}, edge, style], HoldComplete[head], HoldComplete[{nodes}], HoldComplete[opts]];

graphPlot[data : HoldComplete[{pts_, arrows_List}, edge_, style_], head_, nodes_, opts_] := Module[
    {xy, r, width, headSize, paths, names, anchors = {}, shifts, extents, pad = {8, 8}, limits, span, height, scale},
    width = Replace[opts, {
        HoldComplete[{FormatType -> TraditionalForm, FrameTicks -> None}] :> First[size[{}]],
        HoldComplete[{FormatType -> TraditionalForm, FrameTicks -> None, ImageSize -> w_}] :>
            Round[legendNumber[HoldComplete[w], 32, 2048]], _ :> reject[]}];
    (* Even Real[code] and Integer[code] match the corresponding typed blanks. *)
    With[{num = _Real | _Integer | _Rational},
        require[MatchQ[data, HoldComplete[
            {{{num, num}..}, {Arrow[{{_Integer, _Integer}..}, num]} | {Arrow[{_Integer, _Integer}, num]..}} |
            {None, {Arrow[{{{num, num}, {num, num}}..}, num]}},
            Directive[Opacity[num], Hue[num, num, num], CapForm["Round"]],
            Directive[Hue[num, num, num], EdgeForm[Directive[GrayLevel[num], Opacity[num]]]]]] &&
            FreeQ[data, n : num /; !AtomQ[Unevaluated[n]]]]];
    (* Layered layouts emit one Arrow per pair instead of a single batch. *)
    require[SameQ @@ arrows[[All, 2]]];
    r = positive[bounded[arrows[[1, 2]], 0, 10^9]];
    paths = arrows[[All, 1]];
    If[!MatrixQ[paths, IntegerQ], paths = First[paths]];
    If[pts === None,
        require[Length[paths] <= 256];
        {xy, names, anchors, shifts, extents} = Transpose[graphPlotLabel[#, r] & /@ layoutItems[nodes]];
        pad = 3 + Ceiling[Max /@ Transpose[extents]];
        paths = N[paths]; require[ContainsAll[xy, Flatten[paths, 1]]],
        require[Length[pts] <= 128 && Length[paths] <= 256 && Min[paths] >= 1 && Max[paths] <= Length[pts]];
        xy = coordinates[pts];
        With[{expected = Table[Disk[i, r], {i, Length[xy]}]}, require[nodes === HoldComplete[expected]]];
        paths = xy[[#]] & /@ paths
    ];
    (* Matching opaque disks cover the round caps. Medium is about 12 pixels. *)
    paths = graphPlotEdge[#, r] & /@ paths;
    headSize = If[head === HoldComplete[Medium], 12./width, legendNumber[head, 0, 1]];
    limits = MinMax /@ Transpose[Join[xy - r, xy + r, anchors]];
    span = Subtract @@ Reverse[Transpose[limits]];
    require[Min[span] > 10^-12 && width > 2 First[pad]];
    (* Bound the viewport for both horizontal and vertical chains, fitting equal data units. *)
    height = Clip[Round[(width - 2 First[pad]) Last[span]/First[span] + 2 Last[pad]],
        {Max[32, 2 Last[pad] + 1], Min[2048, 2 width]}];
    scale = Min[({width, height} - 2 pad)/span];
    With[{dims = {width, height}, padding = pad, range = limits, ink = Most[edge], disks = Disk[#, r] & /@ xy,
            lines = If[headSize == 0, Line[paths], {Arrowheads[headSize], Arrow /@ paths}],
            labels = If[anchors === {}, {}, MapThread[Text[#1, #2 + #3/scale] &, {names, anchors, shifts}]]},
        svg[HoldComplete[Graphics[{{ink, lines}, {style, disks}, labels}, FrameTicks -> None,
            ImageSize -> dims, ImagePadding -> padding, PlotRange -> range]]]]
];

End[];
