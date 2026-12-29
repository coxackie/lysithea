"""Opt-in M10-E wire and offline checks: python3 -B tests/m10_e.py --run."""

import html
import json
import math
import os
import statistics
import subprocess
import tempfile
import time
from pathlib import Path
from unittest.mock import patch
from xml.etree import ElementTree

import comm as comm_api
import ipywidgets
import nbformat

import headless
import live
import m10
import protocol
import widgets
from m10 import EXAMPLES, evaluate, expected, verify
from protocol import read
from widgets import LATEX, PLAIN, SVG, VIEW, assert_fallback, change, comm, directory, display, open_models, state

SINE = EXAMPLES['sine-panel']
CUBIC = EXAMPLES['cubic-panel']
INTEGRAL = EXAMPLES['integral']
CHOICE = EXAMPLES['choice']


def primitive(n):
    if n == 1:
        return {PLAIN: '-Cos[x]', LATEX: r'$$-\cos(x)$$'}
    return {PLAIN: f'-Cos[{n} x]/{n}', LATEX: r'$$-\frac{\cos(' + str(n) + r' \cdot x)}{' + str(n) + '}$$'}


def curve(data):
    assert data[PLAIN] == '-Graphics-'
    lines = ElementTree.fromstring(data[SVG]).findall('.//{*}polyline')
    line, = (line for line in lines if len(line.attrib['points'].split()) > 2)  # omit axes and ticks
    points = [tuple(map(int, p.split(','))) for p in line.attrib['points'].split()]
    assert len(points) > 50
    return points


def check_frame(output, code, n):
    first, second, third = ({'outputs': [r]} for r in output['outputs'])
    if code == SINE:
        verify(first, 'D', n)
        assert display(second, LATEX) == primitive(n), display(second, LATEX)
    else:
        assert display(first, LATEX) == {PLAIN: str(n*n), LATEX: f'$${n*n}$$'}
        verify(second, 'Expand', n)
    # Check the actual polyline, not just a new SVG string. Normalize the
    # independent axes to cancel viewport padding and Plot's automatic y range.
    points = curve(display(third, SVG))
    left, right = points[0][0], points[-1][0]
    if code == SINE:
        ys = [y for _, y in points]
        unit, zero = (max(ys) - min(ys)) / 2, (max(ys) + min(ys)) / 2
        error = max(abs((zero - y)/unit - math.sin(n * math.tau * (x-left)/(right-left))) for x, y in points)
    else:
        top, bottom = points[-1][1], points[0][1]
        start, stop = (n-5)**3, (n+5)**3
        error = max(abs((bottom-y)/(bottom-top) - ((n-5 + 10*(x-left)/(right-left))**3-start)/(stop-start))
                    for x, y in points)
    assert error < 0.035, (code, n, error)


def offline(results):
    demo = nbformat.read(Path(__file__).with_name('widgets-m10.ipynb'), 4)
    nbformat.validate(demo)
    book = nbformat.v4.new_notebook(metadata=demo.metadata)
    for cell, result in zip([c for c in demo.cells if c.id in ('sine-panel', 'cubic-panel')], results, strict=True):
        saved, = cell.outputs
        assert {k: v for k, v in result['data'].items() if k != VIEW} == saved.data
        assert set(result['data']) == {PLAIN, 'text/html', VIEW}
        assert saved.data['text/html'] == '<pre>' + html.escape(saved.data[PLAIN]) + '</pre>'
        assert saved.metadata == result['metadata'] and saved.execution_count == result['execution_count']
        live_output = nbformat.v4.new_output('execute_result', **result)
        book.cells.append(nbformat.v4.new_code_cell(cell.source, execution_count=saved.execution_count, outputs=[live_output]))
    with tempfile.TemporaryDirectory() as tmp:
        source, copy = (Path(tmp) / name for name in ('original.ipynb', 'copy.ipynb'))
        nbformat.write(book, source)
        nbformat.write(nbformat.read(source, 4), copy)
        restored = nbformat.read(copy, 4)
        nbformat.validate(restored)
        assert restored == book
        report = subprocess.run(['pandoc', '-f', 'ipynb', '-t', 'html5', '--ipynb-output=best', str(copy)],
                                text=True, capture_output=True, check=True, timeout=10).stdout
        for result in results:
            assert report.count(result['data']['text/html']) == 1 and result['data'][VIEW]['model_id'] not in report
    print('Saved summaries match actual initial alternatives; nbformat Save As and Pandoc HTML export OK')


