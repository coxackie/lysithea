(************************************************
				OutputHandlingUtilities.wl
*************************************************
Description:
	Utilities for handling the result
		of Wolfram Language expressions
		so that, as outputs, they are
		reasonably displayed in Jupyter
		notebooks
Symbols defined:
	toText,
	richData,
	toOutTextHTML
*************************************************)

(************************************
	Get[] guard
*************************************)

If[
	!TrueQ[WolframLanguageForJupyter`Private`$GotOutputHandlingUtilities],
	
	WolframLanguageForJupyter`Private`$GotOutputHandlingUtilities = True;

(************************************
	load required
		WolframLanguageForJupyter
		files
*************************************)

	Get[FileNameJoin[{DirectoryName[$InputFileName], "Initialization.wl"}]];

(************************************
	private symbols
*************************************)

	Get[FileNameJoin[{DirectoryName[$InputFileName], "GraphicsUtilities.wl"}]];
	Get[FileNameJoin[{DirectoryName[$InputFileName], "Graphics3DUtilities.wl"}]];
	(* Keep the formatter independent of names on the notebook's context path. *)
	Block[{$ContextPath = {"System`"}},
		Get[FileNameJoin[{DirectoryName[$InputFileName], "MathUtilities.wl"}]];
		Get[FileNameJoin[{DirectoryName[$InputFileName], "TableUtilities.wl"}]]
	];
	Begin["`Private`"];

	(* check if a string contains any private use area characters *)
	containsPUAQ[str_] :=
		AnyTrue[
			ToCharacterCode[str, "Unicode"],
			(57344 <= #1 <= 63743 || 983040 <= #1 <= 1048575 || 1048576 <= #1 <= 1114111) &
		];

	(* Even InputForm can invoke user Format rules inside a held expression. *)
	toText[HoldComplete[_Manipulate], _] := "Manipulate[...] (unsupported; held without evaluation)";
	toText[_Manipulate, _] := "Manipulate[...]";

	(* generate the textual form of a result using a given page width *)
	(* NOTE: the OutputForm (which ToString uses) of any expressions wrapped with, say, InputForm should
		be identical to the string result of an InputForm-wrapped expression itself *)
	toText[result_, pageWidth_] :=
		ToString[
			(* make sure to apply $trueFormatType to the result if the result is not already headed by TeXForm *)
			If[
				Head[result] === TeXForm,
				result,
				$trueFormatType[result]
			],
			(* also, use the given page width *)
			PageWidth -> pageWidth
		];
	(* generate the textual form of a result using the current PageWidth setting for $Output *)
	toText[result_] := toText[result, $truePageWidth];

	(* Additional Jupyter representations, never replacements for the value stored in Out. *)
	richData[value_TeXForm] := <|"text/latex" -> "$$" <> toText[value, Infinity] <> "$$"|>;
	richData[image_Image] := With[{bytes = Quiet[ExportByteArray[image, "PNG"]]},
		If[ByteArrayQ[bytes] && Length[bytes] > 0, <|"image/png" -> BaseEncode[bytes]|>, <||>]
	];
	richData[graphic : (_Graphics | _Graph | _Legended | _Labeled | _Framed | _Row | _Column | _Grid)] := With[{frame = WolframLanguageForJupyter`Graphics`svgFrame[graphic]},
		If[MatchQ[frame, {_List, _String}], <|"image/svg+xml" -> Last[frame]|>, <||>]
	];
	richData[graphic_Graphics3D] := With[{figure = WolframLanguageForJupyter`Mesh3D`preview[graphic]},
		If[AssociationQ[figure], <|"application/vnd.plotly.v1+json" -> figure|>, <||>]
	];
	richData[value_] := If[$outputSetToTeXForm, <||>,
		WolframLanguageForJupyter`Private`Math`bundle[HoldComplete[value]]
	];

	(* generate HTML for the textual form of a result *)
	toOutTextHTML[result_, plain_String] :=
		Module[
			{
				(* if the result should be marked as TeX *)
				isTeX
			},
			(* check if the result should be marked as TeX *)
			isTeX = ((Head[result] === TeXForm) || ($outputSetToTeXForm));
			Return[
				StringJoin[

					(* mark this result as preformatted only if it isn't TeX *)
					If[
						!isTeX,
						{
							(* preformatted *)
							"<pre style=\"",
							(* use Courier *)
							StringJoin[{"&#", ToString[#1], ";"} & /@ ToCharacterCode["font-family: \"Courier New\",Courier,monospace;", "Unicode"]], 
							"\">"
						},
						{}
					],

					(* mark the text as TeX, if is TeX *)
					If[isTeX, "&#36;&#36;", ""],

					(* the textual form of the result *)
					({"&#", ToString[#1], ";"} & /@ 
						ToCharacterCode[
							If[
								isTeX,
								(* if the result is TeX, do not allow line breaks *)
								toText[result, Infinity],
								(* Do not invoke the notebook's OutputForm rules twice. *)
								plain
							],
							"Unicode"
						]),

					(* mark the text as TeX, if is TeX *)
					If[isTeX, "&#36;&#36;", ""],

					(* mark this result as preformatted only if it isn't TeX *)
					If[
						!isTeX,
						{
							(* end the element *)
							"</pre>"
						},
						{}
					]
				]
			];
		];

	(* end the private context for WolframLanguageForJupyter *)
	End[]; (* `Private` *)

(************************************
	Get[] guard
*************************************)

] (* WolframLanguageForJupyter`Private`$GotOutputHandlingUtilities *)
