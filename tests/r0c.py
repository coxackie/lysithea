"""Opt-in headless panel lifetime check: python3 -B tests/r0c.py --run."""

import os
from pathlib import Path

import headless
import live
import m10
import protocol
import widgets
from m10_e import CUBIC, SINE, check_frame
from protocol import read


def checkpoint(client, pid, count, cycle):
    engine = read(client, 'MemoryInUse[]', count)
    assert list(live.running_kernels()) == [pid]
    fields = Path(f'/proc/{pid}/smaps_rollup').read_text().splitlines()
    kib = {line.split(':')[0]: int(line.split()[1]) for line in fields if line.endswith(' kB')}
    print(f'{cycle:2d} panels closed: Engine MemoryInUse {engine / 2**20:.2f} MiB, '
          f'process PSS {kib["Pss"] / 1024:.2f} MiB, RSS {kib["Rss"] / 1024:.2f} MiB')


def check(manager, client, isolated):
    assert isolated and Path(manager.kernel_spec.resource_dir) == Path(os.environ['JUPYTER_PATH']) / 'kernels' / live.KERNEL
    info = protocol.request(client, client.kernel_info(), 'kernel_info')
    print('Lysithea', info['implementation_version'], 'Engine', info['language_info']['version'])
    m10.evaluate(client, headless.SANDBOX, 0, ['{False, False, Null}'])
    pid, licenses = read(client, '{$ProcessID, $LicenseProcesses}')
    assert licenses == 1
    count = 1
    protocol.execute(client, '6*7', count, expected=['42'])
    history = protocol.history(client, output=True)
    checkpoint(client, pid, count, 0)
    retired = set()
    for i in range(64):
        code, lo, n = (CUBIC, -3, i // 2 % 6 - 2) if i % 2 else (SINE, 1, i // 2 % 9 + 2)
        # Retain no execution history for this workload: test the live registry,
        # not the intentionally persistent results of previous notebook runs.
        models, _ = widgets.open_models(client, code, count, ['IntSlider'], store=False)
        assert retired.isdisjoint(models)
        slider, output, root = models
        widgets.directory(client, models)
        check_frame(models[output], code, lo)
        if i in (15, 47):
            assert protocol.history(client, output=True) == history
            protocol.check_interrupt(client, manager, count)
            count += 2
            history = protocol.history(client, output=True)
            assert len(history) == count
            assert widgets.state(client, output)['outputs'] == models[output]['outputs']
        check_frame(m10.edit(client, slider, n, output), code, n)
        m10.close(client, models, root)
        retired.update(models)
        if (i + 1) % 8 == 0:
            assert protocol.history(client, output=True) == history
            checkpoint(client, pid, count, i + 1)
    assert read(client, '{$ProcessID, $LicenseProcesses, $FrontEnd === Null, ' + headless.NO_QT + '}', count) == [pid, 1, True, False]
    protocol.execute(client, '{Out[1], %, $Line}', count + 1, expected=[f'{{42, 42, {count + 1}}}'])
    print('64 composite panels, 192 distinct comms, stale edits, two interrupts, history and same headless PID OK')


if __name__ == '__main__':
    m10.run(__file__, check)
