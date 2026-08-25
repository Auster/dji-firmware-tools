-- DJI DUML v1 RC Extended Dissector
-- Extension for dji-dumlv1-proto.lua, cmd_set 0x06 (RC)
-- Adds dissectors for RC commands used by the "Pigeon" SDR ground units.
--
-- Both commands below were captured live from a production HG330 DS
-- (DJI Transmission High-Bright Remote Monitor) talking to its radio
-- co-processor at DUML host vt_gnd 14:0, over the monitor's USB CDC-ACM
-- DUML channel. The opcodes were cross-checked against the GUI binary
-- (`dji_gui_rx`), where DevicePigeonRCCtrlReqCode_set_func and
-- DevicePigeonTxFirmwareInquire_set_func build these events directly.

local f = DJI_DUMLv1_PROTO.fields

-- ===========================================================================
-- RC - RC Pairing - 0x2F
-- ===========================================================================
--
-- Request payload is a single action byte; response is [ret][state].
-- The GUI only ever emits actions from a fixed table {0, 1, 3, 2, 5, 6}.
--
-- Observed on HG330 DS (state is the second response byte):
--   action 0x00 → ret 0x00, state 0x01
--   action 0x01 → ret 0x00, state 0x01   (arms pairing; a Link press on the
--                                         transmitter then completes the bind
--                                         and the state returns to 0 by itself)
--   action 0x02 → ret 0x00, state 0x00   (cancel)
--   action 0x03 → ret 0x00, state 0x04 / 0x06
--
-- The response is delivered asynchronously and can arrive later than 1 s on a
-- busy bus, which makes short capture windows look like the command was
-- ignored.

local RC_PAIRING_ACTION_ENUM = {
    [0x00] = 'Start/Query',
    [0x01] = 'Start Pairing',
    [0x02] = 'Cancel Pairing',
    [0x03] = 'Pairing Op 3',
    [0x05] = 'Pairing Op 5',
    [0x06] = 'Pairing Op 6',
}

local RC_PAIRING_STATE_ENUM = {
    [0x00] = 'Idle',
    [0x01] = 'Pairing Armed',
    [0x04] = 'State 4',
    [0x06] = 'State 6',
}

f.rc_pairing_action = ProtoField.uint8 ("dji_dumlv1.rc_pairing_action",
    "Action", base.HEX, RC_PAIRING_ACTION_ENUM, nil, "Pairing state machine request")
f.rc_pairing_status = ProtoField.uint8 ("dji_dumlv1.rc_pairing_status",
    "Return Code", base.HEX, nil, nil, "0 means success")
f.rc_pairing_state  = ProtoField.uint8 ("dji_dumlv1.rc_pairing_state",
    "Pairing State", base.HEX, RC_PAIRING_STATE_ENUM)

local function rc_pairing_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)
    offset = 0

    if pack_type == 0 then -- Request

        if payload:len() < 1 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR, "RC Pairing: request needs 1 byte")
            return
        end
        subtree:add_le (f.rc_pairing_action, payload(offset, 1))
        offset = offset + 1

    else -- Response

        if payload:len() < 1 then
            subtree:add_expert_info(PI_MALFORMED, PI_ERROR, "RC Pairing: response needs at least 1 byte")
            return
        end
        subtree:add_le (f.rc_pairing_status, payload(offset, 1))
        offset = offset + 1

        if payload:len() >= 2 then
            subtree:add_le (f.rc_pairing_state, payload(offset, 1))
            offset = offset + 1
        end

    end

    if (payload:len() ~= offset) then
        subtree:add_expert_info(PI_PROTOCOL, PI_WARN, "RC Pairing: Payload size different than expected")
    end
end

-- ===========================================================================
-- RC - RC TX Firmware Inquire - 0x79
-- ===========================================================================
--
-- Asks the SDR ground unit which transmitter "personalities" (DJI calls them
-- multi-types / drone types) its modem firmware supports, and which one is
-- currently active. Sent with an empty request payload.
--
-- The active personality decides which air-side products the ground unit can
-- pair with at all; switching it rewrites the radio processor's u-boot env
-- (`product_type`, `switch_product`) and reboots the unit.
--
-- Response payload: 4-byte header, then `count` entries of 66 bytes:
--
--   Offset  Size        Description
--   ------  ----------  --------------------------------------------------
--   0       1           Return code (0 = success)
--   1       1           Unknown (observed 0x05)
--   2       1           Entry count
--   3       1           Unknown (observed 0x00)
--   4       2           Currently active device type (uint16 LE)
--   6       count×66    Entries
--
--   Entry layout:
--     +0    60          Personality name, NUL-padded ASCII
--     +60   2           Entry index (uint16 LE)
--     +62   2           Device type (uint16 LE)
--     +64   2           Reserved
--
-- Observed on a production HG330 DS (138-byte payload, 2 entries):
--   current = 0x1400, entries "hg330_tx" (0x1400) and "wm630" (0x2C00)
--
-- The same device type codes appear in the modem's own `phy_setting.bin`
-- whitelist, where each personality lists the peer types it accepts.

local RC_TX_FW_DEVICE_TYPE_ENUM = {
    [0x1400] = 'hg330_tx (DJI Transmission TX)',
    [0x1440] = 'HG330 DS (High-Bright Monitor, ground)',
    [0x2A00] = 'ASVL01 VTX',
    [0x2C00] = 'wm630 (Inspire 3)',
    [0xFFFF] = 'Wildcard / any',
}

