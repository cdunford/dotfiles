local mainMod = "SUPER"
local noctCall = "noctalia msg "
local launchPrefix = "uwsm app -- " -- if you are not using UWSM, make this empty (e.g. "")

-- AZERTY fix: the number-row keys emit symbols (& é " ' ...) without Shift, so
-- binding to the digit characters fails. Bind by physical keycode instead.
-- Digit d -> evdev keycode: 1..9 => 10..18, 0 => 19
local function digitCode(d)
    return "code:" .. (d == 0 and 19 or (9 + d))
end

-- Lazy wrapper for hy3 dispatchers so binds still parse on cold start before
-- `hyprpm reload` finishes loading hy3.so.
local function run_hy3(fn, ...)
    local p = hl.plugin.hy3
    if not p or not p[fn] then return end
    local d = p[fn](...)
    if type(d) == "function" then
        d()
    elseif d ~= nil then
        hl.dispatch(d)
    end
end

local function hy3(fn, ...)
    local args = { ... }
    return function()
        run_hy3(fn, table.unpack(args))
    end
end

-- Auto-tab new windows into the focused tiled window (unless the user
-- explicitly requested a split with Super+H/V or a single window was
-- half-snapped, in which case the new window opens in the open space), and
-- make tab groups ephemeral so tab bars disappear when a group drops to 1.
local manual_split_ws = {}
local snapped_side = {} -- [win.address] = "left" | "right"
local last_focused_tiled = {} -- [ws.id] = { current = addr, prev = addr }

local function get_tiled_windows(ws)
    local tiled = {}
    if not ws then return tiled end
    for _, w in ipairs(ws:get_windows() or {}) do
        if w.mapped and not w.floating then
            tiled[#tiled + 1] = w
        end
    end
    return tiled
end

local function count_tiled(ws)
    return #get_tiled_windows(ws)
end

local function same_box(a, b)
    if not a or not b or not a.at or not b.at or not a.size or not b.size then
        return false
    end
    return math.abs(a.at.x - b.at.x) <= 4
        and math.abs(a.at.y - b.at.y) <= 4
        and math.abs(a.size.x - b.size.x) <= 4
        and math.abs(a.size.y - b.size.y) <= 4
end

local function boxes_overlap(a, b)
    if not a or not b or not a.at or not b.at or not a.size or not b.size then
        return false
    end
    local ax1, ay1 = a.at.x, a.at.y
    local ax2, ay2 = ax1 + a.size.x, ay1 + a.size.y
    local bx1, by1 = b.at.x, b.at.y
    local bx2, by2 = bx1 + b.size.x, by1 + b.size.y
    return ax1 < bx2 - 4 and ax2 > bx1 + 4 and ay1 < by2 - 4 and ay2 > by1 + 4
end

local function is_in_tab_group(target, tiled)
    if not target then return false end
    for _, other in ipairs(tiled) do
        if other.address ~= target.address then
            if same_box(target, other) or (other.hidden and boxes_overlap(target, other)) then
                return true
            end
        end
    end
    return false
end

local function focus_window_nowarp(w)
    if not w then return end
    local prev = hl.get_config("cursor:no_warps")
    if not prev then
        hl.config({ cursor = { no_warps = true } })
    end
    hl.dispatch(hl.dsp.focus({ window = w }))
    if not prev then
        hl.config({ cursor = { no_warps = false } })
    end
end

local function direction_between(from_win, to_win)
    if not from_win or not to_win or not from_win.at or not to_win.at
        or not from_win.size or not to_win.size then
        return nil
    end
    local fx = from_win.at.x + from_win.size.x / 2
    local fy = from_win.at.y + from_win.size.y / 2
    local tx = to_win.at.x + to_win.size.x / 2
    local ty = to_win.at.y + to_win.size.y / 2
    local dx = tx - fx
    local dy = ty - fy
    if math.abs(dx) >= math.abs(dy) then
        return dx < 0 and "l" or "r"
    else
        return dy < 0 and "u" or "d"
    end
end

hl.on("window.active", function(w)
    if not w or not w.address or w.floating then return end
    local ws = w.workspace
    if not ws or ws.special or not ws.id then return end
    local entry = last_focused_tiled[ws.id]
    if not entry then
        last_focused_tiled[ws.id] = { current = w.address, prev = nil }
    elseif entry.current ~= w.address then
        entry.prev = entry.current
        entry.current = w.address
    end
end)

local function get_mapped_windows(ws)
    if not ws then return {} end
    local windows = ws:get_windows()
    if not windows then return {} end
    local mapped = {}
    for _, w in ipairs(windows) do
        if w.mapped then
            mapped[#mapped + 1] = w
        end
    end
    return mapped
end

local function gap_side(val, side)
    if type(val) == "table" then
        return val[side] or 0
    end
    return val or 0
end

local function snap_window_half(win, side)
    local mon = win.monitor or hl.get_active_monitor()
    if not mon then return end

    if win.fullscreen and win.fullscreen ~= 0 then
        hl.dispatch(hl.dsp.window.fullscreen({ action = "unset", window = win }))
    end

    if not win.floating then
        hl.dispatch(hl.dsp.window.float({ action = "toggle", window = win }))
    end

    local scale = (mon.scale and mon.scale > 0) and mon.scale or 1
    local rotated = mon.transform == 1 or mon.transform == 3 or mon.transform == 5 or mon.transform == 7
    local mon_w = math.floor((rotated and mon.height or mon.width) / scale)
    local mon_h = math.floor((rotated and mon.width or mon.height) / scale)

    local res = mon.reserved or {}
    local res_l = res.left or 0
    local res_t = res.top or 0
    local res_r = res.right or 0
    local res_b = res.bottom or 0

    local go = hl.get_config("general:gaps_out")
    local gi = hl.get_config("general:gaps_in")
    local bs = hl.get_config("general:border_size") or 0

    local go_l = gap_side(go, "left")
    local go_t = gap_side(go, "top")
    local go_r = gap_side(go, "right")
    local go_b = gap_side(go, "bottom")
    local gi_l = gap_side(gi, "left")
    local gi_r = gap_side(gi, "right")

    local usable_x = (mon.x or 0) + res_l
    local usable_y = (mon.y or 0) + res_t
    local usable_w = mon_w - res_l - res_r
    local usable_h = mon_h - res_t - res_b

    local half_w = math.floor((usable_w - go_l - go_r - gi_l - gi_r) / 2) - 2 * bs
    local full_h = math.floor(usable_h - go_t - go_b) - 2 * bs

    local target_x
    if side == "left" then
        target_x = math.floor(usable_x + go_l + bs)
    else
        target_x = math.floor(usable_x + usable_w - go_r - bs - half_w)
    end
    local target_y = math.floor(usable_y + go_t + bs)

    hl.dispatch(hl.dsp.window.resize({ x = half_w, y = full_h, relative = false, window = win }))
    hl.dispatch(hl.dsp.window.move({ x = target_x, y = target_y, relative = false, window = win }))
    snapped_side[win.address] = side
end

hl.on("window.open", function(win)
    if not win or win.floating then return end
    local ws = win.workspace
    if not ws or ws.special or not ws.id then return end
    local ws_id = ws.id
    local win_addr = win.address

    local prev_addr = nil
    local focus_entry = last_focused_tiled[ws_id]
    if focus_entry then
        if focus_entry.current and focus_entry.current ~= win_addr then
            prev_addr = focus_entry.current
        elseif focus_entry.prev and focus_entry.prev ~= win_addr then
            prev_addr = focus_entry.prev
        end
    end

    -- If another window on this workspace was half-snapped, re-tile it so both
    -- windows sit cleanly side-by-side instead of overlapping or auto-tabbing.
    local unsnapped = nil
    for _, other in ipairs(ws:get_windows() or {}) do
        if other.address ~= win_addr and snapped_side[other.address] and other.floating then
            local side = snapped_side[other.address]
            snapped_side[other.address] = nil
            manual_split_ws[ws_id] = true
            if not unsnapped then
                unsnapped = { addr = other.address, side = side }
            end
            hl.dispatch(hl.dsp.window.float({ action = "toggle", window = other }))
        end
    end

    hl.timer(function()
        local active_ws = hl.get_active_workspace()
        if not active_ws or active_ws.id ~= ws_id then return end
        local tiled = get_tiled_windows(active_ws)
        local n = #tiled

        if n <= 1 then
            manual_split_ws[ws_id] = nil
            return
        end

        if manual_split_ws[ws_id] then
            manual_split_ws[ws_id] = nil
            if unsnapped then
                local snapped_win, new_win
                for _, w in ipairs(tiled) do
                    if w.address == unsnapped.addr then
                        snapped_win = w
                    elseif w.address == win_addr then
                        new_win = w
                    end
                end
                if snapped_win and new_win and snapped_win.at and new_win.at then
                    if unsnapped.side == "left" and snapped_win.at.x > new_win.at.x then
                        focus_window_nowarp(snapped_win)
                        run_hy3("move_window", "l")
                    elseif unsnapped.side == "right" and snapped_win.at.x < new_win.at.x then
                        focus_window_nowarp(snapped_win)
                        run_hy3("move_window", "r")
                    end
                    -- Sync hy3's internal focus with Hyprland onto the new window.
                    focus_window_nowarp(snapped_win)
                    run_hy3("move_focus", unsnapped.side == "left" and "r" or "l", { nowarp = true })
                    local cur = hl.get_active_window()
                    if not cur or cur.address ~= win_addr then
                        focus_window_nowarp(new_win)
                    end
                end
            end
            return
        end

        if n == 2 then
            run_hy3("change_group", "tab")
            run_hy3("set_ephemeral", true)
            return
        end

        -- Workspace already has 3+ tiled windows. If the previously focused
        -- window was a bare pane (not already in a tab group), wrap it and
        -- join the new window into an ephemeral tab group with it.
        if not prev_addr then return end
        local new_win, prev_win
        for _, w in ipairs(tiled) do
            if w.address == win_addr then
                new_win = w
            elseif w.address == prev_addr then
                prev_win = w
            end
        end
        if not new_win or not prev_win then return end
        if prev_win.hidden or is_in_tab_group(new_win, tiled) or is_in_tab_group(prev_win, tiled) then
            return
        end

        local dir = direction_between(new_win, prev_win)
        if not dir then return end

        focus_window_nowarp(prev_win)
        run_hy3("make_group", "tab")
        focus_window_nowarp(new_win)
        run_hy3("move_window", dir)

        local joined = false
        for _, w in ipairs(get_tiled_windows(active_ws)) do
            if w.address == prev_addr and w.hidden then
                joined = true
                break
            end
        end

        if joined then
            run_hy3("set_ephemeral", true)
        else
            focus_window_nowarp(prev_win)
            run_hy3("change_group", "untab")
            focus_window_nowarp(new_win)
        end
    end, { timeout = 30, type = "oneshot" })
end)

local function untab_if_single()
    hl.timer(function()
        local active_ws = hl.get_active_workspace()
        if not active_ws or active_ws.special then return end
        if count_tiled(active_ws) == 1 then
            if active_ws.id then
                manual_split_ws[active_ws.id] = nil
            end
            run_hy3("change_group", "untab")
        end
    end, { timeout = 30, type = "oneshot" })
end

hl.on("window.close", function(win)
    if win and win.address then
        snapped_side[win.address] = nil
        for _, entry in pairs(last_focused_tiled) do
            if entry.current == win.address then
                entry.current = entry.prev
                entry.prev = nil
            elseif entry.prev == win.address then
                entry.prev = nil
            end
        end
    end
    untab_if_single()
end)
hl.on("window.move_to_workspace", untab_if_single)

---------------------------
---- WINDOW MANAGEMENT ----
---------------------------

-- Close / kill windows (i3: Mod1+F4, $mod+Shift+q)
hl.bind("ALT + F4",               hy3("kill_active"))
hl.bind(mainMod .. " + SHIFT + Q", hy3("kill_active"))
hl.bind(mainMod .. " + Escape",    hl.dsp.exec_cmd("hyprctl kill"))

-- Fullscreen & floating (i3: $mod+f, $mod+Shift+space, $mod+space)
hl.bind(mainMod .. " + F",             hl.dsp.window.fullscreen())
hl.bind(mainMod .. " + SHIFT + Space", function()
    local win = hl.get_active_window()
    if win and win.address then snapped_side[win.address] = nil end
    hl.dispatch(hl.dsp.window.float({ action = "toggle" }))
end)
hl.bind(mainMod .. " + Space",         hy3("toggle_focus_layer"))

-- Splits, tabbed layout, and container hierarchy (i3: h, v, w, e, a, d)
hl.bind(mainMod .. " + H", function()
    local ws = hl.get_active_workspace()
    if ws and ws.id then manual_split_ws[ws.id] = true end
    run_hy3("make_group", "h")
end)
hl.bind(mainMod .. " + V", function()
    local ws = hl.get_active_workspace()
    if ws and ws.id then manual_split_ws[ws.id] = true end
    run_hy3("make_group", "v")
end)
hl.bind(mainMod .. " + W", function()
    run_hy3("change_group", "toggletab")
    run_hy3("set_ephemeral", true)
end)
hl.bind(mainMod .. " + E", function()
    run_hy3("change_group", "untab")
    run_hy3("change_group", "opposite")
end)
hl.bind(mainMod .. " + A", hy3("change_focus", "raise"))
hl.bind(mainMod .. " + D", hy3("change_focus", "lower"))

-- Change focus (i3: j/k/l/; and arrows, plus Alt+Tab / Alt+Shift+Tab)
hl.bind(mainMod .. " + J",         hy3("move_focus", "l"))
hl.bind(mainMod .. " + K",         hy3("move_focus", "d"))
hl.bind(mainMod .. " + L",         hy3("move_focus", "u"))
hl.bind(mainMod .. " + semicolon", hy3("move_focus", "r"))
hl.bind(mainMod .. " + Left",      hy3("move_focus", "l"))
hl.bind(mainMod .. " + Down",      hy3("move_focus", "d"))
hl.bind(mainMod .. " + Up",        hy3("move_focus", "u"))
hl.bind(mainMod .. " + Right",     hy3("move_focus", "r"))
hl.bind("ALT + Tab",               hy3("move_focus", "r"))
hl.bind("ALT + SHIFT + Tab",       hy3("move_focus", "l"))
hl.bind(mainMod .. " + Tab",       hl.dsp.exec_cmd(noctCall .. "window-switcher"))

-- i3 workspace_layout tabbed-style move: when moving a bare tiled window into a
-- bare tiled neighbor, group them into an ephemeral tab group first so further
-- moves step through the tabs and then break out to the far side.
-- When `snap_side` is provided and it's the only window on the workspace, snap
-- it to that half of the screen (or toggle back to tiled if already snapped there).
local function move_window_tab_aware(dir, snap_side)
    return function()
        local win = hl.get_active_window()
        local ws = win and win.workspace or hl.get_active_workspace()

        if snap_side and win and ws and not ws.special then
            local mapped = get_mapped_windows(ws)
            if #mapped == 1 and mapped[1].address == win.address then
                if snapped_side[win.address] == snap_side and win.floating and (not win.fullscreen or win.fullscreen == 0) then
                    snapped_side[win.address] = nil
                    hl.dispatch(hl.dsp.window.float({ action = "toggle", window = win }))
                else
                    snap_window_half(win, snap_side)
                end
                return
            end
        end

        if not win or win.floating or (win.fullscreen and win.fullscreen ~= 0) then
            run_hy3("move_window", dir)
            return
        end

        if not ws or ws.special then
            run_hy3("move_window", dir)
            return
        end

        local tiled = get_tiled_windows(ws)
        local visible_count = 0
        local hidden_count = 0
        local was_hidden = {}
        for _, w in ipairs(tiled) do
            was_hidden[w.address] = w.hidden and true or false
            if w.hidden then
                hidden_count = hidden_count + 1
            else
                visible_count = visible_count + 1
            end
        end

        -- 0 or 1 visible tiled windows (single window or whole workspace is one
        -- tab group): move natively within / out of the group.
        if visible_count <= 1 then
            run_hy3("move_window", dir)
            return
        end

        -- Active window is already in a multi-window tab group: move natively
        -- within the tab group or break out of it.
        if hidden_count > 0 and is_in_tab_group(win, tiled) then
            run_hy3("move_window", dir)
            return
        end

        -- Probe the neighbor in `dir` without warping the cursor.
        run_hy3("move_focus", dir, { nowarp = true })
        local target = hl.get_active_window()

        -- No neighbor in `dir`: fall back to native hy3 move.
        if not target or target.address == win.address then
            run_hy3("move_window", dir)
            return
        end

        -- Cross-workspace/monitor, floating, or neighbor is already in a tab
        -- group: restore focus and let hy3 move natively (enters existing tabs).
        if not target.workspace
            or target.workspace.id ~= ws.id
            or target.floating
            or was_hidden[target.address]
            or (hidden_count > 0 and is_in_tab_group(target, tiled))
        then
            focus_window_nowarp(win)
            run_hy3("move_window", dir)
            return
        end

        -- Wrap bare neighbor `target` in a tab group, move `win` into it, and
        -- mark the resulting group ephemeral so breaking back out dissolves it.
        local target_addr = target.address
        run_hy3("make_group", "tab")
        focus_window_nowarp(win)
        run_hy3("move_window", dir)

        local joined = false
        for _, w in ipairs(get_tiled_windows(ws)) do
            if w.address == target_addr and w.hidden then
                joined = true
                break
            end
        end

        if joined then
            run_hy3("set_ephemeral", true)
        else
            focus_window_nowarp(target)
            run_hy3("change_group", "untab")
            focus_window_nowarp(win)
        end
    end
end

-- Move active window / node (i3: Shift + j/k/l/; and Shift + arrows)
hl.bind(mainMod .. " + SHIFT + J",         move_window_tab_aware("l"))
hl.bind(mainMod .. " + SHIFT + K",         move_window_tab_aware("d"))
hl.bind(mainMod .. " + SHIFT + L",         move_window_tab_aware("u"))
hl.bind(mainMod .. " + SHIFT + semicolon", move_window_tab_aware("r"))
hl.bind(mainMod .. " + SHIFT + Left",      move_window_tab_aware("l", "left"))
hl.bind(mainMod .. " + SHIFT + Down",      move_window_tab_aware("d"))
hl.bind(mainMod .. " + SHIFT + Up",        move_window_tab_aware("u"))
hl.bind(mainMod .. " + SHIFT + Right",     move_window_tab_aware("r", "right"))

-- Resize mode (i3: $mod+r -> j/k/l/; or arrows, exit with Return/Escape/$mod+r)
hl.bind(mainMod .. " + R", hl.dsp.submap("resize"))
hl.define_submap("resize", function()
    hl.bind("J",               hl.dsp.window.resize({ x = -40, y = 0, relative = true }), { repeating = true })
    hl.bind("K",               hl.dsp.window.resize({ x = 0, y = 40, relative = true }),  { repeating = true })
    hl.bind("L",               hl.dsp.window.resize({ x = 0, y = -40, relative = true }), { repeating = true })
    hl.bind("semicolon",       hl.dsp.window.resize({ x = 40, y = 0, relative = true }),  { repeating = true })
    hl.bind("Left",            hl.dsp.window.resize({ x = -40, y = 0, relative = true }), { repeating = true })
    hl.bind("Down",            hl.dsp.window.resize({ x = 0, y = 40, relative = true }),  { repeating = true })
    hl.bind("Up",              hl.dsp.window.resize({ x = 0, y = -40, relative = true }), { repeating = true })
    hl.bind("Right",           hl.dsp.window.resize({ x = 40, y = 0, relative = true }),  { repeating = true })
    hl.bind("Return",          hl.dsp.submap("reset"))
    hl.bind("Escape",          hl.dsp.submap("reset"))
    hl.bind(mainMod .. " + R", hl.dsp.submap("reset"))
end)

-- Move & Resize with mouse (i3: floating_modifier $mod)
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag())
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize())

-- Zoom
local function zoomfunction(value)
    local zoomvalue = hl.get_config("cursor:zoom_factor")
    if (zoomvalue + value) > 3.0 then
        hl.config({ cursor = { zoom_factor = 3.0 } })
    elseif (zoomvalue + value) < 1.0 then
        hl.config({ cursor = { zoom_factor = 1.0 } })
    else
        hl.config({ cursor = { zoom_factor = zoomvalue + value } })
    end
end
hl.bind(mainMod .. " + Minus", function() zoomfunction(-0.3) end, { repeating = true })
hl.bind(mainMod .. " + Plus",  function() zoomfunction(0.3) end,  { repeating = true })

-- Zoom with keypad
hl.bind(mainMod .. " + code:82", function() zoomfunction(-0.3) end, { repeating = true })
hl.bind(mainMod .. " + code:86", function() zoomfunction(0.3) end,  { repeating = true })

---------------------------------
---- LAUNCHERS & SESSION OPS ----
---------------------------------

-- Terminal (Alacritty: Super+Return, LXQt Super+`, i3 Alt+`)
hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd(launchPrefix .. TERMINAL))
hl.bind(mainMod .. " + grave",  hl.dsp.exec_cmd(launchPrefix .. TERMINAL))
hl.bind("ALT + grave",          hl.dsp.exec_cmd(launchPrefix .. TERMINAL))

