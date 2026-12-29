"""Opt-in isolated checkout test: python3 -B tests/tables.py --run (one free Engine license)."""

import json
import math
import os
from pathlib import Path
import sys
import time

import nbformat

import headless
import live
import m10
import protocol
from math_output import HTML, LATEX, PLAIN, result

RESOURCE = 'application/vnd.dataresource+json'
TABLES = 'WolframLanguageForJupyter`Private`Tables`'
LIMIT = {PLAIN: 'Table not shown: display limit exceeded.'}


def resource(bundle):
    assert set(bundle) == {PLAIN, RESOURCE} and 'TypeSystem`' not in bundle[PLAIN], bundle.keys()
    table = bundle[RESOURCE]
    assert set(table) == {'schema', 'data'} and set(table['schema']) == {'fields', 'missingValues'}
    assert table['schema']['missingValues'] == []
    fields = table['schema']['fields']
    assert all(set(f) == {'name', 'type'} for f in fields)
    names = [f['name'] for f in fields]
    assert len(names) == len(set(names)) and all(list(row) == names for row in table['data'])
    return [(f['name'], f['type']) for f in fields], table['data']


def demo(client):
    book = nbformat.read(Path(__file__).with_name('tables.ipynb'), 4)
    nbformat.validate(book)
    again = nbformat.reads(nbformat.writes(book), 4)
    assert again == book and book.metadata.kernelspec.name == live.KERNEL
    tables = {}
    history = []
    for cell in book.cells:
        if cell.cell_type != 'code':
            continue
        count = len(history) + 1
        data, _ = result(client, cell.source, count)
        saved, = cell.outputs
        assert saved.output_type == 'execute_result' and saved.metadata == {}
        assert saved.execution_count == cell.execution_count == count
        assert json.dumps(data, sort_keys=True) == json.dumps(saved.data, sort_keys=True), cell.id
        history.append([1, count, [cell.source, data[PLAIN]]])
        if cell.id == 'matrix':
            assert set(data) == {PLAIN, LATEX} and 'pmatrix' in data[LATEX]
        else:
            tables[cell.id] = resource(data)
    assert tables['records'] == tables['dataset']
    fields, rows = tables['records']
    assert fields == [('item', 'string'), ('count', 'integer'), ('local', 'boolean')]
    assert rows[0] == {'item': 'tea', 'count': 12, 'local': False} and rows[1]['local'] is True
    assert tables['single'] == (fields, rows[:1])
    assert tables['grid'] == ([('Column 1', 'string'), ('Column 2', 'any')], [
        {'Column 1': 'item', 'Column 2': 'count'}, {'Column 1': 'tea', 'Column 2': 12},
        {'Column 1': 'jam', 'Column 2': 4}])
    fields, rows = tables['wave']
    assert fields == [(s, 'number') for s in ('t', 'sin(t)', 'cos(t)')]
    for i, row in enumerate(rows):
        t = i / 4
        assert row['t'] == t and math.isclose(row['sin(t)'], math.sin(t), rel_tol=2e-16)
        assert math.isclose(row['cos(t)'], math.cos(t), rel_tol=2e-16)
    assert len(rows) == 5 and len(history) == 6 and protocol.history(client, output=True) == history
    print('Six saved outputs reproduced, v4 notebook round trip, schema, row order and plain history OK')
    return len(history)


def history(client, count):
    source = 'hits = 0; saved = Dataset[{<|"item" -> "a|b", "n" -> (++hits)|>}]'
    count += 1
    data, expressions = result(client, source, count, user_expressions={'same': 'saved', 'hits': 'hits'})
    assert data[PLAIN] == 'Dataset (1 x 2)\n"item"\t"n"\n"a|b"\t1'
    assert expressions['same'] == {'data': data, 'metadata': {}, 'status': 'ok'}
    assert expressions['hits']['data'][PLAIN] == '1'
    reply, _, _ = protocol.execute(client, 'hidden = Grid[{{2}}]', count, silent=True,
                                   user_expressions={'previous': '%', 'hidden': 'hidden'})
    hidden = reply['user_expressions']
    assert hidden['previous']['data'] == {PLAIN: data[PLAIN]}
    assert hidden['hidden']['data'] == {PLAIN: 'Grid (1 x 1; generated column names)\n"Column 1"\n2'}
    protocol.execute(client, 'saved;', count, store_history=False)
    protocol.execute(client, '{hits,Head[%],Out[7]===saved,Head[hidden],$Line}', count, store_history=False,
                     expected=['{1, Dataset, True, Grid, 8}'])
    code = 'saved\nsaved[All,{"n"}]'
    plain = [data[PLAIN], 'Dataset (1 x 1)\n"n"\n1']
    _, results, streams = protocol.execute(client, code, count+1, expected=plain)
    assert not streams and results[0] == data and resource(results[1])[1] == [{'n': 1}]
    assert protocol.history(client, output=True)[-2:] == [[1, count, [source, data[PLAIN]]],
                                                        [1, count+1, [code, '\n'.join(plain)]]]
    print('Single evaluation, symbolic Out, silent/user expressions, suppression and multiline history OK')
    return count + 1


