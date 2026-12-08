




























local I = _G.ClipLogInternal
if type(I) ~= "table" then return end

local floor, pi = math.floor, math.pi
local S = { queue = {}, n = 0, shots = 0 }
_G.ClipLogStudio = S

local W_PX, H_PX = 320, 450
local BG = { 1, 0, 1 }


local BODY_YAW = { 0, pi / 4, pi / 2, pi, 3 * pi / 2, 7 * pi / 4 }
local HIGH_YAW = { pi / 4, -pi / 4 }
local READY_ANIM = 26


local FACE_YAW = { 0, 0.35, -0.35 }
local FACE_ZOOM, BODY_DIST = 0.75, 1.2
local HIGH_PITCH = 0.35
local OBJ_PITCH, OBJ_HIGH = 0.12, 0.5
local HOWS = { dialog = true, plate = true }
local MAX_PER_SESSION = 40

local function st() return I.settings() or {} end
local function plain(v)
	local c = _G.ClipLogCast
	if type(c) == "table" and c.plain then return c.plain(v) end
	return v
end
local function inCombat()
	if InCombatLockdown and InCombatLockdown() then return true end
	local ok, v = pcall(UnitAffectingCombat, "player")
	return ok and plain(v) == true
end


local function combatStop()
	return st().studioCombat == false and inCombat()
end


local function uiState()
	if not UIParent then return nil end
	if not UIParent:IsShown() then return "hidden" end
	local a = UIParent.GetEffectiveAlpha and UIParent:GetEffectiveAlpha() or 1
	if a < 0.2 then return "fade" end
	return nil
end
local function cvar(n)
	local ok, v = pcall(GetCVar, n)
	if ok then return v end
end


local function screen()
	local pw, ph = 0, 0
	if GetPhysicalScreenSize then pw, ph = GetPhysicalScreenSize() end
	return pw or 0, ph or 0
end

local function recorded()
	local pw, ph = screen()
	local rw = ph * 16 / 9
	return (pw - rw) / 2, (pw + rw) / 2, pw, ph
end
local function marginOK()
	local l, r, pw = recorded()
	return pw > 0 and (pw - r) >= W_PX + 4
end

local function outside(x, y, w, h)
	local l, r, pw, ph = recorded()
	if y < 0 or y + h > ph or x < 0 or x + w > pw then return false end
	return x >= r or x + w <= l
end

local function rect()
	local p = st().studioRect
	if type(p) == "table" and p.x and p.y and outside(p.x, p.y, W_PX, H_PX) then return p.x, p.y, W_PX, H_PX end
	local _, r, _, ph = recorded()
	local y = math.min(790, ph - H_PX - 4)
	return floor(r + 4 + 0.5), floor(y + 0.5), W_PX, H_PX
end


local holder, model, events
local function k()
	local _, ph = screen()
	local eff = holder and holder:GetEffectiveScale() or 1
	return (ph > 0 and ph or 768) / 768 * eff
end
local function place()
	local x, y, w, h = rect()
	local u = k()
	holder:ClearAllPoints()
	holder:SetSize(w / u, h / u)
	holder:SetPoint("TOPLEFT", holder.clParent, "TOPLEFT", x / u, -y / u)
end
local function build()
	if holder then return end
	local parent = WorldFrame or UIParent
	holder = CreateFrame("Frame", "ClipLogStudioFrame", parent)
	holder.clParent = parent

	pcall(holder.SetFrameStrata, holder, "TOOLTIP")
	pcall(holder.SetFrameLevel, holder, 9000)
	local bg = holder:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(holder)
	bg:SetColorTexture(BG[1], BG[2], BG[3], 1)
	holder.bg = bg
	model = CreateFrame("PlayerModel", nil, holder)
	model:SetAllPoints(holder)
	pcall(model.SetFrameLevel, model, 9001)
	model:Show()
	holder:Hide()

	holder:SetScript("OnUpdate", function(_, elapsed)
		if S.measure then
			local ms = (elapsed or 0) * 1000
			if ms > S.measure.dt then S.measure.dt = ms end
		end
	end)
