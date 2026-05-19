addon.name      = 'shades'
addon.author    = 'Blake & Watney'
addon.version   = '0.1.0'
addon.desc      = 'Throws sunglasses on the screen. Tames the Dunes (and any other retina-incinerator).'
addon.link      = ''
addon.commands  = { '/shades', '/sh' }

require('common')
local chat   = require('chat')
local settings = require('settings')
local imgui  = require('imgui')

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
-- opacity is the strength of the dim (0 = off, 1 = pitch black)
-- tint is the RGB color the screen is washed with. Black = neutral dim,
-- amber = sunglasses look, blue = night, gray = neutral
local PRESETS = {
    neutral = { 0.00, 0.00, 0.00 }, -- pure dim
    amber   = { 0.42, 0.28, 0.10 }, -- classic sunglasses warmth
    smoke   = { 0.18, 0.18, 0.20 }, -- charcoal smoke lens
    blue    = { 0.10, 0.18, 0.32 }, -- ski-goggle blue
    gray    = { 0.20, 0.20, 0.20 }, -- generic gray
    rose    = { 0.30, 0.10, 0.16 }, -- rose-tinted (use sparingly)
}

-- Zones that famously melt eyeballs. Auto-enable shades when entered
-- (only if auto_zone == true). Zone IDs from FFXI:
--   103 = Valkurm Dunes
--   115 = Tahrongi Canyon
--   108 = Konschtat Highlands
--   118 = Buburimu Peninsula
--   125 = West Sarutabaruta (less bad but on the list)
--   126 = East Sarutabaruta
local BRIGHT_ZONES = {
    [103] = 'Valkurm Dunes',
    [115] = 'Tahrongi Canyon',
    [108] = 'Konschtat Highlands',
    [118] = 'Buburimu Peninsula',
}

local default_settings = T{
    enabled     = false,
    opacity     = 0.35,            -- 0..1, how dark
    tint_name   = 'amber',
    tint        = PRESETS.amber,   -- RGB 0..1
    auto_zone   = true,            -- enable automatically in bright zones
    show_ui     = false,           -- config window visible?
}

local config = settings.load(default_settings)

