(* Static chart ink from evaluated Graphics, not front-end interactions. *)
Begin["WolframLanguageForJupyter`Graphics`"];

(* Match the generated envelopes under hold. In particular, the summary grid
   contains NumberFormat functions. Never extract it or the hover style. *)
walk[HoldPattern[Tooltip[StatusArea[bar_, _Integer | _Real], Style[_Integer | _Real, {}]]], s_] :=
    chartHover[HoldComplete[bar], s];
walk[HoldPattern[Tooltip[mouse_Charting`DelayedMouseEffect, Style[_Column, {TooltipStyle -> _List}],
        TooltipStyle -> _List]], s_] := chartHover[HoldComplete[mouse], s];
walk[HoldPattern[Tooltip[contour : {_Directive, __Line}, _Integer | _Real | _Rational]], s_] :=
    chartInk[HoldComplete[contour], s];

chartHover[HoldComplete[{m_Charting`DelayedMouseEffect}], s_] := chartHover[HoldComplete[m], s];
chartHover[HoldComplete[Charting`DelayedMouseEffect[body : (_Rectangle | _GraphicsGroup |
        {Annotation[_GraphicsGroup, {{_, _}, {_, _}}, "BoundingBox"]}), {"Style", _EdgeForm}]], s_] :=
    chartInk[HoldComplete[body], s];
chartHover[_, _] := reject[];

(* A held first argument is not necessarily evaluated data. Check heads as
   well as leaves before passing anything to the ordinary geometry checks. *)
chartInk[h : HoldComplete[body_], s_] := (
    require[FreeQ[h, Except[HoldComplete | List | Rational | Rule | Rectangle | RoundingRadius |
        GraphicsGroup | Annotation | GeometricTransformation | Polygon | Line | Inset | Style |
        Directive | EdgeForm | GrayLevel | RGBColor | LightDarkSwitched | CapForm | Opacity |
        AbsoluteThickness | Antialiasing | True, _Symbol], {0, Infinity}, Heads -> True]];
    (* The SVG canvas is light. The box outlier is a Wolfram-font dot, not
       printable text; keep its position and approximate its ink diameter. *)
    walk[body /. {
        HoldPattern[LightDarkSwitched[light_RGBColor, _RGBColor]] :> light,
        HoldPattern[Inset[Style["\:f750", 10, c_GrayLevel], p_List]] :> {c, AbsolutePointSize[5], Point[p]}
    }, s]; s
);

walk[HoldPattern[Rectangle[p_List, q_List, ("RoundingRadius" | RoundingRadius) -> (0 | 0.)]], s_] :=
    walk[Rectangle[p, q], s];
walk[HoldPattern[Antialiasing -> (True | False)], s_] := s;
directive[s_, {items___Directive}] := Fold[directive, s, {items}];

(* BarChart draws the category axis itself. Keep its named styles local and
   project offsets in screen units, never as part of the data extents. *)
walk[Style[body_List, "GraphicsAxes"], s_] := (
    walk[body, Join[s, <|"chartAxis" -> True, "color" -> "#606060"|>]]; s
);
walk[Style[body_List, "GraphicsTicks" | "GraphicsLabel"], s : KeyValuePattern["chartAxis" -> True]] := walk[body, s];
walk[Line[{p_List, Offset[d_List, q_List]}], s_] := Module[{delta = pair[d]},
    require[vertices === None && p === q && Max[Abs[delta]] <= 32];
    collect[Line, {p, q}, Append[s, "chartOffset" -> Round[10 {1, -1} delta]]]; s
];
element[{Line, {p_, q_}, s : KeyValuePattern["chartOffset" -> delta_]}, project_] :=
    With[{xy = {project[p], project[q] + delta}}, "<polyline fill=\"none\"" <> stroke[s, xy] <> pointsAttr[xy]];
walk[Text[t_String, Offset[{0, -2}, p_List], {0, 1}, {1, 0}], s : KeyValuePattern["chartAxis" -> True]] := (
    require[vertices === None]; collect[Text, {p}, Append[s, "chartLabel" -> labelText[t, 32]]]; s
);
element[{Text, {p_}, s : KeyValuePattern["chartLabel" -> t_]}, project_] := With[{xy = project[p]},
    caption[t, First[xy], Last[xy] + 110, "middle", 110, s]
];

(* Around emits an empty shaft and a set of offset caps, both with an
   identity rotation. Do not make empty Line valid in general. *)
walk[Rotate[Line[parts : {{_List, _Offset}...}], 0., pivot_List], s_] := (
    require[vertices === None]; pair[pivot]; Scan[walk[Line[#], s] &, parts]; s
);

End[];
