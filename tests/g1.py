"""Check the checkout's default SVG path with Player and bundled Qt hidden."""

import re
import subprocess
import xml.etree.ElementTree as ET
from io import BytesIO

import headless
from PIL import Image, ImageChops

SVG = 'image/svg+xml'
NS = '{http://www.w3.org/2000/svg}'
CURVE = 'p = Plot[Sin[x], {x, 0, 2 Pi}, Axes -> False]'
SQUARE = 'ImageSize->200, AspectRatio->1, ImagePadding->20, PlotRangePadding->None'
BOX = 'PlotRange->{{0,10},{0,10}}, ' + SQUARE
CLIP = ('Graphics[{{Red, AbsoluteThickness[6], AbsoluteDashing[{12,8}], Line[{{-2,2},{12,2}}]}, '
        '{Blue, Polygon[{{6,7},{12,7},{12,11},{6,11}}]}, '
        '{AbsolutePointSize[24], Point[{{0,7},{11,4},{5,-1/2}}]}, '
        '{Orange, AbsoluteThickness[8], Line[{{2,10},{4,10}}]}, '
        '{Green, AbsoluteThickness[4], Line[{{-5,3},{15,7}}]}}, ' + BOX + ', PlotRangeClipping->')
FALLBACK = {
    'scaled ticks': 'LogPlot[x,{x,1,10}]',
    'mixed': 'Graphics[{Line[{{0,0},{1,1}}], Text[Style["<script/>",Red],{0,0}]}]',
    'sector': 'Graphics[Disk[{0,0},1,{0,Pi}]]',
    'bad radius': 'Graphics[{Point[{0,0}],Circle[{1,1},{2,-1}]}]',
    'zero radius': 'Graphics[Disk[{0,0},0]]',
    'bad center': 'Graphics[Circle[{1,2,3}]]',
    'bad rectangle': 'Graphics[{Disk[],Rectangle[{1,1},{1,3}]}]',
    'rounded': 'Graphics[Rectangle[{0,0},{1,1},RoundingRadius->0.1]]',
    'indexed disk': 'Graphics[GraphicsComplex[{{0,0},{1,1}},{Line[{1,2}],Disk[1]}]]',
    'bad background': 'Graphics[Disk[],Background->"url(example)"]',
    'long text': 'Graphics[Text[StringRepeat["X",65],{0,0}]]',
    'control text': 'Graphics[{Disk[],Text[FromCharacterCode[1],{0,0}]}]',
    'text offset': 'Graphics[Text["x",{1,1},{0,-1}]]',
    'bent arrow': 'Graphics[Arrow[{{0,0},{1,1},{2,1}}]]',
    'custom head': 'Graphics[{Arrowheads[.1],Arrow[{{0,0},{1,1}}]}]',
    'short arrow': 'Graphics[{Disk[],Arrow[{{1,1},{1,1}}]}]',
    'dashed arrow': 'Graphics[{Dashed,Arrow[{{0,0},{1,1}}]}]',
    'bad span': 'Graphics[Point[{1,2}], PlotRange->{{1,1},{0,2}}]',
    'limit': 'Graphics[Line[Table[{k,k},{k,0,10000}]]]',
    '3d': 'Graphics3D[Sphere[]]',
    'partial frame': 'Graphics[Point[{1,2}],Frame->{{True,False},{True,False}}]',
    'scaled frame': 'LogPlot[x,{x,1,10},Frame->True,Axes->False]',
    'styled frame': 'Plot[x,{x,0,1},Frame->True,FrameLabel->{"x",Style["y",Red]}]',
    'unsupported frame ticks': 'Graphics[Disk[],Frame->True,FrameTicks->{{{1,2},None},{None,None}}]',
    'styled title': 'Plot[x,{x,0,1},PlotLabel->Style["title",Red]]',
    'long title': 'Graphics[Point[{0,0}], PlotLabel->StringRepeat["A",100]]',
    'control char': 'Graphics[Point[{0,0}], PlotLabel->FromCharacterCode[1]]',
    'custom ticks': 'Graphics[Point[{0,0}], Axes->True, Ticks->{tickFunction,Automatic}]',
    'invalid ticks': 'Graphics[Point[{0,0}], Axes->True, Ticks->{{{1,"one",.1}},None}]',
    'bad grid': 'Graphics[Point[{1,2}],GridLines->{{1,Indeterminate},None}]',
    'bad grid style': 'Graphics[Disk[],GridLines->Automatic,GridLinesStyle->PointSize[.1]]',
    'bad outside grid': 'Graphics[Disk[],GridLines->{{{10,unknownStyle}},None}]',
    'grid limit': 'Graphics[Disk[],GridLines->{Range[65],None}]',
    'extra layer': 'Graphics[Point[{1,2}], Epilog->{Point[{0,0}]}]',
    'bad clip': 'Graphics[Point[{1,2}], PlotRangeClipping->1]',
    'bad pad': 'Graphics[Point[{1,2}], PlotRangePadding->Scaled[-.1]]',
    'bad margin': 'Graphics[Point[{1,2}], ImagePadding->100, ImageSize->200]',
    'bad size': 'Graphics[Point[{1,2}], ImageSize->{4096,200}]',
    'bad ratio': 'Graphics[Point[{1,2}], AspectRatio->-1]',
    'bad rule': 'Graphics[Point[{1,2}], PlotRangeClipping:>True]',
    'bad part': 'Graphics[Line[{{{0,0},{1,1}},{{2,3}}}]]',
    'bad index': 'Graphics[GraphicsComplex[{{0,0},{1,1}}, {Line[{1,2}],Point[0]}]]',
    'index limit': 'Graphics[GraphicsComplex[{{0,0},{1,1}},Line[ConstantArray[{1,2},5001]]]]',
    'complex': 'Graphics[Point[{{0,0},{1,I}}]]',
    'huge': 'Graphics[Point[{10^12,0}]]',
    'nonfinite': 'Graphics[{Point[{1,1}],Line[{{0,0},{1,Indeterminate}}]}]',
    'bad color': 'Graphics[{RGBColor[0,2,0], Point[{1,2}]}]',
    'bad opacity': 'Graphics[{Point[{0,0}],Directive[Opacity[2]],Point[{1,1}]}]',
    'bad thickness': 'Graphics[{Thickness[-.2], Line[{{0,0},{1,1}}]}]',
    'bad dash': 'Graphics[{AbsoluteDashing[{0,0}], Line[{{0,0},{1,1}}]}]',
    'bad directive': 'Graphics[{Directive[Red,Point[{1,2}]], Point[{0,0}]}]',
    'bad style': 'Graphics[{Point[{0,0}],Style[Point[{1,1}],"<script/>"]}]',
    'vertex colors': 'Graphics[Polygon[{{0,0},{1,0},{0,1}},VertexColors->{Red,Green,Blue}]]',
    'outside unsupported': ('Graphics[{Point[{1,2}], Circle[{20,20},1,{0,Pi}]}, ' + BOX
                            + ',PlotRangeClipping->True]'),
    'ellipse dash limit': ('Graphics[{AbsoluteDashing[{.1,.1}],Circle[{0,0},500]}, '
                           + BOX + ',PlotRangeClipping->True]'),
    'dash limit': ('Graphics[{AbsoluteDashing[{.1,.1}],Line[{{-500,1},{500,1}}]}, '
                   + BOX + ',PlotRangeClipping->True]'),
}
CELLS = {
    'sandbox': headless.SANDBOX,
    'suppressed': 'priorInternet = $AllowInternet; ' + CURVE + ';',
    'curve': CURVE,
    'history': '{Head[p], Head[%]}',
    'axes': 'q = Plot[Sin[x], {x,0,2 Pi}]',
    'axes history': '{Head[q],Head[%]}',
    'labels': 'Plot[Sin[x],{x,0,2 Pi},AxesLabel->{x,"y"},PlotLabel->"sin <x> & y"]',
    'title only': 'Plot[x,{x,0,1},Axes->False,PlotLabel->"title"]',
    'list axes': 'ListLinePlot[{3,5,4}]',
    'point axes': 'ListPlot[{2,3,4},AxesLabel->{"x","y"},PlotLabel->"Title"]',
    'negative axes': 'Plot[x,{x,-4,-2}]',
    'origin': 'Graphics[{Red,Point[{1,1}]},Axes->True,AxesOrigin->{2,3},Ticks->None,' + BOX + ']',
    'single axis': 'Graphics[Point[{1,1}],Axes->{False,True},Ticks->None,' + BOX + ']',
    'ticks': 'Plot[Sin[x],{x,0,2 Pi},Ticks->{{0,{Pi,"π"},2 Pi},None}]',
    'injection': 'Plot[x,{x,0,1},AxesLabel->{"<x>","y"},PlotLabel->"</text><script>x</script>&"]',
    'two': 'Plot[{Sin[x], Cos[x]}, {x,0,2 Pi}, Axes->False, PlotStyle->{Red,Blue}]',
    'list': 'ListLinePlot[{{0,1},{1,2},{2,-1}}, Axes->False]',
    'layers': ('Graphics[{Red, PointSize[0.08], Point[{2,8}], '
               '{Blue, Polygon[{{0,0},{0,5},{5,0}}]}, AbsoluteThickness[4], Line[{{6,1},{6,9}}]}, '
               'PlotRange->{{0,10},{0,10}}, ImageSize->200]'),
    'constant': 'Graphics[Line[{{0,0},{1,0}}]]',
    'unpadded': 'Plot[Sin[x],{x,0,2 Pi},Axes->False,PlotRangePadding->None,PlotRangeClipping->False]',
    'parametric': 'ParametricPlot[{Cos[t],Sin[t]},{t,0,2 Pi},Axes->False,PlotStyle->Directive[Red,Thick]]',
    'reciprocal': 'Plot[1/x,{x,-1,1},Axes->False,PlotRange->{-4,4}]',
    'gap': ('ListLinePlot[{1,1,Missing[],3,3},Axes->False,PlotRange->{{0,6},{0,4}}, '
            'PlotStyle->Directive[Blue,AbsoluteThickness[4]], ' + SQUARE + ']'),
    'scatter': ('ListPlot[{{1,1},{2,3},{3,2}},Axes->False,Filling->Axis,PlotRange->{{0,4},{0,4}}, '
                'PlotStyle->Directive[Red,AbsolutePointSize[12]], ' + SQUARE + ']'),
    'filled': 'Plot[x^2,{x,-1,1},Axes->False,Filling->Axis]',
    'styled': ('Plot[1,{x,0,1},Axes->False,PlotRange->{{0,1},{0,2}}, '
               'PlotStyle->Directive[Red,Opacity[1/2],Thickness[.04],Dashing[{.06,.04}]], ' + SQUARE + ']'),
    'scope': ('Graphics[{Directive[Red,Directive[Thickness[.03],AbsoluteDashing[{8,8}]],Opacity[1/2]], '
              'Line[{{{1,8},{4,8}},{{6,8},{7,8},{9,8}}}], '
              'Style[Line[{{1,6},{9,6}}],Directive[Blue,AbsoluteThickness[4],Dashing[{}],Opacity[1]]], '
              '{Hue[1/3],Opacity[1],PointSize[.06],Point[{{3,4},{7,4}}]},Line[{{1,2},{9,2}}]}, ' + BOX + ']'),
    'polygons': ('Graphics[{EdgeForm[Directive[Blue,AbsoluteThickness[4]]],FaceForm[{Red,Opacity[1/2]}], '
                 'Polygon[{{{1,1},{4,1},{4,4},{1,4}},{{6,1},{9,1},{7,4}}}]}, ' + BOX + ']'),
    'indexed': ('Graphics[GraphicsComplex[{{1,1},{1,9},{9,9},{9,1}}, '
                '{GrayLevel[0,.5],Line[{{1,2},{3,4}}],RGBColor[1,0,0,1],AbsolutePointSize[12],Point[3]}], '
                + BOX + ']'),
    'dots': 'Graphics[{Thick,Dotted,Line[{{-1,0},{1,0}}]},PlotRange->{-1,1},' + SQUARE + ']',
    'clipped': CLIP + 'True]',
    'unclipped': CLIP + 'False]',
    'outside': ('Graphics[{Line[{{-1,2},{-1,4}}],Point[{11,4}],Polygon[{{2,11},{4,11},{4,12}}]}, '
                + BOX + ',PlotRangeClipping->True]'),
    'equal units': ('Graphics[Line[{{0,0},{4,2}}],ImageSize->200,ImagePadding->20, '
                    'PlotRange->{All,Automatic}]'),
    'padded': ('Graphics[{AbsolutePointSize[8],Point[{{0,0},{4,5},{-1,5},{11,5}}]}, '
               'PlotRange->{{0,10},{0,10}},PlotRangeClipping->True,PlotRangePadding->{{Scaled[.2],0},{1,1}}, '
               'ImagePadding->{{10,30},{20,40}},ImageSize->{220,240},AspectRatio->Full]'),
    'disk': 'd = Graphics[Disk[]]',
    'disk history': '{Head[d],Head[%],First[d]===Disk[]}',
    'circle': 'Graphics[Circle[]]',
    'rectangle': 'Graphics[Rectangle[]]',
    'ellipse range': 'Graphics[Circle[{3,-2},{2,1}],ImagePadding->20,ImageSize->200]',
    'shapes': ('Graphics[{{FaceForm[{Red,Opacity[.5]}],EdgeForm[Directive[Blue,AbsoluteThickness[4]]],'
               'Disk[{3,7},{2,1}],Rectangle[{9,8},{6,6}]},'
               '{Green,AbsoluteThickness[4],Circle[{3,3},2],Circle[{7,3},{2,1}]},'
               'Blue,Disk[{5,5}],Rectangle[{9,0}]},' + BOX + ']'),
    'outlines': ('Graphics[{FaceForm[None],EdgeForm[Directive[Blue,Dashed]],Disk[{3,5},2],'
                 'Red,AbsoluteDashing[{6,3}],Circle[{7,5},2]},' + BOX + ']'),
    'stretch': ('Graphics[{Red,Disk[{0,0},2]},ImageSize->{240,140},ImagePadding->20,'
                'AspectRatio->Full,Background->GrayLevel[0,1/2]]'),
    'shape clip': ('Graphics[{{Red,Disk[{0,7},2]},{Blue,Rectangle[{8,4},{12,6}]},'
                   '{Green,AbsoluteThickness[6],Circle[{6,0}]}},' + BOX + ',PlotRangeClipping->True]'),
    'text arrow': ('Graphics[{{Blue,Opacity[1/2],Text["</text><script>&",{5,6}],Text["ABC",{0,8}]},'
                   '{Red,AbsoluteThickness[2],Arrow[{{1,2},{9,2}}]}},' + BOX
                   + ',Background->None,PlotRangeClipping->True]'),
    'grid': ('Graphics[{Green,Disk[{5,3}],AbsolutePointSize[12],Point[{0,7}]},' + BOX
             + ',GridLines->{{-1,2,{5,Red},12},{3}},GridLinesStyle->{Directive[Blue,AbsoluteThickness[4]],'
             'Directive[Red,AbsoluteThickness[4],AbsoluteDashing[{12,8}]]}]'),
    'auto grid': 'Graphics[Point[{1,2}],GridLines->Automatic]',
    'frame': 'Graphics[Point[{1,2}],Frame->True,FrameLabel->{"bottom","left"}]',
    'bare frame': 'Graphics[Point[{1,2}],Frame->True,FrameTicks->None,' + BOX + ']',
    'framed plot': ('fp=Plot[Sin[x],{x,-2,2},Frame->True,FrameLabel->{x,"y <&>"},PlotLabel->"sine",'
                    'GridLines->Automatic,Background->LightYellow,PlotStyle->Blue]'),
    'frame history': '{Head[fp],Head[%]}',
    'four labels': ('Plot[x,{x,0,1},Frame->True,Axes->False,FrameTicks->None,'
                    'FrameLabel->{{"left","right"},{"bottom","top"}},GridLines->{None,Automatic},'
                    'GridLinesStyle->Directive[Red,Dashed]]'),
    'list frame': ('ListPlot[{1,2,3},Frame->True,Axes->False,FrameTicks->{{Automatic,None},{Automatic,None}},'
                   'FrameLabel->{"a","b"},GridLines->{{1,2},{1}},GridLinesStyle->{Red,Blue}]'),
    **FALLBACK,
    'numeric callback': ('g1Probe = 0; Module[{s}, N[s] := (g1Probe++; 0.); Graphics[Point[{s,1}]]]'),
    'radius callback': 'Module[{s}, N[s] := (g1Probe++; 1.); Graphics[Disk[{0,0},s]]]',
    'grid callback': 'g1Func[___]:=(g1Probe++;{}); Graphics[Disk[],GridLines->{g1Func,None}]',
    'frame callback': 'Graphics[Disk[],Frame->True,FrameTicks->g1Func]',
    'held label': 'Graphics[Disk[],Frame->True,FrameLabel->HoldForm[g1Func[1]]]',
    'callback history': '{g1Probe, Head[%]}',
    'timeout': ('Block[{WolframLanguageForJupyter`Graphics`svg}, '
                'WolframLanguageForJupyter`Graphics`svg[_] := (Pause[3]; 1); '
                'WolframLanguageForJupyter`richData[p] === <||>]'),
    'image': 'Image[{{0.,1.},{1.,0.}}]',
    'tex': 'TeXForm[x^2]',
    'recovery': 'p',
    'setting restored': 'priorInternet === $AllowInternet',
    'no Qt': headless.NO_QT,
}


