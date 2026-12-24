'use strict';
// Read a bounded tail of locally filtered hilog via stdin. Don't echo lines,
// process identifiers, peer details, input events or arbitrary reason strings.
const {createInterface} = require('node:readline');
const routes = ['unknown','lan','tcp','udp-kcp','relay'];
// Only fixed result codes. Never include the controller ID, server or token.
const trustChecks = [null, 'v2-unavailable', 'not-enrolled', 'token-missing', 'binding-mismatch',
  'verified', 'unsupported-identity', 'slots-full'];
const row = /(?:^|[ /])SesameLanHost:\s+stage=(armed|transport|trusted_check|relay_history|last_relay_offer|first_h264_sent|attended_streaming|standby_streaming|stopped) reason=(-?\d{1,3}) sent=(\d{1,12}) run=([1-9]\d{0,15})\s*$/;
const timestamp = /(?:^|\s)(\d\d)-(\d\d)\s+(\d\d):(\d\d):(\d\d)\.(\d{3})/;

async function observe(lines) {
  const runs = new Map(), tail = [];
  for await (const line of lines) {
    if (line.length > 512) continue;
    const m = row.exec(line);
    if (!m) continue;
    const [,event,reason,count,key] = m;
    const value = Number(reason), sent = Number(count);
    // Missing start after log rotation is not evidence of a new connection.
    if (event === 'armed' && value === 0 && sent === 0) {
      if (tail.length === 20) {
        const removed = tail.shift();
        if (runs.get(removed.key) === removed) runs.delete(removed.key);
      }
      const entry = {key, route:'unknown', firstFrame:false, frames:0, heartbeats:0,
        spanSeconds:null, relayCandidates:null, stop:null};
      tail.push(entry);
      runs.set(key, entry);
      continue;
    }
    const run = runs.get(key);
    if (!run || sent < run.frames) continue;
    if (event === 'transport' && value >= 1 && value <= 4 && run.route === 'unknown') {
      run.route = routes[value];
    } else if (event === 'relay_history' && run.route === 'relay' && value >= 0 && value <= 15) {
      run.relayCandidates = ['tcp','udp','tcp-failed','udp-failed'].filter((_,i)=>value & (1 << i));
    } else if (event === 'last_relay_offer' && run.route === 'relay' && value >= 1 && value <= 7) {
      // Not proof that a direct attempt failed. Use relayCandidates separately.
      run.lastRelayOffer = ['requested','forced','symmetric-nat','webrtc-only','reserved-port',
        'unverified-source','local-request'][value - 1];
    } else if (event === 'trusted_check') {
      if (!trustChecks[value] || run.trustCheck) continue;
      run.trustCheck = trustChecks[value];
    } else if (event === 'stopped') {
      run.stop = value;
      runs.delete(key);
    } else if (event === 'first_h264_sent' && sent > 0 && !run.firstFrame) {
      run.firstFrame = true;
      run.start = time(line);
    } else if (event.endsWith('_streaming') && run.firstFrame) {
      run.heartbeats++;
      const now = time(line);
      if (run.start != null && now != null && now >= run.start) {
        run.spanSeconds = Math.floor((now - run.start) / 1000);
      }
    }
    run.frames = sent;
  }
  return tail.map(({key, start, ...summary}) => summary);
}

function time(line) {
  const fields = timestamp.exec(line);
  if (!fields) return null;
  const [,month,day,hour,minute,second,ms] = fields.map(Number);
  return Date.UTC(2000, month-1, day, hour, minute, second, ms);
}

module.exports = {observe};
if (require.main === module) {
  observe(createInterface({input: process.stdin, crlfDelay: Infinity})).then(
    out => console.log(JSON.stringify(out,null,2)),
    () => { console.error('Cannot read PC host diagnostics'); process.exitCode = 1; }
  );
}
