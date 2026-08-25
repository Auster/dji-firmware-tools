-- Extended definitions for DJI DUMLv1 protocol dissector
-- Command set 0x04 (Gimbal), command ID 0x2F — FIZ Control
--
-- DEVICE-SPECIFIC: reverse engineered from HG330 / HG330DS follow-focus
-- (FIZ) traffic. The 0x2F command ID and its mode/subcmd encodings are
-- particular to these ground units and their motor accessory; other DJI
-- products may reuse cmd 0x2F for unrelated payloads. Not general-purpose.
--
-- Two traffic directions share this command ID:
--
--   1. RC/Controller → Motor (HG330DS, HG330): multi-channel FIZ position
--      First byte is a "mode" selecting encoding and channel count.
--      Modes: 0x01 (3ch uint16, 13 bytes), 0x0B (3ch uint8, 10 bytes),
--             0xC3/0xD7/0xD8 (1ch, 5 bytes)
--
--   2. Motor (DEVICE_ACCESSORY) → Bus: subcmd-dispatched status/control
--      First byte is a subcmd ID.  is_response flag differentiates
--      spontaneous broadcasts (false) from command responses (true).
--      Subcmds observed: 0x00, 0x01, 0x02, 0x05, 0x09, 0x0E, 0x12, 0x16, 0x20, 0x21
--
-- Disambiguation: mode bytes 0xC3/0xD7/0xD8/0x0B are > max motor subcmd,
-- 0x01 is shared but length 13 vs 5 separates them.

local f = DJI_DUMLv1_PROTO.fields

--------------------------------------------------------------------------------
-- Enums
--------------------------------------------------------------------------------

local FIZ_SUBCMD_TEXT = {
    [0x00] = 'Status / Calibrate-Reply',
    [0x01] = 'Abs Position (motor cmd) / 3ch-FIZ uint16 (RC)',
    [0x02] = 'Calibrate',
    [0x05] = 'Unknown-0x05',
    [0x09] = 'Position+State Broadcast',
    [0x0B] = '3ch-FIZ uint8 compact (RC)',
    [0x0E] = 'Encoder State',
    [0x12] = 'Device Status',
    [0x16] = 'Unknown-0x16',
    [0x20] = 'Rolling Counter',
    [0x21] = 'Unknown-0x21',
    [0xC3] = 'Single-Channel (RC, subtype C3)',
    [0xD7] = 'Single-Channel (RC, subtype D7)',
    [0xD8] = 'Single-Channel (RC, subtype D8)',
}

local FIZ_CAL_STATE_TEXT = {
    [0x00] = 'Not Calibrated',
    [0x01] = 'Calibrating CW',
    [0x02] = 'Calibrating CCW',
    [0x03] = 'Calibrated / Idle',
}

local FIZ_CHANNEL_TEXT = {
    [0x00] = 'Focus',
    [0x01] = 'Iris',
    [0x02] = 'Zoom',
}

local FIZ_DTYPE_TEXT = {
    [0x00] = 'No Value (Reset)',
    [0x01] = 'uint8',
    [0x02] = 'uint16',
}

--------------------------------------------------------------------------------
-- Field definitions
--------------------------------------------------------------------------------

f.fiz_subcmd         = ProtoField.uint8  ("dji_dumlv1.fiz_subcmd",        "FIZ SubCmd",         base.HEX, FIZ_SUBCMD_TEXT)

-- 0x09 Position+State Broadcast
f.fiz_09_reserved    = ProtoField.uint8  ("dji_dumlv1.fiz_09_reserved",   "Reserved",           base.HEX)
f.fiz_cal_state      = ProtoField.uint8  ("dji_dumlv1.fiz_cal_state",     "Calibration State",  base.HEX, FIZ_CAL_STATE_TEXT)
f.fiz_pos16          = ProtoField.uint16 ("dji_dumlv1.fiz_pos16",         "Position",           base.DEC)

