"""Opt-in Widgets v2 wire checks. Run with --run, with no other Engine in use."""

import argparse
import re
import sys
import tempfile
import time
from pathlib import Path
from xml.etree import ElementTree

from jupyter_client.manager import KernelManager

import headless
import live
import protocol

VIEW = 'application/vnd.jupyter.widget-view+json'
SVG = 'image/svg+xml'
PLAIN = 'text/plain'
LATEX = 'text/latex'
CURVE = ('Manipulate[Plot[Sin[a x], {x, 0, 10}], {{a, 2, "Frequency"}, 0.1, 10, 0.1},\n'
         '  ContinuousAction -> False]')
SURFACE = ('Manipulate[Plot3D[Sin[a x] Cos[b y], {x, -3, 3}, {y, -3, 3}],\n'
           '  {{a, 2, "Frequency"}, 1, 5, 1}, {{b, 1.5, "Scale"}, 0.5, 3, 0.5},\n'
           '  ContinuousAction -> None]')
CLICK = {'method': 'custom', 'content': {'event': 'click'}}


def events(client, parent, interrupt=None):
    messages = []
    while True:
        message = client.get_iopub_msg(timeout=20)
        assert message['parent_header']['msg_id'] == parent, message['parent_header']
        assert not message['buffers']
        if not messages:
            assert message['msg_type'] == 'status' and message['content']['execution_state'] == 'busy'
            if interrupt:
                time.sleep(0.035)
                interrupt()
        elif message['msg_type'] == 'status':
            assert message['content']['execution_state'] == 'idle'
            return messages[1:]
        messages.append(message)


def send(client, model, data, *, kind='comm_msg', buffers=()):
    content = {'comm_id': model, 'data': data}
    if kind == 'comm_open':
        content['target_name'] = 'not.registered'
    msg = client.session.msg(kind, content)
    msg['buffers'] = list(buffers)
    client.shell_channel.send(msg)
    return msg['msg_id']


def updates(messages):
    changes = {}
    for msg in messages:
        assert msg['msg_type'] == 'comm_msg', msg['msg_type']
        model = msg['content']['comm_id']
        data = msg['content']['data']
        assert model not in changes and data['method'] == 'update' and data['buffer_paths'] == []
        changes[model] = data['state']
    return changes


def comm(client, model, data, *, interrupt=None, buffers=()):
    result = updates(events(client, send(client, model, data, buffers=buffers), interrupt))
    assert not client.shell_channel.msg_ready(), 'unexpected shell reply to a comm'
    return result


def state(client, model):
    response = comm(client, model, {'method': 'request_state'})
    assert list(response) == [model]
    return response[model]


def change(value):
    return {'method': 'update', 'state': {'value': value}, 'buffer_paths': []}


def directory(client, ids, target=None):
    response = protocol.request(client, client.comm_info(target), 'comm_info')
    assert response == {'status': 'ok', 'comms': {i: {'target_name': 'jupyter.widget'} for i in ids}}, response


def display(output, mime):
    record, = output['outputs']
    assert record['output_type'] == 'display_data' and record['metadata'] == {}, record.keys()
    bundle = record['data']
    assert set(bundle) == {PLAIN, mime} and bundle[PLAIN]
    if mime == SVG:
        assert ElementTree.fromstring(bundle[mime]).find('.//{*}polyline') is not None
    elif mime == live.PLOTLY:
        mesh = bundle[mime]['data'][0]
        assert mesh['type'] == 'mesh3d' and mesh['i'] and mesh['z']
    elif mime == PLAIN:
        assert re.fullmatch(r'-?\d+(?:\.\d+)?(?:\*\^-?\d+)?', bundle[PLAIN])
    else:
        assert mime == LATEX and re.fullmatch(r'\$\$.+\$\$', bundle[LATEX])
    return bundle


