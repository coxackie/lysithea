(* Inspect evaluated tables under hold. Only newly constructed rows of checked
   scalars may reach the plain writer and the Jupyter JSON encoder. *)
Begin["WolframLanguageForJupyter`Private`Tables`"];

empty = With[{a = <||>}, HoldComplete[a]];
canInspect = MemberQ[Attributes[System`Private`HoldNoEntryQ], HoldAllComplete];
(* Engine 15 loads Dataset lazily. Resolve its options at trusted startup,
   then compare only held defaults; option values may later have definitions. *)
Options[Dataset];
datasetDefaults = DefaultValues[Dataset];
gridDefaults = DefaultValues[Grid];
tableDefaults = DefaultValues[TableForm];
limit = <|"text/plain" -> "Table not shown: display limit exceeded."|>;
require[test_] := If[!TrueQ[test], Throw[unsupported, rejected]];
bound[test_] := If[!TrueQ[test], Throw[limit, rejected]];
checkSize[h_] := bound[ByteCount[h] <= 2^20 && LeafCount[h] <= 16384 && Depth[h] <= 16];

items[h_HoldComplete, max_] := (
    require[Length[h] > 0];
    bound[Length[h] <= max];
    Table[Extract[h, {i}, HoldComplete], {i, Length[h]}]
);
list[HoldComplete[{xs___}], max_] := items[HoldComplete[xs], max];
list[_, _] := require[False];

