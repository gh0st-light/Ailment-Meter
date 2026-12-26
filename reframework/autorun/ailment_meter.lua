-- Ailment Meter for Monster Hunter Wilds (REFramework + reframework-d2d)
--
-- Shows how far status ailments are built up on large monsters, and when your Seikret is locked.
-- Install: <game>/reframework/autorun/ailment_meter.lua   Settings: Insert -> "Ailment Meter"
--
-- Read-only: no hooks, nothing in the game is changed. Monsters are read from app.EnemyManager on
-- every tick and never stored, because touching a despawned monster crashes the game.

local sdk, re, d2d, imgui, json, log = sdk, re, d2d, imgui, json, log
local floor, max, min = math.floor, math.max, math.min
local fmt = string.format
local clock = os.clock

local NAME, VERSION = "Ailment Meter", "1.8"
local CONFIG_FILE = "ailment_meter.json" -- settings only; the mod writes no other file

if not d2d then
    re.on_draw_ui(function() imgui.text(NAME .. ": the REFramework Direct2D plugin is missing (see README).") end)
    return
end
local TICK_SECONDS = 0.2
local MAX_ERRORS = 30

-- id = app.EnemyDef.CONDITION, class = suffix of app.cEnemyBadCondition<class>
-- Mounting: the game data has no lockout time for it. Buildup never decays, but every mount raises
-- the threshold (e.g. 75, then +230 each time), so the row shows what is missing until the next one.
local AILMENTS = {
    { key = "ride",     id = 13, class = "Ride",          label = "Mount",         color = 0xFFF2C94C },
    { key = "paralyse", id = 5,  class = "Paralyse",      label = "Paralysis",      color = 0xFFFFE66D },
    { key = "sleep",    id = 7,  class = "Sleep",         label = "Sleep",        color = 0xFF6FB7FF },
    { key = "blast",    id = 9,  class = "Blast",         label = "Blast",         color = 0xFFFF8A3D },
    { key = "poison",   id = 3,  class = "Poison",        label = "Poison",          color = 0xFFB574F0 },
    { key = "stun",     id = 15, class = "Stun",          label = "Stun (KO)",   color = 0xFFF5F5F5 },
    { key = "element",  id = 23, class = "WeakAttrBoost", label = "Elemental blight", color = 0xFF5CD6C0, only_filled = true },
}
-- Entries whose class names are known for certain. If they sit where the enum says,
-- the array index can be trusted for all the others too.
local ANCHORS = { [3] = "Poison", [5] = "Paralyse", [15] = "Stun" }

---------------------------------------------------------------------------
-- Config
---------------------------------------------------------------------------
local cfg = {
    enabled = true, auto_fit = true, auto_position = true, x = 1330, y = 50, scale = 1.0,
    show_seikret = true, only_targets = false, hide_empty = false, max_monsters = 2,
}
for _, a in ipairs(AILMENTS) do cfg["show_" .. a.key] = true end
do
    local loaded = json.load_file(CONFIG_FILE)
    if type(loaded) == "table" then
        for k, v in pairs(loaded) do
            if cfg[k] ~= nil and type(v) == type(cfg[k]) then cfg[k] = v end
        end
    end
end
local function save_cfg() json.dump_file(CONFIG_FILE, cfg) end

---------------------------------------------------------------------------
-- Game access
---------------------------------------------------------------------------
local errors, last_error = 0, nil
local function report(err)
    errors, last_error = errors + 1, tostring(err)
    if errors <= 3 then log.error(fmt("[%s] %s", NAME, last_error)) end
end

local function method(tname, sig)
    local t = sdk.find_type_definition(tname)
    return t and t:get_method(sig) or nil
end

-- Value of a property. The game exposes some only as a method, others only as a field.
-- A name that exists as neither is reported once instead of silently looking like "no value".
local readers = {}
local function find_reader(t, name)
    local m = t:get_method("get_" .. name)
    if m then return function(obj) return m:call(obj) end end
    local parent = t
    for _ = 1, 8 do
        if not parent then break end
        for _, field in ipairs({ name, "<" .. name .. ">k__BackingField", "_" .. name }) do
            local f = parent:get_field(field)
            if f then return function(obj) return f:get_data(obj) end end
        end
        parent = parent:get_parent_type()
    end
    report("not found: " .. t:get_full_name() .. "." .. name)
    return false
