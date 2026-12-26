"""Opt-in nbclient and ipywidgets checks. Run via tests/checkout.py with --run --schemas DIR."""

import argparse
import asyncio
import json
from pathlib import Path
from xml.etree import ElementTree

import comm
import ipywidgets as widgets
import jsonschema
import nbformat
from nbclient.client import NotebookClient
from plotly.graph_objects import Figure

import live

NOTEBOOK = Path(__file__).with_name('widgets-m7.ipynb')
VIEW = 'application/vnd.jupyter.widget-view+json'
STATE = 'application/vnd.jupyter.widget-state+json'
SVG = 'image/svg+xml'


class Peer(comm.DummyComm):
    """Collect the actual widget's outbound edits, not initialization echoes."""

    def __init__(self, model_id):
        super().__init__(target_name='jupyter.widget', comm_id=model_id, primary=False)
        comm.get_comm_manager().register_comm(self)
        self.edits = []

    def publish_msg(self, msg_type, data=None, metadata=None, buffers=None, **keys):
        if msg_type == 'comm_msg' and data['method'] in ('update', 'custom'):
            assert not buffers
            self.edits.append(data)


def resolve(model_id):
    return widgets.widget_serialization['from_json']('IPY_MODEL_' + model_id, None)


class ReferenceClient(NotebookClient):
    def handle_comm_msg(self, outs, msg, cell_index):
        super().handle_comm_msg(outs, msg, cell_index)
        model_id = msg['content']['comm_id']
        if msg['msg_type'] == 'comm_open':
            assert msg['content']['target_name'] == 'jupyter.widget'
            widgets.Widget.handle_comm_opened(Peer(model_id), msg)
        elif msg['msg_type'] == 'comm_msg':
            resolve(model_id).comm.handle_msg(msg)

    async def flush_edit(self, widget, index):
        # nbclient listens during executions only. Pump this one comm while idle.
        data, = widget.comm.edits
        widget.comm.edits.clear()
        content = {'comm_id': widget.model_id, 'data': data}
        request = self.kc.session.msg('comm_msg', content)
        self.kc.shell_channel.send(request)
        changed = []
        while True:
            msg = await self.kc.get_iopub_msg(timeout=20)
            assert msg['parent_header']['msg_id'] == request['msg_id']
            if msg['msg_type'] == 'status':
                if msg['content']['execution_state'] == 'idle':
                    return changed
            else:
                assert msg['msg_type'] == 'comm_msg'
                self.handle_comm_msg(self.nb.cells[index].outputs, msg, index)
                changed.append(msg['content']['comm_id'])


def roundtrip(book):
    nbformat.validate(book)
    decoded = nbformat.reads(nbformat.writes(book, allow_nan=False), as_version=4)
    nbformat.validate(decoded)
    assert decoded == book
    return decoded


def snapshot(client, schemas):
    client.set_widgets_metadata()
    saved = roundtrip(client.nb)
    manager = saved.metadata.widgets[STATE]
    jsonschema.validate(manager, schemas['state'])
    assert len(manager.state) == 8
    for model_id, model in manager.state.items():
        widget = resolve(model_id)
        assert widget.model_id == model_id
        for key in ('_model_name', '_view_name', '_model_module', '_view_module',
                    '_model_module_version', '_view_module_version'):
            assert model.state[key] == widget.traits()[key].default_value
        assert json.loads(json.dumps(widget.get_state(list(model.state)))) == model.state
    for cell in saved.cells:
        if cell.id in ('curve', 'surface'):
            view = cell.outputs[0].data[VIEW]
            jsonschema.validate(view, schemas['view'])
            assert isinstance(resolve(view.model_id), widgets.VBox)
    return saved


