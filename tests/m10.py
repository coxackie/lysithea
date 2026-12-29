"""Opt-in M10 checkout tests. Run python3 -B tests/m10.py --run with one free license."""

import argparse
import json
import math
import os
import statistics
import sys
import time
from pathlib import Path
from xml.etree import ElementTree

import headless
import live
import protocol
import widgets
from protocol import read
from widgets import CLICK, LATEX, PLAIN, SVG, assert_fallback, change, comm, directory, display, panel, state

BOOK = json.loads(Path(__file__).with_name('widgets-m10.ipynb').read_text())
EXAMPLES = {c['id']: ''.join(c['source']) for c in BOOK['cells'] if c['cell_type'] == 'code'}


def close(client, models, member):
    messages = widgets.events(client, widgets.send(client, member, {}, kind='comm_close'))
    assert widgets.closes(messages) == set(models) - {member}
    assert not comm(client, next(iter(models)), change(2))
    directory(client, [])


def evaluate(client, code, count, expected=()):
    _, _, streams = protocol.execute(client, code, count, store_history=False, expected=expected)
    assert not streams, streams


def edit(client, slider, n, output):
    updates = comm(client, slider, change(n))
    assert list(updates) == [slider, output] and updates[slider] == {'value': n}, updates.keys()
    assert state(client, output)['outputs'] == updates[output]['outputs']
    return updates[output]


def wave(output, params, scale=None):
    # Calibrate the fixed y axis once on the initial unit wave. Check every
    # plotted vertex, not just whether serialized graphics differ between edits.
    svg = ElementTree.fromstring(display(output, SVG)[SVG])
    line, = svg.findall('.//{*}polyline[@stroke="#0000ff"]')
    points = [tuple(map(int, p.split(','))) for p in line.attrib['points'].split()]
    assert len(points) > 50
    left, right = points[0][0], points[-1][0]
    if scale is None:
        assert params == [1, 1, 0]
        ys = [y for _, y in points]
        scale = ((max(ys) + min(ys)) / 2, (max(ys) - min(ys)) / 2)
    zero, unit = scale
    a, b, c = params
    error = max(abs((zero - y) / unit - a * math.sin(b * math.tau * (x - left) / (right - left) + c))
                for x, y in points)
    assert error < 0.02, (params, error)
    return scale


