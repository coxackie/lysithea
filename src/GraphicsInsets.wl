(* Keep the child held through collection. Its own layers must not be sown
   into the parent's primitive list. Leave string insets to the text walker. *)
Begin["WolframLanguageForJupyter`Graphics`"];

walk[HoldPattern[Inset[g : (_Graphics | Legended[_Graphics, _]), p_]], style_] :=
    collectInset[HoldComplete[g], HoldComplete[p], HoldComplete[Center], HoldComplete[Automatic], style];
walk[HoldPattern[Inset[g : (_Graphics | Legended[_Graphics, _]), p_,
        anchor : (Center | ImageScaled[{_, _}]), width_:Automatic]], style_] :=
    collectInset[HoldComplete[g], HoldComplete[p], HoldComplete[anchor], HoldComplete[width], style];

insetPoint[HoldComplete[{x_, y_}]] := legendNumber[#, -10^9, 10^9] & /@ {HoldComplete[x], HoldComplete[y]};
insetPoint[HoldComplete[Scaled[p_]]] := Scaled[unit /@ insetPoint[HoldComplete[p]]];
insetPoint[_] := reject[];
insetWidth[HoldComplete[Automatic]] := Automatic;
insetWidth[HoldComplete[Scaled[w_]]] := Scaled[positive[legendNumber[HoldComplete[w], 0, 1]]];
insetWidth[w_] := positive[legendNumber[w, 0, 10^9]];
collectInset[held_, p_, anchor_, width_, style_] := Module[{pos, size, extent},
    require[vertices === None && transform === None];
    require[anchor === HoldComplete[Center] || Replace[anchor, HoldComplete[ImageScaled[v_]] :>
        insetPoint[HoldComplete[v]] == {0.5, 0.5}]];
    pos = insetPoint[p]; size = insetWidth[width];
    vertexCount++; require[vertexCount <= 10000];
    (* Data anchors affect automatic bounds; screen-relative anchors do not. *)
    extent = Which[!ListQ[pos], {}, NumberQ[size], {pos - {size/2, 0}, pos + {size/2, 0}}, True, {pos}];
    Sow[{Inset, extent, {held, pos, size}}, primitives]; style
];

(* Both paths use the parent's current viewport, local to the clip when active.
   Only the final placement is in pixels rather than tenths of a pixel. *)
insetCenter[Scaled[{x_, y_}], _] := viewStart + {x, 1 - y} viewArea;
insetCenter[p_List, project_] := project[p];
insetScale[Automatic, _] := 1;
insetScale[width_, pixels_] := Module[{fraction},
    fraction = If[MatchQ[width, Scaled[_]], First[width], width/First[viewSpan]];
    require[real[fraction] && 0 < fraction < 1000];
    positive[fraction First[viewArea]/(10 pixels)]
];

element[{Inset, _List, {held_HoldComplete, pos_, width_}}, project_] := Module[{center, child, scale},
    center = insetCenter[pos, project]/10;
    {child, scale} = scaledChild[layoutChild[held], insetScale[width, First[#]] &];
    placeBox[child, center - scale First[child]/2, scale]
];

End[];
