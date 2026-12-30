"""Opt-in automatic math checks. Run with one free Engine license:

    python3 -B tests/math_output.py --run --checkout
    python3 -B tests/math_output.py --run --headless
"""

import argparse
import json
import re
import sys
import tempfile
from pathlib import Path

from jupyter_client.manager import KernelManager

import headless
import live
import protocol

PLAIN = 'text/plain'
LATEX = 'text/latex'
HTML = 'text/html'
FRACTION = r'\\(?:[dt]?frac|over)'
MATRIX = r'matrix|array'

# Look for the evaluated operands in both representations, and structure in TeX.
# OutputForm can stack fractions and exponents across several lines.
MATH = [
    ('1/3', ('1', '3'), FRACTION),
    ('1/2 + 1/3', ('5', '6'), FRACTION),
    ('x/(1 + x^2)', ('x', '1', '2'), FRACTION, r'\^'),
    ('x + y', ('x', '+', 'y')),
    ('Sum[k, {k, 1, n}]', ('n', '+', '2')),
    ('(x + y)^3', ('x', 'y', '3'), r'\^'),
    ('Sqrt[1 + x^2]', ('1', 'x', '2'), r'\\sqrt'),
    ('Integrate[1/(1+x^2),x]', ('tan', 'x')),
    ('{{1, 2}, {3, 4}}', ('1', '2', '3', '4'), MATRIX, '&', r'\\\\'),
    ('{{a, b}, {c, d}}', ('a', 'b', 'c', 'd'), MATRIX, '&', r'\\\\'),
    ('x^2 + y^2 == 1', ('x', 'y', '1'), r'(?<!=)=(?!=)', r'\^'),
    ('Piecewise[{{x^2, x < 0}}, 1]', ('x', '2', '0', '1'), r'cases|array'),
    ('D[Sin[x], x]', ('cos', 'x')),
    ('D[f[x], x]', ('f', 'x'), r"'|′|\\prime|\\(?:[dt]?frac|partial)"),
    ('TeXForm[t^2]', ('t', '2'), r'\^'),
    ('TeXForm[42]', ('42',)),
]

NORMAL = [
    ('6 * 7', '42'),
    ('1.25', '1.25'),
    ('"hello"', 'hello'),
    ('""', ''),
    ('"α<&>\\né"', 'α<&>\né'),
    ('"x^2 + 1/3"', 'x^2 + 1/3'),
    ('Hold[1 + 2]', 'Hold[1 + 2]'),
    ('{1, 2, 3}', '{1, 2, 3}'),
    ('{x, y, z}', '{x, y, z}'),
]


def result(client, code, count, **options):
    parent = client.execute(code, allow_stdin=False, **options)
    reply, events = protocol.receive(client, parent, 'execute')
    assert reply['status'] == 'ok' and reply['execution_count'] == count, (code, reply)
    # In particular, no second display or stream from formatting or user_expressions.
    assert [kind for kind, _ in events] == ['execute_input', 'execute_result'], (code, events)
    assert events[0][1] == {'code': code, 'execution_count': count}, events[0]
    output = events[1][1]
    assert output['execution_count'] == count and output['metadata'] == {}, output
    return output['data'], reply['user_expressions']


def check_math(code, data, tokens, *patterns):
    assert set(data) == {PLAIN, LATEX}, (code, data)
    plain, tex = data[PLAIN], data[LATEX]
    assert isinstance(plain, str) and plain.strip() and '$$' not in plain, (code, plain)
    assert isinstance(tex, str) and tex.startswith('$$') and tex.endswith('$$'), (code, tex)
    body = tex[2:-2].strip()
    assert body and '$' not in body, (code, tex)
    for token in tokens:
        assert token in plain.lower() and token in body.lower(), (code, token, data)
    for pattern in patterns:
        assert re.search(pattern, body, re.IGNORECASE), (code, pattern, tex)