def check_three(client):
    code = EXAMPLES['wave']
    evaluate(client, 'hits=0; a=77; b:=(hits++;9); c:=(hits++;8); x:=(hits++;7);', 0)
    kinds = ['FloatSlider', 'IntSlider', 'FloatSlider']
    models = panel(client, code, 1, kinds, SVG)
    *sliders, output, root = models
    history = [[1, 1, [code, '-Graphics-']]]
    assert protocol.history(client, output=True) == history
    params: list[float] = [1, 1, 0]
    scale = wave(models[output], params)
    for i, (slider, label, n, invalid) in enumerate(zip(sliders, ['Amplitude', 'Frequency', 'Phase'], [2, 3, 1],
                                                       [0.75, 2.5, 0.1], strict=True)):
        assert models[slider]['description'] == label
        for bad in (invalid, 11, -12, None, True, 'hits++', {'value': 2}):
            assert not comm(client, slider, change(bad))
        params[i] = n
        wave(edit(client, slider, n, output), params, scale)
        assert [state(client, s)['value'] for s in sliders] == params
    final = state(client, output)['outputs']
    samples, sizes = [], []
    for i in range(-10, 11):
        params[2] = i / 4
        start = time.perf_counter()
        updates = comm(client, sliders[2], change(params[2]))
        samples.append(1000 * (time.perf_counter() - start))
        frame = updates[output]
        wave(frame, params, scale)
        sizes.append(len(display(frame, SVG)[SVG].encode()))
    print(f'C1 phase changes n=21, send to idle median/p95 {statistics.median(samples):.2f}/'
          f'{sorted(samples)[19]:.2f} ms, max SVG {max(sizes)} B')
    close(client, models, sliders[2])

    manual = panel(client, code.replace('True', 'None'), 1, [*kinds, 'Button'], SVG, store=False)
    *sliders, button, output, root = manual
    for slider, value in zip(sliders, (2, 3, 1), strict=True):
        assert comm(client, slider, change(value)) == {slider: {'value': value}}
        assert state(client, output) == manual[output]
    assert comm(client, button, CLICK) == {output: {'outputs': final}}
    close(client, manual, root)

    controls = '{a,1,3,1},{b,1,3,1},{c,1,3,1}'
    for body, mime, expected in [('a+10 b+100 c', PLAIN, '321'), ('x==a+b+c', LATEX, 'x == 1 + 2 + 3')]:
        models = panel(client, 'Manipulate[' + body + ',' + controls + ']', 1, ['IntSlider'] * 3, mime, store=False)
        _, second, third, output, root = models
        edit(client, second, 2, output)
        assert display(edit(client, third, 3, output), mime)[PLAIN] == expected
        close(client, models, root)
    for formula in ('b+c', 'a+c', 'a+b'):
        for body in (formula, 'Plot[' + formula + ' x,{x,0,1}]'):
            assert_fallback(client, 'Manipulate[' + body + ',' + controls + ']', 1)
    for last in ('{b,1,3,1}', '{x,1,3,1}', '{c,1,3,hits++}', '{c,1,3,0.000001}', '{c,1,4,2}',
                 '{{c,4},1,3,1}', '{c,1,1000001,1}', '{c,1,3,1},{d,1,3,1}'):
        assert_fallback(client, 'Manipulate[Plot[a Sin[b x+c],{x,0,1}],{a,1,3,1},{b,1,3,1},' + last + ']', 1)
    assert_fallback(client, 'Manipulate[a+b+c+d,' + controls + ',{d,1,3,1}]', 1)
    assert_fallback(client, 'Manipulate[a+b,' + controls.replace('{c,', '{a,') + ']', 1)
    for duplicate in ('a', 'x'):
        assert_fallback(client, 'Manipulate[Plot[a b x,{x,0,1}],' + controls.replace('{c,', '{' + duplicate + ',') + ']', 1)
    directory(client, [])
    assert protocol.history(client, output=True) == history
    evaluate(client, '{Head[%],Head[Out[1]],$Line,a,hits}', 1, ['{Manipulate, Manipulate, 2, 77, 0}'])
    evaluate(client, 'ClearAll[a,b,c,x,hits];', 1)
    print('Three distinct used parameters, bounds, SVG samples, continuous/manual/release and history OK')


BODIES = {
    'D': 'D[Sin[a x], x]', 'Dcos': 'D[Cos[a x], x]', 'Dexp': 'D[Exp[a x], x]',
    'Expand': 'Expand[(x + a)^3]', 'Expand8': 'Expand[(x + a)^8]',
}


def direct(body, spec='{a, -10, 10, 1}'):
    return f'Manipulate[{body}, {spec}]'


def expected(tag, n, tex=False):
    def product(k, term):
        if not term:
            return str(k)
        coefficient = '' if abs(k) == 1 else str(abs(k)) + (r' \cdot ' if tex else ' ')
        return ('-' if k < 0 else '') + coefficient + term

    if tag.startswith('Expand'):
        degree = 8 if tag == 'Expand8' else 3
        terms = []
        for i in range(degree + 1):
            k = math.comb(degree, i) * n ** (degree - i)
            if k:
                power = f'x^{{{i}}}' if tex else f'x^{i}'
                terms.append(product(k, power if i > 1 else 'x' if i else ''))
        return ' + '.join(terms).replace(' + -', ' - ')
    if n == 0:
        return '0'
    if tag == 'Dexp':
        arg = product(n, 'x')
        return product(n, r'\mathrm{e}^{' + arg + '}' if tex else 'Exp[' + arg + ']')
    arg = product(abs(n), 'x')
    fn = 'Cos' if tag == 'D' else 'Sin'
    return product(n if tag == 'D' else -abs(n),
                   '\\' + fn.lower() + '(' + arg + ')' if tex else fn + '[' + arg + ']')


