(* Convert evaluated Graphics3D geometry to a Plotly figure. Never resample a
   plot, change its options or replace the symbolic value in Out. *)
Begin["WolframLanguageForJupyter`Mesh3D`"];

reject[] := Throw[$Failed, unsupported];
require[test_] := If[!TrueQ[test], reject[]];

(* Never invoke a symbol's user-defined numeric approximation. *)
scalarQ[x_] := MatchQ[x, _Integer | _Rational | _Real];
triples[p_] := Module[{v},
    require[ListQ[p] && 0 < Length[p] <= 20000 && Dimensions[p] === {Length[p], 3} && MatrixQ[p, RealValuedNumberQ]];
    v = N[p, MachinePrecision];
    require[MatrixQ[v, MachineNumberQ] && Max[Abs[v]] <= 10^9]; v
];
channel[x_] := (require[scalarQ[x] && 0 <= x <= 1]; IntegerString[Round[255 x], 16, 2]);
color[RGBColor[r_, g_, b_, a_:1]] := (require[scalarQ[a] && a == 1]; "#" <> channel[r] <> channel[g] <> channel[b]);
color[GrayLevel[g_, a_:1]] := color[RGBColor[g, g, g, a]];

directive[s_, Directive[parts___]] := Fold[directive, s, {parts}];
directive[s_, c : (_RGBColor | _GrayLevel)] := With[{rgb = color[c]}, require[StringQ[rgb]]; ReplacePart[s, 1 -> rgb]];
(* Show on a boundary mesh can supply a matching fill and edge color. *)
directive[s_, Directive[{c_RGBColor, EdgeForm[{e_RGBColor}]}]] := (require[c === e]; directive[s, c]);
(* Width must stay positive when a native viewer narrows it to binary32. *)
directive[s_, AbsoluteThickness[w_]] := (require[scalarQ[w] && 10^-45 <= w <= 32]; ReplacePart[s, 2 -> N[w]]);
(* Marker coverage uses the squared diameter in binary32. *)
directive[s_, AbsolutePointSize[d_]] := (require[scalarQ[d] && 2^-63 <= d <= 64]; ReplacePart[s, 3 -> N[d]]);
(* Plotly marker sizes are pixels. Use the default 360-point graphic for relative sizes. *)
directive[s_, PointSize[d_]] := (require[scalarQ[d]]; directive[s, AbsolutePointSize[360 d]]);
directive[s_, Opacity[a_]] := (require[scalarQ[a] && a == 1]; s);
directive[s_, EdgeForm[] | EdgeForm[None]] := s;
(* The previews use their own lighting. Accept the built-in plot light rig,
   not arbitrary user materials or texture coordinates. *)
directive[s_, Specularity[GrayLevel[1], 3]] := s;
directive[s_, HoldPattern[Lighting -> (Automatic | "Neutral")]] := s;
directive[s_, HoldPattern[Lighting -> {{"Ambient", _RGBColor}, {"Directional", _RGBColor, _ImageScaled}..}]] := s;
directive[_, _] := reject[];

store[pts_] := Module[{offset = vertexCount},
    vertexCount += Length[pts]; require[vertexCount <= 20000];
    Sow[triples[pts], vertexTag]; offset
];
saveFaces[rows_, style_] := Sow[{First[style], rows, closedSolid}, faceTag];
checkedIndices[ids_] := (require[Min[ids] >= 1 && Max[ids] <= groupSize]; ids + offset);

(* Plot generators already group indexed faces by arity. Keep those blocks
   intact through validation and traversal, including the group-local offset. *)
collectBlock[rows_, style_] := Module[{width = Length[First[rows]]},
    require[3 <= width <= 16];
    indexCount += Length[rows] width; require[indexCount <= 120000];
    saveFaces[checkedIndices[Developer`ToPackedArray[rows]], style]
];
collect[kind_, path_List, style_] := Module[{n = Length[path], ids},
    require[Switch[kind, Polygon, 3 <= n <= 16, Point, n > 0, Line, n >= 2]];
    indexCount += n; require[indexCount <= 120000];
    ids = If[indexed,
        require[VectorQ[path, IntegerQ]]; checkedIndices[path],
        Range[n] + store[path]
    ];
    Switch[kind, Polygon, saveFaces[{ids}, style],
        Point, require[++pathCount <= 1024]; Sow[{{First[style], Last[style]}, ids}, pointTag],
        Line, require[++pathCount <= 1024]; Sow[{Take[style, 2], ids}, lineTag]]
];
collect[___] := reject[];

(* Traverse drawable arguments, not arbitrary subexpressions. Reject a whole
   scene on any unhandled primitive instead of silently cherry-picking faces. *)
walk[list_List, style_] := (Fold[walk[#2, #1] &, style, list]; style);
walk[GraphicsGroup[body_], style_] := (walk[body, style]; style);
walk[Annotation[body_, _String], style_] := (walk[body, style]; style);
walk[Style[body_, parts__], style_] := (walk[body, Fold[directive, style, {parts}]]; style);
(* A vertex palette belongs to one complete GraphicsComplex. Plot3D emits
   numeric RGB triples, whereas explicit graphics usually contain colors. *)
vertexColor[{r_, g_, b_}] := "#" <> channel[r] <> channel[g] <> channel[b];
vertexColor[c_] := With[{v = color[c]}, require[StringQ[v]]; v];
walk[GraphicsComplex[pts_List, body_, opts___], style_] := Module[{rules = {opts}, palette, normals},
    require[!indexed && Length[rules] <= 2 && AllTrue[rules, MatchQ[#, HoldPattern[(VertexColors | VertexNormals) -> _List]] &] &&
        DuplicateFreeQ[First /@ rules]];
    normals = option[rules, VertexNormals, None];
    If[normals =!= None, require[Length[triples[normals]] == Length[pts]]];
    palette = option[rules, VertexColors, None];
    If[palette =!= None,
        require[vertexCount == 0 && Length[palette] == Length[pts] <= 20000];
        vertexPaint = vertexColor /@ palette];
    Block[{indexed = True, groupSize = Length[pts], offset = store[pts]}, walk[body, style]];
    style
];
walk[Point[p_], style_] := (
    require[vertexPaint === None];
    collect[Point, If[If[indexed, IntegerQ[p], VectorQ[p]], {p}, p], style]; style
);
walk[Line[p_List, VertexColors -> None], style_] := Block[{vertexPaint = None}, walk[Line[p], style]];
walk[shape : (Polygon[rows_List] | Line[rows_List]), style_] := (
    require[Length[rows] > 0 && (Head[shape] === Polygon || vertexPaint === None)];
    Which[
        indexed && Head[shape] === Polygon && MatrixQ[rows, IntegerQ], collectBlock[rows, style],
        If[indexed, VectorQ[rows], MatrixQ[rows]], collect[Head[shape], rows, style],
        True, Scan[collect[Head[shape], #, style] &, rows]
    ];
    style
);
walk[item_, style_] := directive[style, item];

(* Project along the dominant component of the oriented area vector. Using
   XY unconditionally would lose vertical faces and folded surfaces. *)
turn[a_, b_, c_] := (b[[1]] - a[[1]]) (c[[2]] - a[[2]]) - (b[[2]] - a[[2]]) (c[[1]] - a[[1]]);
sameSide[a_, b_, c_, d_] := With[{u = turn[a, b, c], v = turn[a, b, d]},
    (u > eps && v > eps) || (u < -eps && v < -eps)
];
simple[uv_] := Module[{n = Length[uv], a, b, c, d},
    Do[If[i == 1 && j == n, Continue[]];
        {a, b, c, d} = uv[[{i, i + 1, j, Mod[j, n] + 1}]];
        require[sameSide[a, b, c, d] || sameSide[c, d, a, b] ||
            Or @@ Thread[Max /@ Transpose[{a, b}] < Min /@ Transpose[{c, d}]] ||
            Or @@ Thread[Max /@ Transpose[{c, d}] < Min /@ Transpose[{a, b}]]],
        {i, n - 2}, {j, i + 2, n}]
];

(* For a simple polygon, clip only convex ears with no other vertex in
   or on the ear. The final triangle must retain the original winding too. *)
ears[ids_, uv_, sign_] := Module[{ring = Range[Length[ids]], result = {}, cut, tri, a, b, c},
    While[Length[ring] > 3,
        cut = False;
        Do[
            tri = Take[ring, 3]; {a, b, c} = uv[[tri]];
            If[sign turn[a, b, c] > eps && AllTrue[Drop[ring, 3], Function[k,
                sign turn[a, b, uv[[k]]] < -eps || sign turn[b, c, uv[[k]]] < -eps ||
                sign turn[c, a, uv[[k]]] < -eps]],
                AppendTo[result, ids[[tri]]]; ring = Delete[ring, 2]; cut = True; Break[]
            ];
            ring = RotateLeft[ring], {Length[ring]}];
        require[cut]
    ];
    require[sign Apply[turn, uv[[ring]]] > eps]; Append[result, ids[[ring]]]
];

triangulate[face_] := Module[{ids = face, xyz, differences, normal, axis, uv, scale},
    xyz = points[[ids]];
    (* Engine plot meshes contain consecutive samples that coincide to roundoff.
       Collapse them locally only, never weld the global vertex or seam table. *)
    differences = xyz - RotateLeft[xyz];
    ids = Pick[ids, (# . # > 10.^-26 &) /@ differences];
    If[Length[ids] < 3, Return[{}]];
    xyz = points[[ids]];
    xyz = xyz - ConstantArray[First[xyz], Length[xyz]];
    scale = Max[Abs[xyz]]; require[scale > 0]; xyz = xyz/scale;
    If[Length[ids] == 3,
        If[Max[Abs[Cross[xyz[[2]], xyz[[3]]]]] == 0, Return[{}]];
        Return[{ids}]
    ];
    normal = Total[MapThread[Cross, {xyz, RotateLeft[xyz]}]];
    axis = First[Ordering[Abs[normal], -1]]; require[Abs[normal[[axis]]] > eps];
    uv = xyz[[All, {{2, 3}, {3, 1}, {1, 2}}[[axis]]]];
    simple[uv]; ears[ids, uv, Sign[normal[[axis]]]]
];

(* Certify the common case without changing the choice of diagonal. If every
   ordered triple has the same strict projected orientation, the ring is simple
   and convex and ears[] always cuts {1,i,i+1}. Use a wider margin than eps;
   uncertain edges, projections or turns go to the original algorithm. Cache
   only the WVM code, never user data. No system compiler or extra process. *)
fanKernel[] := fanKernel[] = Compile[{{pts, _Real, 2}, {faces, _Integer, 2}},
    Module[{width = Length[faces[[1]]], ids = faces[[1]], n = 0, used = 0,
            out = Table[0, {Length[faces] (Length[faces[[1]]] - 2)}, {3}],
            xyz = Table[0., {Length[faces[[1]]]}, {3}], safe = True, a = 0, b = 0,
            d = 0., distance = 0., scale = 0., normal = {0., 0., 0.},
            axis = 1, u = 1, v = 2, area = 0., margin = 1.*^-11},
        Do[
            n = 0; safe = True;
            Do[
                a = faces[[row, i]]; b = faces[[row, Mod[i, width] + 1]];
                distance = 0.;
                Do[d = pts[[a, k]] - pts[[b, k]]; distance += d*d, {k, 3}];
                (* Match the local collapse in triangulate, deferring ties. *)
                If[distance > 1.000001*^-26, n++; ids[[n]] = a,
                    If[distance >= 9.99999*^-27, safe = False]],
                {i, width}];
            If[n >= 3 && safe,
                (* Reuse the scratch matrix. The first translated row stays zero. *)
                scale = 0.; a = ids[[1]];
                Do[d = pts[[ids[[i]], k]] - pts[[a, k]];
                    xyz[[i, k]] = d; scale = Max[scale, Abs[d]], {i, 2, n}, {k, 3}];
                If[scale <= 0., safe = False,
                    Do[xyz[[i, k]] = xyz[[i, k]] / scale, {i, 2, n}, {k, 3}];
                    (* Sum the cross products without allocating per-edge vectors. *)
                    axis = 1;
                    Do[u = Mod[k, 3] + 1; v = Mod[u, 3] + 1; area = 0.;
                        Do[area += xyz[[i,u]] xyz[[i+1,v]] - xyz[[i,v]] xyz[[i+1,u]], {i, 2, n-1}];
                        normal[[k]] = area;
                        If[Abs[area] > Abs[normal[[axis]]], axis = k], {k, 3}];
                    u = Mod[axis, 3] + 1; v = Mod[u, 3] + 1;
                    If[Abs[normal[[axis]]] <= margin ||
                       (n > 3 && Abs[normal[[axis]]] - Max[Abs[normal[[u]]], Abs[normal[[v]]]] <= margin),
                       safe = False];
                    If[n > 3, Do[
                        area = (xyz[[j,u]] - xyz[[i,u]]) (xyz[[k,v]] - xyz[[i,v]]) -
                               (xyz[[j,v]] - xyz[[i,v]]) (xyz[[k,u]] - xyz[[i,u]]);
                        If[Sign[normal[[axis]]] area <= margin, safe = False],
                        {i, n-2}, {j, i+1, n-1}, {k, j+1, n}]]
                ]
            ];
            If[safe,
                Do[used++; out[[used, 1]] = ids[[1]]; out[[used, 2]] = ids[[i]];
                    out[[used, 3]] = ids[[i+1]], {i, 2, n-1}],
                used++; out[[used, 1]] = -row],
            {row, Length[faces]}];
        Take[out, used]
    ], CompilationTarget -> "WVM"];

triangulateBlock[faces_] := Module[{rows},
    If[Length[faces] < 2 || Length[First[faces]] > 6, Return[Join @@ (triangulate /@ faces)]];
    rows = fanKernel[][points, faces];
    require[ListQ[rows]];
    (* Negative row numbers are placeholders, never vertex indices. Splice
       the exact result at that position, including zero or multiple faces. *)
    If[Min[rows] < 0,
        Replace[rows, {j_?Negative, 0, 0} :> Sequence @@ triangulate[faces[[-j]]], {1}], rows]
];

(* Show and the plot generators can emit several rules for the same option.
   The first wins. Never apply user rules or resolve options via AbsoluteOptions:
   even obtaining a tick list that way can call notebook code. *)
option[opts_, key_, default_] := FirstCase[opts, HoldPattern[key -> v_] :> v, default];
perAxis[v_List] := (require[Length[v] == 3]; v);
perAxis[v_] := ConstantArray[v, 3];
vector[v_] := AssociationThread[{"x", "y", "z"}, v];
number[x_] := Module[{v},
    require[scalarQ[x] || MatchQ[x, Pi | HoldPattern[Times[_Integer | _Rational | _Real, Pi]]]];
    v = N[x, MachinePrecision]; require[MachineNumberQ[v] && Abs[v] <= 10^9]; v
];

(* Scaled padding is a fraction of the FINAL width, not the raw data span. *)
pad[None, _] := {0, 0};
pad[Automatic, automatic_] := {0, If[automatic, .02, 0]};
pad[Scaled[x_], _] := {0, number[x]};
pad[x_, _] := {number[x], 0};
axisRange[spec_, bounds_, padding_] := Module[{automatic, limits, sides, fixed, scaled, width},
    automatic = MatchQ[spec, All | Full | Automatic];
    limits = If[automatic,
        If[First[bounds] == Last[bounds],
            With[{v = First[bounds]}, v + {-1., 1.} If[v == 0, 1., Abs[v]]], bounds],
        require[ListQ[spec] && Length[spec] == 2]; number /@ spec
    ];
    (* Padding must not rescue a range that actually clips a face or line. *)
    require[First[limits] < Last[limits] && First[limits] <= First[bounds] && Last[bounds] <= Last[limits]];
    sides = If[ListQ[padding], padding, {padding, padding}]; require[Length[sides] == 2];
    {fixed, scaled} = Transpose[pad[#, automatic] & /@ sides];
    require[Min[fixed, scaled] >= 0 && Total[scaled] < 1];
    width = (Last[limits] - First[limits] + Total[fixed])/(1 - Total[scaled]);
    limits += {-1, 1} (fixed + scaled width);
    require[Max[Abs[limits]] <= 10^9];
    {Min[First[limits], First[bounds]], Max[Last[limits], Last[bounds]]}
];
ranges[opts_, xyz_] := Module[{spec = option[opts, PlotRange, All], padding},
    If[scalarQ[spec], spec = ConstantArray[{-spec, spec}, 3]];
    If[ListQ[spec] && Length[spec] == 2, spec = {All, All, spec}];
    padding = perAxis[option[opts, PlotRangePadding, Automatic]];
    MapThread[axisRange, {perAxis[spec], MinMax /@ Transpose[xyz], padding}]
];

(* Plot3D wraps labels, sometimes twice. Only inspect literal atoms under
   HoldForm; never release a held expression or run a symbol's formatter. *)
canCheckLabels = MemberQ[Attributes[System`Private`HasUpEvaluationsQ], HoldAllComplete];
plain[HoldComplete[None | Automatic | Spacer[0]]] := "";
plain[HoldComplete[HoldForm[s_]]] := plain[HoldComplete[s]];
plain[HoldComplete[s : Except[String[___], _String]]] := s;
plain[HoldComplete[s : Except[Symbol[___], _Symbol]]] := (
    require[System`Private`HasUpEvaluationsQ[s] === False]; SymbolName[Unevaluated[s]]
);
plain[HoldComplete[n : Except[Integer[___] | Real[___], _Integer | _Real]]] := numericLabel[n];
plain[HoldComplete[Rational[a : Except[Integer[___], _Integer], b : Except[Integer[___], _Integer]]]] := (
    require[b != 0]; numericLabel[a/b]
);
numericLabel[n_] := StringReplace[ToString[number[n], InputForm],
    {".*^" -> "e", "*^" -> "e", "." ~~ EndOfString -> ""}];
plain[_] := reject[];
label[value_] := Module[{s = plain[HoldComplete[value]]},
    require[StringLength[s] <= 128 && Length[ToCharacterCode[s, "UTF-8"]] <= 128 &&
        StringFreeQ[s, RegularExpression["[\\p{C}\\p{Zl}\\p{Zp}<>&$]"]] &&
        (* Wolfram maps some private-use glyphs to printable characters for regex matching. *)
        AllTrue[ToCharacterCode[s, "Unicode"], # < 16^^E000 || 16^^F900 <= # < 16^^F0000 &]];
    s
];
tick[{x_, text_}] := {number[x], label[text]};
tick[x_] := With[{v = number[x]}, {v, label[v]}];
marks[None, _] := {};
marks[Automatic, limits_] := marks[FindDivisions[limits, 5], limits];
marks[values_List, {lo_, hi_}] := (
    require[Length[values] <= 64]; Select[tick /@ values, lo <= First[#] <= hi &]
);
marks[_, _] := reject[];
axis[visible_, title_, ticks_, limits_] := Module[{rows, draw},
    require[BooleanQ[visible]];
    rows = If[!visible && ticks === Automatic, {}, marks[ticks, limits]];
    draw = visible && rows =!= {};
    Join[<|"visible" -> visible, "showline" -> visible, "showgrid" -> False,
        "showticklabels" -> (draw && AnyTrue[rows, Last[#] =!= "" &]),
        "ticks" -> If[draw, "outside", ""], "range" -> limits, "title" -> <|"text" -> label[title]|>|>,
        If[draw, <|"tickmode" -> "array", "tickvals" -> rows[[All, 1]], "ticktext" -> rows[[All, 2]]|>, <||>]]
];

aspect[Automatic | {Automatic, Automatic, Automatic}, _] := <|"aspectmode" -> "data"|>;
aspect[ratios_List, limits_] := Module[{sizes},
    sizes = MapThread[If[#1 === Automatic, Last[#2] - First[#2], number[#1]] &, {perAxis[ratios], limits}];
    require[Min[sizes] > 0]; <|"aspectmode" -> "manual", "aspectratio" -> vector[sizes]|>
];
aspect[_, _] := reject[];
camera[opts_] := Module[{view, eye, up, projection},
    up = number /@ perAxis[option[opts, ViewVertical, {0, 0, 1}]];
    require[up[[1]] == up[[2]] == 0 && Last[up] > 0];
    view = option[opts, ViewPoint, Automatic];
    view = Switch[view,
        Automatic, {1.3, -2.4, 2.}, Front, {0, -2, 0}, Back, {0, 2, 0},
        Left, {-2, 0, 0}, Right, {2, 0, 0}, _List, view, _, reject[]];
    (* Match the default Wolfram direction at roughly Plotly's default distance.
       A polar view needs a different up vector and cannot use this profile. *)
    eye = .65 (number /@ perAxis[view]);
    require[Norm[Take[eye, 2]] > 10^-6 Max[1, Norm[eye]]];
    projection = Switch[option[opts, ViewProjection, Automatic],
        Automatic | "Perspective", "perspective", "Orthographic", "orthographic", _, reject[]];
    <|"eye" -> vector[eye], "up" -> vector[{0, 0, 1}], "center" -> vector[{0, 0, 0}],
        "projection" -> <|"type" -> projection|>|>
];

settings[opts_, xyz_] := Module[{limits, axes, titles, ticks, background, boxed, specs},
    Do[require[MatchQ[rule,
        HoldPattern[DisplayFunction -> Identity] | HoldPattern[DisplayFunction :> Identity] |
        HoldPattern[PlotInteractivity -> Automatic] | HoldPattern[PlotInteractivity :> $PlotInteractivity] |
        HoldPattern[(Axes | AxesLabel | Ticks | Background | BoxRatios | Boxed | ViewPoint | ViewProjection |
            ViewVertical | ImagePadding | ImageSize | PlotRange | PlotRangePadding | Method | FaceGridsStyle) -> _] |
        HoldPattern[AxesOrigin -> (Automatic | {Automatic, Automatic, Automatic})] |
        HoldPattern[(AxesEdge | ViewCenter | ViewAngle) -> Automatic] |
        HoldPattern[Lighting -> "Neutral"] |
        HoldPattern[Lighting -> {{"Ambient", _GrayLevel}, {"Directional", _GrayLevel, _ImageScaled}..}] |
        HoldPattern[FaceGrids -> None]
    ]], {rule, opts}];
    limits = ranges[opts, xyz];
    axes = perAxis[option[opts, Axes, False]];
    titles = option[opts, AxesLabel, None];
    titles = If[ListQ[titles], perAxis[titles], {None, None, titles}];
    ticks = option[opts, Ticks, Automatic];
    specs = MapThread[axis, {axes, titles, perAxis[If[ticks === {}, None, ticks]], limits}];
    background = option[opts, Background, None];
    background = If[MatchQ[background, None | Automatic], "#ffffff", color[background]];
    boxed = option[opts, Boxed, True]; require[StringQ[background] && BooleanQ[boxed]];
    <|"scene" -> Join[<|"bgcolor" -> background, "camera" -> camera[opts]|>,
        AssociationThread[{"xaxis", "yaxis", "zaxis"}, specs],
        aspect[option[opts, BoxRatios, Automatic], limits]], "meta" -> <|"sceneBox" -> boxed|>|>
];

lineTrace[paths_, xyz_] := Module[{style = paths[[1, 1]], coordinates},
    coordinates = xyz[[Last[#]]] & /@ paths;
    require[AnyTrue[coordinates, !Apply[SameQ, #] &]];
    coordinates = If[Length[paths] == 1, First[coordinates], Join @@ Riffle[coordinates, {{{Null, Null, Null}}}]];
    Join[<|"type" -> "scatter3d", "mode" -> "lines", "showlegend" -> False,
        "line" -> <|"color" -> First[style], "width" -> Last[style]|>|>,
        AssociationThread[{"x", "y", "z"}, Transpose[coordinates]]]
];

pointTrace[sets_, xyz_] := Module[{style = sets[[1, 1]], ids = Join @@ sets[[All, 2]]},
    Join[<|"type" -> "scatter3d", "mode" -> "markers", "showlegend" -> False,
        "marker" -> <|"color" -> First[style], "size" -> Last[style]|>|>,
        AssociationThread[{"x", "y", "z"}, Transpose[xyz[[ids]]]]]
];
scatter[{}, _, _] := {};
scatter[{paths_}, xyz_, build_] := Module[{groups = SplitBy[paths, First]},
    (* A null separator between paths is a sample too. Points have no such gaps. *)
    traces += Length[groups]; samples += Total[Length /@ paths[[All, 2]]] +
        If[build === lineTrace, Length[paths] - Length[groups], 0];
    require[traces <= 32 && samples <= 65536];
    build[#, xyz] & /@ groups
];

triangulateFaces[{_, rows_, closed_}] := With[{result = triangulateBlock[rows]},
    (* Never collapse a cap or a wall of a closed solid as a plot seam. *)
    If[closed, require[Length[result] == Length[rows] (Length[First[rows]] - 2)]];
    result
];

(* Bind colors after triangulation. A polygon can produce several triangles
   or collapse to none. Keep the compact uniform form for ordinary surfaces. *)
solidTrace[faces_, xyz_] := Module[{blocks, colors, triangles, paint, extent},
    extent = Max[Subtract @@ Reverse[MinMax[#]] & /@ Transpose[xyz]];
    require[extent > 0]; points = (xyz - ConstantArray[First[xyz], Length[xyz]])/extent;
    blocks = triangulateFaces /@ faces;
    triangles = Join @@ blocks;
    require[0 < Length[triangles] <= 40000];
    colors = faces[[All, 1]];
    paint = Which[
        vertexPaint =!= None, require[Length[vertexPaint] == Length[xyz] && SameQ @@ colors]; <|"vertexcolor" -> vertexPaint|>,
        SameQ @@ colors, <|"color" -> First[colors]|>,
        True, <|"facecolor" -> Join @@ MapThread[ConstantArray, {colors, Length /@ blocks}]|>];
    Join[<|"type" -> "mesh3d"|>, paint, AssociationThread[{"x", "y", "z"}, Transpose[xyz]],
        AssociationThread[{"i", "j", "k"}, Transpose[triangles - 1]]]
];

scene[Graphics3D[body_, opts___]] := Catch[Block[{indexed = False, closedSolid = False, vertexCount = 0, indexCount = 0,
    pathCount = 0, traces = 0, samples = 0, vertexPaint = None, points, eps = 10.^-13},
    Module[{blocks, polygons, paths, dots, xyz, layout, data, extrema},
    require[LeafCount[HoldComplete[body, opts]] <= 250000 && Depth[HoldComplete[body, opts]] <= 48];
    (* Check before extracting lists: even a numeric predicate can call an upvalue. *)
    require[canCheckLabels && FreeQ[HoldComplete[body, opts], s : Except[List, _Symbol] /;
        MatchQ[HoldComplete[s], HoldComplete[Evaluate | CompoundExpression | Symbol[___]]] ||
        (System`Private`HasUpEvaluationsQ[s] =!= False && !MatchQ[HoldComplete[s],
            HoldComplete[GraphicsComplex | GraphicsGroup | Polygon | Style]]), Infinity, Heads -> True]];
    {blocks, polygons, paths, dots, extrema} = Last[Reap[walk[body, {"#dddddd", 1., 6.}],
        {vertexTag, faceTag, lineTag, pointTag, extentTag}]];
    require[Length[blocks] == 1 && !(polygons === paths === dots === {})];
    xyz = Join @@ First[blocks];
    layout = settings[Flatten[{opts}], If[extrema === {}, xyz, Join[xyz, First[extrema]]]];
    require[vertexPaint === None || polygons =!= {}];
    data = Join[scatter[paths, xyz, lineTrace], scatter[dots, xyz, pointTrace]];
    If[polygons =!= {}, PrependTo[data, solidTrace[First[polygons], xyz]]];
    <|"data" -> data, "layout" -> layout|>
]], unsupported];

preview[g : Graphics3D[_, ___]] := Block[{$AllowInternet = False},
    Quiet[TimeConstrained[MemoryConstrained[scene[g], 128 2^20, $Failed], 5, $Failed]]
];
preview[_] := $Failed;

End[];
Get[FileNameJoin[{DirectoryName[$InputFileName], "Graphics3DPrimitives.wl"}]];
