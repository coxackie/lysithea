(* Sample in data space so bounds, projection, clipping and paint stay on the
   ordinary Line/Polygon path. Only collect charges the generated vertices. *)
Begin["WolframLanguageForJupyter`Graphics`"];

walk[(kind : Circle | Disk)[center_, radius_, angles : {_, _}], style_] := Module[
    {c, r, a, b, quadrant = N[Pi/2], t, xy, steps, error},
    require[vertices === None];
    c = pair[center]; r = pair[axisPair[radius]]; {a, b} = pair[angles];
    require[Min[r] > 0 && Max[Abs[{a, b}]] <= 1000 && 0 < b - a < 2 Pi];
    (* Include every axis extremum, even on a short arc crossing zero. *)
    steps = Max[64, Ceiling[64 (b - a)]];
    (* Bound chord error by the second derivative, including magnification
       from an explicit PlotRange. Check against half a pixel after layout. *)
    error = r ((b - a)/steps)^2/8;
    If[transform =!= None, error = Abs[First[transform]] . error];
    arcError = MapThread[Max, {arcError, error}];
    t = Union[Subdivide[a, b, steps], quadrant Range[Ceiling[a/quadrant], Floor[b/quadrant]]];
    xy = (c + r Chop[{Cos[#], Sin[#]}, 10^-13] &) /@ t;
    require[AllTrue[Transpose[xy], Min[#] < Max[#] &]];
    If[kind === Disk, collect[Polygon, Prepend[xy, c], style], collect[Line, xy, style]];
    style
];

(* Interior stationary parameters of one component, given the first
   differences of its Bezier controls. Use the product for the smaller root. *)
curveTurns[{a_, b_}] := If[a b < 0, {a/(a - b)}, {}];
curveTurns[{a_, b_, c_}] := Module[{k = a - 2 b + c, d = b^2 - a c, q},
    If[k == 0, Return[curveTurns[{a, c}]]];
    If[d <= 0, Return[{}]];
    q = a - b + If[a < b, -1, 1] Sqrt[d];
    Select[{q/k, a/q}, 0 < # < 1 &]
];

(* Only extrema and endpoints affect bounds. The SVG retains the actual
   Bézier controls, even for a narrow, highly magnified clipping window. *)
curveExtrema[p_] := Module[{v = Transpose[Differences[p]], t, u},
    require[Max[Abs[v]] > 0];
    t = Union[{1.}, curveTurns[First[v]], curveTurns[Last[v]]];
    u = 1 - t;
    Transpose[If[Length[p] == 3, {u^2, 2 u t, t^2},
        {u^3, 3 u^2 t, 3 u t^2, t^3}]] . p
];

(* Open uniform knot insertion. Cubic end handles use half intervals,
   interior handles use thirds. Each join bisects its adjacent handles. *)
splineSpans[p_, degree_] := Module[{handles, joins},
    If[Length[p] == degree + 1, Return[{p}]];
    handles = If[degree == 2, List /@ p[[2 ;; -2]],
        Join[{{p[[2]], Mean[p[[2 ;; 3]]]}},
            ({{2, 1}, {1, 2}} . #/3 & /@ Partition[p[[3 ;; -3]], 2, 1]),
            {{Mean[p[[-3 ;; -2]]], p[[-2]]}}]];
    joins = (Most[handles[[All, -1]]] + Rest[handles[[All, 1]]])/2;
    MapThread[Join[{#1}, #2, {#3}] &, {Prepend[joins, First[p]], handles, Append[joins, Last[p]]}]
];

walk[(kind : BezierCurve | BSplineCurve)[pts_List, opts___], style_] := Module[
    {n = Length[pts], degree, count, p, spans, path, extrema},
    require[vertices === None];
    degree = Switch[{opts}, {} | {SplineDegree -> Automatic}, If[kind === BezierCurve && n == 3, 2, 3],
        {SplineDegree -> 2}, 2, {SplineDegree -> 3}, 3, _, reject[]];
    require[n > degree];
    count = If[kind === BezierCurve, (n - 1)/degree, n - degree];
    require[IntegerQ[count] && vertexCount + 1 + count degree <= 10000];
    p = coordinates[pts];
    If[transform =!= None, p = transformShape[Line, p, style][[2]]];
    spans = If[kind === BezierCurve, Partition[p, degree + 1, degree], splineSpans[p, degree]];
    path = Prepend[Join @@ (Rest /@ spans), First[p]];
    extrema = Prepend[Join @@ (curveExtrema /@ spans), First[p]];
    vertexCount += Max[0, Length[path] - Length[extrema]];
    Block[{transform = None}, collect[Line, extrema, Append[style, "curve" -> {degree, path}]]];
    style
];

element[{Line, _, s : KeyValuePattern["curve" -> {degree_, path_}]}, project_] := Module[{xy, points},
    xy = project /@ path;
    points = StringRiffle[number /@ #, ","] & /@ xy;
    "<path fill=\"none\"" <> stroke[s, xy] <> " d=\"M" <> First[points] <> If[degree == 2, "Q", "C"] <>
        StringRiffle[Rest[points], " "] <> "\"/>"
];

End[];
