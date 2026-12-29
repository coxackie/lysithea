"""Compare automatic 3D output from the checkout with the Engine's original faces."""

import argparse
import json
import math
import re
import unicodedata
from collections import Counter
from pathlib import Path

import headless
from plotly.graph_objects import Figure

PLOTLY = headless.live.PLOTLY
# Read the previous symbolic result in a separate cell. Disable OutputForm's
# 89-column continuation markers so the numeric JSON is machine-readable.
SETUP = ' '.join('''
reference[g_] := Module[{gc, rows},
    gc = FirstCase[g, _GraphicsComplex, None, Infinity];
    If[gc === None, Return[<||>]];
    rows = Cases[gc[[2]], Polygon[p_] :> If[VectorQ[p], {p}, p], {0, Infinity}];
    <|"vertices" -> N[First[gc]], "faces" -> Join @@ rows,
      "lines" -> Cases[gc[[2]], Line[p_] :> p, {0, Infinity}]|>
];
SetOptions[$Output, PageWidth -> Infinity]; priorInternet = $AllowInternet; hits = 0;
axisName := (hits++; "evaluated"); Format[axisSymbol] := (hits++; "formatted");
'''.splitlines())

SINE = 'Plot3D[Sin[x y], {x,-2,2}, {y,-2,2}'
TORUS = 'ParametricPlot3D[{(2+Cos[v]) Cos[u],(2+Cos[v]) Sin[u],Sin[v]}, {u,0,2 Pi}, {v,0,2 Pi}'
TRIANGLE = 'Polygon[{{0,0,0},{2,0,0},{0,1,0}}]'
SCENES = {
    'sine': SINE + ']',
    'saddle': 'Plot3D[x^2-y^2, {x,-1,1}, {y,-1,1}]',
    'torus': TORUS + ']',
    'boundary': SINE + ', Mesh->None]',
    'plain-sine': SINE + ', Mesh->None, BoundaryStyle->None, PlotStyle->Red]',
    'plain-torus': TORUS + ', Mesh->None]',
    'tetrahedron': 'Graphics3D[GraphicsComplex[{{0,0,0},{2,0,0},{0,1,0},{0,0,3}},'
                   'Polygon[{{1,3,2},{1,2,4},{1,4,3},{2,3,4}}]]]',
    'concave': 'Graphics3D[GraphicsComplex[{{5,0,0},{5,3,0},{5,3,3},{5,1,1},{5,0,3}},'
               'Polygon[{5,4,3,2,1}]]]',
    'literal': 'Graphics3D[{Blue, Polygon[{{0,0,0},{1,0,0},{1,1,0},{0,1,0}}],'
               'Polygon[{{1,0,0},{2,0,0},{1,1,0}}]}]',
}
EXAMPLES = {
    'sine': SCENES['sine'],
    'labels': ('Plot3D[Cos[x] Sin[y], {x,-Pi,Pi}, {y,-Pi,Pi},\n'
               '  AxesLabel->{x,y,"height"}, Ticks->{{{-Pi,"−π"},{0,"0"},{Pi,"π"}},Automatic,{-1,0,1}},\n'
               '  Background->RGBColor[.94,.96,1], BoxRatios->{3,2,1}, Mesh->None,\n'
               '  PlotStyle->RGBColor[.18,.48,.78], ViewPoint->{2,-3,2}, ViewProjection->"Orthographic"]'),
    'unboxed': (TORUS + ',\n  Mesh->None, Axes->{True,False,True}, Boxed->False,\n'
                '  AxesLabel->{"X",None,"Z"}, Ticks->{Automatic,None,None}]'),
    'tetrahedron': SCENES['tetrahedron'],
}
PRESENTATION = {
    'labels': EXAMPLES['labels'], 'unboxed': EXAMPLES['unboxed'],
    'list': 'ListPlot3D[Table[Sin[i j],{i,1,6},{j,1,6}]]',
    'automatic': SINE + ', AxesLabel->Automatic, BoxRatios->Automatic, PlotRange->All]',
    'override': 'Show[' + SCENES['sine'] + ', Axes->False, Boxed->False, PlotRange->All]',
    'single': SINE + ', AxesLabel->"height", Ticks->None, PlotRange->{-3,3}]',
    'held': ('Graphics3D[' + TRIANGLE + ', Axes->True, AxesLabel->{HoldForm[axisName],axisSymbol,None},'
             'ViewVertical->{0.,0.,2.}, PlotRange->{{-Pi,Pi},Full,All}, Ticks->{{-Pi/2,0,Pi/2},None,None}]'),
    'partial': ('Graphics3D[' + TRIANGLE + ', Axes->{True,True,False}, Boxed->False, Background->GrayLevel[1/2],'
                'AxesLabel->{"α",HoldForm[b],None}, Ticks->{{-1,0,{1/2,"half"},2,3},{{0,""},{1,""}},None},'
                'PlotRange->{{0,2},All,Automatic}, PlotRangePadding->{None,{1/2,Scaled[1/4]},None},'
                'BoxRatios->{Automatic,Automatic,1}, ViewPoint->Front, ViewProjection->"Perspective"]'),
    'limits': ('Graphics3D[' + TRIANGLE + ', Axes->True, AxesLabel->{StringRepeat["α",64],None,None},'
               'Ticks->{Table[{n/63,StringRepeat["π",64]},{n,0,63}],None,None}, PlotRange->2]'),
    'overlay': ('Graphics3D[{' + TRIANGLE + ', Line[{{-3,0,0},{4,1,5}}]}, Axes->True, PlotRangePadding->None]'),
}
REJECT = {
    'bad sphere': 'Sphere[{0,0,0},-1]',
    'mixed': '{' + TRIANGLE + ',Text["unsupported",{0,0,0}]}',
    'alpha': '{Opacity[.5],' + TRIANGLE + '}',
    'translucent second face': '{Red,' + TRIANGLE + ',RGBColor[0,0,1,.5],' + TRIANGLE + '}',
    'edges': '{EdgeForm[Red],' + TRIANGLE + '}',
    'clipped': TRIANGLE + ',PlotRange->{{0,1},{0,1},{-1,1}}',
    'annotation': TRIANGLE + ',Epilog->{Text["important",{0,0}]}',
    'axes': TRIANGLE + ',Axes->{True,False}',
    'box flag': TRIANGLE + ',Boxed->1',
    'box ratios': TRIANGLE + ',BoxRatios->{1,0,2}',
    'translucent background': TRIANGLE + ',Background->RGBColor[1,0,0,.5]',
    'face grids': TRIANGLE + ',FaceGrids->All',
    'eye parallel to up': TRIANGLE + ',ViewPoint->{0,0,2}',
    'zero eye': TRIANGLE + ',ViewPoint->{0,0,0}',
    'nonfinite eye': TRIANGLE + ',ViewPoint->{Infinity,0,0}',
    'custom up': TRIANGLE + ',ViewVertical->{0,1,0}',
    'custom center': TRIANGLE + ',ViewCenter->{0,0,0}',
    'projection': TRIANGLE + ',ViewProjection->"Oblique"',
    'flat range': TRIANGLE + ',PlotRange->{0,0}',
    'clipped line': '{' + TRIANGLE + ',Line[{{0,0,0},{2,1,2}}]},PlotRange->{-1,1},PlotRangePadding->3',
    'negative padding': TRIANGLE + ',PlotRangePadding->-1',
    'infinite padding': TRIANGLE + ',PlotRangePadding->Scaled[1/2]',
    'styled title': TRIANGLE + ',Axes->True,AxesLabel->{Style["x",Bold],None,None}',
    'markup': TRIANGLE + ',Axes->True,AxesLabel->"<b>z</b>"',
    'tick control': TRIANGLE + ',Axes->True,Ticks->{{{0,"a\\nb"}},None,None}',
    'private glyph': TRIANGLE + ',Axes->True,AxesLabel->FromCharacterCode[16^^F800]',
    'long title': TRIANGLE + ',Axes->True,AxesLabel->StringRepeat["π",65]',
    'long tick': TRIANGLE + ',Axes->True,Ticks->{{{0,StringRepeat["α",65]}},None,None}',
    'tick count': TRIANGLE + ',Axes->True,Ticks->{Range[0,1,1/64],None,None}',
    'tick style': TRIANGLE + ',Axes->True,Ticks->{{{0,"zero",.1,Red}},None,None}',
    'tick function': TRIANGLE + ',Axes->True,Ticks->{Function[{lo,hi},hits++;{1}],None,None}',
    'delayed option': TRIANGLE + ',Axes->True,Ticks:>(hits++;Automatic)',
    'held title': TRIANGLE + ',Axes->True,AxesLabel->{HoldForm[hits++],None,None}',
    'pattern range': TRIANGLE + ',PlotRange->PatternTest[_,Function[hits++;True]]',
    'bad index': 'GraphicsComplex[{{0,0,0},{1,0,0},{0,1,0}},Polygon[{1,2,4}]]',
    'invalid block': 'GraphicsComplex[{{0,0,0},{1,0,0},{0,1,0}},Polygon[{{1,2,3},{3,1,4}}]]',
    'real index': 'GraphicsComplex[{{0,0,0},{1,0,0},{0,1,0}},Polygon[{{1,2,3},{1,3,2.}}]]',
    'complex coordinate': 'Polygon[{{0,0,0},{1,0,0},{0,1,Complex[0.,0.]}}]',
    'crossing block': 'GraphicsComplex[{{0,0,0},{1,0,0},{1,1,0},{0,1,0}},Polygon[{{1,2,3,4},{1,3,2,4}}]]',
    'excess references': 'GraphicsComplex[{{0,0,0},{1,0,0},{0,1,0}},Polygon[ConstantArray[{1,2,3},40001]]]',
    'excess triangles': 'GraphicsComplex[{{0,0,0},{1,0,0},{1,1,0},{0,1,0}},Polygon[ConstantArray[{1,2,3,4},20001]]]',
    'short vertex colors': 'GraphicsComplex[{{0,0,0},{1,0,0},{0,1,0}},Polygon[{1,2,3}],VertexColors->{Red,Blue}]',
    'bow tie': 'Polygon[{{0,0,0},{4,4,0},{0,3,0},{2,0,0}}]',
    'collapsed': 'Polygon[{{0,0,0},{1,1,1},{2,2,2}}]',
    'nonfinite': 'Polygon[{{0,0,0},{1,0,0},{0,1,Indeterminate}}]',
    'unbounded': 'Polygon[{{0,0,0},{1,0,0},{0,1,10^18}}]',
    'too many vertices': 'GraphicsComplex[ConstantArray[{0,0,0},20001], Polygon[{1,2,3}]]',
    'excess arity': 'Polygon[Table[{i,i^2,0},{i,17}]]',
    'collapsed line': '{' + TRIANGLE + ',Line[{{0,0,0},{0,0,0}}]}',
    'excess traces': '{' + TRIANGLE + ',Table[{GrayLevel[i/33],Line[{{0,0,0},{1,1,0}}]},{i,33}]}',
    # Each path alone fits, but the null gap is a sample too.
    'excess samples': 'GraphicsComplex[{{0,0,0},{1,0,0},{0,1,0}}, {Polygon[{1,2,3}],'
                      'Line[ConstantArray[Flatten[ConstantArray[{1,2},16384]],2]]}]',
}