# Token presence cannot detect reversed fractions, a matrix transpose or
# a change of mathematical meaning caused by missing grouping.
EXACT = {
    '1/3': r'\frac{1}{3}',
    'x/(1 + x^2)': r'\frac{x}{1 + x^{2}}',
    'Integrate[1/(1+x^2),x]': r'\arctan(x)',
    '{{1, 2}, {3, 4}}': r'\begin{pmatrix}1 & 2 \\ 3 & 4\end{pmatrix}',
    '{x+y==1,x-y==2}': r'\begin{aligned}x + y &= 1 \\ x - y &= 2\end{aligned}',
    'Factorial[Factorial[n]]': r'\left(n!\right)!',
    'x^(1/3)': r'x^{\frac{1}{3}}',
    'Surd[x,3]': r'\sqrt[3]{x}',
    'e == E': r'e = \mathrm{e}',
    'γ == EulerGamma': r'\gamma = \mathrm{EulerGamma}',
    'I == i': r'\mathrm{i} = i',
    'Inactive[D][x^3,x]^2': r'\left(\frac{\mathrm{d}}{\mathrm{d}x}\left(x^{3}\right)\right)^{2}',
    'N[{{10^15,10^15+1}}]': r'\begin{pmatrix}1000000000000000.0 & 1000000000000001.0\end{pmatrix}',
    '{{0.0,0.5,-0.02,0}}': r'\begin{pmatrix}0.0 & 0.5 & -0.02 & 0\end{pmatrix}',
    '1.0/(1+x)': r'\frac{1.0}{1 + x}',
    '(-1+x)/2': r'\frac{-1 + x}{2}',
    'ArcTan[x,y]': r'\mathrm{atan2}(y, x)',
    'D[f[x,y],x,y]': r'f^{(1,1)}(x, y)',
    'p[1,2]': 'p(1, 2)',
    'Infinity': r'\infty',
    '1.25-2.5 I': r'1.25 - 2.5\,\mathrm{i}',
    '(1+I)^x': r'\left(1 + \mathrm{i}\right)^{x}',
    '(-I/3)^x': r'\left(-\frac{1}{3}\,\mathrm{i}\right)^{x}',
    'Conjugate[z] + Re[z] - I Im[z]': r'\overline{z} - \mathrm{i} \cdot \mathrm{Im}(z) + \mathrm{Re}(z)',
    'Subscript[x,1] + Subscript[x,2]': 'x_{1} + x_{2}',
    'Superscript[x,n]': 'x^{n}',
    'Factorial2[Factorial[n]]': r'\left(n!\right)!!',
    'Factorial[Factorial2[n]]': r'\left(n!!\right)!',
    'Inactive[Det][{{a,b},{c,d}}]^2': r'\left(\det \begin{pmatrix}a & b \\ c & d\end{pmatrix}\right)^{2}',
    'Inactive[Norm][{x,y,z}]': r'\left\Vert(x, y, z)\right\Vert',
    'Solve[{x+y==3,x-y==1},{x,y}]': r'\{\{x \to 2, y \to 1\}\}',
    '{{x->ConditionalExpression[1,z>0]}}': r'\{\{x \to \left(1 \quad \mathrm{if}\; z > 0\right)\}\}',
    'Element[x, Integers] && (x < 0 || x > 2)': r'x \in \mathbb{Z} \wedge \left(x < 0 \vee x > 2\right)',
    'Series[Sin[x],{x,0,0}]': r'\mathcal{O}\left(x\right)',
    'Series[Sin[x]/x,{x,0,4}]': r'1 - \frac{x^{2}}{6} + \frac{x^{4}}{120} + \mathcal{O}\left(x^{5}\right)',
    'Inactive[Limit][f[t], t -> 0]': r'\lim_{t \to 0} f(t)',
    'Inactive[Limit][f[t], t -> -2, Direction -> 1]': r'\lim_{t \to \left(-2\right)^{-}} f(t)',
    'Inactive[Sum][i j,{i,1,n},{j,1,i}]': r'\sum_{i = 1}^{n} \sum_{j = 1}^{i} i \cdot j',
    'Inactive[Product][i j,{i,1,n}]': r'\prod_{i = 1}^{n} \left(i \cdot j\right)',
    'BesselJ[n,x]': 'J_{n}(x)',
    'HermiteH[n,x]': 'H_{n}(x)',
    'LegendreP[n,x]': 'P_{n}(x)',
    'EllipticK[x]': r'\mathrm{EllipticK}(x)',
    'Hypergeometric2F1[a,b,c,x]': '{}_{2}F_{1}(a, b, c, x)',
    'Gamma[a,x]': r'\Gamma(a, x)',
}


