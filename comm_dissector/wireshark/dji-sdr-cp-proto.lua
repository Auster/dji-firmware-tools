-- DJI SDR/CP Command protocol dissector
--
-- A DISTINCT protocol from DUMLv1 (does NOT use the 0x55 SOF). Carried between the OcuSync SDR
-- baseband coprocessor (CP, cp_RTOS.bin) and the ground video receiver (dji_hdvt_gnd, Pigeon SoC).
-- Reverse engineered from HG330DS module 1602 (dji_hdvt_gnd FUN_000243b0, the CP command dispatcher).
--
-- Frame layout (little-endian):
--   [0:4]  magic  = CE FA ED FE
--   [4]    len_lo
--   [5]    len_hi (bits 0..1) + flags (bits 6..7; bit6 = valid/direction, checked by the receiver)
--          => body length = len_lo | ((len_hi & 0x03) << 8)   (10-bit, max 1023)
--   [6]    cmd_id  (body[0])
--   [7:]   payload (body[1 .. body_len-1])
--
-- Command names are behaviour-derived from the receiver switch (few are string-named in firmware);
-- unknown ids fall back to "SDR CMD 0xNN". This protocol is internal (CP<->VRX) — decode a captured
-- blob via "Decode As" -> "dji_sdr_cp", or rely on the CE-FA-ED-FE heuristic.

local proto_sdr_cp = Proto ("dji_sdr_cp", "DJI SDR/CP Command")

-- Behaviour-derived labels (from dji_hdvt_gnd FUN_000243b0 case actions):
--   Fwd  = forwarded to Eagle2 (transparent transmission)
--   Set  = copies payload into the HDVT context struct
--   Evt  = signals a worker thread (duss_osal_event_set)
-- Names resolved by mapping the receiver's if/else dispatch (cmp r6,#id -> beq block) to the log
-- string in each block (dji_hdvt_gnd FUN_000243b0). Unresolved ids keep a behaviour label
-- (Fwd = forwarded to Eagle2, Set = writes ctx struct, Event = signals a thread) or "SDR Cmd 0xNN".
local SDR_CP_CMD_TEXT = {
    -- confirmed (string-mapped):
    [0x82] = 'Pairing Status',
    [0x86] = 'Push VT Signal Quality',
    [0x87] = 'Get VT Config',
    [0x8c] = 'FC OSD Push Control',
    [0x8d] = 'Config GPS From App',
    [0x8f] = 'Set SDR Silent',
    [0x92] = 'DUML Transparent Transmit (msg 0x11)',
    [0x95] = 'Request Reboot Self',
    [0x96] = 'Glass Connect Ind',
    [0x98] = 'Code Rate',
    [0x9b] = 'DUML Transparent Transmit (msg 0x3a)',
    [0xa7] = 'Set Analog Mode',
    [0xd2] = 'Get Topo/Capacity',
    [0xd3] = 'Set Liveview',
    [0xd7] = 'Relay Func Status Push',
    -- behaviour-labelled (action known, name not string-mapped):
    [0x1f] = 'SDR Cmd 0x1F',
    [0x80] = 'Fwd 0x80',
    [0x81] = 'Event 0x81',
    [0x85] = 'Fwd 0x85',
    [0x8a] = 'Set 0x8A',
    [0x93] = 'Set/Fwd 0x93',
    [0x9c] = 'Fwd 0x9C',
    [0xa3] = 'Fwd 0xA3',
    [0xa8] = 'Fwd 0xA8',
    [0xac] = 'Fwd 0xAC',
    [0xae] = 'Fwd/Event 0xAE',
    [0xb3] = 'Set 0xB3',
    [0xb4] = 'Set/Fwd 0xB4',
    [0xba] = 'Set 0xBA',
    [0xbb] = 'Fwd 0xBB',
    [0xc2] = 'Fwd 0xC2',
    [0xc5] = 'Event 0xC5',
    [0xd5] = 'Set 0xD5',
    -- acks/state-only (no distinctive action recovered):
    [0x83] = 'SDR Cmd 0x83', [0x84] = 'SDR Cmd 0x84', [0x88] = 'SDR Cmd 0x88',
    [0x8b] = 'SDR Cmd 0x8B', [0x90] = 'SDR Cmd 0x90', [0x91] = 'SDR Cmd 0x91',
    [0x94] = 'SDR Cmd 0x94', [0x97] = 'SDR Cmd 0x97', [0x99] = 'SDR Cmd 0x99',
    [0x9a] = 'SDR Cmd 0x9A', [0x9f] = 'SDR Cmd 0x9F', [0xa0] = 'SDR Cmd 0xA0',
    [0xa1] = 'SDR Cmd 0xA1', [0xa5] = 'SDR Cmd 0xA5', [0xaa] = 'SDR Cmd 0xAA',
    [0xad] = 'SDR Cmd 0xAD', [0xb1] = 'SDR Cmd 0xB1', [0xb5] = 'SDR Cmd 0xB5',
    [0xc1] = 'SDR Cmd 0xC1', [0xc3] = 'SDR Cmd 0xC3', [0xcc] = 'SDR Cmd 0xCC',
}

