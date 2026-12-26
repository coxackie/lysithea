"""Opt-in numeric selection checks: python3 -B tests/choices.py --run."""

import json
import os
from pathlib import Path
from unittest.mock import patch

import comm as comm_api
import ipywidgets
import nbformat

import headless
import live
import m10
import protocol
import widgets
from m10 import evaluate
from protocol import read
from widgets import CLICK, LATEX, PLAIN, SVG, assert_fallback, change, comm, directory, display, panel, state

BOOK = nbformat.read(Path(__file__).with_name('widgets-choices.ipynb'), 4)
CELLS = {c.id: c.source for c in BOOK.cells if c.cell_type == 'code'}


def index_patch(index):
    return {'method': 'update', 'state': {'index': index}, 'buffer_paths': []}


def select(client, models, control, index, output=None):
    # Use a real selection widget as the sender. Its option values are just
    # strings here: only the kernel knows what numbers these labels represent.
    current = state(client, control)
    kind = current['_model_name']
    cls = {'DropdownModel': ipywidgets.Dropdown, 'RadioButtonsModel': ipywidgets.RadioButtons}[kind]
    peer = comm_api.DummyComm(comm_id=control, primary=False)
    comm_api.get_comm_manager().register_comm(peer)
    widget = cls(options=current['_options_labels'], index=current['index'], description=current['description'], comm=peer)
    try:
        wire = json.loads(json.dumps(widget.get_state()))
        assert all(wire[k] == v for k, v in current.items()) and 'value' not in current
        with patch.object(peer, 'publish_msg') as sent:
            widget.index = index
            sent.assert_called_once()
            data = sent.call_args.kwargs['data']
            assert data == index_patch(index)
    finally:
        widget.close()
    messages = widgets.events(client, widgets.send(client, control, data))
    assert not client.shell_channel.msg_ready()
    if index is None:
        assert widgets.updates(messages) == {control: {'index': current['index']}}
        assert state(client, control) == current
        return
    echo, *rest = messages
    assert echo['msg_type'] == 'comm_msg' and echo['content'] == {
        'comm_id': control, 'data': dict(data, method='echo_update')}
    assert state(client, control) == dict(models[control], index=index)
    updates = widgets.updates(rest)
    if output is None:
        assert not updates
        return
    assert list(updates) == [output] and list(updates[output]) == ['outputs']
    assert state(client, output)['outputs'] == updates[output]['outputs']
    return updates[output]


def bad_edits(client, control, output):
    before, frame = state(client, control), state(client, output)
    for value in (-1, len(before['_options_labels']), 1.0, 0.5, True, '1', 'hits++', {}, [1], 10**25, before['index']):
        assert not comm(client, control, index_patch(value)), value
    for attrs in ({'value': 1}, {'index': 1, 'value': 1}, {'_options_labels': ['hits++']},
                  {'index': None, 'disabled': False}, {'index': 1, '_options_labels': ['A', 'B']}):
        assert not comm(client, control, dict(index_patch(1), state=attrs))
    assert not comm(client, control, dict(index_patch(None), buffer_paths=[['index']]))
    assert not comm(client, control, index_patch(0), buffers=[b'1'])
    assert not comm(client, control, CLICK)
    assert state(client, control) == before and state(client, output) == frame


def formula(client):
    models = panel(client, CELLS['formula'], 1, ['Dropdown'], LATEX)
    a, output, root = models
    assert models[a]['_options_labels'] == ['-3', '-0.5', '1', '2.5'] and models[a]['index'] == 0
    assert display(models[output], LATEX)[PLAIN] == 'y == -3 * x^2'
    bad_edits(client, a, output)
    for i, value in ((1, '-0.5'), (3, '2.5')):
        result = display(select(client, models, a, i, output), LATEX)
        assert result == {PLAIN: f'y == {value} * x^2', LATEX: '$$y = ' + value + r' \cdot x^{2}$$'}
    before = state(client, output)
    select(client, models, a, None)
    assert state(client, output) == before
    m10.close(client, models, root)
    print('Numeric Dropdown: ordered labels, exact index echoes, equation, invalid edits and null correction OK')


def wave(client):
    models = panel(client, CELLS['wave'], 2, ['RadioButtons', 'IntSlider'], SVG)
    a, b, output, root = models
    assert models[a]['index'] == 1 and models[a]['_options_labels'] == ['Half', 'Unit', 'Double']
    assert models[a]['orientation'] == 'vertical' and models[a]['description'] == 'Amplitude'
    scale = m10.wave(models[output], [1, 1, 0])
    bad_edits(client, a, output)
    assert not comm(client, b, index_patch(2))
    m10.wave(select(client, models, a, 2, output), [2, 1, 0], scale)
    m10.wave(m10.edit(client, b, 3, output), [2, 3, 0], scale)
    evaluate(client, 'a/:HoldPattern[Context[a]]:=(hits++;"Global`");', 2)
    assert_fallback(client, CELLS['wave'], 2)
    m10.wave(select(client, models, a, 0, output), [0.5, 3, 0], scale)
    evaluate(client, 'ClearAll[a];a:=(hits++;99);', 2)
    m10.close(client, models, a)
    assert not comm(client, a, index_patch(1))
    print('RadioButtons and continuous slider: sampled amplitude and frequency, changed globals and close OK')