RED = (255, 0, 0, 255)
BLUE = (0, 0, 255, 255)
GREEN = (0, 255, 0, 255)
HALF_RED = (255, 0, 0, 128)
PAINT = {'fill', 'fill-opacity', 'stroke', 'stroke-width', 'stroke-opacity', 'stroke-dasharray', 'stroke-linecap'}
ATTRS = {
    NS + 'circle': {'cx', 'cy', 'r'} | PAINT,
    NS + 'ellipse': {'cx', 'cy', 'rx', 'ry'} | PAINT,
    NS + 'rect': {'x', 'y', 'width', 'height'} | PAINT,
    NS + 'polygon': {'points'} | PAINT,
    NS + 'polyline': {'points'} | PAINT,
}


def render(results, name, *, empty=False, canvas='#fff', opacity=None, literal=False):
    data = results[name]
    assert set(data) == {SVG, 'text/plain'} and data['text/plain'] == '-Graphics-', name
    source = data[SVG].encode()
    assert len(source) <= 2**20 + 256 and b'<!' not in source and b'<?' not in source
    root = ET.fromstring(source)
    assert root.tag == NS + 'svg' and set(root.keys()) == {'width', 'height', 'viewBox'}
    size = int(root.attrib['width']), int(root.attrib['height'])
    assert 32 <= min(size) <= max(size) <= 2048
    assert root.get('viewBox') == f'0 0 {10 * size[0]} {10 * size[1]}'
    alpha = '' if opacity is None else f' fill-opacity="{opacity}"'
    background = f'<rect width="100%" height="100%" fill="{canvas}"{alpha}/>'.encode()
    assert source.count(background) == 1 and root[0].tag == NS + 'rect'
    root.remove(root[0])
    viewport = root
    if len(root) and root[0].tag == NS + 'svg':
        viewport = root[0]
        assert set(viewport.keys()) == {'overflow', 'x', 'y', 'width', 'height'}
        assert viewport.get('overflow') == 'hidden'
        for offset, length, limit in (('x', 'width', size[0]), ('y', 'height', size[1])):
            start, span = int(viewport.attrib[offset]), int(viewport.attrib[length])
            assert 0 <= start < start + span <= limit * 10
    assert not root.text and not viewport.text and all(not node.tail for node in root.iter())
    nodes = list(viewport) + (list(root)[1:] if viewport is not root else [])
    for node in nodes:
        if node.tag == NS + 'text':
            assert not len(node) and node.text
            keys = {'x', 'y', 'font-size', 'font-family', 'fill', 'text-anchor'}
            x, y = int(node.attrib['x']), int(node.attrib['y'])
            if literal:
                assert node in viewport and node.get('fill') == '#0000ff' and node.get('fill-opacity') == '0.500'
                keys.add('fill-opacity')
            else:
                assert node in root and node.get('fill') == '#343434'
                if 'transform' in node.attrib:
                    assert node.get('transform') == f'rotate(-90 {x} {y})'
                    keys.add('transform')
            assert set(node.keys()) == keys
            assert node.get('text-anchor') in {'start', 'middle', 'end'}
            assert node.get('font-family') == 'sans-serif' and node.get('font-size') in {'110', '120', '140'}
            assert 0 <= x <= size[0] * 10 and 0 <= y <= size[1] * 10
            continue
        assert node.tag in ATTRS and not len(node) and not node.text and set(node.keys()) <= ATTRS[node.tag]
        for key, value in node.items():
            assert re.fullmatch(r'#[0-9a-f]{6}|none|round|[0-9., -]+', value), (name, key, value)
    # Inspect coverage independently of the default canvas, but rasterize custom backgrounds.
    if canvas == '#fff':
        source = source.replace(background, b'')
    pixels = subprocess.check_output(['rsvg-convert'], input=source, timeout=5)
    with Image.open(BytesIO(pixels)) as image:
        assert image.size == size and (image.getbbox() is None) == empty, name
        return nodes, image.convert('RGBA')


