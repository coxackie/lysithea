(* Display only already materialized frames. Do not change evaluation, the
   symbolic value in Out, or the definitions of any System` symbols. *)
Begin["WolframLanguageForJupyter`Private`"];

fitsCanvas[size_, count_:1] := MatchQ[size, {_Integer, _Integer}] &&
    Min[size] > 0 && Max[size] <= 8192 && 4 count (Times @@ size) <= 64 2^20;
fitsAnimation[count_, size_] := 2 <= count <= 100 && fitsCanvas[size, count];

encodeFrames[frames_List, delay_] := Module[{size, bytes},
    If[!TrueQ[2 <= Length[frames] <= 100 && MatchQ[delay, _Real | _Integer | _Rational] &&
            1/50 <= delay <= 60 && AllTrue[frames, ImageQ]], Return[<||>]];
    size = ImageDimensions[First[frames]];
    If[!fitsAnimation[Length[frames], size] || !AllTrue[frames, ImageDimensions[#] === size &], Return[<||>]];
    (* Real32 images otherwise become 16-bit grayscale APNGs, which are not
       portable across notebook renderers. 12 MiB becomes 16 MiB in base64. *)
    bytes = ExportByteArray[Image[#, "Byte"] & /@ frames, "PNG", "DisplayDurations" -> N[delay]];
    If[ByteArrayQ[bytes] && 0 < Length[bytes] <= 12 2^20,
        <|"image/png" -> BaseEncode[bytes]|>, <||>]
];

imageAnimation[a_AnimatedImage] := Module[{count, rate, delay},
    If[!AtomQ[a], Return[<||>]];
    count = a["ImageCount"];
    If[!IntegerQ[count] || !fitsAnimation[count, a["RasterSize"]], Return[<||>]];
    (* Engine 15 rounds TotalDuration to hundredths of a second, even when
       the user supplied an exact FrameRate. Only infer it for Automatic. *)
    rate = a["FrameRate"];
    delay = Which[
        rate === Automatic, QuantityMagnitude[UnitConvert[a["TotalDuration"], "Seconds"]]/count,
        MatchQ[rate, _Real | _Integer | _Rational] && rate > 0, 1/rate,
        True, Return[<||>]
    ];
    encodeFrames[a["ImageList"], delay]
];

(* Manipulate holds even its Graphics arguments. Strip inert plot metadata
   under HoldComplete and accept only data before handing anything to the
   ordinary SVG renderer. In particular, never evaluate a delayed frame. *)
heldPlot[held : HoldComplete[_Graphics]] := Module[{ignored, labels, data},
    If[LeafCount[held] > 100000 || Depth[held] > 64, Return[$Failed]];
    ignored = Position[held, HoldPattern[Annotation[_, __] | (Method -> _) | (PlotInteractivity :> _)],
        Infinity, Heads -> False];
    data = ReplacePart[held, (Append[#, 2] -> None) & /@ ignored];
    labels = Position[data, HoldPattern[HoldForm[_Symbol]], Infinity, Heads -> False];
    data = ReplacePart[data, Function[pos, pos -> Replace[Extract[data, pos, HoldComplete],
        HoldComplete[HoldForm[s_Symbol]] :> SymbolName[Unevaluated[s]]]] /@ labels];
    data = data /. HoldPattern[Power[GoldenRatio, -1]] -> N[1/GoldenRatio];
    If[!FreeQ[data, Except[
        HoldComplete | HoldForm | Graphics | List | Annotation | GraphicsGroup | GraphicsComplex | Style |
        Point | Line | Polygon | Disk | Circle | Rectangle | Arrow | Text | Background |
        Directive | RGBColor | GrayLevel | Hue | Opacity | Thickness | AbsoluteThickness |
        PointSize | AbsolutePointSize | Dashing | AbsoluteDashing | FaceForm | EdgeForm | Tiny | Small | Medium | Large |
        Rule | RuleDelayed | DisplayFunction | Identity | PlotInteractivity | DefaultBaseStyle | Method |
        PlotRange | PlotRangeClipping | PlotRangePadding | Scaled | ImagePadding | ImageSize | AspectRatio |
        Axes | AxesLabel | AxesOrigin | Ticks | PlotLabel | Frame | FrameLabel | FrameTicks | GridLines | GridLinesStyle |
        True | False | None | Automatic | All | Full | Times | Rational | Pi, _Symbol], Infinity, Heads -> True],
        Return[$Failed]];
    Replace[data, HoldComplete[g_Graphics] :> WolframLanguageForJupyter`Graphics`svgFrame[g]]
];

(* One invocation per animation, with no shell, filenames or input other than
   our own SVG. ProcessLink buffers stdout; ReadByteArray can wait for EOF even
   after exit, so read the completed stream with a bounded BinaryReadList. *)
rasterSheet[converter_String, source_String] := Module[{proc, input, output, bytes, limit = 16 2^20},
    WithCleanup[
        proc = StartProcess[{converter}],
        If[Head[proc] =!= ProcessObject, Return[$Failed]];
        input = ProcessConnection[proc, "StandardInput"];
        output = ProcessConnection[proc, "StandardOutput"];
        BinaryWrite[input, ToCharacterCode[source, "UTF8"]];
        Close[input];
        While[ProcessStatus[proc] === "Running", Pause[.005]];
        If[ProcessInformation[proc, "ExitCode"] === 0,
            bytes = ByteArray[BinaryReadList[output, "Byte", limit + 1]]],
        If[Head[proc] === ProcessObject,
            If[ProcessStatus[proc] === "Running", KillProcess[proc]];
            Close[output]; Close[ProcessConnection[proc, "StandardError"]]]
    ];
    If[ByteArrayQ[bytes] && 0 < Length[bytes] <= limit,
        ImportByteArray[bytes, {"PNG", "Image"}], $Failed]
];

plotAnimation[plots_List, delay_] := Catch[Module[
    {count = Length[plots], frames, size, total = 0, w, h, columns, grid, sheet, pixels,
        converter = Environment["LYSITHEA_RSVG_CONVERT"]},
    If[!StringQ[converter] || !FileExistsQ[converter], Return[<||>]];
    frames = Table[With[{frame = heldPlot[plot]},
        If[!MatchQ[frame, {{_Integer, _Integer}, _String}], Throw[<||>, badPlot]];
        If[!ValueQ[size], size = First[frame]];
        total += StringLength[Last[frame]];
        If[First[frame] =!= size || !fitsAnimation[count, size] || total > 4 2^20, Throw[<||>, badPlot]];
        Last[frame]], {plot, plots}];
    {w, h} = size;
    (* Tile in row-major order. Count unused slots against the same canvas
       budget and prefer a near-square sheet to avoid long, thin rasters. *)
    columns = SelectFirst[SortBy[Range[count], Max[# w, Ceiling[count/#] h] &],
        fitsCanvas[{# w, Ceiling[count/#] h}] &];
    If[!IntegerQ[columns], Return[<||>]];
    grid = {columns w, Ceiling[count/columns] h};
    sheet = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"" <> IntegerString[First[grid]] <>
        "\" height=\"" <> IntegerString[Last[grid]] <> "\">" <>
        StringJoin[Table["<g transform=\"translate(" <> IntegerString[Mod[k, columns] w] <> " " <>
            IntegerString[Quotient[k, columns] h] <> ")\">" <> frames[[k + 1]] <> "</g>", {k, 0, count - 1}]] <>
        "</svg>";
    pixels = rasterSheet[converter, sheet];
    If[!ImageQ[pixels] || ImageDimensions[pixels] =!= grid, Return[<||>]];
    encodeFrames[Take[Flatten[ImagePartition[pixels, size]], count], delay]
], badPlot];

(* Engine 15 expands ListAnimate to a held Manipulate. Match only its simple
   precomputed sequences; never release Dynamic, bookmarks or user code. *)
listAnimation[HoldComplete[Manipulate[
    PaneSelector[rows : {(_Integer -> (_Image | _Graphics))..}, Dynamic[i_Symbol], ImageSize -> All,
        Alignment -> Automatic, BaseStyle -> "ListAnimateCore", TransitionDirection -> Horizontal,
        TransitionDuration -> 0.5, TransitionEffect -> Automatic],
    {{i_Symbol, 1, ""}, 1, count_Integer, 1, AnimationRate -> rate : (Automatic | _Integer | _Real | _Rational),
        DisplayAllSteps -> True, extra___, AppearanceElements -> _List},
    ControlType -> Animator, AppearanceElements -> None, DefaultBaseStyle -> "ListAnimate", ___]]] :=
    Module[{fps, held = HoldComplete[rows], frames},
        If[!AtomQ[Unevaluated[count]] || !AtomQ[Unevaluated[rate]], Return[<||>]];
        fps = If[rate === Automatic, 10, rate];
        (* ListAnimate[frames, AnimationRate -> n] repeats the rate rule. *)
        If[HoldComplete[extra] =!= HoldComplete[] && HoldComplete[extra] =!= HoldComplete[AnimationRate -> rate],
            Return[<||>]];
        If[!TrueQ[2 <= count <= 100 && 1/60 <= fps <= 50] ||
            Cases[held, HoldPattern[key_Integer -> _] :> HoldComplete[key], {2}] =!= HoldComplete /@ Range[count],
            Return[<||>]];
        frames = Cases[held, HoldPattern[_Integer -> frame_Image] /; AtomQ[Unevaluated[frame]] :> frame, {2}];
        If[Length[frames] == count, Return[encodeFrames[frames, 1/fps]]];
        frames = Cases[held, HoldPattern[_Integer -> frame_Graphics] :> HoldComplete[frame], {2}];
        If[Length[frames] == count, plotAnimation[frames, 1/fps], <||>]
    ];
listAnimation[_] := <||>;

(* Rendering must not request optional download-only format components.
   Localize the setting to conversion, not evaluation of the notebook. *)
SetAttributes[animationData, HoldFirst];
animationData[expr_] := Block[{$AllowInternet = False}, Quiet[TimeConstrained[expr, 5, <||>]]];
WolframLanguageForJupyter`richData[a_AnimatedImage] := animationData[imageAnimation[a]];
WolframLanguageForJupyter`richData[m_Manipulate] := animationData[listAnimation[HoldComplete[m]]];

End[];
