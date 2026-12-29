(* A layout represents one result. Keep each child separate until every
   panel has passed the same validation and the aggregate budgets. *)
Begin["WolframLanguageForJupyter`Graphics`"];

layoutBox[{w_Integer, h_Integer}, body_String] := (
    require[1 <= Min[w, h] && Max[w, h] <= 2048 && StringLength[body] <= 2^20];
    {{w, h}, "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"" <> number[w] <> "\" height=\"" <> number[h] <>
        "\" viewBox=\"0 0 " <> number[10 w] <> " " <> number[10 h] <> "\">" <> body <> "</svg>"}
);

(* Child dimensions are pixels; parent coordinates are tenths of a pixel.
   Scaling the viewport preserves the child's own canvas and clipping. *)
placeBox[{{w_, h_}, source_}, {x_, y_}, scale_:1] := Module[{area},
    If[scale == 1, Return["<g transform=\"translate(" <> number[10 x] <> " " <> number[10 y] <>
        ") scale(10)\">" <> source <> "</g>"]];
    area = Round[10 scale {w, h}]; require[Min[area] >= 1 && Max[area] <= 204800];
    "<svg x=\"" <> number[10 x] <> "\" y=\"" <> number[10 y] <> "\" width=\"" <> number[First[area]] <>
        "\" height=\"" <> number[Last[area]] <> "\" viewBox=\"0 0 " <> number[w] <> " " <> number[h] <> "\">" <>
        source <> "</svg>"
];

(* A small viewport can magnify an already scaled child. Propagate the
   largest relative drawing extent and arc error through the full chain. *)
SetAttributes[scaledChild, HoldFirst];
scaledChild[build_, factor_] := Module[{child, scale, ratio},
    {child, ratio} = Block[{drawRatio = 0}, {build, drawRatio}];
    scale = factor[First[child]];
    drawRatio = Max[drawRatio, scale ratio];
    require[drawRatio <= 1]; {child, scale}
];

layoutItems[HoldComplete[{a__}]] := With[{args = HoldComplete[a]},
    require[Length[args] <= 32];
    Table[Extract[args, {i}, HoldComplete], {i, Length[args]}]
];
layoutItems[_] := reject[];
layoutChild[h_HoldComplete] := Block[{layoutDepth = layoutDepth + 1},
    require[layoutDepth <= 8 && ++nodeCount <= 64];
    layoutNode[h]
];

(* Grid spacing is in approximate character widths and line heights. Only
   simple immediate options are supported; don't call an alignment function. *)
layoutGap[h_] := legendNumber[h, 0, 8];
layoutOption[HoldComplete[Spacings -> {x_, y_}]] := "gaps" -> Round[{8, 16} (layoutGap /@ {HoldComplete[x], HoldComplete[y]})];
layoutOption[HoldComplete[Spacings -> n_]] := "gaps" -> Round[{8, 16} layoutGap[HoldComplete[n]]];
layoutOption[HoldComplete[Alignment -> side : (Left | Center | Right)]] := "align" -> side;
layoutOption[HoldComplete[Frame -> f : (All | None | True | False)]] := "frame" -> f;
layoutOption[_] := reject[];
layoutOptions[HoldComplete[]] := <||>;
layoutOptions[h : HoldComplete[a__]] := Module[{opts},
    require[Length[h] <= 3];
    opts = Association @@ (layoutOption /@ layoutItems[HoldComplete[{a}]]);
    require[Length[opts] == Length[h]]; opts
];

layoutGrid[rows_, opts_] := Module[{boxes, widths, heights, cols, lines, x, y, body, outer, left, top,
        gap = Lookup[opts, "gaps", {12, 10}], frame = Lookup[opts, "frame", None], align = Lookup[opts, "align", Center]},
    require[SameQ @@ (Length /@ rows) && Length[rows] Length[First[rows]] <= 32];
    boxes = Map[layoutChild, rows, {2}];
    widths = Max /@ Transpose[boxes[[All, All, 1, 1]]];
    heights = Max /@ boxes[[All, All, 1, 2]];
    outer = If[MemberQ[{All, True}, frame], 1, 0];
    (* Cell boundaries bisect the spacing; unframed layouts have no outer gutter. *)
    {cols, lines} = MapThread[Prepend[Accumulate[#1 + #2], 0] &, {{widths, heights}, gap}];
    {left, top} = If[outer == 1, 1 + gap/2, {0, 0}];
    {x, y} = {Last[cols], Last[lines]} + If[outer == 1, {2, 2}, -gap];
    require[Max[x, y] <= 2048];
    body = StringJoin[Table[With[{box = boxes[[i, j]]},
        placeBox[box, {left + cols[[j]] + Switch[align, Left, 0, Right, 1, Center, 1/2] (widths[[j]] - box[[1, 1]]),
            top + lines[[i]] + (heights[[i]] - box[[1, 2]])/2}]], {i, Length[heights]}, {j, Length[widths]}]];
    If[outer == 1,
        If[frame === True, cols = {0, Last[cols]}; lines = {0, Last[lines]}];
        body = body <> StringJoin[segment[10 # + 10, 10, 10 # + 10, 10 y - 10] & /@ cols,
            segment[10, 10 # + 10, 10 x - 10, 10 # + 10] & /@ lines]
    ];
    layoutBox[{x, y}, body]
];

layoutNode[HoldComplete[Row[items_List, gap_:""]]] := Module[{row = layoutItems[HoldComplete[items]]},
    require[MatchQ[HoldComplete[gap], HoldComplete[_String]]];
    If[HoldComplete[gap] =!= HoldComplete[""], row = Riffle[row, HoldComplete[gap]]];
    layoutGrid[{row}, <|"gaps" -> {0, 0}|>]
];
layoutNode[HoldComplete[Column[items_List, opts___]]] := layoutGrid[List /@ layoutItems[HoldComplete[items]],
    Join[<|"align" -> Left|>, layoutOptions[HoldComplete[opts]]]];
layoutNode[HoldComplete[Grid[items_List, opts___]]] := layoutGrid[layoutItems /@ layoutItems[HoldComplete[items]],
    layoutOptions[HoldComplete[opts]]];
(* Method is not part of the static drawing. VectorPlot stores executable
   sizing functions there, even in the fully evaluated result. *)
layoutNode[h : HoldComplete[Graphics[_, ___]]] := svg[If[FreeQ[h, _CompoundExpression | _Evaluate], h,
    h /. HoldPattern[Method -> _] :> (Method -> None)]];
layoutNode[h_HoldComplete] := layoutText[h];

compose[held_] := Module[{dims, source},
    require[LeafCount[held] <= 100001 && Depth[held] <= 65];
    require[MatchQ[held, HoldComplete[_Graphics | _Graph]] || !FreeQ[held, _Graphics | _Graph]];
    {dims, source} = layoutChild[held];
    require[panelCount > 0 && Min[dims] >= 32];
    If[!MatchQ[held, HoldComplete[_Graphics | _Graph | _Legended]],
        source = Last[layoutBox[dims, canvas[Automatic] <> placeBox[{dims, source}, {0, 0}]]]];
    require[StringQ[source] && Length[ToCharacterCode[source, "UTF8"]] <= 2^20];
    {dims, source}
];
svgFrame[g_] := Block[{$AllowInternet = False, vertexCount = 0, dashCount = 0, fieldPixels = 0, bandCount = 0,
        layoutDepth = 0, nodeCount = 0, panelCount = 0, drawRatio = 0},
    Quiet[TimeConstrained[MemoryConstrained[Catch[compose[HoldComplete[g]], unsupported], 128 2^20, $Failed], 2, $Failed]]
];

End[];
