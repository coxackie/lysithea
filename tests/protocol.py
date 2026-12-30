"""Check Lysithea against Jupyter's reference client without installing the archive."""

import argparse
import json
import tempfile
import time
from pathlib import Path

from jupyter_client.manager import KernelManager

from live import KERNEL, PLOTLY, VERSION, running_kernels, stage


def shell_reply(client, msg_id, kind):
    reply = client.get_shell_msg(timeout=20)
    # wait_for_ready can leave replies to earlier kernel_info probes in both queues.
    while kind == 'kernel_info' and reply['parent_header']['msg_id'] != msg_id:
        assert reply['msg_type'] == 'kernel_info_reply', reply
        reply = client.get_shell_msg(timeout=10)
    assert reply['parent_header']['msg_id'] == msg_id, reply
    assert reply['msg_type'] == kind + '_reply', reply
    return reply['content']


def receive(client, msg_id, kind, *, on_input=None):
    reply = shell_reply(client, msg_id, kind) if on_input is None else None
    events = []
    while True:
        msg = client.get_iopub_msg(timeout=10)
        if kind == 'kernel_info' and msg['parent_header'].get('msg_id') != msg_id:
            continue
        assert msg['parent_header']['msg_id'] == msg_id, msg['parent_header']
        events.append((msg['msg_type'], msg['content']))
        if len(events) == 1:
            assert events[0] == ('status', {'execution_state': 'busy'}), events
        elif len(events) == 2 and on_input is not None:
            assert msg['msg_type'] == 'execute_input', msg
            on_input()
            reply = shell_reply(client, msg_id, kind)
        if events[-1] == ('status', {'execution_state': 'idle'}):
            break
    assert reply is not None, events
    assert not any(t == 'status' for t, _ in events[1:-1]), events
    return reply, events[1:-1]


def request(client, msg_id, kind):
    reply, events = receive(client, msg_id, kind)
    assert not events, events
    return reply


def execution(client, msg_id, code, count, *, silent=False, error=None, on_input=None):
    reply, events = receive(client, msg_id, 'execute', on_input=on_input)
    assert reply['execution_count'] == count, reply
    if silent:
        assert not events, events
    else:
        assert events[0] == ('execute_input', {'execution_count': count, 'code': code}), events
        events = events[1:]
        assert all(kind != 'execute_input' for kind, _ in events)
    errors = [data for kind, data in events if kind == 'error']
    if error:
        assert reply['status'] == 'error' and reply['ename'] == error, reply
        assert reply['traceback'] and reply['evalue'], reply
        if not silent:
            assert errors == [{k: reply[k] for k in ('ename', 'evalue', 'traceback')}], events
    else:
        assert reply['status'] == 'ok' and not errors, (reply, events)
        assert isinstance(reply['user_expressions'], dict), reply
    results = [data for kind, data in events if kind == 'execute_result']
    for result in results:
        assert result['execution_count'] == count and isinstance(result['metadata'], dict), result
    return reply, [r['data'] for r in results], [data for kind, data in events if kind == 'stream']


def execute(client, code, count, *, expected=(), error=None, **options):
    msg_id = client.execute(code, allow_stdin=False, **options)
    reply, results, streams = execution(client, msg_id, code, count,
                                        silent=options.get('silent', False), error=error)
    assert [r['text/plain'].strip() for r in results] == list(expected), (code, results)
    return reply, results, streams


def interrupt_render(manager, client, code, count):
    def interrupt():
        time.sleep(0.1)
        manager.interrupt_kernel()

    parent = client.execute(code, allow_stdin=False, store_history=False)
    _, results, streams = execution(client, parent, code, count, error='KeyboardInterrupt', on_input=interrupt)
    assert not results and not streams


def read(client, expression, count=0):
    """Read a JSON probe from stdout without advancing the notebook history."""
    code = 'WriteString["stdout", ExportString[' + expression + ', "RawJSON", "Compact" -> True]];'
    parent = client.execute(code, allow_stdin=False, store_history=False)
    reply, events = receive(client, parent, 'execute')
    assert reply['status'] == 'ok' and reply['execution_count'] == count, (expression, reply)
    assert events[0][0] == 'execute_input' and len(events) > 1, (expression, events)
    assert all(k == 'stream' and s['name'] == 'stdout' for k, s in events[1:]), (expression, events[:3])
    return json.loads(''.join(s['text'] for _, s in events[1:]))


