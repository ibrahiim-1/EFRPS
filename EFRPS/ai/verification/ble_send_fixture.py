"""Run production C++ send policy/packet encoder with installed NDK/Node only."""
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

SCRIPT = r"""
const fs = require('fs'), assert = require('assert/strict');
(async () => {
 const {instance} = await WebAssembly.instantiate(fs.readFileSync(process.argv[1]), {});
 const q = instance.exports;
 assert.equal(q.pairing_policy(),0); // Actual production NVS policy with synthetic storage.
 function run(mode) {
  const result=q.simulate(mode);
  return {result, count:q.count(), high:q.high_water(), retries:q.retry_count(),
   longest:q.longest_us(), ended:q.ended_us(), bytes:Buffer.from(new Uint8Array(q.memory.buffer,q.data(),q.count()*20))};
 }
 const normal=run(0), recovery=run(1), blocked=run(2), fatal=run(3);
 assert.equal(normal.result,0); assert.equal(recovery.result,0);
 assert.equal(recovery.count,1001); assert(normal.bytes.equals(recovery.bytes));
 assert(recovery.retries>0 && recovery.longest>=300000 && recovery.high<=128);
 assert.equal(blocked.result,1); assert(blocked.ended<=1900000 && blocked.high<=128);
 assert.equal(blocked.count,271); assert.equal(fatal.result,2); assert.equal(fatal.retries,0);
 const wire=recovery.bytes.toString('base64');
 for(const r of [normal,recovery,blocked,fatal]) delete r.bytes;
 process.stdout.write(JSON.stringify({normal,recovery,blocked,fatal,wire}));
})().catch(e=>{console.error(e);process.exit(1)});
"""


def run_fixture():
    here = Path(__file__).resolve().parent
    candidates = sorted((Path(os.environ.get('LOCALAPPDATA', '')) / 'Android/Sdk/ndk').glob(
        '*/toolchains/llvm/prebuilt/windows-x86_64/bin/clang++.exe'), reverse=True)
    compiler = str(candidates[0]) if candidates else shutil.which('clang++')
    node = shutil.which('node')
    if not compiler or not node: raise RuntimeError('Existing WASM clang++ and Node required; no auto-install')
    linker = Path(compiler).with_name('ld.lld.exe' if os.name == 'nt' else 'wasm-ld')
    with TemporaryDirectory(prefix='efrps ble policy ') as tmp:
        obj, wasm = Path(tmp) / 'send.o', Path(tmp) / 'send.wasm'
        subprocess.run([compiler, '--target=wasm32', '-O2', '-fno-exceptions', '-fno-rtti', '-fno-builtin',
                        '-nostdinc', '-c', str(here / 'ble_send_fixture.cpp'), '-o', str(obj)],
                       check=True, capture_output=True, text=True, timeout=45)
        subprocess.run([str(linker)] + (['-flavor', 'wasm'] if os.name == 'nt' else []) +
                       ['--no-entry', '--export-all', '--export-memory', '--initial-memory=131072', str(obj), '-o', str(wasm)],
                       check=True, capture_output=True, text=True, timeout=30)
        result = subprocess.run([node, '-e', SCRIPT, str(wasm)], check=True, capture_output=True, text=True, timeout=15)
    stats = json.loads(result.stdout)
    return stats, base64.b64decode(stats.pop('wire'), validate=True)
