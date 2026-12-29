"""Validate geometry.ipynb offline. Add --run for one isolated checkout session."""

import math
import os
import re
import sys
import time
from collections import Counter
from itertools import product
from pathlib import Path

import nbformat
from plotly.graph_objects import Figure

import headless
import live
import protocol
from m4 import check_text, vector_area
from math_output import HTML, PLAIN, result

MESH = 'WolframLanguageForJupyter`Mesh3D`'
RED, GREEN, BLUE = '#ff0000', '#00ff00', '#0000ff'
GAP = (None, None, None)
TETRA = '{{0,0,0},{1,0,0},{0,1,0},{0,0,1}}'
FACES = '{{1,3,2},{1,2,4},{1,4,3},{2,3,4}}'


def rows(trace, keys='xyz'):
    return list(zip(*(trace[k] for k in keys), strict=True))


def color(value):
    assert isinstance(value, str) and re.fullmatch('#[0-9a-f]{6}', value), value


def number(v):
    return type(v) in (int, float) and math.isfinite(v)


def mesh_record(trace, points):
    triangles = rows(trace, 'ijk')
    assert 0 < len(points) <= 20000 and 0 < len(triangles) <= 40000
    for tri in triangles:
        assert all(type(i) is int and 0 <= i < len(points) for i in tri), tri
        assert len(set(tri)) == 3 and any(vector_area([points[i] for i in tri])), tri
    paint, = {'color', 'facecolor', 'vertexcolor'}.intersection(trace)
    if paint == 'color':
        color(trace[paint])
    else:
        assert len(trace[paint]) == (len(points) if paint == 'vertexcolor' else len(triangles))
        for rgb in trace[paint]:
            color(rgb)


def scatter_record(trace, points):
    assert trace['type'] == 'scatter3d' and trace['showlegend'] is False
    if trace['mode'] == 'markers':
        style = trace['marker']
        color(style['color'])
        assert number(style['size']) and 0 < style['size'] <= 64 and GAP not in points
        return 1
    assert trace['mode'] == 'lines'
    style = trace['line']
    color(style['color'])
    assert number(style['width']) and 0 < style['width'] <= 32
    start = paths = 0
    moving = False
    for i, point in enumerate(points + [GAP]):
        if point == GAP:
            assert i - start >= 2, (start, i)
            moving |= len(set(points[start:i])) > 1
            paths += 1
            start = i + 1
    assert moving
    return paths


def figure(data):
    assert set(data) == {PLAIN, live.PLOTLY} and data[PLAIN] == '-Graphics3D-', data.keys()
    fig = data[live.PLOTLY]
    Figure(fig, skip_invalid=False)
    scene = fig['layout']['scene']
    assert type(fig['layout']['meta']['sceneBox']) is bool
    color(scene['bgcolor'])
    limits = []
    for k in 'xyz':
        axis = scene[k + 'axis']
        lo, hi = axis['range']
        assert number(lo) and number(hi) and -1e9 <= lo < hi <= 1e9
        limits.append((lo, hi))
        check_text(axis['title']['text'])
        values, labels = axis.get('tickvals', []), axis.get('ticktext', [])
        assert len(values) == len(labels) <= 64
        for v, label in zip(values, labels):
            assert number(v) and lo <= v <= hi
            check_text(label)
    assert fig['data']
    scatter = samples = paths = 0
    for i, trace in enumerate(fig['data']):
        points = rows(trace)
        assert points
        for p in points:
            if p != GAP:
                assert all(number(v) and lo <= v <= hi for v, (lo, hi) in zip(p, limits)), p
        if trace['type'] == 'mesh3d':
            # Overlays share the vertex table. Not all its entries need appear in faces.
            assert i == 0 and GAP not in points
            mesh_record(trace, points)
        else:
            paths += scatter_record(trace, points)
            scatter += 1
            samples += len(points)
    assert scatter <= 32 and samples <= 65536 and paths <= 1024
    return fig


