-- RavenW2S: overlay zones (Zones API v2). Lua creates/removes zones only;
-- all per-frame work (position, angle, inside test, drawing) is inside the DLL.

local G, LAST, BEFORE, DUMP_N
local SEP = string.char(1)

local function gate()
  if G then return G end
  for _, n in ipairs({ "RavenEraGate", "RavenEra_S1", "GetTaxiBenchmarkMode" }) do
    local f = _G[n]
    if type(f) == "function" then
      local ok, code = pcall(f, "GetVersion")
      if ok and code == 0 then G = f; return G end
    end
  end
  return nil
end

-- Some bosses (e.g. Princess Theradras) report reaction 2 but lack the
-- attackable descriptor bit that IsHostile/HostileFastN currently gate on.
-- Fall back to the reaction value so self-AoE/target/ground filters still see
-- hostile casters until the DLL is fixed; harmless once IsHostile is correct.
local function hostileHex(gp, hx)
  if not hx or hx == "" then return false end
  if gp("IsHostile", hx) then return true end
  local r = tonumber(gp("ReactionN", hx))
  return r ~= nil and r <= 3
end

local function hostileFastHex(gp, hx)
  if not hx or hx == "" then return false end
  if gp("HostileFastN", hx) then return true end
  local r = tonumber(gp("ReactionN", hx))
  return r ~= nil and r <= 3
end

local function say(m) DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffz|r " .. tostring(m)) end
local function num(v, d) local n = tonumber(v); return n or d end

local function guidOf(token)
  local g = gate(); if not g then return nil end
  local ok, guid = g("UnitGuidN", token)
  if ok and guid and guid ~= "" and guid ~= "0" then return tostring(guid) end
  return nil
end

local function posOf(token)
  local g = gate(); if not g then return nil end
  local ok, x, y, z = g("UnitPosN", token)
  if ok and x and y then return x, y, (z or 0) end
  return nil
end

local ZONE_SPELLS = {
  -- ???????? ?? database.ravencraft.io (?????? ?????, ???????????? ???)
  [1543]  = { kind = 0, r = 10, ttl = 30 },   -- Flare
  [13809] = { kind = 0, r = 2,  ttl = 60 },   -- Frost Trap
  [1499]  = { kind = 0, r = 2,  ttl = 60 },   -- Freezing Trap
  [10]    = { kind = 0, r = 8,  ttl = 8  },   -- Blizzard
  [5740]  = { kind = 0, r = 8,  ttl = 8  },   -- Rain of Fire r1
  [11677] = { kind = 0, r = 8,  ttl = 8  },   -- Rain of Fire r2+
  [11678] = { kind = 0, r = 8,  ttl = 8  },
  [2120]  = { kind = 0, r = 5,  ttl = 8  },   -- Flamestrike
  [2121]  = { kind = 0, r = 5,  ttl = 8  },
  [20296] = { kind = 0, r = 5,  ttl = 8  },   -- Flamestrike (???)
  [1449]  = { kind = 0, r = 10, ttl = 3  },   -- Arcane Explosion
  [21073] = { kind = 0, r = 10, ttl = 3  },
  [1949]  = { kind = 0, r = 10, ttl = 15 },   -- Hellfire
}
local ZONE_DEFAULT = { kind = 0, r = 8, ttl = 4 }

  -- События выключены: зоны только вручную (/z circle|cone).
-- Когда снова понадобится связка CLEU+лужа: /z events on
RW2S_EVENTS = false
RW2S_AUTO = false
RW2S_ENEMY = false
-- отладка: не пропускать СВОИ касты (проверка двухфазного скана на Flare)
RW2S_SELFCAST = false

--      (  1..16):   
--  ( Flare ,  )      TTL.
local autoNext = 1
local function slotFor(id)
  local s = autoNext
  autoNext = autoNext % 16 + 1
  return s
end