def coverage(image, point):
    pixel = image.getpixel(point)
    assert isinstance(pixel, tuple) and len(pixel) == 4, 'expected RGBA pixels'
    return pixel[3]


def check_plots(results):
    lines, pixels = render(results, 'curve')
    assert len(lines) == 1 and lines[0].tag == NS + 'polyline'
    assert pixels.size == (360, 222)
    # Plot generates 2% x and 5% y range padding ahead of a second default rule.
    alpha = pixels.getchannel('A')
    assert alpha.getpixel((97, 17)) and alpha.getpixel((263, 204)), 'inverted or missing sine curve'
    assert not alpha.getpixel((94, 8)) and not alpha.getpixel((266, 214))
    _, pixels = render(results, 'unpadded')
    alpha = pixels.getchannel('A')
    assert alpha.getpixel((94, 8)) and alpha.getpixel((266, 214)), 'G1-A unpadded extrema'
    pair, _ = render(results, 'two')
    assert [line.get('stroke') for line in pair] == ['#ff0000', '#0000ff']
    render(results, 'list')
    render(results, 'constant')
    lines, pixels = render(results, 'parametric')
    assert len(lines) == 1 and pixels.size == (360, 360)
    assert pixels.getpixel((180, 23)) == RED and not coverage(pixels, (180, 180))
    lines, pixels = render(results, 'reciprocal')
    assert len(lines) == 2 and pixels.crop((150, 0, 210, 222)).getbbox() is None, 'bridged pole'
    lines, pixels = render(results, 'gap')
    assert len(lines) == 2 and pixels.getpixel((60, 140)) == pixels.getpixel((140, 60)) == BLUE
    assert not coverage(pixels, (100, 100)), 'bridged Missing[]'
    shapes, pixels = render(results, 'scatter')
    assert [s.tag for s in shapes] == [NS + 'polyline'] * 3 + [NS + 'circle'] * 3
    assert all(pixels.getpixel(p) == RED for p in [(60, 140), (104, 60), (140, 100)])
    assert 0 < coverage(pixels, (100, 120)) < 80 and not coverage(pixels, (107, 60))
    shapes, pixels = render(results, 'filled')
    assert [s.tag for s in shapes] == [NS + 'polygon', NS + 'polyline']
    assert coverage(pixels, (56, 158)) == 51 and not coverage(pixels, (56, 60))
    lines, pixels = render(results, 'styled')
    assert lines[0].get('stroke-dasharray') == '120 80' and lines[0].get('stroke-width') == '80'
    assert pixels.getpixel((26, 103)) == HALF_RED
    assert not coverage(pixels, (26, 104)) and not coverage(pixels, (35, 100))


