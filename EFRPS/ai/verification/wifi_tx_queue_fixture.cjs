// Executes the SAME firmware C++ queue compiled to WASM. All clocks/data fake.
const fs = require('fs');
const assert = require('assert/strict');

(async () => {
  const {instance} = await WebAssembly.instantiate(fs.readFileSync(process.argv[2]), {});
  const q = instance.exports;
  function push(bytes, now) {
    new Uint8Array(q.memory.buffer, q.input_buffer(), bytes.length).set(bytes);
    return q.push(bytes.length, now);
  }
  function run(stall, partial) {
    q.reset();
    const wire = [];
    let rows = 0, calls = 0, failure = null, ended = 0;
    for (let now = 0; now <= 21000000; now += 1000) {
      ended = now;
      if (now <= 20000000 && now % 5000 === 0) {
        // Match the sketch's six-decimal CSV and a realistic uptime width.
        const row = Buffer.from(`${rows},${1540000000 + now},0.000000,1.000000,0.000000,0.009000,0.026000,0.017000\n`);
        if (!push(row, now)) { failure = 'bounded_queue_full'; break; }
        rows++;
      }
      if (q.expired(now)) { failure = 'tcp_backpressure'; break; }
      if (q.due(now, now >= 20000000 ? 1 : 0)) {
        if (now >= 2000000 && now < 2000000 + stall) q.wait(now);
        else {
          const amount = Math.min(q.size(), partial && calls % 2 === 0 ? 97 : 1024);
          const bytes = Buffer.from(new Uint8Array(q.memory.buffer, q.data(), amount));
          assert(q.consume(amount, now)); wire.push(bytes); calls++;
        }
      }
      assert(q.pending() <= q.capacity());
      if (rows === 4001 && q.pending() === 0) break;
    }
    const stats = {rows, calls, failure, ended, high_water: q.high_water(), waits: q.waits(),
                   longest_stall_us: q.longest_stall(), pending: q.pending()};
    return {stats, bytes: Buffer.concat(wire)};
  }
  const normal = run(0, false), recovery = run(300000, true), blocked = run(2000000, true);
  assert.equal(normal.stats.failure, null); assert.equal(recovery.stats.failure, null);
  assert.equal(normal.stats.rows, 4001); assert.equal(recovery.stats.rows, 4001);
  assert(normal.stats.calls < 1200);  // Reduces per-sample writes, not just timeout tuning.
  assert(recovery.stats.waits > 0 && recovery.stats.longest_stall_us > 250000);
  assert(recovery.stats.high_water <= 8192 && recovery.stats.pending === 0);
  assert(normal.bytes.equals(recovery.bytes));  // No drops/reorder/duplicates across ring wraps/partial sends.
  assert(['tcp_backpressure', 'bounded_queue_full'].includes(blocked.stats.failure));
  assert(blocked.stats.ended <= 2600000 && blocked.stats.high_water <= 8192);
  // Force-drain STOP path, invalid send count, overflow and reset are fail-closed.
  q.reset(); const marker = Buffer.from('#STOPPED fixture\n');
  assert(push(marker, 0)); assert.equal(q.due(0, 0), 0); assert.equal(q.due(0, 1), 1);
  assert.equal(q.consume(q.size() + 1, 0), 0); assert(q.consume(q.size(), 1));
  q.reset(); const chunk = Buffer.alloc(256, 120);
  for (let i = 0; i < 32; i++) assert(push(chunk, i));
  assert.equal(push(chunk, 32), 0); assert.equal(q.pending(), 8192);
  q.reset(); assert.equal(q.pending(), 0); assert.equal(q.waits(), 0);
  process.stdout.write(JSON.stringify({normal: normal.stats, recovery: recovery.stats,
    blocked: blocked.stats, wire_b64: recovery.bytes.toString('base64')}));
})().catch(error => { console.error(error); process.exit(1); });