def measure(client):
    rows = read(client, 'M10`measure["Integrate"]', 0)
    for n, (v, same, leaves, size, payload, times, parity) in zip([3, *range(1, 11)], rows, strict=True):
        assert v == n and same and leaves <= 128 and size <= 16384 and 0 < payload <= 8192
        assert parity is True, ('Integrate', n, 'automatic/widget LaTeX mismatch')
        assert len(times) == 4 and all(math.isfinite(t) and t >= 0 for t in times)
    cols = list(zip(*(r[5] for r in rows[1:]), strict=True))
    print('Integrate plan/eval/convert/json us first, grid median, p95:', [round(t) for t in rows[0][5]],
          [round(statistics.median(c)) for c in cols], [round(max(c)) for c in cols],
          'max leaves/held B/json B', [max(r[i] for r in rows) for i in (2, 3, 4)])


def extra_grids(client):
    # Fresh recognition with all traps active, including the upvalued a and x.
    for code, bounds, lo, hi, text in (
        (SINE, '1, 10', 3, 4, 'a = 3\nDerivative: 3 Cos[3 x]\nAntiderivative: -Cos[3 x]/3\nPlot: Sin[3 x], x in [0, 2 Pi]'),
        (CUBIC, '-3, 3', 0, 1, 'a = 0\na^2: 0\nExpansion: x^3\nPlot: x^3, x in [-5, 5]'),
        (CUBIC, '-3, 3', -10, 10, None),
    ):
        source = code.replace('{a, ' + bounds + ', 1}', f'{{a, {lo}, {hi}, 1}}')
        group, result = open_models(client, source, 2, ['IntSlider'], store=False)
        slider, output, root = group
        if text:
            assert result['data'][PLAIN] == text
        check_frame(group[output], code, lo)
        for n in (lo-1, hi+1):
            assert not comm(client, slider, change(n))
        for n in range(lo+1, hi+1):
            check_frame(m10.edit(client, slider, n, output), code, n)
        assert widgets.closes(widgets.events(client, widgets.send(client, root, {}, kind='comm_close'))) == {slider, output}
    assert read(client, 'M10`status[]', 2) == [True, 0, 0]
    print('Fresh panels with active tripwires, positive subgrid and all 21 cubic shifts OK')


def denied(client, groups):
    for code in (SINE, INTEGRAL):
        for spec in ('{a, 0, 10, 1}', '{a, -1, 10, 1}', '{a, 1., 10, 1}', '{a, 1, 10, 1.}',
                     '{a, 1, 11, 1}', '{a, 1, 9, 2}', '{{a, 2}, 1, 10, 1}', '{a, Integer[D0`hits++], 10, 1}',
                     '{a, 1, 10, 1}, ContinuousAction -> True', '{a, 1, 10, 1}, Initialization :> D0`hits++'):
            assert_fallback(client, code.replace('{a, 1, 10, 1}', spec), 2)
    for code in (SINE.replace('2 Pi', 'Pi'), SINE.replace('Plot[', 'D0`hits++, Plot['),
                 SINE.replace('D[Sin', 'D[Evaluate[D0`hits++]] , D[Sin'), SINE.replace('D[Sin', 'D[Cos'),
                 SINE.replace('Integrate[Sin', 'Integrate[Cos'), SINE.replace('a x', 'other`a x'),
                 SINE.replace('2 Pi}', '2 Pi}, EvaluationMonitor :> D0`hits++'),
                 INTEGRAL.replace('x], x]', 'x], x, Assumptions :> D0`hits++]'),
                 INTEGRAL.replace('Sin[a x]', 'Evaluate[D0`hits++]'), CUBIC.replace('a^2', 'a^3'),
                 CUBIC.replace('a^2', 'delayed'), CUBIC.replace('a^2', 'Sequence[D0`hits++,a^2]'),
                 CUBIC.replace('x + a', 'x + (D0`hits++;a)'), CUBIC.replace('^3', '^8'),
                 CUBIC.replace('-5, 5', '-5, delayed'), CUBIC.replace('Column', 'Row')):
        assert_fallback(client, code, 2)
    for group in groups:
        slider, output, _ = group
        before = state(client, output)
        for n in (0, -1, 11, None, True, 3.0, 1.5, 'D0`hits++', {'value': 3}):
            assert not comm(client, slider, change(n))
        assert not comm(client, slider, {'method': 'update', 'state': {'index': 1}})
        assert state(client, output) == before
    evaluate(client, SINE + ';', 2)
    protocol.execute(client, CUBIC, 2, silent=True)
    reply, _, _ = protocol.execute(client, '42', 2, store_history=False, expected=['42'],
                                   user_expressions={'sine': SINE, 'cubic': CUBIC})
    assert all(set(expr['data']) == {PLAIN, 'text/html'} for expr in reply['user_expressions'].values())
    evaluate(client, 'Out[1]', 2, ['Manipulate[...]'])
    assert read(client, 'M10`status[]', 2) == [True, 0, 0]
    print('36 held rejections, malformed snapshots, hidden requests and Out replay OK')


