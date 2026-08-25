-- DJI DUML v1 HD Link Extended Dissector
-- Extension for dji-dumlv1-proto.lua, cmd_set 0x09 (HD Link)
-- Adds dissectors for previously undocumented HD Link commands.

local f = DJI_DUMLv1_PROTO.fields

-- ===========================================================================
-- HD Link - HDLnk Channel Plan Push - 0xF6
-- ===========================================================================
--
-- Sent by HD Link GND (type 0x0E) → PC (type 0x0A) at approximately 10 Hz.
-- Reports the OFDM frequency-hopping channel plan and per-channel link quality.
--
-- Payload is always 163 bytes, fixed 32-slot Structure-of-Arrays (SoA):
--
--   Offset  Size        Description
--   ------  ----------  --------------------------------------------------
--   0       1           Sub-type (observed: 0x32)
--   1       1           Bandwidth mode (0=20 MHz, 2=40 MHz)
--   2       1           n_active: number of populated slots (e.g. 10 or 22)
--   3       32×uint16   OFDM channel IDs (little-endian, DJI internal units)
--   67      32×uint8    1-based channel indices for each slot
--   99      32×uint8    Signal quality, 0-100 %
--   131     32×uint8    Flags: bit0=in-hop-pool, bit1=DFS channel
--
-- Total: 3 + 64 + 32 + 32 + 32 = 163 bytes.
--
-- Frequency encoding:
--   The stored uint16 value maps to a centre frequency in MHz as follows:
--     stored 2300-2700 → 5 GHz U-NII-2C/3   (add 3186)
--     stored 2100-2300 → 5 GHz U-NII-1/2A   (add 3066)
--     stored 1000-1200 → 2.4 GHz             (add 1399)
--
-- Example observed channel plans:
--   40 MHz mode (10 ch): 5510, 5550, 5670, 5270, 5310, 5770, 5829, 5190, 5230, 2445 MHz
--   20 MHz mode (22 ch): 5500-5580, 5660-5700, 5260-5320, 5760-5838, 5180-5240, 2435, 2461 MHz

local HDLNK_BANDWIDTH_ENUM = {
    [0] = '20 MHz',
    [1] = '30 MHz',
    [2] = '40 MHz',
    [3] = '80 MHz',
}

f.hd_link_ch_plan_sub_type  = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_sub_type",
    "Sub Type", base.HEX, nil, nil, "Always 0x32 in observed packets")
f.hd_link_ch_plan_bandwidth = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_bandwidth",
    "Bandwidth Mode", base.DEC, HDLNK_BANDWIDTH_ENUM)
f.hd_link_ch_plan_n_active  = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_n_active",
    "Active Channels", base.DEC, nil, nil, "Number of populated slots in each SoA array")
f.hd_link_ch_plan_freq_id   = ProtoField.uint16("dji_dumlv1.hd_link_ch_plan_freq_id",
    "Freq ID", base.HEX, nil, nil, "DJI internal OFDM channel identifier (LE uint16)")
f.hd_link_ch_plan_idx       = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_idx",
    "Channel Index", base.DEC, nil, nil, "1-based slot index")
f.hd_link_ch_plan_quality   = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_quality",
    "Signal Quality", base.DEC, nil, nil, "0-100 %")
f.hd_link_ch_plan_flags     = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_flags",
    "Flags", base.HEX)
f.hd_link_ch_plan_flag_hop  = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_flag_hop",
    "In Hop Pool", base.DEC, nil, 0x01, "Bit 0: channel is in the active frequency-hop pool")
f.hd_link_ch_plan_flag_dfs  = ProtoField.uint8 ("dji_dumlv1.hd_link_ch_plan_flag_dfs",
    "DFS Channel", base.DEC, nil, 0x02, "Bit 1: channel requires Dynamic Frequency Selection")

-- Decode a DJI OFDM channel ID to centre frequency in MHz.
-- Returns an integer MHz value, or nil if the stored value is zero or unknown.
local function decode_ofdm_freq_mhz(stored)
    if stored == 0 then return nil end
    if stored >= 2300 and stored <= 2700 then
        return stored + 3186   -- 5 GHz U-NII-2C / U-NII-3  (5486 – 5886 MHz)
    elseif stored >= 2100 and stored < 2300 then
        return stored + 3066   -- 5 GHz U-NII-1 / U-NII-2A  (5166 – 5366 MHz)
    elseif stored >= 1000 and stored < 1200 then
        return stored + 1399   -- 2.4 GHz                    (2399 – 2599 MHz)
    end
    return nil   -- outside known bands; display raw value only