-- 0x01 Abs Position command (motor-side, 5 bytes)
f.fiz_abscmd_res1    = ProtoField.uint8  ("dji_dumlv1.fiz_abscmd_res1",   "Reserved",           base.HEX)
f.fiz_abscmd_dtype   = ProtoField.uint8  ("dji_dumlv1.fiz_abscmd_dtype",  "Data Type",          base.HEX, FIZ_DTYPE_TEXT)
f.fiz_abscmd_pos     = ProtoField.uint16 ("dji_dumlv1.fiz_abscmd_pos",    "Target Position",    base.DEC)

-- 0x02 Calibrate command (3 bytes) / 0x00 Calibrate reply (4 bytes)
f.fiz_cal_cmd_res    = ProtoField.uint8  ("dji_dumlv1.fiz_cal_cmd_res",   "Reserved",           base.HEX)
f.fiz_cal_cmd_b2     = ProtoField.uint8  ("dji_dumlv1.fiz_cal_cmd_b2",    "Byte2",              base.HEX)

-- 0x00 STATUS broadcast (7 bytes)
f.fiz_status_b1      = ProtoField.uint8  ("dji_dumlv1.fiz_status_b1",     "Byte1 (0x1A=present)", base.HEX)
f.fiz_status_res     = ProtoField.bytes  ("dji_dumlv1.fiz_status_res",    "Reserved")

-- 0x0E Encoder State (19 bytes)
f.fiz_enc_b1_b2      = ProtoField.bytes  ("dji_dumlv1.fiz_enc_b1_b2",    "Bytes[1:2]")
f.fiz_enc_range      = ProtoField.uint16 ("dji_dumlv1.fiz_enc_range",     "Range Constant",     base.HEX)
f.fiz_enc_pad        = ProtoField.bytes  ("dji_dumlv1.fiz_enc_pad",       "Padding")
f.fiz_enc_abs        = ProtoField.uint16 ("dji_dumlv1.fiz_enc_abs",       "Abs Position",       base.DEC)
f.fiz_enc_pad2       = ProtoField.bytes  ("dji_dumlv1.fiz_enc_pad2",      "Padding")
f.fiz_enc_rel        = ProtoField.uint16 ("dji_dumlv1.fiz_enc_rel",       "Rel Position (0-0xFFFF)", base.DEC)
f.fiz_enc_pad3       = ProtoField.bytes  ("dji_dumlv1.fiz_enc_pad3",      "Padding")

-- 0x12 Device Status (8 bytes)
f.fiz_ds_res1        = ProtoField.uint8  ("dji_dumlv1.fiz_ds_res1",       "Reserved",           base.HEX)
f.fiz_ds_b2          = ProtoField.uint8  ("dji_dumlv1.fiz_ds_b2",         "Byte2",              base.HEX)
f.fiz_ds_status      = ProtoField.uint8  ("dji_dumlv1.fiz_ds_status",     "Status (0x04=OK)",   base.HEX)
f.fiz_ds_pad         = ProtoField.bytes  ("dji_dumlv1.fiz_ds_pad",        "Padding")

-- 0x20 Rolling Counter (3 bytes)
f.fiz_counter        = ProtoField.uint8  ("dji_dumlv1.fiz_counter",       "Counter (low nibble)", base.HEX)
f.fiz_counter_res    = ProtoField.uint8  ("dji_dumlv1.fiz_counter_res",   "Reserved",           base.HEX)