end
local function prop(obj, name)
    local t = obj:get_type_definition()
    local key = t:get_full_name() .. "." .. name
    if readers[key] == nil then readers[key] = find_reader(t, name) end
    if not readers[key] then return nil end
    return readers[key](obj)
end

local function finite(v) return type(v) == "number" and v == v and v < math.huge and v > -math.huge end

local function short_class(obj)
    return (obj:get_type_definition():get_full_name():gsub("^app%.cEnemyBadCondition", ""))
end

-- array -> function(ailment) returning its condition object
local match_mode = "-"
local function condition_finder(arr)
    local size = arr:get_size()
    local by_index = true
    for id, class in pairs(ANCHORS) do
        local e = id < size and arr:get_element(id) or nil
        if not e or short_class(e) ~= class then by_index = false break end
    end
    if by_index then
        match_mode = "index"
        return function(a) return a.id < size and arr:get_element(a.id) or nil end
    end
    match_mode = "class name"
    local first = {}
    for i = 0, size - 1 do
        local e = arr:get_element(i)
        if e then
            local c = short_class(e)
            if not first[c] then first[c] = e end -- hunters' entry comes before the "_EM" one
        end
    end
    return function(a) return first[a.class] end
end

-- Returns a drawable row, or nil if this monster does not have the ailment
local function read_row(a, cond)
    local value, limit = prop(cond, "Value"), prop(cond, "LimitValue")
    local active = prop(cond, "IsActive") == true
    if not finite(value) or not finite(limit) then return nil end
    -- IsValid is not used: in game, rows filtered by it only showed up once the ailment was active
    if limit <= 0 and value <= 0 and not active then return nil end
    local row = { label = a.label, color = a.color, active = active }
    if active then
        local t, total = prop(cond, "CurrentTimer"), prop(cond, "ActivateTime")
        if finite(t) and finite(total) and total > 0 then
            local left = max(0, total - t)
            row.frac = min(1, left / total)
            row.detail, row.right = "active", fmt("%.0fs", left)
        else
            row.frac, row.detail, row.right = 1, "", "active"
        end
        return row
    end
    value = max(0, value)
    if value <= 0 and (cfg.hide_empty or a.only_filled) then return nil end
    if limit <= 0 then
        row.frac, row.detail, row.right = 0, fmt("%.0f / ?", value), "-"
        return row
    end
    row.frac = min(1, value / limit)
    row.detail, row.right = fmt("%.0f / %.0f", value, limit), fmt("%.0f%%", row.frac * 100)
    if a.key == "ride" then
        row.detail = fmt("%s  (%.0f left)", row.detail, max(0, limit - value))
        local f = cond:get_type_definition():get_field("_Count")
        local count = f and f:get_data(cond)
        if finite(count) and count > 0 then row.label = fmt("%s x%d", a.label, floor(count)) end
    end
    return row
end

local m_enemyName = method("app.EnemyDef", "EnemyName(app.EnemyDef.ID)")
local m_msgGet = method("via.gui.message", "get(System.Guid, via.Language)")
local names, game_language = {}, nil
local function monster_name(em_id)
    if names[em_id] then return names[em_id] end
    if not game_language then
        local ok, lang = pcall(function()
            return sdk.call_native_func(sdk.get_native_singleton("via.Steam"),
                sdk.find_type_definition("via.Steam"), "get_GameLanguage")
        end)
        game_language = (ok and lang) or 1
    end
    local ok, res = pcall(function() return m_msgGet:call(nil, m_enemyName:call(nil, em_id), game_language) end)
    names[em_id] = (ok and res and res ~= "") and res or "Monster"
    return names[em_id]
end

local function is_quest_target(ctx)
    local ok, res = pcall(function()
        local mm = sdk.get_managed_singleton("app.MissionManager")
        if not mm:get_IsActiveQuest() then return false end
        return mm:get_QuestDirector():isQuestTarget(ctx:get_Browser():get_ThisTargetAccessKey())
    end)
    return ok and res == true