def open_models(client, code, count, kinds, *, evicted=(), store=True):
    parent = client.execute(code, allow_stdin=False, store_history=store)
    messages = events(client, parent)
    reply = client.get_shell_msg(timeout=5)
    assert reply['msg_type'] == 'execute_reply' and reply['parent_header']['msg_id'] == parent
    assert reply['content']['status'] == 'ok' and reply['content']['execution_count'] == count
    assert messages[0]['msg_type'] == 'execute_input' and messages[0]['content']['code'] == code
    assert messages[-1]['msg_type'] == 'execute_result', [m['msg_type'] for m in messages]
    assert closes(messages[1:1 + len(evicted)]) == set(evicted)
    result = messages[-1]['content']
    assert result['execution_count'] == count and result['metadata'] == {}
    continuous = re.search(r'\bContinuousAction\s*->\s*True\s*\]\s*$', code) is not None
    assert VIEW in result['data'], (code, result['data'].get(PLAIN))
    models = {}
    for m, kind in zip(messages[1 + len(evicted):-1], [*kinds, 'Output', 'VBox'], strict=True):
        assert m['msg_type'] == 'comm_open' and m['metadata']['version'] == '2.1.0'
        content = m['content']
        model = content['comm_id']
        assert re.fullmatch('[0-9a-f]{32}', model) and model not in models
        assert content['target_name'] == 'jupyter.widget' and content['data']['buffer_paths'] == []
        traits = models[model] = content['data']['state']
        module, version = ('output', '1.0.0') if kind == 'Output' else ('controls', '2.0.0')
        for part in ('model', 'view'):
            assert traits[f'_{part}_module'] == '@jupyter-widgets/' + module
            assert traits[f'_{part}_module_version'] == version
            assert traits[f'_{part}_name'] == kind + part.title()
        if kind.endswith('Slider'):
            assert traits['continuous_update'] is continuous and traits['disabled'] is False
            assert traits['min'] <= traits['value'] <= traits['max'] and traits['step'] > 0
    *children, root = models
    assert models[root]['children'] == ['IPY_MODEL_' + child for child in children]
    assert result['data'][VIEW] == {'version_major': 2, 'version_minor': 0, 'model_id': root}
    assert models[children[-1]]['msg_id'] == ''
    return models, result


def panel(client, code, count, kinds, mime, *, evicted=(), store=True):
    models, result = open_models(client, code, count, kinds, evicted=evicted, store=store)
    output = models[list(models)[-2]]
    assert {k: v for k, v in result['data'].items() if k != VIEW} == display(output, mime)
    return models


def closes(messages):
    assert all(m['msg_type'] == 'comm_close' and m['content']['data'] == {} for m in messages)
    ids = {m['content']['comm_id'] for m in messages}
    assert len(messages) == len(ids)
    return ids


def assert_fallback(client, code, count):
    reply, messages = protocol.receive(client, client.execute(code, store_history=False), 'execute')
    assert reply['status'] == 'ok' and reply['execution_count'] == count, code
    assert [kind for kind, _ in messages] == ['execute_input', 'execute_result'], code
    data = messages[-1][1]['data']
    assert set(data) == {PLAIN, 'text/html'} and 'held without evaluation' in data[PLAIN], code


