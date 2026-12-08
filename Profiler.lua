-- !ErrorLog: the stutter profiler (/lag). Each addon's CPU comes from the game:
-- C_AddOnProfiler is always on (### C_AddOnProfiler.GetAddOnMetric). While the
-- player turns the profiler on, it also saves every frame over 100 ms with what
-- ran in it, the garbage collections, the handlers that make the most memory
-- and every call over 5 ms. Its hooks go in at load, so switching reloads the UI.
local ME, EL = ...
local db = EL.db

local HITCH, SLOW, KEEP_HITCHES, KEEP_SLOW = 100, 5, 40, 200
-- Frames walked per tick: the first pass fast, then slowly (a full pass at 100 a
-- tick cost 34 ms/s at 100 fps in play, 2026-11-30: four GetScript per frame).
local WALK_FIRST, WALK_AFTER = 100, 10
local TICK = "frame tick"
-- Enum.AddOnProfilerMetric by number (the doc's table): 0 session average,
-- 1 the last 60 ticks, 4 peak, 9 ticks of 100 ms or more.
local SESSION, RECENT, PEAK, OVER100 = 0, 1, 4, 9
local Metric, AppMetric = C_AddOnProfiler.GetAddOnMetric, C_AddOnProfiler.GetApplicationMetric
local clock = debugprofilestop
local active = db.profile
EL.profiling = active

local names = {} -- every addon's folder, the names C_AddOnProfiler takes
for i = 1, GetNumAddOns() do names[i] = (GetAddOnInfo(i)) end

-- The game's own counts since it started (a /reload keeps them); Blizzard's are 0.
local function GameCounts()
    local list = {}
    for _, name in ipairs(names) do
        local peak = Metric(name, PEAK)
        if peak > 0 then
            list[#list + 1] = { name = name, avg = Metric(name, SESSION), peak = peak, over = Metric(name, OVER100) }
        end
    end
    table.sort(list, function(a, b) return a.peak > b.peak end)
    return list
end

local driver = CreateFrame("Frame")
local cpu, made, madeBy = {}, {}, {} -- per addon ms, per addon KB, per handler KB, since start or /lag clear
-- The game counts a timer for the addon that made it (### C_AddOnProfiler.GetAddOnMetric):
-- our wrapper calls the real C_Timer, so every timer's time is moved from us to its owner.
local moved = {}
local coverage = { frames = 0, scripts = 0, hooks = 0, timers = 0 }
local startedAt, ticks, quietUntil = GetTime(), 0, 0
local runs, freedAll, inHitch = 0, 0, 0
local nSlow = 0
for _ in pairs(db.slow) do nSlow = nSlow + 1 end

-- One stack, because a script can run inside another: each call is charged only
-- its own part; the time and memory of the calls inside it go to their owners.
local depth = 0
local tAt, kAt, tIn, kIn, who, keyAt, evAt, tokAt, gcAt = {}, {}, {}, {}, {}, {}, {}, {}, {}
-- This frame: addon time, per owner, the pauses, the events, a collection.
local lua, used, calls, worst, worstMs, touched, nTouched = 0, {}, {}, {}, {}, {}, 0
local gapMs, gapFrom, gapTo, lastEnd, lastWhat = 0, nil, nil, clock(), TICK
local evGapMs, evFrom, evTo, lastEv, lastEvWhat = 0, nil, nil, lastEnd, TICK
local evCount, evNames, nEv, lastEvent, lastArg = {}, {}, 0
local freed, gcIn = 0, nil
local frameStart, fires = lastEnd, select(2, GetEventCPUUsage())
local lastK, lastThr = gcinfo()
local run -- the stutter saved last tick, so back-to-back slow frames are one run
-- The Settings page shown in this frame and in the open top-level call
-- (Settings.CategoryChanged, ClassicAPI Settings/Blizzard_SettingsPanel.lua:753),
-- with ", first time" at its first showing since the UI loaded. A slash command
-- that opened a page cost 109 and 137 ms in play and nothing said which page
-- (2026-12-08): its stutter and its slow call name it now.
local pageNow, pageIn, shownPages = nil, nil, {}

-- A garbage collection sets a new threshold (Lua 5.0 gcinfo). One seen here ran
-- in the own code of the call at depth d (0: outside any timed call), and the
-- memory counts of every open call are lost.
local function Memory(d)
    local k, thr = gcinfo()
    if thr ~= lastThr then
        lastThr, runs = thr, runs + 1
        if lastK > k then freed = freed + lastK - k end
        gcIn = who[d] or gcIn
        for i = 1, d do gcAt[i] = true end
    end
    lastK = k
    return k
end

local function Slow(owner, key, ms, ev, gc)
    local s = db.slow[key]
    if not s then
        if nSlow >= KEEP_SLOW then return end
        nSlow = nSlow + 1
        s = { addon = owner, label = string.sub(key, #owner + 2), count = 0, worst = 0, total = 0 }
        db.slow[key] = s
    end
    s.count, s.total = s.count + 1, s.total + ms
    s.last = date("%H:%M:%S")
    if ms > s.worst then s.worst, s.event, s.gc = ms, ev, gc end
end

local function Enter(owner, key, ev, tok)
    local t = clock()
    local k = Memory(depth)
    if depth == 0 then
        pageIn = nil
        if t - lastEnd > gapMs then gapMs, gapFrom, gapTo = t - lastEnd, lastWhat, key end
        if ev then
            if t - lastEv > evGapMs then evGapMs, evFrom, evTo = t - lastEv, lastEvWhat, ev end
            -- One event reaches its frames one after another: a new fire when it differs.
            if ev ~= lastEvent or arg1 ~= lastArg then
                lastEvent, lastArg = ev, arg1
                if not evCount[ev] then nEv = nEv + 1; evNames[nEv] = ev; evCount[ev] = 0 end
                evCount[ev] = evCount[ev] + 1
            end
        end
    end
    depth = depth + 1
    local d = depth
    who[d], keyAt[d], evAt[d], tokAt[d], gcAt[d], tIn[d], kIn[d], kAt[d] = owner, key, ev, tok, nil, 0, 0, k
    tAt[d] = clock()
end

local function Leave(tok)
    local d = depth
    if d == 0 or tokAt[d] ~= tok then return end -- its Enter was skipped, or reset at a tick
    local t = clock()
    local k = Memory(d)
    depth = d - 1
    local spent, grown = t - tAt[d], k - kAt[d]
    local ms, kb, owner, key = spent - tIn[d], grown - kIn[d], who[d], keyAt[d]
    if d > 1 then tIn[d - 1], kIn[d - 1] = tIn[d - 1] + spent, kIn[d - 1] + grown end
    if not gcAt[d] and kb > 0 then
        made[owner] = (made[owner] or 0) + kb
        madeBy[key] = (madeBy[key] or 0) + kb
    end
    lua = lua + ms
    if not used[owner] then
        nTouched = nTouched + 1
        touched[nTouched], used[owner], calls[owner], worstMs[owner] = owner, 0, 0, -1
    end
    used[owner], calls[owner] = used[owner] + ms, calls[owner] + 1
    if d == 1 and pageIn then key = key .. ", page " .. pageIn end
    if ms > worstMs[owner] then worstMs[owner], worst[owner] = ms, key end
    if ms > SLOW then Slow(owner, key, ms, evAt[d], gcAt[d]) end
    if d == 1 then
        lastEnd, lastWhat = clock(), key
        if evAt[d] then lastEv, lastEvWhat = lastEnd, evAt[d] end
    end
end

-- The owner: the addon that made the function (### _classicapi_GcTagOf), the
-- game's own code, or a /run line. A function made while one of our timed calls
-- runs carries our tag (seen in play 2026-12-06: Mail's and AutoPVP's timers, set
-- in their events, were named !ErrorLog), so for ours the file decides: the line
-- that set the timer or hook, or where the frame was made.
local function Owner(fn, path)
    local tag = _classicapi_GcTagOf(fn)
    if tag == ME and path then
        local folder = string.match(path, "AddOns\\([^\\]+)\\")
        if folder then
            tag = string.sub(folder, 1, 9) ~= "Blizzard_" and folder or nil
        elseif string.find(path, "^Interface\\FrameXML\\") then
            tag = nil
        end
    end
    if not tag then return "FrameXML" end
    return string.sub(tag, 1, 2) == "0x" and "script" or tag
end
local function Short(path) return path and string.match(path, "([^\\/]+:%d+)$") or path end

-- Every frame script: a hook on its intrinsic precall and postcall
-- (### Script binding types), so no handler is replaced and GetScript and
-- SetScript behave as before. Owner and name are read again only when the
-- handler changes. OnClick and OnSizeChanged too: a window opened by a click,
-- and the layout its frames do when they first get a size, ran in no timed
-- script, so the report showed only a pause (the Settings window: 113 and 122 ms
-- between the Game Menu closing and the window's OnShow, 2026-12-08). A frame type
-- without the script is skipped: GetScript would raise an error for it
-- (### frame:HookScript, "Doesn't have a ... script").
local SCRIPTS = { "OnEvent", "OnUpdate", "OnShow", "OnHide", "OnClick", "OnSizeChanged" }
local hooked = setmetatable({}, { __mode = "k" }) -- frame -> { script = true }
local function HookFrame(frame)
    local done = hooked[frame]
    for _, script in ipairs(SCRIPTS) do
        if not (done and done[script]) and frame:HasScript(script) and frame:GetScript(script) then
            if not done then done = {}; hooked[frame] = done end
            done[script] = true
            local src = frame:GetSourceLocation()
            local place = (Short(src) or frame:GetDebugName() or "?") .. " " .. script
            local isEvent, fn, owner, key = script == "OnEvent"
            local pre -- also the token that pairs the postcall with its own precall
            pre = function()
                local h = frame:GetScript(script)
                if not h then return end -- only intrinsic parts are left: nothing to time
                if h ~= fn then fn, owner = h, Owner(h, src); key = owner .. " " .. place end
                Enter(owner, key, isEvent and event or nil, pre)
            end
            frame:HookScript(script, pre, LE_SCRIPT_BINDING_TYPE_INTRINSIC_PRECALL)
            frame:HookScript(script, function() Leave(pre) end, LE_SCRIPT_BINDING_TYPE_INTRINSIC_POSTCALL)
            coverage.scripts = coverage.scripts + 1
        end
    end
end

-- GAP: no event says when a frame gets a script (C_FrameEvents.OnScriptSet), so
-- the frames are walked round and round; a handler set after login is timed
-- once the walk reaches it (within about 10 seconds after the first pass).
local cursor, seen, walk = nil, 0, WALK_FIRST
local function Walk()
    for _ = 1, walk do
        cursor = EnumerateFrames(cursor)
        if not cursor then
            if seen > coverage.frames then coverage.frames = seen end
            seen, walk = 0, WALK_AFTER
            return
        end
        seen = seen + 1
        if cursor ~= driver then pcall(HookFrame, cursor) end -- one odd frame stops no other
    end
end

-- Timers and hooksecurefunc hooks: one timed wrapper per callback, named by the
-- line that set it. securecall sends its error on (### securecall) and lets the
-- wrapper close its call. What the wrapping costs is not charged to the caller.
-- A timer's callback gets one argument at most, so its wrapper takes one: a
-- function that reads its ... makes a table per call (KNOWN_PATTERNS KP-58).
-- A container (### C_FunctionContainers.CreateCallback) gets a container of ours,
-- made once, that invokes it; once it is cancelled, ours is too.
local wrapped = setmetatable({}, { __mode = "k" })
local function Container(fn)
    local kind = type(fn)
    if kind ~= "table" and kind ~= "userdata" then return false end
    local ok, cancelled = pcall(function() return fn.IsCancelled end)
    return ok and cancelled ~= nil
end
local function Timed(fn, what, kind)
    local w = wrapped[fn]
    if w then return w end
    local box = type(fn) ~= "function"
    if box and (kind ~= "timers" or not Container(fn)) then return fn end
    local t, k = clock(), gcinfo()
    local at = string.match(debugstack(3, 1, 0) or "", "^(.-:%d+):")
    local owner = Owner(fn, at)
    local key = owner .. " " .. (Short(at) or "?") .. " " .. what
    if kind == "hooks" then
        w = function(...)
            Enter(owner, key, nil, fn)
            securecall(fn, ...)
            Leave(fn)
        end
    else
        local function Run(a)
            local top, t0 = depth == 0, clock()
            Enter(owner, key, nil, fn)
            if box then securecall(fn.Invoke, fn, a and fn) else securecall(fn, a) end
            Leave(fn)
            if top then moved[owner] = (moved[owner] or 0) + clock() - t0 end
        end
        w = Run
        if box then
            local own
            own = C_FunctionContainers.CreateCallback(function(a)
                if not fn:IsCancelled() then Run(a) end
                if fn:IsCancelled() then wrapped[fn] = nil; own:Cancel() end
            end)
            w = own
        end
    end
    wrapped[fn] = w
    coverage[kind] = coverage[kind] + 1
    if depth > 0 then tIn[depth], kIn[depth] = tIn[depth] + clock() - t, kIn[depth] + gcinfo() - k end
    return w
end

local function Group()
    if GetNumRaidMembers() > 0 then return "raid" end
    return GetNumPartyMembers() > 0 and "party" or "solo"
end

local function Hitch(ms, fired)
    local h = { time = date("%H:%M:%S"), frames = 1, zone = GetRealZoneText() or "?", group = Group(),
        combat = UnitAffectingCombat("player") and true or nil, ms = ms, lua = lua, heap = lastK / 1024,
        gc = freed > 0 and freed / 1024 or nil, gcIn = freed > 0 and gcIn or nil, fires = fired,
        gap = gapMs, gapFrom = gapFrom, gapTo = gapTo, evGap = evGapMs, evFrom = evFrom, evTo = evTo,
        page = pageNow }
    table.sort(touched, function(a, b) return used[a] > used[b] end)
    local top = {}
    for i = 1, math.min(3, nTouched) do
        local o = touched[i]
        top[i] = string.format("%s %.1f ms over %d calls (worst %s)", o, used[o], calls[o], string.sub(worst[o], #o + 2))
    end
    h.top = table.concat(top, "; ")
    local list = {}
    for i = 1, nEv do list[i] = evNames[i] end
    table.sort(list, function(a, b) return evCount[a] > evCount[b] end)
    for i = 1, math.min(12, #list) do list[i] = list[i] .. " x" .. evCount[list[i]] end
    for i = #list, 13, -1 do list[i] = nil end
    h.events = list[1] and table.concat(list, ", ") or nil
    if evFrom == TICK and evTo == TICK then h.evGap, h.evFrom, h.evTo = nil, nil, nil end -- no event ran
    if freed > 0 then inHitch = inHitch + 1 end
    if run and run.zone == h.zone then -- the frame before was slow too: one run
        run.frames, run.until_, run.lua = run.frames + 1, h.time, run.lua + lua
        if lua > run.maxLua then run.maxLua = lua end
        run.page = run.page or h.page
        if ms > run.ms then
            for _, key in ipairs({ "ms", "group", "combat", "heap", "gc", "gcIn", "fires", "gap", "gapFrom",
                "gapTo", "evGap", "evFrom", "evTo", "top", "events" }) do run[key] = h[key] end
        end
        return
    end
    h.maxLua = lua
    table.insert(db.hitches, 1, h)
    if #db.hitches > KEEP_HITCHES then table.remove(db.hitches) end
    run = h
end

-- Once a frame, while on: the frame's length between two ticks (not the
-- engine's elapsed), then a fresh frame.
local function Tick()
    local t = clock()
    Memory(0)
    local ms, now = t - frameStart, GetTime()
    local _, total = GetEventCPUUsage() -- the count rises with CPU profiling off too
    ticks = ticks + 1
    if ticks % 60 == 0 then -- each addon's last 60 ticks (### C_AddOnProfiler.GetAddOnMetric)
        for _, name in ipairs(names) do
            local avg = Metric(name, RECENT)
            if avg > 0 then cpu[name] = (cpu[name] or 0) + avg * 60 end
        end
        for owner, spent in pairs(moved) do
            if spent > 0 then
                cpu[owner], cpu[ME], moved[owner] = (cpu[owner] or 0) + spent, (cpu[ME] or 0) - spent, 0
            end
        end
    end
    if t - lastEnd > gapMs then gapMs, gapFrom, gapTo = t - lastEnd, lastWhat, TICK end
    if t - lastEv > evGapMs then evGapMs, evFrom, evTo = t - lastEv, lastEvWhat, TICK end
    local slow = ms >= HITCH and now >= quietUntil
    if slow then Hitch(ms, total - fires) end
    if not slow then run = nil end
    freedAll = freedAll + freed
    for i = 1, nTouched do used[touched[i]], touched[i] = nil, nil end
    for i = 1, nEv do evCount[evNames[i]], evNames[i] = nil, nil end
    depth, lua, nTouched, nEv, freed, gcIn, lastEvent, lastArg, fires = 0, 0, 0, 0, 0, nil, nil, nil, total
    gapMs, gapFrom, gapTo, evGapMs, evFrom, evTo, pageNow = 0, nil, nil, 0, nil, nil, nil
    Walk()
    frameStart = t
    lastEnd, lastWhat, lastEv, lastEvWhat = clock(), TICK, clock(), TICK
end

local function Sorted(tbl, seconds, n)
    local list = {}
    for k, v in pairs(tbl) do list[#list + 1] = { k, v / seconds } end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    for i = #list, n + 1, -1 do list[i] = nil end
    return list
end

-- At logout and /reload, before the client writes the file (PLAYER_LOGOUT).
local function Snapshot()
    db.addons = {}
    for _, a in ipairs(GameCounts()) do db.addons[a.name] = { avg = a.avg, peak = a.peak, over100 = a.over } end
    db.game = { avg = AppMetric(SESSION), peak = AppMetric(PEAK), over100 = AppMetric(OVER100) }
    if not active then return end
    local seconds = math.max(GetTime() - startedAt, 1)
    db.seconds, db.cpu, db.garbage, db.garbageBy, db.coverage = seconds, {}, {}, {}, coverage
    for _, e in ipairs(Sorted(cpu, seconds, 1000)) do db.cpu[e[1]] = e[2] end
    for _, e in ipairs(Sorted(made, seconds, 1000)) do db.garbage[e[1]] = e[2] end
    for _, e in ipairs(Sorted(madeBy, seconds, 15)) do db.garbageBy[e[1]] = e[2] end
end

function EL.ClearStutters()
    db.hitches, db.slow, nSlow, run = {}, {}, 0, nil
    db.seconds, db.cpu, db.garbage, db.garbageBy, db.coverage = nil, nil, nil, nil, nil
    cpu, made, madeBy, moved = {}, {}, {}, {}
    runs, freedAll, inHitch, startedAt = 0, 0, 0, GetTime()
end

function EL.Report()
    local out = {}
    local function add(fmt, ...) out[#out + 1] = select("#", ...) > 0 and string.format(fmt, ...) or fmt end
    local seconds = math.max(GetTime() - startedAt, 1)
    add("STUTTERS (frames over %d ms, newest first)", HITCH)
    if not db.hitches[1] then add("  none saved") end
    for _, h in ipairs(db.hitches) do
        local where = h.zone .. ", " .. h.group .. (h.combat and ", in combat" or "")
        if h.frames > 1 then
            add("%s-%s  %s  %d slow frames, worst %d ms (addons %.1f ms, at most %.1f)", h.time, h.until_, where,
                h.frames, h.ms, h.lua, h.maxLua or h.lua)
        else
            add("%s  %s  frame %d ms, addons %.1f ms", h.time, where, h.ms, h.lua)
        end
        if h.gc then add("    garbage collection: %.1f MB freed (Lua %.0f MB)%s", h.gc, h.heap,
            h.gcIn and (", inside " .. h.gcIn) or "") end
        if h.top ~= "" then add("    " .. h.top) end
        if h.page then add("    Settings page shown: " .. h.page) end
        if h.events then add("    events (%d fired): %s", h.fires or 0, h.events) end
        if h.gapFrom then add("    longest pause, no script running: %d ms, after %s, before %s", h.gap, h.gapFrom, h.gapTo) end
        if h.evFrom then add("    longest pause between events: %d ms, after %s, before %s", h.evGap, h.evFrom, h.evTo) end
    end
    if active then
        add("")
        add("LUA MEMORY since /reload or /lag clear")
        add("  now %.1f MB; %d garbage collections (%.0f MB freed), %d in a stutter", lastK / 1024, runs,
            freedAll / 1024, inHitch)
        add("  New memory per second, by addon (the most makes collections come sooner):")
        for _, e in ipairs(Sorted(made, seconds, 10)) do add("%8.1f KB/s  %s", e[2], e[1]) end
        add("  By handler:")
        for _, e in ipairs(Sorted(madeBy, seconds, 15)) do add("%8.2f KB/s  %s", e[2], e[1]) end
        add("")
        add("SLOWEST CALLS (one call over %d ms)", SLOW)
        local slow = {}
        for _, s in pairs(db.slow) do slow[#slow + 1] = s end
        table.sort(slow, function(a, b) return a.worst > b.worst end)
        if not slow[1] then add("  none yet") end
        for i = 1, math.min(25, #slow) do
            local s = slow[i]
            add("%6.1f ms worst, x%d  %s %s%s%s", s.worst, s.count, s.addon, s.label,
                s.event and (" (" .. s.event .. ")") or "", s.gc and ", held a garbage collection" or "")
        end
        add("")
        add("CPU PER ADDON since /reload or /lag clear (%d s; the game's count, the profiler adds a little to each)", seconds)
        for _, e in ipairs(Sorted(cpu, seconds, 1000)) do add("%8.2f ms/s  %s", e[2], e[1]) end
    end
    add("")
    add("SINCE THE GAME STARTED (the game's own count; a /reload keeps it)")
    add("  every frame: %.1f ms on average, longest %d ms, %d of 100 ms or more", AppMetric(SESSION),
        AppMetric(PEAK), AppMetric(OVER100))
    add("  addons: longest frame, ms per frame on average, frames of 100 ms or more")
    for _, a in ipairs(GameCounts()) do add("%8.1f ms  %6.2f ms  %4d  %s", a.peak, a.avg, a.over, a.name) end
    local sub = active and string.format("%d stutters saved. Timed: %d scripts in %d frames, %d timers, %d hooks.",
        #db.hitches, coverage.scripts, coverage.frames, coverage.timers, coverage.hooks)
        or "The stutter profiler is off: /lag on starts it (the UI reloads)."
    return "Stutter report", sub, table.concat(out, "\n")
end

driver:RegisterEvent("PLAYER_LOGOUT")
driver:SetScript("OnEvent", function()
    if event == "PLAYER_LOGOUT" then Snapshot() else quietUntil = GetTime() + 5 end -- a loading screen
end)

if active then
    -- Before every addon but ClassicAPI loads (the ! in the folder name). The
    -- global hooksecurefunc is replaced on purpose, while profiling only.
    local After, NewTimer, NewTicker, Hook = C_Timer.After, C_Timer.NewTimer, C_Timer.NewTicker, hooksecurefunc
    C_Timer.After = function(s, fn) return After(s, Timed(fn, "timer", "timers")) end
    -- A container given is the one returned (### C_Timer.NewTimer, "The returned container").
    C_Timer.NewTimer = function(s, fn)
        local made = NewTimer(s, Timed(fn, "timer", "timers"))
        if type(fn) == "function" then return made end
        return fn
    end
    C_Timer.NewTicker = function(s, fn, n)
        local made = NewTicker(s, Timed(fn, "timer", "timers"), n)
        if type(fn) == "function" then return made end
        return fn
    end
    hooksecurefunc = function(a, b, c)
        if c then return Hook(a, b, Timed(c, "hook " .. tostring(b), "hooks")) end
        return Hook(a, Timed(b, "hook " .. tostring(a), "hooks"))
    end
    EventRegistry:RegisterCallback("Settings.CategoryChanged", function(_, category)
        local name = category:GetQualifiedName()
        if not shownPages[category] then shownPages[category] = true; name = name .. ", first time" end
        pageNow = name
        if depth > 0 then pageIn = name end
    end, driver)
    driver:RegisterEvent("PLAYER_ENTERING_WORLD")
    driver:SetScript("OnUpdate", Tick) -- vanillaforge-ignore: countdown-text-per-frame (the profiler's frame clock, only while /lag is on)
    EL.Print("|cffffa526the stutter profiler is on|r: /lag for the report, /lag off to stop it.")
end

SLASH_ERRORLOGLAG1 = "/lag"
SlashCmdList.ERRORLOGLAG = function(text)
    text = string.lower(text or "")
    if text == "on" or text == "off" then
        if (text == "on") == active then EL.Print("the stutter profiler is already " .. text .. ".") return end
        db.profile = text == "on"
        ReloadUI()
    elseif text == "clear" then
        EL.ClearStutters()
        EL.Print("stutter data cleared.")
        if EL.Refresh then EL.Refresh() end
    else
        EL.OpenStutters()
    end
end
