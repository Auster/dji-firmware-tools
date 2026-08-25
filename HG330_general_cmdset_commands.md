# HG330 Ground Unit — DUML General (cmd_set 0x00) Command Map

Enumeration of every General-set command that the HG330 video-transmission **ground**
unit answers, as seen from a PC host (DUML address PC.1 = type 10, id 1) over the UART
service port. Captured with the `duml-sniffer` MCP tool by sweeping cmd_id 0x00–0xFF to
each reachable device and recording replies.

Command names come from `comm_dissector/wireshark/dji-dumlv1-general.lua`.

## Method / scope

- Source: PC.1. Transport: UART. cmd_set: 0x00 (General). attribute 0x40 (request, ack).
- "Implemented" = device returned a **non-`e0`** reply (real data or a specific return
  code). `e0` = command recognised but **unsupported/stub**. Silent = no reply.
- Pacing: 80 ms inter-command spacing drops packets; authoritative results re-swept at
  130–150 ms. See *Caveats*.

### Return-byte legend (payload[0])
| ret | meaning |
|-----|---------|
| `00` | OK / success |
| `e0` | unsupported command (stub) |
| `e1` `e3` `e6` `e7` `ed` `f5` `d6` `dd` `ff` | device-specific return/status (command IS implemented) |

A device that returns `e0` to almost everything ("ACK-all") is listed only by its
**implemented** (non-`e0`) commands below; assume every other cmd_id 0x00–0xFF returns
`e0` on that device unless noted silent.

## Reachable devices from PC.1

| DUML addr | device type | identity (cmd 0x01 / 0xFF) | behaviour |
|-----------|-------------|----------------------------|-----------|
| 3:0  | Flight Controller    | NAVI ai900v3 / hg330 loader 20210407   | selective (silent = unsupported) |
| 13:1 | Transcoder-GND       | E2 HG330 DS, Nov 20 2024               | selective below 0x4e, ACK-all above |
| 13:2 | Transcoder-GND (core2)| HG330 DS Ver.04                       | ACK-all |
| 14:0 | HD-Link-GND          | WM220 SDR_HDVT_GND 20151116 / HG330 VRX| ACK-all |
| 31:0 | Accessory            | HG330 DS Ver.A                         | ACK-all |

Not addressable from PC.1: App(2), Camera(1), Gimbal(4), Center Board(5), Remote(6),
WiFi(7), Air-side Transcoder/HDLink(8,9), Battery(11), ESC(12), S2P(15,16), Mono/Bino(17,18),
FPGA(19,20), Glass(21), Base Station(22), XU(23), RC Battery(24), IMU(25), GPS/RTK(26),
WiFi-GND(27), Signal Converter(28), **PMU(29) — 0 replies at id0 and id3**, and FC ids > 0.
(Universal 0:0 routing answers from 13:1.)

---

## FC 3:0 — Flight Controller
Selective responder: silent for any command it does not implement.

| cmd | name | reply |
|-----|------|-------|
| 0x01 | Version Inquiry | version blob |
| 0x07 | Enter Loader† | `e1 …` |
| 0x08 | Update Confirm | `e1 00030004` |
| 0x09 | Update Transmit | `f5 …` |
| 0x0a | Update Finish | `f5` |
| 0x0b | Reboot Chip† | `00` |
| 0x0c | Get Device State | `00 0001000000` |
| 0xff | Query Device Info | "NAVI hg330\|loader 20210407\|164407" |

All other cmd_ids: **no reply** (not implemented). Note: FC does NOT answer 0x00 Ping.

## Transcoder 13:1 (main core) — "E2 HG330 DS"
Silent (no handler) for 0x0c–0x4d; `e0` stub for most of 0x4e–0xff; implemented:

| cmd | name | reply |
|-----|------|-------|
| 0x00 | Ping | `00` |
| 0x01 | Version Inquiry | "HG330 DS Ver.04" |
| 0x0b | Reboot Chip† | `00` |
| 0x51 | Get Serial Number | `d6 …` |
| 0x54 | Get Temperature Info | `ff` |
| 0x59 | Test Mode | `00` |
| 0x5a | Play Sound | `00` |
| 0x5b | (unnamed) | `e3` |
| 0x60 | Auto Test Info | `e3` |
| 0x76 | (unnamed) | `e3` |
| 0x86 | (unnamed) | 64-byte zero blob |
| 0x88 | (unnamed) | `e3` |
| 0xfa | Log Control | `e6` |
| 0xfe | Self Define | `d6` |
| 0xff | Query Device Info | "E2 HG330 DS Nov 20 2024\|12:29:12" |