f.rc_tx_fw_status       = ProtoField.uint8  ("dji_dumlv1.rc_tx_fw_status",
    "Return Code", base.HEX, nil, nil, "0 means success")
f.rc_tx_fw_unknown1     = ProtoField.uint8  ("dji_dumlv1.rc_tx_fw_unknown1",
    "Unknown1", base.HEX, nil, nil, "Observed 0x05")
f.rc_tx_fw_count        = ProtoField.uint8  ("dji_dumlv1.rc_tx_fw_count",
    "Entry Count", base.DEC)
f.rc_tx_fw_unknown2     = ProtoField.uint8  ("dji_dumlv1.rc_tx_fw_unknown2",
    "Unknown2", base.HEX, nil, nil, "Observed 0x00")
f.rc_tx_fw_current_type = ProtoField.uint16 ("dji_dumlv1.rc_tx_fw_current_type",
    "Current Device Type", base.HEX, RC_TX_FW_DEVICE_TYPE_ENUM, nil,
    "Modem personality the ground unit is running now")
f.rc_tx_fw_entry_name   = ProtoField.stringz("dji_dumlv1.rc_tx_fw_entry_name",
    "Name")
f.rc_tx_fw_entry_index  = ProtoField.uint16 ("dji_dumlv1.rc_tx_fw_entry_index",
    "Index", base.DEC)
f.rc_tx_fw_entry_type   = ProtoField.uint16 ("dji_dumlv1.rc_tx_fw_entry_type",
    "Device Type", base.HEX, RC_TX_FW_DEVICE_TYPE_ENUM)
f.rc_tx_fw_entry_rsvd   = ProtoField.bytes  ("dji_dumlv1.rc_tx_fw_entry_rsvd",
    "Reserved", base.SPACE)

local TX_FW_HDR_LEN   = 6
local TX_FW_ENTRY_LEN = 66
local TX_FW_NAME_LEN  = 60

local function rc_tx_firmware_inquire_dissector(pkt_length, buffer, pinfo, subtree)
    local pack_type = bit32.rshift(bit32.band(buffer(8,1):uint(), 0x80), 7)

    local offset = 11
    local payload = buffer(offset, pkt_length - offset - 2)
    offset = 0

    if pack_type == 0 then -- Request carries no payload
        if payload:len() ~= 0 then
            subtree:add_expert_info(PI_PROTOCOL, PI_WARN,
                "RC TX Firmware Inquire: request expected to be empty")
        end
        return
    end

    if payload:len() < TX_FW_HDR_LEN then
        subtree:add_expert_info(PI_MALFORMED, PI_ERROR,
            "RC TX Firmware Inquire: response shorter than header")
        return
    end

    subtree:add_le (f.rc_tx_fw_status,   payload(0, 1))
    subtree:add_le (f.rc_tx_fw_unknown1, payload(1, 1))
    local count_item = subtree:add_le (f.rc_tx_fw_count, payload(2, 1))
    local count = payload(2, 1):uint()
    subtree:add_le (f.rc_tx_fw_unknown2, payload(3, 1))
    subtree:add_le (f.rc_tx_fw_current_type, payload(4, 2))
    offset = TX_FW_HDR_LEN

    local max_entries = math.floor((payload:len() - TX_FW_HDR_LEN) / TX_FW_ENTRY_LEN)
    if count > max_entries then
        count_item:add_expert_info(PI_PROTOCOL, PI_WARN,
            string.format("Entry count %d exceeds what the payload holds (%d); clamping",
                count, max_entries))
        count = max_entries
    end

    for i = 0, count - 1 do
        local base_off = TX_FW_HDR_LEN + i * TX_FW_ENTRY_LEN
        local name     = payload(base_off, TX_FW_NAME_LEN):stringz()
        local dev_type = payload(base_off + 62, 2):le_uint()

        local ent_tree = subtree:add(string.format("Entry %d: %s (type 0x%04X)",
            i, name, dev_type))
        ent_tree:add    (f.rc_tx_fw_entry_name,  payload(base_off, TX_FW_NAME_LEN))
        ent_tree:add_le (f.rc_tx_fw_entry_index, payload(base_off + 60, 2))
        ent_tree:add_le (f.rc_tx_fw_entry_type,  payload(base_off + 62, 2))
        ent_tree:add    (f.rc_tx_fw_entry_rsvd,  payload(base_off + 64, 2))
        offset = base_off + TX_FW_ENTRY_LEN
    end

    if (payload:len() ~= offset) then
        subtree:add_expert_info(PI_PROTOCOL, PI_WARN,
            "RC TX Firmware Inquire: Payload size different than expected")
    end
end

-- ===========================================================================
-- Registration
-- ===========================================================================
-- RC_UART_CMD_DISSECT is declared `local` in dji-dumlv1-proto.lua, so we reach
-- it via the global DJI_DUMLv1_CMD_DISSECT[0x06] reference.

if DJI_DUMLv1_CMD_DISSECT then
    local rc_dissect = DJI_DUMLv1_CMD_DISSECT[0x06]
    if rc_dissect then
        rc_dissect[0x2F] = rc_pairing_dissector
        rc_dissect[0x79] = rc_tx_firmware_inquire_dissector
        print("DJI DUML v1 RC Extended Dissector loaded — 0x2F (Pairing), 0x79 (TX Firmware Inquire) registered")
    else
        print("Warning: DJI_DUMLv1_CMD_DISSECT[0x06] not found — RC ext not loaded")
    end
else
    print("Warning: DJI_DUMLv1_CMD_DISSECT not found — RC ext not loaded")
end
