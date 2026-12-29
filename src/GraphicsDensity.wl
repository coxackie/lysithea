(* A filled density mesh has interpolated vertex colours, not flat triangles.
   Convert only the evaluated field to pixels. Axes and overlays remain vector. *)
Begin["WolframLanguageForJupyter`Graphics`"];

fieldColor[g : (_Integer | _Real | _Rational)] := ConstantArray[unit[g], 3];
fieldColor[RGBColor[r_, g_, b_]] := unit /@ {r, g, b};
fieldColor[c : LABColor[_, _, _]] := labRGB[c];
fieldColor[_] := reject[];

(* Require a complete rectangular triangulation. All internal directed edges
   must cancel, leaving only the four sides, each traversed exactly once. *)
fieldMesh[xy_, faces_] := Module[{rim, sides, lengths},
    rim = Block[{vertices = xy}, bandBoundary[faces]];
    require[ListQ[rim] && DuplicateFreeQ[First /@ rim]];
    sides = xy[[First /@ rim]]; lengths = xy[[Last /@ rim]] - sides;
    require[And @@ MapThread[Function[{p, d},
        (d[[1]] == 0 && (p[[1]] == 0 || p[[1]] == 1)) ||
        (d[[2]] == 0 && (p[[2]] == 0 || p[[2]] == 1))], {sides, lengths}]];
    require[Abs[Total[Abs[lengths], 2] - 4] < 10^-9]
];

walk[GraphicsComplex[pts_List, {{{EdgeForm[], GrayLevel[_], GraphicsGroup[{Polygon[faces_List]}]},
        {}, {}, {}, {}}}, VertexColors -> colors_List], s_] := Module[{xy, corners, span},
    require[vertices === None && transform === None && s["opacity"] == 1 && s["face"] === <||>];
    require[4 <= Length[pts] <= 10000 && Length[colors] == Length[pts] && Length[faces] >= 2];
    vertexCount += 3 Length[faces];
    require[vertexCount <= 10000 && MatrixQ[faces, IntegerQ] && Dimensions[faces] === {Length[faces], 3} &&
        Min[faces] >= 1 && Max[faces] <= Length[pts]];
    xy = coordinates[pts]; corners = Transpose[MinMax /@ Transpose[xy]];
    span = Last[corners] - First[corners]; require[Min[span] > 10^-12];
    xy = ((# - First[corners])/span &) /@ xy;
    fieldMesh[xy, faces];
    Sow[{density, corners, {xy, faces, fieldColor /@ colors}}, primitives]; s
];

(* Barycentric interpolation in display RGB. Limit total candidate pixels
   before allocating coordinate arrays, including for long thin triangles. *)
fieldImage[xy_, faces_, colors_, w_, h_] := Module[
    {pts, work = 0, pixels, p, a, b, c, low, high, grid, uv, u, v, keep, indices, rgb, bytes},
    fieldPixels += w h;
    require[Min[w, h] > 0 && fieldPixels <= 262144];
    pts = ({w, -h} # + {0, h} - 0.5 &) /@ xy;
    pixels = ConstantArray[-1., {w h, 3}];
    Do[
        p = pts[[ids]]; {a, b, c} = p;
        {low, high} = Transpose[MinMax /@ Transpose[p]];
        low = Ceiling[low]; high = Floor[high];
        work += Times @@ (high - low + 1); require[work <= 2^20];
        If[Min[high - low] < 0, Continue[]];
        grid = Tuples[MapThread[Range, {low, high}]];
        uv = (N[grid] - ConstantArray[a, Length[grid]]) . Inverse[{b - a, c - a}];
        {u, v} = Transpose[uv];
        keep = UnitStep[u + 10^-9] UnitStep[v + 10^-9] UnitStep[1. + 10^-9 - u - v];
        indices = Pick[1 + grid . {1, w}, keep, 1];
        If[indices =!= {},
            rgb = Pick[Transpose[{1. - u - v, u, v}], keep, 1] . colors[[ids]];
            pixels[[indices]] = rgb
        ], {ids, faces}];
    require[Min[pixels] >= -10^-8 && Max[pixels] <= 1. + 10^-8];
    bytes = ExportByteArray[Image[Partition[Round[255 pixels], w], "Byte", ColorSpace -> "RGB"], "PNG"];
    require[ByteArrayQ[bytes] && 0 < Length[bytes] <= 750000]; BaseEncode[bytes]
];

element[{density, corners_, {xy_, faces_, colors_}}, project_] := Module[{left, bottom, right, top, w, h, png},
    {{left, bottom}, {right, top}} = project /@ corners;
    w = right - left; h = bottom - top;
    png = fieldImage[xy, faces, colors, Ceiling[w/10], Ceiling[h/10]];
    (* The only image reference is the PNG generated above, never a supplied URI. *)
    "<image xmlns:xlink=\"http://www.w3.org/1999/xlink\" x=\"" <> number[left] <> "\" y=\"" <> number[top] <>
        "\" width=\"" <> number[w] <> "\" height=\"" <> number[h] <> "\" preserveAspectRatio=\"none\"" <>
        " xlink:href=\"data:image/png;base64," <> png <> "\"/>"
];

End[];
