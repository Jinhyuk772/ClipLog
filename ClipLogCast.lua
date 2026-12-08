




























local I = _G.ClipLogInternal
if type(I) ~= "table" then return end

local floor = math.floor
local C = { stats = { ok = 0, fail = 0, skip = 0, drop = 0, cap = 0 }, how = {}, kinds = {}, n = 0, events = {} }
_G.ClipLogCast = C

local MAX_QUEUE, PER_ENTRY, MAX_PROBES = 24, 6, 1500
local URGENT = { target = true, dialog = true, say = true, apitest = true }


local function plain(v)
	if v == nil then return nil end
	if issecretvalue then
		local ok, s = pcall(issecretvalue, v)
		if not ok or s then return nil end
	end
	return v
end


local function parse(guid)
	guid = plain(guid)
	if type(guid) ~= "string" then return nil end
	local ok, kind, entry = pcall(string.match, guid, "^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
	if not ok or not kind then return nil end
	if kind == "Vehicle" then kind = "Creature" end
	return kind, tonumber(entry)
end
C.parse, C.plain = parse, plain

local function guidOf(unit)
	if not UnitGUID then return nil end
	local ok, g = pcall(UnitGUID, unit)
	return ok and plain(g) or nil
end


local sess, seen, spawns, perEntry, probes
local function fresh()
	if not I.live() then return false end
	local s = I.session()
	if s ~= sess then sess, seen, spawns, perEntry, probes = s, {}, {}, {}, 0 end
	return true
end

local function here(t)
	pcall(function()
		local sub = GetSubZoneText and GetSubZoneText() or nil
		if sub and sub ~= "" then t.sub = sub end
		local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
		local p = map and C_Map.GetPlayerMapPosition(map, "player")
		if p then
			local x, y = p:GetXY()
			t.map, t.x, t.y = map, floor(x * 1000 + 0.5) / 10, floor(y * 1000 + 0.5) / 10
		end
	end)
end



function C.note(kind, entry, how, info)
	info = info or {}
	if not kind or not (entry or info.name) or not fresh() then return nil end

	local key = kind .. ":" .. tostring(entry or ("name:" .. info.name)) .. ":" .. tostring(info.display or 0) .. ":" .. tostring(info.model or 0)
	if seen[key] then return nil end
	seen[key] = true
	local t = { kind = kind, entry = entry, how = how, display = info.display, model = info.model, name = info.name, level = info.level,
		ctype = info.ctype, cls = info.cls, react = info.react, idBy = (not entry) and "name" or nil }
	here(t)
	C.how[how] = (C.how[how] or 0) + 1
	C.kinds[kind] = (C.kinds[kind] or 0) + 1
	C.n = C.n + 1
	return I.log("ACTOR", t)
end

local function unitInfo(unit)
	local t = {}
	local function try(fn) pcall(fn) end
	try(function() t.name = plain(UnitName(unit)) end)
	try(function() local lv = plain(UnitLevel(unit)) if type(lv) == "number" and lv > 0 then t.level = lv end end)
	try(function() t.ctype = plain(UnitCreatureType and UnitCreatureType(unit)) end)
	try(function() local c = plain(UnitClassification and UnitClassification(unit)) if c and c ~= "normal" then t.cls = c end end)
	try(function()
		local can = plain(UnitCanAttack("player", unit))
		if can == false then t.react = "friendly" return end
		if can then
			local r = plain(UnitReaction and UnitReaction(unit, "player"))
			t.react = (r == 4) and "neutral" or "hostile"
		end
	end)
	return t
end



local CFGS = {
	{ x = -80, y = 80, size = 4, alpha = 0 },
	{ x = -200, y = 200, size = 64, alpha = 1 },
	{ x = 0, y = 0, size = 1, alpha = 0, on = true },
}
C.CFGS = CFGS
local WAITS = { 0.05, 0.1, 0.15, 0.3, 0.4 }
local probe, cfg, calibrated, busy, token = nil, nil, false, false, 0
local queue = {}

local function frame()
	if probe then return probe end
	local parent = WorldFrame or UIParent
	probe = CreateFrame("PlayerModel", nil, parent)
	probe.clParent = parent
	pcall(probe.SetFrameStrata, probe, "BACKGROUND")
	C.loadedScript = pcall(probe.SetScript, probe, "OnModelLoaded", function()
		C.loaded = (C.loaded or 0) + 1
		if C.onLoaded then C.onLoaded() end
	end)
	probe:Show()
	return probe
end

local function place(c)
	probe:ClearAllPoints()
	probe:SetSize(c.size, c.size)
	if c.on then probe:SetPoint("BOTTOMLEFT", probe.clParent, "BOTTOMLEFT", 0, 0)
	else probe:SetPoint("TOPLEFT", probe.clParent, "TOPLEFT", c.x, c.y) end
	probe:SetAlpha(c.alpha)
	probe:Show()
end

local function read()
	local fid, disp
	local ok, a = pcall(probe.GetModelFileID, probe)
	a = ok and plain(a) or nil
	if type(a) == "number" and a > 0 then fid = a end
	if probe.GetDisplayInfo then
		local ok2, b = pcall(probe.GetDisplayInfo, probe)
		b = ok2 and plain(b) or nil
		if type(b) == "number" and b > 0 then disp = b end
	end
	return fid, disp
end


local function load(unit, done)
	token = token + 1
	local my, t0, step, finished = token, GetTime(), 0, false
	local function finish(fid, disp)
		if finished or my ~= token then return end
		finished = true
		C.onLoaded = nil
		done(fid, disp, floor((GetTime() - t0) * 1000 + 0.5))
	end
	pcall(probe.ClearModel, probe)
	if not pcall(probe.SetUnit, probe, unit) then return finish(nil) end
	local function try()
		if finished or my ~= token then return end
		local fid, disp = read()
		if fid then return finish(fid, disp) end
		step = step + 1
		if step > #WAITS then return finish(nil) end
		C_Timer.After(WAITS[step], try)
	end
	C.onLoaded = try
	try()
end

local pump
pump = function()
	if busy or not calibrated then return end
	local job = table.remove(queue, 1)
	if not job then return end
	if not cfg then
		pcall(job.cb, nil, nil)
		return pump()
	end

	local same
	if job.guid then same = guidOf(job.unit) == job.guid
	else local ok, n = pcall(UnitName, job.unit) same = ok and plain(n) == job.name end
	if not same then
		C.stats.skip = C.stats.skip + 1
		pcall(job.cb, nil, nil, "skip")
		return pump()
	end
	busy = true
	load(job.unit, function(fid, disp, ms)
		if fid then
			C.stats.ok = C.stats.ok + 1
			C.last = { unit = job.unit, guid = job.guid, fid = fid, disp = disp, ms = ms, how = job.how }
		else
			C.stats.fail = C.stats.fail + 1
		end
		pcall(job.cb, fid, disp)
		busy = false
		if #queue == 0 then pcall(probe.ClearModel, probe) end
		pump()
	end)
end

local function enqueue(unit, guid, how, cb, name)
	local job = { unit = unit, guid = guid, how = how, cb = cb, name = name }
	if URGENT[how] then
		table.insert(queue, 1, job)
	elseif #queue >= MAX_QUEUE then
		C.stats.drop = C.stats.drop + 1
		return false
	else
		queue[#queue + 1] = job
	end
	pump()
	return true
end



local function npcByName(unit)
	local ok, ex = pcall(UnitExists, unit)
	if not ok or not plain(ex) then return nil end
	if UnitIsPlayer then
		local ok2, pl = pcall(UnitIsPlayer, unit)
		pl = ok2 and plain(pl)
		if pl ~= false then return nil end
	end
	if UnitPlayerControlled then
		local ok3, pc = pcall(UnitPlayerControlled, unit)
		pc = ok3 and plain(pc)
		if pc ~= false then return nil end
	end
	local ok4, n = pcall(UnitName, unit)
	n = ok4 and plain(n) or nil
	return type(n) == "string" and n ~= "" and n or nil
end



function C.ask(unit, guid, how, cb)
	if not fresh() then return end
	local kind, entry = parse(guid)
	local name
	if not kind then
		if guid ~= nil then return end
		name = npcByName(unit)
		if not name then return end
		kind, guid = "Creature", nil
		C.byName = (C.byName or 0) + 1
	end
	if kind ~= "Creature" or not (entry or name) then return end
	local ek = entry or ("name:" .. name)
	if not guid then
		if not URGENT[how] and (perEntry[ek] or 0) >= PER_ENTRY then return end
		if probes >= MAX_PROBES then return end
		local info = unitInfo(unit)
		perEntry[ek] = (perEntry[ek] or 0) + 1
		probes = probes + 1
		local mySess = sess
		enqueue(unit, nil, how, function(fid, disp, why)
			if mySess ~= sess then return end
			if cb then pcall(cb, fid, disp) end
			if why == "skip" then return end
			info.model, info.display = fid, disp
			C.note(kind, nil, how, info)
			if C.onResult and fid then pcall(C.onResult, unit, nil, how, nil, name, fid) end
		end, name)
		return
	end
	local known = spawns[guid]
	if type(known) == "table" then
		if cb then pcall(cb, known.fid, known.disp) end
		if C.onResult and known.fid then pcall(C.onResult, unit, guid, how, entry, nil, known.fid) end
		return
	end
	if known == "pending" and not cb then return end
	local urgent, first = URGENT[how], known ~= "pending"
	if first and not urgent and (perEntry[ek] or 0) >= PER_ENTRY then return end
	local info = unitInfo(unit)
	if probes >= MAX_PROBES then
		C.stats.cap = C.stats.cap + 1
		if cb then pcall(cb, nil, nil) end
		return C.note(kind, entry, how, info)
	end

	local function count(d)
		probes = probes + d
		if first then perEntry[ek] = math.max(0, (perEntry[ek] or 0) + d) end
	end
	spawns[guid] = "pending"
	count(1)
	local mySess = sess
	local queued = enqueue(unit, guid, how, function(fid, disp, why)
		if mySess ~= sess then return end
		if cb then pcall(cb, fid, disp) end
		if why == "skip" then
			if spawns[guid] == "pending" then spawns[guid] = nil end
			count(-1)
			if urgent then C.note(kind, entry, how, info) end
			return
		end
		spawns[guid] = (fid or not cfg) and { fid = fid, disp = disp } or nil
		info.model, info.display = fid, disp
		C.note(kind, entry, how, info)
		if C.onResult and fid then pcall(C.onResult, unit, guid, how, entry, info.name, fid) end
	end)
	if not queued then
		spawns[guid] = nil
		count(-1)
	end
end


function C.probe(unit, t, how)
	local guid = guidOf(unit)
	local kind = parse(guid)
	if kind and kind ~= "Creature" then return t end
	C.ask(unit, guid, how or "target", function(fid, disp)
		if type(t) == "table" then
			if fid then t.npcModel = fid end
			if disp then t.display = disp end
		end
	end)
	return t
end



function C.object(guid, how, unit, name)
	local kind, entry = parse(guid)
	if kind and kind ~= "GameObject" then return end
	if not name and unit then
		local ok, n = pcall(UnitName, unit)
		name = ok and plain(n) or nil
	end
	if type(name) ~= "string" or name == "" then name = nil end
	if not entry and not name then return end
	C.note("GameObject", entry, how, { name = name })
	if C.onObject then pcall(C.onObject, entry, name, how) end
end


function C.calibrate()
	if C.calibrating then return end
	C.calibrating, calibrated, cfg = true, false, nil
	frame()
	local i = 0
	local function nextCfg()
		i = i + 1
		local c = CFGS[i]
		if not c then
			calibrated, C.calibrating = true, false
			C.check = { ok = false, tried = #CFGS }
			I.log("PROBE_CHECK", { ok = false, tried = #CFGS })
			return pump()
		end
		place(c)
		load("player", function(fid, _disp, ms)
			if not fid then return nextCfg() end
			cfg, calibrated, C.calibrating = i, true, false
			C.check = { ok = true, cfg = i, fid = fid, ms = ms, tried = i }
			I.log("PROBE_CHECK", { ok = true, cfg = i, tried = i, fid = fid, ms = ms })
			pcall(probe.ClearModel, probe)
			pump()
		end)
	end
	nextCfg()
end



C.diag = { plate = {}, soft = {}, mouse = {}, tip = {} }
local function tally(bucket, raw)
	local d = C.diag[bucket]
	local k
	if raw == nil then k = "nil"
	elseif issecretvalue and select(2, pcall(issecretvalue, raw)) then k = "secret"
	else k = parse(raw) or "other" end
	d[k] = (d[k] or 0) + 1
	d.n = (d.n or 0) + 1
	return k
end
local function rawGuid(unit)
	if not UnitGUID then return nil end
	local ok, g = pcall(UnitGUID, unit)
	return ok and g or nil
end

local H = {}
function H.PLAYER_ENTERING_WORLD()
	if C.started then return end
	C.started = true
	C_Timer.After(3.0, C.calibrate)
end
function H.NAME_PLATE_UNIT_ADDED(unit)
	tally("plate", rawGuid(unit))
	C.ask(unit, guidOf(unit), "plate")
end
function H.UPDATE_MOUSEOVER_UNIT()
	tally("mouse", rawGuid("mouseover"))
	C.ask("mouseover", guidOf("mouseover"), "mouse")
end
function H.PLAYER_TARGET_CHANGED()

	local ok, can = pcall(UnitCanAttack, "player", "target")
	if ok and plain(can) then return end
	C.ask("target", guidOf("target"), "target")
end

function H.PLAYER_SOFT_INTERACT_CHANGED(_old, new)
	C.softSeen = (C.softSeen or 0) + 1
	if new == nil then return end
	local k = tally("soft", new)
	if k == "GameObject" then C.object(new, "soft", "softinteract")
	elseif k == "Creature" then C.ask("softinteract", plain(new), "soft")
	elseif k == "secret" then C.ask("softinteract", nil, "soft") end
end

local ev = CreateFrame("Frame")
for name in pairs(H) do C.events[name] = pcall(ev.RegisterEvent, ev, name) end
ev:SetScript("OnEvent", function(_, event, ...)
	local fn = H[event]
	if fn then
		local ok, err = pcall(fn, ...)
		if not ok then I.warn("ClipLogCast " .. event .. ": " .. tostring(err)) end
	end
end)


pcall(function()
	if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType) then return end
	local ty = Enum.TooltipDataType.Object
	if ty == nil then return end
	TooltipDataProcessor.AddTooltipPostCall(ty, function(_tip, data)
		C.tipSeen = (C.tipSeen or 0) + 1
		pcall(function()
			if type(data) ~= "table" then return end
			if not C.tipKeys then
				local k = {}
				for key in pairs(data) do k[#k + 1] = tostring(key) end
				table.sort(k)
				C.tipKeys = table.concat(k, ",")
				C.tipId = plain(data.id)
			end
			local name
			local line = type(data.lines) == "table" and data.lines[1]
			if type(line) == "table" then name = plain(line.leftText) end
			tally("tip", data.guid)
			C.tipLast = name
			C.object(data.guid, "tip", nil, name)
		end)
	end)
	C.tipApi = true
end)


local SOFT = { "SoftTargetInteract", "SoftTargetIconGameObject", "SoftTargetIconInteract", "SoftTargetTooltipInteract" }
local SOFT_ON = { SoftTargetInteract = "3", SoftTargetIconGameObject = "0", SoftTargetIconInteract = "0", SoftTargetTooltipInteract = "0" }
local function cvar(n)
	local ok, v = pcall(GetCVar, n)
	if ok then return v end
end
local function softLine()
	local c = {}
	for _, n in ipairs(SOFT) do c[#c + 1] = n:gsub("^SoftTarget", "") .. "=" .. tostring(cvar(n) or "MISSING") end
	return table.concat(c, " ")
end

I.slash = I.slash or {}
I.slash.softobj = function(rest)
	local st = I.settings()
	if rest == "on" then
		if cvar("SoftTargetInteract") == nil then return I.print("이 클라이언트엔 SoftTargetInteract 가 없음 — 물체는 툴팁 · 연 물체로만") end
		if not st.softSaved then
			st.softSaved = {}
			for _, n in ipairs(SOFT) do st.softSaved[n] = cvar(n) or false end
		end
		for _, n in ipairs(SOFT) do if cvar(n) ~= nil then pcall(SetCVar, n, SOFT_ON[n]) end end
		I.print("상호작용 대상 켬 — 다가간 물체 번호를 ACTOR how=soft 로 (머리 위 아이콘 · 툴팁 끔). 녹화 화면에 뭐가 보이면 /cliplog softobj off · " .. softLine())
	elseif rest == "off" then
		local saved = st.softSaved
		if type(saved) ~= "table" then return I.print("되돌릴 값 없음 · " .. softLine()) end
		for n, v in pairs(saved) do if v then pcall(SetCVar, n, v) end end
		st.softSaved = nil
		I.print("상호작용 대상 원래대로 · " .. softLine())
	else
		I.print("/cliplog softobj on | off — " .. softLine() .. " · soft 이벤트 " .. tostring(C.softSeen or 0))
	end
end


local function yn(v) return v and "Y" or "N" end
function C.apitest()
	local L = {}
	local ck = C.check or {}
	local m = probe or {}
	L[#L + 1] = ("MODEL check=%s cfg=%s fid=%s ms=%s tried=%s | api PlayerModel=%s GetModelFileID=%s GetDisplayInfo=%s OnModelLoaded=%s loaded=%d issecret=%s | probes ok=%d fail=%d skip=%d drop=%d cap=%d queue=%d"):format(
		C.check and (ck.ok and "ok" or "FAIL") or (C.calibrating and "running" or "not yet"), tostring(ck.cfg), tostring(ck.fid), tostring(ck.ms),
		tostring(ck.tried), yn(probe), yn(m.GetModelFileID), yn(m.GetDisplayInfo), yn(C.loadedScript), C.loaded or 0, yn(issecretvalue),
		C.stats.ok, C.stats.fail, C.stats.skip, C.stats.drop, C.stats.cap, #queue)
	local last = C.last
	L[#L + 1] = last and ("MODEL last %s guid=%s fid=%s disp=%s ms=%s"):format(tostring(last.how), tostring(last.guid), tostring(last.fid),
		tostring(last.disp), tostring(last.ms)) or "MODEL last none (몹 이름표가 뜨거나 대화하면 생김)"
	local h = {}
	for k, v in pairs(C.how) do h[#h + 1] = k .. "=" .. v end
	table.sort(h)
	L[#L + 1] = ("ACTOR n=%d Creature=%d GameObject=%d | %s"):format(C.n, C.kinds.Creature or 0, C.kinds.GameObject or 0, table.concat(h, " "))
	local e = {}
	for k, v in pairs(C.events) do e[#e + 1] = k:gsub("_", ""):sub(1, 14) .. "=" .. yn(v) end
	table.sort(e)
	L[#L + 1] = ("OBJ %s | soft seen=%d | tip api=%s seen=%d keys=%s id=%s last=%s | ev %s"):format(softLine(), C.softSeen or 0, yn(C.tipApi),
		C.tipSeen or 0, tostring(C.tipKeys or "-"), tostring(C.tipId), tostring(C.tipLast), table.concat(e, " "))

	local dl = {}
	for _, b in ipairs({ "plate", "mouse", "soft", "tip" }) do
		local d, parts = C.diag[b], {}
		for k, v in pairs(d) do if k ~= "n" then parts[#parts + 1] = k .. "=" .. v end end
		table.sort(parts)
		dl[#dl + 1] = b .. " " .. (d.n or 0) .. (#parts > 0 and (" (" .. table.concat(parts, " ") .. ")") or "")
	end
	L[#L + 1] = "GUID " .. table.concat(dl, " · ") .. " · byName " .. (C.byName or 0) .. " | plates cvar Enemies=" .. tostring(cvar("nameplateShowEnemies"))
		.. " Friends=" .. tostring(cvar("nameplateShowFriends")) .. " combat=" .. tostring(InCombatLockdown and InCombatLockdown())

	local g = guidOf("target")
	if g and parse(g) == "Creature" and calibrated then
		local name = plain(UnitName("target"))
		C_Timer.After(0, function() enqueue("target", g, "apitest", function(fid, disp)
			local s = ("MODEL+ target %s %s fid=%s disp=%s"):format(tostring(name), tostring(g), tostring(fid), tostring(disp))
			I.print(s)
			local db = _G.ClipLogDB
			if type(db) == "table" and type(db.apitest) == "table" and type(db.apitest.lines) == "table" then
				db.apitest.lines[#db.apitest.lines + 1] = s
			end
		end) end)
	end
	return L
end