-- Noctalia app launcher / "finder" (LXQt: Alt+F2, Alt+F1)
hl.bind("ALT + F2", hl.dsp.exec_cmd(noctCall .. "panel-toggle launcher"))
hl.bind("ALT + F1", hl.dsp.exec_cmd(noctCall .. "panel-toggle launcher"))

-- Reload / restart / exit session (i3: Shift+c, Shift+r, Shift+e)
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.reload_config())
hl.bind(mainMod .. " + SHIFT + R", hl.dsp.reload_config())
hl.bind(mainMod .. " + SHIFT + E", hl.dsp.exec_cmd(noctCall .. "panel-toggle session"))

-- Lock screen (LXQt: Alt+Meta+L)
hl.bind(mainMod .. " + ALT + L", hl.dsp.exec_cmd(noctCall .. "session lock"))

-- Relocated CachyOS / Noctalia app & panel shortcuts
hl.bind(mainMod .. " + ALT + E",    hl.dsp.exec_cmd(launchPrefix .. FILE_MANAGER))
hl.bind(mainMod .. " + ALT + W",    hl.dsp.exec_cmd(launchPrefix .. BROWSER))
hl.bind(mainMod .. " + ALT + V",    hl.dsp.exec_cmd(noctCall .. "panel-toggle clipboard"))
hl.bind(mainMod .. " + SHIFT + V",  hl.dsp.exec_cmd(noctCall .. "panel-toggle clipboard"))
hl.bind(mainMod .. " + ALT + A",    hl.dsp.exec_cmd(noctCall .. "panel-toggle control-center notifications"))
hl.bind(mainMod .. " + ALT + C",    hl.dsp.exec_cmd(noctCall .. "panel-toggle session"))
hl.bind(mainMod .. " + T",          hl.dsp.exec_cmd(launchPrefix .. EDITOR))
hl.bind(mainMod .. " + C",          hl.dsp.exec_cmd(launchPrefix .. CALCULATOR))
hl.bind("XF86Calculator",           hl.dsp.exec_cmd(launchPrefix .. CALCULATOR))
hl.bind("CONTROL + SHIFT + Escape", hl.dsp.exec_cmd(launchPrefix .. TERMINAL .. " -e btop"))
hl.bind(mainMod .. " + Z",          hl.dsp.exec_cmd(noctCall .. "settings-toggle"))
hl.bind(mainMod .. " + X",          hl.dsp.exec_cmd(noctCall .. "panel-toggle control-center"))
hl.bind(mainMod .. " + period",     hl.dsp.exec_cmd(noctCall .. "panel-toggle launcher /emo"))

