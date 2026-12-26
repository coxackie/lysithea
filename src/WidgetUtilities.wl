(* Explicit headless Manipulate inputs, not a formatter or a Dynamic evaluator. *)
Begin["`Private`"];

widgetRequire[test_] := If[!TrueQ[test], Throw[$Failed, badWidget]];
heldArgs[h_HoldComplete] := Table[Extract[h, {i}, HoldComplete], {i, Length[h]}];
heldList[HoldComplete[{args___}]] := heldArgs[HoldComplete[args]];
heldList[_] := Throw[$Failed, badWidget];

(* Even Integer[expr] matches _Integer. Only unwrap actual atoms. Never ask
   NumericQ, evaluate a bound or use an input expression as a pattern. *)
widgetNumber[HoldComplete[n : Except[Integer[___] | Real[___], _Integer | _Real]]] := (
    widgetRequire[(IntegerQ[n] || MachineNumberQ[n]) && Abs[n] <= 10^6]; n
);
widgetNumber[_] := Throw[$Failed, badWidget];
(* Unevaluated does not suppress upvalues, even on AtomQ. Refuse those names
   before any lookup or native Manipulate evaluation, but allow delayed OwnValues. *)
canCheckWidgetNames = MemberQ[Attributes[System`Private`HasUpEvaluationsQ], HoldAllComplete];
widgetName[HoldComplete[s : Except[Symbol[___], _Symbol]]] := (
    widgetRequire[canCheckWidgetNames && System`Private`HasUpEvaluationsQ[s] === False &&
        Context[Unevaluated[s]] === "Global`"];
    SymbolName[Unevaluated[s]]
);
widgetName[_] := Throw[$Failed, badWidget];
widgetLabel[HoldComplete[s : Except[String[___], _String]]] := s;
widgetLabel[_] := Throw[$Failed, badWidget];

(* Bound roundoff in units of one step, not in units of the slider value. *)
onSliderGrid[value_, min_, step_] := With[{k = (value - min)/step}, Abs[k - Round[k]] <= 10^-7];

widgetBinding[name_, default_] := Module[{var = name, init = default, label, parts},
    If[MatchQ[var, HoldComplete[_List]],
        parts = heldList[var];
        widgetRequire[2 <= Length[parts] <= 3];
        var = First[parts]; init = widgetNumber[parts[[2]]];
        label = widgetName[var];
        If[Length[parts] == 3, label = widgetLabel[Last[parts]]],
        label = widgetName[var]
    ];
    widgetRequire[StringLength[label] <= 64 && StringFreeQ[label, RegularExpression["[[:cntrl:]<>]"]]];
    {var, init, label}
];

widgetSelector[kind_, label_, labels_, index_] := Module[{traits},
    traits = <|"description" -> label, "disabled" -> False, "_options_labels" -> labels, "index" -> index|>;
    If[kind === "RadioButtons", traits["orientation"] = "vertical"];
    {kind, traits}
];

(* Match value -> label under hold. A rule is never applied or used as code. *)
widgetChoiceEntry[HoldComplete[Rule[n_, s_]]] := {widgetNumber[HoldComplete[n]], widgetLabel[HoldComplete[s]]};
widgetChoiceEntry[_] := Throw[$Failed, badWidget];
widgetChoiceLabelQ[s_] := StringLength[s] <= 64 && StringTrim[s] =!= "" &&
    StringFreeQ[s, RegularExpression["[\\p{C}\\p{Zl}\\p{Zp}<>]"]];