def history(client, **kwargs):
    reply = request(client, client.history(**kwargs), 'history')
    assert reply['status'] == 'ok', reply
    return reply['history']


def check_queue(client, count, stop):
    # Queue both kinds of request during a deterministic pause, before the error reply.
    failing = 'Pause[0.4]; $Failed'
    queued = 'queueValue = 123'
    first = client.execute(failing, stop_on_error=stop)
    info = client.comm_info()
    second = client.execute(queued)
    execution(client, first, failing, count, error='EvaluationError')
    assert request(client, info, 'comm_info') == {'status': 'ok', 'comms': {}}
    if stop:
        assert request(client, second, 'execute')['status'] == 'aborted'
    else:
        count += 1
        _, results, _ = execution(client, second, queued, count)
        assert results[0]['text/plain'] == '123'
    # A new request submitted after the reply is never part of the failed batch.
    execute(client, 'ValueQ[queueValue]', count + 1, expected=['False' if stop else 'True'])
    return count + 1


def check_editor(client, audit):
    def complete(code, cursor=None):
        result = request(client, client.complete(code, cursor_pos=cursor), 'complete')
        assert result['status'] == 'ok' and result['metadata'] == {}, result
        assert isinstance(result['matches'], list) and len(result['matches']) <= 128, result
        assert 0 <= result['cursor_start'] <= result['cursor_end'] <= len(code), result
        return result

    def inspect(code, cursor=None, detail=0, *, found=True) -> str:
        msg = client.inspect(code, cursor_pos=cursor, detail_level=detail)
        result = request(client, msg, 'inspect')
        assert result['status'] == 'ok' and result['metadata'] == {}, result
        assert result['found'] is found, (code, result)
        if not found:
            assert result['data'] == {}, result
            return ''
        text = result['data']['text/plain']
        assert isinstance(text, str), result
        return text

    # These ordinary notebook names also occur in the adapter's request loop.
    execute(client, 'line = 41;', 0, silent=True)
    execute(client, 'line + 1', 0, store_history=False, expected=['42'])
    execute(client, 'SameQ[Context[line],Context[reply],Context[data],Context[loopState],"Global`"]',
            0, store_history=False, expected=['True'])
    execute(client, 'reply = 2; data = {line, reply};', 0, silent=True)
    execute(client, 'data', 0, store_history=False, expected=['{41, 2}'])
    assert 'Global`line' in complete('Global`lin')['matches']
    execute(client, 'Clear[line, reply, data];', 0, silent=True)

    execute(client, 'editorPath = $ContextPath; editorHits = 0; '
            'editorDelayed := (editorHits++; 123); editorFn[arg_] := (editorHits++; arg);',
            0, silent=True)
    prefix = '(* 😀 *)\nπ + '
    result = complete(prefix + 'Integra')
    assert {'Integrate', 'IntegrateChangeVariables'} <= set(result['matches']), result
    assert (result['cursor_start'], result['cursor_end']) == (len(prefix), len(prefix) + 7)
    middle = complete('2 + Integrate[x, x]', 10)
    assert (middle['cursor_start'], middle['cursor_end']) == (4, 13), middle
    assert 'Integrate' in middle['matches']
    assert 'System`Integrate' in complete('System`Integra')['matches']
    assert 'System`' in complete('Syste')['matches']
    assert '$Version' in complete('$Vers')['matches']
    assert 'editorDelayed' in complete('editorD')['matches']
    assert 'Global`editorFn' in complete('Global`editorF')['matches']
    assert 'Global`editorFn' in complete('Global`')['matches']
    names = complete('System`')['matches']
    assert names and all(n.startswith('System`') and not any('\ue000' <= c <= '\uf8ff' for c in n)
                         for n in names), names
    for code in ('', '2 + ', 'lysitheaNoSuchSymbol', '"Integra', '(* nested (* x *) Integra'):
        assert complete(code)['matches'] == [], code
    for escape, expected in [(r'\[Alp', 'α'), (r'\[Alpha]', 'α'), ('⋮alpha⋮', 'α'), (r'\[Inf', '∞')]:
        char = complete('1 + ' + escape)
        assert expected in char['matches'] and char['cursor_start'] == 4, char
    assert complete(r'1 + \[Alp]', 9)['cursor_end'] == 10
    assert complete(r'1 + \[Alpha]', 9)['cursor_end'] == 12
    assert complete(r'\[FormalAlpha]')['matches'] == []

    usage = inspect('Plot[')
    assert 'Plot[f, {x, xmin, xmax}]' in usage and 'RowBox' not in usage, usage
    assert inspect('Plot[Sin[x], {x, ') == usage
    assert inspect('System`Plot') == usage
    assert 'Sin[' in inspect('Plot[Sin[')
    assert 'Sin[' in inspect('Sin[Pi]')
    integral = inspect('2 + Integrate[x, x]', 8)
    assert 'Integrate[' in integral and '\uf360' not in integral, integral
    detail = inspect('Plot', detail=1)
    assert 'Context: System`' in detail and 'Attributes:' in detail, detail
    assert 'editorFn[arg_]' in inspect('editorFn')
    assert 'editorDelayed' in inspect('Global`editorDelayed')
    for code in ('', '(* Plot *)', '"Plot"', 'lysitheaNoSuchSymbol', 'editorHits++; lysitheaNoSuchSymbol'):
        inspect(code, found=False)
    execute(client, '{editorHits, editorPath === $ContextPath, Names["lysitheaNoSuchSymbol"]}',
            0, store_history=False, expected=['{0, True, {}}'])
    execute(client, 'BeginPackage["LysitheaDemo`"] ;\n'
            'DemoMember::usage = "DemoMember[x] is an example.";\nEndPackage[];', 0, silent=True)
    assert 'DemoMember' in complete('DemoMem')['matches']
    assert 'LysitheaDemo`DemoMember' in complete('LysitheaDemo`Demo')['matches']
    assert inspect('DemoMember') == 'DemoMember[x] is an example.'
    assert history(client) == []
    if audit:
        print('Completion:', result)
        print('Inspection:', usage)
    print('Symbol, context and character completion, inspection and editor isolation OK')


