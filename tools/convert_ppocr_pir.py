"""Export the supplied PP-OCRv5 PIR models without paddle2onnx's native DLL.

This deliberately scoped exporter rejects unhandled operators/options. Original
PIR files and parameters are only read. Paddle is used to deserialize weights.
"""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
import os
from pathlib import Path

os.environ['CUDA_VISIBLE_DEVICES'] = ''
os.environ.setdefault('OMP_NUM_THREADS', '1')
os.environ.setdefault('MKL_NUM_THREADS', '1')

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
import paddle


def unpack(attr):
    value = attr.get('D')
    if isinstance(value, list):
        return [unpack(v) if isinstance(v, dict) else v for v in value]
    return value


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


class Exporter:
    def __init__(self, document, scope):
        self.ops = document['program']['regions'][0]['blocks'][0]['ops']
        self.scope = scope
        self.nodes, self.initializers, self.inputs, self.outputs = [], [], [], []
        self.values, self.constants, self.types = {}, {}, {}
        self.serial = 0
        self.auxiliary = set()
        for op in self.ops:
            outputs = [op['O']] if isinstance(op.get('O'), dict) else op.get('O', [])
            for value in outputs:
                self.types[value['%']] = value['TT']

    def fresh(self, prefix):
        self.serial += 1
        return f'{prefix}_{self.serial}'

    def constant(self, value, dtype=np.int64, name=None):
        name = name or self.fresh('const')
        array = np.asarray(value, dtype=dtype)
        self.initializers.append(numpy_helper.from_array(array, name))
        self.constants[name] = array
        return name

    def node(self, kind, inputs, output=None, **attrs):
        output = output or self.fresh(kind.lower())
        self.nodes.append(helper.make_node(kind, inputs, [output], name=output, **attrs))
        return output

    def rank(self, identifier):
        return len(self.types[identifier]['D'][1])

    def transpose_last(self, value, identifier):
        rank = self.rank(identifier)
        assert rank >= 2
        perm = list(range(rank))
        perm[-2:] = perm[-2:][::-1]
        return self.node('Transpose', [value], perm=perm)

    def export(self):
        for op in self.ops:
            kind = op['#']
            if kind == 'p':
                identifier, name = op['O']['%'], op['A'][3]
                tensor = np.asarray(self.scope.find_var(name).get_tensor()).copy()
                assert list(tensor.shape) == op['O']['TT']['D'][1], name
                self.values[identifier] = self.constant(tensor, tensor.dtype, name)
                continue
            attrs = {a['N']: unpack(a['AT']) for a in op.get('A', [])}
            ids = [i['%'] for i in op.get('I', [])]
            inputs = [self.values.get(i, '') for i in ids]
            outputs = [o['%'] for o in op.get('O', [])]
            output = f'v{outputs[0]}' if outputs else self.fresh('unused')
            self.values[outputs[0]] = output
            kind = kind.split('.', 1)[-1]
            if kind == 'data':
                self.values[outputs[0]] = attrs['name']
                assert attrs['shape'] == [-1, 3, 48, -1]
                assert attrs['dtype'] == 'float32'
                self.inputs.append(helper.make_tensor_value_info(attrs['name'], TensorProto.FLOAT, ['batch', 3, 48, 'width']))
            elif kind == 'full_int_array':
                self.constant(attrs['value'], np.int64, output)
            elif kind == 'full':
                self.constant(np.full(attrs['shape'], attrs['value'], dtype=attrs['dtype']), attrs['dtype'], output)
            elif kind == 'combine':
                self.values[outputs[0]] = inputs
            elif kind in ('conv2d', 'depthwise_conv2d'):
                assert attrs['data_format'] == 'NCHW'
                assert attrs['padding_algorithm'] == 'EXPLICIT'
                pads = attrs['paddings']
                assert len(pads) == 2
                self.node('Conv', inputs, output, strides=attrs['strides'], pads=pads + pads,
                          dilations=attrs['dilations'], group=attrs['groups'])
            elif kind == 'batch_norm_':
                assert attrs['is_test'] or attrs['use_global_stats']
                assert attrs['data_format'] == 'NCHW'
                # PIR: x,mean,variance,scale,bias; ONNX: x,scale,bias,mean,var.
                self.node('BatchNormalization', [inputs[i] for i in (0, 3, 4, 1, 2)], output,
                          epsilon=attrs['epsilon'], momentum=attrs['momentum'], training_mode=0)
                self.auxiliary.update(outputs[1:])
            elif kind in ('add', 'multiply', 'reshape', 'transpose', 'softmax', 'relu', 'shape64', 'squeeze'):
                names = {'add': 'Add', 'multiply': 'Mul', 'reshape': 'Reshape', 'transpose': 'Transpose',
                         'softmax': 'Softmax', 'relu': 'Relu', 'shape64': 'Shape', 'squeeze': 'Squeeze'}
                options = {'perm': attrs['perm']} if kind == 'transpose' else {'axis': attrs['axis']} if kind == 'softmax' else {}
                self.node(names[kind], inputs, output, **options)
            elif kind == 'hardswish':
                self.node('HardSwish', inputs, output)
            elif kind == 'hardsigmoid':
                self.node('HardSigmoid', inputs, output, alpha=attrs['slope'], beta=attrs['offset'])
            elif kind == 'swish':
                sigmoid = self.node('Sigmoid', inputs)
                self.node('Mul', [inputs[0], sigmoid], output)
            elif kind == 'assign':
                self.node('Identity', inputs, output)
            elif kind == 'pool2d':
                assert attrs['data_format'] == 'NCHW' and attrs['pooling_type'] == 'avg'
                assert attrs['padding_algorithm'] == 'EXPLICIT'
                kernel = self.constants[inputs[1]].tolist()
                if attrs['global_pooling'] or attrs['adaptive']:
                    assert kernel == [1, 1]
                    self.node('GlobalAveragePool', inputs[:1], output)
                else:
                    pads = attrs['paddings']
                    assert len(pads) == 2
                    self.node('AveragePool', inputs[:1], output, kernel_shape=kernel,
                              strides=attrs['strides'], pads=pads + pads, ceil_mode=int(attrs['ceil_mode']),
                              count_include_pad=int(not attrs['exclusive']))
            elif kind == 'flatten':
                # This model flattens only the trailing H,W dimensions.
                assert attrs['start_axis'] == 2 and attrs['stop_axis'] == 3 and self.rank(ids[0]) == 4
                shape = self.node('Shape', inputs)
                prefix = self.node('Slice', [shape, self.constant([0]), self.constant([2]), self.constant([0])])
                target = self.node('Concat', [prefix, self.constant([-1])], axis=0)
                self.node('Reshape', [inputs[0], target], output)
            elif kind == 'slice':
                assert all(flag == 1 for flag in attrs['infer_flags'])
                sliced = self.node('Slice', inputs + [self.constant(attrs['axes'])], None if attrs['decrease_axis'] else output)
                if attrs['decrease_axis']:
                    self.node('Squeeze', [sliced, self.constant(attrs['decrease_axis'])], output)
            elif kind == 'layer_norm':
                self.node('LayerNormalization', inputs, output,
                          axis=attrs['begin_norm_axis'], epsilon=attrs['epsilon'])
                self.auxiliary.update(outputs[1:])
            elif kind == 'linear_v2':
                weight = self.transpose_last(inputs[1], ids[1]) if attrs['transpose_weight'] else inputs[1]
                product = self.node('MatMul', [inputs[0], weight])
                if len(inputs) == 3 and ids[2] != 0:
                    self.node('Add', [product, inputs[2]], output)
                else:
                    self.node('Identity', [product], output)
            elif kind == 'matmul':
                operands = [self.transpose_last(value, identifier) if attrs[key] else value
                            for value, identifier, key in zip(inputs, ids, ('transpose_x', 'transpose_y'))]
                self.node('MatMul', operands, output)
            elif kind == 'scale':
                bias = attrs['bias']
                if not bias:
                    self.node('Mul', inputs, output)
                elif attrs['bias_after_scale']:
                    product = self.node('Mul', inputs)
                    self.node('Add', [product, self.constant(bias, np.float32)], output)
                else:
                    shifted = self.node('Add', [inputs[0], self.constant(bias, np.float32)])
                    self.node('Mul', [shifted, inputs[1]], output)
            elif kind == 'dropout':
                assert attrs['is_test'] and attrs['mode'] == 'upscale_in_train'
                self.node('Identity', inputs[:1], output)
                self.auxiliary.update(outputs[1:])
            elif kind == 'stack':
                axes = self.constant([attrs['axis']])
                unsqueezed = [self.node('Unsqueeze', [value, axes]) for value in inputs[0]]
                self.node('Concat', unsqueezed, output, axis=attrs['axis'])
            elif kind == 'concat':
                axis = int(self.constants[inputs[1]].item())
                self.node('Concat', inputs[0], output, axis=axis)
            elif kind == 'fetch':
                self.node('Identity', inputs, 'probabilities')
                self.outputs.append(helper.make_tensor_value_info('probabilities', TensorProto.FLOAT, ['batch', 'time', 18385]))
            else:
                raise NotImplementedError(kind)
            assert not (set(ids) & self.auxiliary), f'Used unsupported training result: {op}'

        # Discard constants used exclusively by removed inference dropout paths.
        required = {value for node in self.nodes for value in node.input}
        initializers = [value for value in self.initializers if value.name in required]
        graph = helper.make_graph(self.nodes, 'PP-OCRv5-mobile-rec-PIR', self.inputs, self.outputs, initializers)
        model = helper.make_model(graph, producer_name='scoped-ppocr5-pir-exporter',
                                  opset_imports=[helper.make_opsetid('', 17)], ir_version=8)
        onnx.checker.check_model(model, full_check=True)
        return model