def manual(client):
    models = panel(client, CELLS['manual'], 3, ['Dropdown', 'FloatSlider', 'RadioButtons', 'Button'], PLAIN)
    quantity, price, delivery, button, output, root = models
    assert models[quantity]['index'] == 1 and models[delivery]['index'] == 0
    assert display(models[output], PLAIN) == {PLAIN: '24'}
    evaluate(client, 'draws=0; WolframLanguageForJupyter`Private`widgetMath[pl_Association,vs_List]'
             '/;(draws++;False):=$Failed;', 3)
    select(client, models, quantity, 2)
    assert comm(client, price, change(2.5)) == {price: {'value': 2.5}}
    select(client, models, delivery, 1)
    assert not comm(client, delivery, index_patch(2))  # valid for quantity but not delivery
    select(client, models, delivery, None)
    select(client, models, quantity, None)
    assert state(client, output) == models[output]
    evaluate(client, 'draws', 3, ['0'])
    update = comm(client, button, CLICK)
    assert list(update) == [output] and display(update[output], PLAIN) == {PLAIN: '67.5'}
    select(client, models, quantity, 0)
    select(client, models, delivery, 0)
    assert state(client, output)['outputs'] == update[output]['outputs']
    assert display(comm(client, button, CLICK)[output], PLAIN) == {PLAIN: '15'}
    evaluate(client, 'draws', 3, ['2'])
    m10.close(client, models, root)
    print('Two independent choice tables plus FloatSlider: no computation until Update, totals 24 → 67.5 → 15 OK')


def more_choices(client):
    # Duplicate labels are intentionally non-identifying; code-like text is inert.
    for code, labels, before, i, after in (
        ('Manipulate[a,{a,{11->"hits++",22->"hits++"}}]', ['hits++', 'hits++'], '11', 1, '22'),
        ('Manipulate[a^2,{{a,-4},{-4->"−Δ",1.5->"1½"},ControlType->RadioButtonBar}]', ['−Δ', '1½'], '16', 1, '2.25'),
        ('Manipulate[a,{{a,3},{1,2,3,4,5,6,7,8}}]', list('12345678'), '3', 7, '8'),
    ):
        kind = 'RadioButtons' if 'RadioButtonBar' in code else 'Dropdown'
        models = panel(client, code, 3, [kind], PLAIN, store=False)
        control, output, root = models
        assert models[control]['_options_labels'] == labels
        assert display(models[output], PLAIN) == {PLAIN: before}
        assert display(select(client, models, control, i, output), PLAIN) == {PLAIN: after}
        m10.close(client, models, root)
    models = panel(client, 'Manipulate[Sqrt[a],{a,{4,-1,9}}]', 3, ['Dropdown'], PLAIN, store=False)
    control, output, root = models
    failed = select(client, models, control, 1, output)
    assert failed is not None
    error, = failed['outputs']
    assert error['output_type'] == 'error' and error['ename'] == 'EvaluationError'
    assert display(select(client, models, control, 2, output), PLAIN) == {PLAIN: '3'}
    m10.close(client, models, root)
    print('Duplicate and Unicode labels, maximum list and render error recovery OK')


def snapshots(client):
    # Bypass the wire filter to verify that even a later manual render cannot
    # index from the end, coerce a real or borrow a different slot's domain.
    result = read(client, 'Module[{plan,render},plan=WolframLanguageForJupyter`widgetPlan['
                  'HoldComplete[Manipulate[n+p+s,{n,{11,22,44}},{p,1,5,1},{s,{3,7}}]]];'
                  'render[v_]:=WolframLanguageForJupyter`Private`widgetNumericData[plan,v];'
                  '{render[{2,1,1}]["text/plain"],AllTrue[{{-1,1,1},{3,1,1},{2,1,2},{1.,1,0},'
                  '{Null,1,1},{1,1},{1,1,0,0}},render[#]===$Failed&]}]', 3)
    assert result == ['52', True], result
    print('Render-time snapshot arity and per-slot index guards OK')