def check_boundaries(client, count):
    for code, expected in EXACT.items():
        data, _ = result(client, code, count, store_history=False)
        assert data.get(LATEX) == '$$' + expected + '$$', (code, data)
    for code in ('pt[1,2]', '{{1,2},{3}}', 'IdentityMatrix[11]', '10^101 + x',
                 'Nest[Sin, x, 26]', 'Table[k^2, {k,520}]', 'HoldComplete[1/3]',
                 'MatrixForm[Range[11]]', 'Inactive[Det][{{x,y}}]', 'Superscript[x,2] != x^2',
                 '{x->1}', '{{x->1},{y->2}}', '{{x->1,x->2}}', '{{x->1},{x->2,y->1}}',
                 '{{"x"->1}}', '{{x->1},{x->Hold[2]}}', 'Table[{x->i},{i,13}]', 'C[100]',
                 'Series[1/(1-x),{x,0,17}]', 'Series[Sqrt[x] Exp[x],{x,0,3}]',
                 'Inactive[Limit][f[t],t->Infinity,Direction->-1]', 'Inactive[Limit][f[t],t->0,Direction->I]',
                 'Inactive[Sum][1,{i,1,n},{j,1,i},{k,1,j},{l,1,k},{m,1,l}]',
                 'Inactive[Integrate][1,{i,0,n},{i,0,j}]', 'Inactive[D][f[x],{x,99},y]'):
        data, _ = result(client, code, count, store_history=False)
        assert set(data) == {PLAIN, HTML}, (code, data.keys())
    protocol.execute(client, 'm9Formats = 0; Format[m9Custom,OutputForm] := (m9Formats++; "custom");',
                     count, store_history=False)
    custom, _ = result(client, 'm9Custom', count, store_history=False)
    check_normal('m9Custom', custom, 'custom')
    protocol.execute(client, 'm9Formats', count, store_history=False, expected=['1'])
    # Unlike explicit TeXForm, the output setting uses the HTML fallback.
    data, _ = result(client, 'SetOptions[$Output, FormatType -> TeXForm]; 42', count, store_history=False)
    protocol.execute(client, 'SetOptions[$Output, FormatType -> OutputForm];', count, store_history=False)
    assert data == {PLAIN: '42', HTML: entities('$$42$$')}, data
    print(f'{len(EXACT)} exact formatting cases, bounds, fallback and single OutputForm pass OK')


def check_held(client, count):
    # Inspect the held pass directly: ordinary output may itself use Format rules.
    bundle = 'WolframLanguageForJupyter`Private`Math`bundle'
    setup = ('m17Hits=0; m17Late:=(m17Hits++;1); '
             'q/:HoldPattern[Context[q]]:=(m17Hits++;"Global`"); '
             'r/:HoldPattern[FormatValues[r]]:=(m17Hits++;{}); '
             'Format[m17Custom]:=(m17Hits++;"unexpected"); '
             'm17Box/:MakeBoxes[m17Box,TraditionalForm]:=(m17Hits++;"unexpected"); '
             'SetOptions[Limit,Direction:>(m17Hits++;1)];')
    protocol.execute(client, setup, count, store_history=False)
    for term in ('Complex[m17Hits++,1]', 'C[Integer[m17Hits++]]', '{{x:>m17Hits++}}', '{{x->m17Late}}',
                 '{{q->2}}', '{{r->2}}', 'Element[m17Custom,Integers]', 'Conjugate[m17Box]',
                 'Subscript[Symbol[m17Hits++],1]',
                 'SeriesData[x,0,{1,m17Hits++},0,2,1]', 'SeriesData[x,Symbol[m17Hits++],{},0,0,1]',
                 'Inactive[D][f[x],{x,Integer[m17Hits++]}]', 'Inactive[Limit][f[t],t->0]',
                 'Inactive[Product][f[t],{t,0,m17Hits++}]'):
        protocol.execute(client, f'{bundle}[HoldComplete[{term}]] === <||>', count,
                         store_history=False, expected=['True'])
    protocol.execute(client, 'SetOptions[Limit,Direction->Reals];m17Hits', count,
                     store_history=False, expected=['0'])
    print('Held operands, changed limit defaults and formatting hooks stayed inert')


def check_demo(client, count):
    book = json.loads(Path(__file__).with_name('math-m17.ipynb').read_text(encoding='utf-8'))
    codes = [cell for cell in book['cells'] if cell['cell_type'] == 'code']
    assert len(codes) == 18 and book['metadata']['kernelspec']['name'] == live.KERNEL
    for n, cell in enumerate(codes, 1):
        saved, = cell['outputs']
        assert saved['output_type'] == 'execute_result' and saved['execution_count'] == cell['execution_count'] == n
        data, _ = result(client, ''.join(cell['source']), count, store_history=False)
        expected = HTML if cell['id'] in ('ordinary', 'eigenvalues') else LATEX
        assert set(data) == {PLAIN, expected} and data == {k: ''.join(v) for k, v in saved['data'].items()}, cell['id']
    print('All 18 saved mathematical results reproduced without rewriting the notebook')


def entities(text):
    return ''.join(f'&#{ord(char)};' for char in text)


def check_normal(code, data, expected):
    assert set(data) == {PLAIN, HTML}, (code, data)
    assert data[PLAIN].strip() == expected, (code, data[PLAIN])
    style = entities('font-family: "Courier New",Courier,monospace;')
    assert data[HTML] == f'<pre style="{style}">{entities(data[PLAIN])}</pre>', (code, data)