def check_graphics(client, count):
    source = 'curve = Plot[Sin[x], {x,0,6}]'
    _, outputs, streams = execute(client, source, count + 1, expected=['-Graphics-'])
    assert not streams and set(outputs[0]) == {'text/plain', 'image/svg+xml'}
    assert '<polyline' in outputs[0]['image/svg+xml']
    expressions = {'plot': 'curve'}
    reply, _, _ = execute(client, 'curve', count + 1, silent=True, user_expressions=expressions)
    assert reply['user_expressions']['plot']['data'] == {'text/plain': '-Graphics-'}
    reply, _, _ = execute(client, 'curve;', count + 1, store_history=False, user_expressions=expressions)
    assert reply['user_expressions']['plot']['data'] == outputs[0]
    assert history(client, hist_access_type='tail', n=1, output=True) == [[1, count + 1, [source, '-Graphics-']]]
    execute(client, '{Head[curve], Head[%]}', count + 2, expected=['{Graphics, Graphics}'])
    source = 'surface = Graphics3D[Polygon[{{0,0,0},{1,0,0},{0,1,0}}]]'
    _, outputs, streams = execute(client, source, count + 3, expected=['-Graphics3D-'])
    assert not streams and set(outputs[0]) == {'text/plain', PLOTLY}
    assert outputs[0][PLOTLY]['data'][0]['type'] == 'mesh3d'
    expressions = {'plot': 'surface'}
    reply, _, _ = execute(client, 'surface', count + 3, silent=True, user_expressions=expressions)
    assert reply['user_expressions']['plot']['data'] == {'text/plain': '-Graphics3D-'}
    reply, _, _ = execute(client, 'surface;', count + 3, store_history=False, user_expressions=expressions)
    assert reply['user_expressions']['plot']['data'] == outputs[0]
    assert history(client, hist_access_type='tail', n=1, output=True) == [[1, count + 3, [source, '-Graphics3D-']]]
    execute(client, '{Head[surface], Head[%]}', count + 4, expected=['{Graphics3D, Graphics3D}'])
    print('Automatic SVG and Plotly, symbolic history, silent output and user expressions OK')