bytes[s_] := Length[ToCharacterCode[s, "UTF8"]];
string[HoldComplete[s : Except[String[___], _String]], name_] := Module[{max = If[name, 128, 4096], size},
    bound[StringLength[s] <= max && (size = bytes[s]) <= max];
    bound[(remaining -= size) >= 0];
    require[AllTrue[ToCharacterCode[s, "Unicode"],
        32 <= # <= 126 || 160 <= # <= 55295 || 63744 <= # <= 65533 || 65536 <= # < 983040 ||
        (!name && MemberQ[{9, 10, 13}, #]) &]];
    If[name, require[StringTrim[s] =!= "" && StringFreeQ[s, "\:2028" | "\:2029"]]];
    s
];
string[_, _] := require[False];

scalar[h : HoldComplete[_String]] := string[h, False];
(* Besides portability, the range excludes -2^63: Engine 15 RawJSON can emit
   an invalid numeric token for that exact integer. *)
scalar[HoldComplete[n : Except[Integer[___], _Integer]]] := (require[Abs[n] < 2^53]; n);
scalar[HoldComplete[n : Except[Real[___], _Real]]] := (require[MachineNumberQ[n] && Abs[n] <= $MaxMachineNumber]; n);
scalar[HoldComplete[v : (True | False | Null)]] := v;
scalar[_] := require[False];

(* Values or positional lookup can force delayed rules. Match the held rules
   themselves, rejecting RuleDelayed even if its unevaluated RHS is a literal. *)
pair[HoldComplete[Rule[k_, v_]]] := {string[HoldComplete[k], True], scalar[HoldComplete[v]]};
pair[_] := require[False];
record[HoldComplete[Association[r___]], max_] := Transpose[pair /@ items[HoldComplete[r], max]];
record[_, _] := require[False];

records[rows_] := Module[{parsed, names, max = Min[32, Quotient[2048, Length[rows]]]},
    parsed = record[#, max] & /@ rows;
    names = parsed[[1, 1]];
    require[DuplicateFreeQ[names] && AllTrue[parsed, First[#] === names &]];
    {names, parsed[[All, 2]], False}
];
rectangle[h_, headings_:None] := Module[{rows = list[h, 128], max, width, names},
    max = Min[32, Quotient[2048, Length[rows]]];
    rows = list[#, max] & /@ rows;
    width = Length[First[rows]];
    require[AllTrue[rows, Length[#] == width &]];
    names = If[headings === None, Table["Column " <> IntegerString[i], {i, width}],
        string[#, True] & /@ list[headings, max]];
    require[Length[names] == width && DuplicateFreeQ[names]];
    {names, Map[scalar, rows, {2}], headings === None}
];

parse[h : HoldComplete[_Association]] := records[{h}];
parse[h : HoldComplete[{_Association, ___}]] := records[list[h, 128]];
parse[HoldComplete[d : Dataset[data_, _, meta_]]] := Module[{h = HoldComplete[data]},
    require[canInspect && System`Private`HoldNoEntryQ[d] === True && HoldComplete[meta] === empty &&
        DefaultValues[Dataset] === datasetDefaults];
    (* A genuine Dataset is opaque to LeafCount and positional extraction. *)
    checkSize[h];
    If[MatchQ[h, HoldComplete[_Association | {_Association, ___}]], parse[h], rectangle[h]]
];
parse[HoldComplete[Grid[data_, opts___]]] := (
    require[DefaultValues[Grid] === gridDefaults && MatchQ[HoldComplete[opts],
        HoldComplete[] | HoldComplete[Frame -> All] | HoldComplete[Alignment -> Left] |
        HoldComplete[Frame -> All, Alignment -> Left] | HoldComplete[Alignment -> Left, Frame -> All]]];
    rectangle[HoldComplete[data]]
);
parse[HoldComplete[TableForm[data_]]] := (require[DefaultValues[TableForm] === tableDefaults]; rectangle[HoldComplete[data]]);
parse[HoldComplete[TableForm[data_, TableHeadings -> {None, names_List}]]] := (
    require[DefaultValues[TableForm] === tableDefaults]; rectangle[HoldComplete[data], HoldComplete[names]]
);
parse[_] := require[False];

(* Use the wire encoder's decimal spelling for plain too. Test the machine
   bits, not SameQ (which can accept adjacent reals). Batch once per table. *)
realText[{}] := {};
realText[values_] := Module[{raw, decoded, tokens},
    raw = ExportByteArray[values, "RawJSON", "Compact" -> True];
    require[ByteArrayQ[raw]];
    decoded = ImportByteArray[raw, "RawJSON"];
    require[VectorQ[decoded, MachineNumberQ] &&
        BinarySerialize[Developer`ToPackedArray[values]] === BinarySerialize[Developer`ToPackedArray[decoded]]];
    tokens = StringSplit[StringTake[ByteArrayToString[raw, "UTF8"], {2, -2}], ","];
    require[Length[tokens] == Length[values]];
    tokens
];
quote[s_] := "\"" <> StringReplace[s, {"\\" -> "\\\\", "\"" -> "\\\"", "\t" -> "\\t", "\r" -> "\\r",
    "\n" -> "\\n", "\:2028" -> "\\u2028", "\:2029" -> "\\u2029"}] <> "\"";
plain[names_, rows_] := Module[{reals = realText[Cases[rows, _Real, {2}]], index = 0, text},
    text[s_String] := quote[s];
    text[n_Integer] := If[n < 0, "-", ""] <> IntegerString[Abs[n]];
    text[_Real] := reals[[++index]];
    text[True] = "True"; text[False] = "False"; text[Null] = "Null";
    StringRiffle[Prepend[Map[text, rows, {2}], quote /@ names], "\n", "\t"]
];
columnType[values_] := Switch[Union[Head /@ DeleteCases[values, Null]],
    {String}, "string", {Symbol}, "boolean", {Integer}, "integer",
    {Real} | {Integer, Real}, "number", _, "any"];

format[h_, silent_] := Module[{names, rows, generated, kind, result, fields, encoded},
    checkSize[h];
    {names, rows, generated} = parse[h];
    kind = Switch[h, HoldComplete[_Dataset], "Dataset", HoldComplete[_Grid], "Grid",
        HoldComplete[_TableForm], "TableForm", HoldComplete[_Association], "Association", _, "Associations"];
    result = <|"text/plain" -> (kind <> " (" <> IntegerString[Length[rows]] <> " x " <> IntegerString[Length[names]] <>
        If[generated, "; generated column names", ""] <> ")\n" <> plain[names, rows])|>;
    bound[bytes[result["text/plain"]] <= 32768];
    If[silent, Return[result]];
    fields = MapThread[<|"name" -> #1, "type" -> columnType[#2]|> &, {names, Transpose[rows]}];
    result["application/vnd.dataresource+json"] = <|"schema" -> <|"fields" -> fields, "missingValues" -> {}|>,
        "data" -> (AssociationThread[names, #] & /@ rows)|>;
    encoded = ExportByteArray[result, "RawJSON", "Compact" -> True];
    bound[ByteArrayQ[encoded] && Length[encoded] <= 262144];
    result
];

(* None delegates ordinary symbolic results and explicit formatting choices
   to the existing OutputForm path. Never print an opaque Dataset's internals. *)
bundle[h : HoldComplete[_Association | {_Association, ___} | _Dataset | _Grid | _TableForm], silent_] :=
    Block[{$AllowInternet = False, $Messages = {}, WolframLanguageForJupyter`$publishOutput = False,
        remaining = 262144, unsupported = If[MatchQ[h, HoldComplete[_Dataset]],
            <|"text/plain" -> "Dataset not shown: unsupported data or display options."|>, None]},
        If[OwnValues[$PrePrint] =!= {} || Lookup[Options[$Output], FormatType] =!= OutputForm ||
            WolframLanguageForJupyter`$truePageWidth =!= WolframLanguageForJupyter`$defaultPageWidth, Return[None]];
        TimeConstrained[MemoryConstrained[Quiet[Check[Catch[format[h, silent], rejected], limit]],
            64*2^20, limit], 1, limit]
    ];
bundle[_, _] := None;
End[];
