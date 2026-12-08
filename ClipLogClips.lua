











local I = _G.ClipLogInternal
if type(I) ~= "table" then return end

local floor, min, max, ceil = math.floor, math.min, math.max, math.ceil
local C = {}
_G.ClipLogClips = C

local function list()
	local d = I.db()
	if not d then return nil end
	d.clips = d.clips or {}
	return d.clips
end

local function r1(v) return v and floor(v * 1000 + 0.5) / 10 or nil end


local function here()
	local w = {}
	w.zone = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText()) or nil
	local sub = GetSubZoneText and GetSubZoneText() or nil
	if sub and sub ~= "" and sub ~= w.zone then w.sub = sub end
	pcall(function()
		local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
		if not map then return end
		w.map = map
		local p = C_Map.GetPlayerMapPosition(map, "player")
		if p then
			local x, y = p:GetXY()
			if x and x > 0 then w.x, w.y = r1(x), r1(y) end
		end
	end)
	w.level = UnitLevel and UnitLevel("player") or nil
	pcall(function()
		local hp, mx = UnitHealth("player"), UnitHealthMax("player")
		if mx and mx > 0 then w.hp = floor(hp / mx * 100 + 0.5) end
	end)
	w.combat = (UnitAffectingCombat and UnitAffectingCombat("player")) and true or nil
	local tg = UnitExists and UnitExists("target") and UnitName("target") or nil
	if tg and tg ~= UnitName("player") then w.target = tg end

	pcall(function()
		local s = I.session()
		local ev = s and s.events
		if not ev then return end
		local t = I.now()
		for i = #ev, max(1, #ev - 600), -1 do
			local e = ev[i]
			if t - (e.t or 0) > 300 then break end
			local k = e.e
			if (k == "QUEST_ACCEPT" or k == "QUEST_COMPLETE" or k == "QUEST_READY" or k == "QUEST_DETAIL") and e.title then
				local verb = ({QUEST_ACCEPT = "수락", QUEST_COMPLETE = "완료", QUEST_READY = "다 됨", QUEST_DETAIL = "봄"})[k]
				w.quest = e.title .. " (" .. verb .. ")"
				w.questAgo = floor(t - e.t)
				return
			end
		end
	end)
	return w
end

