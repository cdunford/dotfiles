-- Look and feel configuration

hl.config({
    general = {
        layout = "hy3",
        gaps_in = 3,
        gaps_out = 8,
        border_size = 2,
        extend_border_grab_area = 10,
        resize_on_border = true,
        col = {
            active_border = {
                colors = { CACHYLGREEN, CACHYDGREEN },
                angle = 45,
            },
            inactive_border = CACHYGRAY,
        },
    },
    plugin = {
        hy3 = {
            node_collapse_policy = 0,
            tab_first_window = false,
            tabs = {
                height = 24,
                padding = 4,
                radius = 6,
                border_width = 2,
                render_text = true,
                text_center = true,
                text_font = "monospace",
                text_height = 10,
                colors = {
                    active = "rgba(007d6fcc)",
                    active_border = CACHYLGREEN,
                    active_text = CACHYWHITE,
                    active_alt_monitor = "rgba(182545aa)",
                    active_alt_monitor_border = CACHYGRAY,
                    active_alt_monitor_text = CACHYGREY,
                    focused = "rgba(182545cc)",
                    focused_border = CACHYGRAY,
                    focused_text = CACHYWHITE,
                    inactive = "rgba(11182699)",
                    inactive_border = CACHYGRAY,
                    inactive_text = CACHYGREY,
                },
            },
        },
    },
    group = {
        col = {
            border_active = CACHYLBLUE,
            border_inactive = CACHYGRAY,
            border_locked_active = CACHYDBLUE,
            border_locked_inactive = CACHYGRAY,
        },
        groupbar = {
            col = {
                active = CACHYLGREEN,
                inactive = CACHYGRAY,
                locked_active = CACHYDBLUE,
                locked_inactive = CACHYGRAY,
            },
        },
    },
    decoration = {
        dim_special = 0.3,
        rounding = 10,
        active_opacity = 0.95,
        inactive_opacity = 0.85,
        fullscreen_opacity = 1,
        blur = {
            size = 5,
            passes = 4,
            special = true,
        },
    },
})