end

local function modelFid()
	local ok, a = pcall(model.GetModelFileID, model)
	a = ok and plain(a) or nil
	return (type(a) == "number" and a > 0) and a or nil
end

local function view(kind, yaw)
	pcall(model.SetPortraitZoom, model, kind == "face" and FACE_ZOOM or 0)
	pcall(model.SetCamDistanceScale, model, kind == "face" and 1 or (tonumber(st().studioDist) or BODY_DIST))
	pcall(model.SetPosition, model, 0, 0, 0)
	pcall(model.SetFacing, model, yaw)
	pcall(model.SetPitch, model, kind == "high" and (tonumber(st().studioPitch) or HIGH_PITCH) or 0)
end



local scene, actor
local function buildScene()
	if scene then return true end
	local ok = pcall(function()
		scene = CreateFrame("ModelScene", nil, holder)
		scene:SetAllPoints(holder)
		pcall(scene.SetFrameLevel, scene, 9001)
		actor = scene:CreateActor()
	end)
	if not ok or not actor then scene, actor = nil, nil return false end
	local dir = (Enum and Enum.ModelLightType and Enum.ModelLightType.Directional) or LE_MODEL_LIGHT_TYPE_DIRECTIONAL or 1
	pcall(scene.SetLightVisible, scene, true)
	pcall(scene.SetLightType, scene, dir)
	pcall(scene.SetLightAmbientColor, scene, 0.7, 0.7, 0.7)
	pcall(scene.SetLightDiffuseColor, scene, 0.8, 0.8, 0.8)
	pcall(scene.SetCameraFieldOfView, scene, 0.7)
	pcall(scene.SetCameraNearClip, scene, 0.05)
	scene:Hide()
	return true
end
local function vec(v)
	if type(v) ~= "table" then return nil end
	if v.GetXYZ then return v:GetXYZ() end
	return v.x, v.y, v.z
end

local function aimScene(job, pitch)
	local cz, r = job.cz or 0.5, job.r or 1
	pcall(scene.SetCameraOrientationByYawPitchRoll, scene, 0, pitch, 0)
	local ok, fx, fy, fz = pcall(scene.GetCameraForward, scene)
	if ok and fz and fz > 0 then
		pcall(scene.SetCameraOrientationByYawPitchRoll, scene, 0, -pitch, 0)
		ok, fx, fy, fz = pcall(scene.GetCameraForward, scene)
	end
	if not (ok and fx) then fx, fy, fz = 1, 0, 0 end
	local hfov = 2 * math.atan(math.tan(0.35) * W_PX / H_PX)
	local d = r / math.sin(math.min(0.7, hfov) / 2) * 1.05
	pcall(scene.SetCameraPosition, scene, -fx * d, -fy * d, cz - fz * d)
	pcall(scene.SetCameraFarClip, scene, d * 4 + 10)
	pcall(scene.SetLightDirection, scene, fx, fy + 0.3, fz - 0.5)
end
local function sceneLoaded(job)
	if not actor then return false end
	local ok, v = pcall(actor.IsLoaded, actor)
	if ok and v == false then return false end
	local ok2, f = pcall(actor.GetModelFileID, actor)
	f = ok2 and plain(f) or nil
	return f == nil or f == job.fid
end


local snapCb, snapT0, snapTimer = nil, 0, 0
local asOff = {}
local function asDetach()
	local as = _G.ActionStatus
	if type(as) ~= "table" or not as.UnregisterEvent then return end
	for _, e in ipairs({ "SCREENSHOT_SUCCEEDED", "SCREENSHOT_FAILED" }) do
		local was = as.IsEventRegistered and select(2, pcall(as.IsEventRegistered, as, e))
		if was ~= false then
			pcall(as.UnregisterEvent, as, e)
			asOff[e] = true
		end
	end
