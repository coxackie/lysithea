"""Validate layouts.ipynb offline. Add --run for one isolated checkout session."""

import sys
import time
from pathlib import Path


import headless
import live
import nbformat
import protocol
from graphics import NS, SVG, parse, pixels
from math_output import HTML, LATEX, PLAIN, result
from PIL import Image, ImageChops

GRAPHICS = 'WolframLanguageForJupyter`Graphics`'
RED, GREEN, BLUE = (255, 0, 0), (0, 255, 0), (0, 0, 255)
BLACK, YELLOW = (0, 0, 0), (255, 255, 0)


def example(name, data):
    root = parse(data)
    labels = [node.text for node in root.iter(NS + 'text')]
    if name == 'calculus':
        assert labels[:6] == ['Signal', 'sin(3 · x)', 'Derivative', '3 · cos(3 · x)',
                              'Antiderivative', '-1/3 · cos(3 · x)']
    elif name == 'scientific-grid':
        assert labels[-3:] == ['3', '2/3', 'sin(3 · π · x)']
        assert len(list(root.iter(NS + 'circle'))) == 2 + 3 + 4
    elif name == 'fields':
        assert labels[:2] == ['Density', 'Contours']
        assert len(list(root.iter(NS + 'image'))) == 1 and len(list(root.iter(NS + 'path'))) >= 2


def demo(client=None):
    book = nbformat.read(Path(__file__).with_name('layouts.ipynb'), 4)
    nbformat.validate(book)
    assert book.metadata.kernelspec.name == live.KERNEL and nbformat.reads(nbformat.writes(book), 4) == book
    cells = [cell for cell in book.cells if cell.cell_type == 'code']
    assert len(cells) == 12 and {'calculus', 'scientific-grid', 'fields'} <= {c.id for c in cells}
    history = []
    for count, cell in enumerate(cells, 1):
        assert cell.source.strip() and len(cell.outputs) == 1, count
        saved, = cell.outputs
        assert saved.output_type == 'execute_result' and saved.execution_count == cell.execution_count == count
        example(cell.id, saved.data)
        if client is not None:
            data, _ = result(client, cell.source, count)
            example(cell.id, data)
            history.append([1, count, [cell.source, data[PLAIN]]])
    if client is not None:
        assert protocol.history(client, output=True) == history
    print('12 layout examples, one SVG and plain result each, notebook round trip OK')
    return len(cells)


def rectangles(image, size, *layers):
    # Independent pixel oracle for solid panels. Boxes are half-open, in screen
    # pixels, not the nested SVG viewports' local tenths of a pixel.
    assert image.size == size, image.size
    expected = Image.new('RGB', size, 'white')
    for color, box in layers:
        expected.paste(color, box)
    mismatch = ImageChops.difference(image, expected).getbbox()
    assert mismatch is None, ('unexpected ink in', mismatch)


def panels(draw):
    # Equal data units give 80 x 40; the explicit aspect gives 40 x 60.
    _, image = draw('Row[{redPanel,bluePanel}]')
    rectangles(image, (120, 60), (RED, (0, 10, 80, 50)), (BLUE, (80, 0, 120, 60)))
    _, image = draw('Column[{redPanel,bluePanel}]')
    rectangles(image, (80, 110), (RED, (0, 0, 80, 40)), (BLUE, (0, 50, 40, 110)))
    _, image = draw('Column[{redPanel,bluePanel},Alignment->Right,Spacings->1/2]')
    rectangles(image, (80, 108), (RED, (0, 0, 80, 40)), (BLUE, (40, 48, 80, 108)))
    grid = 'Grid[{{redPanel,bluePanel},{greenPanel,redPanel}},Spacings->{1,3/4}'
    _, image = draw(grid + ']')
    rectangles(image, (168, 112), (RED, (0, 10, 80, 50)), (BLUE, (108, 0, 148, 60)),
               (GREEN, (20, 72, 60, 112)), (RED, (88, 72, 168, 112)))
    for frame, xs, ys in (('True', [1, 177], [1, 125]), ('All', [1, 89, 177], [1, 73, 125])):
        root, image = draw(grid + ',Frame->' + frame + ',Alignment->Left]')
        assert image.size == (178, 126) and image.getpixel((6, 80)) == GREEN
        lines = list(root.iter(NS + 'polyline'))
        assert all(line.get('stroke') == '#606060' for line in lines)
        expected = [f'{10*x},10 {10*x},1250' for x in xs] + [f'10,{10*y} 1770,{10*y}' for y in ys]
        assert sorted(line.get('points') for line in lines) == sorted(expected)
    _, image = draw('Framed[redPanel,FrameMargins->{{3,7},{5,9}},FrameStyle->Blue,Background->Yellow]')
    rectangles(image, (92, 56), (BLUE, (0, 0, 92, 56)), (YELLOW, (1, 1, 91, 55)), (RED, (4, 10, 84, 50)))
    # The square fits inside a wide image. The overdraw in its neighbour must
    # neither cover the square nor paint the neighbour's own padding.
    _, image = draw('Row[{Graphics[{Green,Rectangle[{0,0},{1,1}]},ImageSize->{80,40},ImagePadding->None],'
                    'Graphics[{Blue,Rectangle[{-1,-1},{2,2}]},PlotRange->{{0,1},{0,1}},'
                    'ImageSize->60,ImagePadding->10,PlotRangeClipping->True]}]')
    rectangles(image, (140, 60), (GREEN, (20, 10, 60, 50)), (BLUE, (90, 10, 130, 50)))
    print('Panel order, alignment, spacing, frames, aspect and local clipping OK')