def check_rejection(client, count):
    setup = ('hits=0; delayed:=(hits++;1); f[t_]:=(hits++;t); '
             'Format[bad,OutputForm]:=(hits++;"bad");')
    protocol.execute(client, setup, count, store_history=False)
    bad = [
        'Manipulate[(hits++;a^2), {a,1,5,1}]',
        'Manipulate[Evaluate[(hits++;42)], {a,1,5,1}]',
        'Manipulate[Plot[Sin[a x], {x,0,10}]]',
        'Manipulate[Plot[x, {x,0,10}], {a,1,5,1}]',
        'Manipulate[Plot[a x, {x,0,10}], {a,1,5,1}, {a,1,5,1}]',
        'Manipulate[Plot[a x, {x,0,10}], {x,1,5,1}]',
        'Manipulate[Plot[a x, {x,0,10}], {a,1,5,1}, ContinuousAction -> Automatic]',
        'Manipulate[Plot[a x, {x,0,10}], {a,1,5,1}, ContinuousAction -> (hits++;False)]',
        'Manipulate[Plot[a x, {x,0,10}], {a,1,5,1}, Initialization :> hits++]',
        'Manipulate[Plot[a x, {x,delayed,10}], {a,1,5,1}]',
        'Manipulate[Plot[a x, {x,0,10}, EvaluationMonitor :> hits++], {a,1,5,1}]',
        'Manipulate[Plot3D[a x y, {x,0,10}, {y,0,(hits++;10)}], {a,1,5,1}]',
        *('Manipulate[Plot[' + expr + ', {x,0,10}], {a,1,5,1}]' for expr in
          ('delayed a x', 'bad a x', 'f[a x]', 'a[x]', 'Evaluate[hits++]', 'a x + Integer[hits++]',
           'a x + Symbol[hits++]', '(hits++;a x)', 'a x + (q_ /; (hits++;True))', '(a x)^1000')),
        *('Manipulate[Plot[a x, {x,0,10}], ' + spec + ']' for spec in
          ('{a,1,5,0}', '{a,5,1,1}', '{{a,9},1,5,1}', '{a,1,delayed,1}', '{a,1,5,Integer[hits++]}',
           '{{a,1,String[hits++]},1,5,1}', '{{a,delayed},1,5,1}', '{a,1,(hits++;5),1}', '{a,True,False}')),
    ]
    for code in bad:
        assert_fallback(client, code, count)
    protocol.execute(client, bad[-2] + ';', count, store_history=False)
    protocol.execute(client, CURVE, count, silent=True, user_expressions={'bad': bad[-2]})
    reply, _, _ = protocol.execute(client, '42', count, store_history=False, expected=['42'],
                                    user_expressions={'ok': CURVE, 'bad': bad[-2]})
    assert all(set(expr['data']) == {'text/plain', 'text/html'} for expr in reply['user_expressions'].values())
    protocol.request(client, client.complete(CURVE), 'complete')
    protocol.execute(client, 'hits', count, store_history=False, expected=['0'])
    print(f'{len(bad)} rejected inputs, delayed definitions, held options, formatting and hidden requests OK')


