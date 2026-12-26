"""M2.5-D/E: verify the actual Jupyter animations and compare plot frames with static SVGs."""

import argparse
import base64
import hashlib
import json
import subprocess
import sys
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory

import headless
from PIL import Image

GRAY = [(n, n, n, 255) for n in (0, 102, 255)]
RGB = [(255, 0, 0, 255), (0, 255, 0, 255), (0, 0, 255, 255)]
CELLS = {
    'sandbox': headless.SANDBOX,
    'setup': 'priorInternet = $AllowInternet; frames = Table[Image[ConstantArray[n,{8,12}]],{n,{0.,0.4,1.}}];',
    'animated': 'a = AnimatedImage[frames, FrameRate -> 5]',
    'animated history': '{Head[a],Head[%],a["FrameRate"]}',
    'list': 'b = ListAnimate[frames,5]',
    'list history': '{Head[b],Head[%]}',
    'rate option': 'ListAnimate[frames, AnimationRate -> 5]',
    'default image': 'AnimatedImage[frames]',
    'default list': 'ListAnimate[frames]',
    'duration': 'AnimatedImage[frames, DefaultDuration -> 1]',
    'rgb': ('rgb=Table[Image[ConstantArray[n,{9,13}],ColorSpace->"RGB"],{n,IdentityMatrix[3]}]; '
            'AnimatedImage[rgb, FrameRate -> 8]'),
    'repeated': 'ListAnimate[{First[frames],First[frames],Last[frames]},10]',
    'suppressed': 'a; b;',
    'static': 'First[frames]',
    'ordinary list': 'frames',
    'mixed': 'ListAnimate[{First[frames],42},5]',
    'dimensions': 'ListAnimate[{First[frames], First[rgb]},5]',
    'too fast': 'AnimatedImage[frames, FrameRate -> 60]',
    'too many': 'ListAnimate[Table[frames[[1+Mod[i,3]]], {i,101}],5]',
    'too wide': 'ListAnimate[Table[Image[ConstantArray[n,{1,8193}]], {n,{0.,1.}}],5]',
    'pixel budget': 'big=Image[ConstantArray[0,{512,512}],"Byte"]; ListAnimate[ConstantArray[big,65],5]',
    'first plot': ('plots=Table[Plot[Sin[x+t],{x,0,2 Pi}],{t,0,6,.2}]; First[plots]'),
    'middle plot': 'plots[[16]]',
    'last plot': 'Last[plots]',
    'plot movie': 'movie=ListAnimate[plots,10]',
    'plot history': '{Head[movie],Head[%],Head[First[plots]]}',
    'plot suppressed': 'movie;',
    'small plots': ('small=Table[Plot[x+t,{x,0,1},AxesLabel->{x,"y"},PlotLabel->"π & <x>",'
                    'PlotRange->{0,4},ImageSize->200],{t,3}];ListAnimate[small,AnimationRate->5]'),
    'first small': 'First[small]',
    'last small': 'Last[small]',
    'plain plots': 'small',
    'mixed plots': 'ListAnimate[{First[small],First[frames]}]',
    'unequal plots': 'ListAnimate[{First[small],First[plots]}]',
    'shapes': ('shapes=Table[Graphics[{Blue,Disk[{t,1},.4],Circle[{2,1},.8],Rectangle[{0,0},{1,.2}],'
               'Arrow[{{0,2},{2,2}}],Text["A",{2,1}]},PlotRange->{{0,3},{0,3}},ImageSize->180,'
               'Background->LightYellow],{t,{1,2}}];ListAnimate[shapes,5]'),
    'first shapes': 'First[shapes]',
    'last shapes': 'Last[shapes]',
    'transparent': ('clear=Table[Graphics[{Red,Disk[{t,1},.5]},PlotRange->{{0,3},{0,3}},'
                    'ImageSize->120,Background->None],{t,{1,2}}]; ListAnimate[clear,5]'),
    'first clear': 'First[clear]',
    'last clear': 'Last[clear]',
    'unsupported plot': ('ListAnimate[{First[small],Graphics[Point[{0,0}],ImageSize->{200,124},'
                         'Frame->{{True,False},{True,False}}]}]'),
    'plot budget': 'ListAnimate[ConstantArray[Graphics[Point[{0,0}],ImageSize->2048],5]]',
    'held plot': 'plotHits=0; movie /. _Graphics :> Graphics[Point[{(plotHits++;1),1}]]',
    'numeric plot': 'N[special]:=(plotHits++;0.); movie /. _Graphics :> Graphics[Point[{special,1}]]',
    'held disk': 'movie /. _Graphics :> Graphics[Disk[{(plotHits++;1),1}],Background->GrayLevel[1]]',
    'plot untouched': 'plotHits',
    'converter gone': 'Processes[] === {}',
    'manipulate': 'hits=0; Manipulate[(hits++; frames[[i]]),{i,1,3,1}]',
    'untouched': 'hits',
    'recovery': 'a',
    'setting restored': 'priorInternet === $AllowInternet',
    'arithmetic': '6*7',
    'no Qt': headless.NO_QT,
}
FALLBACK = ('ordinary list', 'mixed', 'dimensions', 'too fast', 'too many', 'too wide',
            'pixel budget', 'plain plots', 'mixed plots', 'unequal plots', 'unsupported plot', 'plot budget',
            'held plot', 'held disk', 'numeric plot', 'manipulate')