def vector_area(points):
    # Double area projected onto YZ, ZX and XY. Translate first for stability.
    p = [[v-o for v, o in zip(row, points[0])] for row in points]
    return [math.fsum(a[i]*b[j] - b[i]*a[j] for a, b in zip(p, p[1:] + p[:1]))
            for i, j in ((1, 2), (2, 0), (0, 1))]


def edges(ids):
    return Counter(zip(ids, ids[1:] + ids[:1]))


def check_faces(name, vertices, faces, triangles):
    span = max(max(axis)-min(axis) for axis in zip(*vertices))
    cursor = collapsed = 0
    before, after = [], []
    for face in faces:
        indices = [i-1 for i in face]
        poly = [a for a, b in zip(indices, indices[1:] + indices[:1])
                if math.dist(vertices[a], vertices[b]) > span * 1e-13]
        reference = vector_area([vertices[i] for i in indices])
        before.append(abs(reference[2]))
        if len(poly) < 3:
            assert max(map(abs, reference)) <= 1e-12 * span**2
            collapsed += 1
            continue
        part = triangles[cursor:cursor+len(poly)-2]
        assert len(part) == len(poly)-2, (name, face)
        cursor += len(part)
        axis = max(range(3), key=lambda i: abs(reference[i]))
        directed = Counter()
        vectors = []
        for tri in part:
            assert set(tri) <= set(poly), (name, face, tri)
            directed.update(edges(tri))
            area = vector_area([vertices[i] for i in tri])
            assert reference[axis] * area[axis] > 0, (name, 'winding', face, tri)
            vectors.append(area)
            after.append(abs(area[2]))
        # Every original directed boundary edge once, internal diagonals paired.
        assert directed - Counter({(b, a): n for (a, b), n in directed.items()}) == edges(poly), (name, face)
        for expected, parts in zip(reference, zip(*vectors)):
            assert abs(expected - math.fsum(parts)) <= 1e-12 * span**2, (name, face)
    assert cursor == len(triangles)
    area = math.fsum(after) / 2
    if name in ('sine', 'plain-sine', 'saddle', 'boundary'):
        assert abs(area - math.fsum(before) / 2) < 1e-9
        assert abs(area - (4 if name == 'saddle' else 16)) < 1e-5
    return collapsed, area