def check_animation(client, count):
    source = ('movie = AnimatedImage[Table[Image[ConstantArray[n,{8,12}]], {n,{0.,0.4,1.}}], '
              'FrameRate -> 5]')
    _, outputs, streams = execute(client, source, count + 1, expected=['-AnimatedImage-'])
    assert not streams and set(outputs[0]) == {'text/plain', 'image/png'}
    expressions = {'movie': 'movie'}
    reply, _, _ = execute(client, 'movie', count + 1, silent=True, user_expressions=expressions)
    assert reply['user_expressions']['movie']['data'] == {'text/plain': '-AnimatedImage-'}
    reply, _, _ = execute(client, 'movie;', count + 1, store_history=False, user_expressions=expressions)
    assert set(reply['user_expressions']['movie']['data']) == {'text/plain', 'image/png'}
    assert history(client, hist_access_type='tail', n=1, output=True) == [[1, count + 1, [source, '-AnimatedImage-']]]
    execute(client, 'Head[%]', count + 2, expected=['AnimatedImage'])
    print('Animation MIME, silent execution, user expressions and symbolic history OK')


def check_interrupt(client, manager, count):
    def interrupt():
        # connect_hb opens a fresh REQ socket independent of the client's heartbeat thread.
        with manager.connect_hb() as heartbeat:
            heartbeat.linger = 0
            heartbeat.sndtimeo = heartbeat.rcvtimeo = 5000
            heartbeat.send(b'lysithea-busy')
            echo = heartbeat.recv()
            assert echo == b'lysithea-busy', echo
        manager.interrupt_kernel()

    execute(client, 'interruptValue = 41;', count, silent=True)
    code = 'Pause[30]; interruptValue = 0'
    msg_id = client.execute(code, allow_stdin=False)
    _, results, _ = execution(client, msg_id, code, count + 1, error='KeyboardInterrupt', on_input=interrupt)
    assert not results, results
    execute(client, 'interruptValue + 1', count + 2, expected=['42'])
    print('Busy heartbeat, kernel interrupt and preserved evaluation state OK')