end

-- Calls fn(browser, ctx) for every living large monster
local function each_monster(fn)
    local em = sdk.get_managed_singleton("app.EnemyManager")
    local bosses = em and em._EnemyListByCategory:get_Item(0) -- app.EnemyDef.CATEGORY.BOSS
    if not bosses then return end
    local arr = bosses._Array
    for i = 0, (bosses._Count or 0) - 1 do
        local info = arr:get_Item(i)
        if info and info:get_CharacterValid() and info:get_ContextValid() then
            local browser = info:get_Browser()
            if browser and not browser:get_IsDie() and not browser:get_IsCapture() then
                local ctx = browser:get_EmContext()
                if ctx and ctx:get_IsBoss() then fn(browser, ctx) end
            end
        end
    end
end

local function condition_array(ctx)
    local mod = prop(ctx, "Conditions")
    local arr = mod and prop(mod, "_Conditions") or nil
    if arr and arr:get_type_definition():get_full_name():find("List`1", 1, true) then
        local list = arr
        return { get_size = function() return list:get_Count() end, get_element = function(_, n) return list:get_Item(n) end }
    end
    return arr
end

---------------------------------------------------------------------------
-- Mount timer. The game has no such timer, so this is an estimate: buildup still missing divided
-- by how fast it has been growing since the last mount (or since the monster was first seen).
-- A recording of a mount showed no lock afterwards. It also showed that a guest's game knows how
-- often a monster was mounted, but not the buildup: that stayed at 0 although a teammate had just
-- mounted. As a guest the time is therefore estimated from the mounts themselves: thresholds
-- reached so far (the game shares those) divided by the time that took.
-- Base values in the game data: 75 / +230 per mount for most monsters; 90 / +270 for Rey Dau,
-- Uth Duna, Nu Udra, Gogmazios and Omega Planetes. The live threshold already includes these
-- and the quest and party scaling, so no table is needed here.
---------------------------------------------------------------------------
local MIN_SPAN = 5 -- seconds of data before a time is shown
local mounts = {} -- monster address -> numbers only, never game objects
local function raw_field(obj, name)
    local f = obj:get_type_definition():get_field(name)
    if f then return f:get_data(obj) end
    return nil
end

local function clock_text(t)
    if t < 60 then return fmt("%.0fs", t) end
    if t < 3600 then return fmt("%d:%02d", floor(t / 60), floor(t % 60)) end
    return ">1h"
end

local host = { is = true, next = 0 }
local function is_host(now)
    if now < host.next then return host.is end
    host.next = now + 2
    local ok, res = pcall(function()
        local nm = sdk.get_managed_singleton("app.NetworkManager")
        local info = nm:get_UserInfoManager():call("getHostUserInfo(app.net_session_manager.SESSION_TYPE)", 2)
        if info == nil then return true end -- no quest session: playing alone
        return info:get_IsSelf()
    end)
    host.is = (not ok) or res ~= false
    return host.is
end