def check_text(s):
    assert isinstance(s, str) and len(s.encode()) <= 128
    assert not any(c in '<>&$' or unicodedata.category(c).startswith('C') or
                   unicodedata.category(c) in ('Zl', 'Zp') for c in s)


def check_layout(name, figure):
    Figure(figure, skip_invalid=False)  # Validate the wire object, not a reconstructed subset.
    layout = figure['layout']
    scene = layout['scene']
    assert 'meta' not in scene and layout['meta']['sceneBox'] is (name not in ('unboxed', 'override', 'partial'))
    assert re.fullmatch('#[0-9a-f]{6}', scene['bgcolor'])
    assert scene['bgcolor'] == {'labels': '#f0f5ff', 'partial': '#808080'}.get(name, '#ffffff')
    camera = scene['camera']
    assert camera['center'] == dict(x=0, y=0, z=0) and camera['up'] == dict(x=0, y=0, z=1)
    assert camera['projection'] == {'type': 'orthographic' if name == 'labels' else 'perspective'}
    view = {'labels': (2, -3, 2), 'partial': (0, -2, 0)}.get(name, (1.3, -2.4, 2))
    assert all(math.isclose(camera['eye'][k], .65*v) for k, v in zip('xyz', view))
    ratios = {'labels': (3, 2, 1), 'partial': (2, 2, 1)}.get(name)
    if name in ('sine', 'saddle', 'plain-sine', 'boundary', 'list', 'override', 'single'):
        ratios = (1, 1, .4)
    if ratios:
        assert scene['aspectmode'] == 'manual' and scene['aspectratio'] == dict(zip('xyz', ratios))
    else:
        assert scene['aspectmode'] == 'data' and 'aspectratio' not in scene
    hidden = name in ('tetrahedron', 'concave', 'literal', 'override')
    visible = {'partial': 'xy', 'unboxed': 'xz'}.get(name, '' if hidden else 'xyz')
    ticked = {'partial': 'xy', 'unboxed': 'x', 'held': 'x', 'limits': 'x', 'single': ''}.get(name, visible)
    titles = {'labels': ('x', 'y', 'height'), 'unboxed': ('X', '', 'Z'), 'partial': ('α', 'b', ''),
              'automatic': ('x', 'y', ''), 'single': ('', '', 'height'), 'limits': ('α'*64, '', ''),
              'held': ('axisName', 'axisSymbol', '')}
    for k, title in zip('xyz', titles.get(name, ('', '', ''))):
        axis = scene[k + 'axis']
        assert axis['visible'] is axis['showline'] is (k in visible), (name, k)
        assert axis['showgrid'] is False and axis['title'] == {'text': title}
        check_text(axis['title']['text'])
        lo, hi = axis['range']
        assert math.isfinite(lo) and math.isfinite(hi) and lo < hi
        assert all(lo <= x <= hi for t in figure['data'] for x in t[k] if x is not None), (name, k)
        assert axis['showticklabels'] is (k in ticked and not (name == 'partial' and k == 'y'))
        if k not in ticked:
            assert axis['ticks'] == '' and not {'tickmode', 'tickvals', 'ticktext'}.intersection(axis)
            continue
        assert axis['ticks'] == 'outside' and axis['tickmode'] == 'array'
        assert 0 < len(axis['tickvals']) == len(axis['ticktext']) <= 64
        for value, text in zip(axis['tickvals'], axis['ticktext']):
            assert math.isfinite(value) and lo <= value <= hi
            check_text(text)
    x, y, z = (scene[k + 'axis'] for k in 'xyz')
    if name == 'sine':
        assert x['tickvals'] == [-2, -1, 0, 1, 2] and x['ticktext'] == ['-2', '-1', '0', '1', '2']
        assert all(math.isclose(abs(v), 2/.96) for v in x['range'])
    elif name == 'concave':
        assert all(math.isclose(v, expected) for v, expected in zip(x['range'], [-10/48, 10+10/48]))
    elif name == 'torus':
        # The first generated padding is 5% per side, not the later 2%.
        assert all(math.isclose(abs(v), 3/.9) for v in x['range'])
    elif name == 'labels':
        assert all(math.isclose(a, b) for a, b in zip(x['tickvals'], [-math.pi, 0, math.pi], strict=True))
        assert x['ticktext'] == ['−π', '0', 'π'] and z['tickvals'] == [-1, 0, 1]
    elif name == 'held':
        assert all(math.isclose(a, b) for a, b in zip(x['tickvals'], [-math.pi/2, 0, math.pi/2], strict=True))
    elif name == 'partial':
        assert x['tickvals'] == [0, .5, 2] and x['ticktext'] == ['0', 'half', '2']
        assert y['ticktext'] == ['', ''] and y['range'] == [-.5, 1.5] and z['range'] == [-1, 1]
    elif name == 'limits':
        assert x['ticktext'] == ['π'*64]*64 and x['range'] == y['range'] == z['range'] == [-2, 2]
    elif name == 'single':
        assert z['range'] == [-3, 3]
    elif name == 'overlay':
        assert x['range'] == [-3, 4] and z['range'] == [0, 5]


