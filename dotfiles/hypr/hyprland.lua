-- CachyOS + HyDE Lua Bridge for Hyprland 0.57+
-- Mirrors Omar's HyDE dotfiles and dynamically reads monitors.conf, nvidia.conf,
-- themes/theme.conf, themes/colors.conf, animations.conf, ~/.cache/wal/colors-hyprland.conf,
-- and userprefs.conf so all GUI tools, theme switchers, and pywal hooks work live.

local HOME = os.getenv("HOME") or ("/home/" .. (os.getenv("USER") or "omar"))
local scrPath = HOME .. "/.local/share/bin"
local hyprDir = HOME .. "/.config/hypr"

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function expandPath(p)
    p = trim(p)
    p = p:gsub("^~", HOME)
    p = p:gsub("%$HOME", HOME)
    p = p:gsub("%$scrPath", scrPath)
    return p
end

local function splitCSV(s)
    local out = {}
    for part in (s .. ","):gmatch("([^,]*),") do
        table.insert(out, trim(part))
    end
    return out
end

local function parseBoolOrNum(v)
    v = trim(v)
    if v == "true" or v == "yes" or v == "on" then return true end
    if v == "false" or v == "no" or v == "off" then return false end
    local n = tonumber(v)
    if n then return n end
    return v
end

-- 1. Environment variables
hl.env("PATH", scrPath .. ":" .. HOME .. "/.local/bin:" .. (os.getenv("PATH") or "/usr/local/bin:/usr/bin"))
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("QT_AUTO_SCREEN_SCALE_FACTOR", "1")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("GDK_SCALE", "1")

-- 2. Base Hyprland configuration
hl.config({
    input = {
        kb_layout = "us,ara",
        kb_variant = ",thal_bksl",
        kb_options = "grp:alt_shift_toggle",
        follow_mouse = 1,
        touchpad = {
            natural_scroll = false,
        },
        sensitivity = -0.5,
        accel_profile = "flat",
        force_no_accel = 0,
        numlock_by_default = true,
    },
    dwindle = {
        preserve_split = true,
    },
    master = {
        new_status = "master",
    },
    misc = {
        vrr = 0,
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        force_default_wallpaper = 0,
    },
    xwayland = {
        force_zero_scaling = true,
    },
    render = {
        direct_scanout = 0,
        cm_auto_hdr = 0,
        send_content_type = false,
        new_render_scheduling = false,
        async_commit = true,
    },
    debug = {
        vfr = false,
    },
    cursor = {
        no_hardware_cursors = false,
        inactive_timeout = 0,
    },
    general = {
        gaps_in = 3,
        gaps_out = 8,
        border_size = 0,
        layout = "dwindle",
        resize_on_border = true,
    },
    decoration = {
        rounding = 8,
        dim_special = 0.3,
        shadow = {
            enabled = false,
            range = 18,
            render_power = 4,
            offset = { 0, 0 },
        },
        blur = {
            enabled = true,
            size = 4,
            passes = 2,
            new_optimizations = true,
            ignore_opacity = true,
            xray = true,
            special = true,
            brightness = 1.18,
            contrast = 0.92,
            vibrancy = 0.08,
        },
    },
})

hl.device({
    name = "epic mouse V1",
    sensitivity = -0.5,
})

hl.gesture({
    fingers = 3,
    direction = "horizontal",
    action = "workspace",
})

-- 3. Startup & reload hooks
local extraExecOnce = {}

