"""Check saved scientific plots offline. Add --run for one isolated checkout session."""

import base64
from io import BytesIO
from pathlib import Path
import subprocess
import sys
from xml.etree import ElementTree as ET

import nbformat
from PIL import Image

import headless
import live
import protocol
from math_output import result

SVG = 'image/svg+xml'
PLAIN = 'text/plain'
LINK = '{http://www.w3.org/1999/xlink}href'
PNG = 'data:image/png;base64,'
NS = '{http://www.w3.org/2000/svg}'


def parse(data):
    assert set(data) == {SVG, PLAIN} and data[PLAIN].strip(), data.keys()
    source = data[SVG].encode()
    assert len(source) <= 2**20 + 256 and b'<!' not in source and b'<?' not in source
    root = ET.fromstring(source)
    assert root.tag == NS + 'svg'
    w, h = (int(root.attrib[a]) for a in ('width', 'height'))
    assert 32 <= min(w, h) <= max(w, h) <= 2048 and root.get('viewBox') == f'0 0 {10*w} {10*h}'
    allowed = {NS + name for name in ('svg', 'g', 'rect', 'polygon', 'polyline', 'circle', 'ellipse', 'path', 'image', 'text')}
    for node in root.iter():
        assert node.tag in allowed
        for key, value in node.items():
            assert not key.startswith('on') and 'url(' not in value.lower()
            if key.endswith('href'):
                assert key == LINK and node.tag == NS + 'image' and value.startswith(PNG)
        if node.tag == NS + 'image':
            field_pixels(node).verify()
    return root


def field_pixels(node):
    raw = base64.b64decode(node.attrib[LINK].removeprefix(PNG), validate=True)
    image = Image.open(BytesIO(raw))
    assert image.format == 'PNG' and image.mode == 'RGB' and image.width * image.height <= 262144
    return image


def pixels(data):
    png = subprocess.check_output(['rsvg-convert'], input=data[SVG].encode(), timeout=5)
    return Image.open(BytesIO(png)).convert('RGB')