def values(show):
    data = show(r'Grid[{{"  α🙂\n\t\"\\<>  ",True,Null,1},{"",False,Null,1.5},{"Null",Null,Null,-2}}]')
    fields, rows = resource(data)
    assert [t for _, t in fields] == ['string', 'boolean', 'any', 'number']
    assert [list(row.values()) for row in rows] == [['  α🙂\n\t"\\<>  ', True, None, 1],
                                                   ['', False, None, 1.5], ['Null', None, None, -2]]
    assert type(rows[0]['Column 4']) is int and rows[0]['Column 2'] is True
    assert data[PLAIN].splitlines()[2:] == ['"  α🙂\\n\\t\\"\\\\<>  "\tTrue\tNull\t1',
                                            '""\tFalse\tNull\t1.5', '"Null"\tNull\tNull\t-2']
    data = show('TableForm[{{0., -1.25, 0.1+0.2, 1.+$MachineEpsilon, 1.25*^-12, 1.2345678901234567, '
                '$MinMachineNumber, $MaxMachineNumber}}]')
    fields, rows = resource(data)
    expected = [0., -1.25, 0.1+0.2, math.nextafter(1., 2.), 1.25e-12, 1.2345678901234567,
                sys.float_info.min, sys.float_info.max]
    assert [v.hex() for v in rows[0].values()] == [v.hex() for v in expected]
    assert [float(t).hex() for t in data[PLAIN].splitlines()[-1].split('\t')] == [v.hex() for v in expected]
    assert resource(show('Dataset[<|"a" -> 2^53-1, "b" -> 1-2^53|>]'))[1] == [{'a': 2**53-1, 'b': 1-2**53}]
    assert resource(show('Dataset[{{1,2},{3,4}}]'))[1][1] == {'Column 1': 3, 'Column 2': 4}
    print('Unicode, literal whitespace, empty/null, mixed types, safe integers and binary64 readback OK')


def fallback(show, evaluate):
    for code in ('{{1,2},{3,4}}', '{{x,1/2},{3,y}}', 'MatrixForm[{{x,1/2},{3,y}}]'):
        data = show(code)
        assert set(data) == {PLAIN, LATEX} and 'pmatrix' in data[LATEX]
    for code in ('{{"name","n"},{"a",2}}', 'Grid[{{1,2},{3}}]', 'TableForm[{1,2}]', '<||>',
                 '<|1 -> 2|>', '<|" " -> 1|>', '<|"n"->Missing["unknown"]|>', '<|"n"-><|"k"->2|>|>',
                 '{<|"x"->1|>,<|"y"->2|>}', '{<|"x"->1,"y"->2|>,<|"y"->3,"x"->4|>}',
                 'Grid[{{1,2},{3,SpanFromLeft}}]', 'TableForm[{{1,2}},TableHeadings->{None,{"k","k"}}]',
                 'Grid[{{2^53}}]', 'Grid[{{-2^63}}]', 'TableForm[{{N[Pi,40]}}]', 'Grid[{{1/2}}]',
                 'Grid[{{1,I}}]', 'Grid[{{Infinity}}]', 'Grid[{{Style[1,Bold]}}]', 'InputForm[stock]'):
        data = show(code)
        assert RESOURCE not in data and data[PLAIN], (code, data.keys())
    symbolic = show('<|"f"->x+1|>')
    assert set(symbolic) == {PLAIN, HTML} and 'f -> 1 + x' in symbolic[PLAIN]
    for code in ('Dataset[{}]', 'Dataset[<|"row"-><|"a"->1|>|>]', 'Dataset[{<|"a"->1|>,<|"b"->2|>}]',
                 'Dataset[stock,MaxItems->1]', 'Dataset[{{1,2},{3,Missing["no"]}}]'):
        data = show(code)
        assert set(data) == {PLAIN} and data[PLAIN].startswith('Dataset not shown:') and 'TypeSystem' not in data[PLAIN]
    evaluate('SetOptions[$Output,PageWidth->60];')
    assert RESOURCE not in show('stock')
    evaluate('SetOptions[$Output,PageWidth->89,FormatType->InputForm];')
    assert RESOURCE not in show('stock')
    evaluate('SetOptions[$Output,FormatType->OutputForm];old=Options[Grid];SetOptions[Grid,Alignment->Left];')
    assert RESOURCE not in show('Grid[{{1}}]')
    evaluate('SetOptions[Grid,old];pre=0;$PrePrint=Function[v,pre++;"override"];')
    assert show('saved')[PLAIN] == 'override'
    evaluate('Clear[$PrePrint];pre', ['1'])
    assert RESOURCE in show('Grid[{{1}}]')
    print('Matrix math, symbolic fallback, unsupported shapes, options and PrePrint OK')