def verify(output, tag, n):
    actual = display(output, LATEX)
    wanted = {PLAIN: expected(tag, n), LATEX: '$$' + expected(tag, n, True) + '$$'}
    assert actual == wanted, (tag, n, actual, wanted)


def measure(client):
    for tag in BODIES:
        rows = read(client, f'M10`measure["{tag}"]', 1)
        assert isinstance(rows, list) and len(rows) == 22, (tag, rows)
        for n, (v, same, leaves, size, payload, times, parity) in zip([3, *range(-10, 11)], rows, strict=True):
            assert n == v and same and leaves <= 128 and size <= 16384 and 0 < payload <= 8192
            assert parity is True, (tag, n, 'automatic/widget LaTeX mismatch')
            assert len(times) == 4 and all(math.isfinite(t) and t >= 0 for t in times)
        cols = list(zip(*(r[5] for r in rows[1:]), strict=True))
        print(tag, 'plan/eval/convert/json us first, grid median, p95:', [round(t) for t in rows[0][5]],
              [round(statistics.median(c)) for c in cols], [round(sorted(c)[19]) for c in cols],
              'max leaves/held B/json B', [max(r[i] for r in rows) for i in (2, 3, 4)])


def load_fixtures(client, count):
    evaluate(client, 'Block[{$ContextPath={"System`"}},Get["/tmp/lysithea/tests/exact-fixtures.wl"];'
             'Get["/tmp/lysithea/tests/m10.wl"]]; D0`hits=D0`lookups=0;', count)


def check_exact(client):
    load_fixtures(client, 1)
    measure(client)
    history = protocol.history(client, output=True)
    for count, (tag, body) in enumerate(BODIES.items(), 2):
        code = direct(body)
        if tag in ('D', 'Expand'):
            assert code == EXAMPLES['sin' if tag == 'D' else 'cube']
        models = panel(client, code, count, ['IntSlider'], LATEX)
        slider, output, root = models
        assert [models[slider][k] for k in ('value', 'min', 'max', 'step', 'description')] == [-10, -10, 10, 1, 'a']
        history.append([1, count, [code, expected(tag, -10)]])
        verify(models[output], tag, -10)
        if tag == 'D':
            evaluate(client, 'M10`traps[];', count)
            assert read(client, '{D0`positive[],M10`positive[]}', count) == [[7, 1], [2, 3]]
        for bad in (-11, 11, 3.0, 1.5, True, '3', None, [3], {'value': 3}, 'D0`hits++'):
            assert not comm(client, slider, change(bad)), (bad, tag)
        for n in range(-9, 11):
            if tag == 'D' and n == 0:
                assert read(client, 'M10`status[]', count) == [True, 0, 0]
                evaluate(client, 'M10`change[];', count)
            verify(edit(client, slider, n, output), tag, n)
        assert read(client, 'M10`status[]', count) == [True, 0, 0]
        assert protocol.history(client, output=True) == history
        close(client, models, root)
    print('105 direct exact outputs match ordinary Engine and independent plain/LaTeX; changed globals inert')
    # Also exercise first integration in a session where all probes are already active.
    models = panel(client, EXAMPLES['integral'], 6, ['IntSlider'], LATEX, store=False)
    slider, output, root = models
    assert display(edit(client, slider, 3, output), LATEX) == {
        PLAIN: '-Cos[3 x]/3', LATEX: r'$$-\frac{\cos(3 \cdot x)}{3}$$'}
    assert read(client, 'M10`status[]', 6) == [True, 0, 0]
    close(client, models, root)


