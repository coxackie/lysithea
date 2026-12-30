(************************************************
				SocketUtilities.wl
*************************************************
Description:
	Low-level utilities for writing to
		sockets
Symbols defined:
	socketWriteFunction,
	sendFrame,
	hmac
*************************************************)

(************************************
	Get[] guard
*************************************)

If[
	!TrueQ[WolframLanguageForJupyter`Private`$GotSocketUtilities],
	
	WolframLanguageForJupyter`Private`$GotSocketUtilities = True;

(************************************
	get required paclets
*************************************)

	Needs["ZeroMQLink`"];

(************************************
	private symbols
*************************************)

	(* begin the private context for WolframLanguageForJupyter *)
	Begin["`Private`"];

(************************************
	utility for writing a message
		frame to a socket
*************************************)

	socketWriteFunction = ZeroMQLink`ZMQSocketWriteMessage;

	(* write a message frame that matches Jupyter's messaging protocols to a socket *)
	(* A multipart send cannot be abandoned between frames. *)
	sendFrame[socket_, frame_Association] := AbortProtect[
		
		(* see https://jupyter-client.readthedocs.io/en/stable/messaging.html for an explanation of the below *)
		
		socketWriteFunction[
			socket, 
			frame["ident"],
			"Multipart" -> True
		];

		socketWriteFunction[
			socket, 
			StringToByteArray[#1],
			"Multipart" -> True
		]& /@ Lookup[frame, {"idsmsg", "signature", "header", "pheader", "metadata"}];

		socketWriteFunction[
			socket, 
			If[ByteArrayQ[frame["content"]], frame["content"], StringToByteArray[frame["content"]]],
			"Multipart" -> False
		];
	];

(************************************
	utility for determining the
		HMAC signature of a
		message frame
*************************************)

	(* determine the HMAC signature of a message frame *)
	hmac[key_String, message_String] :=
		Module[
			{
				method, blockSize, outputSize,
				baKey, baMessage,
				baKeyPrime,
				keyPrime,
				baOPadded, baIPadded
			},

			(* adapted from wikipedia article on HMAC's definition *)

			method = "SHA256";
			blockSize = 64;
			outputSize = 32;

			baKey = StringToByteArray[key];
			baMessage = StringToByteArray[message];

			baKeyPrime = If[Length[baKey] > blockSize, Hash[baKey, method, "ByteArray"], baKey];
			keyPrime = PadRight[Normal[baKeyPrime], blockSize];

			baOPadded = ByteArray[BitXor[#1, 92] & /@ Normal[keyPrime]];
			baIPadded = ByteArray[BitXor[#1, 54] & /@ Normal[keyPrime]];

			Hash[
				Join[
					baOPadded,
					Hash[
						Join[
							baIPadded,
							baMessage
						],
						method,
						"ByteArray"
					]
				],
				method,
				"HexString"
			]
		];

	(* end the private context for WolframLanguageForJupyter *)
	End[]; (* `Private` *)

(************************************
	Get[] guard
*************************************)

] (* WolframLanguageForJupyter`Private`$GotSocketUtilities *)