local function applyConfFile(path, depth)
    depth = depth or 0
    if depth > 4 then return end
    local f = io.open(expandPath(path), "r")
    if not f then return end

    local vars = {}
    local stack = {}
    local cfgPatch = {}

    local function ensurePath(tbl, keys)
        local cur = tbl
        for i = 1, #keys do
            cur[keys[i]] = cur[keys[i]] or {}
            cur = cur[keys[i]]
        end
        return cur
    end

    for rawLine in f:lines() do
        local line = rawLine:gsub("#.*$", "")
        line = trim(line)
        if line ~= "" then
            local vname, vval = line:match("^%$([%w_%-]+)%s*=%s*(.+)$")
            if vname then
                vars[vname] = trim(vval)
            elseif line:match("^[%w_:]+%s*{$") then
                local sec = trim(line:gsub("{$", ""))
                table.insert(stack, sec)
            elseif line == "}" then
                table.remove(stack)
            else
                local k, v = line:match("^([^=]+)=(.+)$")
                if k and v then
                    k = trim(k)
                    v = trim(v)
                    for vn, vv in pairs(vars) do
                        v = v:gsub("%$" .. vn:gsub("%-", "%%-"), vv)
                    end
                    if #stack == 0 then
                        if k == "source" then
                            applyConfFile(v, depth + 1)
                        elseif k == "env" then
                            local parts = splitCSV(v)
                            if #parts >= 2 then
                                hl.env(parts[1], table.concat(parts, ",", 2))
                            end
                        elseif k == "exec-once" then
                            table.insert(extraExecOnce, expandPath(v))
                        elseif k == "exec" then
                            hl.exec_cmd(expandPath(v))
                        elseif k == "monitor" then
                            local p = splitCSV(v)
                            if p[1] and p[1] ~= "" then
                                local mode = (p[2] and p[2] ~= "") and p[2] or "preferred"
                                local pos = (p[3] and p[3] ~= "") and p[3] or "auto"
                                local rawScale = p[4]
                                local scaleVal = 1
                                local startIdx = 5
                                if rawScale == "auto" then
                                    scaleVal = "auto"
                                elseif tonumber(rawScale) then
                                    scaleVal = tonumber(rawScale)
                                elseif rawScale and rawScale ~= "" then
                                    startIdx = 4
                                end
                                local mon = { output = p[1], mode = mode, position = pos, scale = scaleVal }
                                local i = startIdx
                                while i <= #p do
                                    if p[i] == "transform" and p[i + 1] then
                                        mon.transform = tonumber(p[i + 1]) or p[i + 1]
                                        i = i + 2
                                    elseif p[i] == "vrr" and p[i + 1] then
                                        mon.vrr = tonumber(p[i + 1]) or p[i + 1]
                                        i = i + 2
                                    else
                                        i = i + 1
                                    end
                                end
                                pcall(hl.monitor, mon)
                            end
                        elseif k == "workspace" then
                            local p = splitCSV(v)
                            if p[1] and p[1] ~= "" then
                                local ws = { workspace = p[1] }
                                for i = 2, #p do
                                    local wk, wv = p[i]:match("^([^:]+):(.+)$")
                                    if wk == "monitor" then ws.monitor = trim(wv)
                                    elseif wk == "default" then ws.default = (trim(wv) == "true")
                                    elseif wk == "persistent" then ws.persistent = (trim(wv) == "true")
                                    end
                                end
                                pcall(hl.workspace_rule, ws)
                            end
                        elseif k == "layerrule" then
                            local p = splitCSV(v)
                            local ns = nil
                            local rule = {}
                            for _, part in ipairs(p) do
                                local mns = part:match("^match:namespace%s+(.+)$")
                                if mns then
                                    ns = trim(mns)
                                elseif part:match("^blur") then
                                    rule.blur = true
                                elseif part:match("^ignore_alpha") or part:match("^ignorealpha") then
                                    local a = part:match("([%d%.]+)")
                                    rule.ignore_alpha = tonumber(a) or 0.05
                                elseif part:match("^no_anim") or part:match("^noanim") then
                                    rule.no_anim = true
                                end
                            end
                            if ns then
                                rule.match = { namespace = ns }
                                pcall(hl.layer_rule, rule)
                            end
                        end
                    else
                        local top = stack[1]
                        if top == "animations" then
                            if k == "bezier" then
                                local p = splitCSV(v)
                                if #p >= 5 then
                                    pcall(hl.curve, p[1], {
                                        type = "bezier",
                                        points = {
                                            { tonumber(p[2]) or 0, tonumber(p[3]) or 0 },
                                            { tonumber(p[4]) or 1, tonumber(p[5]) or 1 },
                                        },
                                    })
                                end
                            elseif k == "animation" then
                                local p = splitCSV(v)
                                if #p >= 4 then
                                    local anim = {
                                        leaf = p[1],
                                        enabled = (p[2] == "1" or p[2] == "true" or p[2] == "yes"),
                                        speed = tonumber(p[3]) or 3,
                                        bezier = p[4],
                                    }
                                    if p[5] and p[5] ~= "" and p[5] ~= "once" then
                                        anim.style = p[5]
                                    end
                                    pcall(hl.animation, anim)
                                end
                            elseif k == "enabled" then
                                ensurePath(cfgPatch, { "animations" }).enabled = parseBoolOrNum(v)
                            end
                        elseif k:match("^col%.") then
                            local sub = k:gsub("^col%.", "")
                            local cols = {}
                            for c in v:gmatch("rgba%([^%)]+%)") do table.insert(cols, c) end
                            for c in v:gmatch("rgb%([^%)]+%)") do table.insert(cols, c) end
                            local ang = tonumber(v:match("(%d+)deg"))
                            if #cols > 1 then
                                local t = { colors = cols }
                                if ang then t.angle = ang end
                                ensurePath(cfgPatch, { top, "col" })[sub] = t
                            elseif #cols == 1 then
                                ensurePath(cfgPatch, { top, "col" })[sub] = cols[1]
                            end
                        elseif #stack == 2 and stack[2] == "shadow" and k == "color" then
                            ensurePath(cfgPatch, { top, "shadow" }).color = v
                        elseif #stack == 2 and stack[2] == "shadow" and k == "color_inactive" then
                            ensurePath(cfgPatch, { top, "shadow" }).color_inactive = v
                        else
                            local subkey, subval = k:match("^([^:]+):(.+)$")
                            if subkey then
                                local t = ensurePath(cfgPatch, stack)
                                t[subkey] = t[subkey] or {}
                                t[subkey][subval] = parseBoolOrNum(v)
                            else
                                ensurePath(cfgPatch, stack)[k] = parseBoolOrNum(v)
                            end
                        end
                    end
                end
            end
        end
    end
    f:close()
    if next(cfgPatch) ~= nil then
        pcall(hl.config, cfgPatch)
    end