def decode(data, count, milliseconds, size, probes):
    assert set(data) == {'text/plain', 'image/png'} and data['text/plain']
    payload = base64.b64decode(data['image/png'], validate=True)
    assert payload[24] == 8, 'expected 8-bit PNG'
    pixels = []
    with Image.open(BytesIO(payload)) as image:
        assert image.format == 'PNG' and image.size == size and not image.info.get('default_image')
        assert getattr(image, 'n_frames', 1) == count
        for index in range(count):
            image.seek(index)
            pixels.append(image.convert('RGBA').tobytes())
            assert abs(image.info['duration'] - milliseconds) < 0.01, image.info
    if probes:
        expected = [hashlib.sha256(rgba).hexdigest() for rgba in pixels]
        with TemporaryDirectory(prefix='lysithea-apng-') as tmp:
            path = Path(tmp) / 'result.png'
            path.write_bytes(payload)
            for probe in probes:
                output = subprocess.check_output([probe, path], timeout=15)
                header, *frames, end = map(json.loads, output.splitlines())
                assert header['mime'] in ('image/png', 'image/apng') and end == {'end': 'eof'}
                assert (header['width'], header['height']) == size
                assert [f['sha256'] for f in frames] == expected
                assert all(abs(f['delay_us'] / 1000 - milliseconds) < 1 for f in frames), frames
    return pixels


def check_image(data, colors, milliseconds, size, probes):
    pixels = decode(data, len(colors), milliseconds, size, probes)
    for index, color in enumerate(colors):
        assert pixels[index] == bytes(color) * (size[0] * size[1]), index


def check_plots(results, name, count, milliseconds, size, probes, samples):
    pixels = decode(results[name], count, milliseconds, size, probes)
    assert len(set(pixels)) == count, name
    for index, cell in samples.items():
        svg = results[cell]['image/svg+xml'].encode()
        png = subprocess.check_output(['rsvg-convert'], input=svg, timeout=5)
        with Image.open(BytesIO(png)) as image:
            assert image.size == size
            assert image.convert('RGBA').tobytes() == pixels[index], (name, index)


def check(client, probes):
    results = headless.evaluate(client, CELLS, checkout=True, suppressed={'setup', 'suppressed', 'plot suppressed'})
    assert results['animated history']['text/plain'] == '{AnimatedImage, AnimatedImage, 5}'
    assert results['list history']['text/plain'] == '{Manipulate, Manipulate}'
    assert results['plot history']['text/plain'] == '{Manipulate, Manipulate, Graphics}'
    assert results['converter gone']['text/plain'] == 'True'
    assert results['plot untouched']['text/plain'] == results['untouched']['text/plain'] == '0'
    assert results['arithmetic']['text/plain'] == '42'
    assert results['setting restored']['text/plain'] == 'True'
    for name in FALLBACK:
        assert set(results[name]) == {'text/plain', 'text/html'}, name
    with Image.open(BytesIO(base64.b64decode(results['static']['image/png'], validate=True))) as still:
        assert getattr(still, 'n_frames', 1) == 1
    for name in ('animated', 'list', 'rate option', 'recovery'):
        check_image(results[name], GRAY, 200, (12, 8), probes)
    check_image(results['default image'], GRAY, 40, (12, 8), probes)
    check_image(results['default list'], GRAY, 100, (12, 8), probes)
    check_image(results['duration'], GRAY, 1000 / 3, (12, 8), probes)
    check_image(results['rgb'], RGB, 125, (13, 9), probes)
    check_image(results['repeated'], [GRAY[0], GRAY[0], GRAY[2]], 100, (12, 8), probes)
    check_plots(results, 'plot movie', 31, 100, (360, 222), probes,
                {0: 'first plot', 15: 'middle plot', 30: 'last plot'})
    check_plots(results, 'small plots', 3, 200, (200, 124), probes, {0: 'first small', 2: 'last small'})
    check_plots(results, 'shapes', 2, 200, (180, 180), probes, {0: 'first shapes', 1: 'last shapes'})
    check_plots(results, 'transparent', 2, 200, (120, 120), probes, {0: 'first clear', 1: 'last clear'})
    print(f'{client}: {len(CELLS)} cells, 13 APNGs; pixels, timing, history, suppression and fallbacks OK', flush=True)


def check_without_converter():
    cells = {key: CELLS[key] for key in ('sandbox', 'first plot', 'plot movie', 'setup', 'animated',
                                          'converter gone', 'arithmetic', 'no Qt')}
    results = headless.evaluate('cyllene', cells, checkout=True, hide_converter=True, suppressed={'setup'})
    assert set(results['plot movie']) == {'text/plain', 'text/html'}
    assert 'image/svg+xml' in results['first plot'] and 'image/png' in results['animated']
    assert results['converter gone']['text/plain'] == 'True' and results['arithmetic']['text/plain'] == '42'
    print('Unavailable rsvg-convert: plot animation fallback, static SVG, image animation and recovery OK')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--probe', type=Path, action='append', default=[], help='optional native M2.5-B decoder executable')
    args = parser.parse_args()
    for name in ('cyllene', 'ersa'):
        check(name, [p.resolve(strict=True) for p in args.probe])
    check_without_converter()
    # Check hidden requests and user expressions in the actual adapter loop too.
    result = headless.run([sys.executable, '-B', '/tmp/lysithea/tests/protocol.py'], checkout=True)
    print(result.stdout, end='')
    result.check_returncode()
