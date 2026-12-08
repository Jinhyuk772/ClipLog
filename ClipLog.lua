




























local ADDON_NAME = ...






















local VERSION = "0.35.0"

local IFACE = GetBuildInfo and ((select(4, GetBuildInfo())) or 0) or 0
local FOREVER = IFACE >= 16000 and IFACE < 20000


local HC_REALMS = {["Defias Pillager"] = true, ["Skull Rock"] = true, ["Nek'Rosh"] = true, ["Stitches"] = true,
  ["Doomhowl"] = true, ["Soulseeker"] = true, ["Lone Wolf"] = true, ["Dreamscythe"] = true, ["Nightslayer"] = true}
local function isHardcore()
  if C_GameRules and C_GameRules.IsHardcoreActive then
    local ok, v = pcall(C_GameRules.IsHardcoreActive)
    if ok and v then return true end
  end
  return HC_REALMS[GetRealmName and GetRealmName() or ""] or false
end
local function clientKind(hc)
  if FOREVER then return "forever_beta" end
  if IFACE >= 11000 and IFACE < 20000 then return hc and "era_hc" or "era" end
  return "other"
end
local DB_VERSION = 1
local QDB_VERSION = 1

local floor, format, tinsert = math.floor, string.format, table.insert

local DEFAULTS = {
  markers = true,
  clock = false,
  colorMarkers = false,
  syncEvery = 60,
  autoLog = false,
  screenshotOnLevel = false,

  camLog = true,
  mouseLog = true,
  maxCamPerSession = 6000,
  markerAnchor = "TOPRIGHT",
  markerX = -430,
  markerY = -100,
  markerSize = 20,
  lowHealthPct = 30,
  criticalHealthPct = 10,
  maxEventsPerSession = 30000,
  keepSessions = 200,
  svBudget = 170000,
  hpTrack = true,
  hpKeepSessions = 30,
  maxHpSamples = 200000,
  posTrack = true,
  posInterval = 2.0,
  posKeepSessions = 30,
  maxPosSamples = 60000,
  chainDepth = 30,
  playerChat = true,
  maxChatPerSession = 3000,
  bookInView = true,
}


local COLORS = {
  sync = {1, 1, 1},
  combat_start = {1, 1, 1},
  combat_end = {0.5, 0.5, 0.5},
  low_health = {1, 0, 0},
  critical_health = {0.6, 0, 0},
  death = {1, 0, 1},
  level_up = {1, 0.85, 0},
  quest_accept = {0, 0.4, 1},
  quest_complete = {0, 1, 0},
  loot = {0, 1, 1},
  target = {0.6, 0, 1},
  zone = {1, 0.5, 0},
  note = {1, 1, 1},
  mark = {1, 1, 1},
  box = {0.3, 0.3, 0.3},
}

local QUALITY_BY_COLOR = {
  ["9d9d9d"] = 0, ["ffffff"] = 1, ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4, ["ff8000"] = 5,
}

local NOTABLE_CASTS = {
  "Potion", "Bandage", "Healthstone", "Hearthstone", "Escape Artist", "Stoneform", "Shadowmeld", "Vanish",
  "Evasion", "Sprint", "Feign Death", "Ice Block", "Blink", "Frost Nova", "Fear", "Psychic Scream",
  "Will of the Forsaken", "War Stomp", "Berserking", "Perception", "Gouge", "Blind", "Intimidating Shout",
  "Bloodrage", "Last Stand", "Shield Wall", "Divine Protection", "Lay on Hands", "Regrowth", "Rejuvenation",
  "Renew", "Flash Heal", "Power Word", "Healing", "Lesser Heal", "Drain Life", "Health Funnel", "Sacrifice",
  "Concussive", "Wing Clip", "Disengage", "Rocket", "Net-o-Matic", "Sap", "Kidney Shot", "Cheap Shot",
}

local frame = CreateFrame("Frame", "ClipLogEventFrame")
local db, settings, session
local playerGUID, playerName
local t0wall, t0tick = 0, 0
local marker, markerInner, clockFrame, clockText
local flashToken = 0
local boxMode = false
local curPct, lastBand, maxHP = 100, 100, 1
local fight = nil
local lastFight, lastFightEnd = nil, 0
local lastTarget = {}
local lastDamageSource = nil
local lastSubzone = nil
local questSnapshot = nil
local questSnapshotReady = false
local objectivePending, pendingSilent = false, true
local warnings = {}
local hpBuf, hpBufN = {}, 0
local lastHpLogged, lastMaxLogged = nil, nil
local posBuf, posBufN, lastPos = {}, 0, nil
local posLoopStarted = false
local uiLoopStarted, uiHidden, uiHiddenAt = false, false, nil
local lastXP, lastXPMax, lastMoney = nil, nil, nil
local skipOn = false
local afkOn = false
local onTaxi = false
local taxiT0 = nil
local uiOpen = {}
local statusText

local function cprint(msg)
  print("|cff33ff99ClipLog|r " .. tostring(msg))
end


local function now()
  return t0wall + (GetTime() - t0tick)
end

local function localTimeString(t)
  local s = floor(t)
  return date("%Y-%m-%d %H:%M:%S", s) .. format(".%03d", floor((t - s) * 1000))
end

local function utcOffsetMinutes()
  local ok, res = pcall(function()
    local u = date("!*t")
    u.isdst = false
    return floor((time() - time(u)) / 60 + 0.5)
  end)
  if ok then return res end
  return nil
end

local function log(e, data)
  if not session then return nil end
  local events = session.events
  local n = #events
  local cap = settings.maxEventsPerSession or 20000
  if n >= cap then
    session.truncated = (session.truncated or 0) + 1
    return nil
  end
  data = data or {}
  data.e = e
  data.t = now()
  events[n + 1] = data
  return data
end