end

-- Load dynamic configs in HyDE order
applyConfFile(hyprDir .. "/animations.conf")
applyConfFile(hyprDir .. "/themes/common.conf")
applyConfFile(hyprDir .. "/themes/theme.conf")
applyConfFile(hyprDir .. "/themes/colors.conf")
applyConfFile(hyprDir .. "/monitors.conf")
applyConfFile(hyprDir .. "/userprefs.conf")
applyConfFile(hyprDir .. "/nvidia.conf")

-- Apply cursor theme sync
hl.exec_cmd(hyprDir .. "/sync_cursor.sh Bibata-Modern-Ice 20")

-- Startup daemons
hl.on("hyprland.start", function()
    hl.exec_cmd(scrPath .. "/resetxdgportal.sh")
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP")
    hl.exec_cmd("dbus-update-activation-environment --systemd --all")
    hl.exec_cmd("systemctl --user import-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP")
    hl.exec_cmd(scrPath .. "/polkitkdeauth.sh")
    hl.exec_cmd("sleep 2 && env reload_flag=1 " .. scrPath .. "/wbarconfgen.sh")
    hl.exec_cmd("blueman-applet")
    hl.exec_cmd("udiskie --no-automount --smart-tray")
    hl.exec_cmd("nm-applet --indicator")
    hl.exec_cmd("dunst")
    hl.exec_cmd("wl-paste --type text --watch cliphist store")
    hl.exec_cmd("wl-paste --type image --watch cliphist store")
    hl.exec_cmd(scrPath .. "/swwwallpaper.sh")
    hl.exec_cmd(scrPath .. "/batterynotify.sh")
    hl.exec_cmd(scrPath .. "/nightlight-start.sh")
    hl.exec_cmd("gnome-keyring-daemon --start --components=secrets")
    hl.exec_cmd("cliphist wipe")
    for _, cmd in ipairs(extraExecOnce) do
        if not cmd:match("gnome%-keyring%-daemon") and not cmd:match("cliphist wipe") then
            hl.exec_cmd(cmd)
        end
    end
end)

-- 4. Window & Layer Rules
local opacityCode = { "code-oss", "[Cc]ode", "code-url-handler", "code-insiders-url-handler" }
for _, c in ipairs(opacityCode) do
    hl.window_rule({ match = { class = "^(" .. c .. ")$" }, opacity = "0.82 0.82" })
end