-- HG330 RC fields (existing, kept)
f.fiz_mode           = ProtoField.uint8  ("dji_dumlv1.fiz_mode",          "FIZ Mode (RC)",      base.HEX, FIZ_SUBCMD_TEXT)
f.fiz_ch_tag         = ProtoField.uint8  ("dji_dumlv1.fiz_ch_tag",        "Channel",            base.HEX, FIZ_CHANNEL_TEXT)
f.fiz_ch_dtype       = ProtoField.uint8  ("dji_dumlv1.fiz_ch_dtype",      "Data Type",          base.HEX, FIZ_DTYPE_TEXT)
f.fiz_ch_val16       = ProtoField.uint16 ("dji_dumlv1.fiz_ch_val16",      "Value",              base.DEC)
f.fiz_focus_ch       = ProtoField.uint8  ("dji_dumlv1.fiz_focus_ch",      "Focus Ch",           base.HEX, FIZ_CHANNEL_TEXT)
f.fiz_focus_dt       = ProtoField.uint8  ("dji_dumlv1.fiz_focus_dt",      "Focus Type",         base.HEX, FIZ_DTYPE_TEXT)
f.fiz_focus_v16      = ProtoField.uint16 ("dji_dumlv1.fiz_focus_v16",     "Focus Value",        base.DEC)
f.fiz_iris_ch        = ProtoField.uint8  ("dji_dumlv1.fiz_iris_ch",       "Iris Ch",            base.HEX, FIZ_CHANNEL_TEXT)
f.fiz_iris_dt        = ProtoField.uint8  ("dji_dumlv1.fiz_iris_dt",       "Iris Type",          base.HEX, FIZ_DTYPE_TEXT)
f.fiz_iris_v16       = ProtoField.uint16 ("dji_dumlv1.fiz_iris_v16",      "Iris Value",         base.DEC)
f.fiz_zoom_ch        = ProtoField.uint8  ("dji_dumlv1.fiz_zoom_ch",       "Zoom Ch",            base.HEX, FIZ_CHANNEL_TEXT)
f.fiz_zoom_dt        = ProtoField.uint8  ("dji_dumlv1.fiz_zoom_dt",       "Zoom Type",          base.HEX, FIZ_DTYPE_TEXT)
f.fiz_zoom_v16       = ProtoField.uint16 ("dji_dumlv1.fiz_zoom_v16",      "Zoom Value",         base.DEC)
f.fiz_focus_v8       = ProtoField.uint8  ("dji_dumlv1.fiz_focus_v8",      "Focus Value",        base.DEC)
f.fiz_iris_v8        = ProtoField.uint8  ("dji_dumlv1.fiz_iris_v8",       "Iris Value",         base.DEC)
f.fiz_zoom_v8        = ProtoField.uint8  ("dji_dumlv1.fiz_zoom_v8",       "Zoom Value",         base.DEC)

--------------------------------------------------------------------------------
-- Dissector
--------------------------------------------------------------------------------