def check(client, manager, audit=False):
    info = request(client, client.kernel_info(), 'kernel_info')
    assert info['implementation'] == 'Lysithea' and info['implementation_version'] == VERSION, info
    assert f'Lysithea {VERSION}' in info['banner']
    assert info['language_info']['name'] == 'Wolfram Language'
    print(info['banner'], '— Jupyter protocol', info['protocol_version'])
    check_editor(client, audit)

    execute(client, '6 * 7', 1, expected=['42'])
    multiline = '1 + 1\n2 + 2'
    execute(client, multiline, 2, expected=['2', '4'])
    execute(client, 'Print[123]; 1/0; hidden = 40; Image[{{0.}}]', 2, silent=True)
    execute(client, 'bad[', 2, silent=True, error='SyntaxError')
    execute(client, 'Abort[]', 2, silent=True, error='KeyboardInterrupt')
    execute(client, 'hidden + 1\n% + 1', 2, store_history=False, expected=['41', '42'])
    execute(client, '{%, Out[2], In[3], $Line}', 3, expected=['{4, 2, 4, 4}'])
    execute(client, 'hidden += 2;', 4)
    rows = history(client, session=0, start=1, stop=5, output=True)
    assert rows == [[1, 1, ['6 * 7', '42']], [1, 2, [multiline, '2\n4']],
                    [1, 3, ['{%, Out[2], In[3], $Line}', '{4, 2, 4, 4}']],
                    [1, 4, ['hidden += 2;', None]]], rows
    assert history(client, session=1, start=2, stop=3) == [[1, 2, multiline]]
    assert history(client, session=-1) == []
    assert history(client, hist_access_type='tail', n=1) == [[1, 4, 'hidden += 2;']]
    assert history(client, hist_access_type='tail', n=0) == []
    if audit:
        print('Stored cells, with plain-text output:', rows)
    print('Counts, execute_input, parent IDs, busy/idle, silent execution and symbolic history OK')

    expressions = {'answer': 'hidden', 'bad': 'a[', 'failure': '$Failed',
                   'after': 'Print[0]; % + 1', 'tex': 'TeXForm[t^2]'}
    reply, _, streams = execute(client, '6 * 7', 5, expected=['42'], user_expressions=expressions)
    values = reply['user_expressions']
    assert not streams and values.keys() == expressions.keys(), (streams, values)
    for name, text in [('answer', '42'), ('after', '43')]:
        assert values[name]['status'] == 'ok' and values[name]['metadata'] == {}, values
        assert values[name]['data']['text/plain'] == text, values
    for name, error in [('bad', 'SyntaxError'), ('failure', 'EvaluationError')]:
        assert values[name]['status'] == 'error' and values[name]['ename'] == error, values
        assert values[name]['traceback'] and values[name]['evalue']
    assert 'text/latex' in values['tex']['data']
    execute(client, '%', 6, expected=['42'])
    search = dict(hist_access_type='search', pattern='6 * ?', n=2)
    assert history(client, **search) == [[1, 1, '6 * 7'], [1, 5, '6 * 7']]
    assert history(client, unique=True, **search) == [[1, 5, '6 * 7']]
    assert history(client, hist_access_type='search', pattern='*', n=1) == [[1, 6, '%']]
    print('Per-key user expressions and history range/tail/search OK')

    _, _, streams = execute(client, 'Print["αβ"]; 1/0;', 7)
    assert streams[0]['name'] == 'stdout' and streams[0]['text'].strip() == 'αβ', streams
    assert streams[1]['name'] == 'stderr' and 'Power::infy' in streams[1]['text'], streams
    execute(client, '1 + ]', 8, error='SyntaxError')
    execute(client, 'Throw[17]', 9, error='EvaluationError')
    execute(client, '% === $Failed', 9, store_history=False, expected=['True'])
    execute(client, 'Abort[]', 10, error='KeyboardInterrupt')
    execute(client, '% === $Aborted', 10, store_history=False, expected=['True'])
    execute(client, '$Aborted', 11, expected=['$Aborted'])
    _, _, streams = execute(client, 'Print[123]; 1/0; 6 * 7', 12, expected=['42'])
    assert [s['name'] for s in streams] == ['stdout', 'stderr'], streams
    print('Recoverable warnings, syntax errors, exceptions and abort recovery OK')

    for code, status in [('1 + 1', 'complete'), ('Plot[', 'incomplete'), ('1 + ]', 'invalid'),
                         ('Plot["[", (* [ *)', 'incomplete'), ('(* open', 'incomplete'),
                         ('"open', 'incomplete'), ('Module[{},\n  Plot[Sin[x],', 'incomplete')]:
        result = request(client, client.is_complete(code), 'is_complete')
        assert result['status'] == status, result
        if status == 'incomplete':
            assert result['indent'] == ('    ' if code.startswith('Module') else '  '), result
        if audit:
            print('Completeness:', repr(code), result)
    _, results, _ = execute(client, '42', 13, expected=['42'])
    assert results[0]['text/html'], results
    assert request(client, client.comm_info(target_name='test'), 'comm_info')['comms'] == {}
    count = check_queue(client, 14, True)
    count = check_queue(client, count + 1, False)
    assert [row[1] for row in history(client)] == list(range(1, count + 1))
    print('Completion, completeness, comm discovery and both stop_on_error policies OK')

    execute(client, 'Hold[1 + 2]', count + 1, expected=['Hold[1 + 2]'])
    execute(client, '99', count + 1, silent=True)
    execute(client, '100', count + 1, store_history=False, expected=['100'])
    execute(client, 'Head[%]', count + 2, expected=['Hold'])
    execute(client, '$PrePrint = (# + 100 &);\n42', count + 3, expected=['142'])
    execute(client, 'Clear[$PrePrint]; %', count + 4, expected=['42'])
    reply, _, _ = execute(client, 'Quit[]', count + 5)
    assert reply['payload'] == [{'source': 'ask_exit', 'keepkernel': False}], reply
    reply, _, _ = execute(client, '1 + 1', count + 6, expected=['2'])
    assert reply['payload'] == []
    print('Hidden requests preserve symbolic Out, preprint is display-only and exit is request-local')
    check_animation(client, count + 6)
    check_graphics(client, count + 8)
    check_interrupt(client, manager, count + 12)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument('--package', type=Path, help='test a trusted Arch archive without installing')
    source.add_argument('--checkout', action='store_true', help='test local WL files and temporary native binaries')
    parser.add_argument('--audit', action='store_true', help='also print representative protocol replies')
    args = parser.parse_args()
    if list(running_kernels()):
        raise SystemExit('Close other Wolfram kernels before running this test.')
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        if args.package or args.checkout:
            stage(args.package, root)
        manager = KernelManager(kernel_name=KERNEL)
        if args.package or args.checkout:
            spec = manager.kernel_spec
            assert spec is not None and Path(spec.resource_dir) == root / 'usr/share/jupyter/kernels' / KERNEL
        manager.start_kernel(cwd=tmp)
        client = manager.client()
        try:
            client.start_channels()
            client.wait_for_ready(timeout=25)
            check(client, manager, args.audit)
        finally:
            client.stop_channels()
            manager.shutdown_kernel()


if __name__ == '__main__':
    main()
