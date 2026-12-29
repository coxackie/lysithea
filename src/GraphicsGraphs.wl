(* Engine graphs are atoms. Even VertexList and Options can evaluate stored
   symbols again. Inspect a local serialization under an unbroken complete
   hold before asking the Engine for edge order or a built-in embedding. *)
Begin["WolframLanguageForJupyter`Graphics`"];

graphDefaults[] := DefaultValues /@ {Graph, GraphEmbedding, BinarySerialize, BinaryDeserialize};
initialGraphDefaults = graphDefaults[];
graphItems[HoldComplete[{values___}]] := WolframLanguageForJupyter`Private`Math`args[HoldComplete[values]];
graphItems[_] := reject[];
(* Under complete hold, WXF restores fractions as unevaluated constructors.
   Rebuild only literal bounded fractions, never release the option itself. *)
graphFraction[HoldComplete[Rational[a_Integer, b_Integer]]] := (
    require[AtomQ[Unevaluated[a]] && AtomQ[Unevaluated[b]] && b > 0 && Max[IntegerLength[a], IntegerLength[b]] <= 100];
    a/b
);
graphFraction[_] := reject[];
graphOption[h_HoldComplete] := ReplacePart[h, (# -> graphFraction[Extract[h, #, HoldComplete]]) & /@ Position[h, _Rational]];
graphField[HoldComplete[Rule[k : (VertexLabels | VertexStyle | VertexSize | EdgeLabels | EdgeStyle |
        EdgeWeight | VertexCoordinates | GraphLayout | ImageSize | Background | PlotLabel), value_]]] := k -> graphOption[HoldComplete[value]];
graphField[_] := reject[];
graphParts[HoldComplete[Graph[vs_List, _List, opts_List:{}]]] := Module[{rules = graphItems[HoldComplete[opts]], fields},
    require[Length[rules] <= 11];
    fields = Association @@ (graphField /@ rules);
    require[Length[fields] == Length[rules]];
    {graphItems[HoldComplete[vs]], fields}
];
graphParts[_] := reject[];

graphName[h : HoldComplete[_String]] := With[{s = heldText[h, 32]}, require[StringTrim[s] =!= ""]; s];
graphName[h : HoldComplete[s_Symbol]] := (
    Catch[WolframLanguageForJupyter`Private`Math`identifier[h], WolframLanguageForJupyter`Private`Math`unsupported, reject[] &];
    heldText[HoldComplete[s], 32]
);
graphName[HoldComplete[n_Integer]] /; AtomQ[Unevaluated[n]] := (require[IntegerLength[n] <= 16]; number[n]);
graphName[_] := reject[];
graphValue[h : HoldComplete[_Real | _Rational | _Integer]] := With[{s = Catch[mixedTerm[h],
        WolframLanguageForJupyter`Private`Math`unsupported, reject[] &]}, require[StringLength[s] <= 32]; s];
graphValue[h_] := graphName[h];