local function nextId()
	local id = date("%Y%m%d_%H%M%S")
	local cl = list() or {}
	local last = cl[#cl]
	if last and last.id and last.id:sub(1, #id) == id then id = id .. "_" .. (#cl + 1) end
	return id
end

local function find(id)
	for i, c in ipairs(list() or {}) do
		if c.id == id then return c, i end
	end
end

local function placeText(c)
	local s = c.zone or "?"
	if c.sub then s = s .. " · " .. c.sub end
	if c.x then s = s .. (" (%.1f, %.1f)"):format(c.x, c.y) end
	return s
end


local toast
local function notify(msg)
	local margin = I.wideMargin and I.wideMargin() or 0
	if margin < 150 then I.print(msg) return end
	if not toast then
		toast = CreateFrame("Frame", nil, UIParent)
		toast:SetFrameStrata("TOOLTIP")
		toast:SetSize(margin - 20, 40)
		toast.text = toast:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		toast.text:SetPoint("LEFT", toast, "LEFT", 0, 0)
		toast.text:SetWidth(margin - 20)
		toast.text:SetJustifyH("LEFT")
	end
	toast:ClearAllPoints()
	toast:SetPoint("LEFT", UIParent, "LEFT", 10, 220)
	toast.text:SetText(msg)
	toast:Show()
	toast.token = (toast.token or 0) + 1
	local my = toast.token
	C_Timer.After(3.0, function() if toast.token == my then toast:Hide() end end)
end


function C.clip(note)
	if not I.live() then I.print("ClipLog 세션이 없어서 클립을 못 남겨요") return nil end
	local cl = list()
	local w = here()
	local c = {id = nextId(), n = #cl + 1, t = I.now(), char = I.charKey and I.charKey() or nil}
	for k, v in pairs(w) do c[k] = v end
	if note and note ~= "" then c.note, c.noteAt = note, I.now() end
	cl[#cl + 1] = c
	I.log("CLIP", {id = c.id, n = c.n, zone = c.zone, sub = c.sub, map = c.map, x = c.x, y = c.y, note = c.note})
	I.flash("mark", 1.0)
	notify(("|cffffd100클립 %d|r · %s%s"):format(c.n, c.sub or c.zone or "?", c.note and "" or "  — 노트는 Shift+F6"))
	if C.frame and C.frame:IsShown() then C.select(c.id) end
	return c
end

function C.setNote(id, text)
	local c = find(id)
	if not c then return false end
	text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if (c.note or "") == text then return true end
	c.note = text ~= "" and text or nil
	c.noteAt = I.now()
	if #text > 400 then
		local n = 400
		while n > 0 and (text:byte(n + 1) or 0) >= 128 and (text:byte(n + 1) or 0) < 192 do n = n - 1 end
		c.note = text:sub(1, n)
	end
	I.log("CLIP_NOTE", {id = c.id, n = c.n, note = c.note or ""})
	return true
end

function C.nextUnwritten(fromId)
	local cl = list() or {}
	local _, at = find(fromId or "")
	at = at or (#cl + 1)
	for i = at - 1, 1, -1 do if not cl[i].note then return cl[i].id end end
	for i = #cl, at + 1, -1 do if not cl[i].note then return cl[i].id end end
end

function C.unwritten()
	local n = 0
	for _, c in ipairs(list() or {}) do if not c.note then n = n + 1 end end
	return n
end


local ROWS = 8

local function drawMap(box, c)
	box.tiles = box.tiles or {}
	for _, t in ipairs(box.tiles) do t:Hide() end
	box.pin:Hide()
	box.none:Show()
	if not c or not c.map then return end
	local ok = pcall(function()
		local L = C_Map.GetMapArtLayers(c.map)
		L = L and L[1]
		local tex = C_Map.GetMapArtLayerTextures(c.map, 1)
		if not L or not tex or #tex == 0 then return end
		local W = box:GetWidth()
		local k = W / L.layerWidth
		box:SetHeight(floor(L.layerHeight * k + 0.5))
		local f = C.frame
		if f and f.baseH then f:SetHeight(f.baseH + box:GetHeight()) end
		local cols = ceil(L.layerWidth / L.tileWidth)
		for i, file in ipairs(tex) do
			local t = box.tiles[i] or box:CreateTexture(nil, "ARTWORK")
			box.tiles[i] = t
			local r, col = floor((i - 1) / cols), (i - 1) % cols
			t:ClearAllPoints()
			t:SetSize(L.tileWidth * k, L.tileHeight * k)
			t:SetPoint("TOPLEFT", box, "TOPLEFT", col * L.tileWidth * k, -r * L.tileHeight * k)
			t:SetTexture(file)
			t:Show()
		end
		box.none:Hide()
		if c.x then
			box.pin:ClearAllPoints()
			box.pin:SetPoint("CENTER", box, "TOPLEFT", c.x / 100 * W, -c.y / 100 * box:GetHeight())
			box.pin:Show()
		end
	end)
	if not ok then box.none:Show() end
end

local function build()
	local margin = I.wideMargin and I.wideMargin() or 0
	local W = (margin >= 260) and min(420, floor(margin - 16)) or 380
	local f = CreateFrame("Frame", "ClipLogClipBook", UIParent)
	f:SetFrameStrata("DIALOG")
	f:SetSize(W, 720)
	f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 8, -90)
	f:EnableMouse(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:SetClampedToScreen(true)
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(f)
	bg:SetColorTexture(0.05, 0.04, 0.03, 0.88)
	f.inView = margin < W + 8
	tinsert(UISpecialFrames, "ClipLogClipBook")

	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	f.title:SetPoint("TOPLEFT", 12, -10)
	f.title:SetText("클립 노트")
	f.count = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.count:SetPoint("TOPRIGHT", -34, -14)
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)


	f.page = 1
	f.rows = {}
	for r = 1, ROWS do
		local b = CreateFrame("Button", nil, f)
		b:SetSize(W - 24, 20)
		b:SetPoint("TOPLEFT", 12, -36 - (r - 1) * 21)
		b.hl = b:CreateTexture(nil, "BACKGROUND")
		b.hl:SetAllPoints(b)
		b.hl:SetColorTexture(1, 0.82, 0, 0.18)
		b.hl:Hide()
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.text:SetPoint("LEFT", 4, 0)
		b.text:SetWidth(W - 32)
		b.text:SetJustifyH("LEFT")
		b.text:SetWordWrap(false)
		b:SetScript("OnClick", function(self) if self.id then C.select(self.id) end end)
		f.rows[r] = b
	end
	local listBottom = -36 - ROWS * 21
	local function pageBtn(label, dx, d)
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(28, 20)
		b:SetPoint("TOPRIGHT", f, "TOPRIGHT", dx, listBottom - 2)
		b:SetText(label)
		b:SetScript("OnClick", function() f.page = max(1, f.page + d) C.refresh() end)
		return b
	end
	f.prev = pageBtn("<", -46, -1)
	f.next = pageBtn(">", -14, 1)
	f.pageText = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.pageText:SetPoint("RIGHT", f.prev, "LEFT", -6, 0)


	local y = listBottom - 30
	f.head = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.head:SetPoint("TOPLEFT", 12, y)
	f.head:SetWidth(W - 24)
	f.head:SetJustifyH("LEFT")
	f.place = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.place:SetPoint("TOPLEFT", f.head, "BOTTOMLEFT", 0, -4)
	f.place:SetWidth(W - 24)
	f.place:SetJustifyH("LEFT")
	f.ctx = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.ctx:SetPoint("TOPLEFT", f.place, "BOTTOMLEFT", 0, -4)
	f.ctx:SetWidth(W - 24)
	f.ctx:SetJustifyH("LEFT")

	local mapBox = CreateFrame("Frame", nil, f)
	mapBox:SetSize(W - 24, floor((W - 24) * 2 / 3))
	mapBox:SetPoint("TOPLEFT", f.ctx, "BOTTOMLEFT", 0, -8)
	if mapBox.SetClipsChildren then mapBox:SetClipsChildren(true) end
	local mbg = mapBox:CreateTexture(nil, "BACKGROUND")
	mbg:SetAllPoints(mapBox)
	mbg:SetColorTexture(0, 0, 0, 0.6)
	mapBox.none = mapBox:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	mapBox.none:SetPoint("CENTER")
	mapBox.none:SetText("지도 없음")
	mapBox.pin = CreateFrame("Frame", nil, mapBox)
	mapBox.pin:SetSize(14, 14)
	mapBox.pin:SetFrameLevel(mapBox:GetFrameLevel() + 5)
	local pb = mapBox.pin:CreateTexture(nil, "OVERLAY")
	pb:SetAllPoints(mapBox.pin)
	pb:SetColorTexture(0, 0, 0, 1)
	local pin = mapBox.pin:CreateTexture(nil, "OVERLAY", nil, 1)
	pin:SetPoint("TOPLEFT", 3, -3)
	pin:SetPoint("BOTTOMRIGHT", -3, 3)
	pin:SetColorTexture(1, 0.2, 0.1, 1)
	f.map = mapBox


	local nb = CreateFrame("Frame", nil, f)
	nb:SetSize(W - 24, 90)
	nb:SetPoint("TOPLEFT", mapBox, "BOTTOMLEFT", 0, -10)
	local nbg = nb:CreateTexture(nil, "BACKGROUND")
	nbg:SetAllPoints(nb)
	nbg:SetColorTexture(1, 1, 1, 0.08)
	local eb = CreateFrame("EditBox", nil, nb)
	eb:SetMultiLine(true)
	eb:SetAutoFocus(false)
	eb:SetFontObject(ChatFontNormal)
	eb:SetPoint("TOPLEFT", 6, -6)
	eb:SetPoint("BOTTOMRIGHT", -6, 6)
	eb:SetMaxLetters(400)
	eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	eb:SetScript("OnEnterPressed", function(self)
		if IsShiftKeyDown and IsShiftKeyDown() then self:Insert("\n") return end
		C.save(true)
	end)
	nb:EnableMouse(true)
	nb:SetScript("OnMouseDown", function() eb:SetFocus() end)
	f.edit = eb
	f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.hint:SetPoint("TOPLEFT", nb, "BOTTOMLEFT", 0, -4)
	f.hint:SetWidth(W - 24)
	f.hint:SetJustifyH("LEFT")
	f.hint:SetText("왜 찍었는지 한두 줄 · Enter = 저장 후 다음 안 적은 것 · Shift+Enter = 줄 바꿈")

	local save = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	save:SetSize(90, 22)
	save:SetPoint("TOPLEFT", f.hint, "BOTTOMLEFT", 0, -6)
	save:SetText("저장")
	save:SetScript("OnClick", function() C.save(false) end)
	local nxt = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	nxt:SetSize(150, 22)
	nxt:SetPoint("LEFT", save, "RIGHT", 6, 0)
	nxt:SetText("다음 안 적은 것")
	nxt:SetScript("OnClick", function() C.save(true) end)
	f.warn = f:CreateFontString(nil, "OVERLAY", "GameFontRedSmall")
	f.warn:SetPoint("TOPLEFT", save, "BOTTOMLEFT", 0, -6)
	f.warn:SetWidth(W - 24)
	f.warn:SetJustifyH("LEFT")
	f.warn:SetText(f.inView and "화면 여백이 좁아 이 창이 녹화에 걸릴 수 있어요 (16:9 화면)" or "")

	f:SetScript("OnShow", function() C.refresh() end)
	f.baseH = -listBottom + 300
	f:SetHeight(f.baseH + mapBox:GetHeight())
	f:Hide()
	C.frame = f
	return f
end

function C.refresh()
	local f = C.frame
	if not f then return end
	local cl = list() or {}
	local n = #cl
	f.count:SetText(("%d개 · 안 적은 것 %d"):format(n, C.unwritten()))
	local pages = max(1, ceil(n / ROWS))
	f.page = min(f.page, pages)
	f.pageText:SetText(f.page .. "/" .. pages)
	for r = 1, ROWS do
		local b = f.rows[r]
		local c = cl[n - ((f.page - 1) * ROWS + r - 1)]
		if c then
			b.id = c.id
			local when = c.id and (c.id:sub(5, 6) .. "-" .. c.id:sub(7, 8) .. " " .. c.id:sub(10, 11) .. ":" .. c.id:sub(12, 13)) or ""
			b.text:SetText(("%s|cffffd100%d|r  %s  %s  %s"):format(c.note and "|cff80ff80●|r " or "|cff808080○|r ", c.n or 0, when,
				c.sub or c.zone or "?", c.note and ("|cffa0a0a0" .. c.note:gsub("\n", " ") .. "|r") or ""))
			b:Show()
		else
			b.id = nil
			b:Hide()
		end
		b.hl:SetShown(b.id ~= nil and b.id == f.sel)
	end
	local c = f.sel and find(f.sel)
	if not c then
		f.head:SetText(n == 0 and "아직 클립이 없어요 — 게임하다 F6" or "클립을 고르세요")
		f.place:SetText("")
		f.ctx:SetText("")
		f.edit:SetText("")
		drawMap(f.map, nil)
		return
	end
	local when = date("%m-%d %H:%M:%S", floor(c.t or 0))
	f.head:SetText(("클립 %d  ·  %s  ·  Lv %s"):format(c.n or 0, when, c.level or "?"))
	f.place:SetText(placeText(c))
	local bits = {}
	if c.quest then bits[#bits + 1] = "퀘스트: " .. c.quest .. (c.questAgo and (" " .. floor(c.questAgo / 60) .. "분 " .. c.questAgo % 60 .. "초 전") or "") end
	if c.combat then bits[#bits + 1] = "전투 중" .. (c.target and (" · " .. c.target) or "") .. (c.hp and (" · 체력 " .. c.hp .. "%") or "")
	elseif c.target then bits[#bits + 1] = "대상: " .. c.target end
	if c.hp and not c.combat and c.hp < 60 then bits[#bits + 1] = "체력 " .. c.hp .. "%" end
	f.ctx:SetText(table.concat(bits, "\n"))
	f.edit:SetText(c.note or "")
	drawMap(f.map, c)
end

function C.select(id)
	local f = C.frame or build()
	f.sel = id
	local _, at = find(id)
	if at then f.page = floor((#list() - at) / ROWS) + 1 end
	C.refresh()
end

function C.save(goNext)
	local f = C.frame
	if not f or not f.sel then return end
	C.setNote(f.sel, f.edit:GetText())
	if goNext then
		local nx = C.nextUnwritten(f.sel)
		if nx then C.select(nx) f.edit:SetFocus() return end
		I.print("안 적은 클립이 없어요")
	end
	f.edit:ClearFocus()
	C.refresh()
end

function C.toggle()
	local f = C.frame or build()
	if f:IsShown() then f:Hide() return end
	local cl = list() or {}
	if not f.sel or not find(f.sel) then
		f.sel = C.nextUnwritten() or (cl[#cl] and cl[#cl].id)
	end
	f:Show()
	if f.sel then C.select(f.sel) end
end


function ClipLog_Clip(note) return C.clip(note) end
function ClipLog_ClipBook() local ok, err = pcall(C.toggle) if not ok then I.print("클립 노트 창: " .. tostring(err)) end end

I.slash = I.slash or {}
I.slash.clip = function(rest) C.clip(rest) end
I.slash.clips = function() ClipLog_ClipBook() end



local function bindKeys()
	if not (GetBindingAction and SetBinding) then return end
	if InCombatLockdown and InCombatLockdown() then return end
	local changed, was = false, GetBindingAction("F6")
	if was ~= "CLIPLOG_CLIP" then SetBinding("F6", "CLIPLOG_CLIP") changed = true end
	if GetBindingAction("NUMPADMINUS") == "CLIPLOG_CLIP" then SetBinding("NUMPADMINUS") changed = true end
	local sw = GetBindingAction("SHIFT-F6")
	if sw == nil or sw == "" then SetBinding("SHIFT-F6", "CLIPLOG_CLIPBOOK") changed = true end
	if not changed then return end
	if SaveBindings and GetCurrentBindingSet then pcall(SaveBindings, GetCurrentBindingSet()) end
	I.print(("F6 = 클립%s · Shift+F6 = 클립 노트 창%s"):format(
		(was and was ~= "" and was ~= "CLIPLOG_CLIP") and (" (전엔 '" .. was .. "')") or "",
		(sw and sw ~= "" and sw ~= "CLIPLOG_CLIPBOOK") and (" — Shift+F6 은 이미 '" .. sw .. "' 라 안 바꿈: /cliplog clips") or ""))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function()
	local _ = bindKeys
end)
