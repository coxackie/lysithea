(************************************************
				KernelForWolframLanguage-
					ForJupyter.wl
*************************************************
Description:
	Entry point for WolframLanguageForJupyter
		kernels started by Jupyter
Symbols defined:
	loop
*************************************************)

(************************************
	begin the
		WolframLanguageForJupyter
		package
*************************************)

(* begin the WolframLanguageForJupyter package *)
BeginPackage["WolframLanguageForJupyter`"];

(************************************
	get required paclets
*************************************)

(* obtain ZMQ utilities *)
Needs["ZeroMQLink`"]; (* SocketReadMessage *)

(************************************
	load required
		WolframLanguageForJupyter
		files
*************************************)

Get[FileNameJoin[{DirectoryName[$InputFileName], "Initialization.wl"}]]; (* initialize WolframLanguageForJupyter; loopState, shellSocket, controlSocket, ioPubSocket *)

Get[FileNameJoin[{DirectoryName[$InputFileName], "SocketUtilities.wl"}]]; (* sendFrame *)
Get[FileNameJoin[{DirectoryName[$InputFileName], "MessagingUtilities.wl"}]]; (* getFrameAssoc, createReplyFrame *)

Get[FileNameJoin[{DirectoryName[$InputFileName], "RequestHandlers.wl"}]]; (* isCompleteRequestHandler, executeRequestHandler, completeRequestHandler *)

(************************************
	private symbols
*************************************)

(* begin the private context for WolframLanguageForJupyter *)
Begin["`Private`"];

lysitheaVersion = StringTrim[ReadString[FileNameJoin[{DirectoryName[$InputFileName], "VERSION"}]]];
If[!StringQ[lysitheaVersion] || lysitheaVersion === "",
	WriteString["stderr", "Lysithea: missing or empty VERSION file.\n"]; Quit[1]
];

(* define the evaluation loop *)
loop[] := 
	Module[
		{
			(* the socket that has become ready *)
			readySocket,

			requestType, queued
		},
		While[True,
			queued = loopState["pending"] =!= {};
			If[queued,
				readySocket = shellSocket;
				loopState["frameAssoc"] = First[loopState["pending"]];
				loopState["pending"] = Rest[loopState["pending"]],
				readySocket = First[SocketWaitNext[{shellSocket, controlSocket}]];
				loopState["frameAssoc"] = getFrameAssoc[readySocket]
			];
			If[!AssociationQ[loopState["frameAssoc"]], Continue[]];
			requestType = loopState["frameAssoc"]["header"]["msg_type"];
			(* Unlike queued executions, comms drained by stop_on_error are still live. *)
			If[MemberQ[{"comm_open", "comm_msg", "comm_close"}, requestType],
				If[readySocket === shellSocket, Return["comm"], Continue[]]
			];
			If[!MemberQ[{"kernel_info_request", "is_complete_request", "execute_request",
				"complete_request", "inspect_request", "history_request", "comm_info_request", "shutdown_request"},
								requestType], Continue[]];
			(* Arm the launcher's interrupt handling before publishing busy. *)
			If[requestType === "execute_request",
				If[readySocket =!= shellSocket, Continue[]];
				If[!queued, Return["execute"]]
			];
			publishBusy[];
			Switch[requestType,
				"execute_request",
				loopState["replyMsgType"] = "execute_reply";
				loopState["replyContent"] = "{\"status\":\"aborted\"}";,
				"history_request", historyRequestHandler[];,
				"comm_info_request", commInfoRequestHandler[];,
				"kernel_info_request",
				loopState["replyMsgType"] = "kernel_info_reply";
				loopState["replyContent"] = ExportString[<|
					"status" -> "ok", "protocol_version" -> "5.3",
					"implementation" -> "Lysithea", "implementation_version" -> lysitheaVersion,
					"language_info" -> <|"name" -> "Wolfram Language", "version" -> First[StringSplit[$Version]],
						"mimetype" -> "application/vnd.wolfram.m", "file_extension" -> ".wl",
						"pygments_lexer" -> "mathematica", "codemirror_mode" -> "mathematica"|>,
					"banner" -> "Lysithea " <> lysitheaVersion <> "\nWolfram Engine " <> $Version, "help_links" -> {}
				|>, "RawJSON", "Compact" -> True];,
				"is_complete_request", isCompleteRequestHandler[];,
				"complete_request", completeRequestHandler[];,
				"inspect_request", inspectRequestHandler[];,
				"shutdown_request",
				closeWidgets[];
				loopState["replyMsgType"] = "shutdown_reply";
				loopState["replyContent"] = ExportString[<|"status" -> "ok", "restart" ->
					TrueQ[loopState["frameAssoc"]["content"]["restart"]]|>, "RawJSON"];
				loopState["doShutdown"] = True;,
				_, Continue[]
			];
			finish[readySocket];
			If[loopState["doShutdown"], Return["shutdown"]];
		];
	];

publishBusy[] := sendFrame[ioPubSocket, createReplyFrame[loopState["frameAssoc"], "status",
	"{\"execution_state\":\"busy\"}", False]];

(* Only the handler is interruptible. Finish the original request even on abort. *)
execute[] := (
	CheckAbort[AbortProtect[
		publishBusy[];
		beginExecution[];
		CheckAbort[executeRequestHandler[], executionFailed["KeyboardInterrupt", "Evaluation aborted"]];
		finishExecution[];
		finish[shellSocket];
	], Null];
	"done"
);

(* One-way shell messages have a status boundary, never an execute or shell reply. *)
dispatchComm[] := (
	CheckAbort[AbortProtect[
		publishBusy[];
		widgetMessage[loopState["frameAssoc"]];
		publishIdle[];
	], Null];
	"done"
);

finish[readySocket_] := Module[{frame = loopState["frameAssoc"]},
	sendFrame[readySocket, createReplyFrame[frame, loopState["replyMsgType"],
		loopState["replyContent"], False]];
	publishIdle[]
];

publishIdle[] := sendFrame[ioPubSocket, createReplyFrame[loopState["frameAssoc"], "status",
	"{\"execution_state\":\"idle\"}", False]];

(* end the private context for WolframLanguageForJupyter *)
End[]; (* `Private` *)

(************************************
	end the
		WolframLanguageForJupyter
		package
*************************************)

(* end the WolframLanguageForJupyter package *)
EndPackage[]; (* WolframLanguageForJupyter` *)
(* EndPackage exposes adapter names such as the evaluator's line iterator.
   Keep them explicitly addressable, but never resolve notebook input to them. *)
$ContextPath = DeleteCases[$ContextPath, "WolframLanguageForJupyter`"];

(************************************
	evaluate loop[]
*************************************)

(* start the loop *)
WolframLanguageForJupyter`Private`loop[]

(* This setup does not preclude dynamics or widgets. *)