def labels(draw):
    root, _ = draw('Row[{Style[" </text><script/> & ",Red,Bold,Italic,18],redPanel,Text[Sin[x]^2],1/2,Pi}," | "]')
    runs = list(root.iter(NS + 'text'))
    assert [t.text for t in runs] == [' </text><script/> & ', ' | ', ' | ', 'sin(x)²', ' | ', '1/2', ' | ', 'π']
    assert all(runs[0].get(k) == v for k, v in {'font-size': '180', 'font-style': 'italic',
                                               'font-weight': 'bold', 'fill': '#ff0000'}.items())
    preserved = [g.find(NS + 'text') for g in root.iter(NS + 'g')
                 if g.get('{http://www.w3.org/XML/1998/namespace}space') == 'preserve']
    assert preserved == runs
    root, _ = draw('Grid[{{"panel",redPanel},{x^3,bluePanel}},Frame->All]')
    assert [t.text for t in root.iter(NS + 'text')] == ['panel', 'x³']

    root, image = draw('Labeled[redPanel,{Style["T",Bold,20,Blue],Style["L",Bold,20,Green],'
                       'Style["B",Bold,20,Black],Style["R",Bold,20,Red]},{Top,Left,Bottom,Right}]')
    assert {t.text for t in root.iter(NS + 'text')} == set('TLBR')
    # Same-width glyphs: test the side mapping without depending on a font's exact outlines.
    w, h = image.size
    x, y = (w - 80)//2, (h - 40)//2
    assert x > 0 and y > 0
    rectangles(image.crop((x, y, x+80, y+40)), (80, 40), (RED, (0, 0, 80, 40)))
    for color, box in ((BLUE, (x, 0, w-x, y)), (GREEN, (0, y, x, h-y)),
                       (BLACK, (x, h-y, w-x, h)), (RED, (w-x, y, w, h-y))):
        ink = image.crop(box).getextrema()
        assert all(abs(lo - c) < 64 for (lo, _), c in zip(ink, color, strict=True)), (box, ink)

    root, image = draw('Row[{Legended[redPanel,SwatchLegend[{Blue,Green},{"B","G"}]],bluePanel}]')
    assert image.size == (178, 60) and [t.text for t in root.iter(NS + 'text')] == ['B', 'G']
    assert [image.getpixel(p) for p in ((40, 30), (99, 19), (99, 41), (158, 30))] == [RED, BLUE, GREEN, BLUE]
    root, image = draw('Legended[Row[{redPanel,bluePanel}],LineLegend[{Red,Blue},{"R","B"}]]')
    assert image.size == (192, 60) and [t.text for t in root.iter(NS + 'text')] == ['R', 'B']
    assert [p.get('stroke') for p in root.iter(NS + 'polyline')] == ['#ff0000', '#0000ff']
    print('Literal styled text, mixed math, side labels and inner/outer legends OK')