def check_m8(client):
    history = protocol.history(client, output=True)

    def exercise(code, mime, value, *, fail_at=None):
        group = panel(client, code, 8, ['IntSlider'], mime, store=False)
        slider, output, root = group

        def slide(n):
            update = comm(client, slider, change(n))
            assert list(update) == [slider, output] and update[slider] == {'value': n}, code
            assert state(client, output)['outputs'] == update[output]['outputs']
            return update[output]

        before = display(group[output], mime)
        if fail_at is not None:
            error, = slide(fail_at)['outputs']
            assert error['output_type'] == 'error' and error['ename'] == 'EvaluationError'
        after = display(slide(value), mime)
        assert before[mime] != after[mime], code
        assert closes(events(client, send(client, root, {}, kind='comm_close'))) == set(group) - {root}
        return before, after

    # Both the plot variable x and the control b have delayed global definitions.
    curves = ('Manipulate[Plot[{Sin[b x], Cos[b x]}, {x,0,2 Pi}, PlotRange -> {{0,2 Pi},{-2,2}}, '
              'ImageSize -> {420,280}, AxesLabel -> {"time","wave"}, PlotStyle -> {Directive[Red,Thick],Blue}], '
              '{b,1,3,1}, ContinuousAction -> True]')
    for bundle in exercise(curves, SVG, 2):
        svg = ElementTree.fromstring(bundle[SVG])
        assert (svg.get('width'), svg.get('height')) == ('420', '280')
        assert {'time', 'wave'} <= {label.text for label in svg.findall('.//{*}text')}
        assert {'#ff0000', '#0000ff'} <= {line.get('stroke') for line in svg.findall('.//{*}polyline')}
    exercise('Manipulate[ParametricPlot[{Cos[x],Sin[a x]}, {x,0,2 Pi}], {a,1,3,1}]', SVG, 2)
    exercise('Manipulate[PolarPlot[1 + 0.5 Cos[a x], {x,0,2 Pi}], {a,1,3,1}]', SVG, 2)
    torus = ('Manipulate[ParametricPlot3D[{(a+Cos[v]) Cos[u],(a+Cos[v]) Sin[u],Sin[v]}, '
             '{u,0,2 Pi}, {v,0,2 Pi}, PlotStyle -> Blue], {a,2,4,1}]')
    first, second = exercise(torus, live.PLOTLY, 3)
    meshes = [frame[live.PLOTLY]['data'][0] for frame in (first, second)]
    assert all(mesh['color'] == '#0000ff' for mesh in meshes) and max(meshes[0]['x']) < max(meshes[1]['x'])

    scalar = 'Manipulate[Sqrt[b], {{b,1},-1,4,1}, ContinuousAction -> True]'
    assert exercise(scalar, PLAIN, 4, fail_at=-1) == ({PLAIN: '1'}, {PLAIN: '2'})
    equation = 'Manipulate[x^2 == b, {b,1,3,1}, ContinuousAction -> False]'
    assert exercise(equation, LATEX, 2) == ({PLAIN: 'x^2 == 1', LATEX: '$$x^{2} = 1$$'},
                                            {PLAIN: 'x^2 == 2', LATEX: '$$x^{2} = 2$$'})
    # Substitution keeps the unit factor and the equality, even when both sides would evaluate to x.
    assert exercise('Manipulate[b x == x, {b,1,2,1}]', LATEX, 2) == (
        {PLAIN: '1 * x == x', LATEX: r'$$1 \cdot x = x$$'},
        {PLAIN: '2 * x == x', LATEX: r'$$2 \cdot x = x$$'})
    _, formula = exercise('Manipulate[TraditionalForm[Sin[b x]], {b,1,3,1}]', LATEX, 2)
    assert formula == {PLAIN: 'Sin[2 * x]', LATEX: r'$$\sin(2 \cdot x)$$'}
    _, number = exercise('Manipulate[TeXForm[n^2], {n,1,3,1}]', LATEX, 2)
    assert number == {PLAIN: '4', LATEX: '$$4$$'}

    for option in ('ImageSize -> 2049', 'ImageSize -> 300, ImageSize -> 400', 'PlotRange -> {2,-2}',
                   'PlotStyle -> {Red,Blue}', 'PlotStyle :> (hits++;Red)', 'AxesLabel -> {"x",delayed}',
                   'PlotStyle -> Directive[Blue,Opacity[(hits++;1)]]'):
        assert_fallback(client, 'Manipulate[Plot[a x, {x,0,1}, ' + option + '], {a,1,3,1}]', 8)
    for body in ('ParametricPlot[{a x}, {x,0,1}]', 'PolarPlot[{a x,f[x]}, {x,0,1}]',
                 'Plot3D[a x y, {x,0,1}, {y,0,1}, PlotStyle -> Thick]',
                 'TraditionalForm[f[a]]', 'a == (hits++;x)'):
        assert_fallback(client, 'Manipulate[' + body + ', {a,1,3,1}]', 8)
    directory(client, [])
    protocol.execute(client, '{%,$Line,a,hits}', 8, store_history=False, expected=['{{0, 42}, 9, 99, 0}'])
    assert protocol.history(client, output=True) == history
    print('M8 plot options, curves, torus, scalar recovery, formulas, held inputs and history OK')


