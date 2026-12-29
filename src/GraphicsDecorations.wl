(* Static decorations around a complete child SVG, including its own viewport. *)
Begin["WolframLanguageForJupyter`Graphics`"];

(* Only literal side names become keys. Keep each label held for layoutText's
   checks, including the directives inside Style. *)
labelBoxes[text_HoldComplete, HoldComplete[side : (Left | Right | Top | Bottom)]] := (
    require[!MatchQ[text, HoldComplete[_List]]];
    <|side -> layoutText[text]|>
);
labelBoxes[HoldComplete[{labels__}], HoldComplete[{places : (Left | Right | Top | Bottom)..}]] := (
    require[2 <= Length[HoldComplete[labels]] <= 4 && Length[HoldComplete[places]] == Length[HoldComplete[labels]] &&
        DuplicateFreeQ[{places}]];
    AssociationThread[{places}, layoutText /@ layoutItems[HoldComplete[{labels}]]]
);
labelBoxes[_, _] := reject[];

layoutNode[HoldComplete[Labeled[g_, text_, pos_:Bottom]]] := Module[
    {boxes, child, l, r, t, b, lh, rh, tw, bw, w, h, x, y, centers},
    boxes = labelBoxes[HoldComplete[text], HoldComplete[pos]];
    child = layoutChild[HoldComplete[g]];
    (* Pad occupied sides by four pixels. Widen or raise the middle cell for
       oversized captions so even adjacent labels cannot overlap at corners. *)
    {{l, lh}, {r, rh}, {tw, t}, {bw, b}} = Lookup[(First[#] + 8 & /@ boxes),
        {Left, Right, Top, Bottom}, {0, 0}];
    w = Max[child[[1, 1]], tw, bw]; h = Max[child[[1, 2]], lh, rh];
    {x, y} = {l + w/2, t + h/2};
    centers = <|Left -> {l/2, y}, Right -> {l + w + r/2, y}, Top -> {x, t/2}, Bottom -> {x, t + h + b/2}|>;
    layoutBox[{l + w + r, t + h + b}, placeBox[child, {x, y} - First[child]/2] <>
        StringJoin[KeyValueMap[placeBox[#2, centers[#1] - First[#2]/2] &, boxes]]]
];

(* Reuse the held numeric and colour checks, not general option evaluation. *)
frameMargin[h_] := Round[legendNumber[h, 0, 64]];
framePair[HoldComplete[{a_, b_}]] := frameMargin /@ {HoldComplete[a], HoldComplete[b]};
framePair[h_] := axisPair[frameMargin[h]];
frameMargins[HoldComplete[{x_, y_}]] := framePair /@ {HoldComplete[x], HoldComplete[y]};
frameMargins[h_] := sides[frameMargin[h]];
frameColor[h : HoldComplete[GrayLevel[_] | GrayLevel[_, _] | Hue[_] |
        (RGBColor | Hue)[_, _, _] | (RGBColor | Hue)[_, _, _, _]]] := fontItem[<||>, h];
frameColor[_] := reject[];

frameOption[HoldComplete[FrameMargins -> m_]] := "margins" -> frameMargins[HoldComplete[m]];
frameOption[HoldComplete[FrameStyle -> c_]] := "edge" -> frameColor[HoldComplete[c]];
frameOption[HoldComplete[Background -> None]] := "face" -> None;
frameOption[HoldComplete[Background -> c_]] := "face" -> frameColor[HoldComplete[c]];
frameOption[_] := reject[];

layoutNode[HoldComplete[Framed[g_, opts___]]] := Module[
    {n = Length[HoldComplete[opts]], spec, child, pad, dims, style},
    require[n <= 3];
    spec = If[n == 0, <||>, Association @@ (frameOption /@ layoutItems[HoldComplete[{opts}]])];
    require[Length[spec] == n];
    child = layoutChild[HoldComplete[g]];
    (* Reserve one full pixel for the stroke, inset its centre by half a
       pixel, and translate from {{left,right},{bottom,top}} to SVG origin. *)
    pad = 1 + Lookup[spec, "margins", sides[4]];
    dims = First[child] + (Total /@ pad);
    style = Join[initialStyle[First[dims]], <|"face" -> Lookup[spec, "face", None], "edge" -> Lookup[spec, "edge", <||>]|>];
    layoutBox[dims, boxElement[Rectangle, {{5, 5}, 10 dims - 5}, style] <>
        placeBox[child, {pad[[1, 1]], pad[[2, 2]]}]]
];
layoutNode[HoldComplete[_Labeled | _Framed]] := reject[];

End[];