-- Mount buildup per attack: RideDamage in the game's attack data (dtlnor/mhws-rcol-record, 2026-02).
-- app.WeaponDef.TYPE -> name, value of the plain jump attack, all values
local MOUNT_VALUES = {
    [0] = { "Great Sword", 55, "jump 55, charged jump 55 / 80 / 100, wall jump 30, sliding or aerial 15-20 per hit" },
    [1] = { "Sword & Shield", 55, "jump 55, rising jump or gliding slash 45, aerial precise attack 40, falling stab 1" },
    [2] = { "Dual Blades", 55, "jump 55 (20 + 35), Seikret dismount 8 per hit" },
    [3] = { "Long Sword", 30, "jump 30, jump spirit 40, double 30 + 30, triple 30 + 30 + 20, wall jump 65" },
    [4] = { "Hammer", 55, "jump 55, charged jump 55 / 80 / 100, aerial spin 10 per hit" },
    [5] = { "Hunting Horn", 55, "jump 55, sliding jump 55, wall jump 20" },
    [6] = { "Lance", 50, "dash jump 50 / 60 / 70 (faster is better), Seikret dismount 30" },
    [7] = { "Gunlance", 55, "jump thrust 55, jump slam / rising / sweep 35" },
    [8] = { "Switch Axe", 55, "axe jump 55, sword jump 50, sliding jump 45 / 40, wall jump 20 + 30, Seikret dismount 55" },
    [9] = { "Charge Blade", 55, "jump 55, sliding jump 45, wall jump sword 30 + 50 or axe 20 + 40, Seikret dismount 55" },
    [10] = { "Insect Glaive", 30, "jump 30, powered jump 20, jump advance 35, powered advance 15 + finisher 10, Seikret dismount 25 + 30" },
    [11] = { "Bow", 35, "jump attack 35, pierce coating 10 per hit" },
    [12] = { "Heavy Bowgun", 55, "jump melee 55, sliding melee 55, shots 0" },
    [13] = { "Light Bowgun", 35, "aerial melee 35, sliding melee 55, shots 0" },
}
local my_weapon = { type = nil, next = 0 }
local function weapon_values(now)
    if now >= my_weapon.next then
        my_weapon.next = now + 1
        local ok, wp = pcall(function()
            local info = sdk.get_managed_singleton("app.PlayerManager"):getMasterPlayer()
            return info:get_Character():get_Weapon()._WpType
        end)
        my_weapon.type = ok and wp or nil
    end
    return MOUNT_VALUES[my_weapon.type]
end
local function jumps_text(missing, now) -- in plain jump attacks of the weapon in hand
    local w = weapon_values(now)
    if not w then return nil end
    local n = math.ceil(missing / w[2])
    return fmt("~%d jump%s", n, n == 1 and "" or "s")
end

local function mount_timer(row, cond, ctx, now)
    local key = ctx:get_address()
    local value, limit = prop(cond, "Value"), prop(cond, "LimitValue")
    local count = raw_field(cond, "_Count") or 0
    local m = mounts[key]
    if not m or count < m.count then
        -- cycle: when the current buildup began; unknown if the monster was mounted before we saw it
        m = { cycle = count == 0 and now or nil, reached = 0, took = 0 }
        mounts[key] = m
    elseif count > m.count then
        if m.cycle and count == m.count + 1 and now - m.cycle >= MIN_SPAN then
            m.reached, m.took = m.reached + m.limit, m.took + (now - m.cycle)
        end
        m.cycle = now
    end
    if not m.base or count ~= m.count or value < m.value or row.active then m.base, m.start = value, now end
    m.count, m.value, m.limit, m.seen = count, value, limit, now
    if row.active then return end

    local pace = m.took > 0 and m.reached / m.took or nil -- buildup per second over whole mount cycles
    if not is_host(now) then
        row.frac, row.detail, row.right = 0, fmt("needs %.0f", limit), "?"
        local all = jumps_text(limit, now) -- for the whole party, counted from zero
        if all then row.detail = fmt("%s  %s", row.detail, all) end
        if pace and m.cycle then
            local total, waited = limit / pace, now - m.cycle
            row.frac = min(1, waited / total)
            if not all then row.detail = row.detail .. "  next" end
            row.keep = true -- worth showing although the buildup itself is unknown
            row.right = waited < total and "~" .. clock_text(total - waited) or "soon"
        end
        return
    end
    if value >= limit then row.detail = "ready" return end
    local gained, span, time = value - m.base, now - m.start, nil
    if gained > 0 and span >= MIN_SPAN then
        time = clock_text((limit - value) * span / gained)
    elseif pace then
        time = clock_text((limit - value) / pace)
    end
    local jumps = jumps_text(limit - value, now)
    if jumps then
        row.detail = fmt("%.0f / %.0f  %s", value, limit, jumps)
        if time then row.right = "~" .. time end -- the bar already shows the percentage
    elseif time then
        row.detail = fmt("%.0f / %.0f  next ~%s", value, limit, time)
    end
end

local function clean_mounts(now)
    for key, m in pairs(mounts) do
        if now - m.seen > 30 then mounts[key] = nil end
    end
end