def check_primitives(results):
    shapes, pixels = render(results, 'layers')
    assert [s.tag for s in shapes] == [NS + 'circle', NS + 'polygon', NS + 'polyline']
    assert pixels.size == (200, 200)
    assert pixels.getpixel((45, 45)) == pixels.getpixel((118, 100)) == RED
    assert pixels.getpixel((40, 156)) == BLUE
    shapes, pixels = render(results, 'scope')
    assert len(shapes) == 6 and not coverage(pixels, (100, 52))
    assert pixels.getpixel((40, 52)) == pixels.getpixel((120, 52)) == pixels.getpixel((40, 148)) == HALF_RED
    assert pixels.getpixel((48, 84)) == BLUE and not coverage(pixels, (48, 148))
    assert pixels.getpixel((68, 116)) == pixels.getpixel((132, 116)) == GREEN
    shapes, pixels = render(results, 'polygons')
    assert len(shapes) == 2 and pixels.getpixel((60, 140)) == pixels.getpixel((132, 140)) == HALF_RED
    assert pixels.getpixel((84, 140)) == BLUE and not coverage(pixels, (100, 140))
    shapes, pixels = render(results, 'indexed')
    assert len(shapes) == 3 and pixels.getpixel((164, 36)) == RED
    assert shapes[0].get('stroke-opacity') == '0.500' and not coverage(pixels, (100, 36))
    _, pixels = render(results, 'dots')
    assert coverage(pixels, (25, 100)) and not coverage(pixels, (27, 100))


