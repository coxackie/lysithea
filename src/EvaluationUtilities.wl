(* Simulate Wolfram input lines inside the launcher's WSTP evaluation. *)
If[!TrueQ[WolframLanguageForJupyter`Private`$GotEvaluationUtilities],
	WolframLanguageForJupyter`Private`$GotEvaluationUtilities = True;
	Get[FileNameJoin[{DirectoryName[$InputFileName], "Initialization.wl"}]];

	Begin["`Private`"];

	(* Print uses the dynamically scoped $Output. Explicit stdout writes bypass it. *)
	Unprotect[Write, WriteString];
	Write["stdout", args___] /; TrueQ[$evaluating] :=
		Write[loopState["WolframLanguageForJupyter-stdout"], args];
	Write[{before___, "stdout", after___}, args___] /; TrueQ[$evaluating] :=
		Write[{before, loopState["WolframLanguageForJupyter-stdout"], after}, args];
	WriteString["stdout", args___] /; TrueQ[$evaluating] :=
		WriteString[loopState["WolframLanguageForJupyter-stdout"], args];
	WriteString[{before___, "stdout", after___}, args___] /; TrueQ[$evaluating] :=
		WriteString[{before, loopState["WolframLanguageForJupyter-stdout"], after}, args];
	Protect[Write, WriteString];

	(* Ask the client to exit rather than killing WSTP before the reply. *)
	Unprotect[Quit, Exit];
	Quit[code_Integer:0] /; TrueQ[$evaluating] := (loopState["askExit"] = True; Null);
	Exit[code_Integer:0] /; TrueQ[$evaluating] := (loopState["askExit"] = True; Null);
	Protect[Quit, Exit];

	SetAttributes[formatMessage, HoldAll];
	formatMessage[name_, text_] := (
		If[TrueQ[$publishOutput],
			publishStream["stderr", ToString[HoldForm[name]] <> ": " <> ToString[text] <> "\n"]
		];
		""
	);

	(* Store held input and symbolic output, never the MIME representations. *)
	recordInput[index_, source_, HoldComplete[expr_]] := WithCleanup[
		Unprotect[In, InString],
		InString[index] = source;
		In[index] := expr,
		Protect[In, InString]
	];
	recordOutput[index_, value_] := WithCleanup[
		Unprotect[Out], Out[index] = value, Protect[Out]
	];

	evaluateLines[code_, store_] := Module[
		{lines, source = "", index = loopState["wolframLine"], held, value = Null, plan, error = None},
		lines = StringSplit[applyHook[$PreRead, code], "\r\n" | "\n" | "\r", All];
		Do[
			source = If[source === "", line, source <> "\n" <> line];
			If[StringTrim[source] === "", source = ""; Continue[]];
			If[!SyntaxQ[source], Continue[]];
			held = ToExpression[source, InputForm, HoldComplete];
			If[!MatchQ[held, HoldComplete[_]], Break[]];

			$Line = ++index;
			recordInput[index, source, held];
			If[store, loopState["wolframLine"] = index; $pendingLine = index];
			(* Engine 15 evaluates control specs and options even though Manipulate
			   has HoldAll. Validate before evaluation, including hidden requests. *)
			plan = If[MatchQ[held, HoldComplete[_Manipulate]], widgetPlan[held], None];
			value = Which[
				plan === $Failed, held,
				MatchQ[held, HoldComplete[CompoundExpression[_Manipulate, Null]]], Null,
				True, Replace[held, HoldComplete[expr_] :> applyHook[$Pre, expr]]
			];
			value = applyHook[$Post, value];
			recordOutput[index, value];
			$pendingLine = None;
			(* A literal $Aborted is a valid result; only CheckAbort signals an interrupt. *)
			If[value === $Failed || MatchQ[value, _Failure],
				error = executionError["EvaluationError", ToString[value, InputForm]];
								Break[]
			];
			If[TrueQ[loopState["askExit"]], Break[]];
			If[TrueQ[$publishOutput] && value =!= Null,
				(* Only an explicit, unchanged input may create a panel. In particular,
				   a Manipulate returned by Out, a variable or ListAnimate cannot. *)
				If[!(AssociationQ[plan] && OwnValues[$PrePrint] === {} &&
					With[{result = value}, held === HoldComplete[result]] && TrueQ[publishWidget[plan]]),
					publishBundle[resultData[applyHook[$PrePrint, value]]]
				]
			];
			source = "",
			{line, lines}
		];
		If[error =!= None, Return[error]];
		If[source =!= "" && !TrueQ[loopState["askExit"]],
			Return[executionError["SyntaxError", "Invalid or incomplete input: " <> source]]
		];
		<|"status" -> "ok", "value" -> value|>
	];

	simulatedEvaluate[code_String, store_, publish_] := Block[
		{$Line = loopState["wolframLine"], $pendingLine = None, $evaluating = True, $publishOutput = publish,
		 $Output = {loopState["WolframLanguageForJupyter-stdout"]}, $Messages = {},
		 Internal`$MessageFormatter = formatMessage},
		Module[{result, completed = False, aborted = False},
			(* AllowExceptions contains uncaught Throw etc. It also turns an abort
			   into a value, so detect the actual abort inside that boundary. *)
			Internal`AllowExceptions[CheckAbort[
				result = If[store, evaluateLines[code, True],
					(* Temporary lines still support % within a hidden multiline cell. *)
					Internal`InheritedBlock[{In, InString, Out}, evaluateLines[code, False]]
				];
				completed = True,
				aborted = True
			]];
			(* A throw or interrupt between In and Out must not leave a hole in % history. *)
			If[IntegerQ[$pendingLine], recordOutput[$pendingLine, If[aborted, $Aborted, $Failed]]];
			If[aborted, Abort[]];
			If[completed, result, executionError["EvaluationError", "Uncaught Wolfram exception"]]
		]
	];

	End[];
]