## Transcoder 13:2 (core 2) — "HG330 DS Ver.04"
ACK-all (rest = `e0`). Implemented:

| cmd | name | reply |
|-----|------|-------|
| 0x00 | Ping | `00` |
| 0x01 | Version Inquiry | "HG330 DS Ver.04" |
| 0x08 | Update Confirm | `01` |
| 0x09 | Update Transmit | `ed` |
| 0x0a | Update Finish | `01` |
| 0x0c | Get Device State | `00 0001000000` |
| 0x2a | FileTrans General Trans | `dd` |
| 0x41 | Fw Update Push Control | `00` |
| 0x4f | Get Cfg File | (empty) |
| 0x81 | Component Identity Push | platform name + type/index blob |
| 0x83 | SWARM Upgrade Request | `ed` |
| 0x84 | SWARM Upgrade Negotiate | `ed` |
| 0x85 | SWARM Upgrade Trigger | `ed` |
| 0x89 | (unnamed) | `e3` |
| 0x93 | (unnamed) | `ed` |
| 0x94 | (unnamed) | `ed` |
| 0x96 | (unnamed) | `0100` |
| 0xaa | (unnamed) | `010000000034…` |
| 0xfa | Log Control | `00 12000000` |

## HD-Link 14:0 — "WM220 SDR_HDVT_GND"
ACK-all (rest = `e0`). Implemented:

| cmd | name | reply |
|-----|------|-------|
| 0x00 | Ping | `00` |
| 0x01 | Version Inquiry | "HG330 VRX" / WM220 SDR fields |
| 0x0d | Set Device Version | `e7` |
| 0x22 | File Send | `e7` |
| 0x26 | FileTrans App→Camera | `e7` |
| 0x32 | Activate Config | `e7` |
| 0x44 | (unnamed) | `00` |
| 0x45 | Sleep Control | `0002` |
| 0x54 | Get Temperature Info | `00 f401` |
| 0xfa | Log Control | `00000…` |
| 0xfd | Dump Frame Buffer | `00` |
| 0xff | Query Device Info | "WM220 SDR_HDVT_GND 20151116\|01" |

## Accessory 31:0 — "HG330 DS Ver.A"
ACK-all (rest = `e0`). Implemented:

| cmd | name | reply |
|-----|------|-------|
| 0x00 | Ping | `00` |
| 0x01 | Version Inquiry | "HG330 DS Ver.A" |
| 0x0c | Get Device State | `00 0001000000` |
| 0x2a | FileTrans General Trans | `dd` |
| 0x37 | (unnamed) | `00` |
| 0x51 | Get Serial Number | `d6` |
| 0x54 | Get Temperature Info | `ff` |
| 0x59 | Test Mode | `00` |
| 0x5a | Play Sound | `00` |
| 0x5b | (unnamed) | `00` |
| 0x60 | Auto Test Info | `e3` |
| 0x76 | (unnamed) | `e3` |
| 0x86 | (unnamed) | `e3` |
| 0x88 | (unnamed) | `e3` |
| 0x89 | (unnamed) | `e3` |
| 0x97 | (unnamed) | `0000` |
| 0x9a | (unnamed) | `000000` |
| 0x9b | (unnamed) | `000200000000000000` |
| 0xfa | Log Control | `0000000000` |

---

## Caveats

- **Excluded from sweep** (reboot/restart class, to keep the live bus up):
  `0x07` Enter Loader, `0x0b` Reboot Chip, `0x46` Shutdown Notification. FC and 13:1 were
  hit by 0x0b in the first pass (returned `00`) before exclusion; the UART link survived.
- **Pacing artifact:** the first ~30 commands of an 80 ms burst were dropped on some
  devices (false "silent"). FC, 13:1, and the HDLink/Accessory low ranges were re-swept at
  130–150 ms and are authoritative. 13:2's silent set (0x0f, 0x2e, 0x2f, 0x42, 0x98) is
  from the 80 ms pass and may be a few E0s short.
- Replies show the ground unit only. Air-side components are not on this bus.
- The full General-set name table (all 0x00–0xFF, not just implemented here) lives in
  `comm_dissector/wireshark/dji-dumlv1-general.lua`.