end
local function asAttach()
	local as = _G.ActionStatus
	for e in pairs(asOff) do
		if as and as.RegisterEvent then pcall(as.RegisterEvent, as, e) end
		asOff[e] = nil
	end
end
local function snapDone(ok)
	local cb = snapCb
	if not cb then return end
	snapCb = nil
	local ms = floor((GetTime() - snapT0) * 1000 + 0.5)

	C_Timer.After(0.2, function()
		asAttach()
		local m = S.measure or { dt = 0 }
		S.measure = nil
		cb(ok, ms, floor(m.dt + 0.5))
	end)
end
local function snap(cb)
	if not Screenshot then return cb(false, 0, 0) end
	snapCb, snapT0 = cb, GetTime()
	S.measure = { dt = 0 }
	asDetach()
	snapTimer = snapTimer + 1
	local my = snapTimer
	C_Timer.After(3.0, function() if my == snapTimer and snapCb then snapDone(false) end end)
	if not pcall(Screenshot) then snapDone(false) end
end


local busy, current = false, nil
local pump

local function finish(job, ok, why)
	current = nil
	if holder then holder:Hide() end
	pcall(model.SetPaused, model, false)
	pcall(model.ClearModel, model)
	if scene then
		pcall(scene.SetPaused, scene, false)
		pcall(actor.ClearModel, actor)
		scene:Hide()
	end
	if model then model:Show() end
	local x, y, w, h = rect()
	local pw, ph = screen()
	local okFmt = cvar("screenshotFormat")
	local rec = { id = job.id, ok = ok, why = why, kind = job.kind or "Creature", entry = job.entry, name = job.name, model = job.fid, how = job.how,
		shots = job.shots, box = job.box, hostile = job.hostile,
		rect = { x = x, y = y, w = w, h = h }, screen = pw .. "x" .. ph, bg = "ff00ff", fmt = okFmt, quality = cvar("screenshotQuality"), pose = job.frozen,
		dur = floor((GetTime() - job.t0) * 100 + 0.5) / 100 }
	I.log("STUDIO", rec)
	S.last = rec
	if ok and job.key then
		local d = I.db()
		if type(d) == "table" then
			d.studioDone = d.studioDone or {}
			d.studioDone[job.key] = { t = I.now(), shots = #job.shots }
		end
	end
	S.inQueue[job.key or ""] = nil
	busy = false
	if job.cb then pcall(job.cb, rec) end
	C_Timer.After(0.5, pump)
end

local function sameUnit(job)
	if job.unit == "player" then return true end
	if job.guid then
		local ok, g = pcall(UnitGUID, job.unit)
		return ok and plain(g) == job.guid
	end
	local ok, n = pcall(UnitName, job.unit)
	return ok and plain(n) == job.name
end


local function shoot(job, plan, apply, alive)
	local step = 0
	local function nextShot()
		if current ~= job then return end
		if combatStop() then return finish(job, false, "combat") end
		step = step + 1
		local p = plan[step]
		if not p then return finish(job, true, "done") end
		if not alive() then return finish(job, false, "lost") end
		local prev = plan[step - 1]
		apply(p)
		local settle = (prev and (prev.view ~= p.view or prev.anim ~= p.anim)) and 0.6 or 0.12
		C_Timer.After(settle, function()
			if current ~= job then return end
			local base = (GetFramerate and GetFramerate() or 0)
			base = base > 0 and floor(1000 / base + 0.5) or nil
			snap(function(ok, ms, dt)
				if current ~= job then return end
				if not ok then return finish(job, false, "screenshot") end
				S.shots = S.shots + 1
				local okV, vis = pcall(holder.IsVisible, holder)
				job.shots[#job.shots + 1] = { i = step, view = p.view, yaw = floor(p.yaw * 100 + 0.5) / 100, pitch = p.pitch, anim = p.anim,
					t = I.now(), ms = ms, dt = dt, base = base, ui = uiState(), vis = okV and vis or nil, fight = inCombat() or nil }
				local gap = tonumber(st().studioGap) or 1.05
				C_Timer.After(math.max(0.2, gap - 0.2), nextShot)
			end)
		end)
	end
	nextShot()
end



local function freeze(job, anim)
	local ok = pcall(model.FreezeAnimation, model, anim or 0, 0, 0)
	if not ok then pcall(model.SetPaused, model, true) end
	job.frozen = job.frozen or (ok and "freeze" or "paused")
end

local function runCreature(job)
	if not sameUnit(job) then return finish(job, false, "gone") end
	if scene then scene:Hide() end
	model:Show()
	place()
	view("body", 0)
	pcall(model.ClearModel, model)
	holder:Show()
	if not pcall(model.SetUnit, model, job.unit) then return finish(job, false, "load") end
	I.log("STUDIO_START", { id = job.id, kind = "Creature", entry = job.entry, name = job.name, model = job.fid, how = job.how })
	local plan = {}
	for _, y in ipairs(BODY_YAW) do plan[#plan + 1] = { view = "body", yaw = y } end
	for _, y in ipairs(HIGH_YAW) do plan[#plan + 1] = { view = "high", yaw = y, pitch = tonumber(st().studioPitch) or HIGH_PITCH } end
	if job.hostile then plan[#plan + 1] = { view = "fight", yaw = pi / 4, anim = READY_ANIM } end
	for _, y in ipairs(FACE_YAW) do plan[#plan + 1] = { view = "face", yaw = y } end
	local function apply(p)
		view(p.view == "fight" and "body" or p.view, p.yaw)
		freeze(job, p.anim)
	end
	local tries = 0
	local function waitLoad()
		if current ~= job then return end
		if modelFid() then
			freeze(job, 0)
			return C_Timer.After(0.15, function() shoot(job, plan, apply, modelFid) end)
		end
		tries = tries + 1
		if tries > 15 then return finish(job, false, "load") end
		C_Timer.After(0.1, waitLoad)
	end
	waitLoad()
end

local function runObject(job)
	if not buildScene() then return finish(job, false, "scene") end
	model:Hide()
	place()
	scene:Show()
	holder:Show()
	pcall(actor.ClearModel, actor)
	pcall(actor.SetUseCenterForOrigin, actor, true, true, false)
	pcall(actor.SetPosition, actor, 0, 0, 0)
	pcall(actor.SetYaw, actor, 0)
	if not pcall(actor.SetModelByFileID, actor, job.fid) then return finish(job, false, "load") end
	I.log("STUDIO_START", { id = job.id, kind = "GameObject", entry = job.entry, name = job.name, model = job.fid, how = job.how })
	local plan = {}
	for _, y in ipairs(BODY_YAW) do plan[#plan + 1] = { view = "body", yaw = y, pitch = OBJ_PITCH } end
	for _, y in ipairs(HIGH_YAW) do plan[#plan + 1] = { view = "high", yaw = y, pitch = OBJ_HIGH } end
	local function apply(p)
		pcall(actor.SetYaw, actor, p.yaw)
		aimScene(job, p.pitch)
	end
	local tries = 0
	local function waitLoad()
		if current ~= job then return end
		local ok, v = pcall(actor.IsLoaded, actor)
		if (ok and v) or tries > 15 then
			pcall(function()
				local lo, hi = actor:GetActiveBoundingBox()
				local x1, y1, z1 = vec(lo)
				local x2, y2, z2 = vec(hi)
				if x1 and x2 then
					job.cz = (z1 + z2) / 2
					job.r = math.max(0.2, math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2 + (z2 - z1) ^ 2) / 2)
					job.box = "loaded"
				end
			end)
			job.box = job.box or "table"
			pcall(scene.SetPaused, scene, true)
			job.frozen = "paused"
			return C_Timer.After(0.15, function() shoot(job, plan, apply, function() return sceneLoaded(job) end) end)
		end
		tries = tries + 1
		C_Timer.After(0.1, waitLoad)
	end
	waitLoad()
end

local function run(job)
	busy, current = true, job
	job.t0, job.shots = GetTime(), {}
	S.n = S.n + 1
	job.id = job.id or (floor(I.now()) .. "-" .. S.n)
	build()
	if job.kind == "GameObject" then return runObject(job) end
	return runCreature(job)
end

S.inQueue = {}
pump = function()
	if busy then return end
	if combatStop() then return end
	while #S.queue > 0 do
		local job = table.remove(S.queue, 1)
		if job.force or job.kind == "GameObject" or sameUnit(job) then return run(job) end
		S.inQueue[job.key or ""] = nil
	end
end







local function studioOn()
	return st().studio == true
end
function S.offer(unit, guid, how, entry, name, fid)
	if not (HOWS[how] and fid) then return end
	if not studioOn() or not marginOK() then return end
	if not I.live() then return end
	if not name then
		local ok, n = pcall(UnitName, unit)
		name = ok and plain(n) or nil
	end
	if not (entry or name) then return end
	local key = tostring(entry or ("name:" .. name)) .. ":" .. fid
	local d = I.db()
	if type(d) == "table" and type(d.studioDone) == "table" and d.studioDone[key] then return end
	if S.inQueue[key] then return end
	local sess = I.session()
	if sess then
		sess.studioN = (sess.studioN or 0)
		if sess.studioN >= (tonumber(st().studioMax) or MAX_PER_SESSION) then return end
		sess.studioN = sess.studioN + 1
	end
	S.inQueue[key] = true
	local okA, can = pcall(UnitCanAttack, "player", unit)
	local job = { unit = unit, guid = guid, how = how, entry = entry, name = name, fid = fid, key = key, hostile = okA and plain(can) == true or nil }
	if how == "dialog" then table.insert(S.queue, 1, job) else S.queue[#S.queue + 1] = job end
	pump()
end



local byName
local function objTable()
	local t = _G.ClipLogObjects
	if type(t) ~= "table" then return {}, {} end
	if not byName then
		byName = {}
		for e, r in pairs(t) do if type(r) == "table" and r[1] and not byName[r[1]] then byName[r[1]] = e end end
	end
	return t, byName
end
S.objMiss = {}
local function objJob(entry, name, how)
	local t, bn = objTable()
	local e = entry and t[entry] and entry or (type(name) == "string" and bn[name:lower()]) or nil
	local r = e and t[e]
	if not r then
		local k = tostring(name or entry)
		if not S.objMiss[k] then
			S.objMiss[k] = true S.objMissN = (S.objMissN or 0) + 1 S.objMissLast = k

			local rec = { why = "unknown", kind = "GameObject", entry = entry, name = name, how = how }
			pcall(function()
				local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
				local p = map and C_Map.GetPlayerMapPosition(map, "player")
				if p then
					local x, y = p:GetXY()
					rec.map, rec.x, rec.y = map, math.floor(x * 1000 + 0.5) / 10, math.floor(y * 1000 + 0.5) / 10
				end
				local sub = GetSubZoneText and GetSubZoneText() or nil
				if sub and sub ~= "" then rec.sub = sub end
			end)
			if I.live and I.live() then I.log("STUDIO", rec) end
		end
		return nil
	end
	return { kind = "GameObject", entry = e, name = r[1], fid = r[2], how = how, key = "obj:" .. r[2], cz = r[6], r = r[7], why = r[8] }
end
function S.offerObject(entry, name, how)
	if not studioOn() or not marginOK() or not I.live() then return end
	local job = objJob(entry, name, how)
	if not job then return end
	local d = I.db()
	if type(d) == "table" and type(d.studioDone) == "table" and d.studioDone[job.key] then return end
	if S.inQueue[job.key] then return end
	local sess = I.session()
	if sess then
		sess.studioN = sess.studioN or 0
		local cap = tonumber(st().studioMax) or MAX_PER_SESSION
		if sess.studioN >= cap then return end
		if job.why == "town" and sess.studioN >= cap / 2 then return end
		sess.studioN = sess.studioN + 1
	end
	S.inQueue[job.key] = true
	S.queue[#S.queue + 1] = job
	pump()
end


events = CreateFrame("Frame")
for _, e in ipairs({ "SCREENSHOT_SUCCEEDED", "SCREENSHOT_FAILED", "PLAYER_REGEN_ENABLED" }) do pcall(events.RegisterEvent, events, e) end
events:SetScript("OnEvent", function(_, e)
	if e == "SCREENSHOT_SUCCEEDED" then snapDone(true)
	elseif e == "SCREENSHOT_FAILED" then snapDone(false)
	elseif e == "PLAYER_REGEN_ENABLED" then C_Timer.After(1.0, pump) end
end)

do
	local c = _G.ClipLogCast
	if type(c) == "table" then c.onResult, c.onObject = S.offer, S.offerObject end
end


local function status()
	local x, y, w, h = rect()
	local d = I.db()
	local done = 0
	if type(d) == "table" and type(d.studioDone) == "table" then for _ in pairs(d.studioDone) do done = done + 1 end end
	local l = S.last
	local t = objTable()
	local nObj = 0
	for _ in pairs(t) do nObj = nObj + 1 end
	return ("studio %s · margin %s · rect %d,%d %dx%d · queue %d · done %d · shots %d · objects %d (miss %d%s) · gap %.2f · fmt %s q %s%s"):format(
		studioOn() and "on" or "off", marginOK() and "ok" or "NONE(16:9)", x, y, w, h, #S.queue, done, S.shots, nObj,
		S.objMissN or 0, S.objMissLast and (" " .. S.objMissLast) or "",
		tonumber(st().studioGap) or 1.05, tostring(cvar("screenshotFormat")), tostring(cvar("screenshotQuality")),
		l and (" | last " .. tostring(l.name) .. " " .. tostring(l.why) .. " " .. #(l.shots or {}) .. "장") or "")
end
S.status = status

local moving = false
I.slash = I.slash or {}
I.slash.studio = function(rest)
	rest = rest or ""
	local cmd, a, b = rest:match("^(%S*)%s*(%S*)%s*(%S*)")
	if cmd == "on" or cmd == "off" then
		st().studio = (cmd == "on")
		return I.print("여백 사진관 " .. cmd .. (marginOK() and "" or " — 이 화면엔 여백이 없어 안 씀(16:9)"))
	elseif cmd == "gap" then
		st().studioGap = math.max(0.3, tonumber(a) or 1.05)
		return I.print(("찍는 간격 %.2f초"):format(st().studioGap))
	elseif cmd == "combat" then
		st().studioCombat = (a ~= "off")
		return I.print("전투 중 촬영 " .. (st().studioCombat and "켬 (기본)" or "끔 — 전투 중엔 시작 안 하고 찍다가 전투면 그만둠"))
	elseif cmd == "pitch" then
		st().studioPitch = tonumber(a) or HIGH_PITCH
		return I.print(("몹 · NPC 내려다본 장 기울기 %.2f (반대로 보이면 부호를 바꿈)"):format(st().studioPitch))
	elseif cmd == "obj" then
		if not marginOK() then return I.print("여백 없음(16:9) — 안 찍음") end
		if busy then return I.print("지금 찍는 중") end
		local q = rest:match("^%S+%s+(.+)$") or ""
		local job = objJob(tonumber(q), q, "test")
		if not job then return I.print("표에 없는 물체: " .. q .. " (tools/build_cliplog_objects.py)") end
		job.key, job.force = nil, true
		job.cb = function(rec)
			I.print(("사진관 물체 시험 %s — %s · %d장 · 크기 %s"):format(tostring(rec.name), tostring(rec.why), #(rec.shots or {}), tostring(rec.box)))
		end
		table.insert(S.queue, 1, job)
		I.print("사진관 물체 시험: " .. job.name .. " (모델 " .. job.fid .. ")")
		return pump()
	elseif cmd == "reset" then
		local d = I.db()
		if type(d) == "table" then d.studioDone = {} end
		return I.print("찍은 목록 비움 — 다시 만나면 또 찍음")
	elseif cmd == "pos" then
		build()
		if a ~= "" and b ~= "" then
			local x, y = tonumber(a), tonumber(b)
			if not (x and y) or not outside(x, y, W_PX, H_PX) then return I.print("그 자리는 녹화 안(가운데 16:9)에 걸리거나 화면 밖 — 안 바꿈. " .. status()) end
			st().studioRect = { x = floor(x), y = floor(y) }
			return I.print("자리 저장 · " .. status())
		end
		if not moving then
			if busy then return I.print("지금 찍는 중 — 끝나고 다시") end
			moving = true
			place()
			holder:EnableMouse(true)
			holder:SetMovable(true)
			holder:RegisterForDrag("LeftButton")
			holder:SetScript("OnDragStart", holder.StartMoving)
			holder:SetScript("OnDragStop", holder.StopMovingOrSizing)
			holder:Show()
			return I.print("자홍 창을 끌어서 옮긴 뒤 /cliplog studio pos 다시 — 녹화 밖(여백)이어야 저장됨")
		end
		moving = false
		holder:StopMovingOrSizing()
		holder:EnableMouse(false)
		local u = k()
		local _, ph = screen()
		local x, top = (holder:GetLeft() or 0) * u, ph - (holder:GetTop() or 0) * u
		holder:Hide()
		if not outside(x, top, W_PX, H_PX) then
			place()
			return I.print("녹화 안(가운데 16:9)에 걸려서 저장 안 함 — 다시 /cliplog studio pos")
		end
		st().studioRect = { x = floor(x + 0.5), y = floor(top + 0.5) }
		place()
		return I.print("자리 저장 · " .. status())
	elseif cmd == "test" then
		if not marginOK() then return I.print("여백 없음(16:9) — 안 찍음") end
		if busy then return I.print("지금 찍는 중") end
		if combatStop() then return I.print("전투 중엔 안 찍음 (/cliplog studio combat on)") end
		local unit = (UnitExists("target") and not UnitIsUnit("target", "player")) and "target" or "player"
		local ok, g = pcall(UnitGUID, unit)
		local job = { unit = unit, guid = ok and plain(g) or nil, how = "test", name = plain(UnitName(unit)), force = true }
		job.cb = function(rec)
			local worst, maxms = 0, 0
			for _, s in ipairs(rec.shots or {}) do
				if (s.dt or 0) > worst then worst = s.dt end
				if (s.ms or 0) > maxms then maxms = s.ms end
			end
			I.print(("사진관 시험 %s — %s · %d장 · 가장 긴 프레임 %dms · 찍기 최대 %dms · 파일 Screenshots/ (%s q%s)"):format(tostring(rec.name),
				tostring(rec.why), #(rec.shots or {}), worst, maxms, tostring(rec.fmt), tostring(rec.quality)))
		end
		table.insert(S.queue, 1, job)
		I.print("사진관 시험: " .. tostring(job.name) .. " — 오른쪽 여백에 자홍 창이 뜨고 약 12초 찍음")
		return pump()
	end
	I.print(status())
end

function S.apitest()
	return "STUDIO " .. status() .. " | ActionStatus=" .. tostring(_G.ActionStatus ~= nil) .. " Screenshot=" .. tostring(Screenshot ~= nil)
end
