// WebSocket capacity test: open CONNECTIONS sockets through the gateway,
// hold them, and exchange a heartbeat on each.
//
//   k6 run -e BASE_URL=ws://gateway:9080 -e JWT_ACCESS_MOBILE_SECRET=... \
//          -e CONNECTIONS=20000 -e RAMP=5m -e HOLD=10m loadtest/ws.js
//
// Each VU is one user holding one socket. The load generator needs a high
// open-file limit (ulimit -n) and, above ~28k sockets towards one gateway
// address, several source IPs or several generators.
import ws from 'k6/ws';
import { check } from 'k6';
import { Counter, Trend } from 'k6/metrics';
import { accessToken, vuUser } from './lib/token.js';

const BASE_URL = __ENV.BASE_URL || 'ws://127.0.0.1:9080';
const CONNECTIONS = Number(__ENV.CONNECTIONS || 1000);
const RAMP = __ENV.RAMP || '1m';
const HOLD = __ENV.HOLD || '2m';
const HOLD_MS = Number(__ENV.SOCKET_LIFETIME_MS || 60000);
const PING_MS = Number(__ENV.PING_INTERVAL_MS || 25000);

const connectTime = new Trend('ws_connect_time', true);
const handshakeFailed = new Counter('ws_handshake_failed');
const droppedEarly = new Counter('ws_dropped_early');

export const options = {
  scenarios: {
    sockets: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [
        { target: CONNECTIONS, duration: RAMP },
        { target: CONNECTIONS, duration: HOLD },
        { target: 0, duration: '30s' },
      ],
      gracefulRampDown: '30s',
    },
  },
  thresholds: {
    ws_handshake_failed: ['count<1'],
    ws_dropped_early: ['count<1'],
    ws_connect_time: ['p(95)<1000'],
  },
};

export default function () {
  const token = accessToken(vuUser(__VU));
  const url = `${BASE_URL}/socket.io/?EIO=4&transport=websocket`;
  const started = Date.now();
  let closedByTest = false;

  const res = ws.connect(url, { headers: { Authorization: `Bearer ${token}` } }, (socket) => {
    socket.on('open', () => {
      connectTime.add(Date.now() - started);
      // Engine.IO v4 heartbeat is server-driven ("2" ping -> "3" pong).
      socket.setInterval(() => socket.send('3'), PING_MS);
      socket.setTimeout(() => {
        closedByTest = true;
        socket.close();
      }, HOLD_MS);
    });
    socket.on('message', (msg) => {
      if (msg === '2') socket.send('3');
    });
    socket.on('close', () => {
      if (!closedByTest) droppedEarly.add(1);
    });
  });

  const ok = check(res, { 'upgraded (101)': (r) => r && r.status === 101 });
  if (!ok) {
    handshakeFailed.add(1, { status: String(res ? res.status : 0) });
  }
}