local state = {
    last_zone   = -1,
    auto_active = false,           -- did we turn it on for this zone?
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function log(msg)
    print(chat.header(addon.name):append(chat.message(msg)))
end

local function get_zone()
    local ok, z = pcall(function()
        return AshitaCore:GetMemoryManager():GetParty():GetMemberZone(0)
    end)
    if ok then return z or 0 end
    return 0
end

local function clamp01(v) return math.max(0.0, math.min(1.0, v)) end

local function apply_preset(name)
    local rgb = PRESETS[name]
    if not rgb then return false end
    config.tint_name = name
    config.tint = { rgb[1], rgb[2], rgb[3] }
    settings.save()
    return true
end

local function is_active()
    if config.enabled then return true end
    if config.auto_zone and state.auto_active then return true end
    return false
end

----------------------------------------------------------------
-- Render: fullscreen tint via foreground drawlist
----------------------------------------------------------------
local function draw_tint()
    if not is_active() then return end
    if (config.opacity or 0) <= 0 then return end

    local io_ = imgui.GetIO()
    local sz  = io_.DisplaySize
    if not sz then return end
    local w, h = sz.x, sz.y
    if not w or not h or w <= 0 or h <= 0 then return end

    local dl
    pcall(function() dl = imgui.GetForegroundDrawList() end)
    if not dl then return end

    local r = clamp01(config.tint[1] or 0)
    local g = clamp01(config.tint[2] or 0)
    local b = clamp01(config.tint[3] or 0)
    local a = clamp01(config.opacity or 0)

    local col = imgui.GetColorU32({ r, g, b, a })
    dl:AddRectFilled({ 0, 0 }, { w, h }, col)
end

----------------------------------------------------------------
-- Config window (small, optional)
----------------------------------------------------------------
local function draw_config_window()
    if not config.show_ui then return end

    imgui.SetNextWindowSize({ 320, 0 }, ImGuiCond_FirstUseEver)
    local open = { config.show_ui }
    if imgui.Begin('Shades', open, ImGuiWindowFlags_AlwaysAutoResize) then
        local en = { config.enabled }
        if imgui.Checkbox('Enabled', en) then
            config.enabled = en[1]
            settings.save()
        end

        local az = { config.auto_zone }
        if imgui.Checkbox('Auto-enable in bright zones', az) then
            config.auto_zone = az[1]
            settings.save()
        end

        local op = { config.opacity }
        if imgui.SliderFloat('Opacity', op, 0.0, 0.95, '%.2f') then
            config.opacity = clamp01(op[1])
            settings.save()
        end

        imgui.Separator()
        imgui.Text('Tint:  ' .. (config.tint_name or '?'))
        local names = { 'neutral', 'amber', 'smoke', 'blue', 'gray', 'rose' }
        for i, n in ipairs(names) do
            if i > 1 then imgui.SameLine() end
            if imgui.SmallButton(n) then apply_preset(n) end
        end

        local rgb = { config.tint[1], config.tint[2], config.tint[3] }
        if imgui.ColorEdit3('RGB', rgb) then
            config.tint = { clamp01(rgb[1]), clamp01(rgb[2]), clamp01(rgb[3]) }
            config.tint_name = 'custom'
            settings.save()
        end

        imgui.Separator()
        local z = get_zone()
        local bz = BRIGHT_ZONES[z]
        imgui.Text(string.format('Zone: %d%s', z, bz and (' ('..bz..')') or ''))
        imgui.Text(string.format('Auto-active: %s', tostring(state.auto_active)))
    end
    imgui.End()
    if open[1] ~= config.show_ui then
        config.show_ui = open[1]
        settings.save()
    end
end

----------------------------------------------------------------
-- Events
----------------------------------------------------------------
ashita.events.register('d3d_present', 'shades_present_cb', function()
    -- Auto-zone evaluation (cheap, just compare zone id).
    local z = get_zone()
    if z ~= state.last_zone then
        state.last_zone = z
        state.auto_active = (config.auto_zone and BRIGHT_ZONES[z] ~= nil) and true or false
    end
    draw_tint()
    draw_config_window()
end)

ashita.events.register('load', 'shades_load_cb', function()
    -- Normalize tint if config came back malformed.
    if type(config.tint) ~= 'table' or #config.tint < 3 then
        config.tint = PRESETS[config.tint_name] or PRESETS.amber
    end
    state.last_zone   = get_zone()
    state.auto_active = (config.auto_zone and BRIGHT_ZONES[state.last_zone] ~= nil) and true or false
    log(('loaded v%s. type /shades for commands.'):format(addon.version))
end)

ashita.events.register('unload', 'shades_unload_cb', function()
    settings.save()
end)

settings.register('settings', 'settings_update', function(s)
    if s ~= nil then config = s end
    settings.save()
end)

----------------------------------------------------------------
-- Commands
----------------------------------------------------------------
local function print_help()
    log('commands:')
    log('  /shades                     -- toggle on/off')
    log('  /shades on | off')
    log('  /shades opacity <0..100>    -- darkness (percent)')
    log('  /shades tint <name>         -- neutral|amber|smoke|blue|gray|rose')
    log('  /shades rgb <r> <g> <b>     -- custom tint (0..1 each)')
    log('  /shades auto on|off         -- auto-enable in bright zones')
    log('  /shades zones               -- list known bright zones')
    log('  /shades ui                  -- open config window')
    log('  /shades status              -- show current settings')
end

ashita.events.register('command', 'shades_command_cb', function(e)
    local args = e.command:args()
    if not args[1] then return end
    local cmd = args[1]:lower()
    if cmd ~= '/shades' and cmd ~= '/sh' then return end
    e.blocked = true

    local sub = args[2] and args[2]:lower() or nil

    if not sub then
        config.enabled = not config.enabled
        settings.save()
        log(('toggled %s. opacity %.0f%%, tint %s.'):format(
            config.enabled and 'ON' or 'OFF',
            (config.opacity or 0) * 100, config.tint_name or 'custom'))
        return
    end

    if sub == 'on' then
        config.enabled = true; settings.save(); log('ON')
    elseif sub == 'off' then
        config.enabled = false; settings.save(); log('OFF')
    elseif sub == 'opacity' or sub == 'op' then
        local v = tonumber(args[3])
        if not v then log('usage: /shades opacity <0..100>') return end
        if v > 1.0 then v = v / 100.0 end
        config.opacity = clamp01(v)
        settings.save()
        log(('opacity %.0f%%'):format(config.opacity * 100))
    elseif sub == 'tint' then
        local name = args[3] and args[3]:lower() or nil
        if not name or not PRESETS[name] then
            log('tints: neutral, amber, smoke, blue, gray, rose')
            return
        end
        apply_preset(name)
        log('tint -> ' .. name)
    elseif sub == 'rgb' then
        local r, g, b = tonumber(args[3]), tonumber(args[4]), tonumber(args[5])
        if not (r and g and b) then log('usage: /shades rgb <r> <g> <b>  (0..1 each)') return end
        config.tint = { clamp01(r), clamp01(g), clamp01(b) }
        config.tint_name = 'custom'
        settings.save()
        log(('rgb -> %.2f %.2f %.2f'):format(r, g, b))
    elseif sub == 'auto' then
        local v = args[3] and args[3]:lower() or nil
        if v == 'on' then config.auto_zone = true
        elseif v == 'off' then config.auto_zone = false
        else config.auto_zone = not config.auto_zone end
        settings.save()
        -- re-evaluate immediately
        local z = get_zone()
        state.last_zone = z
        state.auto_active = (config.auto_zone and BRIGHT_ZONES[z] ~= nil) and true or false
        log('auto-zone ' .. (config.auto_zone and 'ON' or 'OFF'))
    elseif sub == 'zones' then
        log('auto-enabled in:')
        for id, name in pairs(BRIGHT_ZONES) do
            log(('  [%d] %s'):format(id, name))
        end
    elseif sub == 'ui' or sub == 'config' then
        config.show_ui = not config.show_ui
        settings.save()
    elseif sub == 'status' or sub == 's' then
        local z = get_zone()
        local bz = BRIGHT_ZONES[z]
        log(('enabled=%s opacity=%.0f%% tint=%s auto=%s active=%s zone=%d%s'):format(
            tostring(config.enabled),
            (config.opacity or 0) * 100,
            config.tint_name or 'custom',
            tostring(config.auto_zone),
            tostring(is_active()),
            z, bz and (' ('..bz..')') or ''))
    elseif sub == 'help' or sub == '?' then
        print_help()
    else
        print_help()
    end
end)
