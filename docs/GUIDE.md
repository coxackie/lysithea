# Lysithea user guide

[Lysithea](../README.md) · [Installation](INSTALL.md) · [Math, tables and plots](OUTPUTS.md) · [Testing](TESTING.md)

- [Try a few cells](#try-in-separate-cells) · [Completion and inspection](#completion-inspection-and-indentation) · [History](#execution-and-history)
- [Interrupt](#interrupt-without-restarting) · [Compatibility](#compatibility-and-limitations) · [Report an issue](#reporting-issues)

Select **Wolfram Language (Lysithea)** in your client. In Iocaste the selector may show **Wolfram Language**. Use `lysithea` in CLI commands, `kernel_name` and notebook `metadata.kernelspec.name`. This ID is independent of the Engine version.

Open [The slope of a Gaussian](gaussian.ipynb) to see the saved derivative and plot without starting a kernel. To experiment, save a copy, change `Exp[-x^2]` to `Exp[-2 x^2]` and run both code cells in order. Only run code and kernels you trust.

## Compatibility and limitations

- **Linux x86-64** is the primary tested platform. Target **Wolfram Engine 15 or later**; development testing used Engine 15. Newer Engine releases can change graphics and held expression formats. macOS and Windows builds are experimental.
- Each running kernel uses **one licensed Wolfram Engine process**. You supply and activate the Engine separately. A native launcher and an in-process heartbeat handle interrupts and liveness. Close idle kernels to release licenses.
- Use a trusted local client. Lysithea reports Jupyter protocol 5.3 and accepts only TCP on IPv4 loopback (`127.0.0.1` or `localhost`) with a nonempty HMAC-SHA256 key. Signing authenticates Jupyter messages; it does **not** encrypt the traffic. Remote binding, unsigned connections and interactive stdin are not supported. Notebook code runs with your user privileges; this is not a sandbox.
- Rendering depends on the client. Unsupported results can fall back to plain text. Live controls require Jupyter Widgets v2 and a running kernel. This is not a Mathematica front end or a general `Dynamic` implementation. Automatic display needs no Player, Qt or display server; user code such as an explicit `Rasterize` can have other requirements.
- Lysithea does not check your cloud connection or deploy results for display. `Interact[expr]` is an ordinary Wolfram expression, not a special wrapper. Use a direct [`Manipulate`](OUTPUTS.md#interactive-mathematics) for supported local controls. Explicit cloud commands in notebook code can still contact Wolfram Cloud.
- Jupyter reports implementation **Lysithea** with the version from `VERSION`. The language remains **Wolfram Language**, with its version supplied by the running Engine. The original Wolfram contexts and upstream `src/PacletInfo.m` identity are unchanged. Installation neither installs a paclet nor modifies the Engine.

## Try in separate cells

In a LaTeX-capable client expect an automatically typeset symbolic result, an explicit TeX rendering and a grayscale image, respectively.

```wl
Integrate[x^2, x]
```

```wl
TeXForm[Integrate[x^2, x]]
```

```wl
Image[Table[N[(1 + Sin[x/10] Cos[y/10])/2], {x, 128}, {y, 128}]]
```

## Completion, inspection and indentation

The kernel answers standard Jupyter editor requests. The client must send them and display the replies. **Tab** and **Shift+Tab** are common bindings, not kernel shortcuts.

- `complete_request` looks up case-sensitive prefixes in the running kernel. Try `Integra`, `` System`Integra ``, `$Vers` or `myFu` after defining `myFunction[x_] := x^2`. Loaded package contexts and user symbols are visible immediately. Only the token at the cursor is replaced, not the rest of the cell. Replies include at most 128 matches.
- `\[Alp` and `⋮alpha⋮` complete to `α` using the installed `UnicodeCharacters.tr` table. Private-use characters are excluded. No suggestions are offered inside comments or strings.
- `inspect_request` returns plain-text usage for a symbol or the enclosing call, e.g. `Plot[` or `Plot[Sin[x], `. A positive `detail_level` requests additional usage lines, context and attributes. User functions show their literal `::usage` or up to five held definition patterns. Unknown symbols return `found: false`.
- `is_complete_request` suggests two spaces per open delimiter, ignoring brackets in strings and nested comments. Incomplete strings and comments also request more input.

Engine 15's bundled `CodeParser` tokenizes the source on demand. Keep `SystemFiles/Components/CodeParser` when slimming the Engine. Editor requests do not evaluate the cell or consume history, and need neither Player nor an external language server. Suggestions reflect live kernel names, not local variables in unexecuted code.

## Execution and history

A stored Jupyter request gets one execution number, even if it fails or contains multiple Wolfram expressions. A non-silent request publishes `execute_input`, then a separate `execute_result` for each displayed expression, all with that number. A trailing `;` suppresses that expression's result. Wolfram `$Line`, `In`, `InString` and `Out` count individual parsed expressions instead, so **`Out[n]` is not necessarily the result of notebook cell `n`**. `%` still refers to the previous Wolfram line.

- `store_history=False` runs normally at the current notebook count without replacing either history. `silent=True` forces this mode, skips rendering and sends only busy/idle on IOPub. Assignments still take effect. The shell always receives a reply.
- `user_expressions` run after successful execution. Each key gets a MIME bundle or its own error in the shell reply, not additional notebook output or history. Silent requests return plain text for these expressions.
- `Print` and stdout writes produce `stdout` streams. Recoverable Wolfram messages such as `Power::infy` produce `stderr`, not a failed cell. Syntax errors, uncaught exceptions, explicit `$Failed` or `Failure[...]` results and interrupts return an error on the shell and, unless silent, on IOPub. A literal `$Aborted` is just a value.
- After an error, `stop_on_error` (default `True`) discards execution requests already waiting on the shell socket, replying `aborted` without running or counting them. Other requests are still handled. Set it to `False` to continue queued execution.
- `history_request` exposes the last 1,000 stored cells of this kernel session. `range` uses session `0` (current) or `1`, with an exclusive stop. `tail` and `search` support `n`; search supports `*`, `?` and `unique`. Inputs are the submitted source for either `raw` setting. With `output=True`, results are plain text joined by newlines or `null` if none were displayed. Restart clears the history. This limit does not bound Wolfram's symbolic `Out` history.

`is_complete_request` no longer changes subsequent rendering or exit behavior. `Quit[]` and `Exit[]` ask the client to exit via the `ask_exit` payload. `comm_info_request` lists currently open widget comms and accepts a `target_name` filter. Interactive stdin is not implemented.

## Interrupt without restarting

`src/launcher.c` starts one licensed `WolframKernel -wstp` instead of running the adapter with `-script`. It translates a client interrupt into a WSTP abort during execution or a live plot callback. On Linux, SIGINT to the launcher or its process group wakes the existing 5 ms `sigtimedwait` loop. Idle kernels block without polling. The Wolfram adapter still owns the signed Jupyter sockets. An interrupted cell reports `KeyboardInterrupt`, an error reply and idle. The same kernel can run the next cell. Already executed assignments are not rolled back. Native code, `AbortProtect` or user abort handlers can delay or consume an interrupt.

Try `x = 41;`, then interrupt `Pause[30]; x = 0;` using the frontend's **Interrupt** action. `x + 1` should return `42`. In the Cyllene and Ersa CLIs, Ctrl+C quits the client instead. Use only trusted notebooks and shut down idle kernels to release the license.

On Linux, a normal shutdown or restart gives the Engine up to two seconds to exit after WSTP closes. If the launcher reports a timeout, check that the old Engine has stopped before starting another. A forced stop can bypass this wait.

## Reporting issues

[Open a Lysithea issue](https://github.com/coxackie/lysithea/issues) for adapter problems, not an issue in Wolfram Research's upstream repository. Include your OS and architecture, Lysithea and Engine versions, client and version, installation method, and the smallest cell or steps that reproduce the problem. Describe expected and actual behavior, including whether a fresh kernel reproduces it. For startup failures include the selected kernelspec path and relevant, redacted build or launcher errors.

Never attach connection files, signing keys, activation details, private notebooks or large embedded outputs. For a display issue, name the expected format and what the client showed instead. Report licensing and activation issues to Wolfram.
