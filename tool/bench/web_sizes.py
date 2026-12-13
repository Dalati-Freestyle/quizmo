"""Sizes of two web builds for the Wasm comparison (#120).

python tool/bench/web_sizes.py <js build dir> <wasm build dir>
Prints JSON: total size, packed size (like bundle.zip), main program files and
deferred parts of each build.
"""
import io
import json
import os
import sys
import zipfile


def stats(root):
    files = []
    for folder, _, names in os.walk(root):
        for name in names:
            path = os.path.join(folder, name)
            files.append((os.path.relpath(path, root).replace('\\', '/'), os.path.getsize(path)))
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, 'w', zipfile.ZIP_DEFLATED) as archive:
        for rel, _ in files:
            archive.write(os.path.join(root, rel), rel)
    def size(pred):
        return sum(s for rel, s in files if pred(rel))
    return {
        'totalMb': round(size(lambda r: True) / 2**20, 2),
        'packedMb': round(len(buffer.getvalue()) / 2**20, 2),
        'mainJsMb': round(size(lambda r: r == 'main.dart.js') / 2**20, 2),
        'jsPartsCount': sum(1 for r, _ in files if r.endswith('.part.js')),
        'jsPartsMb': round(size(lambda r: r.endswith('.part.js')) / 2**20, 2),
        'wasmFiles': {r: round(s / 2**20, 2) for r, s in files if r.endswith('.wasm') or r.endswith('.mjs')},
    }


if __name__ == '__main__':
    print(json.dumps({'js': stats(sys.argv[1]), 'wasm': stats(sys.argv[2])}, indent=2))
