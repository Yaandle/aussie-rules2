class_name DqlNet
extends RefCounted

## The learned positioning network (docs/DQL_PLAN.md): a small fully connected
## net, ReLU between layers, one output per choice (its "value"). Trained by
## scripts/dev/dql_train.py and read here from its JSON, the same split as the
## marking cue (MarkCueModel): Python or a dev harness learns, the game only
## does the forward pass.
##
## JSON: {"layers": [{"in": n, "out": m, "w": [m*n numbers, row by row],
## "b": [m numbers]}, ...]}

var _in: Array[int] = []
var _out: Array[int] = []
var _w: Array[PackedFloat32Array] = []
var _b: Array[PackedFloat32Array] = []


## The net in `path`, or null when the file is missing or isn't one.
static func load_file(path: String) -> DqlNet:
	if not FileAccess.file_exists(path):
		return null
	var net := from_data(JSON.parse_string(FileAccess.get_file_as_string(path)))
	if net == null:
		push_warning("DqlNet: %s is not a network" % path)
	return net


## The net a parsed file describes, or null when it describes none.
static func from_data(data: Variant) -> DqlNet:
	if not (data is Dictionary) or not (data as Dictionary).has("layers"):
		return null
	var net := DqlNet.new()
	for layer: Dictionary in data["layers"]:
		var w := PackedFloat32Array(layer["w"])
		var b := PackedFloat32Array(layer["b"])
		var inputs := int(layer["in"])
		var outputs := int(layer["out"])
		if w.size() != inputs * outputs or b.size() != outputs \
				or (not net._out.is_empty() and net._out.back() != inputs):
			return null
		net._in.append(inputs)
		net._out.append(outputs)
		net._w.append(w)
		net._b.append(b)
	return net if not net._out.is_empty() else null


func input_size() -> int:
	return _in[0]


func output_size() -> int:
	return _out.back()


func forward(x: PackedFloat32Array) -> PackedFloat32Array:
	var signal_in := x
	var last := _w.size() - 1
	for layer in _w.size():
		var w := _w[layer]
		var b := _b[layer]
		var inputs := _in[layer]
		var out := PackedFloat32Array()
		out.resize(_out[layer])
		var k := 0
		for j in _out[layer]:
			var sum := b[j]
			for i in inputs:
				sum += w[k] * signal_in[i]
				k += 1
			out[j] = sum if layer == last else maxf(sum, 0.0)
		signal_in = out
	return signal_in