def check_history(client):
    setup = 'm9Hits = 0; m9Term := (m9Hits++; 1 + x^2);'
    protocol.execute(client, setup, 0, store_history=False)
    expressions = {'fraction': '1/3', 'hits': 'm9Hits'}
    stored, values = result(client, 'm9Term', 1, user_expressions=expressions)
    check_math('m9Term', stored, ('1', '+', 'x', '2'), r'\^')
    assert values.keys() == expressions.keys(), values
    for value in values.values():
        assert value['status'] == 'ok' and value['metadata'] == {}, value
    fraction = values['fraction']['data']
    check_math('fraction', fraction, ('1', '3'), FRACTION)
    check_normal('hits', values['hits']['data'], '1')

    reply, _, _ = protocol.execute(client, 'm9Hidden = 1/3', 1, silent=True,
                                   user_expressions={'fraction': 'm9Hidden', 'stored': '%'})
    for name, data in [('fraction', fraction), ('stored', stored)]:
        value = reply['user_expressions'][name]
        assert value['status'] == 'ok' and value['data'] == {PLAIN: data[PLAIN]}, value

    protocol.execute(client, 'm9Term;', 1, store_history=False)
    held, _ = result(client, 'HoldComplete[m9Hits++; x^2]', 1, store_history=False)
    assert set(held) == {PLAIN, HTML} and 'm9Hits' in held[PLAIN], held
    # Automatic typesetting must not run a user-supplied TraditionalForm formatter.
    hook = 'm9Trap /: MakeBoxes[m9Trap, TraditionalForm] := (m9Hits++; "unexpected");'
    protocol.execute(client, hook, 1, store_history=False)
    result(client, '1 + m9Trap^2', 1, store_history=False)
    probe = ('{m9Hits, m9Hidden === 1/3, % === 1 + x^2, Out[1] === %, '
             'InString[1] === "m9Term", $Line}')
    protocol.execute(client, probe, 1, store_history=False, expected=['{2, True, True, True, True, 2}'])
    rows = protocol.history(client, output=True)
    assert rows == [[1, 1, ['m9Term', stored[PLAIN]]]], rows
    print('Plain history, symbolic Out, silent execution, user expressions and side effects OK')


def check(client, isolated):
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    assert info['implementation'] == 'Lysithea' and info['implementation_version'] == live.VERSION, info
    if isolated:
        protocol.execute(client, headless.SANDBOX, 0, store_history=False, expected=['{False, False, Null}'])
    check_history(client)
    count = 1
    for code, tokens, *patterns in MATH:
        count += 1
        data, _ = result(client, code, count)
        check_math(code, data, tokens, *patterns)
    for code, expected in NORMAL:
        count += 1
        data, _ = result(client, code, count)
        check_normal(code, data, expected)
    check_demo(client, count)
    check_boundaries(client, count)
    check_held(client, count)
    protocol.execute(client, '{$FrontEnd === Null, $LicenseProcesses}', count, store_history=False,
                     expected=['{True, 1}'])
    if sys.platform == 'linux':
        protocol.execute(client, headless.NO_QT, count, store_history=False, expected=['False'])
    print(f'Lysithea {live.VERSION}: {len(MATH)} math and {len(NORMAL)} ordinary outputs, no front end OK')


def run(checkout, isolated):
    if list(live.running_kernels()):
        raise SystemExit('Close other Wolfram kernels before running the math checks.')
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        if checkout:
            live.stage(None, root)
        manager = KernelManager(kernel_name=live.KERNEL, connection_file=str(root / 'connection.json'))
        if checkout:
            spec = manager.kernel_spec
            assert spec is not None and Path(spec.resource_dir) == root / 'usr/share/jupyter/kernels' / live.KERNEL
        manager.start_kernel(cwd=tmp)
        try:
            client = manager.client()
            try:
                client.start_channels()
                client.wait_for_ready(timeout=25)
                check(client, isolated)
            finally:
                client.stop_channels()
        finally:
            manager.shutdown_kernel()
        assert not Path(manager.connection_file).exists()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--run', action='store_true', required=True, help='use one licensed kernel')
    parser.add_argument('--checkout', action='store_true', help='stage the checkout with temporary native binaries')
    parser.add_argument('--headless', action='store_true', help='test the checkout with Player, Qt and display hidden')
    parser.add_argument('--isolated-peer', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if not __debug__:
        raise SystemExit('Math checks require Python assertions; disable optimization.')
    if args.headless:
        command = [sys.executable, '-B', '/tmp/lysithea/tests/math_output.py', '--run', '--isolated-peer']
        completed = headless.run(command, checkout=True)
        print(completed.stdout, end='')
        completed.check_returncode()
    else:
        run(args.checkout, args.isolated_peer)
