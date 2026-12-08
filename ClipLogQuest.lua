





























local I = _G.ClipLogInternal
if type(I) ~= "table" then return end

local floor = math.floor
local Q = { stats = {} }
_G.ClipLogQuest = Q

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

local function uname(unit)
	local ok, n = pcall(UnitName, unit)
	n = ok and plain(n) or nil
	return type(n) == "string" and n ~= "" and n or nil
end

local function guidOf(unit)
	if not UnitGUID then return nil end
	local ok, g = pcall(UnitGUID, unit)
	return ok and plain(g) or nil
end

local function pack(...) return { n = select("#", ...), ... } end
local function call(fn, ...)
	if type(fn) ~= "function" then return nil end
	local r = pack(pcall(fn, ...))
	if not r[1] then return nil end
	for i = 2, r.n do r[i] = plain(r[i]) end
	return unpack(r, 2, r.n)
end

local function pos(t)
	pcall(function()
		local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
		local p = map and C_Map.GetPlayerMapPosition(map, "player")
		if p then
			local x, y = p:GetXY()
			t.map, t.x, t.y = map, floor(x * 1000 + 0.5) / 10, floor(y * 1000 + 0.5) / 10
		end
	end)
	return t
end

local function ago(r, sec)
	return r and (GetTime() - r.g) <= sec
end


local last = { target = nil, obj = nil, loot = nil, item = nil, use = nil, turnIn = nil, gossip = nil, cast = nil }
Q.last = last
local detailBy = {}

local function rememberTarget()
	if not UnitExists or not UnitExists("target") then return end
	local name = uname("target")
	if not name then return end
	local t = { g = GetTime(), name = name }
	local kind, entry = parse(guidOf("target"))
	if kind == "Player" then return end
	t.id = kind == "Creature" and entry or nil
	t.cls = call(UnitClassification, "target")
	t.level = call(UnitLevel, "target")
	local can = call(UnitCanAttack, "player", "target")
	t.react = can and "hostile" or "friendly"
	last.target = t
end


local function rememberObject(guid, name)
	local kind, entry = parse(guid)
	if kind and kind ~= "GameObject" then return end
	if not entry and not name then return end
	last.obj = { g = GetTime(), id = entry, name = name }
end

local function wrapCast()
	local c = _G.ClipLogCast
	if type(c) ~= "table" or type(c.object) ~= "function" or Q.wrapped then return end
	Q.wrapped = true
	local prev = c.object
	c.object = function(guid, how, unit, name)
		pcall(function()
			local n = name
			if not n and unit then n = uname(unit) end
			rememberObject(guid, n)
		end)
		return prev(guid, how, unit, name)
	end
end


function Q.detail(info, startItem)
	startItem = plain(startItem)
	if startItem == 0 then startItem = nil end
	local how
	local selfNpc = call(UnitIsUnit, "npc", "player")
	if startItem then
		how = "item"
		info.startItem = startItem
		local n = (C_Item and call(C_Item.GetItemNameByID, startItem)) or call(GetItemInfo, startItem)
		info.itemName = n
	elseif info.objId then
		how = "object"
	elseif not selfNpc and call(UnitIsPlayer, "npc") then
		how = "shared"
	elseif info.npcId then
		how = "npc"
	elseif call(QuestIsFromAreaTrigger) then
		how = "area"
	else
		how = "other"
		if ago(last.item, 3) then info.itemGuess = last.item.id end
	end
	info.start = how
	if call(QuestGetAutoAccept) then info.autoAccept = true end
	local grp = call(GetSuggestedGroupNum)
	if grp and grp > 0 then info.group = grp end
	local ti = last.turnIn
	if ti and ago(ti, 5) and ti.id ~= info.id and (ti.npcId == nil or info.npcId == nil or ti.npcId == info.npcId) then
		info.followup = ti.id
	end
	local gs = last.gossip
	if gs and ago(gs, 10) and gs.pick and (gs.npcId == nil or gs.npcId == info.npcId) then info.via = "gossip" end
	pos(info)
	if info.id and info.id > 0 then
		detailBy[info.id] = { start = how, startItem = startItem, itemGuess = info.itemGuess, objId = info.objId, npcId = info.npcId,
			npc = info.npc, followup = info.followup, via = info.via, g = GetTime() }
	end
	return info
