(* Jupyter shell requests and their associated IOPub messages. *)
If[!TrueQ[WolframLanguageForJupyter`Private`$GotRequestHandlers],
	WolframLanguageForJupyter`Private`$GotRequestHandlers = True;
	Get[FileNameJoin[{DirectoryName[$InputFileName], "Initialization.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "SocketUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "MessagingUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "EvaluationUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "OutputHandlingUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "AnimationUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "CompletionUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "WidgetUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "WidgetPlots.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "WidgetMath.wl"}]];
	Block[{$ContextPath = {"System`"}},
		Get[FileNameJoin[{DirectoryName[$InputFileName], "WidgetExact.wl"}]]
	];

	Begin["`Private`"];

	reply[type_, content_Association] := (
		loopState["replyMsgType"] = type;
		loopState["replyContent"] = ExportByteArray[content, "RawJSON", "Compact" -> True]
	);

	publish[type_, content_Association, metadata_Association : <||>] := sendFrame[ioPubSocket,
		createReplyFrame[loopState["frameAssoc"], type,
			ExportByteArray[content, "RawJSON", "Compact" -> True], False, metadata]];

	publishStream[name_, text_] := If[TrueQ[$publishOutput] && text =!= "",
		publish["stream", <|"name" -> name, "text" -> text|>]
	];

	beginExecution[] := Module[{request = loopState["frameAssoc"]["content"]},
		loopState["silent"] = TrueQ[request["silent"]];
		loopState["storeHistory"] = !loopState["silent"] && TrueQ[Lookup[request, "store_history", True]];
		loopState["askExit"] = False;
		loopState["failed"] = False;
		loopState["historyOutput"] = {};
		If[loopState["storeHistory"], loopState["executionCount"] += 1];
		If[!loopState["silent"], publish["execute_input", <|
			"execution_count" -> loopState["executionCount"], "code" -> request["code"]|>]]
	];

	resultData[value_] := Module[{data, rich},
		data = WolframLanguageForJupyter`Private`Tables`bundle[HoldComplete[value], loopState["silent"]];
		(* A single plot can exceed the scalar table depth limit. Only replace
		   its notice if the bounded renderer validates the entire grid. *)
		If[data === WolframLanguageForJupyter`Private`Tables`limit && !loopState["silent"] && MatchQ[value, _Grid],
			rich = richData[value];
			If[KeyExistsQ[rich, "image/svg+xml"], Return[Append[rich, "text/plain" -> toText[value]]]]
		];
		If[AssociationQ[data], Return[data]];
		data = <|"text/plain" -> toText[value]|>;
		(* Silent user expressions get text only, without rendering work. *)
		If[loopState["silent"], Return[data]];
		rich = richData[value];
		If[rich === <||>, data["text/html"] = toOutTextHTML[value, data["text/plain"]]];
		Join[data, rich]
	];


	publishBundle[data_Association] := (
		If[loopState["storeHistory"], AppendTo[loopState["historyOutput"], data["text/plain"]]];
		publish["execute_result", <|"execution_count" -> loopState["executionCount"],
			"metadata" -> <||>, "data" -> data|>]
	);

	executionError[name_, text_] := <|"status" -> "error", "ename" -> name,
		"evalue" -> text, "traceback" -> {name <> ": " <> text}|>;

	executionFailed[name_, text_] := executionFailed[executionError[name, text]];
	executionFailed[error_Association] := (
		loopState["failed"] = True;
		reply["execute_reply", Append[error, "execution_count" -> loopState["executionCount"]]];
		If[!loopState["silent"], publish["error", KeyDrop[error, "status"]]]
	);

	userExpression[code_] := Module[{result = simulatedEvaluate[code, False, False]},
		If[result["status"] === "error", result,
			<|"status" -> "ok", "data" -> resultData[result["value"]], "metadata" -> <||>|>]
	];

	executeRequestHandler[] := Module[{request = loopState["frameAssoc"]["content"], result, expressions},
		result = simulatedEvaluate[request["code"], loopState["storeHistory"], !loopState["silent"]];
		If[result["status"] === "error", Return[executionFailed[result]]];
		expressions = Lookup[request, "user_expressions", <||>];
		reply["execute_reply", <|
			"status" -> "ok", "execution_count" -> loopState["executionCount"],
			"user_expressions" -> If[AssociationQ[expressions], userExpression /@ expressions, <||>],
			"payload" -> If[loopState["askExit"], {<|"source" -> "ask_exit", "keepkernel" -> False|>}, {}]
		|>]
	];

	finishExecution[] := Module[{request = loopState["frameAssoc"]["content"], output, frame},
		If[loopState["storeHistory"],
			output = loopState["historyOutput"];
			AppendTo[loopState["history"], {loopState["executionCount"], request["code"],
				If[output === {}, Null, StringRiffle[output, "\n"]]}];
			If[Length[loopState["history"]] > 1000, loopState["history"] = Rest[loopState["history"]]]
		];
		(* Only work already waiting before the error reply is eligible for abort.
		   The event loop services non-execute requests from this snapshot normally. *)
		If[loopState["failed"] && TrueQ[Lookup[request, "stop_on_error", True]],
			While[TrueQ[SocketReadyQ[shellSocket]],
				frame = getFrameAssoc[shellSocket];
				If[AssociationQ[frame], AppendTo[loopState["pending"], frame]]
			]
		]
	];

	(* Session 1 is the only session retained; 0 denotes the current session. *)
	historyRequestHandler[] := Module[
		{request = loopState["frameAssoc"]["content"], rows = loopState["history"], mode,
		 start, stop, pattern, tailCount, output},
		mode = request["hist_access_type"];
		Switch[mode,
			"range",
			start = Lookup[request, "start", 1];
			stop = Replace[Lookup[request, "stop", Null], Null -> Infinity];
			rows = If[MemberQ[{0, 1}, Lookup[request, "session", 0]],
				Select[rows, start <= First[#] < stop &], {}],
			"search",
			(* Translate glob wildcards, keeping Wolfram's own @ and backslash literal. *)
			pattern = StringExpression @@ (Characters[Lookup[request, "pattern", "*"]] /.
				{"*" -> BlankNullSequence[], "?" -> Blank[], "@" -> "\\@", "\\" -> "\\\\"});
			rows = Select[rows, StringMatchQ[#[[2]], pattern] &];
			If[TrueQ[request["unique"]], rows = Reverse[DeleteDuplicatesBy[Reverse[rows], #[[2]] &]]],
			"tail", Null,
			_, rows = {}
		];
		tailCount = request["n"];
		If[mode =!= "range" && IntegerQ[tailCount], rows = Take[rows, -Min[Length[rows], Max[0, tailCount]]]];
		output = TrueQ[request["output"]];
		reply["history_reply", <|"status" -> "ok", "history" ->
			({1, First[#], If[output, Rest[#], #[[2]]]} & /@ rows)|>]
	];

	isCompleteRequestHandler[] := reply["is_complete_reply",
		WolframLanguageForJupyter`Private`completenessData[loopState["frameAssoc"]["content"]["code"]]];

	completeRequestHandler[] := reply["complete_reply",
		WolframLanguageForJupyter`Private`completionData[loopState["frameAssoc"]["content"]]];

	inspectRequestHandler[] := reply["inspect_reply",
		WolframLanguageForJupyter`Private`inspectionData[loopState["frameAssoc"]["content"]]];

	End[];
]
