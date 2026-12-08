#!/usr/bin/env node
'use strict';
/**
 * Aquamap 房间服务端 · 双 peer 联机自检
 *
 * 为什么需要这个：仓库自带的 tools/verify-room-live.js 要 require('electron')，
 * 根项目装依赖几百 MB，为一次自检不值当。本脚本只依赖服务端自己的 node_modules/ws。
 *
 * 用法（在服务端目录下跑，让它能找到 node_modules/ws）：
 *   node verify-room.js                                     # ws://127.0.0.1:8787
 *   node verify-room.js ws://123.60.86.168:8787              # 公网直连
 *   node verify-room.js wss://room.example.com               # 域名 + WSS（端口缺省 443）
 *   node verify-room.js ws://127.0.0.1:8787 测试房 --pass 口令
 *
 * 退出码：0=PASS、1=FAIL、2=环境问题（找不到 ws）
 * PASS 判据（四项全中）：甲收到 welcome、乙的 welcome.peers 含甲、甲收到 peer-join、ping → pong
 */
const path = require('path');
const crypto = require('crypto');

let WebSocket;
try {
  WebSocket = require('ws');
} catch {
  try {
    WebSocket = require(path.join(process.cwd(), 'node_modules', 'ws'));
  } catch {
    console.error('[环境] 找不到 ws 模块 —— 请在服务端目录（含 node_modules/ws）下运行');
    process.exit(2);
  }
}

const raw = process.argv.slice(2);
const positional = raw.filter((a) => !a.startsWith('--'));
const passIdx = raw.indexOf('--pass');
const pass = passIdx >= 0 ? (raw[passIdx + 1] || '') : '';
// --pass 的值不能被当位置参数
const cleaned = positional.filter((a, i) => !(passIdx >= 0 && raw.indexOf(a) === passIdx + 1));

let base = cleaned[0] || 'ws://127.0.0.1:8787';
const roomName = cleaned[1] || '联机自检';
base = base.replace(/\/+$/, '');
const url = base.endsWith('/ws') ? base : base + '/ws'; // 服务端 WS 路径固定 /ws

// 房间 key：服务端只要求 16~64 位小写 hex，拼法（这里是 sha256(房间|口令)）由客户端决定
const roomKey = crypto.createHash('sha256').update(`${roomName}|${pass}`).digest('hex');

console.log(`目标: ${url}   房间: ${roomName}${pass ? '（带口令）' : ''}`);

const logs = [];
const state = { welcomeA: null, welcomeB: null, peerJoin: false, pong: false };

function peer(pid, nick) {
  const ws = new WebSocket(url);
  ws.on('open', () => ws.send(JSON.stringify({ t: 'hello', v: 2, room: roomKey, nick, pid })));
  ws.on('message', (m) => {
    const s = m.toString();
    logs.push(`[${nick}] <- ${s.slice(0, 180)}`);
    if (nick === '甲' && s.includes('"t":"welcome"')) state.welcomeA = s;
    if (nick === '乙' && s.includes('"t":"welcome"')) {
      state.welcomeB = s;
      if (s.includes('peerAAAA1')) state.peerJoin = true;
    }
    if (nick === '甲' && s.includes('"t":"peer-join"')) state.peerJoin = true;
    if (s.includes('"t":"pong"')) state.pong = true;
    if (s.includes('"t":"err"')) logs.push(`  ↑ 服务端错误帧，重点读懂它（bad-version / bad-room / room-full 等）`);
  });
  ws.on('close', (c, r) => logs.push(`[${nick}] CLOSED ${c} ${r}`));
  ws.on('error', (e) => logs.push(`[${nick}] ERR ${e.message}`));
  return ws;
}

const a = peer('peerAAAA1', '甲');
setTimeout(() => peer('peerBBBB2', '乙'), 700);
setTimeout(() => a.send(JSON.stringify({ t: 'ping', ts: Date.now() })), 1400);

setTimeout(() => {
  console.log(logs.join('\n'));
  const ok = !!state.welcomeA && !!state.welcomeB && state.peerJoin && state.pong;
  console.log('---');
  console.log(ok ? 'PASS：握手 + 入房 + 互相可见 + 心跳全通' : 'FAIL：对照上面的日志，常见原因 → 版本不符(4001) / 房间 key 非法(4002) / 房间满(4003) / 服务未启动或端口不通');
  process.exit(ok ? 0 : 1);
}, 5000);