def effects(show, evaluate):
    evaluate('hits = 0; formats = 0; late := (hits++; 4); delayed = <|"k" :> (hits++; 3)|>; '
             'q /: HoldPattern[AtomQ[q]] := (hits++; True); q /: HoldPattern[Normal[q]] := (hits++; 1); '
             'q /: MakeBoxes[q,TraditionalForm] := (hits++; "hook"); Format[q,OutputForm] := (formats++; "custom");')
    evaluate('AtomQ[q];Normal[q];MakeBoxes[q,TraditionalForm];late;delayed["k"];hits', ['5'])
    # Construction itself may run the delayed entry. Measure only subsequent display.
    evaluate('heldDS = Dataset[{delayed}]; symbolicDS = Dataset[{<|"k"->q|>}]; hits=0; formats=0;')
    for code in ('heldDS', 'symbolicDS'):
        assert show(code)[PLAIN].startswith('Dataset not shown:')
    evaluate('{hits,formats}', ['{0, 0}'])
    assert RESOURCE not in show('delayed')
    assert 'custom' in show('<|"k"->q|>')[PLAIN]
    for arg in ('Association["k":>1]', 'Association["k"->late]', 'Association[q->1]', 'Grid[{{q}}]',
                'Grid[{{Integer[++hits]}}]', 'TableForm[{{Real[++hits]}}]', 'Association[String[++hits]->1]',
                'Grid[{{Evaluate[++hits]}}]', 'Grid[{{1}},Frame:>(++hits;All)]'):
        evaluate(TABLES + 'bundle[HoldComplete[' + arg + '],False]===None', ['True'])
    evaluate('{hits,formats}', ['{0, 1}'])
    print('Positive controls, delayed rules, forged atoms, zero probe hits and one legacy OutputForm call OK')


def bounds(manager, client, count, show, evaluate):
    fields, rows = resource(show('Grid[Table[i+j,{i,128},{j,16}]]'))
    assert len(rows) == 128 and len(fields) == 16 and rows[-1]['Column 16'] == 144
    assert len(resource(show('TableForm[{Range[32]}]'))[0]) == 32
    assert RESOURCE in show('<|StringRepeat["k",128]->StringRepeat["α",2048]|>')
    for code in ('Grid[Table[{i},{i,129}]]', 'TableForm[{Range[33]}]', 'Grid[ConstantArray[0,{128,17}]]',
                 '<|StringRepeat["k",129]->1|>', 'Grid[{{StringRepeat["α",2049]}}]',
                 'Grid[ConstantArray[StringRepeat["v",4096],{8,1}]]', 'Dataset[Table[<|"n"->i|>,{i,129}]]',
                 # Plain fits, but encoding these column names in every row exceeds the bundle limit.
                 'TableForm[ConstantArray[1,{128,16}],TableHeadings->{None,'
                 'Table[StringPadLeft[IntegerString[i],128,"k"],{i,16}]}]'):
        assert show(code) == LIMIT, code
    # Test-only slow scalar inside the actual table budget, in this disposable kernel only.
    evaluate('entered=0;' + TABLES + 'scalar[HoldComplete[424242]]:=(entered++;Pause[3];1);')
    code = 'Grid[{{424242}}]'
    assert show(code) == LIMIT
    parent = client.execute(code, allow_stdin=False, store_history=False)
    _, results, streams = protocol.execution(client, parent, code, count, error='KeyboardInterrupt',
                                             on_input=lambda: (time.sleep(0.1), manager.interrupt_kernel()))
    assert not results and not streams
    evaluate('entered', ['2'])
    assert RESOURCE in show('Grid[{{1}}]')
    print('Bounds, timeout, interrupt and recovery OK')


def check(manager, client, isolated):
    assert isolated and Path(manager.kernel_spec.resource_dir) == Path(os.environ['JUPYTER_PATH']) / 'kernels' / live.KERNEL
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    assert info['implementation_version'] == live.VERSION
    protocol.execute(client, headless.SANDBOX, 0, store_history=False, expected=['{False, False, Null}'])
    pid, licenses = protocol.read(client, '{$ProcessID,$LicenseProcesses}')
    assert licenses == 1 and list(live.running_kernels()) == [pid]
    count = history(client, demo(client))
    prior = protocol.history(client, output=True)

    def show(code):
        return result(client, code, count, store_history=False)[0]

    def evaluate(code, expected=()):
        _, _, streams = protocol.execute(client, code, count, store_history=False, expected=expected)
        assert not streams, code

    values(show)
    fallback(show, evaluate)
    effects(show, evaluate)
    bounds(manager, client, count, show, evaluate)
    assert protocol.history(client, output=True) == prior
    assert protocol.read(client, '{$ProcessID,$LicenseProcesses,$FrontEnd===Null,' + headless.NO_QT + '}', count) == [pid, 1, True, False]
    protocol.execute(client, '6*7', count+1, expected=['42'])
    print('History unchanged, same headless Engine, no Qt and next stored execution OK')


if __name__ == '__main__':
    m10.run(__file__, check)