def rejected(client):
    entries = ('', '1', '1,2,3,4,5,6,7,8,9', '1,1', '1,1.', '0.,-0.', '2->"A",2->"B"',
               '1,1000001', '1,-1000001', '1,Pi', '1,1/2', '1,2^3', '1,True', 'False,True', '"1","2"',
               '1,delayed', '1,q', '1,bad', '1,(hits++;2)', '1,Sequence[2,hits++]', '1,Evaluate[hits++]',
               '1,Integer[hits++]', '1,Real[hits++]', '1,Symbol[hits++]', '1,2->"B"', '1->"A",2',
               '1->"A",2:>(hits++;"B")', '1->"A",2->delayed', '1->"A",2->String[hits++]',
               '1->"A",(hits++;2)->"B"', '1->"A",2->(hits++;"B")', '1->"A",2->"<b>"',
               '1->"A",2->" "', '1->"A",2->"bad\\nline"', '1->"A",2->"' + 'b'*65 + '"')
    bad = ['Manipulate[a,{a,{' + e + '}}]' for e in entries]
    bad += ['Manipulate[a,' + spec + ']' for spec in (
        '{{a,3},{1,2}}', '{{a,delayed},{1,2}}', '{{a,1,delayed},{1,2}}', '{{a,1,"<b>"},{1,2}}',
        '{a,{1,2},RadioButtonBar}', '{a,{1,2},ControlType->(hits++;PopupMenu)}',
        '{a,{1,2},ControlType:>RadioButtonBar}', '{a,{1,2},ControlType->Slider}',
        '{a,{1,2},ControlType->PopupMenu,ControlType->RadioButtonBar}', '{a,{1,2}},{a,1,3,1}',
        '{a,{1,2}},{b,{1,2}}', '{a,{1,2}},Initialization:>hits++')]
    bad += ['Manipulate[q,{q,{1,2}}]', 'Manipulate[other`a,{other`a,{1,2}}]',
            'Manipulate[Plot[x,{x,0,1}],{x,{1,2}}]', 'Manipulate[f[a],{a,{1,2}}]',
            'Manipulate[D[Sin[a x],x],{a,{1,2}}]', 'Manipulate[a+b+c+d,{a,{1,2}},{b,{1,2}},{c,{1,2}},{d,{1,2}}]']
    for code in bad:
        assert_fallback(client, code, 3)
    evaluate(client, CELLS['formula'] + ';', 3)
    protocol.execute(client, CELLS['wave'], 3, silent=True)
    evaluate(client, 'Out[1]', 3, ['Manipulate[...]'])
    directory(client, [])
    evaluate(client, 'hits', 3, ['0'])
    print(f'{len(bad)} held rejections, no lookup/evaluation/format hits or hidden opens OK')


def check(manager, client, isolated):
    assert isolated and Path(manager.kernel_spec.resource_dir) == Path(os.environ['JUPYTER_PATH']) / 'kernels' / live.KERNEL
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    print('Lysithea', info['implementation_version'], 'Engine', info['language_info']['version'], 'ipywidgets', ipywidgets.__version__)
    nbformat.validate(BOOK)
    assert nbformat.reads(nbformat.writes(BOOK), 4) == BOOK
    evaluate(client, headless.SANDBOX, 0, ['{False, False, Null}'])
    pid, licenses = read(client, '{$ProcessID,$LicenseProcesses}')
    assert licenses == 1 and list(live.running_kernels()) == [pid]
    evaluate(client, 'hits=0; a:=(hits++;99); x:=(hits++;7); b=72; delayed:=(hits++;1);'
             'q/:HoldPattern[Context[q]]:=(hits++;"Global`"); q/:HoldPattern[AtomQ[q]]:=(hits++;True);'
             'Format[bad,OutputForm]:=(hits++;"bad"); f[t_]:=(hits++;t);', 0)
    evaluate(client, 'Block[{hits=0},a;x;delayed;Context[q];AtomQ[q];ToString[bad,OutputForm];f[1];hits]', 0, ['7'])
    formula(client)
    wave(client)
    manual(client)
    more_choices(client)
    snapshots(client)
    rejected(client)
    history = [[1, i, [code, text]] for i, (code, text) in enumerate(zip(CELLS.values(),
               ('y == -3 * x^2', '-Graphics-', '24'), strict=True), 1)]
    assert protocol.history(client, output=True) == history
    for i, code in enumerate(CELLS.values(), 1):
        same = f'With[{{r=Out[{i}]}},HoldComplete[r]===HoldComplete[' + code.replace('\n', ' ') + ']]'
        evaluate(client, same + f' && InString[{i}]===' + json.dumps(code), 3, ['True'])
    assert read(client, '{$ProcessID,$LicenseProcesses,$FrontEnd===Null,' + headless.NO_QT + '}', 3) == [pid, 1, True, False]
    protocol.execute(client, '{Head[%],$Line,hits,b,6*7}', 4, expected=['{Manipulate, 4, 0, 72, 42}'])
    assert protocol.history(client, output=True)[:3] == history
    print('Initial history, symbolic Out, same PID, next count and no Qt OK')


if __name__ == '__main__':
    m10.run(__file__, check)
