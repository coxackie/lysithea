(* Tessellate literal, evaluated solids into the scene's indexed face collector. *)
Begin["WolframLanguageForJupyter`Mesh3D`"];

solidBlock[verts_, faces_, style_] := (
    Block[{indexed = True, closedSolid = True, groupSize = Length[verts], offset = store[verts]}, collectBlock[faces, style]];
    style
);
solidRadius[r_] := Module[{v},
    require[scalarQ[r]]; v = N[r, MachinePrecision];
    require[MachineNumberQ[v] && 0 < v <= 10^9]; v
];

(* Each ring contributes two triangles per side, including the two end fans.
   The scene also checks the aggregate after triangulating arbitrary polygons. *)
ringBudget[n_, count_, copies_:1] := With[{size = n count},
    require[!indexed && vertexCount + copies (size + 2) <= 20000 && indexCount + 6 copies size <= 120000]
];
ringFaces[n_, count_] := Module[{a = Range[n], b, strip, last = n (count - 1)},
    b = RotateLeft[a];
    strip = Join[Transpose[{a, b, b + n}], Transpose[{a, b + n, a + n}]];
    Join[Transpose[{b, a, ConstantArray[last + n + 1, n]}],
        Flatten[Table[strip + i n, {i, 0, count - 2}], 1],
        Transpose[{a + last, b + last, ConstantArray[last + n + 2, n]}]]
];
translated[p_, rows_] := ConstantArray[p, Length[rows]] + rows;
radials[dir_, n_] := Module[{u, t = (2. Pi/n) Range[0, n - 1]},
    u = Normalize[Cross[dir, UnitVector[3, First[Ordering[Abs[dir], 1]]]]];
    Transpose[{Cos[t], Sin[t]}] . {u, Cross[dir, u]}
];

(* Two quarter-turn samples span the exact ellipse, including miter cuts.
   Check its extrema, not just the sampled polygon, against explicit ranges. *)
ringBounds[center_, rays_] := With[{span = Sqrt[First[rays]^2 + rays[[1 + Length[rays]/4]]^2]},
    Sow[center - span, extentTag]; Sow[center + span, extentTag]
];

walk[Sphere[c_List, radius_:1], style_] := Module[
    {centers, r, n = 24, z = {0., 0., 1.}, xy, rings, verts, faces},
    centers = If[Length[c] == 3 && !ListQ[First[c]], {c}, c];
    ringBudget[n, n/2 - 1, Length[centers]];
    centers = triples[centers]; r = solidRadius[radius];
    require[r > 10.^-11 Max[Abs[centers]]];
    xy = radials[z, n];
    rings = Table[translated[Sin[t] z, Cos[t] xy], {t, (2. Pi/n) Range[1 - n/4, n/4 - 1]}];
    verts = r Join[Flatten[rings, 1], {-z, z}]; faces = ringFaces[n, Length[rings]];
    Scan[solidBlock[translated[#, verts], faces, style] &, centers]; style
];

walk[Cuboid[corners__List], style_] := Module[{p = {corners}, bounds},
    require[!indexed && Length[p] <= 2]; p = triples[p];
    If[Length[p] == 1, p = Append[p, First[p] + 1.]];
    bounds = MinMax /@ Transpose[p];
    require[Min[Abs[Last[p] - First[p]]] > 10.^-12 Max[Abs[p]]];
    solidBlock[Tuples[bounds], {{1, 2, 4, 3}, {5, 7, 8, 6}, {1, 5, 6, 2},
        {3, 4, 8, 7}, {1, 3, 7, 5}, {2, 6, 8, 4}}, style]
];

walk[Cylinder[p : {_List, _List}, r_:1], style_] := axial[Cylinder, p, solidRadius[r], style];
walk[Cone[p : {_List, _List}, r_:1], style_] := axial[Cone, p, solidRadius[r], style];
walk[Arrow[p : {_List, _List}], style_] := axial[Arrow, p, Automatic, style];
walk[Arrow[Tube[p : {_List, _List}, r_]], style_] := axial[Arrow, p, solidRadius[r], style];

axial[kind_, ends_, radius_, style_] := Module[{a, b, h, r, n = 24, count, rays, base, neck, rings},
    count = Switch[kind, Cone, 1, Cylinder, 2, Arrow, 3]; ringBudget[n, count];
    {a, b} = triples[ends]; h = Norm[b - a]; r = If[radius === Automatic, h/60, radius];
    require[Min[h, r] > 10.^-11 Max[Abs[a], Abs[b], r]];
    rays = r radials[(b - a)/h, n]; base = translated[a, rays]; ringBounds[a, rays];
    rings = Switch[kind,
        Cone, {base},
        Cylinder, ringBounds[b, rays]; {base, translated[b, rays]},
        (* Two concentric rings form the exposed shoulder, not overlapping caps. *)
        Arrow, neck = a + .8 (b - a); ringBounds[neck, 3 rays];
            {base, translated[neck, rays], translated[neck, 3 rays]}];
    solidBlock[Join[Flatten[rings, 1], {a, b}], ringFaces[n, count], style]
];

(* Intersect the incoming generators with the angle bisector, then project
   onto the next cross section. This transports the frame without twisting
   and gives both segments the very same ring of vertices at the bend. *)
walk[Tube[path_List, radius_], style_] := Module[
    {n = 16, count = Length[path], p, r, tol, steps, lengths, dirs, rays, base, joints,
     a, b, den, shift, previous = 0., cut},
    require[count >= 2]; ringBudget[n, count];
    p = triples[path]; r = solidRadius[radius]; tol = 10.^-11 Max[Abs[p], r];
    steps = Differences[p]; lengths = Norm /@ steps;
    require[Min[lengths, r] > tol && DuplicateFreeQ[p] && Norm[First[p] - Last[p]] > tol];
    dirs = steps/lengths; rays = r radials[First[dirs], n]; base = translated[First[p], rays];
    ringBounds[First[p], rays];
    joints = Table[
        a = dirs[[i - 1]]; b = dirs[[i]]; den = 1 + a . b;
        require[den >= 1/8]; shift = -(rays . b)/den;
        (* Reject a miter that would fold any side back over the preceding one. *)
        require[Min[lengths[[i - 1]] + previous + shift] > tol];
        cut = rays + Outer[Times, shift, a]; ringBounds[p[[i]], cut];
        rays = cut + Outer[Times, shift, b]; previous = shift;
        translated[p[[i]], cut], {i, 2, count - 1}];
    require[Min[Last[lengths] + previous] > tol]; ringBounds[Last[p], rays];
    solidBlock[Join[base, Flatten[joints, 1], translated[Last[p], rays], {First[p], Last[p]}],
        ringFaces[n, count], style]
];

walk[Polyhedron[verts_List, faces_List], style_] := Module[{refs, p, edges},
    require[!indexed && 4 <= Length[verts] <= 20000 - vertexCount && 4 <= Length[faces] <= 40000];
    refs = Total[Length /@ faces];
    require[indexCount + refs <= 120000 && refs - 2 Length[faces] <= 40000];
    require[AllTrue[faces, ListQ[#] && 3 <= Length[#] <= 16 && VectorQ[#, IntegerQ] && DuplicateFreeQ[#] &]];
    (* Every stored vertex contributes to scene bounds, even if no face uses it. *)
    require[Union[Flatten[faces]] === Range[Length[verts]] && DuplicateFreeQ[Sort /@ faces]];
    p = triples[verts];
    require[DuplicateFreeQ[p] && MatrixRank[Differences[p]] == 3 &&
        AllTrue[faces, MatrixRank[Differences[p[[#]]]] == 2 &]];
    edges = Join @@ (Transpose[{#, RotateLeft[#]}] & /@ faces);
    require[DuplicateFreeQ[edges] && Sort[edges] === Sort[Reverse /@ edges]];
    Block[{closedSolid = True}, walk[GraphicsComplex[p, Polygon[faces]], style]]
];

walk[Tetrahedron[p_List], style_] := Module[{v, d, scale, volume, faces},
    require[!indexed && Length[p] == 4]; v = triples[p];
    d = Differences[v]; scale = Max[Abs[d]]; require[scale > 0];
    volume = Det[d/scale]; require[Abs[volume] > 10.^-13];
    faces = {{1, 3, 2}, {1, 2, 4}, {1, 4, 3}, {2, 3, 4}};
    solidBlock[v, If[volume > 0, faces, Reverse /@ faces], style]
];

End[];
