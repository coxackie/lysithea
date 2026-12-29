(* Static network ink. All distances after projection are tenths of a pixel. *)
Begin["WolframLanguageForJupyter`Graphics`"];

networkHalf["", _] := {0, 0};
networkHalf[text_, font_] := Ceiling[font {(20 + Total[layoutGlyph /@ Characters[text]])/200, 2/3}];
networkEdge[s_] := If[s["edge"] === None, s, Join[s, s["edge"]]];
networkRim[s_] := Module[{edge = networkEdge[s], rim},
    rim = If[s["edge"] === None || Round[1000 edge["opacity"]] == 0, 0, Max[1, Round[10 edge["width"]]]/2];
    require[rim > 0 || (s["face"] =!= None && Round[1000 Join[s, s["face"]]["opacity"]] > 0)]; rim
];

(* Fit fixed ink and relative diameters separately. A singleton has no nearest
   neighbour; use a nominal 100-pixel separation for its relative size. *)
networkProject[xy_, sizes_, rim_, half_, center_, room_, pairs_, minimum_] := Module[
    {v = N[xy], distances, sep, lo, hi, span, fixed, relative, fit, scale, points, auto, radii, outer,
     pair, available, flexible, cap},
    distances = EuclideanDistance @@@ Subsets[v, {2}];
    sep = If[distances === {}, 1., Min[distances]]; require[sep > 0];
    {lo, hi} = Transpose[MinMax /@ Transpose[v]]; span = (hi - lo)/sep;
    fixed = Switch[#, Tiny, 30, Small, 50, Medium, 100, Large, 140, Automatic, 80, _, 0] & /@ sizes;
    relative = If[NumericQ[#], N[#], 0] & /@ sizes;
    If[center, fixed = MapThread[If[#1 === Automatic, Max[#2, Ceiling[Norm[#3] + #4 + 10]], #2] &,
        {sizes, fixed, half, rim}]];
    fit[pad_, diameter_] := MapThread[If[#1 == 0, Infinity, 2 #2/#1] &, {span + diameter, room - pad}];
    scale = Min[If[distances === {}, 1000., 10 imageWidth], fit[Max[fixed + rim], 0],
        fit[Max[rim], Max[relative]], fit[Max /@ Transpose[half], 0]];
    require[scale > 0];
    points = Round[(scale {1, -1} ((# - lo)/sep - span/2)) & /@ v];
    auto = MapThread[#1 === Automatic && (!center || #2 === {0, 0}) &, {sizes, half}];
    radii = Round[MapThread[If[#1, Clip[scale/5, {10, 80}], #2] &, {auto, fixed}] + scale relative/2];
    (* Preserve a short shaft by sharing the remaining space between its
       adjustable disks. Loops and parallel curves do not follow the chord. *)
    Do[
        pair = pairs[[k]]; If[SameQ @@ pair, Continue[]];
        available = Norm[Subtract @@ points[[pair]]] - Total[rim[[pair]]] - 10 - minimum[[k]];
        If[available >= Total[radii[[pair]]] || Count[pairs, pair] > 1, Continue[]];
        flexible = Pick[pair, auto[[pair]]]; If[flexible === {}, Continue[]];
        cap = Floor[(available - Total[radii[[Complement[pair, flexible]]]])/Length[flexible]];
        If[cap >= 10 && cap > Max[rim[[flexible]]], radii[[flexible]] = Min[#, cap] & /@ radii[[flexible]]],
        {k, Length[pairs]}];
    outer = radii + rim;
    require[Min[radii] >= 10 && Min[radii - rim] > 0 && Max[outer] <= Min[room] + 1];
    If[distances =!= {}, require[Min[scale distances/sep - (Total /@ Subsets[outer, {2}])] >= 10]];
    {points, radii}
];

(* A stroke segment is its midpoint, half-vector and ink allowance. Test a
   label box against all segments, or one segment against all other nodes.
   The separating axes are horizontal, vertical and the segment normal. *)
networkSegments[path_, pad_] := With[{d = Differences[path]/2.},
    MapThread[Join[#1, #2, {pad}] &, {Most[path] + d, d}]
];
networkClear[_, _, {}] := True;
networkClear[{x_, y_}, {w_, h_}, {a_, b_, u_, v_, pad_}] := With[
    {dx = x - a, dy = y - b, rx = w + pad, ry = h + pad},
    Total[UnitStep[rx + Abs[u] - Abs[dx]] UnitStep[ry + Abs[v] - Abs[dy]]
        UnitStep[rx Abs[v] + ry Abs[u] - Abs[dx v - dy u]]] == 0
];

networkLoop[p_, r_, side_] := Module[{t = Subdivide[0., 1., 24], h = side (r + 360), w = Min[0.8 r, 80], y},
    y = side Sqrt[r^2 - w^2];
    Transpose[{(1 - t)^3, 3 t (1 - t)^2, 3 t^2 (1 - t), t^3}] .
        {p + {-w, y}, p + {-230, h}, p + {230, h}, p + {w, y}}
];
networkLink[p_, q_, r_, s_, lane_] := Module[{d = Normalize[N[q - p]], n, a, b, c, t},
    require[Norm[q - p] > r + s];
    If[lane == 0, Return[{p + r d, q - s d}]];
    n = lane arrowNormal[d];
    a = p + r Normalize[d + 0.5 n]; b = q + s Normalize[-d + 0.5 n];
    c = (a + b)/2 + 2 Clip[Norm[b - a]/9, {100, 180}] n;
    t = Subdivide[0., 1., 16];
    Transpose[{(1 - t)^2, 2 t (1 - t), t^2}] . {a, c, b}
];

(* Lanes belong to the unordered pair, not the traversal direction. A lone
   link may also bend to bypass an intervening vertex on a straight line. *)
networkRoutes[points_, outer_, edges_, pads_, limit_, placement_] := Module[
    {paths = ConstantArray[{}, Length[edges]], tips = ConstantArray[{}, Length[points]],
     i, j, k, lanes, others, centers, sizes, path, target, directed, gap, best},
    Do[
        {i, j} = Sort[Take[edges[[First[group]]], 2]];
        require[Length[group] <= If[i == j, 2, 3]];
        lanes = If[i == j,
            If[placement === Above, 1, -1] If[Length[group] == 1, {{1, -1}}, {{1}, {-1}}],
            Switch[Length[group], 1, {{0, 1, -1}}, 2, {{-1}, {1}}, 3, {{-1}, {0}, {1}}]];
        others = Complement[Range[Length[points]], {i, j}];
        If[others =!= {}, centers = Transpose[points[[others]]]; sizes = outer[[others]]];
        Do[
            k = group[[m]]; {target, directed} = Rest[edges[[k]]]; best = -1;
            Do[
                path = If[i == j, networkLoop[points[[i]], outer[[i]] + 5, lane],
                    networkLink[points[[i]], points[[j]], outer[[i]] + 5, outer[[j]] + 5, lane]];
                If[Max[(Max /@ Transpose[Abs[path]]) + pads[[k]] - limit] <= 0 &&
                    (others === {} || AllTrue[networkSegments[path, pads[[k]]], networkClear[centers, {sizes, sizes}, #] &]),
                    If[edges[[k, 1]] != i, path = Reverse[path]];
                    If[!directed || tips[[target]] === {}, paths[[k]] = path; Break[]];
                    (* Only search both bends for crowded tips. Keep the best legal
                       route even when no lane fully separates the heads. *)
                    gap = Min[Norm[Last[path] - First[#]]/(pads[[k]] + Last[#]) & /@ tips[[target]]];
                    If[gap > best, paths[[k]] = path; best = gap];
                    If[lane == 0 && gap >= 1/4, Break[]]],
                {lane, lanes[[m]]}];
            require[paths[[k]] =!= {}];
            If[directed, AppendTo[tips[[target]], {Last[paths[[k]]], pads[[k]]}]],
            {m, Length[group]}],
        {group, GatherBy[Range[Length[edges]], Sort[Take[edges[[#]], 2]] &]}];
    paths
];

networkStroke[path_, directed_, style_, pad_, minimum_] := Module[{length = Total[Norm /@ Differences[path]]},
    require[Round[1000 style["opacity"]] > 0 && length >= minimum];
    If[directed,
        require[style["dash"] === {}];
        arrowElement[path, Append[style, "arrowHead" -> Min[3 pad, length/2]]],
        "<polyline fill=\"none\"" <> stroke[style, path] <> pointsAttr[path]]
];

networkVertexSlots[p_, r_, half_, placement_] := Module[{up, down, side, ring},
    up = {0, -1} (r + half + 20); down = -up; side = {1, 0} (r + half + 20);
    p + # & /@ Switch[placement, Above, {up, up + side, up - side}, Below, {down, down + side, down - side},
        Automatic, ring = {up, down, side, -side, up + side, up - side, down + side, down - side}; Join[ring, 2 ring]]
];
networkEdgeSlots[path_, pad_, half_] := Module[{a = First[path], b = Last[path], mid, n, offset},
    mid = If[Length[path] == 2, (a + b)/2, path[[Ceiling[Length[path]/2]]]];
    n = arrowNormal[Normalize[b - a]];
    If[n . (mid - a) < 0, n = -n];
    offset = n (Abs[n] . (half + pad) + 20);
    Join[{mid + offset, mid - offset}, If[Length[path] == 2,
        Flatten[Table[mid + t (b - a)/6 + s offset, {t, {-1, 1}}, {s, {1, -1}}], 1], {}]]
];

networkBox[xy_, edges_, radii_, nodes_, lines_, labels_, edgeLabels_, width_, background_, title_, placement_] :=
Block[{imageWidth = width}, Module[
    {top = If[title === "", 0, 260], limit, pairs, gutter, room, half, rim, styles, directed, pads, minimum,
     points, radius, outer, paths, segments, boxes, place, text, body, low, high, height, shift},
    limit = {5 width, (10240 - top)/2} - 60;
    require[First[networkHalf[title, 140]] <= First[limit]];
    half = networkHalf[#, 120] & /@ labels; rim = networkRim /@ nodes;
    pairs = Sort[Take[#, 2]] & /@ edges;
    gutter = Which[!DuplicateFreeQ[pairs], 210, AnyTrue[pairs, Equal @@ # &], 120, True, 0];
    (* Prefer a square plot, allowing 24 pixels per vertex for tall networks.
       Only the hard limit needs to reserve space for loops and outer labels. *)
    room = {First[limit] - gutter, Min[5 Max[width, 24 Length[xy]] - 60, Last[limit] - 600]};
    styles = networkEdge /@ lines; directed = Last /@ edges;
    pads = MapThread[If[#1, Max[30, 10 #2["width"]], Max[1, Round[10 #2["width"]]]/2] &, {directed, styles}];
    minimum = MapThread[Max[2 #3, If[#1, 40 #2["width"], 10]] &, {directed, styles, pads}];
    {points, radius} = networkProject[xy, radii, rim, half, placement === Center, room, pairs, minimum];
    outer = radius + rim;
    paths = networkRoutes[points, outer, edges, pads, limit, placement];
    (* Graph extraction already charged both endpoints of every edge. *)
    vertexCount += Total[Length /@ paths] - 2 Length[edges]; require[vertexCount <= 10000];
    segments = If[paths === {}, {}, Transpose[Join @@ MapThread[networkSegments, {paths, pads}]]];
    (* Test one candidate against all previous boxes in two vector operations. *)
    boxes = Join[Transpose[points], {outer, outer}];
    place[label_, {w_, h_}, slots_, font_] := Module[{p},
        p = SelectFirst[slots, Function[q, Max[Abs[q] + {w, h} - limit] <= 0 &&
            Total[UnitStep[w + boxes[[3]] - Abs[First[q] - boxes[[1]]]]
                  UnitStep[h + boxes[[4]] - Abs[Last[q] - boxes[[2]]]]] == 0 && networkClear[q, {w, h}, segments]]];
        require[ListQ[p]]; boxes = MapThread[Append, {boxes, Join[p, {w, h}]}];
        caption[label, First[p], Last[p] + font/3, "middle", font]
    ];
    text = StringJoin[Table[Which[
        labels[[i]] === "", "",
        placement === Center,
            require[Norm[half[[i]]] + rim[[i]] <= radius[[i]]];
            caption[labels[[i]], points[[i, 1]], points[[i, 2]] + 40, "middle", 120],
        True, place[labels[[i]], half[[i]], networkVertexSlots[points[[i]], outer[[i]], half[[i]], placement], 120]],
        {i, Length[points]}],
        Table[If[edgeLabels[[i]] === "", "", With[{size = networkHalf[edgeLabels[[i]], 110]},
            place[edgeLabels[[i]], size, networkEdgeSlots[paths[[i]], pads[[i]], size], 110]]], {i, Length[edges]}]];
    {low, high} = MinMax[Flatten[{boxes[[2]] - boxes[[4]], boxes[[2]] + boxes[[4]],
        MapThread[MinMax[#1[[All, 2]]] + {-1, 1} #2 &, {paths, pads}]}]];
    height = Max[80, Ceiling[(top + high - low + 120)/10]];
    shift = Round[(10 height + top - high - low)/2];
    body = StringJoin[MapThread[networkStroke, {paths, directed, styles, pads, minimum}],
        MapThread[boxElement[Disk, {#1 - #2, #1 + #2}, #3] &, {points, radius, nodes}]];
    (* A light keyline keeps text legible on dark fills without blanking a
       rectangle of the drawing. Only caption writes the supplied strings. *)
    layoutBox[{width, height}, background <> "<g transform=\"translate(" <> number[5 width] <> " " <> number[shift] <> ")\">" <>
        body <> "<g xml:space=\"preserve\" paint-order=\"stroke\" stroke=\"#fff\" stroke-width=\"22\" stroke-linejoin=\"round\">" <>
        text <> caption[title, 0, 180 - shift, "middle", 140] <> "</g></g>"]
]];

End[];