end

local CH_PLAN_SLOT_COUNT = 32
local CH_PLAN_PAYLOAD_LEN = 163

local function hd_link_channel_plan_dissector(pkt_length, buffer, pinfo, subtree)
    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)
    offset = 0

    pinfo.cols.info:set("HDLnk Channel Plan Push")

    if payload:len() < 3 then
        subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
            "HDLnk Channel Plan: payload too short (need at least 3 bytes)")
        return
    end

    -- 3-byte header
    subtree:add_le(f.hd_link_ch_plan_sub_type,  payload(0, 1))
    subtree:add_le(f.hd_link_ch_plan_bandwidth, payload(1, 1))
    local n_item   = subtree:add_le(f.hd_link_ch_plan_n_active, payload(2, 1))
    local n_active = payload(2, 1):uint()
    offset = 3

    if n_active > CH_PLAN_SLOT_COUNT then
        n_item:add_expert_info(PI_PROTOCOL, PI_WARN,
            string.format("n_active=%d exceeds max slot count %d; clamping",
                n_active, CH_PLAN_SLOT_COUNT))
        n_active = CH_PLAN_SLOT_COUNT
    end

    -- Minimum required payload for all 4 SoA arrays
    if payload:len() < CH_PLAN_PAYLOAD_LEN then
        subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
            string.format("HDLnk Channel Plan: payload %d bytes, expected %d",
                payload:len(), CH_PLAN_PAYLOAD_LEN))
        return
    end

    -- Per-channel subtrees.
    -- Each active slot i has data spread across 4 non-contiguous arrays:
    --   freq_id  at p[3  + i*2]   (uint16 LE)
    --   index    at p[67 + i]     (uint8)
    --   quality  at p[99 + i]     (uint8)
    --   flags    at p[131 + i]    (uint8)
    for i = 0, n_active - 1 do
        local freq_off = 3   + i * 2
        local idx_off  = 67  + i
        local qual_off = 99  + i
        local flag_off = 131 + i

        local stored   = payload(freq_off, 2):le_uint()
        local freq_mhz = decode_ofdm_freq_mhz(stored)
        local qual_val = payload(qual_off, 1):uint()
        local flag_val = payload(flag_off, 1):uint()

        -- Build a concise label for the subtree header
        local label
        if freq_mhz then
            local flags_str = ""
            if bit32.band(flag_val, 0x01) ~= 0 then flags_str = flags_str .. " hop" end
            if bit32.band(flag_val, 0x02) ~= 0 then flags_str = flags_str .. " DFS" end
            label = string.format("Channel %d: %d MHz  quality=%d%%%s",
                i + 1, freq_mhz, qual_val, flags_str)
        else
            label = string.format("Channel %d: id=0x%04X  quality=%d%%", i + 1, stored, qual_val)
        end

        local ch_tree = subtree:add(label)

        -- Freq ID with decoded MHz appended
        local freq_item = ch_tree:add_le(f.hd_link_ch_plan_freq_id, payload(freq_off, 2))
        if freq_mhz then
            freq_item:append_text(string.format("  →  %d MHz", freq_mhz))
        end

        ch_tree:add_le(f.hd_link_ch_plan_idx,     payload(idx_off,  1))
        ch_tree:add_le(f.hd_link_ch_plan_quality,  payload(qual_off, 1))

        local flag_tree = ch_tree:add_le(f.hd_link_ch_plan_flags, payload(flag_off, 1))
        flag_tree:add_le(f.hd_link_ch_plan_flag_hop, payload(flag_off, 1))
        flag_tree:add_le(f.hd_link_ch_plan_flag_dfs, payload(flag_off, 1))
    end

    -- Validate total payload length
    if payload:len() ~= CH_PLAN_PAYLOAD_LEN then
        subtree:add_expert_info(PI_PROTOCOL, PI_WARN,
            string.format("HDLnk Channel Plan: payload %d bytes, expected %d",
                payload:len(), CH_PLAN_PAYLOAD_LEN))
    end
end

