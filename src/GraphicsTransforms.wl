(* Affine maps in data coordinates, before automatic ranges and projection. *)
Begin["WolframLanguageForJupyter`Graphics`"];

(* Inspect evaluated TransformationFunction data; never apply a supplied function. *)
affineParts[HoldPattern[TransformationFunction[{{a_, b_, x_}, {c_, d_, y_}, {0 | 0., 0 | 0., 1 | 1.}}]]] :=
    affineParts[{{{a, b}, {c, d}}, {x, y}}];
affineParts[{m : {{_, _}, {_, _}}, v : {_, _}}] := {coordinates[m], pair[v]};
affineParts[m : {{Except[_List], _}, {_, _}}] := {coordinates[m], {0., 0.}};
affineParts[_] := reject[];

(* Cap the product of nested copies even for bodies that collect no vertices.
   The outer map acts last; each copy starts with the same enclosing style. *)
walkAffine[body_, style_, maps_] := Module[{m, v, copies = Length[maps] If[transform === None, 1, Last[transform]]},
    require[1 <= copies <= 64];
    Do[
        {m, v} = affineParts[spec];
        If[transform =!= None, {m, v} = {transform[[1]].m, transform[[1]].v + transform[[2]]}];
        require[MatrixQ[m, real] && VectorQ[v, real] && Abs[Det[m]] > 10^-12 Max[Abs[m]]^2];
        Block[{transform = {m, v, copies}}, walk[body, style]],
        {spec, maps}];
    style
];
walk[GeometricTransformation[body_, spec_], style_] :=
    walkAffine[body, style, If[MatchQ[spec, {__TransformationFunction}], spec, {spec}]];
walk[Translate[body_, v_List], style_] := walkAffine[body, style, {{IdentityMatrix[2], v}}];

(* An omitted pivot depends on the untransformed bounding box, not the origin. *)
walkPivot[body_, style_, m_, pivot_] := With[{p = pair[pivot]}, walkAffine[body, style, {{m, p - m.p}}]];
walk[Rotate[body_, angle_, p_List], style_] :=
    walkPivot[body, style, RotationMatrix[bounded[angle, -10^6, 10^6]], p];
walk[Scale[body_, factors_, p_List], style_] :=
    walkPivot[body, style, DiagonalMatrix[pair[axisPair[factors]]], p];

transformShape[kind_, xy_, style_] := Module[{m = First[transform], v = transform[[2]], k = kind, pts = xy, a, b},
    Switch[k,
        Point | Line | Polygon | Arrow, Null,
        Disk | Circle, require[Length[pts] == 2 && m[[1, 2]] == 0 && m[[2, 1]] == 0],
        Rectangle,
            require[Length[pts] == 2];
            If[m[[1, 2]] != 0 || m[[2, 1]] != 0,
                (* collect already charged the two opposite corners. *)
                vertexCount += 2; require[vertexCount <= 10000];
                {a, b} = pts; require[Min[Abs[a - b]] > 0];
                pts = {a, {b[[1]], a[[2]]}, b, {a[[1]], b[[2]]}}; k = Polygon
            ],
        _, reject[]
    ];
    pts = (m.# + v & /@ pts);
    require[MatrixQ[pts, real]];
    {k, pts, style}
];

End[];