local opacity80 = {
    "kitty", "org.kde.dolphin", "org.kde.ark", "nwg-look", "qt5ct", "qt6ct",
    "kvantummanager", "com.github.tchx84.Flatseal", "hu.kramo.Cartridges",
    "com.obsproject.Studio", "gnome-boxes", "vesktop", "discord", "WebCord",
    "ArmCord", "io.github.yapfast.Yapfast", "[Yy]apfast", "app.drey.Warp", "net.davidotek.pupgui2", "yad", "Signal",
    "io.github.alainm23.planify", "io.gitlab.theevilskeleton.Upscaler",
    "com.github.unrud.VideoDownloader", "io.gitlab.adhami3310.Impression",
    "io.missioncenter.MissionCenter", "io.github.flattool.Warehouse",
    "[Aa]ntigravity", "antigravity-app", "antigravity-ide",
    "com.anthropic.Claude", "[Cc]laude", "claude-desktop"
}
for _, c in ipairs(opacity80) do
    hl.window_rule({ match = { class = "^(" .. c .. ")$" }, opacity = "0.80 0.80" })
end

local opacity90 = { "firefox", "Google-chrome", "Brave-browser", "com.github.rafostar.Clapper" }
for _, c in ipairs(opacity90) do
    hl.window_rule({ match = { class = "^(" .. c .. ")$" }, opacity = "0.90 0.90" })
end

local opacity8070 = {
    "org.pulseaudio.pavucontrol", "blueman-manager", "nm-applet", "nm-connection-editor",
    "org.kde.polkit-kde-authentication-agent-1", "polkit-gnome-authentication-agent-1",
    "org.freedesktop.impl.portal.desktop.gtk", "org.freedesktop.impl.portal.desktop.hyprland"
}
for _, c in ipairs(opacity8070) do
    hl.window_rule({ match = { class = "^(" .. c .. ")$" }, opacity = "0.80 0.70" })
end

local opacity70 = { "[Ss]team", "steamwebhelper", "[Ss]potify" }
for _, c in ipairs(opacity70) do
    hl.window_rule({ match = { class = "^(" .. c .. ")$" }, opacity = "0.70 0.70" })
end
hl.window_rule({ match = { initial_title = "^(Spotify Free)$" }, opacity = "0.70 0.70" })
hl.window_rule({ match = { initial_title = "^(Spotify Premium)$" }, opacity = "0.70 0.70" })
hl.window_rule({ match = { class = "^(zen)$" }, opacity = "0.80 0.80", border_size = 0 })
hl.window_rule({ match = { class = "^(swappy)$" }, float = true, center = true, pin = true, opacity = "1.0 1.0" })
hl.window_rule({ match = { class = "^(com\\.hyde\\.nightlight)$" }, opacity = "0.95 0.95", float = true, center = true, size = { 450, 600 } })

local floatClasses = {
    "vlc", "kvantummanager", "qt5ct", "qt6ct", "nwg-look", "org.kde.ark",
    "org.pulseaudio.pavucontrol", "blueman-manager", "nm-applet", "nm-connection-editor",
    "org.kde.polkit-kde-authentication-agent-1", "Signal", "com.github.rafostar.Clapper",
    "app.drey.Warp", "net.davidotek.pupgui2", "yad", "eog", "io.github.alainm23.planify",
    "io.gitlab.theevilskeleton.Upscaler", "com.github.unrud.VideoDownloader",
    "io.gitlab.adhami3310.Impression", "io.missioncenter.MissionCenter", "xdg-desktop-portal-gtk"
}
for _, c in ipairs(floatClasses) do
    hl.window_rule({ match = { class = "^(" .. c .. ")$" }, float = true })
end

hl.window_rule({ match = { class = "^(org\\.kde\\.dolphin)$", title = "^(Progress Dialog — Dolphin)$" }, float = true })
hl.window_rule({ match = { class = "^(org\\.kde\\.dolphin)$", title = "^(Copying — Dolphin)$" }, float = true })
hl.window_rule({ match = { title = "^(About Mozilla Firefox)$" }, float = true })
hl.window_rule({ match = { class = "^(firefox)$", title = "^(Picture-in-Picture)$" }, float = true })
hl.window_rule({ match = { class = "^(firefox)$", title = "^(Library)$" }, float = true })
hl.window_rule({ match = { class = "^(kitty)$", title = "^(top|btop|htop)$" }, float = true })
for _, t in ipairs({ "Open", "Choose Files", "Save As", "Confirm to replace files", "File Operation Progress" }) do
    hl.window_rule({ match = { title = "^(" .. t .. ")$" }, float = true })
end

hl.window_rule({
    name = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})