def demo(client=None):
    book = nbformat.read(Path(__file__).with_name('geometry.ipynb'), 4)
    nbformat.validate(book)
    assert book.metadata.kernelspec.name == live.KERNEL and nbformat.reads(nbformat.writes(book), 4) == book
    cells = [c for c in book.cells if c.cell_type == 'code']
    assert len(cells) >= 10, len(cells)
    history = []
    for count, cell in enumerate(cells, 1):
        assert cell.source.strip() and len(cell.outputs) == 1, count
        saved, = cell.outputs
        assert saved.output_type == 'execute_result' and saved.execution_count == cell.execution_count == count
        assert saved.metadata == {}
        figure(saved.data)
        if client is not None:
            data, _ = result(client, cell.source, count)
            figure(data)
            history.append([1, count, [cell.source, data[PLAIN]]])
    if client is not None:
        assert protocol.history(client, output=True) == history
    print(f'{len(cells)} geometry examples, one Plotly and plain result each, notebook round trip OK')
    return len(cells)


def delta(a, b):
    return tuple(x-y for x, y in zip(a, b, strict=True))


def dot(a, b):
    return math.fsum(x*y for x, y in zip(a, b, strict=True))


def direction(a, b):
    return tuple(x/math.dist(a, b) for x in delta(b, a))


def facets(mesh):
    p = rows(mesh)
    return [tuple(p[i] for i in tri) for tri in rows(mesh, 'ijk')]


def solid(mesh, volume, *, shells=1, tolerance=1e-10):
    # Only for the closed, genus-zero fixtures below. Pair indices, not nearby
    # coordinates: coincident but disconnected seam vertices are a defect here.
    points = rows(mesh)
    edges = Counter((a, b) for tri in rows(mesh, 'ijk') for a, b in zip(tri, tri[1:] + tri[:1]))
    assert len(set(points)) == len(points) and {a for a, b in edges} == set(range(len(points)))
    assert all(n == edges[b, a] == 1 for (a, b), n in edges.items()), 'open or inconsistently wound mesh'
    faces = facets(mesh)
    assert len(points) - len(edges)//2 + len(faces) == 2*shells
    # The sign distinguishes a completely inside-out surface, even at a bend
    # or arrow shoulder where a centroid-based normal test would be wrong.
    signed = math.fsum(dot(f[0], vector_area(f)) for f in faces) / 6
    assert math.isclose(signed, volume, rel_tol=tolerance), (signed, volume)
    return set(points), faces


def solids(draw):
    for code, centers, radius in (('Sphere[]', [(0, 0, 0)], 1),
                                  ('Sphere[{{0,0,0},{2,0,0}},0.7]', [(0, 0, 0), (2, 0, 0)], .7)):
        mesh, = draw('Graphics3D[' + code + ']')['data']
        points, faces = solid(mesh, len(centers)*4*math.pi*radius**3/3, shells=len(centers), tolerance=.04)
        for center in centers:
            shell = {p for p in points if math.isclose(math.dist(p, center), radius)}
            assert len(shell)*len(centers) == len(points)
            for f in faces:
                if f[0] in shell:
                    assert shell.issuperset(f) and dot(vector_area(f), delta(f[0], center)) > 0
    mesh, = draw('Graphics3D[Cuboid[{3,-1,5},{1,2,1}]]')['data']
    points, _ = solid(mesh, 24)
    assert points == set(product((1, 3), (-1, 2), (1, 5)))
    # Polyhedron preserves the supplied winding. Tetrahedron must handle either determinant sign.
    for code in ('Polyhedron[' + TETRA + ',' + FACES + ']', 'Tetrahedron[' + TETRA + ']',
                 'Tetrahedron[{{0,0,0},{0,1,0},{1,0,0},{0,0,1}}]'):
        mesh, = draw('Graphics3D[' + code + ']')['data']
        points, _ = solid(mesh, 1/6)
        assert points == {(0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1)}
    print('Sphere centers and radii, reversed cuboid, polyhedron and both tetrahedron orientations OK')


def cap(faces, center, outward, radius):
    fan = [f for f in faces if center in f]
    rim = {p for f in fan for p in f} - {center}
    assert len(rim) == len(fan) > 2
    for p in rim:
        assert abs(dot(delta(p, center), outward)) < 1e-10 and math.isclose(math.dist(p, center), radius)
    areas = [dot(vector_area(f), outward)/2 for f in fan]
    assert min(areas) > 0 and math.isclose(sum(areas), math.pi*radius**2, rel_tol=.03)
    return rim


