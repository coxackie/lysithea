(* Paint a tessellated band once, not once per antialiased cell. *)
Begin["WolframLanguageForJupyter`Graphics`"];

walk[GraphicsGroup[{Polygon[triangles_List]}], style_] := walkBand[{triangles}, style];
(* RegionPlot and ContourPlot also group clipped cells by increasing arity. *)
walk[GraphicsGroup[{Polygon[t_List], Polygon[q_List]}], style_] := walkBand[{t, q}, style];
walk[GraphicsGroup[{Polygon[t_List], Polygon[q_List], Polygon[p_List]}], style_] := walkBand[{t, q, p}, style];

(* Test all ordered triples (at most ten) to accept only strictly convex cells.
   Small nonzero turns matter near a contour passing through a sample. *)
bandTurn[{a_, b_, c_}] := With[{u = b - a, v = c - a}, u[[1]] v[[2]] - u[[2]] v[[1]]];
bandFace[ids_] := With[{turns = bandTurn /@ Subsets[vertices[[ids]], {3}]},
    Which[TrueQ[Min[turns] > 0], ids, TrueQ[Max[turns] < 0], Reverse[ids], True, $Failed]
];

bandBoundary[rows_] := Module[{faces = bandFace /@ rows, edges, rim},
    If[MemberQ[faces, $Failed], Return[None]];
    edges = Transpose[{Flatten[faces], Flatten[RotateLeft /@ faces]}];
    (* Set subtraction is safe only if no directed edge occurs twice. *)
    If[!DuplicateFreeQ[edges], Return[None]];
    rim = Complement[edges, Reverse /@ edges];
    If[Length[rim] == Length[edges], None, rim]
];

walkBand[blocks_, style_] := Module[{rim = None, from, to, next, loops},
    If[vertices =!= None && style["edge"] === None && style["face"] =!= None &&
        And @@ MapIndexed[MatrixQ[#1, IntegerQ] && Dimensions[#1] === {Length[#1], 2 + First[#2]} &, blocks],
        (* Charge each input n-gon as n-2 triangles, but draw only the rim. *)
        bandCount += Dot[Length /@ blocks, Range[Length[blocks]]];
        require[bandCount <= 8192];
        require[Min[blocks] >= 1 && Max[blocks] <= Length[vertices]];
        rim = bandBoundary[Join @@ blocks]
    ];
    If[rim === None, Return[walk[Polygon /@ blocks, style]]];
    require[3 <= Length[rim] && vertexCount + Length[rim] <= 10000];
    {from, to} = Transpose[rim];
    (* Complement sorted edges by start. Match each end to the start of the
       same rank, using every edge once even where loops touch at a vertex. *)
    next = Ordering[Ordering[to]];
    require[from[[next]] === to];
    loops = First[PermutationCycles[next]];
    require[Total[Length /@ loops] == Length[rim]];
    collect[Polygon, from, Append[style, "bandLoops" -> loops]]; style
];

element[{Polygon, points_, s : KeyValuePattern["bandLoops" -> loops_]}, project_] := Module[{xy, path},
    xy = StringRiffle[number /@ project[#], ","] & /@ points;
    path = StringJoin[("M" <> StringRiffle[xy[[#]], " "] <> "Z") & /@ loops];
    "<path fill-rule=\"nonzero\"" <> fill[Join[s, s["face"]]] <> " d=\"" <> path <> "\"/>"
];

End[];