hl.layer_rule({ match = { namespace = "waybar" }, blur = true, ignore_alpha = 0.05 })
hl.layer_rule({ match = { namespace = "rofi" }, blur = true, ignore_alpha = 0.2 })
hl.window_rule({ match = { class = "^(floating_nmtui)$" }, float = true, size = "720 520", center = true, opacity = "0.88 0.88" })
hl.layer_rule({ match = { namespace = "notifications" }, blur = true, ignore_alpha = 0.05 })
hl.layer_rule({ match = { namespace = "swaync-notification-window" }, blur = true, ignore_alpha = 1 })
hl.layer_rule({ match = { namespace = "swaync-control-center" }, blur = true, ignore_alpha = 1 })
hl.layer_rule({ match = { namespace = "logout_dialog" }, blur = true })

-- 5. Keybindings
local mainMod = "SUPER"
hl.bind(mainMod .. " + SHIFT + P", hl.dsp.exec_cmd("hyprpicker -a"))
local function closeActiveOrHideSteam()
    local w = hl.get_active_window()
    if w and w.class == "Steam" then
        hl.exec_cmd(scrPath .. "/dontkillsteam.sh")
    else
        hl.dispatch(hl.dsp.window.close())
    end
end
hl.bind(mainMod .. " + Q", closeActiveOrHideSteam)
hl.bind("ALT + F4", closeActiveOrHideSteam)
hl.bind(mainMod .. " + Delete", hl.dsp.exit())
hl.bind(mainMod .. " + W", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mainMod .. " + G", hl.dsp.group.toggle())
hl.bind("ALT + Return", hl.dsp.window.fullscreen())
hl.bind(mainMod .. " + L", hl.dsp.exec_cmd(HOME .. "/.local/share/bin/lockscreen.sh"))
hl.bind(mainMod .. " + SHIFT + F", hl.dsp.window.pin())
hl.bind(mainMod .. " + Backspace", hl.dsp.exec_cmd(scrPath .. "/logoutlaunch.sh"))
hl.bind("CONTROL + ALT + W", hl.dsp.exec_cmd("killall waybar || (env reload_flag=1 " .. scrPath .. "/wbarconfgen.sh)"))

hl.bind("Page_Up", hl.dsp.exec_cmd(HOME .. "/.local/bin/double-pageup.sh"))
hl.bind(mainMod .. " + T", hl.dsp.exec_cmd("kitty"))
hl.bind(mainMod .. " + E", hl.dsp.exec_cmd("kitty -e yazi"))
hl.bind(mainMod .. " + C", hl.dsp.exec_cmd("code"))
hl.bind(mainMod .. " + F", hl.dsp.exec_cmd("zen-browser"))
hl.bind("CONTROL + SHIFT + Escape", hl.dsp.exec_cmd(scrPath .. "/sysmonlaunch.sh"))