def check_shapes(results):
    assert results['disk history']['text/plain'] == '{Graphics, Graphics, True}'
    nodes, pixels = render(results, 'disk')
    assert len(nodes) == 1 and nodes[0].tag == NS + 'circle' and pixels.size == (360, 360)
    assert pixels.getbbox() == (8, 8, 352, 352) and coverage(pixels, (180, 180)) == 255
    assert not coverage(pixels, (10, 10))
    nodes, pixels = render(results, 'circle')
    assert nodes[0].get('fill') == 'none' and not coverage(pixels, (180, 180)) and coverage(pixels, (8, 180))
    nodes, pixels = render(results, 'rectangle')
    assert nodes[0].tag == NS + 'rect' and pixels.getbbox() == (8, 8, 352, 352) and coverage(pixels, (10, 10))
    nodes, pixels = render(results, 'ellipse range')
    assert pixels.size == (200, 120) and nodes[0].get('rx') == '800' and nodes[0].get('ry') == '400'
    nodes, pixels = render(results, 'shapes')
    assert [n.tag for n in nodes] == [NS + tag for tag in ('ellipse', 'rect', 'circle', 'ellipse', 'circle', 'rect')]
    assert pixels.getpixel((68, 68)) == pixels.getpixel((140, 68)) == HALF_RED
    assert all(pixels.getpixel(p) == BLUE for p in [(36, 68), (116, 68), (100, 100), (170, 170)])
    assert pixels.getpixel((68, 100)) == pixels.getpixel((132, 116)) == GREEN
    assert not coverage(pixels, (68, 132)) and not coverage(pixels, (132, 132))
    nodes, pixels = render(results, 'outlines')
    assert [(s.get('stroke'), s.get('stroke-dasharray')) for s in nodes] == [('#0000ff', '50 50'), ('#ff0000', '60 30')]
    assert not coverage(pixels, (68, 100)) and not coverage(pixels, (132, 100))
    nodes, pixels = render(results, 'stretch', canvas='#000000', opacity='0.500')
    assert nodes[0].tag == NS + 'ellipse' and pixels.getpixel((0, 0)) == (0, 0, 0, 128)
    assert pixels.getpixel((120, 70)) == pixels.getpixel((30, 70)) == RED
    _, pixels = render(results, 'shape clip')
    assert pixels.getpixel((20, 68)) == RED and pixels.getpixel((179, 100)) == BLUE
    assert pixels.getpixel((100, 179)) == GREEN
    assert not any(coverage(pixels, p) for p in [(19, 68), (180, 100), (100, 180)])
    nodes, pixels = render(results, 'text arrow', canvas='none', literal=True)
    assert [n.text for n in nodes[:2]] == ['</text><script>&', 'ABC'] and '<script' not in results['text arrow'][SVG]
    assert pixels.crop((20, 40, 40, 60)).getbbox() and not pixels.crop((0, 40, 20, 60)).getbbox()
    assert pixels.crop((50, 70, 150, 95)).getbbox()
    assert nodes[2].tag == NS + 'polygon' and nodes[2].attrib['points'].split()[3] == '1440,1280'
    assert pixels.getpixel((100, 148)) == RED and not coverage(pixels, (100, 146)) and coverage(pixels, (157, 146))