def failures(manager, client, group):
    slider, output, _ = group

    def fail(n, interrupt=False):
        def interrupt_late():
            time.sleep(0.12)
            manager.interrupt_kernel()
        updates = comm(client, slider, change(n), interrupt=interrupt_late if interrupt else None)
        assert list(updates) == [slider, output] and updates[slider] == {'value': n}
        error, = updates[output]['outputs']
        assert error['output_type'] == 'error' and error['ename'] == ('KeyboardInterrupt' if interrupt else 'EvaluationError')
        assert state(client, output)['outputs'] == [error]
        if interrupt:
            assert read(client, 'M10`phase', 2) == n

    for setup, restore in [('SetOptions[Integrate,Assumptions:>(D0`hits++;True)];',
                            'SetOptions[Integrate,Assumptions:>$Assumptions];'),
                           ('SetOptions[Plot,EvaluationMonitor:>(D0`hits++)];', 'SetOptions[Plot,EvaluationMonitor->None];')]:
        evaluate(client, setup, 2)
        assert_fallback(client, SINE, 2)
        fail(2)
        evaluate(client, restore, 2)
        check_frame(m10.edit(client, slider, 3, output), SINE, 3)
    evaluate(client, 'M10`columnFaults[];', 2)
    for n in (5, 6, 7, 8, 9):
        fail(n, n in (6, 8))
        check_frame(m10.edit(client, slider, 3, output), SINE, 3)
    # A failed first frame must not publish any models, or the first formula alone.
    for n in (5, 9):
        initial = SINE.replace('{a, 1, 10, 1}', f'{{a, {n}, 10, 1}}')
        reply, events = protocol.receive(client, client.execute(initial, store_history=False), 'execute')
        assert reply['status'] == 'ok' and [k for k, _ in events] == ['execute_input', 'execute_result']
        assert events[-1][1]['data'][PLAIN] == 'Manipulate[...]'
    assert read(client, 'M10`formatFailures', 2) == 2  # One update and one initial render.
    # Queue three real comms without state reads in between; each must use its own snapshot.
    pending = [(n, widgets.send(client, slider, change(n))) for n in (1, 4, 3)]
    for n, parent in pending:
        updates = widgets.updates(widgets.events(client, parent))
        assert list(updates) == [slider, output] and updates[slider] == {'value': n}
        check_frame(updates[output], SINE, n)
    check_frame(state(client, output), SINE, 3)
    assert read(client, 'M10`status[]', 2) == [True, 0, 0]
    print('Defaults drift, second/third child failures and interrupts, retries, first-frame failure and queued edits OK')


def choice_curve(output, index):
    points = curve(display(output, SVG))
    fn = (math.sin, math.cos, math.tan)[index]
    left, right = points[0][0], points[-1][0]
    ys = [y for _, y in points]
    lo, hi = (math.cos(1), 1) if index == 1 else (fn(-1), fn(1))
    bottom, span = max(ys), max(ys)-min(ys)
    err = max(abs((bottom-y)/span - (fn(2*(x-left)/(right-left)-1)-lo)/(hi-lo)) for x, y in points)
    assert err < 0.01, (index, err)