def check_scene(name, data, ref, *, max_ulps):
    assert data['text/plain'] == '-Graphics3D-' and set(data) == {'text/plain', PLOTLY}, (name, list(data))
    check_layout(name, data[PLOTLY])
    mesh, *overlays = data[PLOTLY]['data']
    assert mesh['type'] == 'mesh3d'
    vertices = list(zip(mesh['x'], mesh['y'], mesh['z'], strict=True))
    assert all(math.isfinite(x) for row in vertices for x in row)
    tris = list(zip(mesh['i'], mesh['j'], mesh['k'], strict=True))
    assert tris and all(type(i) is int and 0 <= i < len(vertices) for row in tris for i in row)
    if name == 'literal':
        assert mesh['color'] == '#0000ff' and len(tris) == 3 and not overlays
        # No GraphicsComplex to query here. Check the two literal polygons,
        # including their shared coordinates but distinct index ranges.
        assert vertices == [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0),
                            (1, 0, 0), (2, 0, 0), (1, 1, 0)]
        check_faces(name, vertices, [[1, 2, 3, 4], [5, 6, 7]], tris)
        return
    # The CLI parses structured numbers, but the independent JSON string passes
    # through untouched. Ersa's live JSON re-serialization can round by one ULP.
    difference = max(abs(x-y) / math.ulp(y) for row, original in zip(vertices, ref['vertices'], strict=True)
                     for x, y in zip(row, original, strict=True))
    assert difference <= max_ulps, (name, difference)
    collapsed, area = check_faces(name, vertices, ref['faces'], tris)
    paths = []
    for trace in overlays:
        assert trace['type'] == 'scatter3d' and trace['mode'] == 'lines'
        path = []
        for p in zip(trace['x'], trace['y'], trace['z'], strict=True):
            if p == (None, None, None):
                assert len(path) >= 2
                paths.append(path)
                path = []
            else:
                path.append(p)
        assert len(path) >= 2
        paths.append(path)
    assert paths == [[vertices[i-1] for i in line] for line in ref['lines']], name
    assert bool(paths) == (name in ('sine', 'saddle', 'torus', 'boundary'))
    if name == 'plain-sine':
        assert mesh['color'] == '#ff0000'
    print(f'{name}: {len(vertices)} vertices, {len(ref["faces"])} faces ({collapsed} collapsed), '
          f'{len(tris)} triangles, {len(paths)} paths, XY area sum {area:.8f}, max delta {difference:g} ULP')