def sweeps(draw):
    a, b, c = (1, 2, 0), (0, 0, 2), (2, 1, 4)
    radius = .4
    axis = '{{1,2,0},{0,0,2}}'
    for kind in ('Cylinder', 'Cone', 'Tube'):
        mesh, = draw('Graphics3D[' + kind + '[' + axis + ',.4]]')['data']
        volume = math.pi*radius**2*math.dist(a, b) / (3 if kind == 'Cone' else 1)
        points, faces = solid(mesh, volume, tolerance=.03)
        rim = cap(faces, a, direction(b, a), radius)
        if kind != 'Cone':
            rim |= cap(faces, b, direction(a, b), radius)
        assert points == rim | {a, b}

    mesh, = draw('Graphics3D[Tube[{{1,2,0},{0,0,2},{2,1,4}},.4]]')['data']
    points, faces = solid(mesh, math.pi*radius**2*(math.dist(a, b)+math.dist(b, c)), tolerance=.03)
    start = cap(faces, a, direction(b, a), radius)
    end = cap(faces, c, direction(b, c), radius)
    joint = points - start - end - {a, c}
    assert len(joint) == len(start) == len(end)
    # The shared miter lies in the bisector plane and on BOTH cylinders.
    u, v = direction(a, b), direction(b, c)
    for p in joint:
        d = delta(p, b)
        assert abs(dot(d, u) + dot(d, v)) < 1e-10
        assert all(math.isclose(dot(d, d) - dot(d, axis)**2, radius**2) for axis in (u, v))

    for path, r in (('{{0,0,0},{1,1,1}}', math.sqrt(3)/60), ('Tube[{{0,0,0},{1,1,1}},.04]', .04)):
        mesh, = draw('Graphics3D[Arrow[' + path + ']]')['data']
        # 80% shaft plus a 20% cone with three times the radius.
        points, faces = solid(mesh, math.pi*r*r*math.sqrt(3)*(.8 + .2*9/3), tolerance=.03)
        base, tip, neck = (0, 0, 0), (1, 1, 1), (.8, .8, .8)
        rim = cap(faces, base, direction(tip, base), r)
        shoulder = points - rim - {base, tip}
        assert tip in points and len(shoulder) == 2*len(rim)
        assert all(abs(dot(delta(p, neck), tip)) < 1e-10 for p in shoulder)
        for size in (r, 3*r):
            assert sum(math.isclose(math.dist(p, neck), size) for p in shoulder) == len(rim)
    print('Closed, outward oblique caps, cone tip, shared tube miter and arrow shoulders OK')


def scatter(draw):
    point, = draw('Graphics3D[Point[{1,1,1}]]')['data']
    assert rows(point) == [(1, 1, 1)] and point['marker'] == {'color': '#dddddd', 'size': 6}
    cloud, = draw('Graphics3D[{Red,AbsolutePointSize[9],Point[{{0,1,1},{1,1,0},{0,2,3}}]}]')['data']
    assert rows(cloud) == [(0, 1, 1), (1, 1, 0), (0, 2, 3)] and cloud['marker'] == {'color': RED, 'size': 9}
    line, = draw('Graphics3D[Line[{{1,0,0},{0,1,0},{0,0,1}}]]')['data']
    assert rows(line) == [(1, 0, 0), (0, 1, 0), (0, 0, 1)] and line['line'] == {'color': '#dddddd', 'width': 1}
    line, dots = draw('Graphics3D[GraphicsComplex[{{0,0,0},{1,0,0},{1,1,0},{0,1,0}},'
                      '{Line[{1,2,3,4,1}],Point[{1,2,3,4}]}]]')['data']
    square = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
    assert line['mode'] == 'lines' and rows(line) == square + square[:1]
    assert dots['mode'] == 'markers' and rows(dots) == square
    curve, = draw('ParametricPlot3D[{Cos[t],Sin[t],t/3},{t,0,4 Pi}]')['data']
    assert curve['mode'] == 'lines' and min(curve['z']) < .01 and max(curve['z']) > 4
    assert all(math.dist((x, y), (math.cos(3*z), math.sin(3*z))) < 1e-9 for x, y, z in rows(curve))

    fig = draw('Graphics3D[{Blue,AbsoluteThickness[2],PointSize[1/40],Point[{-2,1,0}],'
               'GraphicsComplex[{{0,0,0},{2,0,0},{2,1,3}},{{Red,Polygon[{1,2,3}]},Line[{{1,2},{3,2}}],Point[3]}],'
               '{Green,AbsolutePointSize[4],Point[{4,1,-1}]},Point[{5,1,0}]},PlotRangePadding->None]')
    mesh, line, first, second, last = fig['data']
    a, b, c = (0, 0, 0), (2, 0, 0), (2, 1, 3)
    assert facets(mesh) == [(a, b, c)] and mesh['color'] == RED
    assert rows(line) == [a, b, GAP, c, b] and line['line'] == {'color': BLUE, 'width': 2}
    assert rows(first) == [(-2, 1, 0), c] and rows(second) == [(4, 1, -1)] and rows(last) == [(5, 1, 0)]
    assert first['marker'] == last['marker'] == {'color': BLUE, 'size': 9}
    assert second['marker'] == {'color': GREEN, 'size': 4}
    assert [fig['layout']['scene'][k + 'axis']['range'] for k in 'xyz'] == [[-2, 5], [0, 1], [-1, 3]]
    print('Standalone markers, lines and helix; mixed offsets, gaps, grouping, style scope and ranges OK')