def choice(client):
    evaluate(client, 'f[t_]:=(D0`hits++;t); f:=(D0`hits++;Sin);', 2)
    models = widgets.panel(client, CHOICE, 3, ['Dropdown'], SVG)
    control, output, root = models
    traits = models[control]
    assert 'value' not in traits and traits['index'] == 0 and traits['_options_labels'] == ['Sin', 'Cos', 'Tan']
    choice_curve(models[output], 0)
    # A failing condition counts calls and falls through to the real renderer.
    evaluate(client, 'M10`draws=0; WolframLanguageForJupyter`Private`widgetChoicePlot[p_Association,{i_Integer}]'
             '/;(M10`draws++;False):=$Failed;', 3)
    clear = {'method': 'update', 'state': {'index': None}}
    assert comm(client, control, clear) == {control: {'index': 0}}
    assert not comm(client, control, clear, buffers=[b'1'])
    assert not comm(client, control, dict(clear, buffer_paths=[['index']]))
    for index in (-1, 3, 2.0, True, 'Sin', 'D0`hits++', [1], {}, 10**25):
        assert not comm(client, control, {'method': 'update', 'state': {'index': index}})
    for attrs in ({'value': 1}, {'index': 0}, {'index': None, 'value': 1}, {'_options_labels': ['D0`hits++']},
                  {'index': 1, 'value': 'Cos'}, {'index': 1, '_options_labels': ['Cos']}):
        assert not comm(client, control, {'method': 'update', 'state': attrs})
    assert not comm(client, control, {'method': 'update', 'state': {'index': 2}}, buffers=[b'1'])
    assert state(client, control) == traits and state(client, output) == models[output]
    assert read(client, 'M10`draws', 3) == 0
    evaluate(client, 'f/:HoldPattern[Context[f]]:=(D0`lookups++;"Global`");', 3)
    assert_fallback(client, CHOICE, 3)
    peer = comm_api.DummyComm(comm_id=control, primary=False)
    comm_api.get_comm_manager().register_comm(peer)
    dropdown = ipywidgets.Dropdown(options=traits['_options_labels'], description='f', comm=peer)
    try:
        wire = json.loads(json.dumps(dropdown.get_state()))
        assert all(wire[k] == v for k, v in traits.items())

        def select(index):
            with patch.object(peer, 'publish_msg') as sent:
                dropdown.index = index
                sent.assert_called_once()
                return sent.call_args.kwargs['data']

        def receive_edit(parent, index):
            echo, frame = widgets.events(client, parent)
            assert echo['msg_type'] == 'comm_msg' and echo['content'] == {
                'comm_id': control, 'data': {'method': 'echo_update', 'state': {'index': index}, 'buffer_paths': []}}
            updates = widgets.updates([frame])  # Output still requires an authoritative update.
            assert list(updates) == [output]
            choice_curve(updates[output], index)
            return updates[output]['outputs']

        # Send the next choice before consuming the first acknowledgement.
        first, second = (widgets.send(client, control, select(i)) for i in (1, 2))
        receive_edit(first, 1)
        plotted = receive_edit(second, 2)
        assert state(client, control) == dict(traits, index=2)
        assert state(client, output)['outputs'] == plotted
        assert read(client, 'M10`draws', 3) == 2

        # A clear is corrected with just one update, not an echo or another plot.
        assert comm(client, control, select(None)) == {control: {'index': 2}}
        assert state(client, control) == dict(traits, index=2)
        assert state(client, output)['outputs'] == plotted
        assert read(client, 'M10`draws', 3) == 2
        plotted = receive_edit(widgets.send(client, control, select(0)), 0)
        assert state(client, control) == traits and state(client, output)['outputs'] == plotted
        assert read(client, 'M10`draws', 3) == 3
    finally:
        dropdown.close()
    evaluate(client, 'ClearAll[f];', 3)
    for bad in ('Sin, Cos, delayed', 'Sin, Cos, (D0`hits++;Tan)', 'Sin, Cos, x', 'Sin, Cos', 'Cos, Sin, Tan',
                'Sin, Cos, Tan, Exp', '"Sin", "Cos", "Tan"'):
        assert_fallback(client, CHOICE.replace('Sin, Cos, Tan', bad), 3)
    for bad in (CHOICE.replace('f[x]', 'f[D0`hits++]'), CHOICE.replace('-1, 1', '-2, 2'),
                CHOICE.replace('f[x]', 'other`f[x]')):
        assert_fallback(client, bad, 3)
    assert read(client, 'M10`status[]', 3) == [True, 0, 0]
    m10.close(client, models, control)
    print('Dropdown: ipywidgets', ipywidgets.__version__, 'queued echoes, null corrections without redraw, invalid patches OK')