def convert(model_dir, output):
    model_dir, output = Path(model_dir).resolve(), Path(output).resolve()
    document = json.loads((model_dir / 'inference.json').read_text('utf-8'))
    paddle.enable_static()
    scope = paddle.static.Scope()
    with paddle.static.scope_guard(scope):
        executor = paddle.static.Executor(paddle.CPUPlace())
        paddle.static.load_inference_model(str(model_dir / 'inference'), executor)
        exporter = Exporter(document, scope)
        model = exporter.export()
    output.parent.mkdir(parents=True, exist_ok=True)
    helper.set_model_props(model, {
        'source_pir_sha256': sha256(model_dir / 'inference.json'),
        'source_parameters_sha256': sha256(model_dir / 'inference.pdiparams'),
        'preprocess': 'BGR, NCHW, height=48, (pixel/255-0.5)/0.5; dynamic width',
        'postprocess': 'CTC; blank=0; use supplied inference.yml dictionary and trailing space',
    })
    onnx.save_model(model, output)
    summary = {'source': str(model_dir), 'output': str(output), 'onnx_sha256': sha256(output),
               'pir_version': document['base_code']['version'], 'bytes': output.stat().st_size,
               'nodes': len(model.graph.node), 'initializers': len(model.graph.initializer),
               'opset': 17, 'ir_version': 8,
               'source_parameters_sha256': sha256(model_dir / 'inference.pdiparams'),
               'operators': dict(collections.Counter(n.op_type for n in model.graph.node))}
    output.with_suffix('.conversion.json').write_text(json.dumps(summary, indent=2), 'utf-8')
    print(json.dumps(summary, indent=2), flush=True)
    return summary


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--model-dir', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    convert(args.model_dir, args.output)