-- ===========================================================================
-- HD Link - HDLnk SDR Vt Config Info Get - 0x21
-- ===========================================================================
--
-- Empty request; the ground unit answers with its current video-transmission
-- radio configuration. Field names follow the radio service's own log format
-- ("get_sdr_vt_config: size %u, band %u, bandwidth %u, mode %u, channel %u"),
-- but the mapping of the last fields onto the payload is not fully pinned
-- down, so only what was confirmed by observation is labelled.
--
--   Offset  Size  Description
--   ------  ----  ----------------------------------------------------------
--   0       1     Return code (0 = success)
--   1       1     Size
--   2       1     Band (1 = 2.4 GHz, 2 = 5 GHz in observed captures)
--   3       2     OFDM channel ID (uint16 LE, same encoding as 0xF6)
--   5       1     Mode
--   6       1     Channel
--
-- Observed on a production HG330 DS:
--   idle, no peer linked:  00 01 01 f2 03 01 01   → band 1, id 1010 → 2409 MHz
--   linked to a TX:        00 01 02 9c 08 03 01   → band 2, id 2204 → 5270 MHz
--
-- The linked value tracks the channel the pair settled on, and that channel
-- also appears in the 0xF6 hop plan, which makes this command a cheap way to
-- tell whether a wireless link is actually up.

local HDLNK_VT_CFG_BAND_ENUM = {
    [1] = '2.4 GHz',
    [2] = '5 GHz',
}

f.hd_link_vt_cfg_status  = ProtoField.uint8 ("dji_dumlv1.hd_link_vt_cfg_status",
    "Return Code", base.HEX, nil, nil, "0 means success")
f.hd_link_vt_cfg_size    = ProtoField.uint8 ("dji_dumlv1.hd_link_vt_cfg_size", "Size", base.DEC)
f.hd_link_vt_cfg_band    = ProtoField.uint8 ("dji_dumlv1.hd_link_vt_cfg_band",
    "Band", base.DEC, HDLNK_VT_CFG_BAND_ENUM)
f.hd_link_vt_cfg_freq_id = ProtoField.uint16("dji_dumlv1.hd_link_vt_cfg_freq_id",
    "Freq ID", base.HEX, nil, nil, "DJI internal OFDM channel identifier (LE uint16)")
f.hd_link_vt_cfg_mode    = ProtoField.uint8 ("dji_dumlv1.hd_link_vt_cfg_mode", "Mode", base.DEC)
f.hd_link_vt_cfg_channel = ProtoField.uint8 ("dji_dumlv1.hd_link_vt_cfg_channel", "Channel", base.DEC)

local function hd_link_sdr_vt_config_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)
    offset = 0

    if pack_type == 0 then -- Request carries no payload
        if payload:len() ~= 0 then
            subtree:add_expert_info(PI_PROTOCOL, PI_WARN,
                "HDLnk SDR Vt Config Info Get: request expected to be empty")
        end
        return
    end

    if payload:len() < 7 then
        subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
            "HDLnk SDR Vt Config Info Get: response shorter than 7 bytes")
        return
    end

    subtree:add_le (f.hd_link_vt_cfg_status, payload(0, 1))
    subtree:add_le (f.hd_link_vt_cfg_size,   payload(1, 1))
    subtree:add_le (f.hd_link_vt_cfg_band,   payload(2, 1))

    local stored    = payload(3, 2):le_uint()
    local freq_item = subtree:add_le (f.hd_link_vt_cfg_freq_id, payload(3, 2))
    local freq_mhz  = decode_ofdm_freq_mhz(stored)
    if freq_mhz then
        freq_item:append_text(string.format("  →  %d MHz", freq_mhz))
    end

    subtree:add_le (f.hd_link_vt_cfg_mode,    payload(5, 1))
    subtree:add_le (f.hd_link_vt_cfg_channel, payload(6, 1))
    offset = 7

    if (payload:len() ~= offset) then
        subtree:add_expert_info(PI_PROTOCOL, PI_WARN,
            "HDLnk SDR Vt Config Info Get: Payload size different than expected")
    end
end

-- ===========================================================================
-- HD Link - HDLnk SDR UAV Select - 0xA7
-- ===========================================================================
--
-- Picks one peer out of the pairing record list the radio built while pairing
-- was armed (see RC 0x2F). The GUI emits this from both
-- DevicePigeonUAVSelect_set_func and DevicePigeonUAVPasswordCheck_set_func,
-- with a fixed 27-byte payload.
--
--   Offset  Size  Description
--   ------  ----  ----------------------------------------------------------
--   0       4     Device ID (uint32 LE), from the discovered peer list
--   4       2     Device type (uint16 LE) - see RC 0x79 for the type codes
--   6       21    Padding, zero in observed packets
--
-- Selecting a peer whose device type differs from the ground unit's active
-- personality is what drives the modem firmware switch (u-boot env rewrite
-- plus reboot) before the bind proceeds.
--
-- Response is a single return code. A device ID that is not in the current
-- record list is rejected with 0xE6, which is what an invented ID produces.

