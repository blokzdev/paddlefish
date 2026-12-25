"""Turns the corner network of DocAligner (ONNX) into the small file that lib/engine/net.dart reads.

    pip install onnx onnxruntime numpy
    python3 tool/paper/convert.py lcnet100.onnx assets/paper/corners.net

The model comes with https://github.com/DocsaidLab/DocAligner, which loads it when it is first used. The file has its
length of text, the text (the steps, as JSON), and the weights in the order in which the steps need them, two bytes each.
"""
import json, struct, sys, tempfile
import numpy as np, onnx, onnxruntime
from onnx import numpy_helper

source, target = sys.argv[1:3]
model = onnx.load(source)
model.graph.input[0].type.tensor_type.shape.dim[0].dim_value = 1
# The runtime takes out everything that only computes sizes, and what is left are few kinds of steps.
options = onnxruntime.SessionOptions()
options.graph_optimization_level = onnxruntime.GraphOptimizationLevel.ORT_ENABLE_BASIC
options.optimized_model_filepath = tempfile.mkdtemp() + '/plain.onnx'
onnxruntime.InferenceSession(model.SerializeToString(), options, providers=['CPUExecutionProvider'])
graph = onnx.load(options.optimized_model_filepath).graph

known = {i.name: numpy_helper.to_array(i) for i in graph.initializer}
steps, weights = [], []
made_by, same_as, lists = {graph.input[0].name: 0}, {}, {}


def real(name):
    return real(same_as[name]) if name in same_as else name


def put(name, do, *of, **more):
    steps.append({'do': do, 'from': [made_by[n] for n in of], **more})
    made_by[name] = len(steps)


for node in graph.node:
    kind, out, of = node.op_type, node.output[0], [real(n) for n in node.input]
    about = {a.name: onnx.helper.get_attribute_value(a) for a in node.attribute}
    if kind == 'Conv':
        weight = known[of[1]]
        layers, side, group = weight.shape[0], weight.shape[2], about['group']
        assert about['pads'] == [side // 2] * 4 and group in (1, layers) and side % 2
        weights += [weight.ravel(), known[of[2]] if len(of) > 2 else np.zeros(layers, 'f4')]
        if side == 1:
            put(out, 'mix', of[0], layers=layers)
        else:
            put(out, 'slide', of[0], layers=layers, reach=side // 2, step=about['strides'][0], alone=group > 1)
    elif kind == 'Relu':
        # Always right after the step that it belongs to, whose result nothing else reads.
        steps[made_by[of[0]] - 1]['cut'] = True
        same_as[out] = of[0]
    elif kind == 'Concat':
        lists[out] = of
    elif kind == 'Einsum':
        put(out, 'add', *lists[of[1]], shares=[round(float(x), 7) for x in known[of[0]]])
    elif kind == 'Resize':
        assert list(known[of[2]]) == [1, 1, 2, 2]
        put(out, 'double', of[0])
    elif kind == 'MaxPool':
        put(out, 'halve', of[0])
    elif kind == 'ReduceMean':
        put(out, 'mean', of[0])
    elif kind == 'Mul' and of[1] not in known:
        put(out, 'gate', *of)
    elif kind in ('Unsqueeze', 'Add', 'Clip', 'Mul'):
        # The last three are the 'hard sigmoid' of a gate, which does all of it.
        assert kind in ('Unsqueeze', 'Clip') or abs(float(known[of[1]]) - (3 if kind == 'Add' else 1 / 6)) < 1e-6
        same_as[out] = of[0]
    elif kind != 'Sigmoid':
        sys.exit(f'There is no step for {kind} yet.')

text = json.dumps({'steps': steps}, separators=(',', ':')).encode()
text += b' ' * (-(len(text) + 4) % 4)
numbers = np.concatenate(weights).astype('<f2')
with open(target, 'wb') as file:
    file.write(struct.pack('<I', len(text)) + text + numbers.tobytes())
print(f'{len(steps)} steps, {len(numbers)} weights')
