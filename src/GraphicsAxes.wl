(* Linear axes for GraphicsUtilities.wl. Coordinates are tenths of a pixel, in the
   outer SVG: the data viewport must not clip tick labels or the title. *)
Begin["WolframLanguageForJupyter`Graphics`"];

axisPair[x_List] := (require[Length[x] == 2]; x);
axisPair[x_] := {x, x};

(* Generated plots may wrap a symbol twice. Never release an arbitrary held
   expression to format it, and never insert a user string into an attribute. *)
plainLabel[None] := "";
plainLabel[s_String] := s;
plainLabel[HoldForm[s_String]] := s;
plainLabel[HoldForm[HoldForm[s_]]] := plainLabel[HoldForm[s]];
plainLabel[HoldForm[s_Symbol]] := SymbolName[Unevaluated[s]];
plainLabel[s_Symbol] := SymbolName[Unevaluated[s]];
plainLabel[_] := reject[];
labelText[value_, limit_] := Module[{s = plainLabel[value]},
    require[StringLength[s] <= limit && AllTrue[ToCharacterCode[s, "Unicode"],
        32 <= # <= 126 || 160 <= # <= 55295 || 63744 <= # <= 65533 &]];
    s
];
escapeXML[s_] := StringReplace[s, {"&" -> "&amp;", "<" -> "&lt;", ">" -> "&gt;"}];
caption["", ___] := "";
caption[s_, x_, y_, anchor_, font_:110, style_:Automatic, vertical_:False] :=
    "<text x=\"" <> number[x] <> "\" y=\"" <> number[y] <> "\" font-size=\"" <> number[font] <>
    "\" font-family=\"sans-serif\"" <> If[style === Automatic, " fill=\"#343434\"", fill[style]] <>
    " text-anchor=\"" <> anchor <> "\"" <>
    If[vertical, " transform=\"rotate(-90 " <> number[x] <> " " <> number[y] <> ")\"", ""] <>
    ">" <> escapeXML[s] <> "</text>";
segment[x_, y_, u_, v_] := "<polyline fill=\"none\" stroke=\"#606060\" stroke-width=\"8\" points=\"" <>
    number[x] <> "," <> number[y] <> " " <> number[u] <> "," <> number[v] <> "\"/>";

numericText[n_] := Module[{s},
    require[real[numeric[n]]];
    s = If[IntegerQ[n], number[n], ToString[NumberForm[N[n], 7,
        NumberFormat -> (If[#3 === "", #1, #1 <> "e" <> #3] &)], OutputForm]];
    s = StringReplace[s, {".e" -> "e", "." ~~ EndOfString -> ""}];
    require[StringLength[s] <= 16 && StringMatchQ[s, RegularExpression["-?[0-9]+(\\.[0-9]+)?(e-?[0-9]+)?"]]];
    s
];
tick[{x_, s_}] := (require[real[numeric[x]]]; {N[x], If[NumberQ[s], numericText[s], labelText[s, 16]]});
tick[x_] := {numeric[x], numericText[x]};
tickList[None, _, _] := {};
tickList[Automatic, range_, count_] := tickList[FindDivisions[range, count], range, count];
tickList[values_List, {min_, max_}, _] := (
    require[Length[values] <= 64]; Select[tick /@ values, min <= First[#] <= max &]
);
(* In particular, never invoke a user-supplied function or mislabel a log axis. *)
tickList[___] := reject[];

divisionCount[k_] := If[k == 1, Clip[Floor[imageWidth/50], {2, 10}], 5];
labelWidth[marks_] := Max[0, Sequence @@ (StringLength /@ marks[[All, 2]])];

gridStyle[base_, Automatic] := base;
gridStyle[base_, spec_] := Module[{patch = form[spec, {"color", "opacity", "width", "dash"}]},
    require[AssociationQ[patch]];
    Join[base, If[KeyExistsQ[patch, "color"], <|"opacity" -> 1|>, <||>], patch]
];
gridLines[opts_, limits_, area_] := Module[{lines, styles, base, entries, range, x, s, p, xy},
    lines = axisPair[option[opts, GridLines, None]];
    If[lines === {None, None}, Return[""]];
    styles = option[opts, GridLinesStyle, Automatic];
    styles = If[styles === {}, {Automatic, Automatic}, axisPair[styles]];
    StringJoin[Table[
        range = limits[[k]];
        base = gridStyle[<|"color" -> "#808080", "opacity" -> 0.4, "width" -> 0.8, "dash" -> {}|>, styles[[k]]];
        entries = Switch[lines[[k]], None, {}, Automatic, FindDivisions[range, divisionCount[k]],
            _List, lines[[k]], _, reject[]];
        require[ListQ[entries] && Length[entries] <= 64];
        Table[
            If[MatchQ[entry, {_, _}], x = numeric[First[entry]]; s = gridStyle[base, Last[entry]],
                x = numeric[entry]; s = base];
            require[real[x]];
            If[First[range] <= x <= Last[range],
                p = Round[(x - First[range])/(Last[range] - First[range]) area[[k]]];
                xy = If[k == 1, {{p, 0}, {p, Last[area]}}, {{0, Last[area] - p}, {First[area], Last[area] - p}}];
                "<polyline fill=\"none\"" <> stroke[s, xy] <> pointsAttr[xy], ""],
            {entry, entries}], {k, 2}]]
];

(* Plot expands the shorthand {x,y} to {{left,right},{bottom,top}} and
   may turn None into {} in its first FrameTicks rule. Internally use x,y. *)
frameSpec[opts_, limits_, title_] := Module[{labels, ticks, enabled, marks, xHalf, left, bottom, pad},
    labels = option[opts, FrameLabel, None];
    labels = Switch[labels, {{_, _}, {_, _}}, Reverse[labels], {_, _}, {#, None} & /@ labels,
        _, {{labels, None}, {None, None}}];
    labels = Map[labelText[#, 32] &, labels, {2}];
    ticks = option[opts, FrameTicks, Automatic];
    ticks = If[MatchQ[ticks, {{_, _}, {_, _}}], Reverse[ticks], {#, #} & /@ axisPair[ticks]];
    enabled = Map[Switch[#, Automatic, True, None | {}, False, _, reject[]] &, ticks, {2}];
    marks = Table[If[MemberQ[enabled[[k]], True], tickList[Automatic, limits[[k]], divisionCount[k]], {}], {k, 2}];
    xHalf = If[enabled[[1, 1]], 4 labelWidth[First[marks]], 0];
    left = If[enabled[[2, 1]], 8 labelWidth[Last[marks]] + 8, 8];
    bottom = If[enabled[[1, 1]], 21, 8];
    pad = {{Max[xHalf, left + If[labels[[2, 1]] === "", 0, 17]], Max[xHalf, If[labels[[2, 2]] === "", 8, 23]]},
        {bottom + If[labels[[1, 1]] === "", 0, 17], If[labels[[1, 2]] === "", 9, 23] + If[title === "", 0, 20]}};
    <|"frameLabels" -> labels, "frameTicks" -> enabled, "marks" -> marks, "padding" -> pad,
      "labelOffsets" -> {left, bottom}|>
];

axisSpec[opts_, limits_] := Module[{axes, title, labels, ticks, at, marks, pad, xWidth, yWidth, labelMargin, frame, spec},
    axes = axisPair[option[opts, Axes, False]];
    require[AllTrue[axes, BooleanQ]];
    title = labelText[option[opts, PlotLabel, None], 96];
    require[title === "" || 9 StringLength[title] <= imageWidth - 8];
    labels = option[opts, AxesLabel, None];
    labels = If[ListQ[labels], axisPair[labels], {None, labels}];
    labels = MapThread[If[#1, labelText[#2, 32], ""] &, {axes, labels}];
    at = axisPair[option[opts, AxesOrigin, Automatic]];
    at = MapThread[Function[{a, range}, If[a === Automatic, Clip[0, range],
        require[real[numeric[a]]]; Clip[N[a], range]]], {at, limits}];
    ticks = axisPair[option[opts, Ticks, Automatic]];
    frame = Switch[option[opts, Frame, False], True | {True, True} | {{True, True}, {True, True}}, True,
        False | {False, False} | {{False, False}, {False, False}}, False, _, reject[]];
    spec = <|"axes" -> axes, "title" -> title, "labels" -> labels, "at" -> at, "frame" -> frame|>;
    If[frame,
        require[labels === {"", ""} && AllTrue[ticks, MatchQ[#, Automatic | None | {}] &]];
        Return[Join[spec, frameSpec[opts, limits, title]]]
    ];
    require[MatchQ[option[opts, FrameLabel, None], None | {None, None} | {{None, None}, {None, None}}]];
    marks = Table[If[axes[[k]], tickList[ticks[[k]], limits[[k]], divisionCount[k]], {}], {k, 2}];
    {xWidth, yWidth} = labelWidth /@ marks;
    labelMargin = 5 StringLength[Last[labels]] + 3;
    pad = {{Max[labelMargin, 8 yWidth + 8, 4 xWidth], Max[labelMargin, 8 StringLength[First[labels]] + 8, 4 xWidth]},
        {If[First[marks] === {}, 8, 21], If[Last[labels] === "", 9, 22] + If[title === "", 0, 20]}};
    If[axes === {False, False} && title === "", pad = {{8, 8}, {8, 8}}];
    Join[spec, <|"marks" -> marks, "padding" -> pad, "auto" -> (# === Automatic & /@ ticks)|>]
];

frameInk[spec_, origin_, area_, lo_, span_] := Module[
    {left, top, right, bottom, cx, cy, xPad, yPad, labels = spec["frameLabels"], enabled = spec["frameTicks"],
     last, p, half, s, show, x, y},
    {left, top} = origin; {right, bottom} = origin + area;
    {cx, cy} = origin + area/2;
    {xPad, yPad} = 10 spec["labelOffsets"];
    StringJoin[
        segment[left, top, right, top], segment[right, top, right, bottom],
        segment[right, bottom, left, bottom], segment[left, bottom, left, top],
        caption[labels[[1, 1]], cx, bottom + yPad + 100, "middle", 120],
        caption[labels[[1, 2]], cx, top - 80, "middle", 120],
        caption[labels[[2, 1]], left - xPad - 40, cy, "middle", 120, Automatic, True],
        caption[labels[[2, 2]], right + 160, cy, "middle", 120, Automatic, True],
        Table[
            last = -Infinity;
            Table[
                s = mark[[2]];
                p = Round[(mark[[1]] - lo[[k]])/span[[k]] area[[k]]];
                half = If[k == 1, 38 StringLength[s], 65];
                show = enabled[[k, 1]] && p - half >= last + 30;
                If[show, last = p + half];
                If[k == 1,
                    x = left + p;
                    If[enabled[[1, 1]], segment[x, bottom, x, bottom - 40], ""] <>
                    If[enabled[[1, 2]], segment[x, top, x, top + 40], ""] <>
                    If[show, caption[s, x, bottom + 150, "middle"], ""],
                    y = bottom - p;
                    If[enabled[[2, 1]], segment[left, y, left + 40, y], ""] <>
                    If[enabled[[2, 2]], segment[right, y, right - 40, y], ""] <>
                    If[show, caption[s, left - 60, y + 40, "end"], ""]
                ], {mark, spec["marks"][[k]]}], {k, 2}]]
];

decorations[spec_, origin_, area_, lo_, span_] := Module[
    {left, right, top, bottom, x, y, u, v, axes = spec["axes"], labels = spec["labels"],
     marks = spec["marks"], drawX, drawY, last, p, half, s},
    {left, top} = origin;
    {right, bottom} = origin + area;
    {u, v} = (spec["at"] - lo)/span;
    {x, y} = Round[{left + u First[area], bottom - v Last[area]}];
    {drawX, drawY} = axes;
    If[spec["frame"],
        (* Plot normally leaves Axes on. Keep interior lines, but do not
           duplicate the frame or put a second set of numbers on the data. *)
        drawX = drawX && top < y < bottom; drawY = drawY && left < x < right
    ];
    StringJoin[
        caption[spec["title"], 5 imageWidth, 160, "middle", 140],
        If[drawX, segment[left, y, right, y] <> caption[First[labels], right + 55, y + 40, "start", 120], ""],
        If[drawY, segment[x, top, x, bottom] <> caption[Last[labels], x, top - 70, "middle", 120], ""],
        If[spec["frame"], frameInk[spec, origin, area, lo, span], Table[
            last = -Infinity;
            Table[
                s = mark[[2]];
                p = Round[(mark[[1]] - lo[[k]])/span[[k]] area[[k]]];
                half = If[k == 1, 38 StringLength[s], 65];
                If[spec["auto"][[k]] && (p - half < last + 30 || If[k == 1, drawY && Abs[left + p - x] < half + 40,
                        drawX && Abs[bottom - p - y] < half + 40]), "",
                    last = p + half;
                    If[k == 1,
                        segment[left + p, y - 30, left + p, y + 30] <> caption[s, left + p, y + 150, "middle"],
                        segment[x - 30, bottom - p, x + 30, bottom - p] <> caption[s, x - 60, bottom - p + 40, "end"]
                    ]
                ], {mark, marks[[k]]}], {k, 2}]]]
];

End[];