f.hd_link_uav_sel_dev_id   = ProtoField.uint32("dji_dumlv1.hd_link_uav_sel_dev_id",
    "Device ID", base.HEX)
f.hd_link_uav_sel_dev_type = ProtoField.uint16("dji_dumlv1.hd_link_uav_sel_dev_type",
    "Device Type", base.HEX, nil, nil, "0x1400 hg330_tx, 0x2C00 wm630 (Inspire 3)")
f.hd_link_uav_sel_padding  = ProtoField.bytes ("dji_dumlv1.hd_link_uav_sel_padding",
    "Padding", base.SPACE)
f.hd_link_uav_sel_status   = ProtoField.uint8 ("dji_dumlv1.hd_link_uav_sel_status",
    "Return Code", base.HEX, nil, nil, "0 means success; 0xE6 = device not in record list")

local UAV_SELECT_REQ_LEN = 27

local function hd_link_sdr_uav_select_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)
    offset = 0

    if pack_type == 0 then -- Request

        if payload:len() < 6 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                "HDLnk SDR UAV Select: request shorter than 6 bytes")
            return
        end
        subtree:add_le (f.hd_link_uav_sel_dev_id,   payload(0, 4))
        subtree:add_le (f.hd_link_uav_sel_dev_type, payload(4, 2))
        offset = 6
        if payload:len() > offset then
            subtree:add (f.hd_link_uav_sel_padding, payload(offset, payload:len() - offset))
            offset = payload:len()
        end
        if (payload:len() ~= UAV_SELECT_REQ_LEN) then
            subtree:add_expert_info(PI_PROTOCOL, PI_WARN,
                string.format("HDLnk SDR UAV Select: request %d bytes, expected %d",
                    payload:len(), UAV_SELECT_REQ_LEN))
        end

    else -- Response

        if payload:len() < 1 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                "HDLnk SDR UAV Select: response needs 1 byte")
            return
        end
        subtree:add_le (f.hd_link_uav_sel_status, payload(0, 1))
        offset = 1

        if (payload:len() ~= offset) then
            subtree:add_expert_info(PI_PROTOCOL, PI_WARN,
                "HDLnk SDR UAV Select: Payload size different than expected")
        end

    end
end

-- ===========================================================================
-- HD Link - HDLnk Link Mode Push - 0x43
-- ===========================================================================
--
-- Unsolicited single-byte push from the ground unit while a wireless link is
-- carrying traffic. It stops when the peer goes away, so together with the
-- 0xF6 channel-plan push it is one of the two cheap "link is alive" signals
-- the ground unit emits without being asked.
--
--   Offset  Size  Description
--   ------  ----  ----------------------------------------------------------
--   0       1     Link mode
--
-- The mode byte is not decoded: the value set has not been pinned down, and
-- the radio service exposes no log line that names them, so it is reported
-- raw rather than guessed at.

f.hd_link_link_mode = ProtoField.uint8 ("dji_dumlv1.hd_link_link_mode",
    "Link Mode", base.DEC, nil, nil, "Value set not yet identified")

local function hd_link_link_mode_dissector(pkt_length, buffer, pinfo, subtree)
    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)

    if payload:len() < 1 then
        subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
            "HDLnk Link Mode: needs 1 byte")
        return
    end

    subtree:add_le (f.hd_link_link_mode, payload(0, 1))

    if (payload:len() ~= 1) then
        subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
            string.format("HDLnk Link Mode: payload %d bytes, expected 1", payload:len()))
    end
end

-- ===========================================================================
-- HD Link - HDLnk SDR DFS Frequency Disable - 0x76
-- ===========================================================================
--
-- Aimed at the air side (vt_air, type 0x09). Built by the GUI in
-- DeviceSDRDebugPigeonDfsFrepDisable, which leaves the first two bytes zero
-- and carries the flag in the third.
--
--   Offset  Size  Description
--   ------  ----  ----------------------------------------------------------
--   0       2     Reserved (zero in every frame the GUI builds)
--   1+2     1     Disable flag (0 = DFS frequencies allowed, 1 = disabled)
--
-- Layout is taken from the GUI handler rather than a capture, so the split
-- between the reserved field and the flag is inferred, not confirmed on the
-- wire. Disabling DFS keeps the hop pool off the radar-sharing channels,
-- which shows up as those entries losing their DFS flag in the 0xF6 plan.