def paint(draw):
    mesh, = draw('Graphics3D[{Red,Sphere[],Blue,Cuboid[{2,0,0}]}]')['data']
    assert set(mesh['facecolor']) == {RED, BLUE}
    for f, rgb in zip(facets(mesh), mesh['facecolor'], strict=True):
        assert all(x <= 1 if rgb == RED else x >= 2 for x, y, z in f)
    mesh, = draw('Graphics3D[{Red,Polygon[{{0,0,0},{1,0,0},{1,1,0},{0,1,0}}],'
                 'Green,Polygon[{{0,0,1},{1,0,1},{2,0,1}}],Blue,Polygon[{{0,0,2},{1,0,2},{0,1,2}}]}]')['data']
    assert mesh['facecolor'] == [RED, RED, BLUE]  # quad, collapsed triangle, triangle
    mesh, = draw('Graphics3D[GraphicsComplex[{{0,0,0},{1,0,0},{0,1,0}},Polygon[{1,2,3}],'
                 'VertexColors->{Red,Green,Blue}]]')['data']
    palette = dict(zip(rows(mesh), mesh['vertexcolor'], strict=True))
    assert palette == {(0, 0, 0): RED, (1, 0, 0): GREEN, (0, 1, 0): BLUE}
    mesh, *_ = draw('Plot3D[{Sin[x],Cos[y]},{x,-2,2},{y,-2,2},Mesh->None]')['data']
    # Identify the sheets by their equations, not the Engine's palette or sample count.
    sheets = {rgb: set() for rgb in set(mesh['facecolor'])}
    assert len(sheets) == 2
    for f, rgb in zip(facets(mesh), mesh['facecolor'], strict=True):
        sheets[rgb].update(f)
    matches = set()
    for sheet in sheets.values():
        sine = all(abs(z-math.sin(x)) < 1e-8 for x, y, z in sheet)
        cosine = all(abs(z-math.cos(y)) < 1e-8 for x, y, z in sheet)
        matches.add((sine, cosine))
    assert matches == {(True, False), (False, True)}, matches
    print('Solid and triangulated face colors, explicit vertex palette and distinct Plot3D sheets OK')