def check_clipping(results):
    _, clipped = render(results, 'clipped')
    _, whole = render(results, 'unclipped')
    box = (20, 20, 180, 180)
    assert clipped.getbbox() == box
    # librsvg antialiases the diagonal slightly differently at the clip edges.
    diff = ImageChops.difference(clipped.crop(box), whole.crop(box))
    assert max(diff.getchannel('A').tobytes()) <= 10, 'clipping changed interior coverage'
    # Dash starts outside, diagonal crosses with both ends outside, markers
    # straddle the boundary (one with its center outside), and a thick stroke
    # sits on the top edge. Clamping vertices or dropping paths fails here.
    assert not coverage(clipped, (22, 148)) and clipped.getpixel((30, 148)) == RED
    assert clipped.getpixel((36, 113)) == GREEN and clipped.getpixel((175, 43)) == BLUE
    assert all(coverage(clipped, p) for p in [(26, 68), (100, 178), (60, 22)])
    for p in [(15, 148), (13, 68), (187, 116), (100, 188), (185, 43), (60, 17)]:
        assert coverage(whole, p) and not coverage(clipped, p), p
    render(results, 'outside', empty=True)
    _, pixels = render(results, 'equal units')
    assert pixels.size == (200, 120) and coverage(pixels, (60, 80))
    _, pixels = render(results, 'padded')
    assert pixels.size == (220, 240)
    assert all(coverage(pixels, p) for p in [(40, 205), (100, 130), (25, 130)])
    assert not coverage(pixels, (205, 130))