end


function Q.objective(rec)
	local t = last.target
	if ago(t, 15) then
		rec.srcName, rec.srcId, rec.srcCls, rec.srcLevel, rec.srcReact = t.name, t.id, t.cls, t.level, t.react
	end
	local l = last.loot
	if ago(l, 6) then rec.lootKind, rec.lootId = l.kind, l.id end
	local u = last.use
	if ago(u, 8) then rec.useSpell, rec.useTarget, rec.useItem = u.spell, u.target, u.item end
	local gs = last.gossip
	if ago(gs, 10) then rec.talkNpc, rec.talkNpcId = gs.npc, gs.npcId end
	return pos(rec)
end

function Q.ready(rec) return pos(rec) end


function Q.gossip(rec)
	local G = C_GossipInfo
	if type(G) ~= "table" then return rec end
	pcall(function()
		local opts = {}
		Q.opts = {}
		for _, o in ipairs(call(G.GetOptions) or {}) do
			local n = plain(o.name)
			if type(n) == "string" and #opts < 8 then opts[#opts + 1] = n end
			if o.gossipOptionID then Q.opts[o.gossipOptionID] = n end
		end
		if #opts > 0 then rec.opts = opts end
		local av, ac = {}, {}
		for _, q in ipairs(call(G.GetAvailableQuests) or {}) do av[#av + 1] = plain(q.questID) end
		for _, q in ipairs(call(G.GetActiveQuests) or {}) do ac[#ac + 1] = plain(q.questID) end
		if #av > 0 then rec.avail = av end
		if #ac > 0 then rec.active = ac end
	end)
	if call(UnitCanAttack, "player", "npc") == false then rec.react = "friendly" end
	last.gossip = { g = GetTime(), npc = rec.npc, npcId = rec.npcId }
	return rec
end

local function pick(how, id, extraFields)
	if not I.live() then return end
	local gs = last.gossip or {}
	local t = { how = how, npc = gs.npc, npcId = gs.npcId }
	if how == "option" then t.optId, t.opt = id, Q.opts and Q.opts[id] or nil else t.quest = id end
	if extraFields then for k, v in pairs(extraFields) do t[k] = v end end
	gs.pick, gs.g = true, GetTime()
	last.gossip = gs
	I.log("GOSSIP_PICK", t)
end


local CONSUMABLE = 0
local function itemUsed(id)
	id = plain(id)
	if type(id) ~= "number" then return end
	local _, _, _, _, _, cls = call(C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant, id)
	last.item = { g = GetTime(), id = id }
	if cls == CONSUMABLE or not I.live() then return end
	local name = (C_Item and call(C_Item.GetItemNameByID, id)) or call(GetItemInfo, id)
	I.log("ITEM_USE", { id = id, name = name, cls = cls, quest = cls == 12 or nil })
end
Q.itemUsed = itemUsed

local GATHER = { Opening = true, Mining = true, ["Herb Gathering"] = true, Skinning = true, Lockpicking = true, Disenchant = true, Fishing = true }

local function spellName(id)
	if C_Spell and C_Spell.GetSpellName then
		local n = call(C_Spell.GetSpellName, id)
		if n then return n end
	end
	return call(GetSpellInfo, id)
end

local H = {}
function H.UNIT_SPELLCAST_SENT(unit, target, castGUID, spellID)
	if unit ~= "player" then return end
	target = plain(target)
	if type(target) ~= "string" or target == "" then last.cast = nil return end
	last.cast = { g = GetTime(), target = target, guid = plain(castGUID), id = plain(spellID) }
end
function H.UNIT_SPELLCAST_SUCCEEDED(unit, castGUID, spellID)
	if unit ~= "player" then return end
	local c = last.cast
	if not c or not ago(c, 15) then return end
	castGUID, spellID = plain(castGUID), plain(spellID)
	if c.guid and castGUID and c.guid ~= castGUID then return end
	last.cast = nil
	local name = spellName(spellID or c.id)
	if not name or GATHER[name] then return end
	if c.target == uname("player") then return end
	local fromItem = ago(last.item, 2) and last.item.id or nil
	local o = last.obj
	local objId = (o and ago(o, 20) and o.name == c.target) and o.id or nil
	local onTarget = c.target == uname("target")
	if onTarget and not fromItem then return end
	local t = pos({ spell = name, id = spellID or c.id, target = c.target, item = fromItem, objId = objId,
		onTarget = onTarget or nil })
	last.use = { g = GetTime(), spell = name, target = c.target, item = fromItem }
	if I.live() then I.log("USE_ON", t) end
end
function H.PLAYER_TARGET_CHANGED() rememberTarget() end
function H.PLAYER_SOFT_INTERACT_CHANGED(_old, new)
	local kind = parse(new)
	if kind == "GameObject" then rememberObject(new, uname("softinteract")) end
end
function H.LOOT_OPENED()
	if not GetLootSourceInfo then return end
	local kind, entry = parse(call(GetLootSourceInfo, 1))
	if kind then last.loot = { g = GetTime(), kind = kind, id = entry } end
end
function H.QUEST_TURNED_IN(id)
	local kind, entry = parse(guidOf("npc"))
	last.turnIn = { g = GetTime(), id = plain(id), npcId = (kind == "Creature") and entry or nil }
end
function H.QUEST_ACCEPT_CONFIRM(name, title, id)
	if I.live() then I.log("ESCORT_CONFIRM", { name = plain(name), title = plain(title), id = plain(id) }) end
end
function H.QUEST_LOG_CRITERIA_UPDATE(id, _tree, desc, have, need)
	if I.live() then I.log("QUEST_CRITERIA", { id = plain(id), text = plain(desc), have = plain(have), need = plain(need) }) end
end


local function meta(id)
	local L = C_QuestLog
	if type(L) ~= "table" then return end
	local t = { id = id }
	pcall(function()
		local idx = call(L.GetLogIndexForQuestID, id)
		local info = idx and call(L.GetInfo, idx)
		if type(info) == "table" then
			t.title = plain(info.title)
			t.level = plain(info.level)
			local sg = plain(info.suggestedGroup)
			if sg and sg > 0 then t.group = sg end
			t.startEvent = plain(info.startEvent) or nil
			t.autoComplete = plain(info.isAutoComplete) or nil
			local fq = plain(info.frequency)
			if fq and fq > 0 then t.freq = fq end
			t.cls = plain(info.questClassification)
			t.task = plain(info.isTask) or nil
		end
	end)
	pcall(function()
		if call(L.IsEliteQuest, id) then t.elite = true end
		local tag = call(L.GetQuestTagInfo, id)
		if type(tag) == "table" then
			t.tagId, t.tag = plain(tag.tagID), plain(tag.tagName)
			if plain(tag.isElite) then t.elite = true end
		end
		local g = call(L.GetSuggestedGroupSize, id)
		if g and g > 0 then t.group = g end
		local total = call(L.GetTimeAllowed, id)
		if total and total > 0 then t.timer = total end
		t.blizType = call(L.GetQuestType, id)
		if call(L.IsRepeatableQuest, id) then t.repeatable = true end
	end)
	pcall(function()
		local objs = {}
		for _, o in ipairs(call(L.GetQuestObjectives, id) or {}) do
			objs[#objs + 1] = { type = plain(o.type), need = plain(o.numRequired), text = plain(o.text) }
		end
		if #objs > 0 then t.objectives = objs end
	end)
	local d = detailBy[id]
	if d and (GetTime() - d.g) < 600 then
		t.start, t.startItem, t.itemGuess, t.objId, t.npcId, t.npc, t.followup, t.via =
			d.start, d.startItem, d.itemGuess, d.objId, d.npcId, d.npc, d.followup, d.via
	else
		t.start = "auto"
	end
	detailBy[id] = nil
	if I.qtypes then pcall(I.qtypes, t, id) end
	pos(t)
	local db = I.db()
	if db and db.quests and db.quests[id] then
		local m = {}
		for k, v in pairs(t) do if k ~= "map" and k ~= "x" and k ~= "y" then m[k] = v end end
		db.quests[id].meta = m
	end
	if I.live() then I.log("QUEST_META", t) end
end

function H.QUEST_ACCEPTED(a, b)
	local id = plain(b or a)
	if type(id) ~= "number" then return end
	C_Timer.After(0.5, function() pcall(meta, id) end)
end


local failed, failPending = {}, false
local function checkFailed()
	failPending = false
	local L = C_QuestLog
	if not (L and L.IsFailed and L.GetNumQuestLogEntries and L.GetInfo) then return end
	for i = 1, call(L.GetNumQuestLogEntries) or 0 do
		local info = call(L.GetInfo, i)
		local id = type(info) == "table" and not info.isHeader and plain(info.questID)
		if id then
			local f = call(L.IsFailed, id) and true or false
			if f and not failed[id] and I.live() then I.log("QUEST_FAILED", { id = id, title = plain(info.title) }) end
			failed[id] = f
		end
	end
end
function H.QUEST_LOG_UPDATE()
	if failPending then return end
	failPending = true
	C_Timer.After(1.0, function() pcall(checkFailed) end)
end
function H.PLAYER_ENTERING_WORLD()
	wrapCast()
	C_Timer.After(2.0, function() pcall(checkFailed) end)
	Q.hook()
end


function Q.hook()
	if Q.hooked or not hooksecurefunc then return end
	Q.hooked = true
	local function hk(tbl, name, fn)
		if tbl then
			if type(tbl[name]) == "function" then pcall(hooksecurefunc, tbl, name, fn) end
		elseif type(_G[name]) == "function" then
			pcall(hooksecurefunc, name, fn)
		end
	end
	local function safe(fn) return function(...) local a = { ... } pcall(function() fn(unpack(a)) end) end end
	hk(C_Container, "UseContainerItem", safe(function(bag, slot)
		itemUsed(call(C_Container.GetContainerItemID, bag, slot))
	end))
	if not C_Container then
		hk(nil, "UseContainerItem", safe(function(bag, slot) itemUsed(call(GetContainerItemID, bag, slot)) end))
	end
	hk(nil, "UseAction", safe(function(slot)
		local kind, id = call(GetActionInfo, slot)
		if kind == "item" then itemUsed(id) end
	end))
	hk(nil, "UseItemByName", safe(function(name)
		local id = C_Item and call(C_Item.GetItemInfoInstant, name)
		if not id then id = call(GetItemInfoInstant, name) end
		itemUsed(id)
	end))
	if C_GossipInfo then
		hk(C_GossipInfo, "SelectOption", safe(function(optId) pick("option", plain(optId)) end))
		hk(C_GossipInfo, "SelectAvailableQuest", safe(function(qid) pick("available", plain(qid)) end))
		hk(C_GossipInfo, "SelectActiveQuest", safe(function(qid) pick("active", plain(qid)) end))
	end
end




local lastErr = { msg = nil, t = 0, rec = nil }
function H.UI_ERROR_MESSAGE(errType, msg)
	if not I.live() then return end
	local t = I.now()
	local m = plain(msg)
	if lastErr.rec and lastErr.msg == m and t - lastErr.t < 0.25 then
		lastErr.rec.n = (lastErr.rec.n or 1) + 1
		lastErr.t = t
		return
	end
	local name = nil
	if GetGameMessageInfo then
		local ok, nm = pcall(GetGameMessageInfo, errType)
		if ok then name = plain(nm) end
	end
	local rec = { err = plain(errType), name = name, msg = m, n = 1 }
	I.log("UI_ERROR", rec)
	lastErr.msg, lastErr.t, lastErr.rec = m, t, rec
end

wrapCast()
local ev = CreateFrame("Frame")
Q.events = {}
local UNIT = { UNIT_SPELLCAST_SENT = true, UNIT_SPELLCAST_SUCCEEDED = true }
for name in pairs(H) do
	local ok = false
	if UNIT[name] and ev.RegisterUnitEvent then ok = pcall(ev.RegisterUnitEvent, ev, name, "player") end
	if not ok then ok = pcall(ev.RegisterEvent, ev, name) end
	Q.events[name] = ok
end
ev:SetScript("OnEvent", function(_, event, ...)
	local fn = H[event]
	if fn then
		local ok, err = pcall(fn, ...)
		if not ok then I.warn("ClipLogQuest " .. event .. ": " .. tostring(err)) end
	end
end)
Q.H = H
