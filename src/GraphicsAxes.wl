(* Axes for GraphicsUtilities.wl. Coordinates are tenths of a pixel, in the
   outer SVG: the data viewport must not clip tick labels or the title. *)
Begin["WolframLanguageForJupyter`Graphics`"];

axisPair[x_List] := (require[Length[x] == 2]; x);
axisPair[x_] := {x, x};

(* Generated plots may wrap a symbol twice. Never release an arbitrary held
   expression to format it, and never insert a user string into an attribute. *)
(* HoldForm would honour Evaluate on reconstruction. Keep the complete hold
   through validation; even SymbolName[Unevaluated[...]] can run upvalues. *)
canCheckLabels = MemberQ[Attributes[System`Private`HasUpEvaluationsQ], HoldAllComplete];
plainLabel[HoldComplete[None]] := "";
plainLabel[HoldComplete[s : Except[String[___], _String]]] := s;
plainLabel[HoldComplete[HoldForm[v_]]] := plainLabel[HoldComplete[v]];
plainLabel[HoldComplete[s : Except[Symbol[___], _Symbol]]] := (
    require[canCheckLabels && System`Private`HasUpEvaluationsQ[s] === False];
    SymbolName[Unevaluated[s]]
);
plainLabel[_] := reject[];
labelText[value_, limit_] := heldText[HoldComplete[value], limit];
heldText[value_HoldComplete, limit_] := Module[{s = plainLabel[value]},
    require[StringLength[s] <= limit && AllTrue[ToCharacterCode[s, "Unicode"],
        32 <= # <= 126 || 160 <= # <= 55295 || 63744 <= # <= 65533 &]];
    s
];

(* Plot can put Style itself under HoldForm. Inspect each item under a complete
   hold; in particular do not hand arbitrary held colour arguments to paint. *)
fontItem[s_, HoldComplete[Bold]] := Append[s, "bold" -> True];
fontItem[s_, HoldComplete[Italic]] := Append[s, "italic" -> True];
fontItem[s_, HoldComplete[n : (_Integer | _Real)]] := (
    require[AtomQ[Unevaluated[n]]]; Append[s, "font" -> Round[10 bounded[n, 6, 48]]]
);
fontItem[s_, HoldComplete[c : (RGBColor | GrayLevel | Hue)[(_Integer | _Real | _Rational)..]]] := (
    (* A held expression with head Integer, Real or Rational need not be an atom. *)
    require[Depth[HoldComplete[c]] == 3]; Join[s, paint[c]]
);
fontItem[_, _] := reject[];
labelData[HoldComplete[HoldForm[v_]], limit_, base_] := labelData[HoldComplete[v], limit, base];
labelData[HoldComplete[Style[v_, items__]], limit_, base_] := Module[{args = HoldComplete[items], style},
    require[Length[args] <= 8];
    style = Fold[fontItem, base, Table[Extract[args, {i}, HoldComplete], {i, Length[args]}]];
    Append[style, "text" -> heldText[HoldComplete[v], limit]]
];
labelData[HoldComplete[None], _, base_] := Append[base, "text" -> ""];
labelData[h_HoldComplete, limit_, base_] := Append[base, "text" -> heldText[h, limit]];
axisLabel[v_, limit_] := labelData[HoldComplete[v], limit, <|"color" -> "#343434", "opacity" -> 1|>];
(* Text and Inset take nonempty literal strings, not axis symbols. *)
styledLabel[v_, base_Association, limit_:64] := Module[{s},
    require[MatchQ[v, _String | Style[_String, __]] && IntegerQ[limit] && 1 <= limit <= 64];
    s = labelData[HoldComplete[v], limit, base];
    require[s["text"] =!= ""]; s
];
fontExtra[s_, font_:120] := Max[0, Lookup[s, "font", font] - font];
textWidth[s_, unit_, font_:120] := Ceiling[unit StringLength[s["text"]] (1 + fontExtra[s, font]/font)];
textPad[s_, pad_, font_:120] := If[s["text"] === "", 0, pad + Ceiling[fontExtra[s, font]/10]];

escapeXML[s_] := StringReplace[s, {"&" -> "&amp;", "<" -> "&lt;", ">" -> "&gt;"}];
caption["", ___] := "";
caption[s_, x_, y_, anchor_, font_:110, style_:Automatic, vertical_:False] :=
    "<text x=\"" <> number[x] <> "\" y=\"" <> number[y] <> "\" font-size=\"" <>
    number[If[style === Automatic, font, Lookup[style, "font", font]]] <> "\" font-family=\"sans-serif\"" <>
    If[style === Automatic, " fill=\"#343434\"", fill[style] <>
        If[TrueQ[style["bold"]], " font-weight=\"bold\"", ""] <>
        If[TrueQ[style["italic"]], " font-style=\"italic\"", ""]] <>
    " text-anchor=\"" <> anchor <> "\"" <>
    If[vertical, " transform=\"rotate(-90 " <> number[x] <> " " <> number[y] <> ")\"", ""] <>
    ">" <> escapeXML[s] <> "</text>";
labelInk[s_, x_, y_, anchor_, font_:120, vertical_:False] := caption[s["text"], x, y, anchor, font, s, vertical];
segment[x_, y_, u_, v_, style_:Automatic] := "<polyline fill=\"none\" stroke=\"" <>
    If[style === Automatic, "#606060\"", style["color"] <> "\"" <> alpha["stroke", style["opacity"]]] <>
    " stroke-width=\"8\" points=\"" <> number[x] <> "," <> number[y] <> " " <> number[u] <> "," <> number[v] <> "\"/>";

numericText[n_, opts___Rule] := Module[{s},
    require[real[numeric[n]]];
    s = If[IntegerQ[n] && {opts} === {}, number[n], ToString[NumberForm[N[n], 7, opts,
        NumberFormat -> (If[#3 === "", #1, #1 <> "e" <> #3] &)], OutputForm]];
    s = StringReplace[s, {".e" -> "e", "." ~~ EndOfString -> ""}];
    require[StringLength[s] <= 16 && StringMatchQ[s, RegularExpression["-?[0-9]+(\\.[0-9]+)?(e-?[0-9]+)?"]]];
    s
];
tickText[Spacer[0]] := "";
tickText[ScientificForm[n : (_Integer | _Real | _Rational)]] := (
    require[AtomQ[Unevaluated[n]]]; numericText[n, ExponentFunction -> Identity]
);
tickText[s_] := If[NumberQ[s], numericText[s], labelText[s, 16]];
tick[{x_, s_, lengths : {_, _}, color_:Automatic}] := Module[{v = numeric[x]},
    require[real[v]];
    {v, tickText[s], (bounded[#, 0, 0.05] & /@ lengths),
        If[color === Automatic, Automatic, Join[<|"opacity" -> 1|>, paint[color]]]}
];
tick[{x_, s_}] := With[{v = numeric[x]}, require[real[v]]; {v, tickText[s], Automatic, Automatic}];
tick[x_] := {numeric[x], numericText[x], Automatic, Automatic};

(* These are inert descriptors, not generators to apply to a range. Match
   the complete Engine 15 form, including both transform pairs and options. *)
logTicksQ[t_] := MatchQ[t, HoldPattern[Charting`ScaledTicks[{Log, Exp}, {Log, Exp}, "Nice",
    WorkingPrecision -> MachinePrecision, RotateLabel -> 0]]];
logBackQ[t_] := MatchQ[t, HoldPattern[Charting`ScaledFrameTicks[{Log, Exp}]]];

(* The plotted coordinates are already natural logs. Only exact domain
   endpoints can still be symbolic when bounds reads the first PlotRange. *)
axisOptions[opts_] := Module[{range = option[opts, PlotRange, All], ticks},
    If[!MatchQ[range, {{_, _}, {_, _}}] || FreeQ[range, _Log], Return[opts]];
    ticks = axisPair[option[opts, Ticks, Automatic]];
    range = MapThread[If[logTicksQ[#2], Replace[#1,
        v : HoldPattern[Log[_Integer | _Rational] | -Log[_Integer | _Rational]] :> N[v], {1}], #1] &,
        {range, ticks}];
    Prepend[opts, PlotRange -> range]
];

logMarks[range_, count_] := Module[{lo, hi, values, step},
    (* Bound exponentiation before generating even a single candidate. *)
    require[Max[Abs[range]] <= 700];
    {lo, hi} = range/Log[10.];
    values = Which[
        hi - lo < 1, Select[FindDivisions[Exp[range], count], # > 0 &],
        hi - lo < 3, Flatten[Table[{1., 2., 5.} 10.^i, {i, Floor[lo], Floor[hi]}]],
        True, step = Max[1, Ceiling[(Floor[hi] - Ceiling[lo])/count]];
            10.^Range[Ceiling[lo], Floor[hi], step]
    ];
    require[Length[values] <= 64];
    values = Select[values, First[range] <= Log[N[#]] <= Last[range] &];
    require[values =!= {}];
    tickList[({Log[N[#]], #} & /@ values), range, count]
];
tickList[None, _, _] := {};
tickList[Automatic, range_, count_] := tickList[FindDivisions[range, count], range, count];
tickList[values_List, {min_, max_}, _] := (
    require[Length[values] <= 64]; Select[tick /@ values, min <= First[#] <= max &]
);
tickList[t_, range_, count_] := (require[logTicksQ[t]]; logMarks[range, count]);

tickLine[mark_, x_, y_, dx_, dy_, area_, framed_] := Module[{in, out},
    If[mark[[3]] === Automatic,
        If[!framed, Return[If[dx == 0, segment[x, y - 30, x, y + 30], segment[x - 30, y, x + 30, y]]]];
        {in, out} = {40, 0},
        {in, out} = Round[First[area] mark[[3]]];
        require[in <= area . Abs[{dx, dy}]]
    ];
    If[in + out == 0, "", segment[x - dx out, y - dy out, x + dx in, y + dy in, mark[[4]]]]
];
(* Reserve space before the plot width is known, using its upper bound. *)
outset[marks_] := Max[0, Sequence @@ Cases[marks, {_, _, {_, out_}, _} :> Ceiling[imageWidth out]]];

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
            HoldPattern[Charting`ScaledTickValues[{Log, Exp}]], First /@ logMarks[range, divisionCount[k]],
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

autoTicksQ[t_] := t === Automatic || logTicksQ[t];
frameMarks[{front_, back_}, range_, count_] := Module[{a, b},
    require[logTicksQ[front] === logBackQ[back] && !logTicksQ[back]];
    a = tickList[front, range, count];
    b = If[back === front || logBackQ[back], a, tickList[back, range, count]];
    require[Length[Union[First /@ a, First /@ b]] <= 64];
    (* Only automatic top/right ticks omit numbers. MatrixPlot supplies
       labels on both sides, with descending positions for the rows. *)
    If[back === Automatic || logBackQ[back], b = Replace[b, {p_, _, len_, c_} :> {p, "", len, c}, {1}]];
    {a, b}
];

(* Plot expands the shorthand {x,y} to {{left,right},{bottom,top}} and
   may turn None into {} in its first FrameTicks rule. Internally use x,y. *)
frameSpec[opts_, limits_, spec_] := Module[
    {labels, ticks, axisTicks, marks, xHalf, xPad, yPad, pad, offsets, axes = spec["labels"]},
    labels = option[opts, FrameLabel, None];
    labels = Switch[labels, {{_, _}, {_, _}}, Reverse[labels], {_, _}, {#, None} & /@ labels,
        _, {{labels, None}, {None, None}}];
    labels = Map[axisLabel[#, 32] &, labels, {2}];
    ticks = option[opts, FrameTicks, Automatic];
    (* Two lists of two positions or string-labelled pairs are still x,y
       shorthand. A four-side matrix contains whole tick specs at level 2. *)
    ticks = If[MatchQ[ticks, {{_, _}, {_, _}}] && AllTrue[Flatten[ticks, 1],
        MatchQ[#, None | Automatic | Except[{_, _String | _ScientificForm}, _List]] || logTicksQ[#] || logBackQ[#] &],
        Reverse[ticks], {#, #} & /@ axisPair[ticks]];
    (* Chart and log plots repeat the primary frame marks in Ticks. Do
       not silently discard a different set of ticks for an interior axis. *)
    axisTicks = axisPair[option[opts, Ticks, Automatic]];
    Do[require[MatchQ[axisTicks[[k]], Automatic | None | {}] || axisTicks[[k]] === ticks[[k, 1]]], {k, 2}];
    marks = Table[frameMarks[ticks[[k]], limits[[k]], divisionCount[k]], {k, 2}];
    xHalf = Max[4 Max[labelWidth /@ First[marks]], textWidth[Last[axes], 5] + 3];
    xPad = (8 labelWidth[#] + 8 + outset[#] &) /@ Last[marks];
    yPad = {8, 9} + ((If[labelWidth[#] > 0, 13, 0] + outset[#] &) /@ First[marks]);
    pad = {{Max[xHalf, xPad[[1]] + textPad[labels[[2, 1]], 17]], Max[xHalf, xPad[[2]] + textPad[labels[[2, 2]], 15]]},
        {yPad[[1]] + textPad[labels[[1, 1]], 17], yPad[[2]] + textPad[labels[[1, 2]], 14]}};
    offsets = 10 pad[[All, 2]];
    If[First[axes]["text"] =!= "", pad[[1, 2]] += textWidth[First[axes], 8] + 8];
    pad[[2, 2]] += textPad[Last[axes], 22] + textPad[spec["title"], 20, 140];
    <|"frameLabels" -> labels, "marks" -> marks, "padding" -> pad, "auto" -> Map[autoTicksQ, ticks, {2}],
      "labelOffsets" -> {xPad, yPad}, "axisOffsets" -> offsets|>
];

axisSpec[opts_, limits_] := Module[{axes, title, labels, ticks, at, marks, pad, xWidth, yWidth, labelMargin, frame, spec},
    axes = axisPair[option[opts, Axes, False]];
    require[AllTrue[axes, BooleanQ]];
    title = axisLabel[option[opts, PlotLabel, None], 96];
    require[textWidth[title, 9, 140] <= imageWidth - 8];
    labels = option[opts, AxesLabel, None];
    labels = If[ListQ[labels], axisPair[labels], {None, labels}];
    labels = MapThread[axisLabel[If[#1, #2, None], 32] &, {axes, labels}];
    at = axisPair[option[opts, AxesOrigin, Automatic]];
    at = MapThread[Function[{a, range}, If[a === Automatic, Clip[0, range],
        require[real[numeric[a]]]; Clip[N[a], range]]], {at, limits}];
    frame = Switch[option[opts, Frame, False], True | {True, True} | {{True, True}, {True, True}}, True,
        False | {False, False} | {{False, False}, {False, False}}, False, _, reject[]];
    spec = <|"axes" -> axes, "title" -> title, "labels" -> labels, "at" -> at, "frame" -> frame|>;
    If[frame, Return[Join[spec, frameSpec[opts, limits, spec]]]];
    ticks = axisPair[option[opts, Ticks, Automatic]];
    require[MatchQ[option[opts, FrameLabel, None], None | {None, None} | {{None, None}, {None, None}}]];
    marks = Table[If[axes[[k]], tickList[ticks[[k]], limits[[k]], divisionCount[k]], {}], {k, 2}];
    {xWidth, yWidth} = labelWidth /@ marks;
    labelMargin = textWidth[Last[labels], 5] + 3;
    pad = {{Max[labelMargin, 8 yWidth + 8 + outset[Last[marks]], 4 xWidth],
            Max[labelMargin, textWidth[First[labels], 8] + 8, 4 xWidth]},
        {If[First[marks] === {}, 8, 21 + outset[First[marks]]],
            9 + textPad[Last[labels], 13] + textPad[title, 20, 140]}};
    If[axes === {False, False} && title["text"] === "", pad = {{8, 8}, {8, 8}}];
    Join[spec, <|"marks" -> marks, "padding" -> pad, "auto" -> (autoTicksQ /@ ticks), "axisOffsets" -> {0, 0}|>]
];

frameInk[spec_, origin_, area_, lo_, span_] := Module[
    {left, top, right, bottom, cx, cy, xPad, yPad, labels = spec["frameLabels"],
     last, p, half, s, show, x, y, side, extra},
    {left, top} = origin; {right, bottom} = origin + area;
    {cx, cy} = origin + area/2;
    {xPad, yPad} = 10 spec["labelOffsets"];
    StringJoin[
        segment[left, top, right, top], segment[right, top, right, bottom],
        segment[right, bottom, left, bottom], segment[left, bottom, left, top],
        labelInk[labels[[1, 1]], cx, bottom + First[yPad] + 100 + fontExtra[labels[[1, 1]]], "middle"],
        labelInk[labels[[1, 2]], cx, top - Last[yPad] + 10, "middle"],
        labelInk[labels[[2, 1]], left - First[xPad] - 40, cy, "middle", 120, True],
        labelInk[labels[[2, 2]], right + Last[xPad] + 80 + fontExtra[labels[[2, 2]]], cy, "middle", 120, True],
        Table[
            side = spec["marks"][[k, j]];
            extra = 10 outset[side]; last = -Infinity;
            Table[
                s = mark[[2]];
                p = Round[(mark[[1]] - lo[[k]])/span[[k]] area[[k]]];
                half = If[k == 1, 38 StringLength[s], 65];
                show = s =!= "" && (!spec["auto"][[k, j]] || p - half >= last + 30);
                If[show, last = p + half];
                If[k == 1,
                    x = left + p; y = If[j == 1, bottom, top];
                    tickLine[mark, x, y, 0, If[j == 1, -1, 1], area, True] <>
                    If[show, caption[s, x, y + If[j == 1, 150 + extra, -70 - extra], "middle", 110, mark[[4]]], ""],
                    x = If[j == 1, left, right]; y = bottom - p;
                    tickLine[mark, x, y, If[j == 1, 1, -1], 0, area, True] <>
                    If[show, caption[s, x + If[j == 1, -60 - extra, 60 + extra], y + 40,
                        If[j == 1, "end", "start"], 110, mark[[4]]], ""]
                ], {mark, side}], {k, 2}, {j, 2}]]
];

decorations[spec_, origin_, area_, lo_, span_] := Module[
    {left, right, top, bottom, x, y, u, v, axes = spec["axes"], labels = spec["labels"],
     marks = spec["marks"], offsets = spec["axisOffsets"], drawX, drawY, last, p, half, s, extra},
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
        labelInk[spec["title"], 5 imageWidth, 160 + fontExtra[spec["title"], 140], "middle", 140],
        If[drawX, segment[left, y, right, y], ""],
        labelInk[First[labels], right + First[offsets] + 55, y + 40, "start"],
        If[drawY, segment[x, top, x, bottom], ""],
        labelInk[Last[labels], x, top - Last[offsets] - 70, "middle"],
        If[spec["frame"], frameInk[spec, origin, area, lo, span], Table[
            extra = 10 outset[marks[[k]]]; last = -Infinity;
            Table[
                s = mark[[2]];
                p = Round[(mark[[1]] - lo[[k]])/span[[k]] area[[k]]];
                half = If[k == 1, 38 StringLength[s], 65];
                If[spec["auto"][[k]] && (p - half < last + 30 || If[k == 1, drawY && Abs[left + p - x] < half + 40,
                        drawX && Abs[bottom - p - y] < half + 40]), "",
                    last = p + half;
                    If[k == 1,
                        tickLine[mark, left + p, y, 0, -1, area, False] <>
                            caption[s, left + p, y + 150 + extra, "middle", 110, mark[[4]]],
                        tickLine[mark, x, bottom - p, 1, 0, area, False] <>
                            caption[s, x - 60 - extra, bottom - p + 40, "end", 110, mark[[4]]]
                    ]
                ], {mark, marks[[k]]}], {k, 2}]]]
];

End[];
