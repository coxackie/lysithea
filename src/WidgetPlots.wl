(* Held plot inputs for live controls. Rebuild options from literal data; never
   pass the notebook's rules, variable names or an unevaluated body to Plot. *)
Begin["`Private`"];

widgetImageSide[h_] := With[{n = widgetNumber[h]}, widgetRequire[32 <= n <= 2048]; n];
widgetImageSize[HoldComplete[Automatic]] := Automatic;
widgetImageSize[HoldComplete[{w_, Automatic}]] := {widgetImageSide[HoldComplete[w]], Automatic};
widgetImageSize[HoldComplete[{w_, h_}]] := widgetImageSide /@ heldArgs[HoldComplete[w, h]];
widgetImageSize[h_] := widgetImageSide[h];

widgetAxisRange[HoldComplete[All]] := All;
widgetAxisRange[HoldComplete[Automatic]] := Automatic;
widgetAxisRange[h_] := Module[{pair = heldList[h]},
    widgetRequire[Length[pair] == 2];
    pair = domainBound /@ pair;
    widgetRequire[Last[pair] - First[pair] >= 10^-6]; pair
];
widgetPlotRange[h : HoldComplete[{All | Automatic | _List, ___}], dim_] := With[{axes = heldList[h]},
    widgetRequire[Length[axes] == dim]; widgetAxisRange /@ axes
];
widgetPlotRange[h : HoldComplete[All | Automatic | _List], _] := widgetAxisRange[h];
widgetPlotRange[h_, _] := With[{radius = domainBound[h]}, widgetRequire[radius >= 10^-6]; radius];

widgetAxisLabel[HoldComplete[None], _] := None;
widgetAxisLabel[h_, dim_] := With[{s = widgetLabel[h]},
    widgetRequire[StringLength[s] <= 32 && StringFreeQ[s, RegularExpression["[\\p{C}\\p{Zl}\\p{Zp}<>]"]] &&
        AllTrue[ToCharacterCode[s, "Unicode"], 32 <= # <= 126 || 160 <= # <= 55295 || 63744 <= # <= 65533 &] &&
        (dim == 2 || StringFreeQ[s, "&" | "$"])];
    s
];
widgetAxesLabel[h : HoldComplete[_List], dim_] := With[{labels = heldList[h]},
    widgetRequire[Length[labels] == dim]; widgetAxisLabel[#, dim] & /@ labels
];
widgetAxesLabel[h_, dim_] := widgetAxisLabel[h, dim];

widgetChannel[h_] := With[{v = widgetNumber[h]}, widgetRequire[0 <= v <= 1]; v];
widgetPaint[HoldComplete[c : Red | Green | Blue | Black | White | Gray | Cyan | Magenta | Yellow |
        Orange | Purple | Pink | Brown | LightBlue | LightGreen | LightRed | LightGray], _] := c;
widgetPaint[HoldComplete[RGBColor[r_, g_, b_]], _] := RGBColor @@ (widgetChannel /@ heldArgs[HoldComplete[r, g, b]]);
widgetPaint[HoldComplete[GrayLevel[v_]], _] := GrayLevel[widgetChannel[HoldComplete[v]]];
(* The mesh preview supports one opaque face color, not line styles or alpha. *)
widgetPaint[HoldComplete[s : Thick | Thin | Dashed | Dotted | DotDashed], 2] := s;
widgetPaint[HoldComplete[Opacity[a_]], 2] := Opacity[widgetChannel[HoldComplete[a]]];
widgetPaint[HoldComplete[AbsoluteThickness[w_]], 2] := With[{v = widgetNumber[HoldComplete[w]]},
    widgetRequire[0 < v <= 32]; AbsoluteThickness[v]
];
widgetPaint[_, _] := Throw[$Failed, badWidget];
widgetCurveStyle[HoldComplete[Automatic], _] := Automatic;
widgetCurveStyle[HoldComplete[Directive[parts__]], 2] := Directive @@ (widgetPaint[#, 2] & /@ heldArgs[HoldComplete[parts]]);
widgetCurveStyle[h_, dim_] := widgetPaint[h, dim];
widgetPlotStyle[h : HoldComplete[_List], dim_, count_] := With[{styles = heldList[h]},
    widgetRequire[Length[styles] == count]; widgetCurveStyle[#, dim] & /@ styles
];
widgetPlotStyle[h_, dim_, _] := widgetCurveStyle[h, dim];

widgetPlotOption[HoldComplete[ImageSize -> v_], 2, _] := ImageSize -> widgetImageSize[HoldComplete[v]];
widgetPlotOption[HoldComplete[PlotRange -> v_], dim_, _] := PlotRange -> widgetPlotRange[HoldComplete[v], dim];
widgetPlotOption[HoldComplete[AxesLabel -> v_], dim_, _] := AxesLabel -> widgetAxesLabel[HoldComplete[v], dim];
widgetPlotOption[HoldComplete[PlotStyle -> v_], dim_, count_] := PlotStyle -> widgetPlotStyle[HoldComplete[v], dim, count];
widgetPlotOption[___] := Throw[$Failed, badWidget];

widgetPlotPlan[HoldComplete[(kind : Plot | PolarPlot | Plot3D | ParametricPlot | ParametricPlot3D)[f_, rest__]],
        parameters_List] := Module[{formula = HoldComplete[f], items = heldArgs[HoldComplete[rest]],
        nDomains = If[MemberQ[{Plot3D, ParametricPlot3D}, kind], 2, 1], domains, vars, leaves, curves = 0, opts},
    widgetRequire[nDomains <= Length[items] <= nDomains + 4];
    domains = widgetDomain /@ Take[items, nDomains];

    vars = Join[First /@ domains, parameters];
    widgetRequire[DuplicateFreeQ[vars]];
    leaves = Switch[kind,
        Plot | PolarPlot, If[MatchQ[formula, HoldComplete[_List]],
            With[{parts = heldList[formula]}, curves = Length[parts]; widgetRequire[1 <= curves <= 8]; parts],
            {formula}],
        Plot3D, {formula},
        ParametricPlot | ParametricPlot3D, With[{parts = heldList[formula]},
            widgetRequire[Length[parts] == nDomains + 1]; parts]
    ];
    Scan[checkFormula[#, vars] &, leaves];
    opts = widgetPlotOption[#, nDomains + 1, Max[1, curves]] & /@ Drop[items, nDomains];
    widgetRequire[DuplicateFreeQ[First /@ opts]];
    <|"plot" -> kind, "function" -> widgetFunction[formula, vars, nDomains], "ranges" -> Last /@ domains,
      "curves" -> curves, "options" -> opts, "arity" -> Length[parameters]|>
];
widgetPlotPlan[_, _] := Throw[$Failed, badWidget];

(* Recheck on every comm. DefaultValues keeps the Options table under RuleDelayed;
   Options itself can run an immediate rule's symbol if it has since gained a value. *)
widgetPlotDefaults[] := DefaultValues /@ {Plot, PolarPlot, Plot3D, ParametricPlot, ParametricPlot3D, Graphics, Graphics3D};
initialWidgetPlotDefaults = widgetPlotDefaults[];

widgetPlot[plan_, values_] := Module[{fn, ranges, args, sample, curve, x, y, graphic, data},
    If[!AssociationQ[plan] || !ListQ[values] || Length[values] =!= plan["arity"] ||
            !AllTrue[values, RealValuedNumberQ] || widgetPlotDefaults[] =!= initialWidgetPlotDefaults, Return[$Failed]];
    fn = plan["function"]; ranges = plan["ranges"]; args = N[values];
    sample[t__?NumberQ] := fn[t, Sequence @@ args];
    (* Plot assigns styles before sampling. Give it a visible list of numeric
       calls, not a single call whose vector result would share one style. *)
    curve[i_, t_?NumberQ] := sample[t][[i]];
    graphic = Block[{$DisplayFunction = Identity, $PlotTheme = Automatic, $PlotInteractivity = Automatic,
            $PerformanceGoal = "Quality"},
        With[{plot = plan["plot"], opts = plan["options"]},
            If[Length[ranges] == 1,
                With[{body = If[plan["curves"] == 0, sample[x], Array[curve[#, x] &, plan["curves"]]]},
                    plot[body, {x, ranges[[1, 1]], ranges[[1, 2]]}, opts]],
                plot[sample[x, y], {x, ranges[[1, 1]], ranges[[1, 2]]}, {y, ranges[[2, 1]], ranges[[2, 2]]}, opts]
            ]
        ]
    ];
    data = richData[graphic];
    If[!AssociationQ[data] || data === <||> || ByteCount[data] > 8 2^20, Return[$Failed]];
    Append[data, "text/plain" -> toText[graphic]]
];

(* Closed templates supply their own slot functions and literal domains.
   Use the same numeric sampler, defaults guard and SVG limits as M8. *)
fixedWidgetPlot[fn_Function, range_List, values_List] := Module[{data},
    data = widgetPlot[<|"plot" -> Plot, "function" -> fn, "ranges" -> {range}, "curves" -> 0,
        "options" -> {}, "arity" -> Length[values]|>, values];
    widgetRequire[AssociationQ[data] && StringQ[data["image/svg+xml"]] && StringQ[data["text/plain"]]];
    data
];

(* One literal selector on a pole-free interval. The zero-based wire index
   selects a trusted numeric function, not a symbol parsed from a label. *)
widgetChoiceInput = HoldComplete[Manipulate[Plot[Global`f[Global`x], {Global`x, -1, 1}],
    {Global`f, {Sin, Cos, Tan}}]];
widgetChoicePlan[] := (
    widgetName[HoldComplete[Global`f]];
    widgetRequire[widgetPlotDefaults[] === initialWidgetPlotDefaults];
    <|"choices" -> {Sin[#] &, Cos[#] &, Tan[#] &}, "manual" -> False,
      "controls" -> {widgetSelector["Dropdown", "f", {"Sin", "Cos", "Tan"}, 0]}|>
);
widgetChoicePlot[plan_, {index_}] := fixedWidgetPlot[widgetSelection[plan["choices"], index], {-1, 1}, {}];
widgetChoicePlot[_, _] := Throw[$Failed, badWidget];

End[];
