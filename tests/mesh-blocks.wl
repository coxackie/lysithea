(* Run inside the existing display-less M4 session. Compare exact index order,
   not just the face count or the total area. Keep the random state local. *)
Begin["WolframLanguageForJupyter`Mesh3D`"];

With[{result = BlockRandom[Catch[Module[{check, compare, xyz, faces, raw, figure, indices, blocks},
    check[condition_, name_] := If[!TrueQ[condition], Throw[name, failed]];
    compare[vertices_, rows_, name_] := Block[{points = vertices, eps = 10.^-13},
        check[Catch[triangulateBlock[rows], unsupported] ===
            Catch[Join @@ (triangulate /@ rows), unsupported], name]
    ];
    SeedRandom[735];
    Do[
        xyz = Flatten[Table[With[{angles = 2. Pi Range[width]/width},
            Transpose[{Cos[angles], Sin[angles], RandomReal[{-.2, .2}, width]}]], 32], 1];
        faces = Partition[Range[Length[xyz]], width];
        compare[xyz, Join[faces, Reverse /@ faces], "warped faces"];
        compare[xyz[[All, {3, 1, 2}]], faces, "vertical faces"], {width, 3, 6}];

    xyz = N[{{0,0,0}, {1,0,0}, {1,1,0}, {0,1,0}, {1/4,1/4,0}, {1/2,0,0},
        {0,10^-13,0}, {0,0,10^-14}, {1/2,10^-12,0}}];
    faces = {{1,2,3,4}, {1,2,5,4}, {4,3,2,1}, {1,1,1,1}, {1,2,3,3}};
    raw = fanKernel[][xyz, faces];
    check[raw === {{1,2,3},{1,3,4},{-2,0,0},{4,3,2},{4,2,1},{1,2,3}}, "fast and deferred rows"];
    compare[xyz, faces, "concave splice"];
    compare[xyz, {{1,2,3},{1,6,2},{1,7,2},{1,8,2},{1,9,2},{3,2,1}}, "zero, tiny and threshold faces"];
    compare[xyz, {{1,1,1},{2,2,2}}, "empty batch"];
    compare[xyz, {{1,2,3,4},{1,3,2,4}}, "crossing after valid face"];
    compare[N[{{0,0,0},{1,1,0},{1,1,1},{0,0,1}}], {{1,2,3,4},{4,3,2,1}}, "equal projection axes"];

    (* Nonzero group-local offsets and a ragged block must preserve traversal order. *)
    blocks = GraphicsComplex[xyz[[1 ;; 4]], Polygon[{{1,2,3,4},{4,3,2,1}}]];
    figure = preview[Graphics3D[{Polygon[xyz[[1 ;; 3]]], blocks,
        GraphicsComplex[xyz[[1 ;; 4]], Polygon[{{1,2,3},{1,2,3,4}}]]}]];
    indices = Transpose[Lookup[First[figure["data"]], {"i","j","k"}]];
    check[indices === {{0,1,2},{3,4,5},{3,5,6},{6,5,4},{6,4,3},{7,8,9},{7,8,9},{7,9,10}}, "offsets"];
    figure = preview[Graphics3D[GraphicsComplex[xyz[[1 ;; 3]], Polygon[ConstantArray[{1,2,3},40000]]]]];
    check[Length[First[figure["data"]]["i"]] == 40000, "exact budgets"];
    True
], failed]]}, End[]; result]