---------------------------
---- HARDWARE CONTROLS ----
---------------------------

-- Audio
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd(noctCall .. "volume-up"),   { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd(noctCall .. "volume-down"), { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd(noctCall .. "volume-mute"), { locked = true })
hl.bind("XF86AudioMicMute",     hl.dsp.exec_cmd(noctCall .. "mic-mute"),    { locked = true })

-- Media
hl.bind("XF86AudioPlay",  hl.dsp.exec_cmd(noctCall .. "media toggle"),   { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd(noctCall .. "media toggle"),   { locked = true })
hl.bind("XF86AudioNext",  hl.dsp.exec_cmd(noctCall .. "media next"),     { locked = true })
hl.bind("XF86AudioPrev",  hl.dsp.exec_cmd(noctCall .. "media previous"), { locked = true })

-- Brightness
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd(noctCall .. "brightness-up"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(noctCall .. "brightness-down"), { locked = true, repeating = true })

-------------------
---- UTILITIES ----
-------------------

-- Screen Capture (LXQt: Print = region, Alt+Print = active window; Super+Print = fullscreen)
hl.bind(mainMod .. " + P",     hl.dsp.exec_cmd("hyprpicker -a -n"))
hl.bind("Print",               hl.dsp.exec_cmd(noctCall .. "screenshot-region"))
hl.bind("ALT + Print",         hl.dsp.exec_cmd(noctCall .. "screenshot-window"))
hl.bind(mainMod .. " + Print", hl.dsp.exec_cmd(noctCall .. "screenshot-fullscreen"))

-- Theming and Wallpaper
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd(noctCall .. "panel-toggle wallpaper"))

-------------------------------
---- WORKSPACES & MONITORS ----
-------------------------------

-- Switch to workspace 1..10 & move active node to workspace 1..10 without following (i3)
for i = 1, 10 do
    local key = i % 10
    hl.bind(mainMod .. " + " .. digitCode(key),           hl.dsp.focus({ workspace = i }))
    hl.bind(mainMod .. " + SHIFT + " .. digitCode(key),   hy3("move_to_workspace", tostring(i), { follow = false }))
end

-- Move current workspace between monitors (i3: $mod+Control+Left/Right)
hl.bind(mainMod .. " + CONTROL + Left",  hl.dsp.workspace.move({ monitor = "l" }))
hl.bind(mainMod .. " + CONTROL + Right", hl.dsp.workspace.move({ monitor = "r" }))

-- Cycle existing workspaces on current monitor
hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + mouse_up",   hl.dsp.focus({ workspace = "m+1" }))
hl.bind(mainMod .. " + Page_Down",  hl.dsp.focus({ workspace = "m-1" }))
hl.bind(mainMod .. " + Page_Up",    hl.dsp.focus({ workspace = "m+1" }))

-- Special workspace (scratchpad)
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.window.move({ workspace = "special" }))
hl.bind(mainMod .. " + S",         hl.dsp.workspace.toggle_special())
