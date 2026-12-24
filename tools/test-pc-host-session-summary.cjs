'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {observe} = require('./pc-host-session-summary.cjs');

function line(stage, reason=0, sent=0, time='23:59:00', key='993512') {
  return '12-02 ' + time + '.300 1080 2100 I A03331/SesameLanHost: stage=' + stage +
    ' reason=' + reason + ' sent=' + sent + ' run=' + key;
}

test('distinguish a relay candidate from first video and post-start heartbeats',async()=>{
  const s=await observe([line('armed'),line('transport',4),line('relay_history',7),
    line('first_h264_sent',0,5),line('attended_streaming',1,62,'23:59:30'),
    line('standby_streaming',1,500,'00:10:00').replace('12-02','12-03'),line('stopped',0,630)]);
  assert.deepEqual(s,[{route:'relay',relayCandidates:['tcp','udp','tcp-failed'],firstFrame:true,
    frames:630,spanSeconds:660,heartbeats:2,stop:0}]);
});

test('a route alone, including relay without punch candidates, cannot assert delivery or fallback',async()=>{
  const s=await observe([line('armed'),line('transport',4),line('relay_history'),line('stopped',12)]);
  assert.deepEqual(s,[{route:'relay',relayCandidates:[],firstFrame:false,
    frames:0,spanSeconds:null,heartbeats:0,stop:12}]);
});

test('first-contact relay policy is distinct from a failed public punch',async()=>{
  const s=await observe([line('armed'),line('transport',4),line('relay_history'),
    line('last_relay_offer',6),line('last_relay_offer',99),line('stopped',13,1),
    line('armed'),line('transport',4),line('relay_history',10),line('last_relay_offer',1)]);
  assert.equal(s[0].lastRelayOffer,'unverified-source');
  assert.deepEqual(s[0].relayCandidates,[]);
  assert.equal(s[1].lastRelayOffer,'requested');
  assert.deepEqual(s[1].relayCandidates,['udp','udp-failed']);
});

test('trust diagnosis accepts only fixed codes for an active run, never credentials or aliases',async()=>{
  const rows=[line('trusted_check',5),line('armed'),line('trusted_check',255,9),
    line('trusted_check',5)+' token=SECRET',line('trusted_check',1),line('trusted_check',5),
    line('stopped',65),line('trusted_check',5)];
  for(const value of [2,3,4,5,6,7]) rows.push(line('armed'),line('trusted_check',value));
  const result=await observe(rows);
  assert.deepEqual(result.map(r=>r.trustCheck),['v2-unavailable','not-enrolled','token-missing',
    'binding-mismatch','verified','unsupported-identity','slots-full']);
  assert.equal(result[0].stop,65);
  assert.doesNotMatch(JSON.stringify(result),/SECRET|993512|1080|token=/);
});

test('ignore unrelated output and stale messages after a restart or local stop',async()=>{
  const s=await observe(['token=SECRET',line('first_h264_sent',0,1),line('armed'),line('transport',3),
    line('stopped',44),line('first_h264_sent',0,5),line('armed'),line('transport',2),
    line('transport',4)+' SECRET',line('relay_history',2),line('first_h264_sent',0,2),
    line('attended_streaming',1,1),line('input_stopped',7)]);
  assert.deepEqual(s.map(x=>[x.route,x.firstFrame,x.heartbeats,x.relayCandidates]),[
    ['udp-kcp',false,0,null],['tcp',true,0,null]]);
  assert.doesNotMatch(JSON.stringify(s),/SECRET|993512|1080|input_stopped/);
  assert.equal((await observe(Array(50).fill(line('armed')))).length,20);
});
