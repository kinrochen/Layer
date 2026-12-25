// Exercise the shipped functions without widening the three-export plugin ABI.
// This test imports only this repository's trusted NightTrain source.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = file => readFileSync(new URL("../../Plugins/NightTrain.layerplugin/" + file, import.meta.url), "utf8");
const source = read("main.js");
const api = await import("data:text/javascript;base64," + Buffer.from(source +
  "\nexport { advance, timing, remainingText, LINES };").toString("base64"));
const { advance, timing, remainingText, LINES } = api;
const initial = JSON.parse(read("manifest.json")).defaults;
const begin = (minutes = 25, line = "coast") => ({ type: "start", task: "画新版图标", minutes, line });
const pause = { type: "pause" }, collect = {type: "collect", memo: "明早继续"}, cancel = {type:"cancel"};
const start = new Date(2026, 11, 25, 23, 58).valueOf();
const min = 60_000;
const reopen = s => JSON.parse(JSON.stringify(s));

test("五条线路、三种预设和自定上下界，拒绝错误值", () => {
  assert.equal(Object.keys(LINES).length, 5);
  for (const line of Object.keys(LINES)) for (const n of [1,25,45,60,180]) {
    const session = advance(initial, begin(n,line), start);
    assert.equal(session.data.ride.line, line);
    assert.equal(session.data.ride.end, start + n*min);
  }
  for (const n of [-5,0,181,1.5,NaN,Infinity,"25"]) assert.equal(advance(initial,begin(n),start),initial);
  assert.equal(advance(initial,begin(25,"toString"),start),initial);
  assert.equal(remainingText(1),"00:01");
  assert.equal(remainingText(0),"00:00");
  assert.equal(remainingText(60*min),"1:00:00");
});
test("重开和跨日按截止时间恢复，收票前不会跳过到站或被下车覆盖", () => {
  const ride = reopen(advance(initial,begin(),start));
  assert.equal(timing(ride.data.ride, start-1).progress,0);
  assert.equal(timing(ride.data.ride, start+2*min).remaining,23*min);
  assert.equal(advance(ride,collect,start+25*min-1),ride);
  assert.equal(timing(ride.data.ride,start+25*min).phase,"arrived");
  assert.equal(advance(ride,cancel,start+25*min),ride);
  const completed = advance(ride,collect,start+2*86400000);
  assert.equal(completed.data.tickets[0].end,start+25*min);
  assert.equal(completed.data.tickets[0].memo,collect.memo);
  assert.equal(advance(completed,collect,start+3*86400000),completed);
});
test("多次暂停、恢复、切到托盘，暂停的时间不计入专注", () => {
  let s = advance(initial,begin(45,"tokyo"),start);
  s = reopen(advance(s,pause,start+5*min));
  assert.equal(timing(s.data.ride,start+999*min).remaining,40*min);
  s = advance(s,pause,start+1000*min);
  s = advance(s,pause,start+1010*min);
  s = advance(s,pause,start+1012*min);
  assert.equal(s.data.ride.end,start+1042*min);
  assert.equal(timing(s.data.ride,start+1042*min).phase,"arrived");
});
test("提前结束不出票，保留输入与路线，重新乘车沿用原票的任务和设置", () => {
  let s = advance(initial,begin(9,"snow"),start);
  s = advance(s,cancel,start+5);
  assert.equal(s.data.count,0);
  assert.equal(s.data.task,begin().task);
  assert.equal(s.settings.line,"snow");
  s = advance(s,begin(9,"snow"),start);
  s = advance(s,collect,start+9*min);
  s = advance(s,{...begin(),type:"setup",task:"other"},start+10*min);
  s = advance(s,{type:"repeat",id:1},start+10*min);
  assert.equal(s.settings.minutes,9);
  assert.equal(s.data.task,begin().task);
  assert.equal(s.data.ride,null);
});
test("40 张车票在中文、转义和表情混合输入下仍满足 32 KiB 限额", () => {
  let state = initial;
  const title = "列車🛤️".repeat(20);
  for (let i = 0; i < 73; i++) {
    const t = start+i*min;
    state = advance(state,{...begin(1,"mars"),task:title},t);
    assert.ok(Buffer.byteLength(JSON.stringify(state)) <= 32768);
    state = advance(state,{type:"collect",memo: "🌔雲海\n".repeat(72)},t+min);
    assert.equal(state.data.tickets[0].task.isWellFormed(),true);
    assert.ok(Buffer.byteLength(JSON.stringify(state)) <= 32768);
  }
  assert.equal(state.data.tickets.length,40);
  assert.equal(state.data.tickets.at(-1).id,34);
});