local mount_error = false
local function limit_known(cond) return (prop(cond, "LimitValue") or 0) > 0 end

-- Automatic mode: an ailment is listed while it is building up or active, plus a few seconds, so
-- rows do not flicker when a value briefly returns to 0.
local LINGER = 4
local recent = {} -- monster address -> { seen = time, [ailment key] = last time it mattered }
local function in_use(address, a, cond, row, now)
    local r = recent[address] or {}
    recent[address], r.seen = r, now
    if row.active or row.keep or (prop(cond, "Value") or 0) > 0 then r[a.key] = now end
    return r[a.key] ~= nil and now - r[a.key] <= LINGER
end

local seen = { monsters = 0, readable = 0 } -- for the status line in the menu
local function collect()
    local list = {}
    seen.monsters, seen.readable = 0, 0
    clean_mounts(clock())
    for address, r in pairs(recent) do
        if clock() - r.seen > 30 then recent[address] = nil end
    end
    each_monster(function(browser, ctx)
        seen.monsters = seen.monsters + 1
        local target = is_quest_target(ctx)
        if cfg.only_targets and not target then return end
        local arr = condition_array(ctx)
        if not arr then return end
        seen.readable = seen.readable + 1
        local find, rows, heat = condition_finder(arr), {}, 0
        for _, a in ipairs(AILMENTS) do
            if cfg["show_" .. a.key] then
                local cond = find(a)
                local row = cond and read_row(a, cond)
                if row then
                    if a.key == "ride" and limit_known(cond) then
                        local ok, err = pcall(mount_timer, row, cond, ctx, clock())
                        if not ok and not mount_error then mount_error = true; report("mount timer: " .. tostring(err)) end
                    end
                    -- a guest never sees the mount buildup, so on the quest target the row stays visible
                    if a.key == "ride" and target and not host.is then row.keep = true end
                    if not cfg.auto_fit or in_use(ctx:get_address(), a, cond, row, clock()) then
                        rows[#rows + 1] = row
                        heat = heat + row.frac
                    end
                end
            end
        end
        if #rows > 0 then
            list[#list + 1] = { name = monster_name(browser:get_EmID()), rows = rows, target = target, heat = heat, order = seen.monsters }
        end
    end)
    -- quest targets first, then the monster with the most buildup (the one being fought)
    table.sort(list, function(a, b)
        if a.target ~= b.target then return a.target end
        if a.heat ~= b.heat then return a.heat > b.heat end
        return a.order < b.order
    end)
    for i = #list, cfg.max_monsters + 1, -1 do list[i] = nil end
    if cfg.auto_fit then -- fixed places, so monsters do not swap sides during the fight
        table.sort(list, function(a, b) return a.order < b.order end)
    end
    return list
end

---------------------------------------------------------------------------
-- Seikret: can it be called / ridden right now?
-- There is no timer for this in the game data, only flags that say "not now". A recording of a
-- dismount showed the Seikret's own DISABLE_RIDE_HUNTER flag set for about 2 s; the hunter's
-- flags are for places where the Seikret is not available at all. The countdown is therefore an
-- estimate: it assumes the lockout lasts as long as the previous one.
---------------------------------------------------------------------------
local LOCK_FLAGS = { "DISABLE_PORTER_CALL", "DISABLE_PORTER_RIDE" }
local PORTER_LOCK_FLAG = "DISABLE_RIDE_HUNTER"
local READY_SECONDS = 4
local SEIKRET_COLOR, READY_COLOR = 0xFFE5484D, 0xFF5CC96B

local enums = {}
local function enum_values(tname)
    if enums[tname] then return enums[tname] end
    local out, t = {}, sdk.find_type_definition(tname)
    for _, f in ipairs(t and t:get_fields() or {}) do
        if f:is_static() then
            local v = f:get_data(nil)
            if type(v) == "number" and v >= 0 and f:get_name() ~= "MAX" then out[f:get_name()] = v end
        end
    end
    enums[tname] = out
    return out
end

local function my_hunter()
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    local info = pm and pm:getMasterPlayer()
    return info and info:get_Character() or nil
end

local function my_seikret_context()
    local pm = sdk.get_managed_singleton("app.PorterManager")
    local info = pm and pm:getMasterPlayerPorter()
    local char = info and info:get_Character()
    return char and char:get_Context() or nil
end

local seikret = { locked_since = nil, ready_until = 0, last = nil }
local function read_seikret(hunter, now)
    local flags, ids = hunter._HunterContinueFlag, enum_values("app.HunterDef.CONTINUE_FLAG")
    local locked = false
    for _, name in ipairs(LOCK_FLAGS) do
        if ids[name] and flags:check(ids[name]) then locked = true end
    end
    local ctx, porter_lock = my_seikret_context(), enum_values("app.PorterDef.CONTINUE_FLAG")[PORTER_LOCK_FLAG]
    if ctx and porter_lock and ctx:get_PtContinueFlag():check(porter_lock) then locked = true end
    if hunter:get_IsPorterRiding() then
        seikret.locked_since, seikret.ready_until = nil, 0
        return nil
    end
    if locked then
        seikret.locked_since = seikret.locked_since or now
        local since = now - seikret.locked_since
        local left = seikret.last and seikret.last - since or 0
        return { label = "Seikret", color = SEIKRET_COLOR, active = true,
            detail = left > 0 and "ready in" or "locked for",
            right = left > 0 and fmt("~%.1fs", left) or fmt("%.1fs", since),
            frac = left > 0 and min(1, left / seikret.last) or 1 }
    end
    if seikret.locked_since then
        seikret.last = max(0.2, now - seikret.locked_since)
        seikret.locked_since, seikret.ready_until = nil, now + READY_SECONDS
    end
    if now < seikret.ready_until then
        return { label = "Seikret", detail = "", right = "ready", color = READY_COLOR, active = true, frac = 1 }
    end
    return nil
end

local seikret_errors = 0
local function update_seikret(now)
    if seikret_errors >= 10 then return nil end
    local ok, row = pcall(function()
        local hunter = my_hunter()
        if not hunter then seikret.locked_since = nil return nil end
        return cfg.show_seikret and read_seikret(hunter, now) or nil
    end)
    if ok then return row end
    seikret_errors = seikret_errors + 1
    report("Seikret: " .. tostring(row))
    return nil
end

---------------------------------------------------------------------------
-- Update
---------------------------------------------------------------------------
local monsters = {}
local next_tick = 0
re.on_frame(function()
    local now = clock()
    if now < next_tick then return end
    next_tick = now + TICK_SECONDS
    if not cfg.enabled or errors >= MAX_ERRORS then monsters = {} return end
    local ok, res = pcall(collect)
    monsters = ok and res or {}
    if not ok then report(res) end
    local row = update_seikret(now)
    if row then table.insert(monsters, 1, { rows = { row } }) end
end)

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
-- Same look as DPS Meter Lite: dark rows, colored strip and name, grey details, big value on the
-- right, thin bar at the bottom.
local BG, BAR_BG, WHITE, GREY = 0x90000000, 0xFF303030, 0xFFFFFFFF, 0xFFB8B8B8
local FONT = "Noto Sans SC"
local fonts, font_sets, font_count = nil, {}, 0
local widths, width_count = {}, 0
local function use_fonts(s)
    if not font_sets[s] then
        if font_count >= 12 then font_sets, font_count = {}, 0 end -- the scale is being dragged
        font_sets[s] = {
            header = d2d.Font.new(FONT, floor(14 * s + 0.5), true, false),
            name = d2d.Font.new(FONT, floor(13 * s + 0.5), true, false),
            small = d2d.Font.new(FONT, floor(11 * s + 0.5), false, false),
            id = s .. "|",
        }
        font_count = font_count + 1
    end
    fonts = font_sets[s]
end
local function text_width(kind, text)
    local key = fonts.id .. kind .. text
    if not widths[key] then
        if width_count > 500 then widths, width_count = {}, 0 end
        widths[key], width_count = fonts[kind]:measure(text), width_count + 1
    end
    return widths[key]
end

local function draw_row(r, x, y, w, h, s)
    local pad, strip, bar = floor(6 * s), floor(3 * s), max(1, floor(2 * s))
    d2d.fill_rect(x, y, w, h, BG)
    if r.active then d2d.fill_rect(x, y, w, h, 0x38000000 + r.color % 0x1000000) end -- tinted while active
    d2d.fill_rect(x, y, strip, h, r.color)
    d2d.text(fonts.name, r.label, x + pad + strip, y + floor(2 * s), r.color)
    local right = x + w - pad - text_width("name", r.right)
    d2d.text(fonts.name, r.right, right, y + floor(2 * s), WHITE)
    if r.detail ~= "" then
        -- right-aligned in front of a column wide enough for "100%"
        local column = min(right, x + w - pad - text_width("name", "100%"))
        d2d.text(fonts.small, r.detail, column - pad - text_width("small", r.detail), y + floor(4 * s), GREY)
    end
    d2d.fill_rect(x + strip, y + h - bar, w - strip, bar, BAR_BG)
    d2d.fill_rect(x + strip, y + h - bar, floor((w - strip) * r.frac), bar, r.color)
end

-- Where everything goes at scale s: monsters side by side, continuing below where there is no more
-- room. The Seikret has its own line on top. Returns the places and the lower end.
local function layout(x, y, s, space_end)
    local w, head, rh = floor(300 * s), floor(22 * s), floor(24 * s)
    local gap, row_gap = floor(4 * s), floor(5 * s)
    local places, col, bottom = {}, 0, y
    for i, m in ipairs(monsters) do
        local cx = x + col * (w + gap)
        if m.name and col > 0 and cx + w > space_end then col, cx, y = 0, x, bottom end
        places[i] = { x = cx, y = y }
        bottom = max(bottom, y + (m.name and head or 0) + #m.rows * rh + row_gap)
        if m.name then col = col + 1 else y = bottom end
    end
    return places, bottom - row_gap, x + w <= space_end
end

-- Automatic mode: the largest size (100% down to 75%) at which everything fits. Shrinks at once,
-- grows again only after a while, so the size does not jump back and forth.
local fit = { now = 1, grow_at = nil }
local function best_fit(x, y, space_end, space_bottom)
    local want = 0.75
    for step = 20, 15, -1 do
        local _, bottom, wide_enough = layout(x, y, cfg.scale * step / 20, space_end)
        if wide_enough and bottom <= space_bottom then want = step / 20 break end
    end
    if want <= fit.now then
        fit.now, fit.grow_at = want, nil
    else
        fit.grow_at = fit.grow_at or clock() + 3
        if clock() >= fit.grow_at then fit.now, fit.grow_at = want, nil end
    end
    return fit.now
end

-- Too long even at the smallest size: a third column to the right, if that saves a line. It may
-- reach into the button hints, but never past the screen. Stays for 3 s, so it does not flicker.
local wide_until = 0
local function widen(x, y, s, space_end, space_bottom, screen_end)
    local three = min(x + 3 * floor(300 * s) + 2 * floor(4 * s), screen_end)
    if three <= space_end then return space_end end
    local _, bottom = layout(x, y, s, space_end)
    local _, wide_bottom = layout(x, y, s, three)
    if bottom > space_bottom and wide_bottom < bottom then wide_until = clock() + 3 end
    return clock() < wide_until and three or space_end
end

d2d.register(function() end, function()
    if #monsters == 0 then fit.now, fit.grow_at, wide_until = 1, nil, 0 return end
    -- free space: up to the game's button hints and the quest banner, or the screen if moved by hand
    local space_end, space_bottom, screen_end = math.huge, math.huge, math.huge
    local ok, sw, sh = pcall(d2d.surface_size)
    if ok and finite(sw) and finite(sh) and sw > 0 then
        space_end, space_bottom, screen_end = sw, sh, sw
        if cfg.auto_position then -- right of the hourglass timer at the top center, on any resolution
            cfg.x, cfg.y = floor(sw / 2 + sh * 0.05), floor(sh * 0.035)
            space_end, space_bottom = sw / 2 + sh * 0.471, sh * 0.176
        end
    end
    local s = cfg.scale
    if cfg.auto_fit then
        s = s * best_fit(cfg.x, cfg.y, space_end, space_bottom)
        space_end = widen(cfg.x, cfg.y, s, space_end, space_bottom, screen_end)
    end
    use_fonts(s)
    local places = layout(cfg.x, cfg.y, s, space_end)
    local w, head, rh = floor(300 * s), floor(22 * s), floor(24 * s)
    for i, m in ipairs(monsters) do
        local x, y = places[i].x, places[i].y
        if m.name then
            d2d.fill_rect(x, y, w, head, BG)
            d2d.text(fonts.header, m.name, x + floor(6 * s), y + floor(2 * s), WHITE)
            y = y + head
        end
        for _, r in ipairs(m.rows) do
            draw_row(r, x, y, w, rh, s)
            y = y + rh
        end
    end
end)

---------------------------------------------------------------------------
-- Menu
---------------------------------------------------------------------------
re.on_draw_ui(function()
    if not imgui.tree_node(NAME) then return end
    local any = false
    local function edit(fn, label, key, ...)
        local changed, v = fn(label, cfg[key], ...)
        if changed then cfg[key] = v; any = true end
    end
    edit(imgui.checkbox, "Enabled", "enabled")
    if last_error then imgui.text("Error: " .. last_error) end

    if imgui.tree_node("What to show") then
        edit(imgui.checkbox, "Seikret lockout", "show_seikret")
        for _, a in ipairs(AILMENTS) do edit(imgui.checkbox, a.label, "show_" .. a.key) end
        edit(imgui.checkbox, "Quest targets only", "only_targets")
        edit(imgui.slider_int, "Max. monsters", "max_monsters", 1, 5)
        imgui.tree_pop()
    end

    if imgui.tree_node("Layout") then
        edit(imgui.checkbox, "Adapt to the fight (rows, layout and size)", "auto_fit")
        edit(imgui.checkbox, "Hide empty bars", "hide_empty")
        edit(imgui.checkbox, "Position next to the timer", "auto_position")
        local old_x, old_y = cfg.x, cfg.y
        edit(imgui.drag_int, "Position X", "x", 1, 0, 7680)
        edit(imgui.drag_int, "Position Y", "y", 1, 0, 4320)
        if cfg.x ~= old_x or cfg.y ~= old_y then cfg.auto_position = false end -- moved by hand
        edit(imgui.drag_float, "Scale", "scale", 0.01, 0.5, 3.0)
        imgui.tree_pop()
    end

    if imgui.tree_node("Mount info") then
        local w = weapon_values(clock())
        imgui.text(w and fmt("Your weapon: %s, %d per jump attack", w[1], w[2]) or "Your weapon: not recognized")
        imgui.text("Needed: 75, then +230 per mount. More in some quests and with more players.")
        imgui.text("Rey Dau, Uth Duna, Nu Udra, Gogmazios, Omega Planetes: 90, then +270.")
        for id = 0, 13 do -- closed by default, one click per weapon
            local v = MOUNT_VALUES[id]
            if imgui.tree_node(v[1]) then
                for part in v[3]:gmatch("[^,]+") do imgui.text((part:gsub("^%s+", ""))) end
                imgui.tree_pop()
            end
        end
        imgui.tree_pop()
    end

    if imgui.tree_node("Help and status") then
        imgui.text("Values and times are not always exact, especially if you are not the host.")
        imgui.text("Jump counts use base values without skills. Normal ground attacks add 0.")
        imgui.text("With 2 or more monsters the list can overlap a DPS meter or the HUD:")
        imgui.text("move it or set Max. monsters to 1.")
        imgui.text(fmt("Version %s   Quest host: %s", VERSION, host.is and "you" or "someone else"))
        imgui.text(fmt("Large monsters: %d   readable: %d", seen.monsters, seen.readable))
        imgui.text(fmt("Matching: %s   Errors: %d", match_mode, errors))
        imgui.tree_pop()
    end
    if any then save_cfg() end
    imgui.tree_pop()
end)

re.on_config_save(save_cfg)
log.info(fmt("[%s] loaded", NAME))
