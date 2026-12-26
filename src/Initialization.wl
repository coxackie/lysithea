(************************************************
				Initialization.wl
*************************************************
Description:
	Initialization for
		WolframLanguageForJupyter
Symbols defined:
	$defaultPageWidth,
	loopState,
	applyHook,
	$outputSetToTraditionalForm,
	$outputSetToTeXForm,
	$trueFormatType,
	$truePageWidth,
	connectionAssoc,

	keyString,
	baseString,
	heartbeatString,
	verticalEllipsis,
	unicodeNamedCharactersReplacements,
	ioPubString,
	controlString,
	inputString,
	shellString,
	ioPubSocket,
	controlSocket,
	inputSocket,
	shellSocket,
	startHeartbeat
*************************************************)

(************************************
	Get[] guard
*************************************)

If[
	!TrueQ[WolframLanguageForJupyter`Private`$GotInitialization],
	
	WolframLanguageForJupyter`Private`$GotInitialization = True;

(************************************
	get required paclets
*************************************)

	(* obtain ZMQ utilities *)
	Needs["ZeroMQLink`"]; (* SocketOpen *)

(************************************
	private symbols
*************************************)

	(* begin the private context for WolframLanguageForJupyter *)
	Begin["`Private`"];

(************************************
	set noise settings
*************************************)

	(* make Short[] work *)
	$defaultPageWidth = 89;
	SetOptions[$Output, PageWidth -> $defaultPageWidth];

(* 	do not output messages to the jupyter notebook invocation
	$Messages = {};
	$Output = {}; *)

(************************************
	discover the named unicode
		characters and their names
*************************************)

	(* the vertical ellipsis character *)
	verticalEllipsis = FromCharacterCode[8942, "Unicode"];

	(* pre-define the association of names and named characters as empty *)
	unicodeNamedCharactersReplacements = Association[];

	Block[
		{
			(* the absolute file name for "UnicodeCharacters.tr" *)
			unicodeCharactersTRFileName,

			(* raw data extracted from "UnicodeCharacters.tr" *)
			charactersAndTheirNames
		},

		unicodeCharactersTRFileName = FileNameJoin[{$InstallationDirectory, "SystemFiles",
			"FrontEnd", "TextResources", "UnicodeCharacters.tr"}];

		If[
			FileExistsQ[unicodeCharactersTRFileName],
			charactersAndTheirNames =
				(
					(* parse the third item of a row (for a named character) into a list *)
					ReplacePart[
						#1,
						3 ->
							StringCases[
								(* remove extraneous parentheses *)
								StringTrim[
									#1[[3]],
									"(" | ")"
								],
								(* extract the escape sequences for the named character *)
								Longest[escSeq : (Except[WhitespaceCharacter] ..)] :>
									StringJoin[verticalEllipsis, StringTrim[escSeq, "$"], verticalEllipsis]
							]
					] &
				) /@
					(* only use lists with at least three items *)
					Select[
						(* parse the rows into their items (where each item is separated by two tabs) *)
						(StringSplit[#1, "\t\t"] &) /@
							(
								(* split unicodeCharactersTRFileName into its lines *)
								StringSplit[
									Import[unicodeCharactersTRFileName, "String"],
									"\n"
								(* drop the first row *)
								][[2 ;;]]
							),
						(Length[#1] >= 3) &
					];

			(* parse the data into an association of names and the named characters they correspond to *)
			unicodeNamedCharactersReplacements =
				(* sort the keys by string length *)
				KeySort[
					(* sort the keys in the default manner *)
					KeySort[
						(* drop "empty names" *)
						KeyDrop[
							(* make an association *)
							Association[
								(* create a list of rules of names and named characters *)
								Thread[
									Rule[
										(Prepend[#1[[3]], #1[[2]]]),
										FromCharacterCode[FromDigits[StringDrop[#1[[1]], 2], 16], "Unicode"]
									]
								] & /@ charactersAndTheirNames
							],
							{
								StringJoin[Table[verticalEllipsis, {2}]],
								"\\[]"
							}
						]
					],
					(StringLength[#1] < StringLength[#2]) &
				];
		];
	];

(************************************
	various important symbols
		for use by
		WolframLanguageForJupyter
*************************************)

	(* create an association for maintaining state in the evaluation loop *)
	loopState = 
		(* schema for the Association *)
		Association[
			(* One Jupyter request can evaluate several Wolfram input lines. *)
			"executionCount" -> 0,
			"wolframLine" -> 0,
			"history" -> {},
			"pending" -> {},

			(* flag for if WolframLanguageForJupyter should shut down *)
			"doShutdown" -> False,

			(* OutputStream for Jupyter's stdout *)
			"WolframLanguageForJupyter-stdout" -> False,

			(* local to an iteration *)
			(* a received frame as an Association *)
			"frameAssoc" -> Null,
			(* type of the reply message frame *)
			"replyMsgType" -> Null,
			(* content of the reply message frame *)
			"replyContent" -> Null,
			"askExit" -> False
		];

	(* helper utility for applying hooks if they are set *)
	applyHook[hook_, value_] /; Length[OwnValues[hook]] != 0 := hook[value];
	applyHook[hook_, value_] := value;
	Attributes[applyHook] := HoldAll;

	$outputSetToTraditionalForm := (Lookup[Options[$Output], FormatType] === TraditionalForm);
	$outputSetToTeXForm := (Lookup[Options[$Output], FormatType] === TeXForm);
	$trueFormatType :=
		If[
			$outputSetToTraditionalForm,
			TraditionalForm,
			If[$outputSetToTeXForm, TeXForm, #&]
		];
	$truePageWidth :=
		Replace[
			Lookup[Options[$Output], PageWidth],
			Except[
				Alternatives[
					Infinity,
					pageWidth_ /; ((IntegerQ[pageWidth]) && (pageWidth > 0))
				]
			] ->
				$defaultPageWidth
		];

	(* The launcher passes the connection filename as a WSTP string. *)
	connectionAssoc = ImportString[ReadString[WolframLanguageForJupyter`Private`connectionFile], "RawJSON"];
	If[!AssociationQ[connectionAssoc] || connectionAssoc["transport"] =!= "tcp" ||
		!MemberQ[{"127.0.0.1", "localhost"}, connectionAssoc["ip"]] ||
		connectionAssoc["signature_scheme"] =!= "hmac-sha256" ||
		!StringQ[connectionAssoc["key"]] || connectionAssoc["key"] == "",
		WriteString["stderr", "Expected a signed local Jupyter TCP connection.\n"]; Quit[1]
	];
	connectionAssoc = ToString /@ connectionAssoc;
	connectionAssoc["ip"] = "127.0.0.1";


	(* key for generating signatures for reply message frames *)
	keyString = connectionAssoc["key"];

	(* base string using protocol and IP address from Jupyter *)
	baseString = StringJoin[connectionAssoc["transport"], "://", connectionAssoc["ip"], ":"];

	(* see https://jupyter-client.readthedocs.io/en/stable/messaging.html for what the following correspond to *)
	heartbeatString = StringJoin[baseString, connectionAssoc["hb_port"]];
	ioPubString = StringJoin[baseString, connectionAssoc["iopub_port"]];
	controlString = StringJoin[baseString, connectionAssoc["control_port"]];
	inputString = StringJoin[baseString, connectionAssoc["stdin_port"]];
	shellString = StringJoin[baseString, connectionAssoc["shell_port"]];

	Block[
		{
			(* for storing the result of defining a new OutputStream method *)
			customOutputStreamMethod
		},

		(* define an OutputStream method that will allow writing to Jupyter's stdout *)
		customOutputStreamMethod =
			DefineOutputStreamMethod[
				"for-WolframLanguageForJupyter-stdout",
				{
					"ConstructorFunction" -> Function[{name, isAppend, caller, opts}, {True, {}}],
					"WriteFunction" -> 
						Function[
							{state, bytes},
							publishStream["stdout", FromCharacterCode[bytes, "UTF-8"]];
							{Length[bytes], {}}
						]
				}
			];

		(* if defining a new OutputStream method did not fail,
			open an OutputStream using the new method, and store it in loopState *)
		If[
			!FailureQ[customOutputStreamMethod],
			loopState["WolframLanguageForJupyter-stdout"] =
				OpenWrite["WolframLanguageForJupyter-stdout", Method -> "for-WolframLanguageForJupyter-stdout",
					CharacterEncoding -> "UTF-8", FormatType -> OutputForm, PageWidth -> $defaultPageWidth];
			(* -- also, if opening the OutputStream failed, reset loopState["WolframLanguageForJupyter-stdout"] back to False *)
			If[
				FailureQ[loopState["WolframLanguageForJupyter-stdout"]],
				loopState["WolframLanguageForJupyter-stdout"] = False;
			];
		];
	];

(************************************
	open all the non-heartbeat
		sockets
*************************************)

	(* open sockets using the set strings from above *)
	ioPubSocket = SocketOpen[ioPubString, "ZMQ_PUB"];
	controlSocket = SocketOpen[controlString, "ZMQ_ROUTER"];
	inputSocket = SocketOpen[inputString, "ZMQ_ROUTER"];
	shellSocket = SocketOpen[shellString, "ZMQ_ROUTER"];

	(* check for any problems *)
	If[FailureQ[ioPubSocket] || FailureQ[controlSocket] || FailureQ[inputSocket] || FailureQ[shellSocket],
		Quit[];
	];

	(* The native thread echoes heartbeats without consuming a second kernel license. *)
	startHeartbeat = LibraryFunctionLoad[FileNameJoin[{DirectoryName[$InputFileName],
		Switch[$OperatingSystem, "Windows", "heartbeat.dll", "MacOSX", "heartbeat.dylib", _, "heartbeat.so"]}],
		"startHeartbeat", {Integer}, Integer];
	If[startHeartbeat[FromDigits[connectionAssoc["hb_port"]]] =!= 1, Quit[1]];

	(* end the private context for WolframLanguageForJupyter *)
	End[]; (* `Private`` *)

(************************************
	Get[] guard
*************************************)

] (* WolframLanguageForJupyter`Private`$GotInitialization *)