hl.bind("SUPER + Super_L", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/rofilaunch.sh d"), { release = true })
hl.bind(mainMod .. " + A", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/rofilaunch.sh d"))
hl.bind(mainMod .. " + Tab", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/rofilaunch.sh w"))
hl.bind(mainMod .. " + SHIFT + E", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/rofilaunch.sh f"))

hl.bind("F10", hl.dsp.exec_cmd(scrPath .. "/volumecontrol.sh -o m"), { locked = true })
hl.bind("F11", hl.dsp.exec_cmd(scrPath .. "/volumecontrol.sh -o d"), { locked = true, repeating = true })
hl.bind("F12", hl.dsp.exec_cmd(scrPath .. "/volumecontrol.sh -o i"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd(scrPath .. "/volumecontrol.sh -o m"), { locked = true })
hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd(scrPath .. "/volumecontrol.sh -i m"), { locked = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd(scrPath .. "/volumecontrol.sh -o d"), { locked = true, repeating = true })
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd(scrPath .. "/volumecontrol.sh -o i"), { locked = true, repeating = true })
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd(scrPath .. "/brightnesscontrol.sh i"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(scrPath .. "/brightnesscontrol.sh d"), { locked = true, repeating = true })

hl.bind(mainMod .. " + CONTROL + H", hl.dsp.group.prev())
hl.bind(mainMod .. " + CONTROL + L", hl.dsp.group.next())
hl.bind(mainMod .. " + CONTROL + SHIFT + H", hl.dsp.group.move_window({ direction = "b" }))
hl.bind(mainMod .. " + CONTROL + SHIFT + L", hl.dsp.group.move_window({ direction = "f" }))

hl.bind(mainMod .. " + SHIFT + S", hl.dsp.exec_cmd(scrPath .. "/screenshot.sh sf"))
hl.bind(mainMod .. " + CONTROL + P", hl.dsp.exec_cmd(scrPath .. "/screenshot.sh sf"))
hl.bind(mainMod .. " + ALT + P", hl.dsp.exec_cmd(scrPath .. "/screenshot.sh m"))
hl.bind("Print", hl.dsp.exec_cmd(scrPath .. "/screenshot.sh p"))

hl.bind(mainMod .. " + ALT + G", hl.dsp.exec_cmd(scrPath .. "/gamemode.sh"))
hl.bind(mainMod .. " + ALT + Right", hl.dsp.exec_cmd(scrPath .. "/swwwallpaper.sh -n"))
hl.bind(mainMod .. " + ALT + Left", hl.dsp.exec_cmd(scrPath .. "/swwwallpaper.sh -p"))
hl.bind(mainMod .. " + ALT + Up", hl.dsp.exec_cmd(scrPath .. "/wbarconfgen.sh n"))
hl.bind(mainMod .. " + ALT + Down", hl.dsp.exec_cmd(scrPath .. "/wbarconfgen.sh p"))
hl.bind(mainMod .. " + SHIFT + R", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/wallbashtoggle.sh -m"))
hl.bind(mainMod .. " + SHIFT + T", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/themeselect.sh"))
hl.bind(mainMod .. " + SHIFT + A", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/rofiselect.sh"))
hl.bind(mainMod .. " + SHIFT + X", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/themestyle.sh"))
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/swwwallselect.sh"))
hl.bind(mainMod .. " + V", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/cliphist.sh c"))
hl.bind(mainMod .. " + SHIFT + V", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/cliphist.sh"))
hl.bind(mainMod .. " + K", hl.dsp.exec_cmd(scrPath .. "/keyboardswitch.sh"))
hl.bind(mainMod .. " + slash", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/keybinds_hint.sh c"))
hl.bind(mainMod .. " + ALT + A", hl.dsp.exec_cmd("pkill -x rofi || " .. scrPath .. "/animations.sh"))
hl.bind(mainMod .. " + ALT + D", hl.dsp.exec_cmd(HOME .. "/.local/share/bin/hypr-display-settings.py"))
hl.bind(mainMod .. " + ALT + N", hl.dsp.exec_cmd("python3 " .. HOME .. "/.local/share/bin/nightlight-gui.py"))

hl.bind(mainMod .. " + Left", hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + Right", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + Up", hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + Down", hl.dsp.focus({ direction = "down" }))
hl.bind("ALT + Tab", hl.dsp.focus({ direction = "down" }))

for i = 1, 10 do
    local key = tostring(i % 10)
    local ws = tostring(i)
    hl.bind(mainMod .. " + " .. key, hl.dsp.focus({ workspace = ws }))
    hl.bind(mainMod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = ws }))
    hl.bind(mainMod .. " + ALT + " .. key, hl.dsp.window.move({ workspace = ws, follow = false }))
end

hl.bind(mainMod .. " + CONTROL + Right", hl.dsp.focus({ workspace = "r+1" }))
hl.bind(mainMod .. " + CONTROL + Left", hl.dsp.focus({ workspace = "r-1" }))
hl.bind(mainMod .. " + CONTROL + Down", hl.dsp.focus({ workspace = "empty" }))

hl.bind(mainMod .. " + SHIFT + Right", hl.dsp.window.resize({ x = 30, y = 0 }), { repeating = true })
hl.bind(mainMod .. " + SHIFT + Left", hl.dsp.window.resize({ x = -30, y = 0 }), { repeating = true })
hl.bind(mainMod .. " + SHIFT + Up", hl.dsp.window.resize({ x = 0, y = -30 }), { repeating = true })
hl.bind(mainMod .. " + SHIFT + Down", hl.dsp.window.resize({ x = 0, y = 30 }), { repeating = true })

hl.bind(mainMod .. " + CONTROL + ALT + Right", hl.dsp.window.move({ workspace = "r+1" }))
hl.bind(mainMod .. " + CONTROL + ALT + Left", hl.dsp.window.move({ workspace = "r-1" }))

local function findMonitorInDir(cur, dir)
    if not cur then return nil end
    local mons = hl.get_monitors() or {}
    local best, bestScore = nil, math.huge
    local sc = (cur.scale and cur.scale > 0) and cur.scale or 1
    local curW = ((cur.transform == 1 or cur.transform == 3) and cur.height or cur.width) / sc
    local curH = ((cur.transform == 1 or cur.transform == 3) and cur.width or cur.height) / sc
    local cx, cy = cur.x + curW / 2, cur.y + curH / 2
    for _, m in ipairs(mons) do
        if m.id ~= cur.id then
            local msc = (m.scale and m.scale > 0) and m.scale or 1
            local mw = ((m.transform == 1 or m.transform == 3) and m.height or m.width) / msc
            local mh = ((m.transform == 1 or m.transform == 3) and m.width or m.height) / msc
            local mx, my = m.x + mw / 2, m.y + mh / 2
            local mdx, mdy = mx - cx, my - cy
            local match, primary, secondary = false, 0, 0
            if dir == "l" and mdx < -10 then
                match, primary, secondary = true, -mdx, math.abs(mdy)
            elseif dir == "r" and mdx > 10 then
                match, primary, secondary = true, mdx, math.abs(mdy)
            elseif dir == "u" and mdy < -10 then
                match, primary, secondary = true, -mdy, math.abs(mdx)
            elseif dir == "d" and mdy > 10 then
                match, primary, secondary = true, mdy, math.abs(mdx)
            end
            if match then
                local score = primary + secondary * 0.25
                if score < bestScore then
                    bestScore = score
                    best = m
                end
            end
        end
    end
    return best
end

local function moveToMonitorDir(dir)
    local w = hl.get_active_window()
    local beforeMon = w and w.monitor and w.monitor.id
    local res = hl.dispatch(hl.dsp.window.move({ monitor = dir }))
    w = hl.get_active_window()
    local afterMon = w and w.monitor and w.monitor.id
    if (not res or not res.ok) or (beforeMon ~= nil and afterMon == beforeMon) then
        local curMon = (w and w.monitor) or hl.get_active_monitor()
        local target = findMonitorInDir(curMon, dir)
        if target then
            hl.dispatch(hl.dsp.window.move({ monitor = target.name }))
        end
    end
end

local function moveActiveDir(dx, dy, dir)
    return function()
        local w = hl.get_active_window()
        if not w then return end
        if w.floating then
            hl.dispatch(hl.dsp.window.move({ x = dx, y = dy, relative = true }))
            return
        end
        if w.fullscreen and w.fullscreen ~= 0 then
            moveToMonitorDir(dir)
            return
        end
        local beforeMon = w.monitor and w.monitor.id
        local beforeWs = w.workspace and w.workspace.id
        local beforeX = w.at and w.at.x
        local beforeY = w.at and w.at.y
        hl.dispatch(hl.dsp.window.move({ direction = dir }))
        local w2 = hl.get_active_window()
        local moved = false
        if w2 then
            local afterMon = w2.monitor and w2.monitor.id
            local afterWs = w2.workspace and w2.workspace.id
            local afterX = w2.at and w2.at.x
            local afterY = w2.at and w2.at.y
            if afterMon ~= beforeMon or afterWs ~= beforeWs or afterX ~= beforeX or afterY ~= beforeY then
                moved = true
            end
        end
        if not moved then
            moveToMonitorDir(dir)
        end
    end
end
hl.bind(mainMod .. " + SHIFT + CONTROL + Left", moveActiveDir(-30, 0, "l"))
hl.bind(mainMod .. " + SHIFT + CONTROL + Right", moveActiveDir(30, 0, "r"))
hl.bind(mainMod .. " + SHIFT + CONTROL + Up", moveActiveDir(0, -30, "u"))
hl.bind(mainMod .. " + SHIFT + CONTROL + Down", moveActiveDir(0, 30, "d"))

hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mainMod .. " + mouse_up", hl.dsp.focus({ workspace = "e-1" }))
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag())
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize())
hl.bind(mainMod .. " + Z", hl.dsp.window.drag())
hl.bind(mainMod .. " + X", hl.dsp.window.resize())

hl.bind(mainMod .. " + ALT + S", hl.dsp.window.move({ workspace = "special", follow = false }))
hl.bind(mainMod .. " + S", hl.dsp.workspace.toggle_special())
hl.bind(mainMod .. " + J", hl.dsp.layout("togglesplit"))
