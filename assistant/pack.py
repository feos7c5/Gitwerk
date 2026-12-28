"""Packs a folder into one file: 8 bytes header length (little endian), JSON {path: [offset, length]}, contents."""
import json, os, struct, sys

root, target = sys.argv[1:]
references = sorted(name for name in os.listdir(f"{root}/csharp/refs") if name.endswith(".dll"))
with open(f"{root}/csharp/refs/index.json", "w") as file:
    json.dump(references, file)

skip = (".pdb", ".map", ".br", ".gz", ".symbols")
index, blobs, offset = {}, [], 0
for folder, _, names in sorted(os.walk(root)):
    for name in sorted(names):
        if name.endswith(skip):
            continue
        path = os.path.join(folder, name)
        with open(path, "rb") as file:
            data = file.read()
        index[os.path.relpath(path, root)] = [offset, len(data)]
        blobs.append(data)
        offset += len(data)
header = json.dumps(index).encode()
with open(target, "wb") as file:
    file.write(struct.pack("<Q", len(header)) + header)
    file.writelines(blobs)
print(f"{target}: {len(index)} files, {offset / 1e6:.0f} MB")
