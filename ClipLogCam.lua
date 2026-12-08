
























local I = _G.ClipLogInternal
if type(I) ~= "table" then return end

local floor, abs, pi = math.floor, math.abs, math.pi
local CC = { hooks = {}, fired = {} }
_G.ClipLogCam = CC

local function S() return I.settings() or {} end
local function r1(x) return x and floor(x * 10 + 0.5) / 10 or nil end
local function now() return I.now() end


local camN, camSess = 0, nil
local function camLog(e, data)
	if not I.live() then return nil end
	local sess = I.session()
	if sess ~= camSess then camSess, camN = sess, 0 end
	local st = S()
	if (st.camLog == false and e ~= "MOUSE") or (st.mouseLog == false and e == "MOUSE") then return nil end
	if camN >= (st.maxCamPerSession or 6000) then
		sess.camDropped = (sess.camDropped or 0) + 1
		return nil
	end
	camN = camN + 1
	sess.camN = camN
	return I.log(e, data)
end

local function by()
	local ok, who = pcall(function()
		local d = _G.FilmGuideFight
		if type(d) == "table" and type(d.busy) == "function" and d.busy() then return "fightcam" end
		local f = _G.FilmGuideCam
		if type(f) == "table" then
			if type(f.active) == "function" then
				if f.active() then return "filmguide" end
			elseif type(f.anyRunning) == "function" and f.anyRunning() then return "filmguide" end
		end
		return _G.ClipLog_CamBy
	end)
	return (ok and who) or "user"
end

local function cvarNum(name, default)
	local ok, v = pcall(GetCVar, name)
	return (ok and tonumber(v)) or default
end


local WINDOW, ZOOM_CHANGE, TURN_CHANGE, DRAG_CHANGE = 2.5, 4.0, 45, 0.5
CC.WINDOW, CC.ZOOM_CHANGE, CC.TURN_CHANGE, CC.DRAG_CHANGE = WINDOW, ZOOM_CHANGE, TURN_CHANGE, DRAG_CHANGE
local recent, lastChange = {}, -100