def check(manager, client, isolated):
    assert isolated and Path(manager.kernel_spec.resource_dir) == Path(os.environ['JUPYTER_PATH']) / 'kernels' / live.KERNEL
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    print('Lysithea', info['implementation_version'], 'Engine', info['language_info']['version'])
    evaluate(client, headless.SANDBOX, 0, ['{False, False, Null}'])
    pid, licenses = read(client, '{$ProcessID, $LicenseProcesses}')
    assert licenses == 1 and list(live.running_kernels()) == [pid]
    m10.load_fixtures(client, 0)
    measure(client)
    groups, results = [], []
    for count, (code, lo, hi) in enumerate(((SINE, 1, 10), (CUBIC, -3, 3)), 1):
        group, result = open_models(client, code, count, ['IntSlider'])
        slider, output, root = group
        assert [group[slider][k] for k in ('value', 'min', 'max', 'step', 'description')] == [lo, lo, hi, 1, 'a']
        check_frame(group[output], code, lo)
        groups.append(group)
        results.append(result)
    offline(results)
    history = [[1, i, [code, result['data'][PLAIN]]] for i, (code, result) in
               enumerate(zip((SINE, CUBIC), results, strict=True), 1)]
    assert protocol.history(client, output=True) == history
    evaluate(client, 'M10`traps[];', 2)
    assert read(client, '{D0`positive[],M10`positive[]}', 2) == [[7, 1], [2, 3]]
    for group, code, numbers in zip(groups, (SINE, CUBIC), (range(2, 11), range(-2, 4)), strict=True):
        slider, output, _ = group
        samples, sizes = [], []
        for n in numbers:
            if code == SINE and n == 4:
                assert read(client, 'M10`status[]', 2) == [True, 0, 0]
                evaluate(client, 'M10`change[];', 2)
            start = time.perf_counter()
            updates = comm(client, slider, change(n))
            samples.append(1000 * (time.perf_counter() - start))
            assert list(updates) == [slider, output] and updates[slider] == {'value': n}
            assert list(updates[output]) == ['outputs'] and state(client, output)['outputs'] == updates[output]['outputs']
            check_frame(updates[output], code, n)
            sizes.append(len(json.dumps(updates[output], separators=(',', ':')).encode()))
        print('Sine' if code == SINE else 'Cubic', f'{len(samples)} edits send to idle median/p95',
              round(statistics.median(samples), 2), round(max(samples), 2), 'ms, max state B', max(sizes))
    integral = widgets.panel(client, INTEGRAL, 2, ['IntSlider'], LATEX, store=False)
    slider, output, _ = integral
    assert display(integral[output], LATEX) == primitive(1)
    for n in range(2, 11):
        assert display(m10.edit(client, slider, n, output), LATEX) == primitive(n)
    extra_grids(client)
    denied(client, [groups[0], integral])
    other_output = list(groups[1])[1]
    other_frame = state(client, other_output)
    failures(manager, client, groups[0])
    assert state(client, other_output) == other_frame
    directory(client, [k for group in [*groups, integral] for k in group])
    assert protocol.history(client, output=True) == history
    for group in [*groups, integral]:
        slider, output, root = group
        assert widgets.closes(widgets.events(client, widgets.send(client, root, {}, kind='comm_close'))) == {slider, output}
        assert not comm(client, slider, change(2))
    directory(client, [])
    choice(client)
    history.append([1, 3, [CHOICE, '-Graphics-']])
    assert protocol.history(client, output=True) == history
    for i, code in enumerate((SINE, CUBIC, CHOICE), 1):
        same = f'With[{{r=Out[{i}]}},HoldComplete[r]===HoldComplete[' + code.replace('\n', ' ') + ']]'
        evaluate(client, same + f' && InString[{i}]===' + json.dumps(code), 3, ['True'])
    assert read(client, '{$ProcessID, $LicenseProcesses, $FrontEnd === Null, ' + headless.NO_QT + '}', 3) == [pid, 1, True, False]
    protocol.execute(client, '{Head[%],$Line,D0`hits,D0`lookups,6*7}', 4, expected=['{Manipulate, 4, 0, 0, 42}'])
    assert protocol.history(client, output=True)[:3] == history
    print('Symbolic Out, InString, initial history, close, same PID, next count and no Qt OK')


if __name__ == '__main__':
    m10.run(__file__, check)