def check_axes(results):
    def labels(name):
        nodes, _ = render(results, name)
        return [node.text for node in nodes if node.tag == NS + 'text']

    assert results['axes history']['text/plain'] == '{Graphics, Graphics}'
    assert {'1', '2', '3', '4', '5', '6', '-1', '-0.5', '0.5'} <= set(labels('axes'))
    assert {'sin <x> & y', 'x', 'y'} <= set(labels('labels'))
    assert labels('title only') == ['title']
    assert '4' in labels('list axes')
    assert {'Title', 'x', 'y'} <= set(labels('point axes'))
    assert {'-4', '-3', '-2.5'} <= set(labels('negative axes'))
    assert labels('ticks') == ['0', 'π', '6.283185']
    assert {'</text><script>x</script>&', '<x>', 'y'} <= set(labels('injection'))
    assert '<script' not in results['injection'][SVG]
    _, image = render(results, 'title only')
    assert image.crop((100, 0, 260, 19)).getbbox(), 'missing title glyphs'
    nodes, image = render(results, 'origin')
    assert [node.get('points') for node in nodes[1:]] == ['200,1320 1800,1320', '520,200 520,1800']
    assert coverage(image, (52, 30)) and coverage(image, (90, 132))
    assert not coverage(image, (90, 90))
    nodes, image = render(results, 'single axis')
    assert len(nodes) == 2 and nodes[1].get('points') == '200,200 200,1800'
    assert coverage(image, (20, 70)) and not coverage(image, (90, 180))


