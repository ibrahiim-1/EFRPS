"""Compile/run the actual firmware queue with installed NDK clang + Node only."""
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


def firmware_queue_fixture():
    here = Path(__file__).resolve().parent
    ndk = Path(os.environ.get('LOCALAPPDATA', '')) / 'Android/Sdk/ndk'
    candidates = sorted(ndk.glob('*/toolchains/llvm/prebuilt/windows-x86_64/bin/clang++.exe'), reverse=True)
    compiler = str(candidates[0]) if candidates else shutil.which('clang++')
    node = shutil.which('node')
    if not compiler or not node:
        raise RuntimeError('Queue regression requires an existing WASM-capable clang++ and Node; no auto-install.')
    linker = Path(compiler).with_name('ld.lld.exe' if os.name == 'nt' else 'wasm-ld')
    with TemporaryDirectory(prefix='efrps wifi queue ') as tmp:
        obj, wasm = Path(tmp) / 'queue.o', Path(tmp) / 'queue.wasm'
        subprocess.run([compiler, '--target=wasm32', '-O2', '-fno-exceptions', '-fno-rtti', '-fno-builtin',
                        '-nostdinc', '-c', str(here / 'wifi_tx_queue_fixture.cpp'), '-o', str(obj)],
                       check=True, capture_output=True, text=True, timeout=45)
        command = [str(linker)] + (['-flavor', 'wasm'] if os.name == 'nt' else [])
        subprocess.run(command + ['--no-entry', '--export-all', '--export-memory', '--initial-memory=131072',
                                  str(obj), '-o', str(wasm)], check=True, capture_output=True, text=True, timeout=30)
        result = subprocess.run([node, str(here / 'wifi_tx_queue_fixture.cjs'), str(wasm)],
                                check=True, capture_output=True, text=True, timeout=30)
    data = json.loads(result.stdout)
    wire = base64.b64decode(data.pop('wire_b64'), validate=True)
    return data, wire