def check_recognition(client):
    # b and x already have delayed OwnValues. z is a fixed M8 display letter;
    # neither recognizing it nor binding an unrelated parameter may inspect z.
    def evaluate(code, expected=()):
        _, _, streams = protocol.execute(client, code, 8, store_history=False, expected=expected)
        assert not streams, streams

    evaluate('''lookups=0; q/:HoldPattern[AtomQ[q]]:=(lookups++;True);
q/:HoldPattern[Context[q]]:=(lookups++;"Global`");
q/:HoldPattern[SymbolName[q]]:=(lookups++;"q");
q/:HoldPattern[UpValues[q]]:=(lookups++;{});
q/:HoldPattern[Attributes[q]]:=(lookups++;{});
q/:HoldPattern[Manipulate[q,___]]:=(hits++;42);
z/:HoldPattern[Context[z]]:=(lookups++;"Global`");
z/:HoldPattern[SymbolName[z]]:=(lookups++;"z");
other`p/:HoldPattern[Context[other`p]]:=(lookups++;"Global`");'''.replace('\n', ' '))
    evaluate('Block[{hits=0,lookups=0},AtomQ[q];Context[q];SymbolName[q];UpValues[q];Attributes[q];'
             'Manipulate[q,{q,1,2,1}];Context[z];SymbolName[z];Context[other`p];{hits,lookups}]', ['{1, 8}'])
    evaluate('q:=(hits++;9); z:=(hits++;8);')
    for code in ('Manipulate[q,{q,1,3,1}]', 'Manipulate[q+1,{{q,1,"named"},1,3,1}]',
                 'Manipulate[q+1,{other`p,1,3,1}]', 'Manipulate[other`p^2,{other`p,1,3,1}]',
                 'Manipulate[Plot[b q,{q,0,1}],{b,1,3,1}]', 'Manipulate[f[q],{q,1,3,1}]',
                 'Manipulate[q,{Symbol[hits++],1,3,1}]', 'Manipulate[b,{b,1,Real[hits++],1}]',
                 'Manipulate[b,{b,1,3,1},ContinuousAction->q]'):
        assert_fallback(client, code, 8)
    group = panel(client, 'Manipulate[z^2 == b,{b,1,3,1}]', 8, ['IntSlider'], LATEX, store=False)
    slider, output, root = group
    evaluate('b/:HoldPattern[Context[b]]:=(lookups++;"Global`");')
    assert display(comm(client, slider, change(3))[output], LATEX)[PLAIN] == 'z^2 == 3'
    assert_fallback(client, 'Manipulate[z^2 == b,{b,1,3,1}]', 8)
    assert closes(events(client, send(client, root, {}, kind='comm_close'))) == {slider, output}
    evaluate('{hits,lookups}', ['{0, 0}'])
    evaluate('ClearAll[q,z,other`p,lookups,b]; b:=(hits++;456);')
    print('Recognition: 1 native + 8 lookup positive hits; 0 on accepted/rejected direct panels and comm OK')


def check_interact(client):
    # Never send the old deployment trigger to an adapter that claims this name.
    assert protocol.read(client, 'Context[Interact] === "Global`" && Attributes[Interact] === {}')
    _, [symbolic], streams = protocol.execute(client, 'Interact[1 + 1]', 0, store_history=False,
                                             expected=['Interact[2]'])
    assert not streams and set(symbolic) == {PLAIN, 'text/html'} and symbolic['text/html'].startswith('<pre ')
    protocol.execute(client, 'localCalls = 0; Interact[n_] := (localCalls++; n + 1);', 0, silent=True)
    reply, [data], streams = protocol.execute(client, 'Interact[41]', 0, store_history=False,
                                             expected=['42'], user_expressions={'plain': '42'})
    assert not streams and data == reply['user_expressions']['plain']['data']
    protocol.execute(client, 'Interact[41]\nlocalCalls', 0, store_history=False, expected=['42', '2'])
    protocol.execute(client, 'ClearAll[Interact, localCalls];', 0, silent=True)
    print('Ordinary symbolic and user-defined Interact evaluation and local display OK')