def run(client):
    pairs = {}
    for name, code in SCENES.items():
        pairs[name] = code
        pairs['ref ' + name] = 'ExportString[reference[%], "RawJSON", "Compact" -> True]'
    cells = {'sandbox': headless.SANDBOX, 'setup': SETUP,
             'once': 'saved = (hits++; ' + SCENES['tetrahedron'] + ')',
             'history': '{hits,Head[saved],Head[%],SameQ[saved,%]}',
             'suppressed': 'saved;', **pairs, **PRESENTATION,
             'face blocks': 'Get["/tmp/lysithea/tests/mesh-blocks.wl"]',
             **{key: f'Graphics3D[{body}]' for key, body in REJECT.items()},
             'symbolic': 'Module[{s}, N[s] := (hits++; 1.); Graphics3D[Polygon[{{0,0,0},{s,0,0},{0,1,0}}]]]',
             'symbolic eye': 'Module[{s}, N[s] := (hits++; 1.); Graphics3D[' + TRIANGLE + ',ViewPoint->{s,1,2}]]',
             'timeout': ('Block[{WolframLanguageForJupyter`Mesh3D`scene}, '
                         'WolframLanguageForJupyter`Mesh3D`scene[_] := (Pause[7]; <||>); '
                         'WolframLanguageForJupyter`richData[saved] === <||>]'),
             'abort': ('Block[{WolframLanguageForJupyter`Mesh3D`scene}, '
                       'WolframLanguageForJupyter`Mesh3D`scene[_] := Abort[]; '
                       'CheckAbort[WolframLanguageForJupyter`richData[saved]; False, True]]'),
             'side effects': '{hits, priorInternet === $AllowInternet}',
             'after failure': 'saved',
             'two dimensions': 'Plot[Sin[x],{x,0,1}]', 'recovery': '6 * 7', 'no Qt': headless.NO_QT}
    results = headless.evaluate(client, cells, checkout=True, suppressed=('setup', 'suppressed'))
    assert results['history']['text/plain'] == '{1, Graphics3D, Graphics3D, True}'
    assert results['face blocks']['text/plain'] == 'True', results['face blocks']['text/plain']
    assert results['timeout']['text/plain'] == results['abort']['text/plain'] == 'True'
    assert results['side effects']['text/plain'] == '{1, True}'
    assert results['recovery']['text/plain'] == '42'
    assert 'image/svg+xml' in results['two dimensions'] and PLOTLY not in results['two dimensions']
    for name in (*REJECT, 'symbolic', 'symbolic eye'):
        assert set(results[name]) == {'text/plain', 'text/html'} and results[name]['text/plain'] == '-Graphics3D-', name
    for name in SCENES:
        check_scene(name, results[name], json.loads(results['ref ' + name]['text/plain']),
                    max_ulps=1 if client == 'ersa' else 0)
    for name in PRESENTATION:
        assert set(results[name]) == {'text/plain', PLOTLY}, name
        check_layout(name, results[name][PLOTLY])
    assert results['override'][PLOTLY]['data'] == results['sine'][PLOTLY]['data']
    assert results['once'] == results['tetrahedron'] == results['after failure']
    print(f'{client}: {len(SCENES)} geometry + {len(PRESENTATION)} presentation scenes (Plotly validated), '
          f'{len(REJECT)+2} fallbacks, history, suppression, 2D and recovery passed')
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--client', choices=('cyllene', 'ersa'), default='cyllene')
    parser.add_argument('--notebook', type=Path, help='write a new offline preview notebook, never overwrite')
    args = parser.parse_args()
    results = run(args.client)
    if args.notebook:
        # Keep one-trace examples first for viewers that cannot show overlays.
        cells = []
        order = sorted(SCENES, key=lambda name: len(results[name][PLOTLY]['data']) > 1)
        for number, name in enumerate(order, 1):
            output = dict(output_type='execute_result', data=results[name], metadata={}, execution_count=number)
            cells.append(dict(cell_type='code', id=name, source=SCENES[name], metadata={},
                              execution_count=number, outputs=[output]))
        kernel = json.loads((headless.TESTS.parent / 'src/kernel.json.in').read_text())
        spec = dict(name=headless.live.KERNEL, language=kernel['language'], display_name=kernel['display_name'])
        book = dict(nbformat=4, nbformat_minor=5, metadata=dict(kernelspec=spec), cells=cells)
        with args.notebook.open('x') as target:
            json.dump(book, target, allow_nan=False, separators=(',', ':'))
            target.write('\n')


if __name__ == '__main__':
    main()