def insets(draw):
    # A 200 x 120 data viewport at (10,10). The last inset straddles the
    # explicit range. The child must not leak style.
    for clip, top, right in (('True', 10, 210), ('False', 0, 220)):
        _, image = draw('Graphics[{Black,Rectangle[{0,0},{10,6}],Inset[redPanel,{2,5}],'
                        'Rectangle[{1,3},{3,5}],Inset[bluePanel,Scaled[{3/4,2/3}],ImageScaled[{.5,.5}],Scaled[1/10]],'
                        'Inset[redPanel,{10.5,1},Center,2]},ImageSize->220,ImagePadding->10,'
                        'PlotRange->{{0,10},{0,6}},' f'PlotRangeClipping->{clip},'
                        'Prolog->Inset[bluePanel,{5,6}],Epilog->{Green,Rectangle[{7,3},{7.5,4}]}]')
        rectangles(image, (220, 140), (BLUE, (90, top, 130, 40)), (BLACK, (10, 10, 210, 130)),
                   (RED, (10, 10, 90, 50)), (BLACK, (30, 30, 70, 70)), (BLUE, (150, 35, 170, 65)),
                   (RED, (200, 100, right, 120)), (GREEN, (150, 50, 160, 70)))
    root, image = draw('Graphics[Inset[Legended[redPanel,SwatchLegend[{Blue},{"B"}]],Scaled[{1/2,1/2}]],'
                       'ImageSize->{160,80},AspectRatio->Full,ImagePadding->None]')
    assert [t.text for t in root.iter(NS + 'text')] == ['B']
    assert image.getpixel((50, 40)) == RED and image.getpixel((110, 40)) == BLUE
    _, image = draw('Graphics[{Line[{{0,0},{1,1}}],Inset[redPanel,{2,1/2},Center,1/2]},'
                    'PlotRange->All,PlotRangeClipping->True,ImageSize->225,ImagePadding->None]')
    assert image.size == (225, 100) and image.getpixel((200, 50)) == RED
    root, _ = draw('Graphics[{{},{{Inset["x",{0,0}]}},{}},ImageSize->96]')
    assert [t.text for t in root.iter(NS + 'text')] == ['x']
    print('Inset positions, automatic/data/scaled sizes, clipping, layer order and legend OK')


