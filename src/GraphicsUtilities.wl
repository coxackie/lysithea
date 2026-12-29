(* Display evaluated two-dimensional graphics without calling the front end.
   Reject the entire graphic if a visible primitive or option is unsupported. *)
Get[FileNameJoin[{DirectoryName[$InputFileName], "GraphicsAxes.wl"}]];
Begin["WolframLanguageForJupyter`Graphics`"];

reject[] := Throw[$Failed, unsupported];
require[test_] := If[!TrueQ[test], reject[]];
real[x_] := MatchQ[x, _Real | _Integer] && TrueQ[Abs[x] <= 10^9];
(* N on a symbolic coordinate could invoke a notebook-defined numeric rule. *)
numeric[x_] := (
    require[FreeQ[x, Except[List | Rational | Times | Plus | Power | Pi | E | GoldenRatio, _Symbol],
        {0, Infinity}, Heads -> True]];
    N[x]
);
bounded[x_, low_, high_] := With[{n = numeric[x]}, require[real[n] && low <= n <= high]; n];
unit[x_] := bounded[x, 0, 1];
number[x_] := With[{n = Round[x]}, require[IntegerQ[n]]; If[n < 0, "-", ""] <> IntegerString[Abs[n]]];

(* Only directives, never drawable objects, may occur inside a style. Face
   and edge overrides are resolved against the enclosing style at draw time. *)
initialStyle[width_] := <|"color" -> "#000000", "opacity" -> 1, "width" -> 1, "dash" -> {},
    "diameter" -> 0.015 width, "face" -> <||>, "edge" -> None|>;
