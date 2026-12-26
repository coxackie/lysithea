(* Editor requests operate on source text, never by evaluating the cell. *)
Begin["WolframLanguageForJupyter`Private`"];

(* CodeParser ships with Engine 15. Load it on the first editor request without
   adding its symbols or dependencies to the notebook's context path. *)
editorTokens[code_String] := Block[{$ContextPath = $ContextPath, nodes},
	If[!MemberQ[$Packages, "CodeParser`"], Quiet[Needs["CodeParser`" -> None]]];
	nodes = Quiet[CodeParser`CodeTokenize[code, CodeParser`SourceConvention -> "SourceCharacterIndex"]];
	If[ListQ[nodes], editorToken /@ nodes, {}]
];

(* Convert 1-based inclusive source spans to Jupyter's half-open character offsets. *)
editorToken[node_] := Module[{text = node[[2]], span = node[[3]][CodeParser`Source], kind},
	kind = Which[
		StringStartsQ[text, "(*"] || StringStartsQ[text, "\""] || node[[1]] === String,
			If[Head[node] === CodeParser`ErrorNode, "unfinished", "literal"],
		(* A context ending in a backtick is an unfinished symbol to the parser. *)
		(node[[1]] === Symbol || (Head[node] === CodeParser`ErrorNode && StringEndsQ[text, "`"])) &&
			StringMatchQ[text, (LetterCharacter | DigitCharacter | "$" | "`") ..], "symbol",
		True, "other"
	];
	{kind, text, First[span] - 1, Last[span]}
];

editorCursor[request_] := With[{size = StringLength[request["code"]], pos = request["cursor_pos"]},
	If[IntegerQ[pos], Min[size, Max[0, pos]], size]
];

(* Each unclosed delimiter contributes one indent level. Preserve the head of
   an open call so inspection also works after its opening bracket or a comma. *)
openCalls[tokens_] := Module[{stack = {}, previous = "", text},
	Do[
		text = token[[2]];
		If[StringTrim[text] === "" || StringStartsQ[text, "(*"], Continue[]];
		Which[
			MemberQ[{"[", "(", "{", "<|"}, text], AppendTo[stack, If[text === "[", previous, ""]],
			MemberQ[{"]", ")", "}", "|>"}, text] && stack =!= {}, stack = Most[stack]
		];
		previous = If[First[token] === "symbol", text, ""],
		{token, tokens}
	];
	stack
];

completenessData[code_String] := Module[{length = SyntaxLength[code], tokens, depth},
	If[!IntegerQ[length], Return[<|"status" -> "unknown"|>]];
	If[length == StringLength[code] && (StringTrim[code] === "" || SyntaxQ[code]),
		Return[<|"status" -> "complete"|>]];
	tokens = editorTokens[code];
	If[length > StringLength[code] || AnyTrue[tokens, First[#] === "unfinished" &],
		depth = Max[1, Length[openCalls[tokens]]];
		<|"status" -> "incomplete", "indent" -> StringRepeat["  ", depth]|>,
		<|"status" -> "invalid"|>
	]
];

(* Only the escape immediately before the cursor is replaced. Keep support for
   both the Wolfram long name and the upstream vertical-ellipsis alias syntax. *)
characterPrefix[before_] := FirstCase[StringCases[before,
	(("\\[" ~~ (LetterCharacter | DigitCharacter) ... ~~ ("]" | "")) |
	 (verticalEllipsis ~~ Except[WhitespaceCharacter | verticalEllipsis] .. ~~ (verticalEllipsis | ""))) ~~ EndOfString
], _String, ""];

characterMatches[prefix_] := Module[{key = prefix},
	If[KeyExistsQ[unicodeNamedCharactersReplacements, key],
		Return[{unicodeNamedCharactersReplacements[key]}]];
	If[StringEndsQ[key, "]"], key = StringDrop[key, -1]];
	Values[KeySelect[unicodeNamedCharactersReplacements, StringStartsQ[#, key] &]]
];

symbolMatches[prefix_String] := Module[{names, context, contexts},
	(* Names omits the context of a visible symbol even for a qualified query. *)
	If[StringContainsQ[prefix, "`"],
		context = StringTake[prefix, Last[Last[StringPosition[prefix, "`"]]]];
		names = Select[Names[prefix <> "*"], !containsPUAQ[#] &, 128];
		Return[(context <> Last[StringSplit[#, "`"]] &) /@ names]
	];
	contexts = DeleteCases[DeleteDuplicates[Append[$ContextPath, $Context]], "WolframLanguageForJupyter`"];
	names = Block[{$ContextPath = contexts}, Names[prefix <> "*"]];
	Join[Select[contexts, StringStartsQ[#, prefix] &], names]
];

completionData[request_] := Module[
	{code = request["code"], cursor = editorCursor[request], token, prefix, suffix, start, end, matches = {}},
	start = end = cursor;
	token = SelectFirst[editorTokens[code], #[[3]] < cursor <= #[[4]] &, None];
	If[token =!= None && !MemberQ[{"literal", "unfinished"}, First[token]],
		prefix = characterPrefix[StringTake[code, cursor]];
		Which[
			prefix =!= "",
			start = cursor - StringLength[prefix];
			If[StringStartsQ[prefix, "\\["] && !StringEndsQ[prefix, "]"],
				suffix = StringCases[StringDrop[code, cursor],
					StartOfString ~~ (LetterCharacter | DigitCharacter) ... ~~ "]"];
				If[suffix =!= {}, end += StringLength[First[suffix]]]
			];
			matches = Select[characterMatches[prefix], !containsPUAQ[#] &],
			First[token] === "symbol",
			{start, end} = token[[{3, 4}]];
			prefix = StringTake[token[[2]], cursor - start];
			matches = symbolMatches[prefix]
		]
	];
	<|"status" -> "ok", "matches" -> Take[DeleteDuplicates[matches], UpTo[128]],
		"cursor_start" -> start, "cursor_end" -> end, "metadata" -> <||>|>
];

inspectionTarget[code_, position_] := Module[{tokens = editorTokens[code], cursor = position, token, calls},
	token = SelectFirst[tokens, #[[3]] < cursor <= #[[4]] &, None];
	If[token =!= None,
		If[MemberQ[{"literal", "unfinished"}, First[token]], Return[""]];
		If[First[token] === "symbol", Return[token[[2]]]]
	];
	(* Immediately after a closing bracket, inspect the call it just closed. *)
	If[token =!= None && token[[2]] === "]", cursor = token[[3]]];
	calls = DeleteCases[openCalls[Select[tokens, #[[4]] <= cursor &]], ""];
	If[calls =!= {}, Return[Last[calls]]];
	token = SelectFirst[tokens, #[[3]] == cursor && First[#] === "symbol" &, None];
	If[token === None, "", token[[2]]]
];

(* Built-in usage is loaded lazily. Inline simple subscripts (xmin, y1, ...)
   so a wrapped tooltip doesn't detach them. Leave other boxes to OutputForm. *)
systemUsage[name_, detailed_] := Module[{usage, lines},
	usage = Quiet[Information[name, "Usage"]];
	If[!StringQ[usage] || usage === name, Return[""]];
	usage = StringReplace[usage, RegularExpression[
		"SubscriptBox\\[StyleBox\\[\"(\\w+)\", \"T[IR]\"\\], StyleBox\\[\"(\\w+)\", \"T[IR]\"\\]\\]"] -> "\"$1$2\""];
	lines = StringSplit[usage, "\n"];
	If[!detailed, lines = Take[lines, UpTo[1]]];
	StringReplace[StringRiffle[ToString[#, OutputForm, PageWidth -> Infinity] & /@ lines, "\n\n"],
		{"\[InvisibleSpace]" -> "", "\[InvisibleComma]" -> ",", "\[InvisibleApplication]" -> " ",
		 "\[Rule]" -> "->", "\[RuleDelayed]" -> ":>"}]
];

(* Read only literal usage strings and held definition patterns. In particular,
   inspecting a delayed assignment must not run its right-hand side. *)
userUsage[name_] := Module[{usage, patterns},
	usage = FirstCase[Messages[name],
		Verbatim[RuleDelayed][Verbatim[HoldPattern][Verbatim[MessageName][_, "usage"]], s_String] :> s, ""];
	If[usage =!= "", Return[usage]];
	If[MemberQ[Attributes[name], ReadProtected], Return[""]];
	patterns = First /@ Take[DownValues[name], UpTo[5]];
	StringRiffle[(StringReplace[ToString[#, InputForm, PageWidth -> Infinity],
		StartOfString ~~ "HoldPattern[" ~~ body__ ~~ "]" ~~ EndOfString :> body] &) /@ patterns, "\n"]
];

inspectionData[request_] := Module[{target, context, name, detailed, text, attrs, data = <||>},
	target = inspectionTarget[request["code"], editorCursor[request]];
	If[target =!= "" && !StringEndsQ[target, "`"] && Names[target] =!= {},
		context = With[{symbol = target}, Context[symbol]];
		name = context <> Last[StringSplit[target, "`"]];
		detailed = TrueQ[request["detail_level"] > 0];
		text = If[context === "System`", systemUsage[name, detailed], userUsage[name]];
		If[text === "", text = name];
		If[detailed,
			attrs = With[{symbol = name}, ToString[Attributes[symbol], InputForm]];
			text = text <> "\n\nContext: " <> context <> "\nAttributes: " <> attrs
		];
		data["text/plain"] = text
	];
	<|"status" -> "ok", "found" -> (data =!= <||>), "data" -> data, "metadata" -> <||>|>
];

End[];