local function noteChange(kind, v, t)
	t = t or now()
	recent[#recent + 1] = { t = t, k = kind, v = v }
	local keep = {}
	for _, x in ipairs(recent) do if t - x.t <= WINDOW then keep[#keep + 1] = x end end
	recent = keep
	local dz, deg = 0, 0
	for _, x in ipairs(recent) do
		if x.k == "zoom" then dz = dz + (x.v or 0) elseif x.k == "turn" then deg = deg + abs(x.v or 0) end
	end
	local why
	if kind == "flip" or kind == "view" or kind == "drag" then why = kind
	elseif abs(dz) >= ZOOM_CHANGE then why = "zoom"
	elseif deg >= TURN_CHANGE then why = "turn" end
	if not why or t - lastChange < WINDOW then return end
	lastChange = t
	recent = {}
	camLog("CAM_CHANGE", { why = why, dz = (dz ~= 0) and r1(dz) or nil, deg = (deg > 0) and r1(deg) or nil, by = by() })
end
CC.noteChange = noteChange



local Z = { stable = nil, last = nil, moving = false, steps = 0, lastHook = -100 }
local ZOOM_START, ZOOM_SETTLE = 0.5, 0.4


local function mouseOnWorld()
	local wf = _G.WorldFrame
	local ok, f
	if type(GetMouseFoci) == "function" then
		ok, f = pcall(function() local t = GetMouseFoci() return t and t[1] end)
	elseif type(GetMouseFocus) == "function" then
		ok, f = pcall(GetMouseFocus)
	else
		return nil
	end
	if not ok then return nil end
	return f == nil or f == wf
end
CC.mouseOnWorld = mouseOnWorld

local function zoomWho()
	local who = by()
	if who ~= "user" then return who end
	if Z.steps > 0 then return "user" end
	local onTaxi = UnitOnTaxi and select(2, pcall(UnitOnTaxi, "player")) == true
	if not onTaxi and mouseOnWorld() then CC.fired.wheelGuess = (CC.fired.wheelGuess or 0) + 1 return "wheel" end
	return "auto"
end

local function zoomTick(t)
	local ok, z = pcall(GetCameraZoom)
	z = ok and tonumber(z) or nil
	if not z then return end
	if not Z.stable then Z.stable, Z.last = z, z return end
	if not Z.moving then
		if abs(z - Z.stable) >= ZOOM_START then
			Z.moving, Z.from, Z.t0, Z.lastMove = true, Z.stable, t - 0.1, t
			Z.by = zoomWho()
		elseif t - Z.lastHook > 1.0 then
			Z.steps = 0
		end
	else
		if abs(z - Z.last) > 0.05 then Z.lastMove = t end
		if t - Z.lastMove >= ZOOM_SETTLE then
			local dz, dur = z - Z.from, Z.lastMove - Z.t0
			if abs(dz) >= ZOOM_START then
				if Z.by == "wheel" and Z.steps > 0 then Z.by = "user" end
				camLog("CAM_ZOOM", { from = r1(Z.from), to = r1(z), dur = r1(dur), steps = Z.steps > 0 and Z.steps or nil, by = Z.by })
				if dur <= 3.0 then noteChange("zoom", dz, t) end
			end
			Z.stable, Z.moving, Z.steps = z, false, 0
		end
	end
	Z.last = z
end

local function onZoomCall()
	Z.steps = Z.steps + 1
	Z.lastHook = now()
	CC.fired.zoom = (CC.fired.zoom or 0) + 1
end


local AXIS = { Left = "yaw", Right = "yaw", Up = "pitch", Down = "pitch" }
local T = {}
local FAST_TURN = 18

local function turnStart(dir, speed)
	CC.fired.turn = (CC.fired.turn or 0) + 1
	if T[dir] then return end
	T[dir] = { t0 = now(), speed = tonumber(speed) or 1, by = by() }
end

local function turnStop(dir)
	local s = T[dir]
	if not s then return end
	T[dir] = nil
	local t = now()
	local dur = t - s.t0
	local base = AXIS[dir] == "yaw" and cvarNum("cameraYawMoveSpeed", 180) or cvarNum("cameraPitchMoveSpeed", 90)
	local deg = s.speed * base * dur
	camLog("CAM_TURN", { dir = dir:lower(), dur = r1(dur), deg = r1(deg), speed = s.speed, by = s.by })
	if dur > 0 and deg / dur >= FAST_TURN then noteChange("turn", deg, t) end
end

local M = { on = false }
local function facing()
	if not GetPlayerFacing then return nil end
	local ok, f = pcall(GetPlayerFacing)
	return ok and tonumber(f) or nil
end
local function btnDown(b)
	if not IsMouseButtonDown then return false end
	local ok, v = pcall(IsMouseButtonDown, b)
	return ok and v and true or false
end

local function mouseTick(t)
	if not IsMouselooking then return end
	local ok, ml = pcall(IsMouselooking)
	ml = ok and ml and true or false
	if ml and not M.on then
		M.on, M.t0, M.turned = true, t, 0
		M.btn = btnDown("RightButton") and "R" or (btnDown("LeftButton") and "L" or nil)
		M.last = facing()
		M.by = by()
	elseif ml then
		if not M.btn then M.btn = btnDown("RightButton") and "R" or (btnDown("LeftButton") and "L" or nil) end
		local f = facing()
		if f and M.last then
			local d = ((f - M.last + pi) % (2 * pi)) - pi
			M.turned = M.turned + d
			if abs(d) > 0.001 then noteChange("turn", d * 180 / pi, t) end
		end
		M.last = f
	elseif M.on then
		M.on = false
		local dur = t - M.t0
		if dur >= 0.15 then
			local deg = (M.btn ~= "L" and M.turned ~= 0) and r1(M.turned * 180 / pi) or nil
			camLog("CAM_TURN", { dir = "mouse", btn = M.btn, dur = r1(dur), deg = deg, by = M.by })
			if M.btn == "L" and dur >= DRAG_CHANGE then noteChange("drag", nil, t) end
		end
	end
end


local down = {}
local BTN = { LeftButton = "L", RightButton = "R", MiddleButton = "M", Button4 = "4", Button5 = "5" }
local function mouseDown(_, b)
	CC.fired.mouse = (CC.fired.mouse or 0) + 1
	down[b or "?"] = now()
end
local function mouseUp(_, b)
	local t0 = down[b or "?"]
	down[b or "?"] = nil
	local dur = t0 and (now() - t0) or nil
	camLog("MOUSE", { btn = BTN[b] or tostring(b), dur = r1(dur) })
end



local function mouseState(wf)
	local m = wf.IsMouseEnabled and select(2, pcall(wf.IsMouseEnabled, wf))
	local w = wf.IsMouseWheelEnabled and select(2, pcall(wf.IsMouseWheelEnabled, wf))
	local c = wf.IsMouseClickEnabled and select(2, pcall(wf.IsMouseClickEnabled, wf))
	return m, w, c
end
local function hookClicks(wf)
	local m0, w0, c0 = mouseState(wf)
	CC.hooks.WorldFrameDown = pcall(wf.HookScript, wf, "OnMouseDown", mouseDown)
	CC.hooks.WorldFrameUp = pcall(wf.HookScript, wf, "OnMouseUp", mouseUp)
	local m1, w1, c1 = mouseState(wf)
	CC.worldMouse = ("mouse=%s wheel=%s click=%s"):format(tostring(m1), tostring(w1), tostring(c1))
	local changed = false
	if m1 ~= m0 and m0 ~= nil and wf.EnableMouse then pcall(wf.EnableMouse, wf, m0) changed = true end
	if w1 ~= w0 and w0 ~= nil and wf.EnableMouseWheel then pcall(wf.EnableMouseWheel, wf, w0) changed = true end
	if c1 ~= c0 and c0 ~= nil and wf.SetMouseClickEnabled then pcall(wf.SetMouseClickEnabled, wf, c0) changed = true end
	if changed then
		CC.hooks.WorldFrameRestored = true
		CC.clickPoll = true
	end
end


local pollDown = {}
local function clickPollTick(t)
	if not CC.clickPoll or not IsMouseButtonDown then return end
	for name, short in pairs(BTN) do
		local d = btnDown(name)
		if d and not pollDown[name] then
			if mouseOnWorld() ~= false then pollDown[name] = t end
		elseif not d and pollDown[name] then
			camLog("MOUSE", { btn = short, dur = r1(t - pollDown[name]), poll = true })
			pollDown[name] = nil
		end
	end
end


local CH = { hidden = nil, t0 = nil }

local function charState(hidden, who, shot)
	hidden = hidden and true or false
	if CH.hidden == hidden then return false end
	local was = CH.hidden
	CH.hidden = hidden
	if not I.live() then return true end
	if hidden then
		CH.t0 = now()
		I.log("CHAR_HIDE", { on = true, by = who, shot = shot })
	elseif was ~= nil then
		I.log("CHAR_SHOW", { on = false, by = who, dur = CH.t0 and r1(now() - CH.t0) or nil })
	end
	return true
end
CC.charState = charState
function CC.charHidden() return CH.hidden == true end


function ClipLog_CharHide(hidden, who, shot)
	if hidden == nil then hidden = not CH.hidden end
	hidden = hidden and true or false
	local v = hidden and "0" or "1"
	CC.selfSet = true
	if ConsoleExec then pcall(ConsoleExec, "showPlayer " .. v) end
	if SetCVar then pcall(SetCVar, "showPlayer", v) end
	CC.selfSet = false
	charState(hidden, who or "cliplog", shot)
	return hidden
end

local function onConsole(cmd)
	CC.fired.console = (CC.fired.console or 0) + 1
	if CC.selfSet then return end
	local v = type(cmd) == "string" and cmd:lower():match("^%s*showplayer%s+(%d)")
	if v then charState(v == "0", _G.ClipLog_CharBy or "console") end
end
local noteCall
local function onSetCVar(name, value)
	if noteCall and type(name) == "string" and (name:find("^camera") or name:find("^test_camera")) then noteCall("SetCVar:" .. name) end
	if CC.selfSet then return end
	if type(name) == "string" and name:lower() == "showplayer" then
		charState(tostring(value) == "0", _G.ClipLog_CharBy or "cvar")
	end
end


local R = { lastUser = -100, byFn = {}, zh = {}, fh = {}, keyTurn = false, keyTurnAt = -100, zAt = -100, fAt = -100, turnAt = {},
	dc = nil, dcPrev = nil, dcAt = -100 }
CC.R = R
local RESET_ZOOM, RESET_DEG, RESET_WIN, USER_GAP = 2.0, 30, 0.5, 0.3
CC.RESET_ZOOM, CC.RESET_DEG = RESET_ZOOM, RESET_DEG


local function callerName()
	if type(debugstack) ~= "function" then return nil end
	local ok, st = pcall(debugstack, 2, 12, 0)
	if not ok or type(st) ~= "string" then return nil end
	for line in st:gmatch("[^\n]+") do
		local a, rest = line:match("[Aa][Dd][Dd][Oo][Nn][Ss][/\\]([^/\\]+)[/\\]([^:\"%]]*)")
		if a and a ~= "ClipLog" then
			if rest:find("LibCamera") then return a .. "/LibCamera" end
			if a == "FilmGuide" then return "FilmGuide/" .. (rest:match("([^/\\]+)%.lua") or "?") end
			if a:find("^Blizzard_") then return "Blizzard" end
			return a
		end
	end
	return nil
end
CC.callerName = callerName


noteCall = function(fn)
	local t = now()
	local prev = R.byFn[fn]
	local src
	if prev and t - prev.t < 0.2 then
		prev.t = t
		src = prev.src
	else
		src = callerName() or "user"
		R.byFn[fn] = { t = t, src = src }
	end
	if src == "user" then R.lastUser = t else R.last = { src = src, fn = fn, t = t } end
	return src
end
CC.noteCall = noteCall

local function dcState()
	local d = _G.DynamicCam
	if type(d) ~= "table" then return nil, nil end
	local id = d.currentSituationID
	local name
	pcall(function() name = id and d.db.profile.situations[id].name end)
	return id, name
end

local function remember(entry)
	CC.resets = CC.resets or {}
	table.insert(CC.resets, entry)
	while #CC.resets > 10 do table.remove(CC.resets, 1) end
	local db = _G.ClipLogDB
	if type(db) == "table" then
		db.camResets = db.camResets or {}
		table.insert(db.camResets, entry)
		while #db.camResets > 10 do table.remove(db.camResets, 1) end
	end
end

local function userRecent(t, gap)
	gap = gap or USER_GAP
	if t - R.lastUser <= gap or M.on or R.keyTurn or t - R.keyTurnAt <= gap then return true end
	for _, t0 in pairs(down) do if t0 and t - t0 <= 5 then return true end end
	return false
end


local function pickSrc(t)
	local who = by()
	if who ~= "user" then return "FilmGuide/" .. who, true end
	if R.last and t - R.last.t <= 1.0 then return R.last.src, (R.last.src:find("^FilmGuide") ~= nil) end
	if t - R.dcAt <= 3.0 then return "DynamicCam:" .. tostring(R.dcName or R.dc), false end
	return nil, false
end

local function logReset(kind, t, data)
	local src, ours = pickSrc(t)
	local onWorld = mouseOnWorld()
	if not src then
		if onWorld ~= false then return end
		src = "unknown"
	end
	data.kind, data.src, data.ours = kind, src, ours or nil
	if R.last and t - R.last.t <= 1.0 then data.fn, data.ago = R.last.fn, r1(t - R.last.t) end
	local id, name = dcState()
	data.dc = name or id
	if t - R.dcAt <= 3.0 then data.dc_prev, data.dc_ago = R.dcPrevName or R.dcPrev, r1(t - R.dcAt) end
	if onWorld and src:find("LibCamera") and not data.dc_ago then data.wheel = true end
	camLog("CAM_RESET", data)
	local e = { t = t, kind = kind, src = src, from = data.from, to = data.to, deg = data.deg, fn = data.fn, dc = data.dc, dc_prev = data.dc_prev }
	if type(date) == "function" then pcall(function() e.clock = date("%H:%M:%S") end) end
	remember(e)
end
CC.logReset = logReset

local function hist(h, t, v)
	h[#h + 1] = { t = t, v = v }
	while h[1] and t - h[1].t > RESET_WIN + 0.15 do table.remove(h, 1) end
	return h[1]
end

local function resetTick(t)

	local id, name = dcState()
	if id ~= R.dc then
		if R.dc ~= nil or id ~= nil then
			R.dcPrev, R.dcPrevName = R.dc, R.dcName
			if R.dc ~= nil then camLog("CAM_DC", { from = R.dcName or R.dc, to = name or id }) end
			R.dcAt = (R.dc ~= nil) and t or R.dcAt
		end
		R.dc, R.dcName = id, name
	end

	local okZ, z = pcall(GetCameraZoom)
	z = okZ and tonumber(z) or nil
	if z then
		local first = hist(R.zh, t, z)
		if first and abs(z - first.v) >= RESET_ZOOM and t - R.zAt > 1.5 and not userRecent(t, USER_GAP + RESET_WIN) then
			R.zAt = t
			logReset("zoom", t, { from = r1(first.v), to = r1(z) })
		end
	end

	local f = facing()
	local onTaxi = UnitOnTaxi and select(2, pcall(UnitOnTaxi, "player")) == true
	if f and not onTaxi then
		local first = hist(R.fh, t, f)
		if first then
			local d = abs(((f - first.v + pi) % (2 * pi)) - pi) * 180 / pi
			if d >= RESET_DEG and t - R.fAt > 1.5 and not userRecent(t, USER_GAP + RESET_WIN) then
				R.fAt = t
				logReset("facing", t, { deg = r1(d) })
			end
		end
	else
		R.fh = {}
	end
end


local function onTurnCall(fn)
	local src = noteCall(fn)
	if src == "user" or not I.live() then return end
	local t = now()
	if (R.turnAt[src] or -100) > t - 1.0 then return end
	R.turnAt[src] = t
	local cam = _G.FilmGuideCam
	if src == "FilmGuide/CamBar" and type(cam) == "table" and cam.lastPress and t - cam.lastPress < 0.5 then return end
	if userRecent(t) then return end
	logReset("turn", t, { fnc = fn })
end

I.slash = I.slash or {}
I.slash.camreset = function()
	local list = CC.resets
	if (not list or #list == 0) and type(_G.ClipLogDB) == "table" then list = _G.ClipLogDB.camResets end
	if not list or #list == 0 then return I.print("CAM_RESET 없음 — 카메라가 저절로 바뀐 적 없음 (이번 접속 · 저장된 것)") end
	I.print(("CAM_RESET 마지막 %d개 (src = 바꾼 쪽 · dc = DynamicCam 상황):"):format(#list))
	for _, e in ipairs(list) do
		local what = e.kind == "zoom" and ("%s→%s야드"):format(tostring(e.from), tostring(e.to)) or (e.deg and ("%s°"):format(tostring(e.deg)) or "")
		I.print(("%s %s %s · src %s%s%s"):format(tostring(e.clock or ""), tostring(e.kind), what, tostring(e.src),
			e.fn and (" (" .. e.fn .. ")") or "", e.dc and (" · dc " .. tostring(e.dc_prev and (e.dc_prev .. "→") or "") .. tostring(e.dc)) or ""))
	end
end


local function hook(name, fn)
	if type(_G[name]) ~= "function" or not hooksecurefunc then CC.hooks[name] = false return false end
	local ok = pcall(hooksecurefunc, name, fn)
	CC.hooks[name] = ok
	return ok
end

local hooked = false
local zoomFns = {}
local function zoomHook(name)
	if hook(name, function() noteCall(name) onZoomCall() end) then zoomFns[name] = _G[name] end
end
local function installHooks()
	if hooked then return end
	hooked = true
	zoomHook("CameraZoomIn")
	zoomHook("CameraZoomOut")
	for dir in pairs(AXIS) do
		hook("MoveView" .. dir .. "Start", function(speed) turnStart(dir, speed) onTurnCall("MoveView" .. dir .. "Start") end)
		hook("MoveView" .. dir .. "Stop", function() turnStop(dir) end)
	end

	hook("MoveViewInStart", function() noteCall("MoveViewInStart") end)
	hook("MoveViewOutStart", function() noteCall("MoveViewOutStart") end)
	hook("FlipCameraYaw", function(deg)
		CC.fired.flip = (CC.fired.flip or 0) + 1
		camLog("CAM_TURN", { dir = "flip", deg = tonumber(deg), dur = 0, by = by() })
		noteChange("flip", tonumber(deg), now())
		onTurnCall("FlipCameraYaw")
	end)
	hook("SetView", function(view)
		camLog("CAM_TURN", { dir = "view", view = tonumber(view), dur = 0, by = by() })
		noteChange("view", nil, now())
		onTurnCall("SetView")
	end)
	hook("ResetView", function() onTurnCall("ResetView") end)

	for _, n in ipairs({ "TurnLeftStart", "TurnRightStart" }) do hook(n, function() R.keyTurn = true end) end
	for _, n in ipairs({ "TurnLeftStop", "TurnRightStop" }) do hook(n, function() R.keyTurn = false R.keyTurnAt = now() end) end
	hook("ConsoleExec", onConsole)
	hook("SetCVar", onSetCVar)
	if C_CVar and type(C_CVar.SetCVar) == "function" and hooksecurefunc then
		CC.hooks["C_CVar.SetCVar"] = pcall(hooksecurefunc, C_CVar, "SetCVar", onSetCVar)
	end
	CC.installClicks()
end


local function rehookZoom()
	for name, fn in pairs(zoomFns) do
		if type(_G[name]) == "function" and _G[name] ~= fn then
			CC.fired.rehook = (CC.fired.rehook or 0) + 1
			zoomHook(name)
		end
	end
end
CC.rehookZoom = rehookZoom


local clicksHooked = false
function CC.installClicks()
	if clicksHooked or S().mouseLog == false then return end
	local wf = _G.WorldFrame
	if not (wf and wf.HookScript) then CC.clickPoll = true return end
	clicksHooked = true
	hookClicks(wf)
end


local sessSeen = nil
local charPollAt = 0
local function newSession()
	sessSeen = I.session()
	recent, lastChange = {}, -100
	if CH.hidden then
		CH.t0 = now()
		I.log("CHAR_HIDE", { on = true, by = "carry" })
	end
end

local function tick()
	if I.live() then
		installHooks()
		if I.session() ~= sessSeen then newSession() end
		local t = now()
		pcall(zoomTick, t)
		pcall(mouseTick, t)
		pcall(clickPollTick, t)
		pcall(resetTick, t)
		if t >= charPollAt then
			pcall(rehookZoom)
			charPollAt = t + 1.0
			local ok, v = pcall(GetCVar, "showPlayer")
			if ok and (v == "0" or v == "1") then charState(v == "0", _G.ClipLog_CharBy or "poll") end
		end
	end
	C_Timer.After(0.1, tick)
end
C_Timer.After(1.0, tick)


I.slash.hide = function() ClipLog_CharHide(true, "slash") I.print("캐릭터 숨김 (CHAR_HIDE)") end
I.slash.show = function() ClipLog_CharHide(false, "slash") I.print("캐릭터 보임 (CHAR_SHOW)") end
I.slash.char = function()
	local h = ClipLog_CharHide(nil, "slash")
	I.print(h and "캐릭터 숨김 (CHAR_HIDE)" or "캐릭터 보임 (CHAR_SHOW)")
end
I.slash.cam = function(rest)
	S().camLog = (rest ~= "off")
	I.print("camera log " .. (S().camLog and "on" or "off") .. " (CAM_ZOOM · CAM_TURN · CAM_CHANGE · CAM_RESET · CAM_DC)")
end
I.slash.mouse = function(rest)
	S().mouseLog = (rest ~= "off")
	if S().mouseLog and hooked then CC.installClicks() end
	I.print("mouse click log " .. (S().mouseLog and "on" or "off") .. " (MOUSE)" .. (CC.clickPoll and " · poll" or "")
		.. (S().mouseLog and "" or " — 이미 건 훅은 /reload 뒤에 빠짐"))
end

I.status = function()
	local sess = I.session()
	local hk = 0
	for _, v in pairs(CC.hooks) do if v then hk = hk + 1 end end
	I.print(("camera log %s · mouse %s · cam events %d%s · hooks %d · char %s"):format(S().camLog == false and "off" or "on",
		S().mouseLog == false and "off" or "on", sess and sess.camN or 0, (sess and sess.camDropped) and ("  dropped " .. sess.camDropped) or "", hk,
		CH.hidden == nil and "?" or (CH.hidden and "hidden" or "shown")))
end

local CVARS = { "test_cameraOverShoulder", "test_cameraDynamicPitch", "test_cameraDynamicPitchBaseFovPad", "test_cameraDynamicPitchBaseFovPadFlying",
	"test_cameraDynamicPitchBaseFovPadDownScale", "test_cameraHeadMovementStrength", "test_cameraTargetFocusInteractEnable",
	"test_cameraTargetFocusEnemyEnable", "cameraDistanceMaxZoomFactor", "cameraYawMoveSpeed", "cameraPitchMoveSpeed", "cameraSmoothStyle",
	"cameraZoomSpeed", "showPlayer" }
local FUNCS = { "GetCameraZoom", "CameraZoomIn", "CameraZoomOut", "IsMouselooking", "IsMouseButtonDown", "GetPlayerFacing", "MoveViewLeftStart",
	"MoveViewUpStart", "FlipCameraYaw", "SetView", "ConsoleExec", "GetCVarDefault", "GetPhysicalScreenSize", "hooksecurefunc", "GetMouseFoci", "GetMouseFocus" }
CC.CVARS, CC.FUNCS = CVARS, FUNCS

function CC.apitest()
	local lines = {}
	local function add(s) lines[#lines + 1] = s end
	local f = {}
	for _, n in ipairs(FUNCS) do f[#f + 1] = n .. (type(_G[n]) == "function" and "=Y" or "=N") end
	add("API " .. table.concat(f, " "))
	local okF, fv = pcall(function() return GetPlayerFacing and GetPlayerFacing() end)
	local okZ, zv = pcall(function() return GetCameraZoom and GetCameraZoom() end)
	add(("now zoom=%s facing=%s mouselook=%s"):format(tostring(okZ and zv), tostring(okF and fv), tostring(IsMouselooking and select(2, pcall(IsMouselooking)))))
	local c = {}
	for _, n in ipairs(CVARS) do
		local ok, v = pcall(GetCVar, n)
		c[#c + 1] = n .. "=" .. ((ok and v ~= nil) and tostring(v) or "MISSING")
	end
	add("CVAR " .. table.concat(c, " "))
	local h = {}
	for k, v in pairs(CC.hooks) do h[#h + 1] = k .. "=" .. (v and "Y" or "N") end
	table.sort(h)
	add("HOOK " .. table.concat(h, " ") .. " | WorldFrame " .. tostring(CC.worldMouse or "?") .. (CC.clickPoll and " clickPoll" or ""))
	local fr = {}
	for k, v in pairs(CC.fired) do fr[#fr + 1] = k .. "=" .. v end
	table.sort(fr)
	add("FIRED " .. (#fr > 0 and table.concat(fr, " ") or "none (줌 · 클릭 · 드래그를 한 번씩 하고 다시 apitest)"))
	local sw, sh = 0, 0
	if GetPhysicalScreenSize then sw, sh = GetPhysicalScreenSize() end
	add(("ADDON FightCam=%s FilmGuideCam=%s Immersion=%s ImmersionSpoken=%s DynamicCam=%s LibCamera=%s screen=%sx%s crop9x16=%d"):format(
		tostring(type(_G.FilmGuideFight) == "table"), tostring(type(_G.FilmGuideCam) == "table"), tostring(_G.ImmersionFrame ~= nil),
		tostring(type(_G.ImmersionSpoken) == "table"), tostring(type(_G.DynamicCam) == "table"),
		tostring(LibStub ~= nil and LibStub("LibCamera-1.0", true) ~= nil), tostring(sw), tostring(sh), floor((tonumber(sh) or 0) * 9 / 16 + 0.5)))
	local d = _G.FilmGuideFight
	if type(d) == "table" and type(d.apitest) == "function" then
		local ok, extra = pcall(d.apitest)
		if ok and type(extra) == "string" then add(extra) end
	end
	local cst = _G.ClipLogCast
	if type(cst) == "table" and type(cst.apitest) == "function" then
		local ok, more = pcall(cst.apitest)
		if ok and type(more) == "table" then for _, s in ipairs(more) do add(s) end
		elseif not ok then add("MODEL apitest error " .. tostring(more)) end
	end
	local stu = _G.ClipLogStudio
	if type(stu) == "table" and type(stu.apitest) == "function" then
		local ok, line = pcall(stu.apitest)
		add(ok and tostring(line) or ("STUDIO apitest error " .. tostring(line)))
	end
	return lines
end

I.slash.apitest = function()
	local lines = CC.apitest()
	I.print("apitest — 아래 줄을 그대로 복사해서 붙여 주세요 (ClipLogDB.apitest 에도 저장)")
	for _, s in ipairs(lines) do I.print(s) end
	local db = _G.ClipLogDB
	if type(db) == "table" then db.apitest = { t = now(), version = I.version, lines = lines } end
	if I.live() then I.log("APITEST", { text = table.concat(lines, " | "):sub(1, 1500) }) end
end

BINDING_NAME_CLIPLOG_CHAR = "캐릭터 숨김 / 보임 (기록 CHAR_HIDE · CHAR_SHOW)"