def native(client, count):
    # Engine 15 can warn while generating unresolved front-end padding. Only
    # these requests may have stderr, never extra results or displays.
    for code, colors in (
        ('GraphicsRow[{nativeRed,nativeBlue}]', [[RED, BLUE]]),
        ('GraphicsRow[{nativeRed,nativeBlue},ImageSize->420]', [[RED, BLUE]]),
        ('GraphicsColumn[{nativeBlue,nativeRed}]', [[BLUE], [RED]]),
        ('GraphicsGrid[{{nativeRed,nativeBlue},{nativeGreen,nativeBlack}}]', [[RED, BLUE], [GREEN, BLACK]]),
    ):
        parent = client.execute(code, allow_stdin=False, store_history=False)
        reply, events = protocol.receive(client, parent, 'execute')
        assert reply['status'] == 'ok' and reply['execution_count'] == count, (code, reply)
        assert events[0] == ('execute_input', {'code': code, 'execution_count': count})
        outputs = [(kind, msg) for kind, msg in events[1:] if not (kind == 'stream' and msg['name'] == 'stderr')]
        assert [kind for kind, _ in outputs] == ['execute_result'], code
        output = outputs[0][1]
        assert output['execution_count'] == count and output['metadata'] == {} and SVG in output['data'], code
        parse(output['data'])
        image = pixels(output['data'])
        w, h = image.size
        rows, cols = len(colors), len(colors[0])
        if 'ImageSize->420' in code:
            assert w == 420, image.size
        assert abs(w/cols - h/rows) < min(w/cols, h/rows)/4, (code, image.size)
        for i, row in enumerate(colors):
            for j, color in enumerate(row):
                assert image.getpixel(((2*j+1)*w//(2*cols), (2*i+1)*h//(2*rows))) == color, (code, i, j)
    print('Native GraphicsRow, GraphicsColumn and GraphicsGrid panel order OK')


def history(client, count):
    # Take the baseline inside the input, before *any* output conversion.
    protocol.execute(client, 'layoutBuilds=0; layoutSamples=0; sampleLayout[u_?NumericQ]:=(layoutSamples++;u^2);',
                     count, store_history=False)
    code = ('layoutLine=$Line; layoutBuilds++; sampledPlot=Plot[sampleLayout[x],{x,0,1},ImageSize->200];'
            'sampleBaseline=layoutSamples; savedLayout=Row[{sampledPlot,sampledPlot}]')
    count += 1
    data, expressions = result(client, code, count, user_expressions={'again': 'savedLayout'})
    assert len(list(parse(data).iter(NS + 'polyline'))) >= 2
    assert expressions['again'] == {'status': 'ok', 'metadata': {}, 'data': data}
    reply, _, _ = protocol.execute(client, 'hiddenLayout=savedLayout', count, silent=True,
                                   user_expressions={'last': '%', 'copy': 'hiddenLayout'})
    for key in ('last', 'copy'):
        assert reply['user_expressions'][key]['data'] == {PLAIN: data[PLAIN]}
    protocol.execute(client, 'savedLayout;', count, store_history=False)
    protocol.execute(client, '{Head[%],Out[layoutLine]===savedLayout,Head[First[First[%]]],layoutBuilds,'
                     'sampleBaseline>0,layoutSamples===sampleBaseline}', count, store_history=False,
                     expected=['{Row, True, Graphics, 1, True, True}'])
    assert protocol.history(client, output=True)[-1] == [1, count, [code, data[PLAIN]]]
    print('Symbolic history, silent and rich user expressions, no replay or repeated sampling OK')
    return count


def fallback(show, reject):
    from tables import resource

    fields, rows = resource(show('Grid[{{"item",1},{"next",2}},Frame->All]'))
    assert fields == [('Column 1', 'string'), ('Column 2', 'integer')]
    assert [list(row.values()) for row in rows] == [['item', 1], ['next', 2]]
    for code, token in (('1/3', r'\frac'), ('{{1,2},{3,4}}', 'pmatrix')):
        data = show(code)
        assert set(data) == {PLAIN, LATEX} and token in data[LATEX]
    for code in (
        'Row[{"plain",1}]', '{redPanel,bluePanel}', 'Row[{redPanel,Graphics3D[Sphere[]]}]',
        'Grid[{{redPanel,bluePanel},{redPanel}}]', 'Grid[{{redPanel,SpanFromLeft}}]',
        'Column[{redPanel},Spacings->9]', 'Grid[{{redPanel}},Alignment->{Left,Top}]',
        'Row[{redPanel,bluePanel},42]', 'Row[{redPanel,Style["bad",49]}]',
        'Row[{redPanel,StringRepeat["x",97]}]', 'Row[{redPanel,x^10}]',
        'Labeled[redPanel,{"a","b"},{Left,Left}]', 'Labeled[redPanel,{"a","b"},{Top}]',
        'Framed[redPanel,FrameMargins->65]', 'Framed[redPanel,FrameStyle->Directive[Red,Thick]]',
        'Legended[Column[{redPanel}],SwatchLegend[{Red,Blue},{"one"}]]',
        'Row[{redPanel,Graphics[{Point[{0,0}],Line[{{1,1}}]}]}]',
        'Graphics[{Point[{0,0}],Inset[redPanel,Scaled[{2,0}]]}]',
        'Graphics[Inset[redPanel,{0,0},ImageScaled[{0,0}],1]]', 'Graphics[Inset[redPanel,{0,0},Center,0]]',
        'Graphics[Inset[redPanel,{0,0},Center,Scaled[2]]]', 'Graphics[Translate[Inset[redPanel,{0,0}],{1,1}]]',
        'Graphics[Inset[Column[{redPanel}],{0,0}]]', 'Graphics[Inset[Graphics[Line[{}]],{0,0}]]',
        'Row[{redPanel,ListAnimate[{redPanel,bluePanel},5]}]',
        'ListAnimate[{Row[{redPanel,bluePanel}],Row[{bluePanel,redPanel}]},5]',
        'ListAnimate[Table[Graphics[Inset[redPanel,{i,0}]],{i,2}],5]',
    ):
        reject(code)
    print('Scalar tables and math unchanged; malformed, unsupported and animated layouts fall back whole OK')


def bounds(show, reject, probe):
    probe('linePanel[n_]:=Graphics[Line[Table[{j,Mod[j,2]},{j,n}]],ImageSize->{80,40},AspectRatio->Full];')
    root = parse(show('Row[ConstantArray[redPanel,16]]'))
    assert sum(r.get('fill') == '#ff0000' for r in root.iter(NS + 'rect')) == 16
    reject('Row[ConstantArray[redPanel,17]]')
    reject('Nest[Graphics[Inset[#,Scaled[{1/2,1/2}],Center,128],PlotRange->{{0,1},{0,1}},'
           'ImagePadding->None,ImageSize->64]&,redPanel,7]')
    assert show('Grid[{{StringRepeat["x",2^20+1],HoldComplete[Graphics[{}]]}}]') == {
        PLAIN: 'Table not shown: display limit exceeded.'}
    reject('Graphics[ConstantArray[Inset[redPanel,{0,0}],16]]')  # parent plus 16 children
    lines = parse(show('Row[{linePanel[5000],linePanel[5000]}]')).iter(NS + 'polyline')
    assert [len(line.attrib['points'].split()) for line in lines] == [5000, 5000]
    reject('Row[{linePanel[5000],linePanel[5001]}]')
    # Root, two inner rows and one graphic leave exactly 60 text nodes.
    nodes = 'Row[{redPanel,Row[ConstantArray["i",30]],Row[ConstantArray["i",%d]]}]'
    assert len(list(parse(show(nodes % 30)).iter(NS + 'text'))) == 60
    reject(nodes % 31)
    parse(show('Nest[Framed,redPanel,7]'))
    reject('Nest[Framed,redPanel,8]')
    reject('Row[Prepend[ConstantArray["i",32],redPanel]]')
    reject('Row[{redPanel,Graphics[Point[{0,0}],ImageSize->{2048,40}]}]')
    reject('Row[{redPanel,Graphics[Nest[List,Point[{0,0}],66]]}]')
    reject('Row[{redPanel,Graphics[Annotation[Point[{0,0}],Range[100001]]]}]')
    # Isolate the UTF-8 byte limit from the character limit and the cost of
    # rendering lots of real geometric primitives in a single test.
    probe(GRAPHICS + 'layoutText[HoldComplete["wide"]]:=' + GRAPHICS +
          'layoutBox[{20,20},"<text>"<>StringRepeat["α",270000]<>"</text>"];')
    probe('StringLength[Last[' + GRAPHICS + 'svgFrame[Row[{redPanel,"wide"}]]]]>270000', ['True'])
    reject('Row[{redPanel,"wide","wide"}]')
    probe('fieldPanel=DensityPlot[Sin[x]Cos[y],{x,-2,2},{y,-2,2},PlotPoints->8,MaxRecursion->0,ImageSize->320];')
    assert len(list(parse(show('fieldPanel')).iter(NS + 'image'))) == 1
    reject('Row[ConstantArray[fieldPanel,4]]')
    print('Aggregate panel, vertex, node, depth, dimension, input, field and SVG byte limits OK')


def safety(probe, reject):
    probe('layoutHits=0; layoutLate:=(layoutHits++;4); N[layoutUnsafe]:=(layoutHits++;0.);'
          'q/:HoldPattern[SymbolName[q]]:=(layoutHits++;"q"); q/:HoldPattern[Context[q]]:=(layoutHits++;"Global`");'
          'q/:MakeBoxes[q,TraditionalForm]:=(layoutHits++;"hook"); Format[q,OutputForm]:=(layoutHits++;"hook");')
    probe('layoutLate;N[layoutUnsafe];SymbolName[q];Context[q];MakeBoxes[q,TraditionalForm];'
          'ToString[q,OutputForm];layoutHits', ['6'])
    probe('layoutHits=0;')
    # Keep forged atoms and delayed operands under complete hold, including
    # during the test itself. Legacy OutputForm is allowed to call Format.
    for call in (
        'layoutText[HoldComplete[q]]', 'layoutText[HoldComplete[layoutLate]]',
        'layoutText[HoldComplete[Style[Evaluate[++layoutHits],12]]]',
        'layoutText[HoldComplete[String[++layoutHits]]]', 'layoutText[HoldComplete[Integer[++layoutHits]]]',
        'layoutText[HoldComplete[Power[q,Integer[++layoutHits]]]]',
        'layoutText[HoldComplete[Style["x",RGBColor[Real[++layoutHits],0,0]]]]',
        'layoutOptions[HoldComplete[Alignment:>(layoutHits++;Left)]]',
        'layoutOptions[HoldComplete[Spacings->Integer[++layoutHits]]]',
        'frameOption[HoldComplete[FrameMargins->layoutLate]]',
        'frameOption[HoldComplete[Background->RGBColor[layoutUnsafe,0,0]]]',
    ):
        probe('Catch[' + GRAPHICS + call + ',' + GRAPHICS + 'unsupported]===$Failed', ['True'])
    for code in ('Row[{redPanel,Dynamic[(layoutHits++;1)]}]',
                 'Column[{redPanel,Graphics[Point[{layoutUnsafe,0}]]}]',
                 'Graphics[Inset[redPanel,{layoutUnsafe,0}]]',
                 'Graphics[Inset[Graphics[Point[{0,0}],Epilog:>(layoutHits++;Point[{1,1}])],{0,0}]]',
                 'Legended[Row[{redPanel}],BarLegend[{((layoutHits++;GrayLevel[#])&),{0,1}}]]'):
        reject(code)
    probe('p/:HoldPattern[FreeQ[p,___]]:=(layoutHits++;False);q/:HoldPattern[{q}]:=(layoutHits++;{});')
    for expr in ('Graphics[Inset[redPanel,p,Center,1]]', 'Graphics[Inset[redPanel,Scaled[{p,0}]]]',
                 'Graphics[Inset[redPanel,{0,0},Center,p]]', 'Row[{Graphics[q]}]',
                 'Unevaluated[Row[{Graphics[(layoutHits++;Point[{0,0}])]}]]'):
        probe(GRAPHICS + 'svgFrame[' + expr + ']===$Failed', ['True'])
    probe('layoutHits', ['0'])
    print('Held text, directives, forged atoms, delayed options and callback tripwires OK')


def interrupt(manager, client, count, probe, reject, draw):
    # Stall conversion of just one sentinel cell, after the first panel.
    probe('layoutEntered=0;' + GRAPHICS + 'layoutText[HoldComplete["slow cell"]]:='
          '(layoutEntered++;Pause[4];' + GRAPHICS + 'layoutText[HoldComplete["done"]]);')
    code = 'Row[{redPanel,"slow cell"}]'
    protocol.execute(client, code, count, silent=True, user_expressions={'slow': code})
    probe('layoutEntered', ['0'])
    reject(code)  # the shared two-second conversion deadline
    parent = client.execute(code, allow_stdin=False, store_history=False)
    _, results, streams = protocol.execution(client, parent, code, count, error='KeyboardInterrupt',
                                             on_input=lambda: (time.sleep(0.1), manager.interrupt_kernel()))
    assert not results and not streams
    probe('layoutEntered', ['2'])
    _, image = draw('Row[{bluePanel,redPanel}]')
    rectangles(image, (120, 60), (BLUE, (0, 0, 40, 60)), (RED, (40, 10, 120, 50)))
    print('Silent conversion skipped, deadline, interruption and layout recovery OK')


def check(manager, client, isolated):
    import m10

    assert isolated
    protocol.request(client, client.kernel_info(), 'kernel_info')
    m10.evaluate(client, headless.SANDBOX, 0, ['{False, False, Null}'])
    pid, licenses = protocol.read(client, '{$ProcessID,$LicenseProcesses}')
    assert licenses == 1 and list(live.running_kernels()) == [pid]
    count = demo(client)
    m10.evaluate(client, 'Clear[x,q];', count)
    count = history(client, count)
    prior = protocol.history(client, output=True)

    def probe(code, expected=()):
        m10.evaluate(client, code, count, expected)

    def show(code):
        return result(client, code, count, store_history=False)[0]

    def draw(code):
        data = show(code)
        assert SVG in data, (code, data.keys())
        return parse(data), pixels(data)

    def reject(code):
        data = show(code)
        assert set(data) == {PLAIN, HTML} and data[PLAIN].strip() and data[HTML], (code, data.keys())

    probe('redPanel=Graphics[{Red,Rectangle[{0,0},{2,1}]},ImageSize->80,ImagePadding->None];'
          'bluePanel=Graphics[{Blue,Rectangle[{0,0},{1,1}]},ImageSize->40,AspectRatio->3/2,ImagePadding->None];'
          'greenPanel=Graphics[{Green,Rectangle[{0,0},{1,1}]},ImageSize->40,ImagePadding->None];'
          '{nativeRed,nativeBlue,nativeGreen,nativeBlack}=Graphics[{#,Disk[{0,0}]}]&/@{Red,Blue,Green,Black};')
    panels(draw)
    labels(draw)
    insets(draw)
    native(client, count)
    fallback(show, reject)
    bounds(show, reject, probe)
    safety(probe, reject)
    interrupt(manager, client, count, probe, reject, draw)
    assert protocol.history(client, output=True) == prior
    state = protocol.read(client, '{$ProcessID,$LicenseProcesses,$FrontEnd===Null,' + headless.NO_QT + '}', count)
    assert state == [pid, 1, True, False], state
    protocol.execute(client, '6*7', count+1, expected=['42'])
    print('Unchanged history, same headless Engine, no Qt and next stored execution OK')


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Enable assertions.')
    if len(sys.argv) == 1:
        demo()
    else:
        import m10
        m10.run(__file__, check)