def check_frames(results):
    nodes, pixels = render(results, 'grid')
    assert [n.get('points') for n in nodes[:3]] == ['320,0 320,1600', '800,0 800,1600', '0,1120 1600,1120']
    assert pixels.getpixel((52, 40)) == BLUE and pixels.getpixel((100, 40)) == RED
    assert pixels.getpixel((25, 132)) == RED and not coverage(pixels, (35, 132))
    assert pixels.getpixel((100, 132)) == GREEN, 'grid painted over disk'
    assert not coverage(pixels, (52, 19)) and pixels.getpixel((16, 68)) == GREEN, 'grid clipping leaked to data'
    nodes, _ = render(results, 'auto grid')
    assert len(nodes) > 3 and all(n.tag == NS + 'polyline' for n in nodes[:-1])
    nodes, pixels = render(results, 'bare frame')
    assert len(nodes) == 5 and all(coverage(pixels, p) for p in [(20, 80), (180, 80), (80, 20), (80, 180)])
    nodes, _ = render(results, 'frame')
    assert {'bottom', 'left', '1', '2'} <= {n.text for n in nodes}
    assert results['frame history']['text/plain'] == '{Graphics, Graphics}'
    nodes, pixels = render(results, 'framed plot', canvas='#ffffd9')
    assert pixels.size == (360, 222) and pixels.getpixel((0, 0)) == (255, 255, 217, 255)
    labels = [n.text for n in nodes if n.text]
    assert {'sine', 'x', 'y <&>', '-2', '-1', '-0.5', '0.5', '1', '2'} <= set(labels) and labels.count('0') == 2
    assert [n.text for n in nodes if n.get('transform')] == ['y <&>']
    # Grid is local to the clipped plot. Ticks meet each line at both outer frame edges.
    view = ET.fromstring(results['framed plot'][SVG])[1]
    left, top, width, height = (int(view.attrib[key]) for key in ('x', 'y', 'width', 'height'))
    right, bottom = left + width, top + height
    strokes = {n.get('points') for n in nodes if n.get('stroke') == '#606060'}
    assert view[-1].get('stroke') == '#0000ff' and len(view) > 3
    for line in list(view)[:-1]:
        assert line.get('stroke') == '#808080' and line.get('stroke-opacity') == '0.400'
        x, y, u, v = map(int, re.split('[, ]', line.attrib['points']))
        if x == u:
            p = left + x
            assert {f'{p},{top} {p},{top+40}', f'{p},{bottom} {p},{bottom-40}'} <= strokes
        else:
            p = top + y
            assert y == v and {f'{left},{p} {left+40},{p}', f'{right},{p} {right-40},{p}'} <= strokes
    nodes, pixels = render(results, 'four labels')
    assert [n.text for n in nodes if n.text] == ['bottom', 'top', 'left', 'right']
    assert [n.text for n in nodes if n.get('transform')] == ['left', 'right']
    assert pixels.crop((0, 70, 20, 150)).getbbox() and pixels.crop((340, 70, 360, 150)).getbbox()
    assert sum(n.get('stroke') == '#606060' for n in nodes) == 4, 'FrameTicks -> None still drew ticks'
    assert nodes[0].get('stroke') == '#ff0000' and nodes[0].get('stroke-dasharray') == '50 50'
    nodes, _ = render(results, 'list frame')
    assert {'a', 'b', '1', '2', '3'} <= {n.text for n in nodes}
    assert [n.get('stroke') for n in nodes[:3]] == ['#ff0000', '#ff0000', '#0000ff']


def check(client):
    results = headless.evaluate(client, CELLS, checkout=True, suppressed={'suppressed'})
    assert results['setting restored']['text/plain'] == 'True'
    assert results['history']['text/plain'] == '{Graphics, Graphics}'
    assert results['callback history']['text/plain'] == '{0, Graphics}'
    assert results['timeout']['text/plain'] == 'True'
    for name in ('numeric callback', 'radius callback', 'grid callback', 'frame callback', 'held label', *FALLBACK):
        assert set(results[name]) == {'text/plain', 'text/html'}, name
    assert 'image/png' in results['image'] and 'text/latex' in results['tex']
    assert results['recovery'] == results['curve']
    check_plots(results)
    check_primitives(results)
    check_shapes(results)
    check_clipping(results)
    check_axes(results)
    check_frames(results)
    print(f'{client}: {len(CELLS)} cells, SVG geometry, pixels, axes, grids, frames, clipping, history and fallbacks OK')
    return {name: data[SVG] for name, data in results.items() if SVG in data}


if __name__ == '__main__':
    first = check('cyllene')
    second = check('ersa')
    assert first == second, 'different SVG across clients'
