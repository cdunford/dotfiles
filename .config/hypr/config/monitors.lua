-- Monitor wiki https://wiki.hypr.land/Configuring/Basics/Monitors/
-- Example: output can be found with hyprctl monitors. Edit variables.lua for the monitor outputs instead of here directly
-- hl.monitor({
--     output    = MONITOR1,
--     mode      = "1920x1080@60",
--     position  = "0x0",
--     scale     = "1",
-- })

hl.monitor({
    output    = MONITOR1,
    mode      = "5120x1440@240",
    position  = "0x0",
    scale     = "1",
    bitdepth  = 10,
})

hl.monitor({
    output    = "hypr-rdp",
    mode      = "1920x1080@60",
    position  = "-9999x0",
    scale     = 1,
})

hl.config({
    cursor = {
        default_monitor = PRIMARY_MONITOR,
    },
})

-- Keep focus, cursor, and non-RDP workspaces on the physical monitor whenever
-- it is enabled. hypr-rdp keeps a persistent headless output at -9999x0; when
-- DP-2 drops DisplayPort hotplug during monitor standby (while locked),
-- Hyprland falls back to hypr-rdp and leaves focus/cursor stranded there after
-- DP-2 wakes back up. During an active RDP session, hypr-rdp-session disables
-- PRIMARY_MONITOR so these guards stay inactive and hypr-rdp works normally.
local RDP_MONITOR = "hypr-rdp"
local RDP_IDLE_WS = "name:rdp"
local reclaiming_primary = false

local function reclaim_primary_monitor()
    if reclaiming_primary then return end
    local primary = hl.get_monitor(PRIMARY_MONITOR)
    if not primary or not primary.enabled then return end

    reclaiming_primary = true
    pcall(function()
        local rdp = hl.get_monitor(RDP_MONITOR)
        if rdp and rdp.enabled then
            if not rdp.active_workspace or rdp.active_workspace.name ~= "rdp" then
                rdp:set_workspace(RDP_IDLE_WS)
            end
            for _, ws in ipairs(hl.get_workspaces() or {}) do
                if ws.monitor and ws.monitor.name == RDP_MONITOR and not ws.special and ws.name ~= "rdp" then
                    hl.dispatch(hl.dsp.workspace.move({ workspace = ws.addressable_name, monitor = primary }))
                end
            end
        end

        local active_mon = hl.get_active_monitor()
        if not active_mon or active_mon.name == RDP_MONITOR then
            hl.dispatch(hl.dsp.focus({ monitor = primary }))
        end

        local cursor_mon = hl.get_monitor_at_cursor()
        if not cursor_mon or cursor_mon.name == RDP_MONITOR then
            local scale = (primary.scale and primary.scale > 0) and primary.scale or 1
            local cx = math.floor((primary.x or 0) + (primary.width or 0) / (2 * scale))
            local cy = math.floor((primary.y or 0) + (primary.height or 0) / (2 * scale))
            hl.dispatch(hl.dsp.cursor.move({ x = cx, y = cy }))
        end

        -- Keep XWayland/Proton games targeting the physical monitor rather than
        -- hypr-rdp (which sits at -9999x0 and shifts to +0+0 in XRandR).
        hl.exec_cmd("xrandr --output " .. PRIMARY_MONITOR .. " --primary")
    end)
    reclaiming_primary = false
end

local function schedule_reclaim(delay_ms)
    local timeout = (delay_ms and delay_ms > 0) and delay_ms or 1
    hl.timer(reclaim_primary_monitor, { timeout = timeout, type = "oneshot" })
end

hl.on("hyprland.start", function()
    schedule_reclaim(1000)
end)

hl.on("monitor.added", function(mon)
    if not mon then return end
    if mon.name == PRIMARY_MONITOR or mon.name == RDP_MONITOR then
        schedule_reclaim(100)
        schedule_reclaim(500)
    end
end)

hl.on("monitor.focused", function(mon)
    if mon and mon.name == RDP_MONITOR then
        schedule_reclaim(1)
    end
end)