def check(manager, client, isolated):
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    assert info['implementation_version'] == live.VERSION
    directory(client, [])
    if isolated:
        protocol.execute(client, headless.SANDBOX, 0, store_history=False, expected=['{False, False, Null}'])
        check_interact(client)
    protocol.execute(client, 'a=99; hits=0; x:=(hits++;123); b:=(hits++;456); pid=$ProcessID;', 1)
    first = panel(client, CURVE, 2, ['FloatSlider'], SVG)
    slider, output, box = first
    assert first[slider]['description'] == 'Frequency' and first[slider]['value'] == 2
    directory(client, first)
    directory(client, first, 'jupyter.widget')
    directory(client, [], 'other')
    assert all(state(client, key) == traits for key, traits in first.items())
    update = comm(client, slider, change(2.5))
    assert list(update) == [slider, output] and update[slider] == {'value': 2.5}
    assert display(update[output], SVG) != display(first[output], SVG)
    assert state(client, output)['outputs'] == update[output]['outputs']
    assert state(client, slider)['value'] == 2.5
    assert not comm(client, slider, change(2.5))
    for value in ('hits++;42', True, {}, [], None, -1, 2.55, 10.1, 10**25):
        assert not comm(client, slider, change(value)), value
    assert not comm(client, slider, dict(change(3), state={'value': 3, 'max': 20}))
    assert not comm(client, slider, dict(change(3), buffer_paths=[['value']]))
    assert not comm(client, slider, change(3), buffers=[b'ignored'])
    assert not comm(client, output, {'method': 'update', 'state': {'outputs': []}})
    assert not comm(client, box, change(4)) and not comm(client, slider, CLICK)
    assert state(client, slider)['value'] == 2.5 and state(client, output)['outputs'] == update[output]['outputs']
    assert protocol.history(client, hist_access_type='tail', n=1, output=True) == [[1, 2, [CURVE, '-Graphics-']]]
    protocol.execute(client, '{Head[%],Head[Out[2]],$Line,a,hits}', 3, expected=['{Manipulate, Manipulate, 3, 99, 0}'])
    for code in ('Out[2]', 'saved=' + CURVE, 'saved'):
        protocol.execute(client, code, 3, store_history=False, expected=['Manipulate[...]'])
    protocol.execute(client, 'Print[Out[2]];', 3, store_history=False)
    check_rejection(client, 3)
    directory(client, first)
    print('Release, SVG, kernel-owned output, validation, comm_info and symbolic history OK')

    second = panel(client, SURFACE, 4, ['IntSlider', 'FloatSlider', 'Button'], live.PLOTLY)
    integer, scale, button, out3, _ = second
    assert second[button]['description'] == 'Update' and not second[button]['disabled']
    assert not comm(client, integer, change(2.5))
    assert comm(client, integer, change(3)) == {integer: {'value': 3}}
    assert comm(client, scale, change(1)) == {scale: {'value': 1}}
    assert state(client, out3) == second[out3]
    assert not comm(client, button, {'method': 'custom', 'content': {'event': 'click', 'code': 'hits++'}})
    updated = comm(client, button, CLICK)
    assert list(updated) == [out3] and display(updated[out3], live.PLOTLY) != display(second[out3], live.PLOTLY)
    assert state(client, output)['outputs'] == update[output]['outputs']
    directory(client, {**first, **second})
    print('Two local parameters, explicit Update, Plotly replacement and independent panels OK')

    interrupted = comm(client, button, CLICK, interrupt=manager.interrupt_kernel)
    error, = interrupted[out3]['outputs']
    assert error['output_type'] == 'error' and error['ename'] == 'KeyboardInterrupt', error.keys()
    assert state(client, out3)['outputs'] == [error]
    display(comm(client, button, CLICK)[out3], live.PLOTLY)
    protocol.execute(client, '{Head[%],pid==$ProcessID,a,hits,$Line,$LicenseProcesses}', 5,
                     expected=['{Manipulate, True, 99, 0, 5, 1}'])
    # A changed global plot default must not execute a user callback, even on a later comm.
    protocol.execute(client, 'SetOptions[Plot,EvaluationMonitor:>(hits++)];', 5, store_history=False)
    error, = comm(client, slider, change(3))[output]['outputs']
    assert error['output_type'] == 'error' and error['ename'] == 'EvaluationError'
    protocol.execute(client, 'SetOptions[Plot,EvaluationMonitor->None];hits', 5, store_history=False, expected=['0'])
    display(comm(client, slider, change(4))[output], SVG)
    print('Interrupt, callback error and recovery in the original kernel without a shell reply or count change OK')

    fail = 'Pause[0.3]; $Failed'
    failed = client.execute(fail)
    queued = send(client, slider, change(5))
    aborted = client.execute('hits++')
    protocol.execution(client, failed, fail, 6, error='EvaluationError')
    display(updates(events(client, queued))[output], SVG)
    assert protocol.request(client, aborted, 'execute')['status'] == 'aborted'
    assert closes(events(client, send(client, 'foreign', {}, kind='comm_open'))) == {'foreign'}
    assert not events(client, send(client, slider, {}, kind='comm_open'))
    for group, key in ((first, box), (second, integer)):
        assert closes(events(client, send(client, key, {}, kind='comm_close'))) == set(group) - {key}
        assert not comm(client, key, change(1))
        assert not events(client, send(client, key, {}, kind='comm_close'))
    directory(client, [])
    check_frontend = headless.NO_QT if sys.platform == 'linux' else '$FrontEnd =!= Null'
    protocol.execute(client, check_frontend, 7, expected=['False'])
    protocol.execute(client, '{hits,6*7}', 8, expected=['{0, 42}'])
    print('Queued comm, rejected open, close cascade, stale traffic and Player-free recovery OK')

    code = 'Manipulate[Plot[Sin[p t]+q t^2, {t,-2,2}], {{p,2},0.1,10}, {q,0,2,1}]'
    extra = panel(client, code, 8, ['FloatSlider', 'IntSlider'], SVG, store=False)
    freq, offset, chart, root = extra
    assert extra[freq]['step'] == 0.01 and extra[freq]['value'] == 2
    display(comm(client, freq, change(2.75))[chart], SVG)
    display(comm(client, offset, change(1))[chart], SVG)
    assert closes(events(client, send(client, root, {}, kind='comm_close'))) == set(extra) - {root}
    assert len(protocol.history(client)) == 8

    check_m8(client)
    check_recognition(client)

    panels = []
    for index in range(17):
        panels.append(panel(client, 'Manipulate[Plot[Cos[k t],{t,-Pi,2 Pi}],{k,1,4,1}]', 9 + index,
                            ['IntSlider'], SVG, evicted=panels[0] if index == 16 else ()))
    directory(client, [key for group in panels[1:] for key in group])
    assert not comm(client, next(iter(panels[0])), change(2))
    print('Oldest panel closed at the retention bound; remaining panels left for kernel shutdown')


def run(isolated, suite=check):
    if not __debug__ or list(live.running_kernels()):
        raise SystemExit('Enable Python assertions and close other Wolfram kernels before this test.')
    with tempfile.TemporaryDirectory() as tmp:
        manager = KernelManager(kernel_name=live.KERNEL, connection_file=str(Path(tmp) / 'connection.json'))
        manager.start_kernel(cwd=tmp)
        client = manager.client()
        try:
            client.start_channels()
            client.wait_for_ready(timeout=25)
            suite(manager, client, isolated)
        finally:
            client.stop_channels()
            manager.shutdown_kernel()
        assert not Path(manager.connection_file).exists()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', action='store_true', required=True, help='use one licensed kernel')
    parser.add_argument('--headless', action='store_true', help='test checkout with Player and Qt hidden')
    parser.add_argument('--isolated-peer', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.headless:
        result = headless.run([sys.executable, '-B', '/tmp/lysithea/tests/widgets.py', '--run', '--isolated-peer'],
                              checkout=True)
        print(result.stdout, end='')
        result.check_returncode()
    else:
        run(args.isolated_peer)