def figures(bundles):
    plots = {name: parse(data) for name, data in bundles.items()}

    def nodes(name, tag):
        return list(plots[name].iter(NS + tag))

    def labels(name):
        return [t.text for t in nodes(name, 'text')]

    assert labels('legend')[-2:] == ['sine', 'cosine']
    lines = [s.get('stroke') for s in nodes('legend', 'polyline') if s.get('stroke') != '#606060']
    assert lines[:2] == lines[-2:] and len(set(lines)) == 2
    assert {'x', 'growth', '0.01', '0.1', '1', '10', '100'} <= set(labels('log'))
    assert len({p.get('fill') for p in nodes('bands', 'path')}) >= 4
    ring, = nodes('ring', 'path')
    assert ring.get('fill-rule') == 'nonzero' and ring.attrib['d'].count('M') == 2
    im = pixels(bundles['ring'])
    assert im.getpixel((180, 180)) == (255, 255, 255)
    assert im.crop((270, 166, 298, 190)).getextrema() == ((0, 0), (0, 0), (255, 255)), 'internal triangle seams'
    field, = nodes('field', 'image')
    heat = field_pixels(field)
    assert heat.getpixel((heat.width//4, heat.height//2))[0] < 130
    assert heat.getpixel((3*heat.width//4, heat.height//2))[0] > 220
    assert labels('field')[-3:] == ['1', '0', '-1']
    assert pixels(bundles['field']).getpixel((110, 180))[1] < 80, 'missing embedded field'
    im = pixels(bundles['array'])
    assert [im.getpixel((x, 50)) for x in (50, 140, 220, 310)] == [
        (255, 255, 255), (255, 0, 0), (255, 255, 255), (0, 0, 255)]
    for name in ('vector', 'stream'):
        arrows = nodes(name, 'polygon')
        assert len(arrows) > 50 and len({a.get('fill') for a in arrows}) > 5
    bins = nodes('hist', 'rect')[1:]
    heights = [int(r.get('height')) for r in bins]
    assert [round(h / heights[0]) for h in heights] == [1, 3, 4, 3, 1]
    assert labels('bars')[:4] == list('ABCD')
    a, b, c, d = nodes('bars', 'rect')[1:]
    assert all(int(r.get('y')) + int(r.get('height')) == int(b.get('y')) for r in (a, c, d))
    assert len(nodes('box', 'polygon')) == 2
    assert len([pt for pt in nodes('box', 'circle') if pt.get('fill-opacity') != '0.000']) == 1
    assert len(nodes('errors', 'circle')) == 3
    assert len([l for l in nodes('errors', 'polyline') if l.get('stroke') == '#3d99cc']) == 18
    assert len(nodes('sectors', 'polygon')) == 3 and len(nodes('turns', 'polygon')) == 4
    assert 'C' in nodes('curves', 'path')[0].get('d') and len(nodes('curves', 'circle')) == 6
    assert 'Q' in nodes('mark', 'path')[0].get('d') and labels('mark') == ['peak']
    assert pixels(bundles['mark']).getpixel((180, 21)) == (255, 0, 0)


def demo(client=None):
    book = nbformat.read(Path(__file__).with_name('graphics.ipynb'), 4)
    nbformat.validate(book)
    assert book.metadata.kernelspec.name == live.KERNEL and nbformat.reads(nbformat.writes(book), 4) == book
    bundles, history = {}, []
    for cell in book.cells:
        if cell.cell_type != 'code':
            continue
        saved, = cell.outputs
        n = len(history) + 1
        assert saved.execution_count == cell.execution_count == n and saved.output_type == 'execute_result'
        data = saved.data if client is None else result(client, cell.source, n)[0]
        bundles[cell.id] = data
        history.append([1, n, [cell.source, data[PLAIN]]])
    assert len(bundles) == 16
    figures(bundles)
    if client is not None:
        assert protocol.history(client, output=True) == history
    print('16 scientific plots: geometry, color, labels, counts and field pixels OK')
    return len(history)


def check(manager, client, isolated):
    assert isolated
    protocol.request(client, client.kernel_info(), 'kernel_info')
    protocol.execute(client, headless.SANDBOX, 0, store_history=False, expected=['{False, False, Null}'])
    count = demo(client)
    prior = protocol.history(client, output=True)

    def show(code):
        return result(client, code, count, store_history=False)[0]

    def graphic(code):
        data = show(code)
        parse(data)
        return data

    def probe(code, expected):
        _, _, streams = protocol.execute(client, code, count, store_history=False, expected=expected)
        assert not streams

    # Check the actual barycentric field, not just the presence of a PNG.
    ramp = graphic('DensityPlot[x+2 y,{x,0,4},{y,0,3},PlotPoints->5,MaxRecursion->0,ColorFunction->GrayLevel]')
    im = field_pixels(parse(ramp).find('.//{*}image'))
    for x in range(0, im.width, 7):
        for y in range(0, im.height, 5):
            value = 0.4*(x+0.5)/im.width + 0.6*(1-(y+0.5)/im.height)
            assert all(abs(c - 255*value) <= 1 for c in im.getpixel((x, y)))
    literal = graphic('Legended[Graphics[Disk[]], SwatchLegend[{Red},{"</text><script/> &"}]]')
    assert '&lt;/text&gt;&lt;script/&gt; &amp;' in literal[SVG]
    graphic('Legended[Graphics[Disk[]],BarLegend[{{Blue,Red},{-1,1}}]]')
    rgba = graphic('Graphics[Raster[{{{1,0,0,1},{1,0,0,0}},{{0,0,1,1},{0,0,1,1/2}}}]]')
    im = pixels(rgba)
    assert im.getpixel((60, 300)) == (255, 0, 0) and im.getpixel((300, 300)) == (255, 255, 255)
    assert im.getpixel((60, 60)) == (0, 0, 255) and 126 <= im.getpixel((300, 60))[0] <= 128
    clip = graphic('Graphics[BezierCurve[{{-200,800},{0,-600},{200,400}}],'
                   'PlotRange->{{-1,.02},{-1,.02}},PlotRangeClipping->True,ImageSize->304]')
    assert pixels(clip).crop((280, 8, 296, 20)).getextrema()[0][0] < 128
    graphic('Graphics[{Arrowheads[.1],Arrow[{{0,0},{1,1}}]}]')
    probe('hits=0; s/:SymbolName[s]:=(hits++;"side effect"); N[unsafe]:=(hits++;0.);', [])
    for code in (
        'Graphics[Disk[],PlotLabel->HoldForm[Style[Evaluate[(hits++;"x")],12]]]',
        'Graphics[Disk[],PlotLabel->HoldForm[s]]',
        'Graphics[Disk[],Frame->True,FrameLabel->HoldForm[Style["x",RGBColor[unsafe,0,0]]]]',
        'Graphics[{Disk[],Raster[{{0,1}},ColorFunction->((hits++;GrayLevel[#])&)]}]',
        'Graphics[{Disk[],Raster[{{unsafe,1}}]}]',
        'Graphics[{Disk[],LABColor[unsafe,0,0],Point[{1,0}]}]',
        'Graphics[{Disk[],Rotate[Rectangle[],unsafe,{0,0}]}]',
        'Graphics[{Disk[],GeometricTransformation[Rectangle[],{{1,0},{0,0}}]}]',
        'Graphics[{Disk[],BSplineCurve[{{0,0},{1,1},{2,0}},SplineDegree->2,SplineWeights->{1,2,1}]}]',
        'Graphics[Disk[],Epilog:>(hits++;Point[{0,0}])]',
        'Graphics[Disk[],Epilog->Dynamic[(hits++;Point[{0,0}])]]',
        'Graphics[{Disk[],Raster[ConstantArray[0,{65,64}]]}]',
        'Graphics[GraphicsComplex[{{0,0},{1,0},{0,1}},GraphicsGroup[{Polygon[{{1,2,4}}]}]]]',
        'Graphics[GraphicsComplex[{{0,0},{1,0},{0,1}},Polygon[{1,2,3}],VertexColors->{0,1,0}]]',
        'Legended[Graphics[Disk[]],BarLegend[{((hits++;GrayLevel[#])&),{0,1}}]]',
        'Legended[Graphics[Disk[]],SwatchLegend[{Blue,Red},{"one"}]]',
        'Legended[Graphics[Disk[]],BarLegend[{{Blue,Red},{1,0}}]]',
        'Legended[Graphics[Disk[],ImageSize->2048],SwatchLegend[{Blue},{"extra"}]]',
    ):
        assert set(show(code)) == {PLAIN, 'text/html'}, code
    probe('hits', ['0'])
    stored = graphic('g = BarChart[{3,1,2}]')
    probe('{Head[g],Head[%]}', ['{Graphics, Graphics}'])
    reply, _, _ = protocol.execute(client, 'g', count, silent=True, user_expressions={'chart': 'g'})
    assert reply['user_expressions']['chart']['data'] == {PLAIN: stored[PLAIN]}
    assert protocol.history(client, output=True) == prior
    probe(headless.NO_QT, ['False'])
    probe(headless.SANDBOX, ['{False, False, Null}'])
    protocol.execute(client, '6*7', count + 1, expected=['42'])
    print('Density interpolation, alpha, clipping, rejection, callback isolation, history and recovery OK')


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Enable assertions.')
    if len(sys.argv) == 1:
        demo()
    else:
        import m10
        m10.run(__file__, check)