def fallback(reject):
    for body in (
        'Sphere[{0,0,0},-1]', 'Cuboid[{0,0,0},{1,0,2}]', 'Cylinder[{{1,2,3},{1,2,3}},1]',
        'Cone[{{0,0,0},{1,2,3}},0]', 'Tube[{{0,0,0},{1,1,1}},{1,2}]', 'Tube[{{0,0,0},{1,0,0},{0,0,0}},.1]',
        'Tube[{{0,0,0},{2,0,0},{1,0,0}},.1]', 'Tube[{{0,0,0},{1,0,0},{1,1,0}},2]',
        'Arrow[{{0,0,0},{1,1,1},{2,1,0}}]', 'Tetrahedron[]', 'Tetrahedron[{{0,0,0},{1,0,0},{0,1,0},{1,1,0}}]',
        'Polyhedron[' + TETRA + ',{{1,3,2},{1,2,4},{1,4,3},{3,1,4}}]',
        'Polyhedron[Append[' + TETRA + ',{9,9,9}],' + FACES + ']',
        'Polyhedron[' + TETRA + ',{{1,2,3},{1,2,4},{1,4,3},{2,3,4}}]',
        '{Cuboid[{0,0,0},{1,1,2*^-12}],Point[{30,0,0}]}',
        'Cylinder[{{1,2,0},{0,0,2}},.4],PlotRange->{All,{-1,2.298},All}',
        '{AbsolutePointSize[10^-50],Point[{0,0,0}]}',
        'GraphicsComplex[' + TETRA + ',{Polygon[{1,2,3}],Line[{1,4}]},VertexColors->{Red,Blue,Green,Red}]',
        '{Opacity[.4],Sphere[]}', '{Sphere[],Text["A",{0,0,2}]}', '{Point[{0,0,0}],Line[{{1,1,1},{1,1,1}}]}',
        '{Cuboid[],AbsolutePointSize[65],Point[{1,2,3}]}', 'GraphicsComplex[' + TETRA + ',Point[5]]',
        'GraphicsComplex[' + TETRA + ',Polygon[{1,2,3}],VertexColors->{Red,Blue}]',
        'GraphicsComplex[' + TETRA + ',{Polygon[{1,2,3}],Point[4]},VertexColors->{Red,Blue,Green,Red}]',
        'GraphicsComplex[' + TETRA + ',{Red,Polygon[{1,2,3}],Blue,Polygon[{1,2,4}]},VertexColors->{Red,Blue,Green,Red}]',
        'GraphicsComplex[' + TETRA + ',Polygon[{1,2,3}],VertexColors->{Red,Blue,Green,RGBColor[1,0,0,.5]}]',
        'GraphicsComplex[' + TETRA + ',Polygon[{1,2,3}],VertexNormals->{{0,0,1}}]',
        '{Sphere[],Point[{5,0,0}]},PlotRange->2,PlotRangePadding->10', 'Point[{10^9+1,0,0}]',
    ):
        reject('Graphics3D[' + body + ']')
    print('Invalid solids, paths, indices, incompatible paint, clipping and unsupported children fall back whole OK')


def bounds(draw, reject):
    groups = 'Graphics3D[{Line[{{0,0,0},{1,1,1}}],Table[{GrayLevel[j/32],Point[{j,0,0}]},{j,%d}]}]'
    assert len(draw(groups % 31)['data']) == 32
    reject(groups % 32)
    paths = 'Graphics3D[GraphicsComplex[{{0,0,0},{1,1,1}},{Line[ConstantArray[{1,2},%d]],Point[1]}]]'
    line, point = draw(paths % 1023)['data']
    assert rows(line).count(GAP) == 1022 and rows(point) == [(0, 0, 0)]
    reject(paths % 1024)
    # Two paths occupy five samples including the gap. Share the remaining budget with markers.
    samples = 'Graphics3D[GraphicsComplex[{{0,0,0},{1,1,1}},{Line[{{1,2},{2,1}}],Point[ConstantArray[1,%d]]}]]'
    line, point = draw(samples % 65531)['data']
    assert len(line['x']) == 5 and len(point['x']) == 65531
    reject(samples % 65532)
    for code in ('Graphics3D[Sphere[Table[{j,0,0},{j,76}]]]', 'Graphics3D[Tube[Table[{j,0,0},{j,1250}],.1]]',
                 'Graphics3D[Point[Table[{j,0,0},{j,20001}]]]', 'Graphics3D[Nest[List,Point[{0,0,0}],50]]',
                 'Graphics3D[Point[{0,0,0}],Method->Range[250001]]'):
        reject(code)
    print('Shared trace, path and sample limits including gaps; solid, vertex, depth and input budgets OK')


def safety(probe, reject):
    probe('geoHits=0; N[geoUnsafe]:=(geoHits++;1.); geoTicks[_,_]:=(geoHits++;{0});'
          'N[geoUnsafe];geoTicks[0,1];geoHits', ['2'])
    probe('geoHits=0;geoName/:SymbolName[geoName]:=(geoHits++;"trap");')
    for code in ('Graphics3D[Sphere[{0,0,0},geoUnsafe]]', 'Graphics3D[Point[{geoUnsafe,0,0}]]',
                 'Graphics3D[Tube[{{1,2,3},{0,0,0}},geoUnsafe]]',
                 'Graphics3D[GraphicsComplex[' + TETRA + ',Polygon[{1,2,3}],VertexColors:>(geoHits++;{})]]',
                 'Graphics3D[Sphere[],Axes->True,Ticks->{geoTicks,None,None}]',
                 'Graphics3D[Sphere[],AxesLabel->HoldForm[geoHits++]]',
                 'Graphics3D[Sphere[],AxesLabel->HoldForm[Rational[++geoHits,2]]]',
                 'Graphics3D[Sphere[],AxesLabel->HoldForm[geoName]]',
                 'Graphics3D[Sphere[],AxesLabel->HoldForm[HoldForm[Evaluate[geoHits++]]]]',
                 'Graphics3D[Cuboid[],PlotRange:>(geoHits++;All)]'):
        reject(code)
    probe('geoHits', ['0'])
    print('Numeric, held label, callback and delayed option tripwires OK')


