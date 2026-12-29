(* Solid arrows in projected tenths of a pixel, for GraphicsUtilities.wl. *)
Begin["WolframLanguageForJupyter`Graphics`"];

(* VectorPlot and StreamPlot emit one image-relative head at the tip. *)
directive[s_, Arrowheads[size : (_Real | _Integer | _Rational)]] := directive[s, Arrowheads[{{size, 1}}]];
directive[s_, Arrowheads[{{size : (_Real | _Integer | _Rational), 1 | 1.}}]] :=
    Join[s, <|"arrowHead" -> (10 imageWidth positive[unit[size]])|>];

walk[Arrow[path_List], style_] := (
    require[vertices === None && style["dash"] === {}];
    collect[Arrow, path, style]; style
);

arrowNormal[{x_, y_}] := {-y, x};
arrowJoin[a_, b_] := With[{den = 1 + a . b},
    (* Intersect the two offset lines; limit the miter to four half-widths. *)
    require[den >= 1/8]; (a + b)/den
];

arrowElement[xy_, s_] := Module[
    {path = First /@ Split[xy], half = Max[1, 10 s["width"]]/2, steps, spans, length, head,
     dirs, remaining, i, neck, tip, shaft, normals, offsets, base, taper, wings},
    (* Stream samples can coincide after projection. The shared collector has
       already charged every original point, including these repeats. *)
    require[Length[path] >= 2];
    steps = N[Differences[path]]; spans = Norm /@ steps; length = Total[spans];
    head = Lookup[s, "arrowHead", Min[length/2, Max[0.4 imageWidth, 6 half]]];
    require[0 < head < length];

    (* A streamline's last segment is often shorter than its head. Walk back
       along the path, not along an extrapolation of the final tangent. *)
    dirs = steps/spans; remaining = head; i = Length[spans];
    While[i > 1 && remaining >= spans[[i]], remaining -= spans[[i]]; i--];
    neck = path[[i + 1]] - remaining dirs[[i]]; tip = Last[path];
    shaft = Append[Take[path, i], neck];
    normals = arrowNormal /@ dirs;
    offsets = Prepend[MapThread[arrowJoin, {Most[normals], Rest[normals]}], First[normals]];
    (* Taper along the supplied bends rather than replacing the end of a
       curved streamline with a chord. Keep one outline even at low opacity. *)
    base = Prepend[Take[path, {i + 1, Length[spans]}], neck];
    taper = Prepend[Reverse[Accumulate[Reverse[Drop[spans, i]]]], head];
    wings = taper Prepend[Drop[offsets, i], normals[[i]]]/3;
    offsets = half Append[Take[offsets, i], normals[[i]]];
    "<polygon" <> fill[s] <> pointsAttr[Join[shaft + offsets, base + wings, {tip},
        Reverse[base - wings], Reverse[shaft - offsets]]]
];

End[];