local function gimbal_followfocus_fiz_dissector(pkt_length, buffer, pinfo, subtree)
    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)
    local plen = payload:len()
    offset = 0

    if plen < 1 then
        subtree:add_expert_info(PI_MALFORMED, PI_ERROR, "FIZ 0x2F: Empty payload")
        return
    end

    local subcmd = payload(0, 1):uint()

    -- -------------------------------------------------------------------------
    -- Motor-side subcmds (DEVICE_ACCESSORY → bus)
    -- -------------------------------------------------------------------------

    if subcmd == 0x00 then
        subtree:add_le(f.fiz_subcmd, payload(offset, 1)); offset = offset + 1
        if plen == 7 then
            -- STATUS broadcast: [00 1A 00 00 00 00 00]
            subtree:add_le(f.fiz_status_b1,  payload(offset, 1)); offset = offset + 1
            subtree:add   (f.fiz_status_res, payload(offset, 5)); offset = offset + 5
        elseif plen == 4 then
            -- Calibrate reply: [00 02 00 00]  (is_response=true, echoes CALIBRATE cmd)
            subtree:add_le(f.fiz_cal_cmd_b2, payload(offset, 1)); offset = offset + 1
            subtree:add   (f.fiz_status_res, payload(offset, 2)); offset = offset + 2
            subtree:add_expert_info(PI_COMMENT, PI_NOTE, "Calibrate ACK (is_response=true)")
        else
            subtree:add_expert_info(PI_UNDECODED, PI_WARN,
                string.format("FIZ 0x00: Unexpected length %d (known: 4, 7)", plen))
        end

    elseif subcmd == 0x01 then
        -- Abs Position command from controller (5 bytes): [01 00 02 pos_lo pos_hi]
        -- OR HG330 3-channel uint16 (13 bytes): [01 ch dt val16 ch dt val16 ch dt val16]
        if plen == 5 then
            subtree:add_le(f.fiz_subcmd,      payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_abscmd_res1, payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_abscmd_dtype,payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_abscmd_pos,  payload(offset, 2)); offset = offset + 2
        elseif plen == 13 then
            -- HG330 3-channel FIZ, uint16 values
            subtree:add_le(f.fiz_mode,       payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_focus_ch,   payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_focus_dt,   payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_focus_v16,  payload(offset, 2)); offset = offset + 2
            subtree:add_le(f.fiz_iris_ch,    payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_iris_dt,    payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_iris_v16,   payload(offset, 2)); offset = offset + 2
            subtree:add_le(f.fiz_zoom_ch,    payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_zoom_dt,    payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_zoom_v16,   payload(offset, 2)); offset = offset + 2
        else
            subtree:add_le(f.fiz_subcmd, payload(offset, 1))
            subtree:add_expert_info(PI_UNDECODED, PI_WARN,
                string.format("FIZ 0x01: Unexpected length %d (known: 5=AbsPos, 13=3ch-RC)", plen))
        end

    elseif subcmd == 0x02 then
        -- Calibrate command: [02 00 01]
        subtree:add_le(f.fiz_subcmd,      payload(offset, 1)); offset = offset + 1
        if plen >= 3 then
            subtree:add_le(f.fiz_cal_cmd_res, payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_cal_cmd_b2,  payload(offset, 1)); offset = offset + 1
        end

    elseif subcmd == 0x05 then
        -- Unknown 0x05: [05 00 04] — seen at ~10 Hz, motor to CENT.5 / RC.2
        subtree:add_le(f.fiz_subcmd, payload(offset, 1)); offset = offset + 1
        if plen > 1 then
            subtree:add(f.fiz_status_res, payload(offset, plen - 1))
        end

    elseif subcmd == 0x09 then
        -- Position+State Broadcast (11 or 15 bytes):
        -- [09 00 cal_state pos_lo pos_hi 00 00 00 00 00 00 ...]
        -- byte[2] = calibration state (FIZMotorStatus)
        -- bytes[3:4] = position uint16 LE (0 when not calibrated)
        subtree:add_le(f.fiz_subcmd,      payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_09_reserved, payload(offset, 1)); offset = offset + 1
        if plen >= 5 then
            subtree:add_le(f.fiz_cal_state, payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_pos16,     payload(offset, 2)); offset = offset + 2
            if plen > 5 then
                subtree:add(f.fiz_status_res, payload(offset, plen - 5))
            end
        end

    elseif subcmd == 0x0B then
        -- HG330 3-channel FIZ, uint8 compact values (10 bytes)
        subtree:add_le(f.fiz_mode,      payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_focus_ch,  payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_focus_dt,  payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_focus_v8,  payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_iris_ch,   payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_iris_dt,   payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_iris_v8,   payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_zoom_ch,   payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_zoom_dt,   payload(offset, 1)); offset = offset + 1
        subtree:add_le(f.fiz_zoom_v8,   payload(offset, 1)); offset = offset + 1

    elseif subcmd == 0x0E then
        -- Encoder State (19 bytes):
        -- [0E 00 00 FF 0F 00 00 00 00 00 00 abs_lo abs_hi 00 00 rel_lo rel_hi 00 00]
        -- bytes[3:4]  = range constant 0x0FFF
        -- bytes[11:12] = absolute encoder position LE (0-0xFFFF = 0-360 deg)
        -- bytes[15:16] = relative position between end-stops LE (0-0xFFFF)
        subtree:add_le(f.fiz_subcmd,   payload(offset, 1)); offset = offset + 1
        if plen >= 19 then
            subtree:add(f.fiz_enc_b1_b2,  payload(offset, 2)); offset = offset + 2
            subtree:add_le(f.fiz_enc_range, payload(offset, 2)); offset = offset + 2
            subtree:add(f.fiz_enc_pad,    payload(offset, 6)); offset = offset + 6
            subtree:add_le(f.fiz_enc_abs,   payload(offset, 2)); offset = offset + 2
            subtree:add(f.fiz_enc_pad2,   payload(offset, 2)); offset = offset + 2
            subtree:add_le(f.fiz_enc_rel,   payload(offset, 2)); offset = offset + 2
            subtree:add(f.fiz_enc_pad3,   payload(offset, 2)); offset = offset + 2
        else
            subtree:add_expert_info(PI_UNDECODED, PI_WARN,
                string.format("FIZ 0x0E: Unexpected length %d (expected 19)", plen))
        end

    elseif subcmd == 0x12 then
        -- Device Status (8 bytes): [12 00 01 status 00 00 00 00]
        -- status: 0x04 = OK, 0x00 = just booted
        subtree:add_le(f.fiz_subcmd,    payload(offset, 1)); offset = offset + 1
        if plen >= 8 then
            subtree:add_le(f.fiz_ds_res1,   payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_ds_b2,     payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_ds_status, payload(offset, 1)); offset = offset + 1
            subtree:add(f.fiz_ds_pad,       payload(offset, 4)); offset = offset + 4
        end

    elseif subcmd == 0x16 then
        -- Unknown 0x16: [16 00 00 00 00]
        subtree:add_le(f.fiz_subcmd, payload(offset, 1)); offset = offset + 1
        if plen > 1 then
            subtree:add(f.fiz_status_res, payload(offset, plen - 1))
        end

    elseif subcmd == 0x20 then
        -- Rolling Counter: [20 counter_nibble 00]
        -- counter increments on each heartbeat, lower nibble only (0x00-0x0F)
        subtree:add_le(f.fiz_subcmd,      payload(offset, 1)); offset = offset + 1
        if plen >= 3 then
            subtree:add_le(f.fiz_counter,     payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_counter_res, payload(offset, 1)); offset = offset + 1
        end

    elseif subcmd == 0x21 then
        -- Unknown 0x21: [21 0F]
        subtree:add_le(f.fiz_subcmd, payload(offset, 1)); offset = offset + 1
        if plen > 1 then
            subtree:add(f.fiz_status_res, payload(offset, plen - 1))
        end

    elseif subcmd == 0xC3 or subcmd == 0xD7 or subcmd == 0xD8 then
        -- HG330 single-channel / single-parameter update (5 bytes)
        -- Channels 0x04 and 0x20 are outside F/I/Z, likely config params
        subtree:add_le(f.fiz_mode,       payload(offset, 1)); offset = offset + 1
        if plen >= 5 then
            subtree:add_le(f.fiz_ch_tag,   payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_ch_dtype, payload(offset, 1)); offset = offset + 1
            subtree:add_le(f.fiz_ch_val16, payload(offset, 2)); offset = offset + 2
        end

    else
        subtree:add_le(f.fiz_subcmd, payload(offset, 1))
        subtree:add_expert_info(PI_UNDECODED, PI_WARN,
            string.format("FIZ 0x2F: Unknown subcmd 0x%02X (len=%d)", subcmd, plen))
        if plen > 1 then
            subtree:add(buffer(12, plen - 1), "Remaining payload (undecoded)")
        end
        return
    end
end

--------------------------------------------------------------------------------
-- Register into gimbal dispatch table
--------------------------------------------------------------------------------

if GIMBAL_UART_CMD_DISSECT then
    GIMBAL_UART_CMD_TEXT[0x2F]    = 'FIZ Control'
    GIMBAL_UART_CMD_DISSECT[0x2F] = gimbal_followfocus_fiz_dissector
    print("DJI DUMLv1 FIZ 0x2F: Registered (motor subcmds 0x00/01/02/05/09/0E/12/16/20/21 + HG330 RC modes)")
else
    print("Warning: GIMBAL_UART_CMD_DISSECT not found - FIZ 0x2F extension not loaded")
end