local function warn(msg)
  warnings[#warnings + 1] = msg
end

local function zoneName()
  local z = GetRealZoneText and GetRealZoneText() or nil
  if not z or z == "" then z = GetZoneText() end
  return z
end


local extra = {groupSize = 0, wasMounted = false, mountKnown = false, lastLearnedAt = 0}


function extra.fight()
  local d = _G.FilmGuideFight
  return type(d) == "table" and d or nil
end

function extra.sceneKind()
  local d = extra.fight()
  if type(d) ~= "table" or type(d.sceneKind) ~= "function" then return nil end
  local ok, k = pcall(d.sceneKind)
  return ok and k or nil
end


function extra.gameClock()
  if not GetGameTime then return nil end
  local ok, h, m = pcall(GetGameTime)
  if not ok or type(h) ~= "number" then return nil end
  return format("%02d:%02d", h, m)
end




function extra.markerHost()
  local m = _G.OffhandMainhandFrame
  if m and m.GetRect and m:GetRect() then return m end
  return UIParent
end


function extra.anchorXY(f, a)
  local l, b, w, h = f:GetRect()
  local s = f:GetEffectiveScale()
  local x = a:find("LEFT") and l or a:find("RIGHT") and (l + w) or (l + w / 2)
  local y = a:find("TOP") and (b + h) or a:find("BOTTOM") and b or (b + h / 2)
  return x * s, y * s
end

local function createMarker()
  marker = CreateFrame("Frame", "ClipLogMarker", UIParent)
  marker:SetFrameStrata("TOOLTIP")
  marker:SetFrameLevel(100)
  local border = marker:CreateTexture(nil, "BACKGROUND")
  border:SetAllPoints(marker)
  border:SetColorTexture(1, 1, 1, 1)
  markerInner = marker:CreateTexture(nil, "ARTWORK")
  markerInner:SetPoint("TOPLEFT", marker, "TOPLEFT", 2, -2)
  markerInner:SetPoint("BOTTOMRIGHT", marker, "BOTTOMRIGHT", -2, 2)
  markerInner:SetColorTexture(0, 0, 0, 1)
  marker:Hide()

  clockFrame = CreateFrame("Frame", "ClipLogClock", UIParent)
  clockFrame:SetFrameStrata("TOOLTIP")
  clockFrame:SetFrameLevel(100)
  clockFrame:SetSize(92, 18)
  local bg = clockFrame:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(clockFrame)
  bg:SetColorTexture(0, 0, 0, 0.75)
  clockText = clockFrame:CreateFontString(nil, "OVERLAY")
  clockText:SetFont(STANDARD_TEXT_FONT, 13, "OUTLINE")
  clockText:SetPoint("CENTER", clockFrame, "CENTER", 0, 0)
  clockText:SetTextColor(1, 1, 1, 1)
  clockText:SetText("00:00:00.0")
  clockFrame:Hide()

  local statusFrame = CreateFrame("Frame", "ClipLogStatus", UIParent)
  statusFrame:SetFrameStrata("TOOLTIP")
  statusFrame:SetSize(1, 18)
  statusText = statusFrame:CreateFontString(nil, "OVERLAY")
  statusText:SetFont(STANDARD_TEXT_FONT, 12, "OUTLINE")
  statusText:SetPoint("RIGHT", statusFrame, "RIGHT", 0, 0)
  statusText:SetText("")
  local acc = 0
  clockFrame:SetScript("OnUpdate", function(self, elapsed)
    acc = acc + elapsed
    if acc < 0.1 then return end
    acc = 0
    local t = now()
    local s = floor(t)
    clockText:SetText(date("%H:%M:%S", s) .. "." .. floor((t - s) * 10))
  end)
end

local function applyLayout()
  local size = settings.markerSize or 20
  local anchor = settings.markerAnchor or "TOPRIGHT"
  marker:ClearAllPoints()
  marker:SetSize(size + 4, size + 4)
  extra.markerHostUsed = extra.markerHost()
  marker:SetPoint(anchor, extra.markerHostUsed, anchor, settings.markerX or -500, settings.markerY or -4)
  clockFrame:ClearAllPoints()
  clockFrame:SetPoint("RIGHT", marker, "LEFT", -6, 0)
  if settings.clock then clockFrame:Show() else clockFrame:Hide() end
  if ClipLogStatus then
    ClipLogStatus:ClearAllPoints()
    ClipLogStatus:SetPoint("RIGHT", settings.clock and clockFrame or marker, "LEFT", -6, 0)
  end
end

local WHITE_KINDS = {sync = true, combat_start = true, note = true, mark = true}

local function flash(kind, dur)
  if not marker then return end
  if boxMode then return end
  if not settings.markers then return end
  if not WHITE_KINDS[kind] and not settings.colorMarkers then return end
  local c = COLORS[kind] or COLORS.note
  markerInner:SetColorTexture(c[1], c[2], c[3], 1)
  marker:Show()
  flashToken = flashToken + 1
  local my = flashToken
  C_Timer.After(dur or 1.0, function()
    if flashToken == my and not boxMode then marker:Hide() end
  end)
end

local function setBox(on)
  boxMode = on and true or false
  if boxMode then
    local c = COLORS.box
    markerInner:SetColorTexture(c[1], c[2], c[3], 1)
    marker:Show()
    clockFrame:Show()
  else
    marker:Hide()
    if not settings.clock then clockFrame:Hide() end
  end
end



function extra.setMoving(on)
  extra.moving = on and true or false
  marker:SetMovable(true)
  marker:EnableMouse(extra.moving)
  if extra.moving then
    marker:RegisterForDrag("LeftButton")
    marker:SetScript("OnDragStart", function(self) self:StartMoving() end)
    marker:SetScript("OnDragStop", function(self)
      self:StopMovingOrSizing()
      if self.SetUserPlaced then self:SetUserPlaced(false) end
      local a = settings.markerAnchor or "TOPRIGHT"
      local mx, my = extra.anchorXY(self, a)
      local hx, hy = extra.anchorXY(extra.markerHost(), a)
      local s = self:GetEffectiveScale()
      settings.markerX, settings.markerY = floor((mx - hx) / s + 0.5), floor((my - hy) / s + 0.5)
      applyLayout()
      setBox(true)
      cprint("marker at " .. a .. " " .. settings.markerX .. " " .. settings.markerY .. " — /cliplog move again to lock")
    end)
    setBox(true)
    cprint("drag the box with the mouse; /cliplog move again to lock it (/cliplog pos reset = default spot)")
  else
    marker:SetScript("OnDragStart", nil)
    marker:SetScript("OnDragStop", nil)
    setBox(false)
    cprint("marker locked at " .. (settings.markerAnchor or "TOPRIGHT") .. " " .. settings.markerX .. " " .. settings.markerY)
  end
end


local function syncFlash()
  local function one(i)
    flash("sync", 0.3)
    log("SYNC_FLASH", {i = i})
  end
  C_Timer.After(3.0, function() one(1) end)
  C_Timer.After(4.0, function() one(2) end)
  C_Timer.After(5.0, function() one(3) end)
end





function extra.serverTick()
  if not GetServerTime or not session then return end
  local f = extra.srvFrame
  if not f then
    f = CreateFrame("Frame", "ClipLogServerTick")
    extra.srvFrame = f
  end
  local start = GetTime()
  local prev, sec = start, GetServerTime()
  f:SetScript("OnUpdate", function(self)
    local g, s = GetTime(), GetServerTime()
    local gap = g - prev
    prev = g
    if s ~= sec then
      local clean = s == sec + 1 and gap <= 0.1
      sec = s
      if clean then
        self:SetScript("OnUpdate", nil)
        if not session then return end
        local l = session.srvLog or {}
        session.srvLog = l
        if #l < 500 then l[#l + 1] = format("%.3f %d %.3f", now(), s, gap) end
        extra.srvDiff = now() - gap / 2 - s
        return
      end
    end
    if g - start > 10 then self:SetScript("OnUpdate", nil) end
  end)
end


local syncLoopStarted = false
local function syncLoop()
  local every = settings.syncEvery or 60
  if every > 0 and session then
    flash("sync", 0.3)
    log("SYNC_FLASH", {i = "p"})
  end
  extra.pulses = (extra.pulses or 0) + 1
  if extra.pulses % 10 == 0 then pcall(extra.serverTick) end
  C_Timer.After(math.max(20, (every > 0 and every or 60) + math.random(-15, 15)), syncLoop)
end


local function healthBand(pct)
  if pct <= (settings.criticalHealthPct or 10) then return 10 end
  if pct <= (settings.lowHealthPct or 30) then return 30 end
  if pct <= 50 then return 50 end
  return 100
end



local function flushHp()
  if session and hpBufN > 0 then
    session.hpLog = session.hpLog or {}
    tinsert(session.hpLog, table.concat(hpBuf, ",", 1, hpBufN))
  end
  hpBuf, hpBufN = {}, 0
end

local function recordHp(hp, mx)
  if not session or not settings.hpTrack then return end
  hp, mx = floor(hp or 0), floor(mx or 0)
  if hp == lastHpLogged and mx == lastMaxLogged then return end
  if (session.hpSamples or 0) >= (settings.maxHpSamples or 200000) then
    session.hpTruncated = true
    return
  end
  local cs = floor((now() - session.start) * 100 + 0.5)
  hpBufN = hpBufN + 1
  if mx ~= lastMaxLogged then
    hpBuf[hpBufN] = format("%d:%d/%d", cs, hp, mx)
  else
    hpBuf[hpBufN] = format("%d:%d", cs, hp)
  end
  session.hpSamples = (session.hpSamples or 0) + 1
  lastHpLogged, lastMaxLogged = hp, mx
  if hpBufN >= 200 then flushHp() end
end

local function onHealth()
  local hp, mx = UnitHealth("player"), UnitHealthMax("player")

  if issecretvalue and (issecretvalue(hp) or issecretvalue(mx)) then return end
  if not mx or mx <= 0 then return end
  recordHp(hp, mx)
  maxHP = mx
  curPct = floor(hp / mx * 100 + 0.5)
  if fight and curPct < fight.minPct then fight.minPct = curPct end
  local band = healthBand(curPct)
  if band ~= lastBand then
    if band < lastBand then
      log("HEALTH", {pct = curPct, band = band, dir = "down", hp = hp, max = mx})
      if band == 10 then
        flash("critical_health", 1.5)
      elseif band == 30 then
        flash("low_health", 1.0)
      end
    else
      log("HEALTH", {pct = curPct, band = band, dir = "up", hp = hp, max = mx})
    end
    lastBand = band
  end
end

local function onCombatStart()
  fight = {start = now(), attackers = {}, dmgTaken = 0, hits = 0, minPct = curPct, kills = 0, startPct = curPct}
  log("COMBAT_START", {pct = curPct, subzone = GetSubZoneText()})
  flash("combat_start", 0.5)
end

local function attackerList(f)
  local names, n = {}, 0
  if f then
    for name, cnt in pairs(f.attackers) do
      n = n + 1
      names[n] = name .. " x" .. cnt
    end
  end
  return names, n
end

local function onCombatEnd()
  if fight then
    local names, n = attackerList(fight)
    log("COMBAT_END", {
      dur = floor((now() - fight.start) * 10) / 10, dmgTaken = fight.dmgTaken, hits = fight.hits,
      minPct = fight.minPct, startPct = fight.startPct, endPct = curPct, kills = fight.kills,
      attackers = names, nAttackers = n,
    })
  end
  lastFight, lastFightEnd = fight, now()
  fight = nil
  flash("combat_end", 0.5)
end

local function isMine(flags)
  return flags and COMBATLOG_OBJECT_AFFILIATION_MINE and bit.band(flags, COMBATLOG_OBJECT_AFFILIATION_MINE) > 0
end

local function onCombatLog()

  if not CombatLogGetCurrentEventInfo then return end
  local _, sub, _, srcGUID, srcName, srcFlags, _, dstGUID, dstName = CombatLogGetCurrentEventInfo()
  if dstGUID == playerGUID then
    if sub == "SWING_DAMAGE" or sub == "SPELL_DAMAGE" or sub == "SPELL_PERIODIC_DAMAGE" or sub == "RANGE_DAMAGE" or sub == "ENVIRONMENTAL_DAMAGE" then
      local info = {CombatLogGetCurrentEventInfo()}
      local amount, crit, spell, env
      if sub == "SWING_DAMAGE" then
        amount, crit = info[12], info[18]
      elseif sub == "ENVIRONMENTAL_DAMAGE" then
        env, amount = info[12], info[13]
      else
        spell, amount, crit = info[13], info[15], info[21]
      end
      amount = tonumber(amount) or 0
      if fight then
        fight.dmgTaken = fight.dmgTaken + amount
        fight.hits = fight.hits + 1
        local key = srcName or env or "?"
        fight.attackers[key] = (fight.attackers[key] or 0) + 1
      end
      if srcName and srcName ~= "" then lastDamageSource = srcName elseif env then lastDamageSource = env end
      if env then
        log("ENV_DAMAGE", {kind = env, amount = amount, pct = curPct})
      elseif crit or amount >= maxHP * 0.2 then
        log("BIG_HIT", {src = srcName, amount = amount, crit = crit and true or false, spell = spell, pct = curPct})
      end
    elseif sub == "SPELL_AURA_APPLIED" then
      local info = {CombatLogGetCurrentEventInfo()}
      if info[15] == "DEBUFF" then
        log("DEBUFF", {name = info[13], src = srcName, pct = curPct})
      end
    end
  elseif sub == "PARTY_KILL" and isMine(srcFlags) then
    if fight then fight.kills = fight.kills + 1 end
    log("KILL", {name = dstName, by = srcName})
  end
end







local viewTicker
local modelInfo
local function plateXY(unit)
  local ok, x, y, w = pcall(function()
    local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
    if not plate or not plate:IsVisible() then return nil end
    local cx, cy = plate:GetCenter()
    if not cx then return nil end
    local s = plate:GetEffectiveScale()
    local W, H = UIParent:GetWidth() * UIParent:GetEffectiveScale(), UIParent:GetHeight() * UIParent:GetEffectiveScale()
    return cx * s / W, 1 - cy * s / H, plate:GetWidth() * s / W
  end)
  if ok then return x, y, w end
end

local function targetAlone(x, y)
  if not (C_NamePlate and C_NamePlate.GetNamePlates) then return false end
  for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
    local u = plate.namePlateUnitToken
    if u and not UnitIsUnit(u, "target") then
      local ox, oy = plateXY(u)

      if ox and math.abs(ox - x) < 0.07 and oy > y - 0.05 and oy < y + 0.22 then return false end
    end
  end
  return true
end

local function watchTarget(name)
  if viewTicker then viewTicker:Cancel() viewTicker = nil end
  if not (C_Timer and C_Timer.NewTicker) then return end
  local n, last, start = 0, -10, GetTime()
  viewTicker = C_Timer.NewTicker(0.5, function()
    local tnow = GetTime()

    local cur = UnitName("target")
    local same = not (issecretvalue and (issecretvalue(cur) or issecretvalue(name))) and cur == name
    if n >= 5 or tnow - start > 60 or not UnitExists("target") or not same or UnitIsDeadOrGhost("target") then
      if viewTicker then viewTicker:Cancel() viewTicker = nil end
      return
    end
    if tnow - last < 3 then return end
    local x, y, w = plateXY("target")
    if x and x > 0.05 and x < 0.95 and y > 0.03 and y < 0.75 and targetAlone(x, y) then
      n, last = n + 1, tnow
      log("TARGET_VIEW", {name = name, x = floor(x * 1000 + 0.5) / 1000, y = floor(y * 1000 + 0.5) / 1000,
        w = w and floor(w * 1000 + 0.5) / 1000 or nil, alone = true})
    end
  end)
end

local function onTarget()
  if not UnitExists("target") then return end
  if not UnitCanAttack("player", "target") then return end
  local sec = issecretvalue
  local name = UnitName("target")
  if sec and sec(name) then name = nil end
  local t = GetTime()
  if name and lastTarget.name == name and (t - (lastTarget.t or 0)) < 20 then return end
  lastTarget.name, lastTarget.t = name, t
  local cls = UnitClassification("target")
  local rec = {
    name = name, level = UnitLevel("target"), classification = cls, ctype = UnitCreatureType("target"),
    dead = UnitIsDeadOrGhost("target") and true or nil, pct = curPct,
  }
  if sec then for k, v in pairs(rec) do if sec(v) then rec[k] = nil end end end
  cls = rec.classification
  pcall(function()
    local guid = UnitGUID and UnitGUID("target")
    local id = guid and guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    rec.npcId = id and tonumber(id) or nil
  end)
  modelInfo(rec, "target", "target")
  log("TARGET", rec)
  if cls == "rare" or cls == "rareelite" or cls == "elite" or cls == "worldboss" then
    flash("target", 1.0)
    watchTarget(name)
  end
end

local function spellNameOf(spellID)
  if not spellID then return nil end
  if GetSpellInfo then
    local name = GetSpellInfo(spellID)
    if name then return name end
  end
  if C_Spell and C_Spell.GetSpellInfo then
    local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
    if ok and type(info) == "table" then return info.name end
    if ok and type(info) == "string" then return info end
  end
  return nil
end



local GATHER_SPELLS = {["Opening"] = "CHEST_OPEN", ["Opening - No Text"] = "CHEST_OPEN", ["Mining"] = "GATHER", ["Herb Gathering"] = "GATHER",
  ["Herbalism"] = "GATHER", ["Skinning"] = "GATHER", ["Lockpicking"] = "GATHER", ["Disenchant"] = "GATHER", ["Fishing"] = "GATHER"}





local EAT_SPELLS = {Food = true, Drink = true, Refreshment = true, ["Food & Drink"] = true}
local eating = {}
local function auraOf(spell)
  for i = 1, 40 do
    local name, dur, exp
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
      local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
      if not a then return nil end
      name, dur, exp = a.name, a.duration, a.expirationTime
    elseif UnitBuff then
      local n, _, _, _, d, x = UnitBuff("player", i)
      if not n then return nil end
      name, dur, exp = n, d, x
    else
      return nil
    end
    if name == spell then return dur, exp end
  end
end
local function watchEat(spell)
  if eating[spell] then return end
  local _, wf0 = auraOf("Well Fed")
  local e = {t0 = now(), g0 = GetTime(), seen = false, wf0 = wf0 or 0}
  eating[spell] = e
  local ticks = 0
  local function tick()
    if eating[spell] ~= e then return end
    ticks = ticks + 1
    local ok, dur, exp = pcall(auraOf, spell)
    if ok and dur then
      e.seen, e.dur, e.exp = true, dur, exp
      if (IsPlayerMoving and IsPlayerMoving()) or (IsFalling and IsFalling()) then e.moving = GetTime() end
      return C_Timer.After(0.25, tick)
    end
    if not e.seen and ticks < 8 then return C_Timer.After(0.25, tick) end
    eating[spell] = nil
    if not e.seen then return end
    local g = GetTime()
    local why
    if UnitAffectingCombat and UnitAffectingCombat("player") then why = "combat"
    elseif e.exp and e.exp > 0 and g >= e.exp - 0.6 then why = "timeout"
    elseif (IsPlayerMoving and IsPlayerMoving()) or (IsFalling and IsFalling()) or (e.moving and g - e.moving < 0.6) then why = "moved"
    else why = "stood" end
    local rec = {spell = spell, dur = floor((g - e.g0) * 10 + 0.5) / 10, full = e.dur and floor(e.dur + 0.5) or nil, why = why}
    C_Timer.After(1.0, function()
      local ok2, _, wf = pcall(auraOf, "Well Fed")
      if ok2 and wf and wf > e.wf0 + 1 then rec.wellFed = true end
      log("EAT_END", rec)
    end)
  end
  C_Timer.After(0.25, tick)
end


local function onCast(unit, _, spellID)
  if unit ~= "player" then return end
  local name = spellNameOf(spellID)
  if not name then return end
  if GATHER_SPELLS[name] then return end
  local notable = curPct <= 50
  if not notable then
    for _, key in ipairs(NOTABLE_CASTS) do
      if name:find(key, 1, true) then notable = true break end
    end
  end
  log("CAST", {spell = name, id = spellID, pct = curPct, inCombat = fight and true or false, notable = notable or nil})
  if EAT_SPELLS[name] and C_Timer then pcall(watchEat, name) end
end


local function onCastSent(unit, target, _, spellID)
  if unit ~= "player" then return end
  local name = spellNameOf(spellID)
  local kind = name and GATHER_SPELLS[name]
  if not kind then return end
  log(kind, {target = target, spell = name, id = spellID})
  if kind == "CHEST_OPEN" then flash("loot", 0.8) end
end



local function questLogEntries()
  local out = {}
  if C_QuestLog and C_QuestLog.GetInfo and C_QuestLog.GetNumQuestLogEntries then
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
      local info = C_QuestLog.GetInfo(i)
      if info then
        out[#out + 1] = {title = info.title, level = info.level, isHeader = info.isHeader, qid = info.questID,
          isComplete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(info.questID) or false, index = i}
      end
    end
  elseif GetNumQuestLogEntries and GetQuestLogTitle then
    for i = 1, GetNumQuestLogEntries() do
      local t, lv, _, isHeader, _, isComplete, _, qid = GetQuestLogTitle(i)
      out[#out + 1] = {title = t, level = lv, isHeader = isHeader, qid = qid, isComplete = isComplete and true or false, index = i}
    end
  end
  return out
end

local function questTitleById(id)
  local ok, title, level = pcall(function()
    for _, e in ipairs(questLogEntries()) do
      if not e.isHeader and e.qid == id then return e.title, e.level end
    end
    return nil, nil
  end)
  if ok then return title, level end
  return nil, nil
end

local function questieModule()
  if not QuestieLoader then return nil end
  local ok, Q = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
  if ok and Q and Q.QueryQuestSingle then return Q end
  return nil
end

local function qget(Q, id, key)

  if type(Q.questKeys) == "table" and Q.questKeys[key] == nil then return nil end
  local ok, v = pcall(Q.QueryQuestSingle, id, key)
  if ok then return v end
  return nil
end

local function questieInfo(id)
  local Q = questieModule()
  if not Q then return nil end
  local name = qget(Q, id, "name")
  if not name then return nil end
  return {
    name = name, nextInChain = qget(Q, id, "nextQuestInChain"), preSingle = qget(Q, id, "preQuestSingle"),
    zoneOrSort = qget(Q, id, "zoneOrSort"), questLevel = qget(Q, id, "questLevel"), requiredLevel = qget(Q, id, "requiredLevel"),
  }
end

local function areaName(areaId)
  if type(areaId) ~= "number" or areaId <= 0 then return nil end
  if C_Map and C_Map.GetAreaInfo then
    local ok, name = pcall(C_Map.GetAreaInfo, areaId)
    if ok and type(name) == "string" then return name end
  end
  return nil
end


local function questGiver(Q, by)
  if type(by) ~= "table" then return nil end
  local kinds = {{"npc", Q.QueryNPCSingle}, {"object", Q.QueryObjectSingle}, {"item", Q.QueryItemSingle}}
  for i, k in ipairs(kinds) do
    local ids = by[i]
    if type(ids) == "table" and ids[1] then
      local name
      if k[2] then
        local ok, v = pcall(k[2], ids[1], "name")
        if ok then name = v end
      end
      return {kind = k[1], id = ids[1], name = name}
    end
  end
  return nil
end

local function listOf(v)
  if type(v) == "table" then return v end
  if type(v) == "number" and v > 0 then return {v} end
  return nil
end


local function questDBInfo(Q, id)
  db.questDB = db.questDB or {}
  local rec = db.questDB[id]
  if rec and rec.v == QDB_VERSION then return rec end
  local name = qget(Q, id, "name")
  if not name then return nil end
  local zone = qget(Q, id, "zoneOrSort")
  rec = {
    v = QDB_VERSION, id = id, name = name, level = qget(Q, id, "questLevel"), reqLevel = qget(Q, id, "requiredLevel"),
    zone = zone, zoneName = areaName(zone), next = qget(Q, id, "nextQuestInChain"),
    pre = listOf(qget(Q, id, "preQuestSingle")), preGroup = listOf(qget(Q, id, "preQuestGroup")),
    exclusiveTo = listOf(qget(Q, id, "exclusiveTo")), children = listOf(qget(Q, id, "childQuests")),
    parent = qget(Q, id, "parentQuest"), breadcrumbFor = qget(Q, id, "breadcrumbForQuestId"), breadcrumbs = listOf(qget(Q, id, "breadcrumbs")),
    objectives = qget(Q, id, "objectivesText"),
    start = questGiver(Q, qget(Q, id, "startedBy")), finish = questGiver(Q, qget(Q, id, "finishedBy")),
    fetched = now(),
  }
  db.questDB[id] = rec
  return rec
end



local function recordChain(startId)
  if not startId or startId == 0 then return nil end
  local Q = questieModule()
  if not Q then return nil end
  local depth = settings.chainDepth or 30
  local me = questDBInfo(Q, startId)
  if not me then return nil end
  for _, p in ipairs(me.pre or {}) do questDBInfo(Q, p) end
  local ids, seen = {startId}, {[startId] = true}
  local cur = me
  for _ = 1, depth do
    local prevId
    for _, p in ipairs(cur.pre or cur.preGroup or {}) do
      local pr = questDBInfo(Q, p)
      if pr and pr.next == cur.id and not seen[p] then prevId = p break end
    end
    if not prevId then break end
    seen[prevId] = true
    tinsert(ids, 1, prevId)
    cur = db.questDB[prevId]
  end
  cur = me
  for _ = 1, depth do
    local n = cur.next
    if type(n) ~= "number" or n <= 0 or seen[n] then break end
    local nr = questDBInfo(Q, n)
    if not nr then break end
    seen[n] = true
    tinsert(ids, n)
    cur = nr
  end
  if #ids < 2 then return nil end
  db.chains = db.chains or {}
  local key = ids[1]
  db.chains[key] = {ids = ids, name = db.questDB[key].name, updated = now()}
  for _, qid in ipairs(ids) do db.questDB[qid].chain = key end
  return key
end


local function recordLogChains(attempt)
  local Q = questieModule()
  local ids = {}
  local okE, entries = pcall(questLogEntries)
  for _, e in ipairs(okE and entries or {}) do
    if not e.isHeader and e.qid and e.qid > 0 then tinsert(ids, e.qid) end
  end
  if not Q then
    if (attempt or 1) < 4 then C_Timer.After(20, function() recordLogChains((attempt or 1) + 1) end) end
    return
  end

  for i, qid in ipairs(ids) do
    C_Timer.After(0.25 * (i - 1), function()
      local key = recordChain(qid)
      if key and db.quests[qid] then db.quests[qid].chainId = key end
    end)
  end
  C_Timer.After(0.25 * #ids + 1, function()
    for _, qid in ipairs(ids) do
      if not (db.questDB and db.questDB[qid]) and (attempt or 1) < 4 then
        C_Timer.After(20, function() recordLogChains((attempt or 1) + 1) end)
        return
      end
    end
  end)
end

local function questRec(id)
  if not id or id == 0 then return nil end
  local q = db.quests[id]
  if not q then
    q = {id = id, firstSeen = now()}
    db.quests[id] = q
  end
  return q
end



local function charKey()
  local name, realm = UnitName("player"), GetRealmName()
  if not name then return "?" end
  return name .. "-" .. (realm or "")
end

local function questChar(q)
  if not q then return nil end
  q.chars = q.chars or {}
  local key = charKey()
  local c = q.chars[key]
  if not c then
    c = {}
    q.chars[key] = c
  end
  return c
end

local function currentNPC()
  return UnitName("npc") or UnitName("questnpc")
end






modelInfo = function(t, unit, how)
  local c = _G.ClipLogCast
  if type(c) == "table" and type(c.probe) == "function" then pcall(c.probe, unit, t, how) end
  return t
end


local function npcInfo(t)
  t = t or {}
  pcall(function()
    local guid = UnitGUID and UnitGUID("npc")
    local kind, id = nil, nil
    if guid then kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)") end
    if kind == "GameObject" then
      t.objId = tonumber(id)
      local c = _G.ClipLogCast
      if type(c) == "table" and c.object then c.object(guid, "dialog", "npc") end
    elseif kind == "Creature" or kind == "Vehicle" then
      t.npcId = tonumber(id)
    end
    local sex = UnitSex and UnitSex("npc")
    t.npcSex = (sex and sex > 1) and sex or nil
    t.npcType = UnitCreatureType and UnitCreatureType("npc") or nil
  end)
  return modelInfo(t, "npc", "dialog")
end



function extra.qtypes(t, id)
  id = tonumber(id)
  if not id or id <= 0 then return t end
  local tbl = _G.ClipLogQuestTypes or {}
  local r = type(tbl) == "table" and tbl[id] or nil
  if type(r) == "table" and r.t ~= nil then
    t.qtype = r.t
    if type(r.m) == "table" and #r.m > 0 then
      local m = {}
      for i, v in ipairs(r.m) do m[i] = v end
      t.qmods = m
    end
  else
    t.qtype_missing = true
  end
  return t
end

local function onQuestDetail(startItem)
  local id = (GetQuestID and GetQuestID()) or 0
  local q = questRec(id)
  local title = GetTitleText and GetTitleText() or nil
  local npc = currentNPC()
  local info = npcInfo({id = id, title = title, npc = npc})
  if q then
    q.title = title or q.title
    q.text = (GetQuestText and GetQuestText()) or q.text
    q.objectives = (GetObjectiveText and GetObjectiveText()) or q.objectives
    q.npc = npc or q.npc
    q.npcId, q.npcSex, q.npcType = info.npcId or q.npcId, info.npcSex or q.npcSex, info.npcType or q.npcType
    q.zone = zoneName()
    q.subzone = GetSubZoneText()
    q.detailSeen = now()
    questChar(q).detailSeen = q.detailSeen
    if not q.chain then q.chain = questieInfo(id) end
    q.chainId = recordChain(id) or q.chainId
  end
  local qq = _G.ClipLogQuest
  if qq and qq.detail then pcall(qq.detail, info, startItem) end
  pcall(extra.qtypes, info, id)
  log("QUEST_DETAIL", info)
end

local scheduleObjectiveSnapshot

local function onQuestAccepted(a, b)
  local id = b or a
  if type(id) ~= "number" then return end
  local title, level = questTitleById(id)
  local q = questRec(id)
  if q then
    q.title = q.title or title
    q.level = level or q.level
    q.accepted = now()
    local c = questChar(q)
    c.accepted = q.accepted
    c.completed = nil
    c.level = UnitLevel and UnitLevel("player") or nil
    if not q.chain then q.chain = questieInfo(id) end
    q.chainId = recordChain(id) or q.chainId
  end
  local rec = {id = id, title = title or (q and q.title), level = level}
  pcall(extra.qtypes, rec, id)
  log("QUEST_ACCEPT", rec)
  flash("quest_accept", 1.0)
  scheduleObjectiveSnapshot(true)
end

local function onQuestProgress()
  local id = (GetQuestID and GetQuestID()) or 0
  local q = questRec(id)
  if q then
    q.progressText = (GetProgressText and GetProgressText()) or q.progressText
    q.title = q.title or (GetTitleText and GetTitleText())
  end
  log("QUEST_PROGRESS_TEXT", npcInfo({id = id, title = q and q.title, npc = currentNPC()}))
end


local function questRewards()
  local out = {items = {}, choices = {}}
  pcall(function()
    for i = 1, (GetNumQuestRewards and GetNumQuestRewards()) or 0 do
      local name, _, count = GetQuestItemInfo("reward", i)
      if name then tinsert(out.items, (count and count > 1) and (name .. " x" .. count) or name) end
    end
    for i = 1, (GetNumQuestChoices and GetNumQuestChoices()) or 0 do
      local name, _, count = GetQuestItemInfo("choice", i)
      if name then tinsert(out.choices, (count and count > 1) and (name .. " x" .. count) or name) end
    end
    out.money = GetRewardMoney and GetRewardMoney() or nil
    out.xp = GetRewardXP and GetRewardXP() or nil
  end)
  return out
end

local function onQuestCompleteScreen()
  local id = (GetQuestID and GetQuestID()) or 0
  local q = questRec(id)
  local rewards = questRewards()
  local info = npcInfo({id = id, npc = currentNPC(), items = rewards.items, choices = rewards.choices, money = rewards.money, xp = rewards.xp})
  if q then
    q.rewardText = (GetRewardText and GetRewardText()) or q.rewardText
    q.title = q.title or (GetTitleText and GetTitleText())
    q.rewards = rewards
    q.finishNpc, q.finishNpcId, q.finishNpcSex = info.npc or q.finishNpc, info.npcId or q.finishNpcId, info.npcSex or q.finishNpcSex
  end
  info.title = q and q.title
  log("QUEST_REWARD_TEXT", info)
end


local function onGetQuestReward(choice)
  local id = (GetQuestID and GetQuestID()) or 0
  local name
  if choice and choice > 0 and GetQuestItemInfo then
    local ok, n = pcall(GetQuestItemInfo, "choice", choice)
    if ok then name = n end
  end
  if name and db.quests[id] then db.quests[id].chosenReward = name end
  log("QUEST_REWARD_CHOICE", {id = id, choice = choice, item = name})
end


local function onItemTextReady()
  local title = (ItemTextGetItem and ItemTextGetItem()) or "?"
  local page = (ItemTextGetPage and ItemTextGetPage()) or 1
  local text = (ItemTextGetText and ItemTextGetText()) or ""
  db.texts = db.texts or {}
  local rec = db.texts[title]
  if not rec then
    rec = {title = title, pages = {}, firstSeen = now(), zone = zoneName(), subzone = GetSubZoneText()}
    db.texts[title] = rec
  end
  rec.pages[page] = text
  rec.creator = (ItemTextGetCreator and ItemTextGetCreator()) or rec.creator
  rec.material = (ItemTextGetMaterial and ItemTextGetMaterial()) or rec.material
  rec.lastSeen = now()
  local more = ItemTextHasNextPage and ItemTextHasNextPage() or false
  log("ITEM_TEXT", {title = title, page = page, chars = #text, more = more and true or nil})
end




local function wideMargin()

  local w, h = UIParent:GetWidth(), UIParent:GetHeight()
  if not w or not h or h <= 0 or w / h <= 16 / 9 + 0.01 then return 0 end
  return (w - h * 16 / 9) / 2
end

local function screenInfo()

  local pw, ph
  if GetPhysicalScreenSize then pw, ph = GetPhysicalScreenSize() end
  return (pw and ph) and (pw .. "x" .. ph) or nil, floor(UIParent:GetEffectiveScale() * 1000 + 0.5) / 1000, floor(wideMargin() + 0.5)
end

local function placeBook()
  local f = ItemTextFrame
  if not settings.bookInView or not f or not f:IsShown() then return end
  if InCombatLockdown and InCombatLockdown() and f.IsProtected and f:IsProtected() then return end
  local margin, left = wideMargin(), f:GetLeft()
  if margin <= 0 or not left then return end
  local k = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
  if left * k >= margin - 0.5 then return end
  local dx, pts = margin / k, {}
  for i = 1, f:GetNumPoints() do pts[i] = {f:GetPoint(i)} end
  f:ClearAllPoints()
  for _, p in ipairs(pts) do f:SetPoint(p[1], p[2], p[3], (p[4] or 0) + dx, p[5] or 0) end
end

local bookHooked = false
local function hookBook()
  if bookHooked or not ItemTextFrame or not ItemTextFrame.HookScript then return end
  bookHooked = true
  local later = function() C_Timer.After(0, function() pcall(placeBook) end) end
  ItemTextFrame:HookScript("OnShow", later)
  if UpdateUIPanelPositions and hooksecurefunc then pcall(hooksecurefunc, "UpdateUIPanelPositions", later) end
end


local function onXP()
  local xp, mx = UnitXP and UnitXP("player"), UnitXPMax and UnitXPMax("player")
  if not xp or not mx or mx <= 0 then return end
  if xp == lastXP and mx == lastXPMax then return end
  local gain
  if lastXP then
    gain = xp - lastXP
    if gain < 0 and lastXPMax then gain = (lastXPMax - lastXP) + xp end
  end
  log("XP", {xp = xp, max = mx, gain = gain, level = UnitLevel("player"), rested = GetXPExhaustion and GetXPExhaustion() or nil})
  lastXP, lastXPMax = xp, mx
end

local function onMoney()
  local m = GetMoney and GetMoney()
  if not m or m == lastMoney then return end
  log("MONEY", {copper = m, delta = lastMoney and (m - lastMoney) or nil})
  lastMoney = m
end



local function flushPos()
  if session and posBufN > 0 then
    session.posLog = session.posLog or {}
    tinsert(session.posLog, table.concat(posBuf, ",", 1, posBufN))
  end
  posBuf, posBufN = {}, 0
end

local function samplePos()
  if not session or not settings.posTrack or not C_Map or not C_Map.GetBestMapForUnit then return end
  local map = C_Map.GetBestMapForUnit("player")
  if not map then return end
  local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
  if not ok or not pos then return end
  local x, y = pos:GetXY()
  if not x or not y then return end
  local xi, yi = floor(x * 10000 + 0.5), floor(y * 10000 + 0.5)
  if lastPos and lastPos[1] == map and math.abs(lastPos[2] - xi) < 8 and math.abs(lastPos[3] - yi) < 8 then return end
  if (session.posSamples or 0) >= (settings.maxPosSamples or 60000) then
    session.posTruncated = true
    return
  end
  local cs = floor((now() - session.start) * 100 + 0.5)
  posBufN = posBufN + 1
  if lastPos and lastPos[1] == map then
    posBuf[posBufN] = format("%d:%d:%d", cs, xi, yi)
  else
    posBuf[posBufN] = format("%d:%d:%d:%d", cs, xi, yi, map)
    db.maps = db.maps or {}
    if not db.maps[map] and C_Map.GetMapInfo then
      local ok2, info = pcall(C_Map.GetMapInfo, map)
      if ok2 and info then db.maps[map] = {name = info.name, type = info.mapType, parent = info.parentMapID} end
    end
  end
  session.posSamples = (session.posSamples or 0) + 1
  lastPos = {map, xi, yi}
  if posBufN >= 200 then flushPos() end
end



local lastIndoors
local function sampleIndoors()
  if not session or not IsIndoors then return end
  local on = IsIndoors() and true or false
  if on == lastIndoors then return end
  lastIndoors = on
  local d = {on = on, subzone = GetSubZoneText()}
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if map then
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
    if ok and pos then
      local x, y = pos:GetXY()
      if x and y then d.map, d.x, d.y = map, floor(x * 10000 + 0.5), floor(y * 10000 + 0.5) end
    end
  end
  log("INDOORS", d)
end




local lastIPos, iposChecked
local function sampleInstancePos()
  if not session or not IsInInstance then return end
  local inInst = IsInInstance()
  if not inInst then
    iposChecked, lastIPos = nil, nil
    return
  end
  local y, x, z, inst
  if UnitPosition then y, x, z, inst = UnitPosition("player") end
  local ok = (x ~= nil and y ~= nil) and true or false
  if not iposChecked then
    iposChecked = true
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    log("IPOS_CHECK", {ok = ok, inst = inst, map = map, zone = zoneName(), subzone = GetSubZoneText()})
  end
  if not ok then return end
  if lastIPos and math.abs(lastIPos[1] - x) < 3 and math.abs(lastIPos[2] - y) < 3 and math.abs(lastIPos[3] - (z or 0)) < 3 then return end
  lastIPos = {x, y, z or 0}
  log("IPOS", {x = floor(x * 10 + 0.5) / 10, y = floor(y * 10 + 0.5) / 10, z = z and floor(z * 10 + 0.5) / 10 or nil, inst = inst})
end

local function posLoop()
  pcall(samplePos)
  pcall(sampleIndoors)
  pcall(sampleInstancePos)
  C_Timer.After(settings.posInterval or 2.0, posLoop)
end



local function sceneContext()
  local c = {zone = zoneName(), subzone = GetSubZoneText()}
  pcall(function()
    c.combat = UnitAffectingCombat and UnitAffectingCombat("player") and true or nil
    c.taxi = UnitOnTaxi and UnitOnTaxi("player") and true or nil
    c.mounted = IsMounted and IsMounted() and true or nil
    c.resting = IsResting and IsResting() and true or nil
    c.indoors = IsIndoors and IsIndoors() and true or nil
    c.swimming = IsSwimming and IsSwimming() and true or nil
    c.zoom = GetCameraZoom and floor(GetCameraZoom() * 10 + 0.5) / 10 or nil
    c.scene = extra.sceneKind()
    if UnitExists and UnitExists("target") then
      c.target, c.targetLevel = UnitName("target"), UnitLevel("target")
    end
    local buffs = {}
    for i = 1, 16 do
      local name
      if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
        name = a and a.name
      elseif UnitBuff then
        name = UnitBuff("player", i)
      end
      if not name then break end
      buffs[#buffs + 1] = name
    end
    c.buffs = (#buffs > 0) and buffs or nil
  end)
  return c
end




local UI_FRAMES = {
  bag = {"ContainerFrame1", "ContainerFrame2", "ContainerFrame3", "ContainerFrame4", "ContainerFrame5", "ElvUI_ContainerFrame", "BagnonInventory1", "ARKINV_Frame1",
    "ContainerFrameCombinedBags"},
  character = {"CharacterFrame"}, spellbook = {"SpellBookFrame", "PlayerSpellsFrame"}, talent = {"TalentFrame", "PlayerTalentFrame"},
  questlog = {"QuestLogFrame"}, menu = {"GameMenuFrame"},
  options = {"InterfaceOptionsFrame", "VideoOptionsFrame", "SettingsPanel", "MacroFrame", "KeyBindingFrame", "AudioOptionsFrame"},
  tradeskill = {"TradeSkillFrame", "CraftFrame", "ProfessionsFrame"}, addon = {"ElvUI_Config", "ElvUI_OptionsUI", "AceConfigDialogFrame", "QuestieConfigFrame",
    "AddonList"},

  editmode = {"EditModeManagerFrame"},
  journal = {"EncounterJournal", "AchievementFrame", "CollectionsJournal", "PVEFrame", "CommunitiesFrame"},


  filmguide = {"FilmGuideFrame", "FilmGuideConfig", "FilmGuideNote", "FilmGuidePlans", "FilmGuideQuests", "FilmGuideLineFrame", "FilmGuideCatalogFrame",
    "FilmGuidePicker", "FilmGuideChooser"},
}



local function uiEvent(kind, open)
  return function()
    if (uiOpen[kind] or false) == open then return end
    uiOpen[kind] = open
    if open then log("UI_OPEN", {kind = kind, npc = currentNPC()}) else log("UI_CLOSE", {kind = kind}) end
  end
end

local function pollFrames()
  for kind, names in pairs(UI_FRAMES) do
    local shown = false
    for _, name in ipairs(names) do
      local f = _G[name]
      if f and f.IsShown and f:IsShown() then shown = true break end
    end
    uiEvent(kind, shown)()
  end
end




local function checkUI()
  local visible = UIParent:IsShown() and (UIParent:GetEffectiveAlpha() or 1) >= 0.2
  if not session or visible ~= uiHidden then return end
  uiHidden = not visible
  local c = sceneContext()
  if uiHidden then c.by = _G.ClipLog_UIBy or (UIParent:IsShown() and "fade" or "key")
  else c.by = _G.ClipLog_UIBy or (extra.uiHiddenBy == "fade" and "fade" or "key") end
  if uiHidden then extra.uiHiddenBy = c.by end
  pcall(function()
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local pos = map and C_Map.GetPlayerMapPosition(map, "player")
    if pos then
      local x, y = pos:GetXY()
      c.map, c.x, c.y = map, x and floor(x * 1000 + 0.5) / 10, y and floor(y * 1000 + 0.5) / 10
    end
    c.npc = currentNPC and currentNPC() or nil
  end)
  if uiHidden then
    uiHiddenAt = now()
    c.how = UIParent:IsShown() and "fade" or "hide"
    log("UI_HIDE", c)
  else
    c.dur = uiHiddenAt and floor((now() - uiHiddenAt) * 10 + 0.5) / 10 or nil
    log("UI_SHOW", c)
  end
end













function ClipLog_KeepDefault() return { "WorldMapFrame", "KerzosQuestLog" } end
do
  local holder = CreateFrame("Frame", "ClipLogKeepHolder")
  local guard, pending = false, false
  local function spanned()
    local m = _G.OffhandMainhandFrame
    if not m or not m.GetLeft or not m:GetLeft() then return false end
    return m:GetRight() - m:GetLeft() < UIParent:GetWidth() - 1
  end
  local function syncHolder()
    holder:ClearAllPoints()
    holder:SetAllPoints(UIParent)
    local sc = UIParent:GetScale()
    if sc and sc > 0 and holder:GetScale() ~= sc then holder:SetScale(sc) end
  end
  local function names()
    local t = ClipLogDB and ClipLogDB.keepFrames
    if type(t) ~= "table" then return ClipLog_KeepDefault() end
    return t
  end
  local hooked = {}
  local function apply()
    local want = spanned() and not (ClipLogDB and ClipLogDB.keepOff)
    syncHolder()
    pending = false
    for _, name in ipairs(names()) do
      local f = _G[name]
      if type(f) == "table" and f.SetParent and f.GetParent and not (f.IsForbidden and f:IsForbidden()) then
        local from, to = UIParent, holder
        if not want then from, to = holder, UIParent end
        if f:GetParent() == from then
          if InCombatLockdown() and f.IsProtected and f:IsProtected() then
            pending = true
          else
            guard = true
            pcall(f.SetParent, f, to)
            guard = false
          end
        end
        if want and not hooked[f] and hooksecurefunc then
          hooked[f] = true
          hooksecurefunc(f, "SetParent", function(self, parent)
            if guard or parent ~= UIParent then return end
            if not spanned() or (ClipLogDB and ClipLogDB.keepOff) then return end
            if InCombatLockdown() and self.IsProtected and self:IsProtected() then pending = true return end
            guard = true
            pcall(self.SetParent, self, holder)
            guard = false
          end)
        end
      end
    end
  end
  ClipLog_KeepApply = apply
  if hooksecurefunc then hooksecurefunc(UIParent, "SetScale", function() pcall(syncHolder) end) end
  for _, ev in ipairs({ "PLAYER_ENTERING_WORLD", "ADDON_LOADED", "PLAYER_REGEN_ENABLED", "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED" }) do
    holder:RegisterEvent(ev)
  end
  holder:SetScript("OnEvent", function(_, ev)
    if ev == "PLAYER_REGEN_ENABLED" and not pending then return end
    pcall(apply)
    if ev == "PLAYER_ENTERING_WORLD" and C_Timer and C_Timer.After then C_Timer.After(3, function() pcall(apply) end) end
  end)
end

local onTakeTaxi, onControlGained

local function uiLoop()
  if session then
    local ok, err = pcall(pollFrames)
    if not ok and not extra.pollWarned then
      extra.pollWarned = true
      warn("pollFrames: " .. tostring(err))
    end
    local taxi = UnitOnTaxi and UnitOnTaxi("player") and true or false
    if taxi and not onTaxi and onTakeTaxi then pcall(onTakeTaxi, nil) end
    if not taxi and onTaxi and onControlGained then pcall(onControlGained) end

    local mounted = not taxi and IsMounted and IsMounted() and true or false
    if mounted ~= extra.wasMounted and not taxi then
      if extra.mountKnown then log("MOUNT", {on = mounted}) end
      extra.wasMounted = mounted
    end
    extra.mountKnown = true
  end
  pcall(checkUI)
  C_Timer.After(0.25, uiLoop)
end


local statusToken = 0
local function showStatus(text, r, g, b, dur)
  if not statusText then return end
  statusToken = statusToken + 1
  local my = statusToken
  statusText:SetTextColor(r or 1, g or 1, b or 1, 1)
  statusText:SetText(text)
  if dur then
    C_Timer.After(dur, function()
      if statusToken ~= my then return end
      if skipOn then statusText:SetTextColor(1, 0.55, 0.1, 1) statusText:SetText("SKIP") else statusText:SetText("") end
    end)
  end
end





local function lastQuestTitle()
  if not session then return nil end
  local ev = session.events
  for i = #ev, math.max(1, #ev - 400), -1 do
    local e = ev[i]
    if (e.e == "QUEST_ACCEPT" or e.e == "QUEST_DETAIL" or e.e == "OBJECTIVE" or e.e == "QUEST_COMPLETE") and e.title then return e.title end
  end
  return nil
end

function ClipLog_Hotkey(kind, text)
  if not session then return end
  if kind == "highlight" then
    log("HIGHLIGHT", {text = text, zone = zoneName(), subzone = GetSubZoneText(), pct = curPct})
    flash("mark", 1.0)
    showStatus("HIGHLIGHT", 1, 0.85, 0.2, 1.5)
  elseif kind == "skip" then
    skipOn = not skipOn
    log(skipOn and "SKIP_START" or "SKIP_END", {text = text})
    flash("mark", 0.6)
    if skipOn then showStatus("SKIP", 1, 0.55, 0.1) else showStatus("SKIP OFF", 0.7, 0.7, 0.7, 1.2) end
  elseif kind == "chapter" then
    log("CHAPTER", {title = (text and text ~= "") and text or nil, quest = lastQuestTitle(), zone = zoneName(), subzone = GetSubZoneText(), level = UnitLevel("player")})
    flash("mark", 1.0)
    showStatus("CHAPTER", 0.5, 0.8, 1, 1.5)
  elseif kind == "scene" then

    local d = extra.fight()
    if d and type(d.orbitToggle) == "function" then pcall(d.orbitToggle, (text and text ~= "") and text or nil)
    else cprint("scene: 궤도 장면은 FilmGuide 로 옮겼어요(/fg orbit) — FilmGuide 가 안 켜져 있음 (install_addon.bat)") end
  end
end



local EXTERNAL = {SHOT_START = true, SHOT_END = true, SHOT_NOTE = true, SHOT_ISSUE = true, CAM_START = true, CAM_END = true, CAM_MOVE = true, CHAR_HIDE = true,


  SCENE_START = true, SCENE_END = true, CAM_SCENE = true, DYNACAM = true, DIALOG_PAGE = true, UI_SKIN = true,


  VOICE = true,

  DIALOG_HOLD = true}
function ClipLog_Mark(e, data)
  if not session or not EXTERNAL[e] then return false end
  local clean = {}
  if type(data) == "table" then
    for k, v in pairs(data) do
      local tv = type(v)
      if type(k) == "string" and k ~= "e" and k ~= "t" and (tv == "string" or tv == "number" or tv == "boolean") then
        if tv == "string" and #v > 200 then

          local n = 200
          while n > 0 and (v:byte(n + 1) or 0) >= 128 and (v:byte(n + 1) or 0) < 192 do n = n - 1 end
          v = v:sub(1, n)
        end
        clean[k] = v
      end
    end
  end
  return log(e, clean) ~= nil
end



ClipLogInternal = {
  log = function(e, data) return log(e, data) end,
  now = function() return now() end,
  live = function() return session ~= nil end,
  settings = function() return settings end,
  session = function() return session end,
  print = function(msg) cprint(msg) end,
  warn = function(msg) warn(msg) end,
  version = VERSION,
  forever = FOREVER,

  db = function() return db end,
  flash = function(kind, dur) flash(kind, dur) end,
  wideMargin = function() return wideMargin() end,
  charKey = function() return charKey() end,
  qtypes = function(t, id) return extra.qtypes(t, id) end,
}

BINDING_HEADER_CLIPLOG = "ClipLog (video markers)"
BINDING_NAME_CLIPLOG_HIGHLIGHT = "Mark highlight"
BINDING_NAME_CLIPLOG_SKIP = "Start / stop boring part (skip)"
BINDING_NAME_CLIPLOG_CHAPTER = "Mark new chapter"
BINDING_NAME_CLIPLOG_SCENE = "Cinematic scene on / off (B-roll)"
BINDING_NAME_CLIPLOG_CLIP = "클립 (나중에 노트 적기)"
BINDING_NAME_CLIPLOG_CLIPBOOK = "클립 노트 창"


local function onFlags(unit)
  if unit and unit ~= "player" then return end
  local a = UnitIsAFK and UnitIsAFK("player") and true or false
  if a == afkOn then return end
  afkOn = a
  log(a and "AFK_START" or "AFK_END", {})
end

local function taxiNodeHere()
  local ok, name = pcall(function()
    for i = 1, (NumTaxiNodes and NumTaxiNodes()) or 0 do
      if TaxiNodeGetType(i) == "CURRENT" then return TaxiNodeName(i) end
    end
    return nil
  end)
  if ok then return name end
  return nil
end

onTakeTaxi = function(slot)
  if onTaxi then return end
  local to
  if slot and TaxiNodeName then
    local ok, n = pcall(TaxiNodeName, slot)
    if ok then to = n end
  end
  onTaxi = true
  local from = taxiNodeHere()
  taxiT0 = now()

  log("TAXI_START", {from = from, to = to, how = slot and "hook" or "poll"})
end

onControlGained = function()
  if onTaxi and not (UnitOnTaxi and UnitOnTaxi("player")) then
    onTaxi = false
    local dur = taxiT0 and floor((now() - taxiT0) * 10 + 0.5) / 10 or nil
    taxiT0 = nil
    log("TAXI_END", {zone = zoneName(), subzone = GetSubZoneText(), dur = dur})
  end
end

local function onQuestTurnedIn(id, xp, money)
  local q = questRec(id)
  if q then
    q.completed = now()
    questChar(q).completed = q.completed
  end
  log("QUEST_COMPLETE", {id = id, title = q and q.title, xp = xp, money = money})
  flash("quest_complete", 1.0)
end

local function onQuestRemoved(id)
  log("QUEST_REMOVED", {id = id, title = db.quests[id] and db.quests[id].title})
end

local function onGreeting()
  local text = GetGreetingText and GetGreetingText() or nil
  log("GREETING", npcInfo({npc = currentNPC(), text = text}))
end


local function onQuestFinished()
  log("QUEST_CLOSE", {npc = currentNPC()})
end

local function onGossipClosed()
  log("GOSSIP_CLOSE", {})
end

local function onGossip()
  local text
  if C_GossipInfo and C_GossipInfo.GetText then
    text = C_GossipInfo.GetText()
  elseif GetGossipText then
    text = GetGossipText()
  end
  local rec = npcInfo({npc = currentNPC(), text = text})
  local qq = _G.ClipLogQuest
  if qq and qq.gossip then pcall(qq.gossip, rec) end
  log("GOSSIP", rec)
end

local function snapshotObjectives(silent)
  local snap = {}

  if not silent then
    local had = false
    if questSnapshot then
      for _ in pairs(questSnapshot) do had = true break end
    end
    if not had then silent = true end
  end
  local ok, err = pcall(function()
    for _, e in ipairs(questLogEntries()) do
      local title, isHeader, isComplete, qid = e.title, e.isHeader, e.isComplete, e.qid
      if not isHeader and qid then
        local boards = {}
        if C_QuestLog and C_QuestLog.GetQuestObjectives then
          for j, o in ipairs(C_QuestLog.GetQuestObjectives(qid) or {}) do boards[j] = {o.text, o.finished, o.type, o.numFulfilled, o.numRequired} end
        elseif GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
          for j = 1, GetNumQuestLeaderBoards(e.index) or 0 do
            local d, ty, dn = GetQuestLogLeaderBoard(j, e.index)
            boards[j] = {d, dn, ty}
          end
        end
        for j, b in ipairs(boards) do
          local desc, done = b[1], b[2]
          local key = qid .. ":" .. j
          snap[key] = desc
          if not silent and questSnapshot and desc and questSnapshot[key] ~= desc then

            local rec = {id = qid, title = title, text = desc, done = done and true or false, otype = b[3], have = b[4], need = b[5]}
            local qq = _G.ClipLogQuest
            if qq and qq.objective then pcall(qq.objective, rec) end
            log("OBJECTIVE", rec)
          end
        end
        local ckey = qid .. ":complete"
        snap[ckey] = isComplete and 1 or 0
        if not silent and questSnapshot and isComplete and questSnapshot[ckey] ~= 1 then
          local rec = {id = qid, title = title}
          local qq = _G.ClipLogQuest
          if qq and qq.ready then pcall(qq.ready, rec) end
          log("QUEST_READY", rec)
        end
      end
    end
  end)
  if ok then
    questSnapshot = snap
    if silent then questSnapshotReady = true end
  else
    warn("objectives: " .. tostring(err))
  end
end

scheduleObjectiveSnapshot = function(silent)
  if not silent then pendingSilent = false end
  if objectivePending then return end
  objectivePending = true
  if silent then pendingSilent = true end
  C_Timer.After(0.5, function()
    objectivePending = false
    local s = pendingSilent
    pendingSilent = true
    snapshotObjectives(s)
  end)
end

local function onSystem(msg)
  if issecretvalue and issecretvalue(msg) then return end
  log("SYSTEM", {msg = msg})
end


function extra.secret(v)
  return issecretvalue ~= nil and issecretvalue(v) and true or false
end


function extra.pattern(fmt, fallback)
  if type(fmt) ~= "string" or fmt == "" then return fallback end
  local p = fmt:gsub("%%%d%$", "%%"):gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
  p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
  return "^" .. p
end


function extra.quality(link, itemId)
  local q = link:match("|cnIQ(%d+):")
  if q then return tonumber(q) end
  local color = link:match("|c%x%x(%x%x%x%x%x%x)|H")
  if color and QUALITY_BY_COLOR[color:lower()] then return QUALITY_BY_COLOR[color:lower()] end
  if itemId and C_Item and C_Item.GetItemQualityByID then
    local ok, v = pcall(C_Item.GetItemQualityByID, itemId)
    if ok and type(v) == "number" then return v end
  end
  if itemId and GetItemInfo then
    local ok, _, _, v = pcall(GetItemInfo, itemId)
    if ok and type(v) == "number" then return v end
  end
  return nil
end

extra.CREATE = extra.pattern(LOOT_ITEM_CREATED_SELF, "^You create: (.+)")

local function onLoot(msg)
  if type(msg) ~= "string" or extra.secret(msg) then return end
  if msg:sub(1, 4) ~= "You " then return end
  local itemId = tonumber(msg:match("|Hitem:(%d+)"))
  local name = msg:match("%[(.-)%]")
  local quality = extra.quality(msg, itemId)
  local n = tonumber(msg:match("|rx(%d+)"))
  local created = msg:match(extra.CREATE) ~= nil
  if created then
    log("CREATE", {item = name, id = itemId, quality = quality, n = n})
  end
  if not quality or quality < 2 then
    if quality == 1 and not created then log("LOOT_COMMON", {item = name, id = itemId, n = n}) end
    return
  end
  local okIcon, icon = pcall(function() return GetItemIcon and GetItemIcon(itemId) or nil end)
  log("LOOT", {item = name, id = itemId, quality = quality, icon = okIcon and icon or nil, msg = msg})
  if quality >= 3 then flash("loot", 1.0) end
end




local function onLootOpened()
  pcall(function()
    if not GetLootSourceInfo or not GetNumLootItems then return end
    local seen = {}
    for slot = 1, GetNumLootItems() do
      local guid = GetLootSourceInfo(slot)
      if type(guid) == "string" and not seen[guid] then
        seen[guid] = true
        local kind, entry = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
        if kind == "GameObject" then
          local items = {}
          for s = 1, GetNumLootItems() do
            local link = GetLootSlotLink and GetLootSlotLink(s)
            local id = link and tonumber(link:match("|Hitem:(%d+)"))
            if id then items[#items + 1] = id end
          end
          log("LOOT_SOURCE", {kind = kind, entry = tonumber(entry), items = items})
          local c = _G.ClipLogCast
          if type(c) == "table" and c.object then c.object(guid, "loot") end
        end
      end
    end
  end)
end


extra.SKILL_UP = extra.pattern(ERR_SKILL_UP_SI, "^Your skill in (.+) has increased to (%d+)")
extra.REP_UP = extra.pattern(FACTION_STANDING_INCREASED, "^Reputation with (.+) increased by (%d+)")
extra.REP_DOWN = extra.pattern(FACTION_STANDING_DECREASED, "^Reputation with (.+) decreased by (%d+)")
extra.XP_KILL = extra.pattern(COMBATLOG_XPGAIN_FIRSTPERSON, "^(.+) dies, you gain (%d+) experience")


function extra.skillList()
  local out = {}
  if GetProfessions and GetProfessionInfo then
    for _, idx in pairs({GetProfessions()}) do
      local name, _, rank, maxRank = GetProfessionInfo(idx)
      if name then out[#out + 1] = name .. " " .. tostring(rank) .. "/" .. tostring(maxRank) end
    end
  elseif GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() do
      local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
      if name and not isHeader and (maxRank or 0) > 1 then out[#out + 1] = name .. " " .. tostring(rank) .. "/" .. tostring(maxRank) end
    end
  end
  return table.concat(out, ", ")
end

function extra.skill(msg)
  if type(msg) ~= "string" or extra.secret(msg) then return end
  local skill, level = msg:match(extra.SKILL_UP)
  log("SKILL_UP", {skill = skill, level = tonumber(level), msg = (not skill) and msg or nil})
end

function extra.faction(msg)
  if type(msg) ~= "string" or extra.secret(msg) then return end
  local faction, n = msg:match(extra.REP_UP)
  local delta = tonumber(n)
  if not faction then
    faction, n = msg:match(extra.REP_DOWN)
    delta = n and -tonumber(n) or nil
  end
  log("REP", {faction = faction, delta = delta, msg = (not faction) and msg or nil})
end


function extra.xpGain(msg)
  if type(msg) ~= "string" or extra.secret(msg) then return end
  local mob, xp = msg:match(extra.XP_KILL)
  if not mob then return end
  log("XP_GAIN", {mob = mob, xp = tonumber(xp), bonus = tonumber((msg:match("%(%+?(%d+) exp")))})
end

function extra.learned(spellID)
  if spellID == extra.lastLearned and now() - extra.lastLearnedAt < 2 then return end
  extra.lastLearned, extra.lastLearnedAt = spellID, now()
  log("LEARNED", {spell = spellNameOf(spellID), id = spellID})
end




extra.gear = {}
extra.STAT_INDEX = {str = 1, agi = 2, sta = 3, int = 4, spi = 5}

function extra.num(v)
  return type(v) == "number" and not extra.secret(v) and v or nil
end

function extra.charStats()
  local s = {}
  for name, i in pairs(extra.STAT_INDEX) do
    local ok, _, v = pcall(UnitStat, "player", i)
    if ok then s[name] = extra.num(v) end
  end
  local okA, _, armor = pcall(UnitArmor, "player")
  if okA then s.armor = extra.num(armor) end
  local okP, base, pos, neg = pcall(UnitAttackPower, "player")
  if okP and extra.num(base) then s.ap = base + (extra.num(pos) or 0) + (extra.num(neg) or 0) end
  local okC, crit = pcall(GetCritChance)
  if okC and extra.num(crit) then s.crit = floor(crit * 100 + 0.5) / 100 end
  local okH, hp = pcall(UnitHealthMax, "player")
  if okH then s.hp = extra.num(hp) end
  local okD, lo, hi = pcall(UnitDamage, "player")
  if okD and extra.num(lo) then s.dmg = {floor(lo), floor(extra.num(hi) or lo)} end
  return s
end

function extra.itemFacts(link)
  if type(link) ~= "string" or extra.secret(link) then return nil end
  local id = tonumber(link:match("|Hitem:(%d+)"))
  local f = {item = link:match("%[(.-)%]"), id = id, quality = extra.quality(link, id)}
  local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
  if getStats then
    local ok, st = pcall(getStats, link)
    if ok and type(st) == "table" then
      local out = {}
      for k, v in pairs(st) do
        if extra.num(v) then out[(tostring(k):gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""))] = v end
      end
      f.stats = out
    end
  end
  local okI, _, _, _, ilvl, _, class, sub, _, loc, icon = pcall(GetItemInfo or (C_Item and C_Item.GetItemInfo), link)
  if okI then f.ilvl, f.type, f.subtype, f.loc, f.icon = extra.num(ilvl), class, sub, loc, extra.num(icon) or icon end
  if C_Item and C_Item.GetDetailedItemLevelInfo then
    local okL, lv = pcall(C_Item.GetDetailedItemLevelInfo, link)
    if okL and extra.num(lv) then f.ilvl = lv end
  end
  return f
end

function extra.gearScan()
  for slot = 1, 19 do
    local ok, link = pcall(GetInventoryItemLink, "player", slot)
    extra.gear[slot] = (ok and type(link) == "string" and not extra.secret(link)) and link or nil
  end
  local ok, s = pcall(extra.charStats)
  extra.statsNow = ok and s or nil
end

function extra.equip(slot, isEmpty)
  local old = extra.gear[slot]
  local okL, link = pcall(GetInventoryItemLink, "player", slot)
  link = (okL and type(link) == "string" and not extra.secret(link)) and link or nil
  extra.gear[slot] = link
  if isEmpty or not session or now() - session.start < 5 or not link then
    C_Timer.After(0.8, function() pcall(extra.gearScan) end)
    return
  end
  local itemId = tonumber(link:match("|Hitem:(%d+)"))
  local rec = log("EQUIP", {slot = slot, item = link:match("%[(.-)%]"), id = itemId, quality = extra.quality(link, itemId)})
  if not rec then return end
  pcall(function()
    rec.new = extra.itemFacts(link)
    rec.old = (old and old ~= link) and extra.itemFacts(old) or nil
    rec.before = extra.statsNow
  end)
  C_Timer.After(0.8, function()
    pcall(function()
      extra.statsNow = extra.charStats()
      rec.after = extra.statsNow
    end)
  end)
end

function extra.achievement(id)
  local ok, _, name, points = pcall(GetAchievementInfo, id)
  log("ACHIEVEMENT", {id = id, name = ok and name or nil, points = ok and points or nil})
end


function extra.emote(msg, sender, _lang, _chan, _target, _flags, _zone, _idx, _base, _langId, _line, guid)
  if type(msg) ~= "string" or extra.secret(msg) or extra.secret(guid) then return end
  if guid ~= playerGUID and sender ~= playerName then return end
  log("EMOTE", {msg = msg})
end



extra.mirrorOn = {}
function extra.mirrorStart(timer, value, maxValue)
  if extra.secret(timer) or extra.mirrorOn[timer] then return end
  extra.mirrorOn[timer] = true
  log("MIRROR", {timer = timer, on = true, sec = type(maxValue) == "number" and floor(maxValue / 1000) or nil})
end
function extra.mirrorStop(timer)
  if extra.secret(timer) or not extra.mirrorOn[timer] then return end
  extra.mirrorOn[timer] = nil
  log("MIRROR", {timer = timer, on = false})
end

function extra.group()
  local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
  if n == extra.groupSize then return end
  extra.groupSize = n
  log("GROUP", {size = n})
end





local function speakerInfo(t, guid)
  pcall(function()
    local byName = type(guid) ~= "string" or guid == ""
    if not byName then
      local id = guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")
      t.npcId = id and tonumber(id) or nil
    end
    if not (UnitGUID and UnitExists) then return end
    if byName and type(t.name) ~= "string" then return end
    local units = {"target", "mouseover", "focus", "npc"}
    if C_NamePlate and C_NamePlate.GetNamePlates then
      for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
        if plate.namePlateUnitToken then units[#units + 1] = plate.namePlateUnitToken end
      end
    end
    for _, u in ipairs(units) do
      local ok, same = pcall(function()
        if not UnitExists(u) then return false end
        if byName then return UnitName(u) == t.name end
        return UnitGUID(u) == guid
      end)
      if ok and same then
        if byName then
          local id = (UnitGUID(u) or ""):match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")
          if not id then return end
          t.npcId, t.idBy = tonumber(id), "name"
        end
        local sex = UnitSex and UnitSex(u)
        t.npcSex = (sex and sex > 1) and sex or nil
        t.npcType = UnitCreatureType and UnitCreatureType(u) or nil
        modelInfo(t, u, "say")
        return
      end
    end
  end)
  return t
end

local function npcSay(kind)

  return function(msg, sender, _lang, _chan, target, _flags, _zone, _idx, _base, _langId, _line, guid)
    log("NPC_SAY", speakerInfo({kind = kind, name = sender, msg = msg, to = (type(target) == "string" and target ~= "") and target or nil}, guid))
  end
end



local function playerChat(kind)


  return function(msg, sender, lang, _chan, _name2, flags, _zone, _idx, _base, _langId, _line, guid)
    if not session or not settings.playerChat then return end
    if issecretvalue and (issecretvalue(msg) or issecretvalue(sender) or issecretvalue(guid)) then
      session.chatSecret = (session.chatSecret or 0) + 1
      return
    end
    if type(msg) ~= "string" or msg == "" then return end
    if (session.chatN or 0) >= (settings.maxChatPerSession or 3000) then
      session.chatDropped = (session.chatDropped or 0) + 1
      return
    end
    local name = sender
    if Ambiguate and type(sender) == "string" and sender ~= "" then name = Ambiguate(sender, "none") end
    local t = {kind = kind, name = name, msg = msg}
    if type(guid) == "string" and guid ~= "" then
      t.guid = guid
      local gk = guid:match("^(%a+)%-")
      if gk ~= "Player" then t.gk = gk end
      if guid == playerGUID then t.self = true end
      if gk == "Player" and GetPlayerInfoByGUID then
        local ok, _, cls, _, race, sex = pcall(GetPlayerInfoByGUID, guid)
        if ok then t.class, t.race, t.sex = cls, race, (type(sex) == "number" and sex > 1) and sex or nil end
      end
    elseif name == playerName then
      t.self = true
    end
    if type(lang) == "string" and lang ~= "" and lang ~= (GetDefaultLanguage and GetDefaultLanguage("player")) then t.lang = lang end
    if type(flags) == "string" and flags ~= "" then t.flags = flags end
    if log("PLAYER_CHAT", t) then session.chatN = (session.chatN or 0) + 1 end
  end
end

local function onLevelUp(level)
  log("LEVEL_UP", {level = level, zone = zoneName()})
  if session then session.level = level end
  C_Timer.After(1.5, function() pcall(extra.gearScan) end)
  flash("level_up", 1.5)
  if settings.screenshotOnLevel and Screenshot then
    C_Timer.After(1.5, function() pcall(Screenshot) end)
  end
end

local function onZone()
  local zone, sub = zoneName(), GetSubZoneText()
  lastSubzone = sub
  if session and (session.zone == nil or session.zone == "") then
    session.zone, session.subzone = zone, sub
  end
  local inInst, instType = false, nil
  if IsInInstance then inInst, instType = IsInInstance() end
  log("ZONE", {zone = zone, subzone = sub, gameTime = extra.gameClock(), instance = (inInst and instType ~= "none") and instType or nil})
  flash("zone", 0.8)
end

local function onSubzone()
  local sub = GetSubZoneText()
  if sub == lastSubzone then return end
  lastSubzone = sub
  log("SUBZONE", {zone = zoneName(), subzone = sub})
end

local function onDeath()
  local f = fight
  if not f and lastFight and (now() - lastFightEnd) < 15 then f = lastFight end
  local names, n = attackerList(f)
  local map, px, py = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"), nil, nil
  if map then
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
    if ok and pos then
      local x, y = pos:GetXY()
      if x and y then px, py = floor(x * 10000 + 0.5) / 10000, floor(y * 10000 + 0.5) / 10000 end
    end
  end
  log("DEATH", {
    map = map, x = px, y = py, hardcore = session and session.hardcore or nil,
    lastTarget = lastTarget.name, lastTargetAgo = lastTarget.t and floor((GetTime() - lastTarget.t) * 10) / 10 or nil,
    localTime = date("%Y-%m-%d %H:%M:%S"),
    zone = zoneName(), subzone = GetSubZoneText(), level = UnitLevel("player"),
    killer = lastDamageSource, attackers = names, nAttackers = n,
    fightDur = f and floor((now() - f.start) * 10) / 10 or nil, inCombat = fight and true or false,
  })
  if session then session.died = true end
  recordHp(0, maxHP)
  flash("death", 3.0)
end

local function onPlayed(total, level)
  if session then
    session.playedTotal = total
    session.playedLevel = level
  end
  log("PLAYED", {total = total, level = level})
end


local function initDB()
  ClipLogDB = ClipLogDB or {}
  db = ClipLogDB
  db.version = DB_VERSION
  db.settings = db.settings or {}
  settings = db.settings
  for k, v in pairs(DEFAULTS) do
    if settings[k] == nil then settings[k] = v end
  end
  if (settings.rev or 0) < 2 then
    settings.clock = false
    settings.rev = 2
  end
  if (settings.rev or 0) < 3 then
    for _, k in ipairs({"sceneAuto", "sceneSpeed", "sceneFar", "sceneOutSec", "sceneMax", "sceneMinPct"}) do settings[k] = nil end
    if (settings.maxEventsPerSession or 0) < 30000 then settings.maxEventsPerSession = 30000 end
    db.flights = nil
    settings.rev = 3
  end
  db.sessions = db.sessions or {}
  db.quests = db.quests or {}
  db.questDB = db.questDB or {}
  db.chains = db.chains or {}
  db.texts = db.texts or {}
  db.maps = db.maps or {}
end

local function pruneSessions(keep)
  keep = keep or settings.keepSessions or 200
  while #db.sessions > keep do
    table.remove(db.sessions, 1)
  end
end






local SV = {LIMIT = 262144, CAM_KINDS = {MOUSE = true, CAM_TURN = true, CAM_CHANGE = true, CAM_ZOOM = true, CAM_DC = true, CAM_RESET = true, UI_ERROR = true}}
extra.sv = SV
ClipLogInternal.sv = SV



function SV.val(v, ref, sign, depth)
  local tv = type(v)
  if tv == "string" or (tv == "number" and v == v) then
    local c = ref[v] or 0
    if sign > 0 then
      ref[v] = c + 1
      return c == 0 and 1 or 0
    end
    if c <= 1 then ref[v] = nil else ref[v] = c - 1 end
    return c == 1 and -1 or 0
  elseif tv == "table" then
    depth = (depth or 0) + 1
    if depth > 40 then return 0 end
    local d, n = 0, #v
    for k, x in pairs(v) do
      if not (type(k) == "number" and k >= 1 and k <= n and k == floor(k)) then d = d + SV.val(k, ref, sign, depth) end
      d = d + SV.val(x, ref, sign, depth)
    end
    return d
  end
  return 0
end


function SV.count(root)
  local ref = {}
  return SV.val(root, ref, 1), ref
end

local function svNote(d, what, first, last, n, freed)
  d.pruneLog = d.pruneLog or {}
  tinsert(d.pruneLog, {at = time(), what = what, id = first, last = last, n = n, freed = freed})
  while #d.pruneLog > 20 do table.remove(d.pruneLog, 1) end
end


function SV.guard(d, current, budget)
  local total, ref = SV.count(d)
  local before = total
  if total <= budget then return before, total end
  local list = d.sessions or {}
  local keepAtLeast = current and 0 or 1
  local summary = {}
  local function mark(key, s, freed)
    local e = summary[key] or {n = 0, freed = 0, first = s.id}
    e.n, e.freed, e.last = e.n + 1, e.freed + freed, s.id
    summary[key] = e
  end

  for _, s in ipairs(list) do
    if total <= budget then break end
    if s ~= current then
      for _, key in ipairs({"hpLog", "posLog"}) do
        local v = s[key]
        if v ~= nil then
          local freed = -(SV.val(v, ref, -1) + SV.val(key, ref, -1))
          s[key] = nil
          total = total - freed
          mark("tracks", s, freed)
        end
      end
    end
  end

  for _, s in ipairs(list) do
    if total <= budget then break end
    if s ~= current and type(s.events) == "table" then
      local kept, freed, removed = {}, 0, 0
      for _, ev in ipairs(s.events) do
        if type(ev) == "table" and SV.CAM_KINDS[ev.e] then
          freed = freed - SV.val(ev, ref, -1)
          removed = removed + 1
        else
          kept[#kept + 1] = ev
        end
      end
      if removed > 0 then
        s.events = kept
        total = total - freed
        mark("cam", s, freed)
      end
    end
  end

  local i = 1
  while total > budget and i <= #list - keepAtLeast do
    local s = list[i]
    if s == current then
      i = i + 1
    else
      local freed = -SV.val(s, ref, -1)
      table.remove(list, i)
      total = total - freed
      mark("sessions", s, freed)
    end
  end
  local names = {tracks = "hpLog+posLog", cam = "camera/mouse/error events", sessions = "whole sessions"}
  local parts = {}
  for _, key in ipairs({"tracks", "cam", "sessions"}) do
    local e = summary[key]
    if e then
      svNote(d, names[key], e.first, e.last, e.n, e.freed)
      parts[#parts + 1] = names[key] .. " x" .. e.n
    end
  end
  if #parts > 0 then
    total = SV.count(d)
    d.pruneNotice = "SavedVariables neared the Lua constant limit (" .. before .. " -> " .. total .. " of " .. SV.LIMIT .. "): dropped " .. table.concat(parts, ", ") .. " from the oldest sessions. /cliplog budget"
    total = SV.count(d)
  end
  return before, total
end


function SV.onSave()
  local before, total = SV.guard(db, session, settings.svBudget or 170000)
  if not SV.loadFailed then
    ClipLogMeta = {sessions = #db.sessions, lastSave = time(), constants = total, limit = SV.LIMIT, version = VERSION}
  end
  return before, total
end


function SV.checkLoad()
  local meta = ClipLogMeta
  local n = (type(ClipLogDB) == "table" and type(ClipLogDB.sessions) == "table") and #ClipLogDB.sessions or 0
  if type(meta) == "table" and (tonumber(meta.sessions) or 0) >= 2 and (n == 0 or n * 3 < meta.sessions) then
    SV.loadFailed = {had = meta.sessions, now = n, lastSave = meta.lastSave, constants = meta.constants}
  end
  return SV.loadFailed
end

function SV.warnLoad()
  local f = SV.loadFailed
  if not f then return end
  local red = "|cffff2020"
  print(red .. "ClipLog WARNING:|r the last save held " .. tostring(f.had) .. " sessions but ClipLogDB loaded with " .. tostring(f.now) .. " (the file probably failed to load, e.g. 'constant table overflow' in Logs/FrameXML.log).")
  print(red .. "Do NOT /logout, /reload or Exit WoW normally - that overwrites ClipLog.lua.|r End the WoW process from Task Manager instead, then copy SavedVariables/ClipLog.lua somewhere safe.")
  print("When the data is safe: /cliplog budget ack  (silences this warning)")
  if UIErrorsFrame and UIErrorsFrame.AddMessage then pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, "ClipLog: saved data failed to load - do NOT log out normally!", 1, 0.1, 0.1) end
end

function SV.statusLine()
  local meta = type(ClipLogMeta) == "table" and ClipLogMeta or {}
  local budget = settings.svBudget or 170000
  local last = db.pruneLog and db.pruneLog[#db.pruneLog]
  cprint("saved-file constants: last save " .. tostring(meta.constants or "?") .. " / " .. SV.LIMIT .. " (" .. (meta.constants and format("%.0f%%", meta.constants * 100 / SV.LIMIT) or "?") .. ")  budget " .. budget
         .. (last and ("  last prune " .. date("%Y-%m-%d %H:%M", last.at) .. " " .. tostring(last.what) .. " x" .. tostring(last.n)) or "")
         .. (SV.loadFailed and "  LOAD FAILED (see warning)" or ""))
end

local function startSession(isReload)
  flushHp()
  flushPos()
  lastHpLogged, lastMaxLogged = nil, nil
  lastPos = nil
  lastIndoors = nil
  lastIPos, iposChecked = nil, nil
  skipOn = false
  if statusText then statusText:SetText("") end
  pruneSessions()
  local keepHp = settings.hpKeepSessions or 30
  for i = 1, #db.sessions - keepHp + 1 do
    db.sessions[i].hpLog = nil
  end
  local keepPos = settings.posKeepSessions or 30
  for i = 1, #db.sessions - keepPos + 1 do
    db.sessions[i].posLog = nil
  end
  local t = now()
  session = {
    id = date("%Y%m%d_%H%M%S"),
    addon = VERSION,
    start = t,
    startLocal = localTimeString(t),
    utcOffsetMin = utcOffsetMinutes(),
    realm = GetRealmName(),
    hardcore = isHardcore(),
    build = GetBuildInfo and (select(2, GetBuildInfo())) or nil,
    iface = IFACE,
    char = UnitName("player"),
    class = select(2, UnitClass("player")),
    race = select(2, UnitRace("player")),
    level = UnitLevel("player"),
    zone = zoneName(),
    subzone = GetSubZoneText(),
    reload = isReload and true or false,
    xp = UnitXP and UnitXP("player") or nil,
    xpMax = UnitXPMax and UnitXPMax("player") or nil,
    rested = GetXPExhaustion and GetXPExhaustion() or nil,
    money = GetMoney and GetMoney() or nil,
    events = {},
  }
  session.client = clientKind(session.hardcore)
  lastXP, lastXPMax, lastMoney = session.xp, session.xpMax, session.money
  tinsert(db.sessions, session)
end

local hooksDone = false
local function installHooks()
  if hooksDone or not hooksecurefunc then return end
  hooksDone = true
  if TakeTaxiNode then pcall(hooksecurefunc, "TakeTaxiNode", function(slot) pcall(onTakeTaxi, slot) end) end
  if GetQuestReward then pcall(hooksecurefunc, "GetQuestReward", function(choice) pcall(onGetQuestReward, choice) end) end
  pcall(hookBook)
  if WorldMapFrame and WorldMapFrame.HookScript then
    WorldMapFrame:HookScript("OnShow", uiEvent("map", true))
    WorldMapFrame:HookScript("OnHide", uiEvent("map", false))
  end
end


local function snapshotCompleted()
  local ids = {}
  if C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then
    for _, id in ipairs(C_QuestLog.GetAllCompletedQuestIDs() or {}) do ids[#ids + 1] = id end
  elseif GetQuestsCompleted then
    for id in pairs(GetQuestsCompleted() or {}) do ids[#ids + 1] = id end
  end
  if #ids == 0 then return end
  table.sort(ids)
  db.completedIds = db.completedIds or {}
  db.completedIds[charKey()] = {at = now(), n = #ids, ids = ids}
end

local function onEnterWorld(isLogin, isReload)
  playerGUID = UnitGUID("player")
  playerName = UnitName("player")
  if isLogin or isReload or not session then
    startSession(isReload)
  end
  local screen, uiScale, wide = screenInfo()
  log("ENTER_WORLD", {login = isLogin and true or false, reload = isReload and true or false, zone = zoneName(), subzone = GetSubZoneText(),
                      xp = UnitXP and UnitXP("player") or nil, xpMax = UnitXPMax and UnitXPMax("player") or nil, money = GetMoney and GetMoney() or nil,
                      screen = screen, uiScale = uiScale, wideMargin = wide > 0 and wide or nil, gameTime = extra.gameClock()})
  lastSubzone = GetSubZoneText()
  if isLogin or isReload then
    if SV.loadFailed then
      C_Timer.After(3.0, SV.warnLoad)
      C_Timer.After(25.0, SV.warnLoad)
    end
    if db.pruneNotice then
      local msg = db.pruneNotice
      db.pruneNotice = nil
      C_Timer.After(4.0, function() cprint(msg) end)
    end
  end
  onHealth()
  installHooks()
  C_Timer.After(6.0, function() pcall(extra.serverTick) end)

  C_Timer.After(2.0, function()
    if marker and not extra.moving and extra.markerHost() ~= extra.markerHostUsed then applyLayout() end
  end)
  C_Timer.After(3.0, function() pcall(extra.gearScan) end)
  afkOn = UnitIsAFK and UnitIsAFK("player") and true or false
  if not posLoopStarted then
    posLoopStarted = true
    C_Timer.After(1.0, posLoop)
  end
  if not uiLoopStarted then
    uiLoopStarted = true
    C_Timer.After(1.0, uiLoop)

    UIParent:HookScript("OnHide", function() pcall(checkUI) end)
    UIParent:HookScript("OnShow", function() pcall(checkUI) end)
  end
  if not syncLoopStarted then
    syncLoopStarted = true
    C_Timer.After(40 + math.random(0, 20), syncLoop)
  end
  if isLogin or isReload then C_Timer.After(15.0, function() recordLogChains(1) end) end
  if isLogin or isReload then C_Timer.After(5.0, function() pcall(snapshotCompleted) end) end
  if settings.autoLog then
    pcall(function()
      if LoggingCombat and not LoggingCombat() then LoggingCombat(true) end
      if LoggingChat and not LoggingChat() then LoggingChat(true) end
    end)
  end
  C_Timer.After(2.0, function() snapshotObjectives(true) end)
  if isLogin or isReload then
    C_Timer.After(3.0, function()
      local ok, list = pcall(extra.skillList)
      if ok and list ~= "" then log("SKILLS", {list = list}) end
    end)
  end
  pcall(extra.group)
  C_Timer.After(6.0, function() if RequestTimePlayed then pcall(RequestTimePlayed) end end)
  syncFlash()
end

local function onLogout()
  flushHp()
  flushPos()
  if session then
    local t = now()
    session["end"] = t
    session.endLocal = localTimeString(t)
  end  local ok, err = pcall(SV.onSave)
  if not ok then warn("budget guard: " .. tostring(err)) end
end


local handlers = {
  PLAYER_ENTERING_WORLD = onEnterWorld,
  PLAYER_LOGOUT = onLogout,
  UNIT_HEALTH = function(unit) if unit == "player" then onHealth() end end,
  UNIT_MAXHEALTH = function(unit) if unit == "player" then onHealth() end end,
  PLAYER_REGEN_DISABLED = onCombatStart,
  PLAYER_REGEN_ENABLED = onCombatEnd,
  COMBAT_LOG_EVENT_UNFILTERED = onCombatLog,
  PLAYER_TARGET_CHANGED = onTarget,
  LOOT_OPENED = onLootOpened,
  UNIT_SPELLCAST_SUCCEEDED = onCast,
  UNIT_SPELLCAST_SENT = onCastSent,
  PLAYER_LEVEL_UP = onLevelUp,
  ZONE_CHANGED_NEW_AREA = onZone,
  ZONE_CHANGED = onSubzone,
  ZONE_CHANGED_INDOORS = onSubzone,
  PLAYER_DEAD = onDeath,
  PLAYER_ALIVE = function() log("ALIVE", {pct = curPct}) end,
  PLAYER_UNGHOST = function() log("UNGHOST", {}) end,
  TIME_PLAYED_MSG = onPlayed,
  QUEST_DETAIL = onQuestDetail,
  QUEST_ACCEPTED = onQuestAccepted,
  QUEST_PROGRESS = onQuestProgress,
  QUEST_COMPLETE = onQuestCompleteScreen,
  QUEST_TURNED_IN = onQuestTurnedIn,
  QUEST_REMOVED = onQuestRemoved,
  QUEST_GREETING = onGreeting,
  QUEST_FINISHED = onQuestFinished,
  GOSSIP_SHOW = onGossip,
  GOSSIP_CLOSED = onGossipClosed,
  QUEST_LOG_UPDATE = function() scheduleObjectiveSnapshot(false) end,
  CHAT_MSG_SYSTEM = onSystem,
  CHAT_MSG_LOOT = onLoot,
  CHAT_MSG_MONSTER_SAY = npcSay("say"),
  CHAT_MSG_MONSTER_YELL = npcSay("yell"),
  CHAT_MSG_MONSTER_EMOTE = npcSay("emote"),
  CHAT_MSG_MONSTER_WHISPER = npcSay("whisper"),

  CHAT_MSG_SAY = playerChat("say"),
  CHAT_MSG_YELL = playerChat("yell"),
  LOADING_SCREEN_ENABLED = function() log("LOADING", {on = true}) end,
  LOADING_SCREEN_DISABLED = function() log("LOADING", {on = false}) end,

  ITEM_TEXT_READY = function()
    hookBook()
    C_Timer.After(0, function() pcall(placeBook) end)
    onItemTextReady()
  end,
  ITEM_TEXT_CLOSED = function() log("ITEM_TEXT_CLOSE", {}) end,
  PLAYER_XP_UPDATE = function(unit) if unit == nil or unit == "player" then onXP() end end,
  PLAYER_MONEY = onMoney,
  PLAYER_FLAGS_CHANGED = onFlags,
  PLAYER_CONTROL_GAINED = function() C_Timer.After(0.5, onControlGained) end,
  MERCHANT_SHOW = uiEvent("vendor", true), MERCHANT_CLOSED = uiEvent("vendor", false),
  TRAINER_SHOW = uiEvent("trainer", true), TRAINER_CLOSED = uiEvent("trainer", false),
  BANKFRAME_OPENED = uiEvent("bank", true), BANKFRAME_CLOSED = uiEvent("bank", false),
  MAIL_SHOW = uiEvent("mail", true), MAIL_CLOSED = uiEvent("mail", false),
  AUCTION_HOUSE_SHOW = uiEvent("auction", true), AUCTION_HOUSE_CLOSED = uiEvent("auction", false),
  TAXIMAP_OPENED = uiEvent("flightmap", true), TAXIMAP_CLOSED = uiEvent("flightmap", false),
  TRADE_SKILL_SHOW = uiEvent("tradeskill", true), TRADE_SKILL_CLOSE = uiEvent("tradeskill", false),
  CRAFT_SHOW = uiEvent("tradeskill", true), CRAFT_CLOSE = uiEvent("tradeskill", false),

  PLAYER_UPDATE_RESTING = function() log("RESTING", {on = IsResting and IsResting() and true or false, subzone = GetSubZoneText()}) end,

  CHAT_MSG_SKILL = extra.skill,
  CHAT_MSG_COMBAT_FACTION_CHANGE = extra.faction,
  CHAT_MSG_COMBAT_XP_GAIN = extra.xpGain,
  LEARNED_SPELL_IN_SKILL_LINE = extra.learned,
  LEARNED_SPELL_IN_TAB = extra.learned,
  PLAYER_EQUIPMENT_CHANGED = extra.equip,
  ACHIEVEMENT_EARNED = extra.achievement,
  CHAT_MSG_TEXT_EMOTE = extra.emote,
  CHAT_MSG_EMOTE = extra.emote,
  MIRROR_TIMER_START = extra.mirrorStart,
  MIRROR_TIMER_STOP = extra.mirrorStop,
  GROUP_ROSTER_UPDATE = extra.group,
}


extra.OPTIONAL = {CRAFT_SHOW = true, CRAFT_CLOSE = true, LEARNED_SPELL_IN_SKILL_LINE = true, LEARNED_SPELL_IN_TAB = true,
  ACHIEVEMENT_EARNED = true}



local PRIVATE_CHAT = {"CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_BN_WHISPER_INFORM",
  "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER",
  "CHAT_MSG_RAID_WARNING", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER", "CHAT_MSG_CHANNEL", "CHAT_MSG_COMMUNITIES_CHANNEL",
  "CHAT_MSG_AFK", "CHAT_MSG_DND", "CHAT_MSG_IGNORED", "CHAT_MSG_BN_INLINE_TOAST_BROADCAST"}
for _, ev in ipairs(PRIVATE_CHAT) do handlers[ev] = nil end
if not FOREVER then handlers.CHAT_MSG_SAY, handlers.CHAT_MSG_YELL = nil, nil end

frame:SetScript("OnEvent", function(self, event, ...)
  if event == "ADDON_LOADED" then
    if ... == ADDON_NAME then
      t0wall, t0tick = time(), GetTime()
      pcall(SV.checkLoad)
      initDB()
      createMarker()
      applyLayout()
      self:UnregisterEvent("ADDON_LOADED")
      local unitOnly = {UNIT_HEALTH = true, UNIT_MAXHEALTH = true, UNIT_SPELLCAST_SUCCEEDED = true, UNIT_SPELLCAST_SENT = true}
      for ev, fn in pairs(handlers) do
        local ok = false

        if ev == "COMBAT_LOG_EVENT_UNFILTERED" and not CombatLogGetCurrentEventInfo then ok = true end
        if unitOnly[ev] and self.RegisterUnitEvent then
          ok = pcall(self.RegisterUnitEvent, self, ev, "player")
        end
        if not ok then ok = pcall(self.RegisterEvent, self, ev) end
        if not ok and not extra.OPTIONAL[ev] then warn("event not available: " .. ev) end
      end
    end
    return
  end
  local fn = handlers[event]
  if fn then
    local ok, err = pcall(fn, ...)
    if not ok then warn(event .. ": " .. tostring(err)) end
  end
end)
frame:RegisterEvent("ADDON_LOADED")


local function countQuests()
  local n = 0
  for _ in pairs(db.quests) do n = n + 1 end
  return n
end

local function status()
  pcall(SV.statusLine)
  cprint("v" .. VERSION .. "  session " .. (session and session.id or "none") .. "  events " .. (session and #session.events or 0) .. "  hp samples " .. (session and session.hpSamples or 0) .. "  quests " .. countQuests() .. "  sessions " .. #db.sessions)
  cprint("markers " .. (settings.markers and "on" or "off") .. "  colors " .. (settings.colorMarkers and "on" or "off") .. "  sync ~" .. (settings.syncEvery or 0) .. "s  clock " .. (settings.clock and "on" or "off") .. "  pos " .. settings.markerAnchor .. " " .. settings.markerX .. " " .. settings.markerY
         .. ((marker and extra.markerHostUsed and extra.markerHostUsed ~= UIParent) and " of the game screen (Offhand)" or "") .. "  size " .. settings.markerSize)
  local cam = ClipLogInternal.status
  if type(cam) == "function" then pcall(cam) end
  cprint("scenes: " .. (extra.fight() and ("FightCam " .. tostring(extra.sceneKind() or "idle")) or "FilmGuide not loaded (orbit / combat cinematic live in FilmGuide FightCam now)"))
  local srv = session and session.srvLog
  cprint("server time " .. (srv and (#srv .. " samples, this PC " .. format("%+.2f", extra.srvDiff or 0) .. "s from the server") or (GetServerTime and "no sample yet" or "not available")))
  local cl = (LoggingCombat and LoggingCombat()) and "on" or "off"
  local ch = (LoggingChat and LoggingChat()) and "on" or "off"
  cprint("combat log " .. cl .. "  chat log " .. ch .. "  warnings " .. #warnings)
  cprint("player chat " .. (not FOREVER and "off (Forever only)" or (settings.playerChat and "on" or "off")) .. " " .. (session and session.chatN or 0) .. " this session"
         .. ((session and session.chatDropped) and ("  dropped " .. session.chatDropped) or "") .. ((session and session.chatSecret) and ("  protected " .. session.chatSecret) or ""))
  local nq, nc, nt = 0, 0, 0
  for _ in pairs(db.questDB or {}) do nq = nq + 1 end
  for _ in pairs(db.chains or {}) do nc = nc + 1 end
  for _ in pairs(db.texts or {}) do nt = nt + 1 end
  cprint("quest info " .. nq .. "  chains " .. nc .. "  texts " .. nt .. "  pos " .. (settings.posTrack and "on" or "off") .. " samples " .. (session and session.posSamples or 0)
         .. "  questie " .. (questieModule() and "yes" or "no") .. (skipOn and "  SKIP ON" or ""))
  local screen, uiScale, wide = screenInfo()
  cprint("screen " .. (screen or "?") .. "  ui scale " .. uiScale .. (wide > 0 and ("  wider than 16:9 (" .. wide .. " each side), book window " .. (settings.bookInView and "moved in" or "not moved")) or "  16:9"))
  for i = 1, math.min(#warnings, 5) do cprint("  warning: " .. warnings[i]) end
end

local function runTest()
  cprint("test: sample markers every 1.5s (level_up, low_health, quest_accept, quest_complete, loot, target, death)")
  local seq = {"level_up", "low_health", "quest_accept", "quest_complete", "loot", "target", "death"}
  for i, kind in ipairs(seq) do
    C_Timer.After(1.5 * i, function()
      flash(kind, 1.0)
      log("TEST", {kind = kind, test = true})
      if i == #seq then cprint("test done; " .. (session and #session.events or 0) .. " events in session") end
    end)
  end
end

local function resetDB()
  wipe(db.sessions)
  wipe(db.quests)
  db.questDB, db.chains, db.texts, db.maps = {}, {}, {}, {}
  session = nil
  startSession(false)
  cprint("database reset (settings kept)")
end

SLASH_CLIPLOG1 = "/cliplog"
SlashCmdList["CLIPLOG"] = function(msg)
  msg = msg or ""
  local cmd, rest = msg:match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  rest = rest or ""
  if cmd == "" or cmd == "status" then
    status()
  elseif cmd == "test" then
    runTest()
  elseif cmd == "note" then
    log("NOTE", {text = rest})
    flash("note", 1.5)
    cprint("note saved: " .. rest)
  elseif cmd == "scene" or cmd == "scenetest" or cmd == "sceneauto" or cmd == "scenespeed" or cmd == "scenefar" or cmd == "scenemax" or cmd == "sceneminpct" then

    local d = extra.fight()
    if cmd == "scene" and rest ~= "stop" then ClipLog_Hotkey("scene", rest)
    elseif cmd == "scene" and d and d.orbitStop then pcall(d.orbitStop, "slash")
    else cprint("장면 명령은 FilmGuide 로 옮겼어요: /fg orbit [메모] · /fg fight stop · /fg fight test (비행 자동 촬영은 없앰)") end
  elseif ClipLogInternal.slash and ClipLogInternal.slash[cmd] then

    local ok, err = pcall(ClipLogInternal.slash[cmd], rest)
    if not ok then cprint(cmd .. ": " .. tostring(err)) end
  elseif cmd == "mark" then
    log("MARK", {text = rest ~= "" and rest or nil})
    flash("mark", 1.5)
    cprint("marked")
  elseif cmd == "keep" then
    local arg = (msg or ""):match("^%s*%S+%s+(%S+)")
    if arg == "off" or arg == "on" then
      ClipLogDB.keepOff = (arg == "off") or nil
    elseif arg then
      local t = ClipLogDB.keepFrames
      if type(t) ~= "table" then t = ClipLog_KeepDefault(); ClipLogDB.keepFrames = t end
      local at
      for i, n in ipairs(t) do if n == arg then at = i end end
      if at then
        local f = _G[arg]
        table.remove(t, at)
        if type(f) == "table" and f.GetParent and f:GetParent() == ClipLogKeepHolder and not (InCombatLockdown() and f:IsProtected()) then f:SetParent(UIParent) end
      elseif type(_G[arg]) == "table" and _G[arg].SetParent then
        t[#t + 1] = arg
      else
        print("|cff66ccffClipLog|r no frame named " .. arg)
      end
    end
    ClipLog_KeepApply()
    local list = {}
    for _, n in ipairs(type(ClipLogDB.keepFrames) == "table" and ClipLogDB.keepFrames or ClipLog_KeepDefault()) do
      local f = _G[n]
      list[#list + 1] = n .. ((type(f) == "table" and f.GetParent and f:GetParent() == ClipLogKeepHolder) and " (kept)" or " (not kept)")
    end
    print("|cff66ccffClipLog|r stays when the UI is hidden" .. (ClipLogDB.keepOff and " [OFF]" or "") .. ": " .. table.concat(list, ", ") .. "   -  /cliplog keep FrameName | off | on")
  elseif cmd == "move" then
    extra.setMoving(not extra.moving)
  elseif cmd == "pos" and rest:lower() == "reset" then
    settings.markerAnchor, settings.markerX, settings.markerY = DEFAULTS.markerAnchor, DEFAULTS.markerX, DEFAULTS.markerY
    applyLayout()
    setBox(true)
    cprint("marker back to " .. settings.markerAnchor .. " " .. settings.markerX .. " " .. settings.markerY .. " (box shown; /cliplog box to hide)")
  elseif cmd == "pos" then
    local x, y = rest:match("(-?%d+)%s+(-?%d+)")
    if x then
      settings.markerX, settings.markerY = tonumber(x), tonumber(y)
      applyLayout()
      setBox(true)
      cprint("marker at " .. settings.markerAnchor .. " " .. x .. " " .. y .. " (box shown; /cliplog box to hide)")
    else
      cprint("usage: /cliplog pos X Y   (offsets from " .. settings.markerAnchor .. ")")
    end
  elseif cmd == "anchor" then
    settings.markerAnchor = rest:upper()
    applyLayout()
    setBox(true)
  elseif cmd == "size" then
    settings.markerSize = tonumber(rest) or 20
    applyLayout()
  elseif cmd == "box" then
    setBox(not boxMode)
    cprint("box " .. (boxMode and "shown" or "hidden"))
  elseif cmd == "markers" then
    settings.markers = (rest ~= "off")
    cprint("markers " .. (settings.markers and "on" or "off"))
  elseif cmd == "clock" then
    settings.clock = (rest ~= "off")
    applyLayout()
    cprint("clock " .. (settings.clock and "on" or "off"))
  elseif cmd == "screenshot" then
    settings.screenshotOnLevel = (rest ~= "off")
    cprint("screenshot on level up " .. (settings.screenshotOnLevel and "on" or "off"))
  elseif cmd == "reset" then
    resetDB()
  elseif cmd == "budget" then
    local a = rest:lower()
    if a == "ack" then
      SV.loadFailed = nil
      ClipLogMeta = {sessions = #db.sessions, lastSave = time(), constants = 0, limit = SV.LIMIT, version = VERSION}
      cprint("load warning cleared")
    elseif tonumber(a) then
      settings.svBudget = math.max(20000, math.min(240000, floor(tonumber(a))))
      cprint("budget set to " .. settings.svBudget)
    elseif a == "prune" then
      local before, total = SV.guard(db, session, settings.svBudget or 170000)
      cprint("constants " .. before .. " -> " .. total)
    end
    local n = SV.count(db)
    cprint("constants now " .. n .. " / " .. SV.LIMIT .. " (" .. format("%.0f%%", n * 100 / SV.LIMIT) .. ")  budget " .. (settings.svBudget or 170000) .. "  - /cliplog budget [N | prune | ack]")
    pcall(SV.statusLine)
  elseif cmd == "prune" then
    pruneSessions(tonumber(rest) or 20)
    cprint("sessions kept: " .. #db.sessions)
  elseif cmd == "hl" or cmd == "highlight" then
    ClipLog_Hotkey("highlight", rest ~= "" and rest or nil)
  elseif cmd == "skip" then
    ClipLog_Hotkey("skip", rest ~= "" and rest or nil)
  elseif cmd == "chapter" then
    ClipLog_Hotkey("chapter", rest)
  elseif cmd == "colors" then
    settings.colorMarkers = (rest == "on")
    cprint("colored event flashes " .. (settings.colorMarkers and "on" or "off") .. " (white sync flashes always on while markers are on)")
  elseif cmd == "sync" then
    settings.syncEvery = tonumber(rest) or 60
    cprint("sync pulse every ~" .. settings.syncEvery .. "s" .. (settings.syncEvery == 0 and " (off)" or ""))
  elseif cmd == "chat" then
    settings.playerChat = (rest ~= "off")
    cprint("public player chat (/say /yell) " .. (settings.playerChat and "on" or "off") .. (FOREVER and "" or " (recorded on Forever only)")
           .. " - whispers, party, guild, raid and channels are never recorded")
  elseif cmd == "book" then
    settings.bookInView = (rest ~= "off")
    cprint("book window inside the centered 16:9 part " .. (settings.bookInView and "on" or "off (takes effect when it opens next)"))
  elseif cmd == "track" then
    settings.posTrack = (rest ~= "off")
    cprint("position track " .. (settings.posTrack and "on" or "off"))
  elseif cmd == "chain" then

    local id = tonumber(rest)
    if id then
      local key = recordChain(id)
      local c = key and db.chains[key]
      if c then
        local names = {}
        for _, qid in ipairs(c.ids) do tinsert(names, qid .. (qid == id and "*" or "")) end
        cprint("chain " .. (c.name or "?") .. ": " .. table.concat(names, " > "))
      else
        cprint("no chain for quest " .. id .. (questieModule() and "" or " (Questie not loaded)"))
      end
    else
      recordLogChains(4)
      local nc = 0
      for _ in pairs(db.chains or {}) do nc = nc + 1 end
      cprint("chains saved: " .. nc)
    end
  else
    cprint("commands: status | test | note <text> | mark | hl | skip | chapter [title] | chain [questId] | hide | show | char | cam on/off | mouse on/off | apitest | camreset | track on/off | chat on/off | book on/off | move | pos X Y | pos reset | anchor TOPRIGHT | size N | box | markers on/off | colors on/off | sync N | clock on/off | screenshot on/off | reset | prune N")
    cprint("key bindings: Esc > Key Bindings > ClipLog (highlight / skip / chapter)")
  end
end