def rejections(client, count):
    bodies = [
        'D[Evaluate[D0`hits++],x]', 'D[(D0`hits++;a),x]', 'D[delayed,x]', 'D[x[a],x]',
        'D[Sin[a x],a]', 'D[Sin[a x],{x,1}]', 'D[Sin[x a],x]', 'D[Sin[other`a x],x]',
        'D[Sin[a x],x,NonConstants:>(D0`hits++;{})]', 'D[Sin[a x],x,##2]',
        'D[Sin[a x],x]/;(D0`hits++;True)', 'D[Sin[a x],x] + 1', 'D[Sin[a x],x] // TraditionalForm',
        'D[Sin[a x],x] := D0`hits++', 'D[Sin[a x],x,Sequence[D0`hits++]]',
        'D[Tan[a x],x]', 'D[Sin[a x],Symbol[D0`hits++]]', 'Expand[(x+a)^Integer[D0`hits++]]',
        'Expand[(x+a)^4]', 'Expand[(x+a)^9]', 'Expand[(x+a)^(8^8)]', 'Expand[(((x+a)^8)^8)^8]',
        'Expand[(x+a)^3,Modulus->(D0`hits++;2)]', 'Integrate[Sin[a x],x]', 'Simplify[Sin[a x]]',
        'Column[{D[Sin[a x],x],Plot[Sin[a x],{x,0,1}]}]',
        'D[' + 'Sin[' * 22 + 'a x' + ']' * 22 + ',x]', 'Expand[' + '+'.join(['a'] * 140) + ']',
        'D["' + 'a' * 17000 + '",x]',
    ]
    specs = [
        '{a,1,10}', '{a,1,10,1.}', '{a,1.,10,1}', '{a,1,10.,1}', '{a,1/2,10,1}', '{a,1,11,1}',
        '{a,-11,1,1}', '{a,1,1,1}', '{a,1,9,2}', '{{a,2},1,10,1}', '{{a,2,"a"},1,10,1}',
        '{x,1,10,1}', '{other`a,1,10,1}', '{a,1,10,1},{b,1,10,1}', '{a,1,10,1},ContinuousAction->False',
        '{a,1,10,1},Initialization:>D0`hits++', '{a,Integer[D0`hits++],10,1}', '{a,1,delayed,1}',
        '{Symbol[D0`hits++],1,10,1}', '{a,1,10,1},ContinuousAction->None', '{a,1,10,1},ContinuousAction->True',
    ]
    denied = [direct(body) for body in bodies] + [direct(BODIES['D'], spec) for spec in specs]
    for code in denied:
        assert_fallback(client, code, count)
    ok = EXAMPLES['sin']
    evaluate(client, ok + ';', count)
    protocol.execute(client, ok, count, silent=True, user_expressions={'denied': denied[0]})
    reply, _, _ = protocol.execute(client, '42', count, store_history=False, expected=['42'],
                                   user_expressions={'valid': ok, 'denied': denied[0]})
    for expr in reply['user_expressions'].values():
        assert set(expr['data']) == {PLAIN, 'text/html'}
    evaluate(client, 'Out[2]', count, ['Manipulate[...]'])
    # Changing Manipulate itself must stop recognition before native evaluation.
    evaluate(client, 'savedInit=Options[Manipulate,Initialization];'
             'SetOptions[Manipulate,Initialization:>(D0`hits++;Null)];', count)
    assert_fallback(client, ok, count)
    assert_fallback(client, 'Manipulate[p^2,{p,1,3,1}]', count)
    evaluate(client, 'SetOptions[Manipulate,savedInit];', count)
    evaluate(client, 'WolframLanguageForJupyter`Private`Math`bundle['
             'HoldComplete[3 WolframLanguageForJupyter`Private`exactX]]===<||>', count, ['True'])
    directory(client, [])
    assert read(client, 'M10`status[]', count) == [True, 0, 0]
    print(f'{len(denied)} denied exact variants, silent, suppressed, user expressions and replay OK')


