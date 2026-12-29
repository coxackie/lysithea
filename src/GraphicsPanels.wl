(* Without a front end, Engine 15 can return GraphicsRow/Column/Grid as
   an intact matrix of Insets but with unresolved layout calculations. Use
   only that matrix, never call the failed sizing functions or replay In. *)
Begin["WolframLanguageForJupyter`Graphics`"];

(* Only replace the unavailable, generated padding at the top of this panel.
   Keep all other options, including an explicit size and any unsupported ink. *)
panelGraphic[HoldComplete[Inset[g_Graphics, {_, _}, ImageScaled[{0.5, 0.5}], {_, _},
        BaseStyle -> {Graphics3DBoxOptions -> {SphericalRegion -> False}}]]] :=
    Replace[HoldComplete[g], HoldPattern[ImagePadding -> p_List] /;
        !FreeQ[HoldComplete[p], System`Dump`opts] :> (ImagePadding -> All), {3}];
panelGraphic[_] := reject[];

panelSpacing[HoldComplete[{}]] := {12, 10};
panelSpacing[HoldComplete[Graphics`GraphicsGridDump`MakeBackground[{{None..}..},
        MapThread[Graphics`GraphicsGridDump`DividerCoordinates, {_, -Graphics`GraphicsGridDump`ExpandOption[
            Spacings, gap_, _, _]}]]]] := Switch[HoldComplete[gap],
    HoldComplete[Scaled[0.1]], {12, 10}, HoldComplete[0], {0, 0}, _, reject[]];
panelSpacing[_] := reject[];

(* Rows have a computed range; columns and grids retain an unevaluated
   MapThread. Only an explicit numeric ImageSize sets a target width. *)
panelSize[HoldComplete[{PlotRangePadding -> Automatic, PlotRange -> _List, ImageSize -> _List}]] := Automatic;
panelSize[HoldComplete[ImageSize -> w_, {PlotRangePadding -> Automatic, spec__}]] := (
    require[MatchQ[HoldComplete[spec], HoldComplete[PlotRange -> _MapThread] |
        HoldComplete[PlotRange -> (_MapThread | _List), ImageSize -> _] | HoldComplete[ImageSize -> _, PlotRange -> _MapThread]]];
    Switch[HoldComplete[w], HoldComplete[{Automatic, Automatic}], Automatic,
        HoldComplete[{UpTo[600], UpTo[700]}], {600, 700}, _, Round[legendNumber[HoldComplete[w], 32, 2048]]]
);
panelSize[_] := reject[];

panelMatrix[background_, items_, options_, extra_] := Module[{rows, gap, width, box, scale},
    gap = panelSpacing[background];
    width = panelSize[options];
    If[background === HoldComplete[{}], require[!FreeQ[options, System`Dump`opts]]];
    If[!MatchQ[extra, HoldComplete[] | HoldComplete[ImagePadding -> 0]],
        require[IntegerQ[width] && Replace[extra, {HoldComplete[ImageSize -> w_] :>
            Round[legendNumber[HoldComplete[w], 32, 2048]] == width, _ -> False}]]];
    rows = layoutItems /@ layoutItems[items];
    {box, scale} = scaledChild[layoutGrid[Map[panelGraphic, rows, {2}], <|"gaps" -> gap|>],
        Which[width === Automatic, 1, ListQ[width], Min[1, Min[width/#]], True, width/First[#]] &];
    layoutBox[Round[scale First[box]], canvas[Automatic] <> placeBox[box, {0, 0}, scale]]
];

layoutNode[HoldComplete[Graphics[{bg : ({} | _Graphics`GraphicsGridDump`MakeBackground),
        items : {{__Inset}..}, {}}, opts__, Method -> {"IgnoreImageSizeAutomaticLimit" -> True}, extra___]]] :=
    panelMatrix[HoldComplete[bg], HoldComplete[items], HoldComplete[opts], HoldComplete[extra]];

End[];