local function setZone(id, kind, radius, angle, fm, ttl, guid, x, y, z)
  local g = gate(); if not g then say("no gate") return end
  local parts = { string.format("kind=%d", kind), string.format("r=%.1f", radius),
                  string.format("ttl=%.1f", ttl or 0), string.format("fm=%d", fm or 0),
                  "c=0.25,1.0,0.35,0.55", "ci=1.0,0.15,0.15,0.85" }
  if kind == 1 then parts[#parts + 1] = string.format("a=%.0f", angle or 90) end
  if guid then parts[#parts + 1] = "anchor=1"; parts[#parts + 1] = "g=" .. guid end
  if x then
    parts[#parts + 1] = string.format("x=%.2f", x)
    parts[#parts + 1] = string.format("y=%.2f", y)
    parts[#parts + 1] = string.format("z=%.2f", z or 0)
  end
  if fm == 2 then parts[#parts + 1] = "t=target" end
  local ok, err = g("ZoneSetN", tostring(id) .. SEP .. table.concat(parts, ";"))
  say(string.format("zone %d: ok=%s %s", id, tostring(ok), tostring(err)))
  if ok then LAST = { id = id, kind = kind, radius = radius, angle = angle, fm = fm, ttl = ttl or 0 } end
end

local function nearbySet(radius)
  local g = gate(); if not g then return {} end
  local px, py, pz = posOf("player")
  if not px then return {} end
  local n, list = g("ObjNearbyN", string.format("%.2f%s%.2f%s%.2f%s%.2f", px, SEP, py, SEP, pz, SEP, radius or 25))
  local set = {}
  for guid, x, y, z in tostring(list):gmatch("(%x+):([-%d%.]+):([-%d%.]+):([-%d%.]+)") do
    set[guid] = { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
  end
  return set
end

SLASH_ZONES1 = "/z"
SlashCmdList["ZONES"] = function(msg)
  local g = gate(); if not g then say("no gate") return end
  local cmd, rest = tostring(msg or ""):match("^(%S*)%s*(.*)$")
  cmd = (cmd or ""):lower()
  if cmd == "cone" then
    local r, a, t = rest:match("([-%d%.]+)%s*([-%d%.]+)%s*([-%d%.]*)")
    local guid, x, y, z = guidOf("target"), posOf("target")
    setZone(1, 1, num(r, 15), num(a, 90), 1, num(t, 0), guid, x, y, z)
  elseif cmd == "aim" then
    local r, a, t = rest:match("([-%d%.]+)%s*([-%d%.]+)%s*([-%d%.]*)")
    local guid, x, y, z = guidOf("target"), posOf("target")
    setZone(1, 1, num(r, 15), num(a, 90), 2, num(t, 0), guid, x, y, z)
  elseif cmd == "circle" then
    local r, t = rest:match("([-%d%.]+)%s*([-%d%.]*)")
    local guid, x, y, z = guidOf("target"), posOf("target")
    setZone(2, 0, num(r, 8), 360, 0, num(t, 0), guid, x, y, z)
  elseif cmd == "ring" then
    local r, t = rest:match("([-%d%.]+)%s*([-%d%.]*)")
    local guid, x, y, z = guidOf("target"), posOf("target")
    setZone(2, 3, num(r, 8), 360, 0, num(t, 0), guid, x, y, z)
  elseif cmd == "findcast" then
    local id = tonumber(rest) or 1543
    local n, res = g("FindCastPosN", tostring(id))
    say(string.format("findcast %s: %s -> %s", tostring(id), tostring(n), tostring(res)))
  elseif cmd == "pet" then
    local px, py, pz = posOf("pet")
    local tx, ty, tz = posOf("target")
    local g2 = gate()
    if g2 then
      g2("AppendFile", "pet_test.log" .. SEP .. string.format("%s pet=%.2f,%.2f,%.2f target=%.2f,%.2f,%.2f\n",
        date("%H:%M:%S"), px or 0, py or 0, pz or 0, tx or 0, ty or 0, tz or 0))
    end
    say(string.format("pet=%.1f,%.1f,%.1f target=%.1f,%.1f,%.1f", px or 0, py or 0, pz or 0, tx or 0, ty or 0, tz or 0))
  elseif cmd == "cur" then
    local ok, info = g("CursorDebugN")
    local okc, cx, cy, cz = g("CursorGroundN")
    local px, py, pz = posOf("player")
    local petx, pety = posOf("pet")
    local line = string.format("%s cursor=%s %s | ground=%s -> %s,%s,%s | player=%.1f,%.1f,%.1f | pet=%.1f,%.1f\n",
      date("%H:%M:%S"), tostring(ok), tostring(info), tostring(okc),
      tostring(cx), tostring(cy), tostring(cz), px or 0, py or 0, pz or 0, petx or 0, pety or 0)
    g("AppendFile", "cursor_test.log" .. SEP .. line)
    say(line)
  elseif cmd == "cast" then
    local id = tonumber(rest) or 1543
    local ok, x, y, z = g("CastPosN", tostring(id))
    local px, py, pz = posOf("player")
    if ok and x then
      local d = ""
      if px then d = string.format("  dist_to_you=%.1f", math.sqrt((x-px)^2 + (y-py)^2)) end
      say(string.format("cast %s -> %.2f, %.2f, %.2f%s", tostring(id), x, y, z, d))
    else
      say(string.format("cast %s -> ??? ?????? (??? ?? ??????)", tostring(id)))
    end
  elseif cmd == "enemy" then
    RW2S_ENEMY = (rest == "on")
    say("enemy zones: " .. (RW2S_ENEMY and "ON" or "OFF") .. " (events=" .. (RW2S_EVENTS and "on" or "off") .. ")")
  elseif cmd == "auto" then
    RW2S_AUTO = (rest == "on")
    g("ZoneClearN")
    say("auto zones: " .. (RW2S_AUTO and "ON" or "OFF") .. " (events=" .. (RW2S_EVENTS and "on" or "off") .. ")")
  elseif cmd == "selfcast" then
    RW2S_SELFCAST = (rest == "on")
    say("self casts tracked: " .. (RW2S_SELFCAST and "ON" or "OFF"))
  elseif cmd == "events" then
    RW2S_EVENTS = (rest == "on")
    if not RW2S_EVENTS then RW2S_AUTO = false; RW2S_ENEMY = false; g("ZoneClearN") end
    say("W2S events: " .. (RW2S_EVENTS and "ON" or "OFF"))
  elseif cmd == "log" then
    RW2S_AOE_LOG = (rest == "on")
    say("aoe log: " .. (RW2S_AOE_LOG and "ON" or "OFF"))
  elseif cmd == "castdump" then
    RW2S_CASTDUMP = (rest == "on")
    say("castreg dump: " .. (RW2S_CASTDUMP and "ON" or "OFF") .. " (тяжёлый, ~15МБ/каст)")
  elseif cmd == "probe" then
    RW2S_PROBE = (rest == "on")
    RW2S_AUTOZONES = (rest == "on")
    say("aoe probe/zones: " .. (RW2S_PROBE and "ON" or "OFF"))
  elseif cmd == "zones" then
    RW2S_AUTOZONES = (rest == "on")
    say("auto zones: " .. (RW2S_AUTOZONES and "ON" or "OFF"))
  elseif cmd == "selfaoe" then
    RW2S_SELFAOE = (rest == "on")
    say("self-AoE: " .. (RW2S_SELFAOE and "ON" or "OFF"))
  elseif cmd == "targetaura" then
    RW2S_TARGETAURA = (rest == "on")
    if not RW2S_TARGETAURA and type(RW2S_ClearTargetAuraZones) == "function" then
      RW2S_ClearTargetAuraZones()
    end
    say("target-aura zones: " .. (RW2S_TARGETAURA and "ON" or "OFF"))
  elseif cmd == "aoehostile" then
    RW2S_AOE_HOSTILE = (rest == "on")
    say("aoe zones hostile-only: " .. (RW2S_AOE_HOSTILE and "ON" or "OFF"))
  elseif cmd == "zoff" then
    local v = tonumber(rest)
    if v then RW2S_AOE_ZOFF = v end
    say(string.format("aoe z offset: %.2f", RW2S_AOE_ZOFF or 0))
  elseif cmd == "eye" then
    local v = tonumber(rest)
    if v then
      local r = g("W2SSetEyeN", tostring(v))
      say(string.format("w2s aim height: %.2f", tonumber(r) or 0))
    else
      say("usage: /z eye <yards>")
    end
  elseif cmd == "fov" then
    local v = tonumber(rest)
    if v then
      local r = g("W2SSetFovN", tostring(v))
      say(string.format("w2s fov: %.2f", tonumber(r) or 0))
    else
      say("usage: /z fov <deg>")
    end
  elseif cmd == "testcircle" then
    local ok, px, py, pz = g("UnitPosN", "player")
    if not ok or not px then say("no player position") return end
    local gok, gz = g("GroundZN", string.format("%.3f,%.3f,%.3f", px, py, pz))
    if not gok then gz = pz end
    local z = gz + 0.05
      local r = g("ZoneSetN", "42" .. SEP .. string.format("kind=0;r=10.0;ttl=0;fm=0;anchor=0;mark=%.1f;c=0.10,0.90,1.00,0.9;ci=0.10,0.90,1.00,0.9;x=%.3f;y=%.3f;z=%.3f", RW2S_MARK_SEC, px, py, z))
      say(string.format("test circle: ok=%s z=%.2f", tostring(r), z))
    elseif cmd == "overlay" then
      local r = g("OverlayModeN", tostring(rest or ""))
      say("overlay: " .. tostring(r))
    elseif cmd == "probenow" then
    local g = gate()
    if g then
      g("AoeProbeN", "now_" .. string.format("%.0f", GetTime() * 100))
      say("aoe probe started (20s)")
    end
    elseif cmd == "casts" or cmd == "casting" then
    -- кто вокруг кастует сейчас (nameplates + target/focus)
    local found = 0
    local function one(token)
      local n, _, _, startMS, endMS, _, _, _, spellId = UnitCastingInfo(token)
      local ch = false
      if not n then
        n, _, _, startMS, endMS, _, _, spellId = UnitChannelInfo(token)
        ch = n and true or false
      end
      if not n then return end
      found = found + 1
      local rem = endMS and startMS and ((endMS - (GetTime() * 1000)) / 1000) or 0
      say(string.format("%s %s cast=%s id=%s %.1fs%s",
        token, tostring(UnitName(token) or "?"), tostring(n),
        tostring(spellId or "?"), rem, ch and " (channel)" or ""))
    end
    one("target"); one("focus"); one("player")
    for i = 1, 40 do
      local u = "nameplate" .. i
      if UnitExists(u) then one(u) end
    end
    if found == 0 then say("around: nobody casting") else say("casting total=" .. found) end
  elseif cmd == "castlist" or cmd == "cl" then
    -- native ClientSpellCast map. по умолчанию только fl!=0 (кастбар);
    -- /z castlist all — весь map включая ауры
    local wantAll = (rest == "all")
    local n, list = g("CastListN", wantAll and "all" or "")
    local i = 0
    say(string.format("CastListN%s", wantAll and " (all)" or " (active fl!=0)"))
    for entry in tostring(list or ""):gmatch("[^;]+") do
      local fln = tonumber(entry:match("fl=(%x+)"), 16) or 0
      if wantAll or fln ~= 0 then
        i = i + 1
        local sp = entry:match("sp=(%d+)")
        local fl = entry:match("fl=(%x+)")
        local guid = entry:match("guid=(%x+)")
        local name = sp and GetSpellInfo and GetSpellInfo(tonumber(sp)) or "?"
        say(string.format("#%d spell=%s (%s) fl=%s guid=%s",
          i, tostring(sp), tostring(name), tostring(fl), tostring(guid)))
        if i >= 20 then break end
      end
    end
    if i == 0 then say("castlist: empty") else
      g("AppendFile", "castlist.txt" .. SEP .. date("%H:%M:%S") .. "|n=" .. i .. "|" .. tostring(list) .. "\n")
    end
  elseif cmd == "hits" then
    local info = g("CastHitsN")
    g("AppendFile", "casthits.txt" .. SEP .. tostring(info) .. "\n")
    say(string.format("hits: %s", tostring(info)))
  elseif cmd == "castdump" then
    local info = g("CastPosDumpN")
    g("AppendFile", "castdump.txt" .. SEP .. tostring(info) .. "\n---\n")
    say(string.format("castdump: %s", tostring(info)))
  elseif cmd == "off" then
    g("ZoneClearN"); LAST = nil; say("cleared")
  elseif cmd == "list" then
    local n, list = g("ZoneListN")
    say(string.format("%s -> %s", tostring(n), tostring(list)))
  elseif cmd == "stats" then
    local n, ms, sk = g("OverlayStatsN")
    say(string.format("zones=%s frame=%.2f ms skipped=%s", tostring(n), tonumber(ms) or 0, tostring(sk)))
  elseif cmd == "who" then
    local gT, gTT = g("UnitGuidN", "target"), g("UnitTarget", "target")
    local gP = g("UnitGuidN", "pet")
    local x, y = posOf("target")
    local px, py = posOf("player")
    local petx, pety = posOf("pet")
    say(string.format("target=%s tt=%s pet=%s", tostring(gT), tostring(gTT), tostring(gP)))
    say(string.format("target=%s,%s player=%s,%s pet=%s,%s", tostring(x), tostring(y),
      tostring(px), tostring(py), tostring(petx), tostring(pety)))
  elseif cmd == "dump" then
    DUMP_N = (DUMP_N or 0) + 1
    local name = string.format("obj_dump_%d.txt", DUMP_N)
    local n = g("ObjDumpN", name)
    say(string.format("dump -> %s (objects=%s)", name, tostring(n)))
  else
      say("/z cone|aim|circle|ring|casts|castlist|events on|off|list|stats|who|dump")
  end
end

-- События (UNIT_SPELLCAST / CLEU / nameplate cast) сейчас выключены.
-- Включение: /z events on  (код ниже снова слушает только если RW2S_EVENTS=true).
local sc = CreateFrame("Frame")
sc:RegisterEvent("UNIT_SPELLCAST_START")
sc:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
sc:SetScript("OnEvent", function(_, event, unit, castGUID, spellId)
  if not RW2S_EVENTS then return end
  if unit ~= "player" then return end
  local g = gate(); if not g then return end
  if event == "UNIT_SPELLCAST_SUCCEEDED" and spellId then
    local lx, ly, lz = posOf("player")
    g("AppendFile", "w2s_spells.log" .. SEP ..
      string.format("%s|cast|%s|name=%s|pos=%.1f,%.1f,%.1f|auto=%s\n", date("%H:%M:%S"),
        tostring(spellId), tostring(GetSpellInfo and GetSpellInfo(spellId) or "?"),
        lx or 0, ly or 0, lz or 0, RW2S_AUTO and "on" or "off"))
  end
  if not RW2S_AUTO then return end
  if event == "UNIT_SPELLCAST_START" then
    BEFORE = nearbySet(25)
    return
  end
  local before = BEFORE; BEFORE = nil
  local e = ZONE_SPELLS[spellId] or ZONE_DEFAULT
  local id = slotFor(spellId or 0)
  local tick, t, tries = CreateFrame("Frame"), 0, 0
  local marks = { 0.15, 0.40, 0.80, 1.40 }
  tick:SetScript("OnUpdate", function(self, dt)
    if not RW2S_EVENTS then self:SetScript("OnUpdate", nil); return end
    t = t + dt
    if tries >= #marks or t < marks[tries + 1] then return end
    tries = tries + 1
    local after = nearbySet(40)
    local newGuid, pos
    if before then
      for guid, v in pairs(after) do
        if not before[guid] then newGuid = guid; pos = v; break end
      end
    end
    if newGuid then
      self:SetScript("OnUpdate", nil)
      setZone(id, e.kind, e.r, e.a, 1, e.ttl, newGuid, pos.x, pos.y, pos.z)
      return
    end
    if tries >= #marks then
      self:SetScript("OnUpdate", nil)
      -- CastPointFastN больше не вызываем: полный скан памяти вешал игру.
      local px, py, pz = posOf("player")
      local src = "player"
      if not px then
        local px2, py2, pz2 = posOf("pet"); src = "pet"
        if px2 then px, py, pz = px2, py2, pz2 end
      end
      if px then setZone(id, e.kind, e.r, e.a, 1, e.ttl, nil, px, py, pz) end
    end
  end)
end)

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_TARGET_CHANGED")
ev:SetScript("OnEvent", function()
  if not RW2S_EVENTS or not LAST then return end
  local guid, x, y, z = guidOf("target"), posOf("target")
  setZone(LAST.id, LAST.kind, LAST.radius, LAST.angle, LAST.fm, LAST.ttl, guid, x, y, z)
end)

-- ===== ???????? AoE ??????: ???? ? ??????? ???? ??????? =====
-- ????? ? ?????????? (?????? EN). ?????? ? ?????, ttl ? ????????.
local ENEMY_AOE = {
  ["Blizzard"]        = { r = 8,  ttl = 8 },
  ["Rain of Fire"]    = { r = 8,  ttl = 8 },
  ["Flamestrike"]     = { r = 8,  ttl = 8 },
  ["Volley"]          = { r = 8,  ttl = 6 },
  ["Hurricane"]       = { r = 8,  ttl = 10 },
  ["Earthquake"]      = { r = 8,  ttl = 10 },
  ["Death and Decay"] = { r = 8,  ttl = 10 },
  ["Frost Nova"]      = { r = 10, ttl = 8 },
  ["Shadowfury"]      = { r = 8,  ttl = 6 },
  ["Arcane Explosion"]= { r = 10, ttl = 2 },
  ["Hellfire"]        = { r = 10, ttl = 10 },
  ["Blast Wave"]      = { r = 10, ttl = 2 },
}
local enemySlot = 20   -- ????? 20..31 ??? ????????? ???
local enemySlots = {}

local function lowGuidHex(full)
  local hex = tostring(full or ""):match("0x(%x+)$")
  if not hex then return nil end
  if #hex > 16 then hex = hex:sub(-16) end
  return hex
end

-- ===== CAST INFO: ????? ? ?????????? AoE ?????? ????? CLEU =====
-- ?????: ? ???? ??????? COMBAT_LOG_EVENT_UNFILTERED ?? ???????? ?????????.
-- ?????? ?????????? ??????? CombatLogGetCurrentEventInfo():
--   [1] time [2] subevent [4] srcGUID [5] srcName [8] dstGUID [12] spellId [13] spellName
local seenCast, aoeTrack = {}, {}
local ecast = CreateFrame("Frame")
ecast:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")


-- ??????? ???? ??????? ? ?????? ?????: live-??????? (UnitSnapN), ????? ?????????
local function targetPos(g, hex, spec)
  if not spec or not hex then return nil end
  local tg = g("UnitTarget", hex)
  if not tg or tostring(tg) == "" then return nil end
  -- UnitSnapN: ok, "guid", guidLo, objX,objY,objZ, liveX,liveY,liveZ, facing, ...
  local ok, tag, _guid, _ox, _oy, _oz, x, y, z = g("UnitSnapN", tostring(tg))
  if not (ok and tag == "guid" and type(x) == "number") then
    ok, x, y, z = g("UnitPosN", tostring(tg))
  end
  if ok and x then return x, y, z end
  return nil
end

local function mkZone(slotKey, cx, cy, cz, spec, spellName, tag, allow, spellId, hx, hy, hz, ovx, ovy, ovz)
  local g = gate(); if not g then return end
  local byId = ZONE_SPELLS[tonumber(spellId) or 0]
  local spec2 = byId or spec or { r = 12, ttl = 3 }
  -- ?????????: ??????? ???? ?? ?????? ?????? ????? (???? ?????? ???? ?????? ????)
  local tx, ty, tz, srcpt = cx, cy, cz, "caster"
  if hx then tx, ty, tz, srcpt = hx, hy, hz, "target" end
  if ovx then tx, ty, tz, srcpt = ovx, ovy, ovz, "aoe-scan" end
  local scanTxt = ""
  g("AppendFile", "w2s_enemy.log" .. SEP ..
    string.format("%s|%s|%s|spell=%s|id=%d|caster=%.1f,%.1f,%.1f|point=%s|pt=%.1f,%.1f,%.1f\n",
      date("%H:%M:%S"), tag, tostring(slotKey), tostring(spellName), tonumber(spellId) or 0,
      cx or 0, cy or 0, cz or 0, tostring(srcpt), tx or 0, ty or 0, tz or 0) .. scanTxt)
  if not (allow and tx) then return end
  local slot = enemySlots[slotKey]
  if not slot then
    slot = enemySlot; enemySlot = enemySlot + 1
    if enemySlot > 31 then enemySlot = 20 end
    enemySlots[slotKey] = slot
  end
  local parts = {
    "kind=0", string.format("r=%.1f", spec2.r), string.format("ttl=%.1f", spec2.ttl),
    string.format("x=%.2f", tx), string.format("y=%.2f", ty), string.format("z=%.2f", tz),
    "anchor=0", "fm=0", string.format("mark=%.1f", RW2S_MARK_SEC),
    "c=1.0,0.55,0.0,0.45", "ci=1.0,0.05,0.05,0.85",
  }
  g("ZoneSetN", tostring(slot) .. SEP .. table.concat(parts, ";"))
end

-- Лог событий кастов в отдельный файл: нужен, чтобы сопоставить с временем
-- жизни объектов эффектов (DLL пишет DIED ... life=<мс> в ravenra.log).
local function logAoeEvent(tag, spellName, spellId, caster, extra)
  if not RW2S_AOE_LOG then return end
  local g = gate(); if not g then return end
  local line = string.format("%s|%s|spell=%s|id=%s|caster=%s|t=%.3f%s\n",
    date("%H:%M:%S"), tostring(tag), tostring(spellName), tostring(spellId),
    tostring(caster or "?"), (GetTime and GetTime()) or 0, extra or "")
  g("AppendFile", "aoe_events.log" .. SEP .. line)
end
RW2S_AOE_LOG = false      -- лог событий (по умолчанию ВЫКЛ — в рейде спамит файлом)
  RW2S_CASTDUMP = false     -- CastRegDumpN на каждый каст (ТЯЖЁЛЫЙ: ~15 МБ/файл, только для отладки)
  RW2S_PROBE = false        -- диагностика Blizzard (AoeProbeN), по умолчанию ВЫКЛ
  RW2S_AUTOZONES = true     -- сканер AoE-зон (0x27C6568), по умолчанию ВКЛ
  RW2S_SELFAOE = true       -- self-AoE вокруг кастера (CLEU, anchor=1), по умолчанию ВКЛ
  RW2S_TARGETAURA = true    -- target-ауры patch-O 1.4.18: круги вокруг игрока/цели (CLEU, anchor=1)
  RW2S_MARK_SEC = 2.0       -- крестик в центре зоны первые N секунд после каста
  RW2S_AOE_HOSTILE = true   -- показывать только касты противников (IsHostile по guid кастера)
RW2S_AOE_ZOFF = 0.0       -- доп. сдвиг высоты AOE-зон (0 = брать рельеф из DLL)

local function parseClusters(txt)
  local list = {}
  if type(txt) ~= "string" then return list end
  for n, x, y, z, d in tostring(txt):gmatch("|n=(%d+);([%-%d%.]+);([%-%d%.]+);([%-%d%.]+);([%-%d%.]+)") do
    list[#list + 1] = { n = tonumber(n) or 0, x = tonumber(x), y = tonumber(y),
                        z = tonumber(z), d = tonumber(d) or 999 }
  end
  return list
end

local aoeBase = {}

local function pickFreshCluster(base, list, maxDist)
  maxDist = maxDist or 40
  local best
  for _, c in ipairs(list) do
    if c.n >= 4 and c.d <= maxDist then
      local before = 0
      for _, b in ipairs(base or {}) do
        if math.abs(b.x - c.x) < 2.0 and math.abs(b.y - c.y) < 2.0 then
          before = math.max(before, b.n or 0)
        end
      end
      if (c.n - before) >= 2 or before == 0 then
        if not best or c.n > best.n then best = c end
      end
    end
  end
  return best
end

local guidCache = { t = 0, my = "", pet = "" }

ecast:SetScript("OnEvent", function()
  if not RW2S_EVENTS then return end
  if type(CombatLogGetCurrentEventInfo) ~= "function" then return end
  local tt, sub, _h, srcGUID, _sn, _sf, _sr, dstGUID, _dn, _df, _dr, spellId, spellName
    = CombatLogGetCurrentEventInfo()

  if sub ~= "SPELL_CAST_START" and sub ~= "SPELL_CAST_SUCCESS"
     and sub ~= "SPELL_AURA_APPLIED"
     and sub ~= "SPELL_AURA_APPLIED_DOSE" and sub ~= "SPELL_DAMAGE" then
    return
  end
  if not srcGUID or srcGUID == "" then return end

  local now0 = (GetTime and GetTime()) or 0
  if now0 - guidCache.t > 1.0 then
    guidCache.t = now0
    guidCache.my = tostring(UnitGUID("player") or "")
    guidCache.pet = tostring(UnitGUID("pet") or "")
  end
  if not RW2S_SELFCAST and (srcGUID == guidCache.my
      or (guidCache.pet ~= "" and srcGUID == guidCache.pet)) then return end

  spellId = tonumber(spellId) or 0
  spellName = tostring(spellName or "?")
  local dg = tostring(dstGUID or "")

  local hex = srcGUID:match("(%x+)$")
  if hex and #hex > 12 then hex = hex:sub(-12) end

  if sub == "SPELL_CAST_START" then
    local key = srcGUID .. ":" .. spellId .. ":" .. tostring(tt)
    if seenCast[key] then return end
    seenCast[key] = 1
    local g = gate(); if not g then return end
    local cx, cy, cz
    if hex then
      local okc, x, y, z = g("UnitPosN", hex)
      if okc and x then cx, cy, cz = x, y, z end
    end
    local spec = ENEMY_AOE[spellName]
    if not spec and RW2S_SELFCAST then spec = ZONE_SPELLS[tonumber(spellId) or 0] end
    -- не-AoE касты (Fireball и пр.) больше не создают зону: раньше для них
    -- брался ZONE_DEFAULT и рисовался лишний круг на кастере.
    if not spec then return end
    spec.id = spellId
    logAoeEvent("CAST_START", spellName, spellId, hex)
    -- На старте каста эффекта ещё нет: запоминаем только факт каста.
    -- Зона создаётся на SPELL_CAST_SUCCESS, чтобы не было двух кругов.
    if hex then
      aoeBase[hex .. ":" .. tostring(spellId)] = (GetTime and GetTime()) or 0
    end
    g("AppendFile", "w2s_enemy.log" .. SEP ..
      string.format("%s|CAST|aoe=yes|%s|spell=%s|id=%d|caster=%.1f,%.1f,%.1f\n",
        date("%H:%M:%S"), tostring(hex), tostring(spellName), tonumber(spellId) or 0,
        cx or 0, cy or 0, cz or 0))
    return
  end

  -- ???? ?????????: SPELL_CAST_SUCCESS ????????? AoE -> ????? ?????? ??????
  if sub == "SPELL_CAST_SUCCESS" then
    local spec = ENEMY_AOE[spellName]
    if not spec and RW2S_SELFCAST then spec = ZONE_SPELLS[tonumber(spellId) or 0] end
    if not spec then return end
    local key = srcGUID .. ":" .. spellId .. ":S" .. tostring(tt)
    if seenCast[key] then return end
    seenCast[key] = 1
    local g2 = gate(); if not g2 then return end
    local cx, cy, cz
    if hex then
      local okc, x, y, z = g2("UnitPosN", hex)
      if okc and x then cx, cy, cz = x, y, z end
    end
    -- ??????? ???? ?? ?????? ????? (??? ? ? START) ? ?? ???? ????? ????????????
    local hx, hy, hz = targetPos(g2, hex, spec)
    -- Точка зоны: позиция цели каста (наземка обычно кладётся под цель),
    -- иначе позиция кастера. Кластерный скан убран: он находил дубли самой
    -- опорной точки (у игрока 1800+ копий) и давал круги не там.
    logAoeEvent("CAST_SUCCESS", spellName, spellId, hex)
    if hex then aoeBase[hex .. ":" .. tostring(spellId)] = nil end
    mkZone(hex or srcGUID, cx, cy, cz, spec, spellName, "LAND|aoe=yes|pt=unit",
      true, spellId, hx, hy, hz)
    return
  end

  -- ?????????? AoE: ???? ????? ???? ????????? ?????? ????? ?? ???????? ?????
  if sub == "SPELL_AURA_APPLIED" or sub == "SPELL_AURA_APPLIED_DOSE" or sub == "SPELL_DAMAGE" then
    if dg == "" or dg == "0000000000000000" then return end
    local now = (GetTime and GetTime()) or 0
    local key = srcGUID .. ":" .. spellId
    local st = aoeTrack[key]
    if not st or (now - st.t) > 1.2 then
      st = { t = now, dst = {}, n = 0, fired = false }
      aoeTrack[key] = st
    end
    if not st.dst[dg] then
      st.dst[dg] = 1
      st.n = st.n + 1
    end
    if st.n >= 2 and not st.fired then
      st.fired = true
      local g = gate(); if not g then return end
      local cx, cy, cz
      if hex then
        local okc, x, y, z = g("UnitPosN", hex)
        if okc and x then cx, cy, cz = x, y, z end
      end
      local spec = ENEMY_AOE[spellName]
      if spec then spec.id = spellId end
      mkZone(hex or srcGUID, cx, cy, cz, spec, spellName,
        string.format("INSTAOE|targets=%d|%s", st.n, spec and "aoe=yes" or "aoe=unknown"),
        RW2S_ENEMY or RW2S_AUTO, spellId)
    end
  end
end)


-- ===== ?????? ?????: UNIT_SPELLCAST ??? ????? ?????? (party/raid/target/nameplate) =====
local ucastSeen = {}
local ucast = CreateFrame("Frame")
ucast:RegisterEvent("UNIT_SPELLCAST_START")
ucast:SetScript("OnEvent", function(_, event, unit, castGUID, spellId)
  if RW2S_AOE_LOG and unit then
    local nm = (GetSpellInfo and select(1, GetSpellInfo(spellId))) or "?"
    logAoeEvent("UCAST", tostring(nm), spellId, tostring(unit))
  end
  if not RW2S_EVENTS then return end
  if not unit or unit == "player" then return end
  if not spellId then return end
  local g = gate(); if not g then return end

  local guid = (UnitGUID and UnitGUID(unit)) or nil
  local key = tostring(guid) .. ":" .. tostring(spellId)
  local now = (GetTime and GetTime()) or 0
  if ucastSeen[key] and (now - ucastSeen[key]) < 1.5 then return end
  ucastSeen[key] = now

  local name = (GetSpellInfo and GetSpellInfo(spellId)) or "?"
  local hex
  if guid then
    hex = tostring(guid):match("(%x+)$")
    if hex and #hex > 12 then hex = hex:sub(-12) end
  end
  local cx, cy, cz
  if hex then
    local okc, x, y, z = g("UnitPosN", hex)
    if okc and x then cx, cy, cz = x, y, z end
  end

  local spec = ENEMY_AOE[name]
  local hx, hy, hz
  if spec then hx, hy, hz = targetPos(g, hex, spec) end
  mkZone(hex or unit, cx, cy, cz, spec, name,
    string.format("UCAST|unit=%s|%s", tostring(unit), spec and "aoe=yes" or "aoe=no"),
    RW2S_ENEMY or RW2S_AUTO, spellId, hx, hy, hz)
end)

-- ?????? ucastSeen
local uclean = CreateFrame("Frame")
uclean:SetScript("OnUpdate", function(self, dt)
  self.acc = (self.acc or 0) + dt
  if self.acc < 20 then return end
  self.acc = 0
  local now = (GetTime and GetTime()) or 0
  for k, v in pairs(ucastSeen) do if (now - v) > 5 then ucastSeen[k] = nil end end
end)

local sweeper = CreateFrame("Frame")
sweeper:SetScript("OnUpdate", function(self, dt)
  if not RW2S_EVENTS then return end
  self.acc = (self.acc or 0) + dt
  if self.acc < 60 then return end
  self.acc = 0
  for k in pairs(seenCast) do seenCast[k] = nil end
  local now = (GetTime and GetTime()) or 0
  for k, v in pairs(aoeTrack) do if (now - v.t) > 5 then aoeTrack[k] = nil end end
end)

-- старт: сбросить зоны, события выкл
do
  local g = gate()
  if g then g("ZoneClearN") end
    DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffz|r auto zones " .. (RW2S_AUTOZONES and "ON" or "OFF") ..
        " | self-AoE " .. (RW2S_SELFAOE and "ON" or "OFF") ..
        " | target aura " .. (RW2S_TARGETAURA and "ON" or "OFF") ..
          " | events " .. (RW2S_EVENTS and "ON" or "OFF") .. " — /z circle")
end

-- ===== универсальные AoE-зоны из объектов класса 0x27C6568 =====
-- AoeZonesN -> "addr;spell;guid;xsv;rad;x,y,z|..."
-- Объект зоны живёт в памяти долго; помним его по адресу и рисуем круг только
-- при первом появлении (или смене spell/позиции у того же адреса).
-- Радиус — из объекта (fallback: SpellDB), ttl — из DB2 (SpellDuration).
local aoeSeen = {}
local aoeInit = false
local aoeSlots = {}

local function aoeParse(zl)
  local t = {}
  for line in tostring(zl or ""):gmatch("[^|]+") do
    local addr, spell, guid, xsv, rad, x, y, z, host =
      line:match("^([0-9A-Fa-f]+);(%-?%d+);([0-9A-Fa-f]+);(%-?%d+);([-%d%.]+);([-%d%.]+),([-%d%.]+),([-%d%.]+);(%d)")
    if addr then
      t[#t + 1] = { addr = addr, spell = tonumber(spell) or 0, guid = guid,
                    xsv = tonumber(xsv) or 0, rad = tonumber(rad) or 0,
                    x = x, y = y, z = z, hostile = tonumber(host) or 0 }
    end
  end
  return t
end

local function aoeNextSlot()
  local now = GetTime()
  for sl, exp in pairs(aoeSlots) do
    if now >= exp then
      aoeSlots[sl] = nil
      local gp = gate(); if gp then gp("ZoneDelN", tostring(sl)) end
    end
  end
  for sl = 11, 40 do
    if not aoeSlots[sl] then return sl end
  end
  return nil
end

-- 2026-12-16: сканер ground-зон стал событийным. Основной режим — async-воркер
-- DLL по CLEU/UNIT-касту; при старой DLL без AoeZonesReqN остаётся прежний
-- синхронный таймер 0.5 с как fallback. В async-режиме первый результат уже
-- рисуется (без отдельного seed-скана при загрузке).
local aoeKnownGround = {}
do
  local hs = RW2S_HIGHLIGHTS
  if type(hs) == "table" then
    for id, spec in pairs(hs) do
      if type(spec) == "table" and spec.t == "ground" then
        local n = tonumber(id)
        if n then aoeKnownGround[n] = true end
      end
    end
  end
end

local AOE_ASYNC_UNKNOWN_MIN = 0.5
local AOE_ASYNC_RETRY_DELAY = 0.25
local AOE_ASYNC_DUP_WINDOW = 0.15

local aoeAsyncMode = nil
local aoeAsyncLastGen = -1
local aoeAsyncRetryAt = 0
local aoeAsyncLastUnknown = 0

local function aoeDetectMode()
  if aoeAsyncMode ~= nil then return aoeAsyncMode end
  local gp = gate(); if not gp then return nil end
  local v = gp("AoeZonesAsyncVersionN")
  aoeAsyncMode = ((tonumber(v) or 0) >= 1)
  if aoeAsyncMode then aoeInit = true end
  return aoeAsyncMode
end

local aoeHostCache = {}
local aoeHostCleanAt = 0
local function aoeAsyncHostile(gp, hx, now)
  if not hx or hx == "" then return false end
  local c = aoeHostCache[hx]
  if c and now < c.exp then return c.v end
  local v = hostileFastHex(gp, hx)
  aoeHostCache[hx] = { v = v, exp = now + 2.0 }
  if now - aoeHostCleanAt > 10 then
    aoeHostCleanAt = now
    for k, e in pairs(aoeHostCache) do
      if now >= e.exp then aoeHostCache[k] = nil end
    end
  end
  return v
end

local function aoeApplyResult(zl, asyncHost)
  local gp = gate(); if not gp then return end
  local cur = aoeParse(zl)
  if not aoeInit then
    for _, e in ipairs(cur) do
      aoeSeen[e.addr] = e.spell .. ":" .. e.x .. "," .. e.y .. "," .. e.z
    end
    aoeInit = true
    return
  end
  local now = GetTime()
  for _, e in ipairs(cur) do
    local key = e.spell .. ":" .. e.x .. "," .. e.y .. "," .. e.z
    if aoeSeen[e.addr] ~= key then
      aoeSeen[e.addr] = key
      local hostile = true
      if RW2S_AOE_HOSTILE then
        if asyncHost then
          hostile = aoeAsyncHostile(gp, e.guid, now)
        else
          hostile = (e.hostile == 1)
        end
      end
      if hostile then
        local dur = (RW2S_SPELL_DUR and RW2S_SPELL_DUR[e.spell]) or 0
        if dur <= 0 then dur = 10000 end
        local r = (RW2S_SPELL_RAD and RW2S_SPELL_RAD[e.spell]) or 0
        if (not r) or r <= 0 then r = e.rad end
        if (not r) or r <= 0 then r = 8 end
        local slot = aoeNextSlot()
        if slot then
          local zz = (tonumber(e.z) or 0) + (RW2S_AOE_ZOFF or 0)
          gp("ZoneSetN", tostring(slot) .. SEP ..
            string.format("kind=0;r=%.2f;ttl=%.2f;fm=0;anchor=0;mark=%.1f;c=0.9,0.55,0.1,0.85;ci=0.9,0.2,0.1,0.95;x=%s;y=%s;z=%.2f",
              r, dur / 1000, RW2S_MARK_SEC, e.x, e.y, zz))
          aoeSlots[slot] = now + dur / 1000
          local nm = (GetSpellInfo and (select(1, GetSpellInfo(e.spell)))) or ("#" .. tostring(e.spell))
          if RW2S_AOE_LOG then
            logAoeEvent("ZONE", nm, e.spell, e.guid,
              "|async=" .. (asyncHost and "1" or "0") .. "|slot=" .. tostring(slot))
          end
          say(string.format("AOE %s (%d) r=%.1f ttl=%.1fs @ %s,%s,%.2f (zoff=%.2f)", tostring(nm), e.spell, r, dur / 1000, e.x, e.y, zz, RW2S_AOE_ZOFF or 0))
        end
      end
    end
  end
end

local function aoePoll()
  local gp = gate(); if not gp then return end
  local _, zl = gp("AoeZonesN")
  aoeApplyResult(zl, false)
end

local function aoeRequestScan()
  if not RW2S_AUTOZONES then return false end
  if aoeDetectMode() ~= true then return false end
  local gp = gate(); if not gp then return false end
  local ok = gp("AoeZonesReqN")
  if not ok then return false end
  return true
end

local function aoePollAsync()
  if not RW2S_AUTOZONES then return end
  if aoeDetectMode() ~= true then return end
  local gp = gate(); if not gp then return end
  local gen, _busy, _pending, _count, _lastMs, _scans, zl = gp("AoeZonesPollN")
  gen = tonumber(gen) or 0
  if gen ~= aoeAsyncLastGen then
    aoeAsyncLastGen = gen
    if gen > 0 then aoeApplyResult(zl, true) end
  end
end

local aoeTrigSeen = {}
local aoeTrigCleanAt = 0
local function aoePruneTriggers(now)
  if now - aoeTrigCleanAt < 5 then return end
  aoeTrigCleanAt = now
  for k, t in pairs(aoeTrigSeen) do
    if now - t > 2 then aoeTrigSeen[k] = nil end
  end
end

local function aoeIsPlayerLike(src)
  if not RW2S_AOE_HOSTILE then return false end
  src = tostring(src or "")
  return src == "player" or src == "pet"
    or src:sub(1, 7) == "Player-" or src:sub(1, 4) == "Pet-"
end

local function aoeOnCastTrigger(src, spellId, spellName, tag)
  if not RW2S_AUTOZONES then return end
  if aoeDetectMode() ~= true then return end
  local sid = tonumber(spellId) or 0
  if sid <= 0 then return end
  src = tostring(src or "?")
  if aoeIsPlayerLike(src) then return end
  local now = GetTime()
  aoePruneTriggers(now)
  local key = src .. ":" .. tostring(sid)
  local last = aoeTrigSeen[key]
  if last and (now - last) < AOE_ASYNC_DUP_WINDOW then return end
  aoeTrigSeen[key] = now
  local known = aoeKnownGround[sid] == true
  local want = known or (now - aoeAsyncLastUnknown) >= AOE_ASYNC_UNKNOWN_MIN
  if want then
    if not known then aoeAsyncLastUnknown = now end
    if RW2S_AOE_LOG then
      local nm = spellName
      if (not nm or nm == "") and GetSpellInfo then
        nm = (select(1, GetSpellInfo(sid))) or ""
      end
      logAoeEvent("TRIG", nm or "?", sid, src,
        "|tag=" .. tostring(tag) .. "|known=" .. (known and "1" or "0"))
    end
    aoeRequestScan()
  end
  aoeAsyncRetryAt = now + AOE_ASYNC_RETRY_DELAY
end

local aoeCastFrame = CreateFrame("Frame")
aoeCastFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
aoeCastFrame:RegisterEvent("UNIT_SPELLCAST_START")
aoeCastFrame:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
aoeCastFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
aoeCastFrame:SetScript("OnEvent", function(_, event, unit, castGUID, spellId)
  if event == "COMBAT_LOG_EVENT_UNFILTERED" then
    if type(CombatLogGetCurrentEventInfo) ~= "function" then return end
    local _, sub, _, srcGUID, _, _, _, _, _, _, _, sid, sname = CombatLogGetCurrentEventInfo()
    if sub ~= "SPELL_CAST_START" and sub ~= "SPELL_CAST_SUCCESS" then return end
    aoeOnCastTrigger(srcGUID, sid, sname, "CLEU:" .. tostring(sub))
  else
    local src = (UnitGUID and UnitGUID(unit)) or unit
    aoeOnCastTrigger(src, spellId, nil, "UNIT:" .. tostring(event))
  end
end)

local aoeFrame = CreateFrame("Frame")
aoeFrame.acc = 0
aoeFrame:SetScript("OnUpdate", function(self, dt)
  if not RW2S_AUTOZONES then
    self.acc = 0
    aoeAsyncRetryAt = 0
    return
  end
  local mode = aoeDetectMode()
  if mode == nil then return end
  if mode ~= true then
    -- Fallback для старой DLL без async-команд: прежний синхронный опрос.
    self.acc = self.acc + dt
    if self.acc < 0.5 then return end
    self.acc = 0
    aoePoll()
    return
  end
  self.acc = self.acc + dt
  if self.acc >= 0.05 then
    self.acc = 0
    aoePollAsync()
  end
  if aoeAsyncRetryAt > 0 and GetTime() >= aoeAsyncRetryAt then
    aoeAsyncRetryAt = 0
    aoeRequestScan()
  end
end)

-- ===== лог кастов (независимо от RW2S_EVENTS) =====
local cev = CreateFrame("Frame")
cev:RegisterEvent("UNIT_SPELLCAST_START")
cev:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
cev:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
cev:SetScript("OnEvent", function(_, event, unit, castGUID, spellId)
  if not (RW2S_AOE_LOG or RW2S_CASTDUMP or RW2S_PROBE) then return end
  -- точечный замер Blizzard по UNIT-событиям (у NPC Blizzard часто только SUCCEEDED)
  if RW2S_PROBE and spellId then
    local nm = ""
    if GetSpellInfo then nm = (select(1, GetSpellInfo(spellId))) or "" end
    if spellId == 26607 or nm == "Blizzard" then
      local now = GetTime()
      local gp = gate()
      if not cev._probe or (now - cev._probe) > 60 then
        cev._probe = now
        if gp then
          gp("AoeProbeN", "blizzu_" .. string.format("%.0f", now * 100))
          say("AoeProbe(unit): Blizzard " .. tostring(spellId))
        end
      end
    end
  end
  if RW2S_AOE_LOG then
    local nm = "?"
    if GetSpellInfo then nm = (select(1, GetSpellInfo(spellId))) or "?" end
    local tag = "UCAST"
    if event == "UNIT_SPELLCAST_SUCCEEDED" then tag = "UDONE" end
    if event == "UNIT_SPELLCAST_CHANNEL_START" then tag = "UCHAN" end
    if logAoeEvent then logAoeEvent(tag, tostring(nm), spellId, tostring(unit)) end
  end
  -- дамп кастовых регионов ТОЛЬКО при явном RW2S_CASTDUMP (тяжёлый: ~15 МБ/каст)
  if RW2S_CASTDUMP and (event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_CHANNEL_START") then
    local g2 = gate()
    if g2 and spellId then
      g2("CastRegDumpN", tostring(spellId) .. "_" .. string.format("%.0f", GetTime() * 100))
    end
  end
end)

-- ===== дамп кастовых регионов по ЛЮБОМУ касту (включая врагов/босса) =====
local cdv = CreateFrame("Frame")
cdv:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
cdv:SetScript("OnEvent", function()
  if not (RW2S_CASTDUMP or RW2S_PROBE) then return end
  local _, subevent, _, sourceGUID, _, _, _, _, _, _, _, spellId = CombatLogGetCurrentEventInfo()
  -- точечный замер Blizzard: частые снимки пулов 0xC01000/0x101000 (20 с)
  if RW2S_PROBE and subevent == "SPELL_CAST_START" and spellId then
    local nm = ""
    if GetSpellInfo then nm = (select(1, GetSpellInfo(spellId))) or "" end
    if spellId == 26607 or nm == "Blizzard" then
      local gp = gate()
      if gp then
        gp("AoeProbeN", "blizz_" .. string.format("%.0f", GetTime() * 100))
        say("AoeProbe: Blizzard " .. tostring(spellId) .. " (" .. tostring(sourceGUID) .. ")")
      end
    end
  end
    if RW2S_CASTDUMP and (subevent == "SPELL_CAST_START" or subevent == "SPELL_CAST_SUCCESS") and spellId then
      local g = gate()
      if g then
        g("CastRegDumpN", tostring(spellId) .. "_" .. tostring(sourceGUID) .. "_"
          .. string.format("%.0f", GetTime() * 100))
      end
    end
  end)

-- ===== self-AoE: способности, кастующиеся вокруг самого кастера =====
-- Ключ — spellId каста/ауры. Центр зоны привязан к GUID кастера (anchor=1),
-- поэтому когда босс двигается, круг едет за ним; рельеф пересчитывается DLL.
-- Источники: patch-O self-записи из Highlights.lua + список боссов/rare-мобов
-- данжей из BossSelfAOE.lua (второй список добавляется поверх первого).
local SELF_AOE = {}
if RW2S_HIGHLIGHTS then
  for id, h in pairs(RW2S_HIGHLIGHTS) do
    if h.t == "self" and (h.r or 0) > 0 and (h.ttl or 0) > 0 then
      SELF_AOE[id] = { r = h.r, ttl = h.ttl, name = h.n }
    end
  end
end
if RW2S_BOSS_SELF_AOE then
  for id, h in pairs(RW2S_BOSS_SELF_AOE) do
    if not SELF_AOE[id] and (h.r or 0) > 0 and (h.ttl or 0) > 0 then
      SELF_AOE[id] = {
        r = h.r, ttl = h.ttl, name = h.name,
        boss = h.boss, dungeon = h.dungeon,
      }
    end
  end
end
-- Patch-O self-записи имеют приоритет при совпадении spellId.
-- Сюда добавлять spellId при ложных срабатываниях.
local SELF_AOE_DENY = {}
local selfAoeSlots = {}

local function selfAoeSlot(key)
  local s = selfAoeSlots[key]
  if s then return s end
  for i = 0, 7 do
    local cand = 41 + i
    local used = false
    for _, v in pairs(selfAoeSlots) do
      if v == cand then used = true; break end
    end
    if not used then
      selfAoeSlots[key] = cand
      return cand
    end
  end
  return nil
end

local selfAoeFrame = CreateFrame("Frame")
selfAoeFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
selfAoeFrame:SetScript("OnEvent", function()
  if not RW2S_SELFAOE then return end
  if type(CombatLogGetCurrentEventInfo) ~= "function" then return end
  local _, sub, _, srcGUID, _, _, _, dstGUID, _, _, _, spellId = CombatLogGetCurrentEventInfo()
  spellId = tonumber(spellId) or 0
  if not SELF_AOE[spellId] then return end
  if SELF_AOE_DENY[spellId] then return end
  if not srcGUID or not dstGUID or srcGUID ~= dstGUID then return end
  local playerGUID = (UnitGUID and UnitGUID("player")) or ""
  if srcGUID == playerGUID then return end
  local petGUID = (UnitGUID and UnitGUID("pet")) or ""
  if petGUID ~= "" and srcGUID == petGUID then return end
  local hex = tostring(srcGUID):match("(%x+)$")
  if not hex then return end
  if #hex > 12 then hex = hex:sub(-12) end
  local key = spellId .. ":" .. hex
  local g = gate(); if not g then return end
  if sub == "SPELL_AURA_REMOVED" then
    local slot = selfAoeSlots[key]
    if slot then
      g("ZoneDelN", tostring(slot))
      selfAoeSlots[key] = nil
    end
    return
  end
  if sub ~= "SPELL_CAST_SUCCESS" then return end
  local spec = SELF_AOE[spellId]
  if (spec.ttl or 0) < 3.0 then return end
  if RW2S_AOE_HOSTILE then
    local hostile = hostileHex(g, hex)
    if not hostile then return end
  end
  local okc, x, y, z = g("UnitPosN", hex)
  if not (okc and x and y) then return end
  local slot = selfAoeSlot(key)
  if not slot then return end
  local parts = {
    "kind=0", string.format("r=%.1f", spec.r), string.format("ttl=%.1f", spec.ttl),
    string.format("x=%.2f", x), string.format("y=%.2f", y), string.format("z=%.2f", z or 0),
    "anchor=1", "g=" .. hex, "fm=0", string.format("mark=%.1f", RW2S_MARK_SEC),
    "c=1.0,0.55,0.0,0.45", "ci=1.0,0.05,0.05,0.85",
  }
  g("ZoneSetN", tostring(slot) .. SEP .. table.concat(parts, ";"))
end)

  -- ===== target-aura highlights (patch-O 1.4.18) =====
  -- Ауры из Highlights.lua с типом "target": рисуем круг вокруг игрока,
  -- на которого наложен дебафф, и удаляем его по SPELL_AURA_REMOVED.
  local TARGET_AURA = {}
  if RW2S_HIGHLIGHTS then
    for id, h in pairs(RW2S_HIGHLIGHTS) do
      if h.t == "target" and (h.r or 0) > 0 and (h.ttl or 0) > 0 then
        TARGET_AURA[id] = h
      end
    end
  end
  local TARGET_AURA_DENY = {}
  local targetAuraSlots = {}
  local TAURA_ID0, TAURA_COUNT = 49, 16

  local function tauraLow(guid)
    local h = tostring(guid or ""):match("(%x+)$")
    if not h then return nil end
    if #h > 12 then h = h:sub(-12) end
    return h
  end

  local function tauraPrune(now)
    for k, v in pairs(targetAuraSlots) do
      if (v.exp or 0) <= now then
        local g = gate()
        if g and v.slot then g("ZoneDelN", tostring(v.slot)) end
        targetAuraSlots[k] = nil
      end
    end
  end

  local function tauraSlot(key, now)
    local have = targetAuraSlots[key]
    if have then return have.slot end
    tauraPrune(now)
    for i = 0, TAURA_COUNT - 1 do
      local cand = TAURA_ID0 + i
      local used = false
      for _, v in pairs(targetAuraSlots) do
        if v.slot == cand then used = true; break end
      end
      if not used then return cand end
    end
    return nil
  end

  function RW2S_ClearTargetAuraZones()
    local g = gate()
    for k, v in pairs(targetAuraSlots) do
      if g and v.slot then g("ZoneDelN", tostring(v.slot)) end
      targetAuraSlots[k] = nil
    end
  end

  local targetAuraFrame = CreateFrame("Frame")
  targetAuraFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
  targetAuraFrame:SetScript("OnEvent", function()
    if not RW2S_TARGETAURA then return end
    if type(CombatLogGetCurrentEventInfo) ~= "function" then return end
    local _, sub, _, srcGUID, _, _, _, dstGUID, _, _, _, spellId = CombatLogGetCurrentEventInfo()
    sub = tostring(sub or "")
    spellId = tonumber(spellId) or 0
    local spec = TARGET_AURA[spellId]
    if not spec then return end
    if sub ~= "SPELL_AURA_APPLIED" and sub ~= "SPELL_AURA_REFRESH"
       and sub ~= "SPELL_AURA_APPLIED_DOSE" and sub ~= "SPELL_AURA_REMOVED" then
      return
    end
    if not dstGUID or dstGUID == "" or tostring(dstGUID):sub(1, 7) ~= "Player-" then return end
    local hex = tauraLow(dstGUID)
    if not hex then return end
    local key = spellId .. ":" .. hex
    local g = gate(); if not g then return end
    if sub == "SPELL_AURA_REMOVED" then
      local v = targetAuraSlots[key]
      if v then
        g("ZoneDelN", tostring(v.slot))
        targetAuraSlots[key] = nil
      end
      return
    end
    if TARGET_AURA_DENY[spellId] then return end
    if srcGUID and srcGUID ~= "" then
      local me = (UnitGUID and UnitGUID("player")) or ""
      local pet = (UnitGUID and UnitGUID("pet")) or ""
      if srcGUID == me or (pet ~= "" and srcGUID == pet) then return end
      if RW2S_AOE_HOSTILE then
        local sh = tauraLow(srcGUID)
        if not sh then return end
    local hostile = hostileHex(g, sh)
        if not hostile then return end
      end
    end
    local now = (GetTime and GetTime()) or 0
    local okc, x, y, z = g("UnitPosN", hex)
    if not (okc and x and y) then return end
    local slot = tauraSlot(key, now)
    if not slot then return end
    local parts = {
      "kind=0", string.format("r=%.1f", spec.r), string.format("ttl=%.1f", spec.ttl),
      string.format("x=%.2f", x), string.format("y=%.2f", y), string.format("z=%.2f", z or 0),
      "anchor=1", "g=" .. hex, "fm=0", "mark=0",
      "c=0.80,0.30,1.00,0.55", "ci=1.00,0.10,0.85,0.90",
    }
    local ok = g("ZoneSetN", tostring(slot) .. SEP .. table.concat(parts, ";"))
    if ok then targetAuraSlots[key] = { slot = slot, exp = now + (tonumber(spec.ttl) or 10) } end
  end)