f.hd_link_dfs_reserved = ProtoField.uint16("dji_dumlv1.hd_link_dfs_reserved",
    "Reserved", base.HEX, nil, nil, "Zero in frames built by the GUI")
f.hd_link_dfs_disable  = ProtoField.uint8 ("dji_dumlv1.hd_link_dfs_disable",
    "DFS Disable", base.DEC, nil, nil, "1 disables use of DFS frequencies")
f.hd_link_dfs_status   = ProtoField.uint8 ("dji_dumlv1.hd_link_dfs_status",
    "Return Code", base.HEX, nil, nil, "0 means success")

local DFS_FREQ_DISABLE_REQ_LEN = 3

local function hd_link_dfs_freq_disable_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)

    if pack_type == 0 then -- Request

        if payload:len() < DFS_FREQ_DISABLE_REQ_LEN then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                string.format("HDLnk SDR DFS Frequency Disable: request shorter than %d bytes",
                    DFS_FREQ_DISABLE_REQ_LEN))
            return
        end
        subtree:add_le (f.hd_link_dfs_reserved, payload(0, 2))
        subtree:add_le (f.hd_link_dfs_disable,  payload(2, 1))

        if (payload:len() ~= DFS_FREQ_DISABLE_REQ_LEN) then
            subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
                string.format("HDLnk SDR DFS Frequency Disable: request %d bytes, expected %d",
                    payload:len(), DFS_FREQ_DISABLE_REQ_LEN))
        end

    else -- Response

        if payload:len() < 1 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                "HDLnk SDR DFS Frequency Disable: response needs 1 byte")
            return
        end
        subtree:add_le (f.hd_link_dfs_status, payload(0, 1))

        if (payload:len() ~= 1) then
            subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
                "HDLnk SDR DFS Frequency Disable: Payload size different than expected")
        end

    end
end

-- ===========================================================================
-- HD Link - HDLnk Mode Get / Set - 0xA3, 0xA4, 0xA5
-- ===========================================================================
--
-- Three commands share one mode byte, split by direction and target:
--
--   0xA3  set, addressed to vt_air (type 0x09)  - UAV mode
--   0xA4  get, addressed to either side         - answered by whoever is asked
--   0xA5  set, addressed to vt_gnd (type 0x0E)  - ground mode
--
--   Set request:   [mode:u8]        Set response:  [ret:u8]
--   Get request:   empty            Get response:  [ret:u8][mode:u8]
--
-- Note that 0xA4 carries no indication of which side answered — the ground
-- and air units share the command id, so the source address of the response
-- is the only thing that distinguishes them. The air side only answers while
-- a link is up, so an unanswered 0xA4 to vt_air is itself informative.
--
-- Layouts come from the GUI handlers rather than captures; the mode values
-- themselves are not decoded for the same reason as 0x43.

f.hd_link_mode        = ProtoField.uint8 ("dji_dumlv1.hd_link_mode",
    "Mode", base.DEC, nil, nil, "Value set not yet identified")
f.hd_link_mode_status = ProtoField.uint8 ("dji_dumlv1.hd_link_mode_status",
    "Return Code", base.HEX, nil, nil, "0 means success")

-- Shared by 0xA3 and 0xA5: request carries the mode, response a return code.
local function hd_link_mode_set_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)

    if pack_type == 0 then -- Request

        if payload:len() < 1 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                "HDLnk Mode Set: request needs 1 byte")
            return
        end
        subtree:add_le (f.hd_link_mode, payload(0, 1))

        if (payload:len() ~= 1) then
            subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
                string.format("HDLnk Mode Set: request %d bytes, expected 1", payload:len()))
        end

    else -- Response

        if payload:len() < 1 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                "HDLnk Mode Set: response needs 1 byte")
            return
        end
        subtree:add_le (f.hd_link_mode_status, payload(0, 1))

        if (payload:len() ~= 1) then
            subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
                "HDLnk Mode Set: Payload size different than expected")
        end

    end
end

local function hd_link_mode_get_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)

    if pack_type == 0 then -- Request carries no payload
        if payload:len() ~= 0 then
            subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
                "HDLnk Mode Get: request expected to be empty")
        end
        return
    end

    if payload:len() < 2 then
        subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
            "HDLnk Mode Get: response shorter than 2 bytes")
        return
    end

    subtree:add_le (f.hd_link_mode_status, payload(0, 1))
    subtree:add_le (f.hd_link_mode,        payload(1, 1))

    if (payload:len() ~= 2) then
        subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
            "HDLnk Mode Get: Payload size different than expected")
    end