def failures(manager, client, count):
    code = direct(BODIES['D'], '{a,1,10,1}')
    models = panel(client, code, count, ['IntSlider'], LATEX, store=False)
    slider, output, root = models
    assert not comm(client, slider, change(0))
    verify(state(client, output), 'D', 1)

    def fail(n, interrupt=False):
        updates = comm(client, slider, change(n), interrupt=manager.interrupt_kernel if interrupt else None)
        assert list(updates) == [slider, output] and updates[slider] == {'value': n}
        error, = updates[output]['outputs']
        assert error['output_type'] == 'error', error
        assert error['ename'] == ('KeyboardInterrupt' if interrupt else 'EvaluationError'), error
        assert state(client, output)['outputs'] == [error]

    private = 'WolframLanguageForJupyter`Private`exactX'
    drift = [
        ('SetOptions[D,NonConstants:>(D0`hits++;{})];', 'SetOptions[D,NonConstants->{}];'),
        ('SetOptions[Expand,Modulus->lateDefault]; lateDefault:=(D0`hits++;7);',
         'Clear[lateDefault]; SetOptions[Expand,Modulus->0];'),
        ('SetOptions[Simplify,ComplexityFunction:>(D0`hits++;Automatic)];',
         'SetOptions[Simplify,ComplexityFunction->Automatic];'),
        ('SetOptions[Integrate,Assumptions:>(D0`hits++;True)];', 'SetOptions[Integrate,Assumptions:>$Assumptions];'),
        ('assumptionHits=0; $Assumptions:=(assumptionHits++;assumptionTest>0);', '$Assumptions=True;'),
        (private + ':=(D0`hits++;8);', 'ClearAll[' + private + '];'),
        (private + '[t_]:=(D0`hits++;t);', 'ClearAll[' + private + '];'),
        (private + '/:HoldPattern[Sin[' + private + ']]:=(D0`hits++;1);', 'ClearAll[' + private + '];'),
    ]
    for setup, restore in drift:
        evaluate(client, setup, count)
        assert_fallback(client, code, count)
        fail(2)
        evaluate(client, restore, count)
        if 'assumptionHits' in setup:
            evaluate(client, 'assumptionHits', count, ['1'])  # The assignment itself reads it once.
        verify(edit(client, slider, 3, output), 'D', 3)
        assert read(client, 'M10`status[]', count) == [True, 0, 0], setup
    evaluate(client, 'M10`faults[];', count)
    for n in (4, 5, 6, 7):
        start = time.perf_counter()
        fail(n, n == 7)
        elapsed = time.perf_counter() - start
        print(('wrong result', 'message', 'time budget', 'interrupt')[n-4], f'error and readback {elapsed:.3f}s')
        verify(edit(client, slider, 3, output), 'D', 3)
        assert read(client, 'M10`status[]', count) == [True, 0, 0]
    close(client, models, root)
    print('Eight environment changes rejected on creation and comm; callback failures recovered in place')


def check(manager, client, isolated):
    spec = manager.kernel_spec
    assert isolated and Path(spec.resource_dir) == Path(os.environ['JUPYTER_PATH']) / 'kernels' / live.KERNEL
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    print('Lysithea', info['implementation_version'], 'Engine', info['language_info']['version'])
    evaluate(client, headless.SANDBOX, 0, ['{False, False, Null}'])
    pid, licenses = read(client, '{$ProcessID, $LicenseProcesses}')
    assert licenses == 1 and list(live.running_kernels()) == [pid]
    check_three(client)
    check_exact(client)
    history = protocol.history(client, output=True)
    rejections(client, 6)
    failures(manager, client, 6)
    assert protocol.history(client, output=True) == history
    assert read(client, '{$ProcessID, $LicenseProcesses, $FrontEnd === Null, ' + headless.NO_QT + '}', 6) == [pid, 1, True, False]
    code = EXAMPLES['sin']
    protocol.execute(client, '{Head[%],With[{r=Out[2]},HoldComplete[r]===HoldComplete[' + code + ']],'
                     'InString[2]==="' + code + '",$Line,D0`hits,D0`lookups,6*7}', 7,
                     expected=['{Manipulate, True, True, 7, 0, 0, 42}'])
    assert protocol.history(client, output=True)[:6] == history
    print('Same licensed PID, symbolic Out, unchanged initial history, next stored execution and no Qt OK')


def run(script, suite):
    peer = Path('/tmp/lysithea/tests') / Path(script).name
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('--run', required=True, action='store_true', help='use one licensed kernel')
    parser.add_argument('--isolated-peer', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not __debug__:
        parser.error('Enable assertions.')
    if args.isolated_peer:
        assert Path(script).resolve() == peer
        widgets.run(True, suite)
    else:
        r = headless.run([sys.executable, '-B', str(peer), '--run', '--isolated-peer'], checkout=True)
        print(r.stdout, end='')
        r.check_returncode()


if __name__ == '__main__':
    run(__file__, check)
