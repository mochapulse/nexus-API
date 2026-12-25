# Wake-on-Demand Home Server with ESP32 and Pinggy

Version 0.2 (draft for iteration)

## 1. Goal

Reach **my own API** from outside home. It runs on a server that stays suspended to RAM (S3) while unused. An ESP32 wakes it with Wake-on-LAN (WoL).

## 2. Requirements

| Requirement | Decision |
|---|---|
| Access from the university | HTTPS over TCP 443 only; its firewall does not allow UDP |
| Home network | UDP allowed (DNS, NTP, WoL) |
| Cost | Only Pinggy Pro (1 seat), everything else free |
| Traffic | 50 GB per month maximum |
| Domain | Pinggy persistent subdomain, no domain purchase |
| Power saving | Suspend after 10 min without use |
| ESP | ESP-IDF, WoL already implemented |

## 3. Overview

There is **a single tunnel** that the ESP32 and the server take turns holding, with the same token and the same URL.

```
                Internet
   Client ──HTTPS──> Pinggy
                        │ SSH tunnel (TCP 443)
          ┌─────────────┴─────────────┐
          │ (asleep)                  │ (awake)
 ┌────────┼───────────── LAN ─────────┼────────┐
 │        v                           v        │
 │     ESP32  ──────── WoL ───────> Server     │
 │     ESP32  <── HTTP heartbeats ── Server    │
 └─────────────────────────────────────────────┘
```

## 4. Components

| Component | Responsibility |
|---|---|
| Pinggy | Public URL, HTTPS and relay |
| ESP32 | Serve while the server sleeps, send WoL, receive heartbeats |
| API | Your logic and storage; records last activity |
| Power agent (server) | Heartbeats, tunnel control and suspend |

## 5. States

```
            POST /_power/wake
 ASLEEP ────────────────────────> WAKING
    ^  ^                            │  │
    │  └── 60 s without heartbeat ──┘  │ first heartbeat
    │                                  v
    └──── "sleeping" notice or 30 s ─ AWAKE
          without heartbeats
```

| State | Tunnel owner | What the client sees |
|---|---|---|
| ASLEEP | ESP32 | Power-on page or 503 |
| WAKING | ESP32 | "Waking up…" |
| AWAKE | Server | The API |

## 6. Flows

### 6.1 Wake

```
Client         ESP32              Server
  │── wake ─────>│                   │
  │<── 202 ──────│                   │
  │              │──── WoL ─────────>│
  │              │<─── heartbeat ────│
  │              │ closes its tunnel │
  │              │──── 200 ─────────>│
  │                                  │ opens tunnel (+force)
  │── GET /health ──────────────────>│
```

Estimated time: 5 to 20 s (to be measured).

### 6.2 Sleep

1. The agent sees 10 min with no requests and none in progress.
2. It notifies the ESP with `sleeping`.
3. It closes its tunnel.
4. It runs `systemctl suspend`.
5. The ESP opens its tunnel.

If the server hangs or the notice is lost, the ESP takes the tunnel back after 30 s without heartbeats.

## 7. Interfaces

### 7.1 Public (served by the ESP32)

| Method and path | Authentication | Response |
|---|---|---|
| `GET /_power` | None | Page with password and button |
| `POST /_power/wake` | `Authorization: Bearer` | `202` |
| `GET /_power/status` | `Authorization: Bearer` | Current state |
| Anything else | None | `503` with `Retry-After` |

Only `wake` wakes the server. Bot requests do not turn it on.

### 7.2 LAN (server to ESP32)

| Method and path | Use |
|---|---|
| `POST /heartbeat` | Every 10 s |
| `POST /sleeping` | Before suspending |

They are signed with HMAC, a shared secret and an increasing counter, so they do not depend on the clock. These routes must only be accepted from the LAN, **not from the tunnel**. Since the tunnel reaches the ESP through a local bridge, use a separate port for them.

### 7.3 Tunnel

```
ssh -p 443 -R0:localhost:PORT \
  -o ServerAliveInterval=30 \
  TOKEN+force@pro.pinggy.io
```

On the ESP32 this is replicated with `david-cermak/libssh`.

## 8. Inactivity rule

- The API stores the time of the last useful request and how many are in progress.
- `/health` and heartbeats do not count.
- Long background jobs must also block suspension.
- Syncing clients must retry with increasing backoff on a `503`.

## 9. Security

- The API requires its own authentication. The public URL is not a secret.
- The ESP rate-limits failed attempts.
- The ESP and the server verify Pinggy's SSH host key.
- **Pinggy terminates TLS**, so it can see the traffic. Avoiding that requires a TLS tunnel and certificate management on both the ESP and the server.
- Secrets encrypted with SOPS + age. Firmware containing the token is not committed; consider ESP32 flash encryption.

## 10. Alternatives considered

| Alternative | Pros | Cons | Decision |
|---|---|---|---|
| Tunnel taking turns | Single payment, same URL | Handover logic | **Chosen** |
| ESP32 forwards everything | Single tunnel owner | ESP limits throughput | Rejected |
| Server tunnel + MQTT on ESP | Simpler firmware | One more service to configure | Plan B |

## 11. Repository

```
infra/
├── compose.yaml        # API
├── agent/              # heartbeats, tunnel, suspend
├── esp/                # ESP-IDF project
├── scripts/            # deploy, backup, restore
├── secrets.enc.env
└── .env.example
```

## 12. To be validated

- [ ] The 7-day trial allows a persistent subdomain.
- [ ] Handover with `+force` keeps the URL.
- [ ] libssh on ESP32 authenticates against Pinggy and stays stable for 24 h.
- [ ] Free RAM on the ESP32 with tunnel and HTTP server.
- [ ] WoL from S3 on the final hardware.
- [ ] Real upload and download speed.
- [ ] From the university: the Pinggy domain loads on port 443.
- [ ] The university network usage policy allows this access.

The API, the agent, the tunnel handover and the firmware can be tested with the laptop. WoL and suspend must be validated on the server.

## 13. Open points

- [NEED MORE CONTEXT (ESP32 model and its memory)]
- [NEED MORE CONTEXT (API language and port)]
- [NEED MORE CONTEXT (which services and data will be synced)]
- [NEED MORE CONTEXT (server operating system)]
- [NEED MORE CONTEXT (what else you want to use on the PC besides the API)]
- Backup of data outside the server: to be defined.
