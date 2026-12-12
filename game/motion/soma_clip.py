"""Write game-ready SOMA rotations into a fighter GLB."""
import json
import struct


def _read_character(path):
    data = path.read_bytes()
    if data[:4] != b"glTF":
        raise ValueError("Expected a binary glTF file")
    header_size = struct.unpack_from("<I", data, 12)[0]
    return json.loads(data[20:20 + header_size]), data[28 + header_size:]


def write_rotations(character, destination, names, parents, times, frames):
    """Write parent-local SOMA rotations on the existing rig, with no root translation."""
    model, geometry = _read_character(character)
    skin = model["skins"][0]["joints"]
    lookup = {model["nodes"][node]["name"]: node for node in skin}
    if len(names) != 77 or set(names) != set(lookup):
        raise ValueError("Клип не соответствует 77 костям SOMA")
    for i, name in enumerate(names):
        expected = [lookup[names[j]] for j, parent in enumerate(parents) if parent == i]
        if set(expected) != set(model["nodes"][lookup[name]].get("children", [])):
            raise ValueError("Другая иерархия костей: " + name)
    binary = bytearray(geometry)
    binary.extend(b"\0" * (-len(binary) % 4))

    def accessor(values, kind, limits=None):
        data = struct.pack(f"<{len(values)}f", *values)
        views, accessors = model["bufferViews"], model["accessors"]
        views.append({"buffer": 0, "byteOffset": len(binary), "byteLength": len(data)})
        binary.extend(data)
        descriptor = {"bufferView": len(views) - 1, "componentType": 5126,
                      "count": len(times), "type": kind}
        if limits:
            descriptor.update({"min": [limits[0]], "max": [limits[1]]})
        accessors.append(descriptor)
        return len(accessors) - 1

    inputs = accessor(times, "SCALAR", (times[0], times[-1]))
    samplers, channels = [], []
    for i, name in enumerate(names):
        rotations = [component for frame in frames for component in frame[i * 4:i * 4 + 4]]
        output = accessor(rotations, "VEC4")
        samplers.append({"input": inputs, "output": output, "interpolation": "LINEAR"})
        channels.append({"sampler": i, "target": {"node": lookup[name], "path": "rotation"}})
    model["animations"] = [{"name": "GEM-X SOMA motion", "samplers": samplers, "channels": channels}]
    model["buffers"][0]["byteLength"] = len(binary)
    header = json.dumps(model, ensure_ascii=True, separators=(",", ":")).encode()
    header += b" " * (-len(header) % 4)
    with destination.open("wb") as file:
        file.write(struct.pack("<4sII", b"glTF", 2, 28 + len(header) + len(binary)))
        file.write(struct.pack("<I4s", len(header), b"JSON"))
        file.write(header)
        file.write(struct.pack("<I4s", len(binary), b"BIN\0"))
        file.write(binary)
