"""Check saved graphs offline. Add --run for one isolated checkout session."""

import sys
import time
from pathlib import Path

import nbformat

import headless
import live
import protocol
from graphics import NS, parse, pixels
from math_output import HTML, PLAIN, result

GRAPHICS = 'WolframLanguageForJupyter`Graphics`'


def nodes(root, tag):
    return list(root.iter(NS + tag))


def counts(root):
    return (len(nodes(root, 'circle')) + len(nodes(root, 'ellipse')),
            len(nodes(root, 'polyline')), len(nodes(root, 'polygon')))


def points(node):
    return [tuple(map(int, point.split(','))) for point in node.get('points').split()]


def labels(root):
    return [t.text for t in nodes(root, 'text')]


def example(name, data):
    root = parse(data)
    expected = {
        'routes': (4, 0, 5), 'cycle': (6, 6, 0), 'petersen': (10, 15, 0), 'tree': (7, 0, 6),
        'weights': (3, 0, 3), 'return': (2, 0, 2), 'parallel': (2, 0, 3), 'adjacency': (3, 2, 0),
        'costs': (3, 0, 3), 'arrows': (3, 0, 3), 'names': (4, 4, 0), 'pair': (9, 8, 0),
    }
    assert counts(root) == expected[name], (name, counts(root))
    assert pixels(data).getextrema()[0][0] < 200, name
    if name == 'routes':
        assert labels(root) == ['Harbor', 'Park', 'Hill', 'Museum', '4', '7', '3', '5', '4', 'Travel time (minutes)']
        for dot, label in zip(nodes(root, 'circle'), nodes(root, 'text')):
            assert dot.get('cx') == label.get('x') and abs(int(dot.get('cy')) - int(label.get('y'))) < int(dot.get('r'))
    elif name == 'weights':
        assert labels(root)[-3:] == ['1/3', '1/2', '1/6']
    elif name in ('return', 'parallel'):
        paths = [points(p) for p in nodes(root, 'polygon')]
        assert all(len(p) > 20 for p in paths)
        # The middle point of an arrow outline is its tip. Separate lanes,
        # including a loop ending near its source, are not duplicate strokes.
        tips = [p[len(p)//2] for p in paths]
        if name == 'return':
            assert tips[0][0] > 0 > tips[1][0] and labels(root)[-2:] == ['3', '5']
        else:
            assert tips[0][0] < 0 < min(tips[1][0], tips[2][0]) and abs(tips[0][0] - paths[0][0][0]) < 200
        assert min(y for _, y in paths[-1]) > max(y for _, y in paths[-2])
    elif name == 'costs':
        assert sorted(labels(root)[-3:]) == ['1', '2', '5']
    elif name == 'names':
        assert labels(root) == list('1234')


def demo(client=None):
    book = nbformat.read(Path(__file__).with_name('graphs.ipynb'), 4)
    nbformat.validate(book)
    assert book.metadata.kernelspec.name == live.KERNEL and nbformat.reads(nbformat.writes(book), 4) == book
    cells = [c for c in book.cells if c.cell_type == 'code']
    assert len(cells) == len({c.id for c in cells}) == 12
    history = []
    for n, cell in enumerate(cells, 1):
        saved, = cell.outputs
        assert saved.execution_count == cell.execution_count == n and saved.output_type == 'execute_result'
        data = saved.data if client is None else result(client, cell.source, n)[0]
        example(cell.id, data)
        history.append([1, n, [cell.source, data[PLAIN]]])
    if client is not None:
        assert protocol.history(client, output=True) == history
    print('12 graph examples, SVG geometry, labels, rasterization and notebook round trip OK')
    return len(cells)


def drawing(show):
    for code, expected in (
        ('Graph[{1},{}]', (1, 0, 0)), ('Graph[{1,2,3},{}]', (3, 0, 0)),
        ('Graph[Range[4],{1->2,3->4}]', (4, 0, 2)), ('DirectedGraph[CycleGraph[4]]', (4, 0, 8)),
        ('GraphPlot[TreeGraph[{1->2,1->3,2->4}]]', (4, 0, 3)), ('GraphPlot[CycleGraph[5]]', (5, 5, 0)),
        ('GridGraph[{8,16},ImageSize->800]', (128, 232, 0)), ('CompleteGraph[23]', (23, 253, 0)),
        ('Row[{Graphics[Line[{{0,0},{1,1}}]],CycleGraph[4]}]', (4, 5, 0)),
    ):
        assert counts(parse(show(code))) == expected, code
    data = show('Graph[{1->2},VertexStyle->{1->Red,2->Blue},VertexSize->{1->Small,2->Large},'
                'EdgeStyle->Directive[AbsoluteThickness[3],Green],VertexCoordinates->{{0,0},{2,0}},Background->Yellow]')
    root = parse(data)
    start, end = nodes(root, 'circle')
    shaft, = nodes(root, 'polygon')
    assert [n.get('fill') for n in (start, end, shaft)] == ['#ff0000', '#0000ff', '#00ff00']
    a, b, _, tip, _, _, z = points(shaft)
    assert a[1] - z[1] == 30 and a[0] < b[0] < tip[0] and tip[1] == 0
    assert int(start.get('r')) < int(end.get('r'))
    assert 0 < a[0] - int(start.get('cx')) - int(start.get('r')) <= 12
    assert 0 < int(end.get('cx')) - int(end.get('r')) - tip[0] <= 12
    image = pixels(data)
    assert image.getpixel((1, 1)) == (255, 255, 0) and image.getpixel((image.width//2, image.height//2)) == (0, 255, 0)
    root = parse(show('Graph[{1->2},VertexSize->1/4,VertexStyle->RGBColor[1/4,1/3,1/2],'
                      'VertexCoordinates->{{0,0},{1/2,0}},EdgeWeight->{-2/3},EdgeLabels->"EdgeWeight"]'))
    assert labels(root) == ['-2/3'] and {p.get('fill') for p in nodes(root, 'circle')} == {'#405580'}
    root = parse(show('Graph[{1->2},VertexLabels->{1->"A & B",2->"<C>"},PlotLabel->"A & B <C>"]'))
    assert labels(root) == ['A & B', '<C>', 'A & B <C>']
    root = parse(show('Graph[{1<->2,2<->3},EdgeStyle->{(2<->1)->Red},EdgeLabels->{(3<->2)->"label"}]'))
    assert labels(root) == ['label'] and nodes(root, 'polyline')[0].get('stroke') == '#ff0000'
    # The stored directed and undirected arrays are not in EdgeList order.
    root = parse(show('Graph[{1<->2,2->3,3<->4,3->1},VertexCoordinates->{{0,0},{1,0},{1,1},{0,1}},'
                      'EdgeWeight->{1,2,3,4},EdgeLabels->"EdgeWeight"]'))
    assert counts(root) == (4, 2, 2) and labels(root) == list('1234')
    bottom, right, top, diagonal = [(int(t.get('x')), int(t.get('y'))) for t in nodes(root, 'text')]
    assert bottom[1] > 1000 and right[0] > 1000 and top[1] < -1000 and max(map(abs, diagonal)) < 500
    print('Explicit coordinates, arrow setbacks, colors, exact fractions, sparse graphs and mixed edge order OK')


def limits(show, reject):
    for expr in ('Graph[{},{}]', 'CycleGraph[129]', 'CompleteGraph[24]', 'Graph[{DirectedEdge[1,2,99]}]',
                 'Graph[{1->2},ImageSize->1025]', 'Graph[{1->2},VertexCoordinates->{{0,0},{0,0}}]',
                 'Graph[{1->2},VertexSize->Scaled[.1]]', 'Graph[{1->2},EdgeLabels->"EdgeWeight"]',
                 'Graph[{1->2},VertexLabels->{1->StringRepeat["x",33]}]', 'Graph[{1->1,1->1,1->1}]',
                 'Graph[{1->2,1->2},EdgeLabels->{(1->2)->"ambiguous"}]', 'Graph[{1->2,2->1,1->2,2->1}]',
                 'Row[{CycleGraph[3],Graph[{1->2},VertexShapeFunction->(Disk[#]&)]}]'):
        reject(expr)
    # Two vertices and two 17-point arcs use the last 36 coordinates.
    row = ('Row[{Graphics[Line[Table[{j,Mod[j,2]},{j,%d}]],ImageSize->{80,40},AspectRatio->Full],'
           'Graph[{1->2,2->1}]}]')
    assert counts(parse(show(row % 9964))) == (2, 1, 2)
    reject(row % 9965)
    print('Unsupported options, ambiguous edges, whole-layout fallback and aggregate coordinate limits OK')


def safety(probe, show, reject):
    probe('hits=0; g=Graph[{a->b,b->c},VertexLabels->"Name"];a:=(hits++;42);a;hits', ['1'])
    probe('hits=0;')
    reject('g')
    reject('Clear[a];a/:HoldPattern[Context[a]]:=(hits++;"Global`");g')
    reject('ClearAll[a];Format[a]:=(hits++;"bad");g')
    reject('ClearAll[a];g=Graph[{1->2},VertexLabels->{1->late}];late:=(hits++;99);g')
    for option in ('VertexShapeFunction->((hits++;Disk[#])&)', 'EdgeShapeFunction->((hits++;Arrow[#])&)',
                   'VertexLabels:>(hits++;"Name")', 'GraphLayout->((hits++;{{0,0},{1,1}})&)'):
        reject('Graph[{1->2},' + option + ']')
    for function, option in (('Graph', 'VertexShapeFunction'), ('BinarySerialize', 'Method')):
        reject(f'g=CycleGraph[4];SetOptions[{function},{option}:>(hits++;Automatic)];g')
        parse(show(f'SetOptions[{function},{option}->Automatic];g'))
    for call in ('layoutNode[HoldComplete[Graph[{Integer[hits++]},{}]]]', 'graphName[HoldComplete[String[hits++]]]',
                 'graphOption[HoldComplete[Rational[Integer[hits++],2]]]', 'graphOption[HoldComplete[Rational[1,0]]]',
                 'graphValue[' + GRAPHICS + 'graphOption[HoldComplete[Rational[hits++,2]]]]',
                 'graphColor[HoldComplete[RGBColor[Real[hits++],0,0]]]', 'graphRadius[HoldComplete[Integer[hits++]]]'):
        probe('Catch[' + GRAPHICS + call + ',' + GRAPHICS + 'unsupported]===$Failed', ['True'])
    probe('hits', ['0'])
    probe('g=Graph[{1->2,1->3,2->4},GraphLayout->"SpringEmbedding"];SeedRandom[42];before=$RandomState;')
    parse(show('g'))
    probe('before===$RandomState', ['True'])
    print('Changed definitions, format hooks, delayed defaults, forged operands and random state OK')


def interrupt(manager, client, count, probe, show, reject):
    # A test-only sentinel stalls conversion, not graph construction.
    probe('entered=0;' + GRAPHICS + 'graphWidth[HoldComplete[777]]:=(entered++;Pause[4];777);'
          'slow=CycleGraph[4,ImageSize->777];')
    protocol.execute(client, 'slow', count, silent=True, user_expressions={'slow': 'slow'})
    probe('entered', ['0'])
    reject('slow')
    parent = client.execute('slow', allow_stdin=False, store_history=False)
    _, results, streams = protocol.execution(client, parent, 'slow', count, error='KeyboardInterrupt',
                                             on_input=lambda: (time.sleep(0.1), manager.interrupt_kernel()))
    assert not results and not streams
    probe('entered', ['2'])
    assert counts(parse(show('CycleGraph[5]'))) == (5, 5, 0)
    print('Silent conversion skipped, deadline, interrupt and recovery OK')


def check(manager, client, isolated):
    import m10

    assert isolated
    protocol.request(client, client.kernel_info(), 'kernel_info')
    m10.evaluate(client, headless.SANDBOX, 0, ['{False, False, Null}'])
    pid, licenses = protocol.read(client, '{$ProcessID,$LicenseProcesses}')
    assert licenses == 1 and list(live.running_kernels()) == [pid]
    count = demo(client) + 1
    code = 'graphLine=$Line; builds=0; saved=Graph[(builds++;{1->2}),VertexCoordinates->{{0,0},{1,0}}]'
    data, expressions = result(client, code, count, user_expressions={'copy': 'saved'})
    parse(data)
    assert expressions['copy'] == {'status': 'ok', 'metadata': {}, 'data': data}
    reply, _, _ = protocol.execute(client, 'hidden=saved', count, silent=True, user_expressions={'last': '%'})
    assert reply['user_expressions']['last']['data'] == {PLAIN: data[PLAIN]}
    prior = protocol.history(client, output=True)
    assert prior[-1] == [1, count, [code, data[PLAIN]]]

    def probe(source, expected=()):
        m10.evaluate(client, source, count, expected)

    def show(source):
        return result(client, source, count, store_history=False)[0]

    def reject(source):
        value = show(source)
        assert set(value) == {PLAIN, HTML} and value[PLAIN].strip() and value[HTML], (source, value.keys())

    probe('saved;')
    probe('{Head[%],Out[graphLine]===saved,VertexCount[hidden],builds}', ['{Graph, True, 2, 1}'])
    drawing(show)
    limits(show, reject)
    safety(probe, show, reject)
    interrupt(manager, client, count, probe, show, reject)
    assert protocol.history(client, output=True) == prior
    state = protocol.read(client, '{$ProcessID,$LicenseProcesses,$FrontEnd===Null,' + headless.NO_QT + '}', count)
    assert state == [pid, 1, True, False], state
    protocol.execute(client, '6*7', count+1, expected=['42'])
    print('Symbolic Out, history, one headless Engine, no Qt and next stored execution OK')


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Enable assertions.')
    if len(sys.argv) == 1:
        demo()
    else:
        import m10
        m10.run(__file__, check)
