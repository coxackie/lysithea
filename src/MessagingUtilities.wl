(************************************************
				MessagingUtilities.wl
*************************************************
Description:
	Higher-level utilities for sending
		and receiving messages from Jupyter
Symbols defined:
	getFrameAssoc,
	createReplyFrame
*************************************************)

(************************************
	Get[] guard
*************************************)

If[
	!TrueQ[WolframLanguageForJupyter`Private`$GotMessagingUtilities],
	
	WolframLanguageForJupyter`Private`$GotMessagingUtilities = True;

(************************************
	load required
		WolframLanguageForJupyter
		files
*************************************)

	Get[FileNameJoin[{DirectoryName[$InputFileName], "SocketUtilities.wl"}]]; (* hmac *)

(************************************
	private symbols
*************************************)

	(* begin the private context for WolframLanguageForJupyter *)
	Begin["`Private`"];

(************************************
	utilities for reading in, and
		writing out, message
		frames
*************************************)

	(* transform received frame into a structured Association *)
	getFrameAssoc[socket_SocketObject] := Module[{parts, signature, body, header, content},
		(* Keep routing IDs binary and verify the original wire bytes before parsing JSON. *)
		parts = {SocketReadMessage[socket, "Multipart" -> False]};
		While[TrueQ[socket["Rcvmore"]],
			AppendTo[parts, SocketReadMessage[socket, "Multipart" -> False]]
		];
		If[Length[parts] < 7 || parts[[2]] =!= StringToByteArray["<IDS|MSG>"], Return[$Failed]];
		body = ByteArrayToString[Join @@ parts[[4 ;; 7]], "UTF-8"];
		signature = parts[[3]];
		If[!StringQ[body] || signature =!= StringToByteArray[hmac[keyString, body]], Return[$Failed]];
		{header, content} = ImportByteArray[#, "RawJSON"] & /@ parts[[{4, 7}]];
		If[!AssociationQ[header] || !AssociationQ[content], Return[$Failed]];
		<|"ident" -> First[parts], "header" -> header, "content" -> content,
			"hasBuffers" -> (Length[parts] > 7)|>
	];

	(* generate a reply message frame from using a source message frame, replyType, and replyContent *)
	createReplyFrame[
			(* the source frame to use, after it has been ran through getFrameAssoc *)
			sourceFrame_Association,
			(* the message type to be used for the reply message frame *)
			replyType_String,
			(* the content to be used for the reply message frame *)
			replyContent : (_String | _ByteArray),
			(* whether to list sourceFrame as a parent for the reply message frame *)
			branchOff:(True|False),
			metadata_Association : <||>
		] := 
			Module[
				{
					(* for storing the header and content of the source message frame *)
					header, content,

					(* the association for the generated reply message frame *)
					result
				},

				(* save the header and content of the source message frame *)
				header = sourceFrame["header"];
				content = sourceFrame["content"];

				(* build reply message *)
				(* see https://jupyter-client.readthedocs.io/en/stable/messaging.html for why the following are set as they are *)
				result = Association[
							"ident" -> If[KeyExistsQ[sourceFrame, "ident"], sourceFrame["ident"], ByteArray[{0, 0, 0, 0, 0}]],
							"idsmsg" -> "<IDS|MSG>",
							"header" -> ExportString[
											Append[
												header,
												{"date" -> DateString["ISODateTime"], "msg_type" -> replyType, "msg_id" -> StringInsert[StringReplace[CreateUUID[], "-" -> ""], "-", 9]}
											],
											"JSON",
											"Compact" -> True
										],
							"pheader" -> If[branchOff, "{}", ExportString[header, "JSON", "Compact" -> True]],
							"metadata" -> ExportString[metadata, "RawJSON", "Compact" -> True],
							"content" -> replyContent
						];

				(* generate the signature of the reply message *)
				AssociateTo[
					result,
					"signature" -> 
						hmac[
							keyString, 
							StringJoin[
								result["header"],
								result["pheader"],
								result["metadata"],
								If[StringQ[result["content"]], result["content"], ByteArrayToString[result["content"]]]
							]
						]
				];

				(* return the built reply message frame *)
				Return[result];
			];

	(* end the private context for WolframLanguageForJupyter *)
	End[]; (* `Private` *)

(************************************
	Get[] guard
*************************************)

] (* WolframLanguageForJupyter`Private`$GotMessagingUtilities *)