def history(client, count):
    import m10

    m10.evaluate(client, 'Clear[x,y,t];geoSamples=0;geoBuilds=0;geoInternet=$AllowInternet;'
                 'geoSample[u_?NumericQ,v_?NumericQ]:=(geoSamples++;Sin[u v]);', count)
    code = ('geoLine=$Line;geoBuilds++;geoSaved=Plot3D[geoSample[x,y],{x,-2,2},{y,-2,2},'
            'ColorFunction->"Rainbow",Mesh->None];geoBaseline=geoSamples;geoSaved')
    count += 1
    data, expressions = result(client, code, count, user_expressions={'again': 'geoSaved'})
    mesh, *_ = figure(data)['data']
    assert len(set(mesh['vertexcolor'])) > 2 and all(abs(z-math.sin(x*y)) < 1e-8 for x, y, z in rows(mesh))
    assert expressions['again'] == {'status': 'ok', 'metadata': {}, 'data': data}
    reply, _, _ = protocol.execute(client, 'geoCopy=geoSaved', count, silent=True,
                                   user_expressions={'last': '%', 'copy': 'geoCopy'})
    for key in ('last', 'copy'):
        assert reply['user_expressions'][key]['data'] == {PLAIN: data[PLAIN]}
    m10.evaluate(client, '{Head[%],Out[geoLine]===geoSaved,geoBuilds,geoBaseline>0,geoSamples===geoBaseline}',
                 count, ['{Graphics3D, True, 1, True, True}'])
    assert protocol.history(client, output=True)[-1] == [1, count, [code, data[PLAIN]]]
    print('Plot3D vertex paint, symbolic history, rich and silent expressions without resampling OK')
    return count


def recovery(manager, client, count, probe, reject, draw):
    # Stall just one radius inside the real preview budget in this disposable kernel.
    probe('geoEntered=0;' + MESH + 'solidRadius[424242]:=(geoEntered++;Pause[7];1.);')
    code = 'Graphics3D[Sphere[{0,0,0},424242]]'
    protocol.execute(client, code, count, silent=True, user_expressions={'slow': code})
    probe(code + ';')
    probe('geoEntered', ['0'])
    reject(code)
    parent = client.execute(code, allow_stdin=False, store_history=False)
    _, results, streams = protocol.execution(client, parent, code, count, error='KeyboardInterrupt',
                                             on_input=lambda: (time.sleep(.1), manager.interrupt_kernel()))
    assert not results and not streams
    probe('geoEntered', ['2'])
    mesh, = draw('Graphics3D[Cuboid[]]')['data']
    solid(mesh, 1)
    probe('{$AllowInternet===geoInternet,Out[geoLine]===geoSaved,geoSamples===geoBaseline}', ['{True, True, True}'])
    print('Silent and suppressed conversion skipped, timeout, interruption and mesh recovery OK')


def check(manager, client, isolated):
    import m10

    assert isolated
    assert Path(manager.kernel_spec.resource_dir) == Path(os.environ['JUPYTER_PATH']) / 'kernels' / live.KERNEL
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    assert info['implementation'] == 'Lysithea' and info['implementation_version'] == live.VERSION
    m10.evaluate(client, headless.SANDBOX, 0, ['{False, False, Null}'])
    pid, licenses = protocol.read(client, '{$ProcessID,$LicenseProcesses}')
    assert licenses == 1 and list(live.running_kernels()) == [pid]
    count = history(client, demo(client))
    prior = protocol.history(client, output=True)

    def probe(code, expected=()):
        m10.evaluate(client, code, count, expected)

    def show(code):
        return result(client, code, count, store_history=False)[0]

    def draw(code):
        data = show(code)
        assert live.PLOTLY in data, (code, data.keys())
        return figure(data)

    def reject(code):
        data = show(code)
        assert set(data) == {PLAIN, HTML} and data[PLAIN] == '-Graphics3D-' and data[HTML], (code, data.keys())

    solids(draw)
    sweeps(draw)
    scatter(draw)
    paint(draw)
    fallback(reject)
    bounds(draw, reject)
    safety(probe, reject)
    recovery(manager, client, count, probe, reject, draw)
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
