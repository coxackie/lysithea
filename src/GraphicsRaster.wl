(* Evaluated Raster data only. ArrayPlot and MatrixPlot have already chosen
   the row order, colour mapping and value range for their graphics. *)
Begin["WolframLanguageForJupyter`Graphics`"];

walk[Raster[data_List, args___], style_] := Module[
    {dims = Dimensions[data], spec = {args}, rows, cols, corners, low, high, pixels},
    require[vertices === None && MatchQ[dims, {_, _} | {_, _, 3 | 4}]];
    {rows, cols} = Take[dims, 2];
    require[0 < rows cols <= 4096];
    (* Charge even transparent and clipped cells. collect charges the two corners. *)
    vertexCount += rows cols;
    require[vertexCount <= 10000];

    (* Recognise literal channel declarations, never apply a supplied function. *)
    If[spec =!= {} && Last[spec] === (ColorFunction -> If[Length[dims] == 2, GrayLevel, RGBColor]),
        spec = Most[spec]];
    require[Length[spec] <= 2 && AllTrue[spec, MatchQ[#, {_, _}] &]];
    corners = If[spec === {}, {{0, 0}, {cols, rows}}, coordinates[First[spec]]];
    require[Min[Last[corners] - First[corners]] > 0];
    {low, high} = If[Length[spec] == 2, pair[Last[spec]], {0, 1}];
    require[high - low > 10^-12];
    pixels = numeric[data];
    require[ArrayQ[pixels, Length[dims], real] && low <= Min[pixels] && Max[pixels] <= high];
    collect[Raster, corners, Join[style, <|"pixels" -> (pixels - low)/(high - low)|>]];
    style
];

(* Share rounded boundaries between neighbours. crispEdges prevents translucent
   seams when even a shared boundary falls between device pixels. *)
rasterSpans[lo_, hi_, count_, position_, size_] := Module[{edges, widths},
    edges = Round[Subdivide[lo, hi, count]];
    widths = Differences[edges];
    require[Min[widths] > 0];
    MapThread[" " <> position <> "=\"" <> number[#1] <> "\" " <> size <> "=\"" <> number[#2] <> "\"" &,
        {Most[edges], widths}]
];

rasterFill[pixel_, opacity_] := With[{ink = paint[If[ListQ[pixel], RGBColor @@ pixel, GrayLevel[pixel]]]},
    fill[Join[ink, <|"opacity" -> opacity Lookup[ink, "opacity", 1]|>]]
];

element[{Raster, points_, s_}, project_] := Module[
    {pixels = s["pixels"], rows, cols, left, bottom, right, top, x, y},
    {rows, cols} = Take[Dimensions[pixels], 2];
    {{left, bottom}, {right, top}} = project /@ points;
    x = rasterSpans[left, right, cols, "x", "width"];
    (* Raster row one is at the bottom, unlike Image or SVG. *)
    y = Reverse[rasterSpans[top, bottom, rows, "y", "height"]];
    StringJoin[Table[
        "<rect" <> x[[j]] <> y[[i]] <> " shape-rendering=\"crispEdges\"" <>
            rasterFill[pixels[[i, j]], s["opacity"]] <> "/>",
        {i, rows}, {j, cols}]]
];

End[];