end

-- ===========================================================================
-- HD Link - HDLnk Ust Restore - 0xEE
-- ===========================================================================
--
-- Restores the ground unit's user settings to defaults. The GUI sends a fixed
-- five-byte payload and resets its own local state alongside it, so a host
-- issuing this should expect the unit's settings to change underneath any
-- view it has cached.
--
--   Offset  Size  Description
--   ------  ----  ----------------------------------------------------------
--   0       1     Zero
--   1       1     Restore argument (0x0A in every frame the GUI builds)
--   2       3     Zero
--
-- Payload is `00 0A 00 00 00` verbatim; whether the 0x0A selects a scope of
-- restore or is simply a constant is not known, so it is surfaced as its own
-- field rather than folded into the padding.

f.hd_link_ust_restore_arg     = ProtoField.uint8 ("dji_dumlv1.hd_link_ust_restore_arg",
    "Restore Argument", base.HEX, nil, nil, "0x0A in frames built by the GUI")
f.hd_link_ust_restore_padding = ProtoField.bytes ("dji_dumlv1.hd_link_ust_restore_padding",
    "Padding", base.SPACE)
f.hd_link_ust_restore_status  = ProtoField.uint8 ("dji_dumlv1.hd_link_ust_restore_status",
    "Return Code", base.HEX, nil, nil, "0 means success")

local UST_RESTORE_REQ_LEN = 5

local function hd_link_ust_restore_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)
    offset = 0

    if pack_type == 0 then -- Request

        if payload:len() < 2 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                "HDLnk Ust Restore: request shorter than 2 bytes")
            return
        end
        subtree:add_le (f.hd_link_ust_restore_arg, payload(1, 1))
        offset = 2
        if payload:len() > offset then
            subtree:add (f.hd_link_ust_restore_padding, payload(offset, payload:len() - offset))
            offset = payload:len()
        end

        if (payload:len() ~= UST_RESTORE_REQ_LEN) then
            subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
                string.format("HDLnk Ust Restore: request %d bytes, expected %d",
                    payload:len(), UST_RESTORE_REQ_LEN))
        end

    else -- Response

        if payload:len() < 1 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
                "HDLnk Ust Restore: response needs 1 byte")
            return
        end
        subtree:add_le (f.hd_link_ust_restore_status, payload(0, 1))
        offset = 1

        if (payload:len() ~= offset) then
            subtree:add_expert_info(PI_PROTOCOL, PI_NOTE,
                "HDLnk Ust Restore: Payload size different than expected")
        end

    end
end

-- ===========================================================================
-- Registration
-- ===========================================================================
-- HD_LINK_UART_CMD_DISSECT is declared `local` in dji-dumlv1-proto.lua, so we
-- reach it via the global DJI_DUMLv1_CMD_DISSECT[0x09] reference.

if DJI_DUMLv1_CMD_DISSECT then
    local hd_link_dissect = DJI_DUMLv1_CMD_DISSECT[0x09]
    if hd_link_dissect then
        hd_link_dissect[0x21] = hd_link_sdr_vt_config_dissector
        hd_link_dissect[0x43] = hd_link_link_mode_dissector
        hd_link_dissect[0x76] = hd_link_dfs_freq_disable_dissector
        hd_link_dissect[0xA3] = hd_link_mode_set_dissector
        hd_link_dissect[0xA4] = hd_link_mode_get_dissector
        hd_link_dissect[0xA5] = hd_link_mode_set_dissector
        hd_link_dissect[0xA7] = hd_link_sdr_uav_select_dissector
        hd_link_dissect[0xEE] = hd_link_ust_restore_dissector
        hd_link_dissect[0xF6] = hd_link_channel_plan_dissector
        print("DJI DUML v1 HD Link Extended Dissector loaded — 0x21 (SDR Vt Config), 0x43 (Link Mode Push), 0x76 (DFS Freq Disable), 0xA3/0xA5 (UAV/GND Mode Set), 0xA4 (Mode Get), 0xA7 (UAV Select), 0xEE (Ust Restore), 0xF6 (Channel Plan Push) registered")
    else
        print("Warning: DJI_DUMLv1_CMD_DISSECT[0x09] not found — HD Link ext not loaded")
    end
else
    print("Warning: DJI_DUMLv1_CMD_DISSECT not found — HD Link ext not loaded")
end