graphColor[h : HoldComplete[c : (RGBColor | Hue | GrayLevel)[(_Integer | _Real | _Rational)..]]] := (
    require[FreeQ[h, n : (_Integer | _Real | _Rational) /; !AtomQ[Unevaluated[n]]]];
    c
);
graphColor[_] := reject[];
graphStyle[s_, HoldComplete[Directive[ds__]], edge_] := Fold[graphStyle[#1, #2, edge] &, s, legendItems[HoldComplete[ds]]];
graphStyle[s_, HoldComplete[AbsoluteThickness[w_]], True] := directive[s, AbsoluteThickness[legendNumber[HoldComplete[w], 0.5, 6]]];
graphStyle[s_, HoldComplete[Thickness[w : (Tiny | Small | Medium | Large)]], True] := directive[s, Thickness[w]];
graphStyle[s_, h_, _] := directive[s, graphColor[h]];
graphRadius[HoldComplete[n : (Tiny | Small | Medium | Large | Automatic)]] := n;
graphRadius[h_] := legendNumber[h, 0.001, 1];
graphWidth[HoldComplete[Automatic | Medium]] := 400;
graphWidth[HoldComplete[Small]] := 240;
graphWidth[HoldComplete[Large]] := 600;
graphWidth[h_] := Round[legendNumber[h, 128, 1024]];

(* Key by the held vertex, never its displayed name. An undirected edge may
   be specified in reverse. A rule cannot identify one of several duplicates. *)
graphKey[HoldComplete[UndirectedEdge[a_, b_]]] := Sort[{HoldComplete[a], HoldComplete[b]}];
graphKey[h_] := h;
graphRule[HoldComplete[k_ -> value_]] := {graphKey[HoldComplete[k]], HoldComplete[value]};
graphRule[_] := reject[];
graphValues[spec_, keys_, base_, decode_] := Module[{items = graphItems[spec], values = base},
    If[items =!= {} && !MatchQ[First[items], HoldComplete[_Rule]],
        values = ConstantArray[decode[First[items]], Length[keys]]; items = Rest[items]];
    graphOverrides[items, keys, values, decode]
];
graphOverrides[items_, keys_, base_, decode_] := Module[{values = base, key, value, found, seen = {}},
    require[Length[items] <= Length[keys]];
    Do[
        {key, value} = graphRule[item];
        found = Pick[Range[Length[keys]], SameQ[key, #] & /@ keys];
        require[Length[found] == 1 && !MemberQ[seen, First[found]]];
        AppendTo[seen, First[found]]; values[[First[found]]] = decode[value],
        {item, items}];
    values
];
graphLabels[spec_, keys_, names_, weights_:None] := Module[{items = graphItems[spec], labels, first},
    labels = ConstantArray["", Length[keys]];
    If[items === {}, Return[labels]];
    first = First[items];
    If[!MatchQ[first, HoldComplete[_Rule]],
        labels = Switch[first,
            HoldComplete["Name"], names, HoldComplete[Automatic], If[weights === None, names, weights],
            HoldComplete["Index"], IntegerString /@ Range[Length[keys]],
            HoldComplete["EdgeWeight"], require[ListQ[weights]]; weights,
            HoldComplete[None], labels, _, reject[]];
        items = Rest[items]];
    graphOverrides[items, keys, labels, graphValue]
];

graphEdge[HoldComplete[(head : DirectedEdge | UndirectedEdge)[a_, b_]], ids_] :=
    {Lookup[ids, HoldComplete[a], reject[]], Lookup[ids, HoldComplete[b], reject[]], HoldComplete[head] === HoldComplete[DirectedEdge]};
graphEdge[_, _] := reject[];
graphEdgeName[{i_, j_, directed_}, names_] := names[[i]] <> If[directed, " → ", " ↔ "] <> names[[j]];

graphLayout[HoldComplete[Automatic | "CircularEmbedding" | "StarEmbedding" | "SpringEmbedding" |
        "SpringElectricalEmbedding" | "LayeredDigraphEmbedding" | "RadialEmbedding" | "PlanarEmbedding"]] := True;
graphLayout[HoldComplete[{"CircularEmbedding", "OptimalOrder" -> False}]] := True;
graphLayout[HoldComplete[{"Dimension" -> 2, "VertexLayout" -> method_}]] := graphLayout[HoldComplete[method]];
graphLayout[HoldComplete[{"GridEmbedding", "Dimension" -> {a_, b_}}]] :=
    MatchQ[HoldComplete[a, b], HoldComplete[_Integer, _Integer]] && AtomQ[Unevaluated[a]] && AtomQ[Unevaluated[b]] && 1 <= a b <= 128 && Min[a, b] > 0;
graphLayout[_] := False;
graphPositions[HoldComplete[g_], HoldComplete[Automatic]] := BlockRandom[TimeConstrained[GraphEmbedding[g], 0.5, $Failed]];
graphPositions[_, pos_] := insetPoint /@ graphItems[pos];

layoutNode[h : HoldComplete[g_Graph]] := Block[{imageWidth}, Module[
    {n, m, data, vertices, opts, names, ids, links, edges, keys, weights = None, pos, title, background,
     labelSpec, placement = Automatic, labels, edgeLabels, node, line, nodes, lines, radii},
    require[AtomQ[Unevaluated[g]] && ++panelCount <= 16 && ByteCount[h] <= 2^20 && graphDefaults[] === initialGraphDefaults];
    n = VertexCount[g]; m = EdgeCount[g];
    require[1 <= n <= 128 && 0 <= m <= 256 && !EdgeTaggedGraphQ[g] && (vertexCount += n + 2 m) <= 10000];
    data = BinaryDeserialize[BinarySerialize[h]];
    require[LeafCount[data] <= 16384 && Depth[data] <= 16];
    {vertices, opts} = graphParts[data];
    require[Length[vertices] == n && DuplicateFreeQ[vertices] && graphLayout[Lookup[opts, GraphLayout, HoldComplete[Automatic]]]];
    names = graphName /@ vertices;
    ids = AssociationThread[vertices, Range[n]];
    links = HoldComplete /@ EdgeList[g];
    require[Length[links] == m];
    edges = graphEdge[#, ids] & /@ links; keys = graphKey /@ links;
    imageWidth = graphWidth[Lookup[opts, ImageSize, HoldComplete[Automatic]]];
    background = canvas[If[KeyExistsQ[opts, Background], graphColor[opts[Background]], Automatic]];
    title = If[KeyExistsQ[opts, PlotLabel],
        require[MatchQ[opts[PlotLabel], HoldComplete[_String]]]; heldText[opts[PlotLabel], 64], ""];
    If[KeyExistsQ[opts, EdgeWeight],
        weights = graphItems[opts[EdgeWeight]];
        require[Length[weights] == m && MatchQ[weights, {HoldComplete[_Integer | _Rational | _Real]...}]];
        weights = graphValue /@ weights];
    labelSpec = Replace[Lookup[opts, VertexLabels, HoldComplete[{}]],
        HoldComplete[{Placed[value_, p : (Center | Above | Below)]}] :> (placement = p; HoldComplete[{value}])];
    labels = graphLabels[labelSpec, vertices, names];
    edgeLabels = graphLabels[Lookup[opts, EdgeLabels, HoldComplete[{}]], keys, graphEdgeName[#, names] & /@ edges, weights];
    node = Join[initialStyle[imageWidth], <|"color" -> "#a6d5fa", "edge" -> <|"color" -> "#28567e", "width" -> 1.|>|>];
    line = Join[initialStyle[imageWidth], <|"color" -> "#48647b", "width" -> 1.6|>];
    nodes = graphValues[Lookup[opts, VertexStyle, HoldComplete[{}]], vertices, ConstantArray[node, n], graphStyle[node, #, False] &];
    lines = graphValues[Lookup[opts, EdgeStyle, HoldComplete[{}]], keys, ConstantArray[line, m], graphStyle[line, #, True] &];
    radii = graphValues[Lookup[opts, VertexSize, HoldComplete[{}]], vertices, ConstantArray[Automatic, n], graphRadius];
    pos = graphPositions[h, Lookup[opts, VertexCoordinates, HoldComplete[Automatic]]];
    require[MatrixQ[pos, real] && Dimensions[pos] === {n, 2}];
    drawRatio = Max[drawRatio, 1024/20480];
    networkBox[pos, edges, radii, nodes, lines, labels, edgeLabels, imageWidth, background, title, placement]
]];

End[];