widgetNumericChoice[items_] := Module[{kind, entries, numbers, labels, var, init, label, position},
    widgetRequire[2 <= Length[items] <= 3];
    kind = Which[
        Length[items] == 2 || Last[items] === HoldComplete[ControlType -> PopupMenu], "Dropdown",
        Last[items] === HoldComplete[ControlType -> RadioButtonBar], "RadioButtons",
        True, Throw[$Failed, badWidget]
    ];
    entries = heldList[items[[2]]];
    widgetRequire[2 <= Length[entries] <= 8];
    If[MatchQ[First[entries], HoldComplete[_Rule]],
        {numbers, labels} = Transpose[widgetChoiceEntry /@ entries],
        numbers = widgetNumber /@ entries;
        labels = mathNumber[#, False] & /@ numbers;
        widgetRequire[DuplicateFreeQ[labels]]
    ];
    widgetRequire[DuplicateFreeQ[numbers, Equal] && AllTrue[labels, widgetChoiceLabelQ]];
    {var, init, label} = widgetBinding[First[items], First[numbers]];
    position = SelectFirst[Range[Length[numbers]], numbers[[#]] === init &];
    widgetRequire[IntegerQ[position] && widgetChoiceLabelQ[label]];
    {var, numbers, widgetSelector[kind, label, labels, position - 1]}
];

widgetControl[spec_, continuous_] := Module[{items = heldList[spec], var, init, label, min, max, step},
    widgetRequire[2 <= Length[items] <= 4];
    If[MatchQ[items[[2]], HoldComplete[_List]], Return[widgetNumericChoice[items]]];
    widgetRequire[Length[items] >= 3];
    {min, max} = widgetNumber /@ items[[2 ;; 3]];
    widgetRequire[max - min >= 10^-6];
    (* A continuous Wolfram range needs a finite slider increment. Prefer a
       decimal grid so common initial values such as 2 in [0.1, 10] fit. *)
    step = If[Length[items] == 4, widgetNumber[Last[items]], 10.^Floor[Log10[N[(max - min)/100]]]];
    widgetRequire[10^-8 <= step <= max - min && (max - min)/step <= 100000 && onSliderGrid[max, min, step]];
    {var, init, label} = widgetBinding[First[items], min];
    widgetRequire[min <= init <= max && onSliderGrid[init, min, step]];
    {var, None, widgetSlider[label, init, min, max, step, continuous]}
];
widgetSlider[label_, init_, min_, max_, step_, continuous_] := With[
    {integer = AllTrue[{min, max, step, init}, IntegerQ]},
    {If[integer, "IntSlider", "FloatSlider"],
        <|"description" -> label, "value" -> init, "min" -> min, "max" -> max, "step" -> step,
          "continuous_update" -> continuous, "disabled" -> False, "readout" -> True,
          "readout_format" -> If[integer, "d", ".6g"], "orientation" -> "horizontal"|>}
];

domainBound[HoldComplete[Pi]] := N[Pi];
domainBound[HoldComplete[Times[k_, Pi]]] := N[widgetNumber[HoldComplete[k]] Pi];
domainBound[h_] := widgetNumber[h];
widgetDomain[spec_] := Module[{items = heldList[spec], range},
    widgetRequire[Length[items] == 3];
    widgetName[First[items]];
    range = domainBound /@ Rest[items];
    widgetRequire[Last[range] - First[range] >= 10^-6];
    {First[items], range}
];


checkFormula[HoldComplete[(Plus | Times)[args__]], vars_] :=
    Scan[checkFormula[#, vars] &, heldArgs[HoldComplete[args]]];
checkFormula[HoldComplete[(Sin | Cos | Tan | Exp | Log | Sqrt | Abs)[x_]], vars_] :=
    checkFormula[HoldComplete[x], vars];
checkFormula[HoldComplete[Power[x_, e_Integer]], vars_] := (
    widgetRequire[Abs[widgetNumber[HoldComplete[e]]] <= 8]; checkFormula[HoldComplete[x], vars]
);
checkFormula[HoldComplete[Pi | E], _] := Null;
checkFormula[h : HoldComplete[_Symbol], vars_] := widgetRequire[AnyTrue[vars, SameQ[#, h] &]];
checkFormula[h_, _] := widgetNumber[h];

(* Match only held keys. In particular never construct a pattern from a
   notebook symbol, even for the fixed M8 display letters. *)
slotRule[key_HoldComplete, value_] := (s_Symbol /; HoldComplete[s] === key) -> value;
widgetReplace[expr_, vars_, values_] := expr /. MapThread[slotRule, {vars, values}];
(* Substitute under HoldComplete, including symbols with delayed own values.
   Convert constants before introducing slots: avoid giant exact powers while
   leaving slot indices exact. *)
widgetFunction[formula_HoldComplete, vars_List, nDomains_Integer] := Module[{body, slots},
    body = formula /. n_Integer :> N[n];
    slots = Slot /@ Range[Length[vars]];
    body = widgetReplace[body, vars, slots];
    widgetRequire[AllTrue[Drop[slots, nDomains], !FreeQ[body, #] &]];
    Apply[Function, body]
];

widgetMaxParameters = 3;
initialManipulateDefaults = DefaultValues[Manipulate];
widgetPlan[h : HoldComplete[Manipulate[body_, args__]]] := Catch[Module[
    {specs, manual, continuous, controls, math, plan},
    widgetRequire[LeafCount[h] <= 128 && Depth[h] <= 20 && ByteCount[h] <= 16384];
    widgetRequire[DefaultValues[Manipulate] === initialManipulateDefaults];
    If[MatchQ[HoldComplete[body], HoldComplete[_D | _Expand | _Integrate | _Column]], Return[exactPlan[h]]];
    If[h === widgetChoiceInput, Return[widgetChoicePlan[]]];
    specs = heldArgs[HoldComplete[args]];
    manual = Last[specs] === HoldComplete[ContinuousAction -> None];
    continuous = Last[specs] === HoldComplete[ContinuousAction -> True];
    If[manual || continuous || Last[specs] === HoldComplete[ContinuousAction -> False], specs = Most[specs]];
    widgetRequire[1 <= Length[specs] <= widgetMaxParameters];
    controls = widgetControl[#, continuous] & /@ specs;
    math = !MatchQ[HoldComplete[body], HoldComplete[_Plot | _Plot3D | _ParametricPlot | _ParametricPlot3D | _PolarPlot]];
    plan = If[math, widgetMathPlan, widgetPlotPlan][HoldComplete[body], First /@ controls];
    Join[plan, <|"controls" -> (Last /@ controls), "numericChoices" -> controls[[All, 2]],
        "manual" -> manual, "math" -> math|>]
], badWidget];
widgetPlan[_] := $Failed;

(* Only labels and indices go on the wire. Keep one private table per slot,
   with None for a slider. Check indices again when taking the render snapshot. *)
validChoiceIndex[choices_, index_] := ListQ[choices] && IntegerQ[index] && 0 <= index < Length[choices];
widgetSelection[None, value_] := value;
widgetSelection[choices_List, index_] := (widgetRequire[validChoiceIndex[choices, index]]; choices[[index + 1]]);
widgetSelection[_, _] := Throw[$Failed, badWidget];

widgetNumericData[plan_, raw_] := Catch[Module[{values},
    If[KeyExistsQ[plan, "choices"], Return[widgetChoicePlot[plan, raw]]];
    widgetRequire[ListQ[raw] && Length[raw] == Length[plan["numericChoices"]]];
    values = MapThread[widgetSelection, {plan["numericChoices"], raw}];
    If[plan["math"], widgetMath, widgetPlot][plan, values]
], badWidget];

renderWidget[plan_, values_] := Block[{$AllowInternet = False, $publishOutput = False, $Messages = {}},
    If[KeyExistsQ[plan, "exact"],
        Quiet[TimeConstrained[MemoryConstrained[
            BlockRandom[Check[Catch[exactFrame[plan, values], badWidget], $Failed]],
            128 2^20, $Failed], 4, $Failed]],
        Quiet[TimeConstrained[MemoryConstrained[
            BlockRandom[widgetFrame[widgetNumericData[plan, values]]], 256 2^20, $Failed], 10, $Failed]]
    ]
];

(* A panel owns all of its comms. Children are opened before the parent, and
   the Output contains its first frame before any client attaches a view. *)
widgetPanels = <||>;
widgetID[] := StringDelete[CreateUUID[], "-"];
widgetState[kind_, traits_] := Module[{output = kind === "Output", module, version},
    module = If[output, "@jupyter-widgets/output", "@jupyter-widgets/controls"];
    version = If[output, "1.0.0", "2.0.0"];
    Join[<|"_model_name" -> kind <> "Model", "_model_module" -> module, "_model_module_version" -> version,
           "_view_name" -> kind <> "View", "_view_module" -> module, "_view_module_version" -> version|>, traits]
];
widgetDisplay[data_] := <|"output_type" -> "display_data", "data" -> data, "metadata" -> <||>|>;
(* MIME alternatives describe the entire initial result. Live records are
   distinct displays, committed together only after a successful render. *)
widgetFrame[data_Association] := <|"static" -> data, "outputs" -> {widgetDisplay[data]}|>;
widgetFrame[_] := $Failed;
widgetError[name_, text_] := <|"output_type" -> "error", "ename" -> name, "evalue" -> text,
    "traceback" -> {name <> ": " <> text}|>;
widgetUpdate[id_, state_, method_:"update"] := publish["comm_msg", <|"comm_id" -> id,
    "data" -> <|"method" -> method, "state" -> state, "buffer_paths" -> {}|>|>];
widgetClose[id_] := publish["comm_close", <|"comm_id" -> id, "data" -> <||>|>];
closePanel[root_, except_:None] := Module[{ids = Keys[widgetPanels[root]["states"]]},
    KeyDropFrom[widgetPanels, root];
    Scan[widgetClose, DeleteCases[Reverse[ids], except]]
];
closeWidgets[] := Scan[closePanel, Keys[widgetPanels]];

openPanel[plan_, data_] := Module[{root = widgetID[], output = widgetID[], inputs, states},
    inputs = Table[widgetID[], Length[plan["controls"]]];
    states = AssociationThread[inputs, widgetState @@@ plan["controls"]];
    If[plan["manual"], states[widgetID[]] = widgetState["Button", <|"description" -> "Update", "disabled" -> False|>]];
    states[output] = widgetState["Output", <|"msg_id" -> "", "outputs" -> data["outputs"]|>];
    states[root] = widgetState["VBox", <|"children" -> ("IPY_MODEL_" <> # & /@ Keys[states])|>];
    If[Length[widgetPanels] >= 16, closePanel[First[Keys[widgetPanels]]]];
    widgetPanels[root] = <|"plan" -> KeyDrop[plan, "controls"], "inputs" -> inputs,
        "output" -> output, "states" -> states|>;
    KeyValueMap[Function[{id, state}, publish["comm_open", <|"comm_id" -> id, "target_name" -> "jupyter.widget",
        "data" -> <|"state" -> state, "buffer_paths" -> {}|>|>, <|"version" -> "2.1.0"|>]], states];
    publishBundle[Append[data["static"], "application/vnd.jupyter.widget-view+json" ->
        <|"version_major" -> 2, "version_minor" -> 0, "model_id" -> root|>]]
];

(* Choose the editable trait from kernel-owned state, never from the patch. *)
widgetTrait[state_] := If[KeyExistsQ[state, "index"], "index", "value"];
widgetValue[state_] := state[widgetTrait[state]];
publishWidget[plan_] := Module[{data},
    data = renderWidget[plan, widgetValue[Last[#]] & /@ plan["controls"]];
    If[!AssociationQ[data], Return[False]];
    AbortProtect[openPanel[plan, data]];
    True
];

commInfoRequestHandler[] := Module[{target = Lookup[loopState["frameAssoc"]["content"], "target_name", Null], ids},
    ids = If[MemberQ[{Null, "jupyter.widget"}, target],
        Flatten[Keys[#["states"]] & /@ Values[widgetPanels]], {}];
    reply["comm_info_reply", <|"status" -> "ok", "comms" ->
        AssociationMap[<|"target_name" -> "jupyter.widget"|> &, ids]|>]
];

validSliderValue[state_, value_] := (IntegerQ[value] || MachineNumberQ[value]) &&
    (state["_model_name"] =!= "IntSliderModel" || IntegerQ[value]) &&
    state["min"] <= value <= state["max"] && onSliderGrid[value, state["min"], state["step"]];

(* AbortProtect in dispatchComm covers state transitions and sends. Only the
   computation is interruptible. Errors belong to the Output, not to a cell. *)
refreshPanel[root_] := Module[{panel = widgetPanels[root], output, values, data, records},
    output = panel["output"];
    values = widgetValue[panel["states"][#]] & /@ panel["inputs"];
    Internal`AllowExceptions[CheckAbort[
        data = renderWidget[panel["plan"], values],
        records = {widgetError["KeyboardInterrupt", "Evaluation aborted"]}
    ]];
    If[!ListQ[records], records = If[AssociationQ[data], data["outputs"],
        {widgetError["EvaluationError", "Result unavailable or rendering limit exceeded"]}]];
    widgetPanels[root, "states", output, "outputs"] = records;
    widgetUpdate[output, <|"outputs" -> records|>]
];

widgetChoiceTable[panel_, id_] := With[{plan = panel["plan"]},
    If[KeyExistsQ[plan, "choices"], plan["choices"],
        Extract[plan["numericChoices"], FirstPosition[panel["inputs"], id]]]
];

widgetMessage[frame_] := Module[{msg = frame["content"], id, root, data, state, patch, trait, value, valid},
    id = msg["comm_id"];
    If[!StringQ[id] || !TrueQ[1 <= StringLength[id] <= 256], Return[]];
    root = SelectFirst[Keys[widgetPanels], KeyExistsQ[widgetPanels[#]["states"], id] &];
    Switch[frame["header"]["msg_type"],
        "comm_open", If[MissingQ[root], widgetClose[id]]; Return[],
        "comm_close", If[StringQ[root], closePanel[root, id]]; Return[]
    ];
    data = msg["data"];
    If[!StringQ[root] || !AssociationQ[data] || TrueQ[frame["hasBuffers"]] ||
        Lookup[data, "buffer_paths", {}] =!= {}, Return[]];
    state = widgetPanels[root]["states"][id];
    Switch[data["method"],
        "request_state", widgetUpdate[id, state],
        "update",
            patch = data["state"];
            trait = widgetTrait[state];
            If[!MemberQ[widgetPanels[root]["inputs"], id] || !AssociationQ[patch] || Keys[patch] =!= {trait}, Return[]];
            value = patch[trait];
            (* Selection models permit clearing, but these plans require a choice. Only
               a correction should supersede newer pending frontend edits. *)
            If[trait === "index" && value === Null,
                widgetUpdate[id, <|"index" -> state["index"]|>]; Return[]
            ];
            valid = If[trait === "index", validChoiceIndex[widgetChoiceTable[widgetPanels[root], id], value],
                validSliderValue[state, value]];
            If[!TrueQ[valid] || value == state[trait], Return[]];
            widgetPanels[root, "states", id, trait] = value;
            widgetUpdate[id, <|trait -> value|>, If[trait === "index", "echo_update", "update"]];
            If[!widgetPanels[root]["plan"]["manual"], refreshPanel[root]],
        "custom", If[state["_model_name"] === "ButtonModel" && data["content"] === <|"event" -> "click"|>,
            refreshPanel[root]]
    ]
];

End[];