async def check(schema_dir):
    if not __debug__ or list(live.running_kernels()):
        raise SystemExit('Enable Python assertions and close other Wolfram kernels first.')
    schemas = {name: json.loads((schema_dir / f'{name}.schema.json').read_text()) for name in ('state', 'view')}
    book = nbformat.read(NOTEBOOK, as_version=4)
    indices = {cell.id: i for i, cell in enumerate(book.cells) if cell.cell_type == 'code'}
    for index in indices.values():
        book.cells[index].outputs = []
        book.cells[index].execution_count = None
    client = ReferenceClient(book, store_widget_state=True, timeout=30, record_timing=False)
    async with client.async_setup_kernel():
        info = await client.async_wait_for_reply(client.kc.kernel_info())
        assert info['content']['implementation_version'] == live.VERSION
        curve, surface, history = (indices[key] for key in ('curve', 'surface', 'history'))
        for index in (curve, surface):
            await client.async_execute_cell(book.cells[index], index)
        initial = snapshot(client, schemas)
        line, mesh = [initial.cells[i].outputs[0].data for i in (curve, surface)]
        slider, plot = resolve(line[VIEW].model_id).children
        freq, scale, button, scene = resolve(mesh[VIEW].model_id).children
        assert isinstance(plot, widgets.Output) and isinstance(scene, widgets.Output)
        assert isinstance(button, widgets.Button) and button.description == 'Update'
        for control, kind, bounds in [(slider, widgets.FloatSlider, (0.1, 10, 0.1, 2)),
                                      (freq, widgets.IntSlider, (1, 5, 1, 2)),
                                      (scale, widgets.FloatSlider, (0.5, 3, 0.5, 1.5))]:
            assert isinstance(control, kind) and not control.continuous_update
            assert (control.min, control.max, control.step, control.value) == bounds
        for output, data in [(plot, line), (scene, mesh)]:
            record, = output.outputs
            assert record['output_type'] == 'display_data' and record['metadata'] == {}
            assert record['data'] == {key: value for key, value in data.items() if key != VIEW}
        print('nbclient + ipywidgets: eight models, two VBox views, schema and initial bundles OK')

        slider.value = 4
        assert await client.flush_edit(slider, curve) == [slider.model_id, plot.model_id]
        assert plot.outputs[0]['data'][SVG] != line[SVG]
        assert ElementTree.fromstring(plot.outputs[0]['data'][SVG]).find('.//{*}polyline') is not None
        for control, value in ((freq, 3), (scale, 1)):
            control.value = value
            assert await client.flush_edit(control, surface) == [control.model_id]
            assert scene.outputs[0]['data'][live.PLOTLY] == mesh[live.PLOTLY]
        button.send({'event': 'click'})
        assert await client.flush_edit(button, surface) == [scene.model_id]
        assert scene.outputs[0]['data'][live.PLOTLY] != mesh[live.PLOTLY]
        assert Figure(scene.outputs[0]['data'][live.PLOTLY]).data[0].type == 'mesh3d'
        await client.async_execute_cell(book.cells[history], history)
        saved = snapshot(client, schemas)
        assert [saved.cells[i].execution_count for i in (curve, surface, history)] == [1, 2, 3]
        assert saved.cells[history].outputs[0].data['text/plain'] == '{Manipulate, 3}'
        print('Slider 2 → 4, manual 3 and 1 → Update, replaced outputs, history and updated state OK')

    # Make a portable example, not a dead widget view or a snapshot of the edits.
    del saved.metadata['widgets']
    for i, original, mime in ((curve, line, SVG), (surface, mesh, live.PLOTLY)):
        bundle = saved.cells[i].outputs[0].data
        assert bundle == original and set(bundle) == {VIEW, mime, 'text/plain'}
        del bundle[VIEW]
    assert (line['text/plain'], mesh['text/plain']) == ('-Graphics-', '-Graphics3D-')
    assert ElementTree.fromstring(line[SVG]).find('.//{*}polyline') is not None
    assert Figure(mesh[live.PLOTLY]).data[0].type == 'mesh3d'
    return roundtrip(saved)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', action='store_true', required=True, help='use one licensed kernel')
    parser.add_argument('--schemas', type=Path, required=True, help='official packages/schema/v2 directory')
    args = parser.parse_args()
    try:
        asyncio.run(check(args.schemas))
        print('Offline SVG, Plotly and text still match the initial plots after serialization')
    finally:
        widgets.Widget.close_all()