local f = proto_sdr_cp.fields
f.magic     = ProtoField.uint32 ("dji_sdr_cp.magic", "Magic", base.HEX, nil, nil, "Frame magic (0xFEEDFACE / CE FA ED FE LE)")
f.length    = ProtoField.uint16 ("dji_sdr_cp.length", "Body Length", base.DEC, nil, 0x03ff, "10-bit body length")
f.flags     = ProtoField.uint8  ("dji_sdr_cp.flags", "Flags", base.HEX, nil, 0xc0, "len_hi byte flags (bit6 = valid/direction)")
f.cmd_id    = ProtoField.uint8  ("dji_sdr_cp.cmd_id", "Command", base.HEX, SDR_CP_CMD_TEXT, nil)
f.payload   = ProtoField.bytes  ("dji_sdr_cp.payload", "Payload", base.SPACE)

local SDR_CP_MAGIC = 0xFEEDFACE  -- bytes CE FA ED FE, read little-endian

function proto_sdr_cp.dissector (buffer, pinfo, tree)
    local blen = buffer:len()
    if (blen < 7) then return 0 end
    if (buffer(0,4):le_uint() ~= SDR_CP_MAGIC) then return 0 end

    pinfo.cols.protocol = "DJI SDR/CP"

    local subtree = tree:add (proto_sdr_cp, buffer(), "DJI SDR/CP Command")
    subtree:add_le (f.magic, buffer(0,4))

    local body_len = buffer(4,1):uint() + bit.band(buffer(5,1):uint(), 0x03) * 256
    subtree:add_le (f.length, buffer(4,2))
    subtree:add    (f.flags, buffer(5,1))

    local cmd = buffer(6,1):uint()
    subtree:add    (f.cmd_id, buffer(6,1))

    local name = SDR_CP_CMD_TEXT[cmd] or string.format("SDR Cmd 0x%02X", cmd)
    pinfo.cols.info = string.format("SDR/CP: %s", name)

    -- payload = remaining body after cmd_id
    local pl_len = body_len - 1
    if (pl_len > 0) and (blen > 7) then
        local avail = blen - 7
        if (pl_len > avail) then pl_len = avail end
        subtree:add (f.payload, buffer(7, pl_len))
    end

    return 6 + body_len
end

-- Heuristic: recognise CE FA ED FE at the start of a payload on common carriers.
local function sdr_cp_heur (buffer, pinfo, tree)
    if (buffer:len() < 7) then return false end
    if (buffer(0,4):le_uint() ~= SDR_CP_MAGIC) then return false end
    proto_sdr_cp.dissector (buffer, pinfo, tree)
    return true
end

pcall(function() proto_sdr_cp:register_heuristic("usb.bulk", sdr_cp_heur) end)
pcall(function() proto_sdr_cp:register_heuristic("tcp", sdr_cp_heur) end)
pcall(function() DissectorTable.get("usb.product"):add_for_decode_as(proto_sdr_cp) end)