paint[RGBColor[r_, g_, b_]] := <|"color" -> ("#" <> StringJoin[
    IntegerString[Round[255 unit[#]], 16, 2] & /@ {r, g, b}])|>;
paint[RGBColor[r_, g_, b_, a_]] := Join[paint[RGBColor[r, g, b]], <|"opacity" -> unit[a]|>];
paint[GrayLevel[g_, a___]] := paint[RGBColor[g, g, g, a]];
paint[Hue[h_]] := paint[Hue[h, 1, 1]];
paint[Hue[h_, s_, b_]] := With[{rgb = ColorConvert[Hue[unit[h], unit[s], unit[b]], "RGB"]},
    require[MatchQ[rgb, _RGBColor]]; paint[rgb]
];
paint[Hue[h_, s_, b_, a_]] := Join[paint[Hue[h, s, b]], <|"opacity" -> unit[a]|>];
(* The supplied Lab colour may lie outside sRGB. Clip only after conversion. *)
labRGB[LABColor[l_, a_, b_]] := Module[{rgb},
    rgb = ColorConvert[LABColor[unit[l], bounded[a, -1.5, 1.5], bounded[b, -1.5, 1.5]], "RGB"];
    require[MatchQ[rgb, RGBColor[_?real, _?real, _?real]]];
    Clip[List @@ rgb, {0, 1}]
];
paint[c : LABColor[_, _, _]] := paint[RGBColor @@ labRGB[c]];
paint[LABColor[l_, a_, b_, alpha_]] := Append[paint[LABColor[l, a, b]], "opacity" -> unit[alpha]];
paint[_] := reject[];

(* Numeric relative sizes refer to the image width. Named sizes (including
   Thick, Dashed and Dotted) use representative pixel sizes, not FE metrics. *)
relative[x_, sizes_] := Switch[x, Tiny, sizes[[1]], Small, sizes[[2]], Medium, sizes[[3]],
    Large, sizes[[4]], _, imageWidth unit[x]];
positive[x_] := (require[x > 0]; x);
form[spec_, keys_] := Module[{patch},
    If[spec === None, Return[None]];
    patch = Fold[directive, <||>, If[ListQ[spec], spec, {spec}]];
    require[Complement[Keys[patch], keys] === {}]; patch
];
directive[s_, Directive[items___]] := Fold[directive, s, {items}];
directive[s_, c : (_RGBColor | _GrayLevel | _Hue | _LABColor)] := Join[s, paint[c]];
directive[s_, CapForm[None | "Butt"]] := s;
directive[s_, Opacity[a_]] := Join[s, <|"opacity" -> unit[a]|>];
directive[s_, Opacity[a_, c_]] := directive[Join[s, paint[c]], Opacity[a]];
directive[s_, Thickness[w_]] := Join[s, <|"width" -> positive[relative[w, {0.5, 1, 2, 3}]]|>];
directive[s_, AbsoluteThickness[w_]] := Join[s, <|"width" -> positive[bounded[w, 0, 32]]|>];
directive[s_, PointSize[d_]] := Join[s, <|"diameter" -> positive[relative[d, {2, 4, 6, 8}]]|>];
directive[s_, AbsolutePointSize[d_]] := Join[s, <|"diameter" -> positive[bounded[d, 0, 128]]|>];
directive[s_, (kind : Dashing | AbsoluteDashing)[spec_]] := Module[{dash = If[ListQ[spec], spec, {spec}]},
    require[Length[dash] <= 16];
    dash = If[kind === Dashing, relative[#, {2, 5, 8, 12}], bounded[#, 0, 2048]] & /@ dash;
    dash = Round[10 dash];
    require[dash === {} || Total[dash] > 0];
    Join[s, <|"dash" -> dash|>]
];
directive[s_, FaceForm[spec_:None]] := Join[s, <|"face" -> form[spec, {"color", "opacity"}]|>];
directive[s_, EdgeForm[spec_:None]] := Join[s, <|"edge" -> form[spec, {"color", "opacity", "width", "dash"}]|>];
directive[_, _] := reject[];

pair[pt_] := With[{v = numeric[pt]}, require[VectorQ[v, real] && Length[v] == 2]; v];
coordinates[pts_] := With[{xy = numeric[pts]},
    require[MatrixQ[xy, real] && Dimensions[xy] === {Length[xy], 2}]; xy
];
collect[kind_, path_List, style_] := Module[{xy},
    require[Length[path] >= Switch[kind, Polygon, 3, Point | Text, 1, Line | Arrow | Disk | Circle | Rectangle | Raster, 2]];
    vertexCount += Length[path];
    require[vertexCount <= 10000];
    xy = If[vertices === None, coordinates[path],
        require[VectorQ[path, IntegerQ] && Min[path] >= 1 && Max[path] <= Length[vertices]];
        vertices[[path]]
    ];
    Sow[If[transform === None, {kind, xy, style}, transformShape[kind, xy, style]], primitives]
];
collect[___] := reject[];

(* Annotation metadata can repeat the entire plot. Only walk the drawable
   argument. Lists, wrappers and indexed groups do not leak style changes. *)
walk[list_List, style_] := (Fold[walk[#2, #1] &, style, list]; style);
walk[Annotation[body_, __], style_] := walk[body, style];
walk[GraphicsGroup[body_List], style_] := walk[body, style];
walk[Style[body_, items__], style_] := (walk[body, Fold[directive, style, {items}]]; style);
walk[GraphicsComplex[pts_List, body_], style_] := (
    require[vertices === None && 0 < Length[pts] <= 10000];
    Block[{vertices = coordinates[pts]}, walk[body, style]]; style
);
walk[shape : (Line[_] | Polygon[_] | Point[_]), style_] := Module[
    {kind = Head[shape], data = First[shape], indexed = vertices =!= None},
    If[kind === Point && If[indexed, IntegerQ[data], VectorQ[data]], data = {data}];
    require[ListQ[data] && Length[data] > 0];
    If[kind === Point || If[indexed, VectorQ[data, IntegerQ], MatrixQ[data]],
        collect[kind, data, style],
        Scan[collect[kind, #, style] &, data]
    ];
    style
];
(* Store opposite corners so automatic ranges include the entire shape, not
   just its center. These forms take literal coordinates, not complex indices. *)
walk[(kind : Disk | Circle)[center_, radius_:1], style_] := Module[{c, r},
    require[vertices === None];
    c = pair[center]; r = pair[axisPair[radius]];
    require[Min[r] > 0];
    collect[kind, {c - r, c + r}, style]; style
];
walk[Rectangle[p_], style_] := walk[Rectangle[p, pair[p] + 1], style];
walk[Rectangle[p_, q_], style_] := (
    require[vertices === None]; collect[Rectangle, {p, q}, style]; style
);
walk[(Text | Inset)[value_, p_], style_] := (
    require[vertices === None];
    collect[Text, {p}, styledLabel[value, style]]; style
);
walk[item_, style_] := directive[style, item];

(* Generated plots repeat options. Like Wolfram option lookup, use the first
   rule, not the last. Never evaluate delayed metadata to obtain layout. *)
option[opts_, key_, default_] := FirstCase[opts, HoldPattern[key -> v_] :> v, default];
settings[HoldComplete[Graphics[body_, rules___]]] := Module[{opts = Flatten[{rules}]},
    Do[require[MatchQ[rule,
        HoldPattern[(PlotRange | PlotRangeClipping | PlotRangePadding | ImagePadding | ImageSize | AspectRatio) -> _] |
        HoldPattern[(Axes | AxesOrigin | Ticks | AxesLabel | PlotLabel | Prolog | Epilog) -> _] |
        HoldPattern[(Background | Frame | FrameLabel | FrameTicks | GridLines | GridLinesStyle) -> _] |
        HoldPattern[DefaultBaseStyle -> {"PlotGraphics", "Graphics"}] |
        HoldPattern[DisplayFunction -> Identity] | HoldPattern[DisplayFunction :> Identity] |
        HoldPattern[(Method | PlotInteractivity) -> _] |
        (* PolarPlot's cursor readout is not part of the static drawing. *)
        HoldPattern[CoordinatesToolOptions -> {"DisplayFunction" -> _Function, "CopiedValueFunction" -> _Function}] |
        HoldPattern[PlotInteractivity :> _]
    ]], {rule, opts}];
    If[MatchQ[HoldComplete[body], HoldComplete[_Raster]] && option[opts, Frame, False] === Automatic, PrependTo[opts, Frame -> True]];
    axisOptions[opts]
];

(* Axis pairs are {{left,right},{bottom,top}}. Range padding changes data
   limits; image padding reserves pixels outside the resulting plot viewport. *)
sides[value_] := Module[{pair = If[ListQ[value], value, {value, value}]},
    require[Length[pair] == 2];
    If[ListQ[#], require[Length[#] == 2]; #, {#, #}] & /@ pair
];
rangePad[x_, span_] := Switch[x, None | Automatic, 0, Scaled[_], unit[First[x]] span,
    _, bounded[x, 0, 10^9]];
axis[range_, extent_, padding_] := Module[{limits, span},
    (* PolarPlot expands automatic limits into a pair per axis. *)
    limits = If[MatchQ[range, All | Automatic | {All, All} | {Automatic, Automatic}],
        If[First[extent] == Last[extent], First[extent] + {-0.5, 0.5}, extent], numeric[range]];
    require[VectorQ[limits, real] && Length[limits] == 2];
    span = Last[limits] - First[limits];
    require[span > 10^-12];
    limits + {-1, 1} (rangePad[#, span] & /@ padding)
];
bounds[opts_, shapes_] := Module[{range = option[opts, PlotRange, All], extents, pts},
    If[MemberQ[{All, Automatic}, range], range = {range, range}];
    require[ListQ[range] && Length[range] == 2];
    If[FreeQ[range, All | Automatic] && VectorQ[numeric[range], real], range = {All, range}];
    pts = Join @@ shapes[[All, 2]];

    extents = If[pts === {}, {{0, 1}, {0, 1}}, MinMax /@ Transpose[pts]];
    MapThread[axis, {range, extents, sides[option[opts, PlotRangePadding, Automatic]]}]
];
size[opts_] := Module[{spec = option[opts, ImageSize, Automatic]},
    If[spec === Automatic, spec = 360];
    If[!ListQ[spec], spec = {spec, Automatic}];
    require[Length[spec] == 2];
    {Round[bounded[First[spec], 32, 2048]],
        If[Last[spec] === Automatic, Automatic, Round[bounded[Last[spec], 32, 2048]]]}
];
layout[opts_, height_, span_, automaticPad_] := Module[{h = height, aspect, ratio, pad, margins, origin, area, fit},
    pad = MapIndexed[Switch[#1, All | Automatic, Extract[automaticPad, #2], None, 0, _, bounded[#1, 0, 2048]] &,
        sides[option[opts, ImagePadding, All]], {2}];
    margins = Total /@ pad;
    aspect = option[opts, AspectRatio, Automatic];
    If[aspect === Full, require[h =!= Automatic],
        ratio = If[aspect === Automatic, Last[span]/First[span], numeric[aspect]];
        require[real[ratio] && ratio > 0];
        If[h === Automatic,
            (* Preserve equal data units for Automatic, and G1-A's outer
               image ratio for an explicit scalar AspectRatio. *)
            h = If[aspect === Automatic, (imageWidth - First[margins]) ratio + Last[margins], imageWidth ratio];
            h = Round[bounded[h, 32, 2048]]
        ]
    ];
    origin = {pad[[1, 1]], pad[[2, 2]]};
    area = {imageWidth, h} - margins;
    If[height =!= Automatic && aspect =!= Full,
        fit = Min[First[area], Last[area]/ratio] {1, ratio};
        origin += (area - fit)/2; area = fit
    ];
    require[Min[area] >= 1];
    {h, Round[10 origin], Round[10 (origin + area)] - Round[10 origin]}
];

(* Integer tenths of a pixel. Only fixed markup, validated numbers and
   generated colours enter the SVG, never formatted notebook strings. *)
alpha[key_, a_] := With[{n = Round[1000 a]},
    If[n == 1000, "", " " <> key <> "-opacity=\"0." <> IntegerString[n, 10, 3] <> "\""]
];
fill[s_] := " fill=\"" <> s["color"] <> "\"" <> alpha["fill", s["opacity"]];
stroke[s_, xy_] := Module[{dash = s["dash"], attrs},
    attrs = " stroke=\"" <> s["color"] <> "\" stroke-width=\"" <> number[Max[1, 10 s["width"]]] <> "\"" <>
        alpha["stroke", s["opacity"]];
    If[dash === {}, Return[attrs]];
    (* Bound work in the rasterizer even for very long off-screen segments. *)
    dashCount += Ceiling[Total[Abs[Differences[xy]], 2] Length[dash]/Total[dash]];
    require[dashCount <= 100000];
    attrs <> " stroke-dasharray=\"" <> StringRiffle[number /@ dash, " "] <> "\"" <>
        If[MemberQ[dash, 0], " stroke-linecap=\"round\"", ""]
];
canvas[background_] := "<rect width=\"100%\" height=\"100%\"" <> Switch[background,
    Automatic, " fill=\"#fff\"", None, " fill=\"none\"",
    _, fill[Join[<|"opacity" -> 1|>, paint[background]]]] <> "/>";
solid[s_, xy_] := If[s["face"] === None, " fill=\"none\"", fill[Join[s, s["face"]]]] <>
    If[s["edge"] === None, "", stroke[Join[s, s["edge"]], Append[xy, First[xy]]]];
pointsAttr[xy_] := " points=\"" <> StringRiffle[(number[First[#]] <> "," <> number[Last[#]]) & /@ xy, " "] <> "\"/>";
boxElement[kind_, xy_, s_] := Module[{x, y, w, h, perimeter, attrs},
    {x, y} = MapThread[Min, xy];
    {w, h} = Abs[Subtract @@ xy];
    require[Min[w, h] > 0];
    If[kind === Rectangle,
        Return["<rect x=\"" <> number[x] <> "\" y=\"" <> number[y] <> "\" width=\"" <> number[w] <>
            "\" height=\"" <> number[h] <> "\"" <> solid[s, xy] <> "/>"]];
    (* The closed two-corner Manhattan length bounds the ellipse perimeter. *)
    perimeter = Append[xy, First[xy]];
    attrs = " cx=\"" <> number[x + w/2] <> "\" cy=\"" <> number[y + h/2] <> "\"";
    If[w == h, "<circle" <> attrs <> " r=\"" <> number[Max[1, w/2]],
        "<ellipse" <> attrs <> " rx=\"" <> number[Max[1, w/2]] <> "\" ry=\"" <> number[Max[1, h/2]]] <> "\"" <>
        If[kind === Circle, " fill=\"none\"" <> stroke[s, perimeter], solid[s, xy]] <> "/>"
];

element[{kind_, points_, s_}, project_] := Module[{xy = project /@ points, attrs},
    If[MemberQ[{Disk, Circle, Rectangle}, kind], Return[boxElement[kind, xy, s]]];
    If[kind === Arrow, Return[arrowElement[xy, s]]];
    If[kind === Text, Return[labelInk[s, xy[[1, 1]], xy[[1, 2]] + Lookup[s, "font", 120]/3, "middle"]]];
    If[kind === Point,
        attrs = " r=\"" <> number[Max[1, 5 s["diameter"]]] <> "\"" <> fill[s] <> "/>";
        Return[StringJoin[("<circle cx=\"" <> number[First[#]] <> "\" cy=\"" <> number[Last[#]] <> "\"" <> attrs) & /@ xy]]
    ];
    If[kind === Line, Return["<polyline fill=\"none\"" <> stroke[s, xy] <> pointsAttr[xy]]];
    "<polygon" <> solid[s, xy] <> pointsAttr[xy]
];
viewport[body_, origin_, area_] := "<svg overflow=\"hidden\" x=\"" <> number[First[origin]] <> "\" y=\"" <> number[Last[origin]] <>
    "\" width=\"" <> number[First[area]] <> "\" height=\"" <> number[Last[area]] <> "\">" <> body <> "</svg>";

layer[{}] := {};
layer[body_] := Flatten[Last[Reap[walk[body, initialStyle[imageWidth]], primitives]], 1];

(* Projection is local to a panel. Work counters and the deadline belong
   to the entire result, including all nested insets and repeated panels. *)
svg[g : HoldComplete[Graphics[ink_, ___]]] := Block[{arcError = {0., 0.}, vertices = None, transform = None, imageWidth}, Module[
    {opts, shapes, limits, height, lo, span, origin, area, clip, project, body, axes, grid, background},
    require[++panelCount <= 16];
    (* Check before extracting either settings or geometry: even constructing
       a list or testing a coordinate can dispatch an operand's upvalues. *)
    require[canCheckLabels && FreeQ[g, _Evaluate | _CompoundExpression |
        (s_Symbol /; System`Private`HasUpEvaluationsQ[s] =!= False && !MatchQ[HoldComplete[s],
            HoldComplete[Graphics | GraphicsGroup | GraphicsComplex | Polygon | Raster | Inset | Text |
                GeometricTransformation | TransformationFunction | Rotate | Style | Tooltip | LightDarkSwitched |
                Legended | Column | Grid | DirectedInfinity | NumericQ]]), Infinity, Heads -> True]];
    opts = settings[g];
    {imageWidth, height} = size[opts];
    background = canvas[option[opts, Background, Automatic]];
    clip = option[opts, PlotRangeClipping, False];
    require[BooleanQ[clip]];
    shapes = layer[ink];
    require[Length[shapes] > 0];
    limits = bounds[opts, shapes];
    (* Decorations share the budget and viewport but never set the data range. *)
    shapes = Join[layer[option[opts, Prolog, {}]], shapes, layer[option[opts, Epilog, {}]]];
    lo = limits[[All, 1]];
    span = limits[[All, 2]] - lo;
    axes = axisSpec[opts, limits];
    {height, origin, area} = layout[opts, height, span, axes["padding"]];
    drawRatio = Max[drawRatio, Max[arcError area/span]/5, Max[imageWidth, height]/20480];
    require[drawRatio <= 1];
    project[v_] := Module[{u = (v - lo)/span},
        require[VectorQ[u, real] && Max[Abs[u]] < 1000];
        Round[If[clip, {0, 0}, origin] + {First[u], 1 - Last[u]} area]
    ];
    grid = gridLines[opts, limits, area];
    body = Block[{viewArea = area, viewStart = If[clip, {0, 0}, origin], viewSpan = span},
        StringJoin[element[#, project] & /@ shapes]];
    (* Always clip grid ink to the plot. A nested viewport preserves stroke
       widths, partial markers and dash phase without IDs or URLs. *)
    body = If[clip, viewport[grid <> body, origin, area],
        If[grid === "", "", viewport[grid, origin, area]] <> body];
    body = body <> decorations[axes, origin, area, lo, span];
    layoutBox[{imageWidth, height}, background <> body]
]];

End[];

Scan[Get[FileNameJoin[{DirectoryName[$InputFileName], #}]] &,
    {"GraphicsArrows.wl", "GraphicsBands.wl", "GraphicsCharts.wl", "GraphicsCurves.wl",
     "GraphicsDecorations.wl", "GraphicsDensity.wl", "GraphicsGraphPlot.wl", "GraphicsGraphs.wl",
     "GraphicsInsets.wl", "GraphicsLayout.wl", "GraphicsLegends.wl", "GraphicsNetwork.wl", "GraphicsPanels.wl",
     "GraphicsRaster.wl", "GraphicsText.wl", "GraphicsTransforms.wl"}];
