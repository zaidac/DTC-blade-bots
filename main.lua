-- Blade Bots: service bots install spare blades from their own hub into empty mainframe bays.
--
-- How the game's blade swap works (measured in game, build 27393617):
--   * A mainframe's blade bays are DCTRepairComponent.Stock.Bays (array of DCTItemStack: Item, State,
--     Count, Instance). Bays are 1..N in Lua, State.Slot is 0-based.
--   * A pending blade replacement is DCTRepairComponent.State: Job = 14 (EDCTRepairJob::BladeSwap),
--     Slot = 0-based bay index, BayItem = "BladeS"/"BladeL". The game puts the blade that was removed
--     from that bay in Mainframe.SwapReference (a DCTBlade copy: ID, Size, Role, Blueprint, Parts, ...).
--     A bot then takes a blade from the hub's Magazine whose registry entry matches SwapReference and
--     installs it in the bay; when the job ends State.Job is 0 and SwapReference is cleared.
--   * The game refreshes SwapReference from the bay change it sees on a short timer (~0.5 s at most).
--     So to request a specific spare, this mod puts that spare's descriptor in the empty bay for about a
--     second, then clears the bay and sets State.Job = 14 in one go. The game records that spare as
--     SwapReference and its own bot fetches and installs it. Nothing is crafted, spawned or moved by the
--     mod itself.
--   * All mainframe bays accept both blade sizes (verified in game by installing a BladeS in an L rack).
--
-- Only the host acts, only on mainframes listed in a hub's Targets, and only with blades already in that
-- hub's Magazine. A pending real blade-failure job in the hub always goes first.

local VERSION = "1.2.0"

local UI = require("bladebots_ui")

local BLADE_TASK_BIT = 64 -- EDCTBotJobCategory/WorkTask bit for "Blade swaps" (task row 7 in the Bot Hub)

local DEFAULTS = {
  enabled = true,
  default_role = "compute",
  default_size = "S",
  interval = 5,
  notify = true,
  debug = false,
}

local ROLES = { compute = 0, inference = 1, mining = 2, storage = 3 }
local ROLE_NAMES = { [0] = "compute", [1] = "inference", [2] = "mining", [3] = "storage" }
local SIZES = { S = 0, L = 1 }
local SIZE_NAMES = { [0] = "S", [1] = "L" }
local ITEM_NAMES = { [0] = "BladeS", [1] = "BladeL" }

local JOB_BLADE_SWAP = 14
local BLADE_BAY_COUNT = 8 -- every mainframe has 8 blade bays; missing trailing entries are implied empty bays
-- The game's repair component refreshes the blade reference it keeps for a bay on a slower schedule
-- (observed up to ~0.5 s). One second staged guarantees it has seen our spare; the retries cover a
-- paused or hitched frame by also requiring the game clock to move.
local STAGE_DELAY_MS = 1000
local STAGE_RETRY_MS = 100
local STAGE_MAX_RETRIES = 60
local STAGE_TIMEOUT_S = 12
local INFLIGHT_TIMEOUT_S = 120
local SCAN_TICK_MS = 500

local TEXT = {
  en = {
    installed = "BladeBots: %s installed in %s (bay %d)",
    no_blades = "BladeBots: no spare blade in %s for %s",
    timeout = "BladeBots: blade job for %s did not finish in time; leaving it to the game",
  },
  es = {
    installed = "BladeBots: %s instalado en %s (bahía %d)",
    no_blades = "BladeBots: no hay blade repuesto en %s para %s",
    timeout = "BladeBots: el trabajo de blade para %s no terminó a tiempo; se deja al juego",
  },
}

local function normalize(raw)
  raw = type(raw) == "table" and raw or {}
  local function to_bool(v, default)
    if v == nil then return default end
    if v == false or v == "false" or v == 0 then return false end
    return true
  end
  local role = tostring(raw.default_role or DEFAULTS.default_role):lower()
  if not ROLES[role] then role = DEFAULTS.default_role end
  local size = tostring(raw.default_size or DEFAULTS.default_size):upper()
  if not SIZES[size] then size = DEFAULTS.default_size end
  local interval = tonumber(raw.interval) or DEFAULTS.interval
  if interval < 1 then interval = 1 end
  if interval > 300 then interval = 300 end
  return {
    enabled = to_bool(raw.enabled, DEFAULTS.enabled),
    default_role = role,
    default_size = size,
    interval = interval,
    notify = to_bool(raw.notify, DEFAULTS.notify),
    debug = to_bool(raw.debug, DEFAULTS.debug),
  }
end

local cfg = normalize(DCT.config(DEFAULTS))

-- Starts the ModKit per-save data watcher. Per-hub BladeBots settings are stored in DCT.save_data().hubs.
pcall(function() DCT.save_data() end)

local hub_ui = nil

local function T()
  local lang = nil
  pcall(function() lang = DCT.language() end)
  return TEXT[lang] or TEXT.en
end

local function toast(msg, kind)
  if cfg.notify == false then return end
  pcall(DCT.toast, msg, kind or "info")
end

local function debug_log(fmt, ...)
  if cfg.debug then DCT.log("BladeBots: " .. fmt, ...) end
end

local function text_of(v)
  if v == nil then return nil end
  if type(v) == "string" then return v end
  local ok, s = pcall(function() return v:ToString() end)
  if ok and type(s) == "string" then return s end
  return nil
end

local function addr_of(obj)
  if obj == nil then return nil end
  local ok, a = pcall(function() return obj:GetAddress() end)
  return ok and a or nil
end

local function array_len(arr)
  if arr == nil then return 0 end
  local ok, n = pcall(function() return arr:GetArrayNum() end)
  if ok and type(n) == "number" then return n end
  return 0
end

local function world_addr()
  local w = DCT.world()
  if not w then return nil end
  return addr_of(w)
end

-- Game world clock (AGameStateBase.ReplicatedWorldTimeSecondsDouble, updated ~10 times per second).
-- Used to be sure at least one game frame passed while a spare was staged in the bay.
local function game_time()
  local gs = DCT.game_state()
  if not gs then return nil end
  local ok, value = pcall(function() return DCT.get(gs, "ReplicatedWorldTimeSecondsDouble") end)
  if ok then return tonumber(value) end
  return nil
end

local function is_host()
  if not DCT.world() then return false end
  if not DCT.has_authority() then return false end
  local gs = DCT.game_state()
  if not gs then return false end
  local ok, a = pcall(function() return gs:HasAuthority() end)
  if ok and a == false then return false end
  -- A loaded save has a company level; during loading and in the main menu it is nil.
  local okl, level = pcall(DCT.level)
  if not okl or level == nil then return false end
  return true
end

local function describe_blade(size_name, role_name, blueprint)
  local s = (size_name or "?") .. " " .. (role_name or "?")
  if blueprint and blueprint ~= "" then s = s .. " (" .. blueprint .. ")" end
  return s
end

local function rack_name(mf)
  local ok, name = pcall(function() return mf.RackName:ToString() end)
  if ok and type(name) == "string" and name ~= "" then return name end
  return "Mainframe"
end

local function hub_name(hub)
  local ok, number = pcall(function() return hub.Number end)
  if ok and number ~= nil then return "Hub " .. tostring(number) end
  return "Hub"
end

-- Per-hub settings and per-save storage -----------------------------------------------------------

local function save_store()
  local ok, data = pcall(DCT.save_data)
  if ok and type(data) == "table" then
    if type(data.hubs) ~= "table" then data.hubs = {} end
    return data
  end
  return nil
end

local function hub_key(hub)
  local okn, number = pcall(function() return tonumber(hub.Number) end)
  if okn and number then return "hub_" .. tostring(number) end
  local okn, name = pcall(function() return hub:GetFName():ToString() end)
  if okn and type(name) == "string" and name ~= "" then return "hub_" .. name end
  return "hub_unknown"
end

local function hub_override(hub, create)
  local data = save_store()
  if not data then return nil end
  local key = hub_key(hub)
  local entry = data.hubs[key]
  if type(entry) ~= "table" then
    if not create then return nil end
    entry = {}
    data.hubs[key] = entry
  end
  return entry
end

local function effective_hub(raw, conf)
  raw = type(raw) == "table" and raw or {}
  conf = conf or cfg
  local role = tostring(raw.default_role or conf.default_role):lower()
  if not ROLES[role] then role = tostring(conf.default_role):lower() end
  if not ROLES[role] then role = DEFAULTS.default_role end
  local size = tostring(raw.default_size or conf.default_size):upper()
  if not SIZES[size] then size = tostring(conf.default_size):upper() end
  if not SIZES[size] then size = DEFAULTS.default_size end
  return {
    enabled = raw.enabled ~= false,
    policy = raw.policy == "default" and "default" or "auto",
    default_role = role,
    default_size = size,
    has_enabled = raw.enabled ~= nil,
    has_policy = raw.policy ~= nil,
    has_role = raw.default_role ~= nil,
    has_size = raw.default_size ~= nil,
  }
end

local function hub_effective(hub)
  return effective_hub(hub_override(hub, false), cfg)
end

local function set_hub_field(hub, field, value)
  local entry = hub_override(hub, true)
  if not entry then return false end
  entry[field] = value
  debug_log("hub setting %s=%s", tostring(field), tostring(value))
  return true
end

local function reset_hub(hub)
  local data = save_store()
  if not data then return end
  data.hubs[hub_key(hub)] = nil
  debug_log("hub settings reset to global defaults")
end

local function task_bit_on(tasks)
  local t = tonumber(tasks)
  if not t then return true end
  return (math.floor(t / BLADE_TASK_BIT) % 2) == 1
end

local function hub_task_enabled(hub)
  local ok, tasks = pcall(function() return hub.Tasks end)
  if not ok then return true end
  return task_bit_on(tasks)
end

-- Selection policy ---------------------------------------------------------------------------------

-- Biggest group of (blueprint, role) wins. Ties prefer the configured defaults, then blueprint name.
-- The size of a group is its majority size (all bays accept both, it only ranks candidates).
local function majority_profile(infos, conf)
  conf = conf or cfg
  local groups = {}
  local total = 0
  for _, info in ipairs(infos) do
    if info then
      total = total + 1
      local key = tostring(info.blueprint or "?") .. "|" .. tostring(info.role)
      local g = groups[key]
      if not g then
        g = { key = key, blueprint = info.blueprint, role = info.role, count = 0, sizes = {} }
        groups[key] = g
      end
      g.count = g.count + 1
      g.sizes[info.size] = (g.sizes[info.size] or 0) + 1
    end
  end
  if total == 0 then return nil end

  local default_role = ROLES[conf.default_role] or 0
  local default_size = SIZES[conf.default_size] or 0

  local function majority_size(g)
    local best_size, best_count
    for size, count in pairs(g.sizes) do
      if not best_count or count > best_count then
        best_size, best_count = size, count
      elseif count == best_count then
        if size == default_size and best_size ~= default_size then
          best_size = size
        elseif size ~= default_size and best_size ~= default_size and size < best_size then
          best_size = size
        end
      end
    end
    return best_size
  end

  local best
  for _, g in pairs(groups) do
    g.size = majority_size(g)
    g.def_role = g.role == default_role
    g.def_size = g.size == default_size
    if not best then
      best = g
    else
      local better = false
      if g.count ~= best.count then
        better = g.count > best.count
      elseif g.def_role ~= best.def_role then
        better = g.def_role
      elseif g.def_size ~= best.def_size then
        better = g.def_size
      else
        better = tostring(g.blueprint or "") < tostring(best.blueprint or "")
      end
      if better then best = g end
    end
  end
  return {
    blueprint = best.blueprint,
    role = best.role,
    size = best.size,
    total = total,
    count = best.count,
  }
end

local function make_target(profile, conf)
  conf = conf or cfg
  if profile then
    return {
      blueprint = profile.blueprint,
      role = profile.role,
      size = profile.size,
      source = "majority",
      total = profile.total,
    }
  end
  return {
    blueprint = nil,
    role = ROLES[conf.default_role] or 0,
    size = SIZES[conf.default_size] or 0,
    source = "default",
    total = 0,
  }
end

-- Lower is better:
--   0 blueprint+role+size   1 blueprint+role   2 role+size   3 role
--   4 default role+size     5 default role     6 default size
--   7 blueprint only        8 any compatible blade in the hub
local function rank_candidate(c, target, conf)
  conf = conf or cfg
  local role_ok = c.role == target.role
  local size_ok = c.size == target.size
  local bp_ok = target.blueprint ~= nil and c.blueprint == target.blueprint
  local default_role = ROLES[conf.default_role] or 0
  local default_size = SIZES[conf.default_size] or 0

  if bp_ok and role_ok and size_ok then return 0 end
  if bp_ok and role_ok then return 1 end
  if role_ok and size_ok then return 2 end
  if role_ok then return 3 end
  if c.role == default_role and c.size == default_size then return 4 end
  if c.role == default_role then return 5 end
  if c.size == default_size then return 6 end
  if bp_ok then return 7 end
  return 8
end

local function choose_blade(candidates, target, conf)
  local best, best_rank
  for _, c in ipairs(candidates) do
    local r = rank_candidate(c, target, conf)
    if not best or r < best_rank then
      best, best_rank = c, r
    end
  end
  return best, best_rank
end

-- World reading ------------------------------------------------------------------------------------

local function read_registry_map()
  local reg = DCT.find("DCTBladeRegistryComponent")
  if not DCT.valid(reg) then return nil, nil end
  local map = {}
  local items
  local ok = pcall(function() items = reg.BladeS.Items end)
  if not ok or not items then return reg, map end
  local n = array_len(items)
  for i = 1, n do
    local okb, info = pcall(function()
      local b = items[i].Blade
      local id = tonumber(b.ID)
      if not id or id <= 0 then return nil end
      local bp = text_of(b.Blueprint)
      if bp == "" or bp == "None" then bp = nil end
      return {
        id = id,
        size = tonumber(b.Size) or 0,
        role = tonumber(b.Role) or 0,
        blueprint = bp,
        failed_slot = tonumber(b.FailedSlot) or -1,
      }
    end)
    if okb and info then map[info.id] = info end
  end
  return reg, map
end

local function read_hub_blades(hub, registry_map)
  local out = {}
  local mag
  local ok = pcall(function() mag = hub.Magazine end)
  if not ok or not mag then return out end
  local n = array_len(mag)
  for i = 1, n do
    local okb, cand = pcall(function()
      local e = mag[i]
      local item = text_of(e.Item)
      local count = tonumber(e.Count) or 0
      local inst = tonumber(e.Instance) or 0
      if item ~= "BladeS" and item ~= "BladeL" then return nil end
      if count <= 0 or inst <= 0 then return nil end
      local info = registry_map[inst]
      if not info then return nil end
      if info.failed_slot and info.failed_slot >= 0 then return nil end
      return {
        id = inst,
        item = item,
        mag_index = i,
        size = info.size,
        role = info.role,
        blueprint = info.blueprint,
        size_name = SIZE_NAMES[info.size] or tostring(info.size),
        role_name = ROLE_NAMES[info.role] or tostring(info.role),
      }
    end)
    if okb and cand then out[#out + 1] = cand end
  end
  return out
end

local function read_rack_profile(mf, registry_map, conf)
  local bays
  local ok = pcall(function() bays = mf.BladeRepair.Stock.Bays end)
  if not ok or not bays then return nil, 0 end
  local n = array_len(bays)
  local infos = {}
  for i = 1, n do
    local okb, info = pcall(function()
      local e = bays[i]
      local item = text_of(e.Item)
      local count = tonumber(e.Count) or 0
      local inst = tonumber(e.Instance) or 0
      if item == nil or item == "None" or count <= 0 or inst <= 0 then return nil end
      return registry_map[inst]
    end)
    if okb and info then infos[#infos + 1] = info end
  end
  return majority_profile(infos, conf or cfg), n
end

local function is_mainframe(o)
  if not DCT.valid(o) then return false end
  local ok, br = pcall(function() return o.BladeRepair end)
  if not ok or not DCT.valid(br) then return false end
  local ok2 = pcall(function()
    local bays = br.Stock.Bays
    return bays ~= nil
  end)
  return ok2
end

local function unique_hub_mainframes(hub)
  local out, seen = {}, {}
  local tgt
  local ok = pcall(function() tgt = hub.Targets end)
  if not ok or not tgt then return out end
  local n = array_len(tgt)
  for i = 1, n do
    local oko, o = pcall(function() return tgt[i] end)
    if oko and is_mainframe(o) then
      local a = addr_of(o)
      if a and not seen[a] then
        seen[a] = true
        out[#out + 1] = o
      end
    end
  end
  return out
end

local function get_bay(mf, bay_idx)
  local ok, bay = pcall(function() return mf.BladeRepair.Stock.Bays[bay_idx] end)
  if ok then return bay end
  return nil
end

local function set_bay(mf, bay_idx, item, instance, state_val, count)
  local p = "BladeRepair.Stock.Bays[" .. bay_idx .. "]"
  DCT.set(mf, p .. ".Item", item)
  DCT.set(mf, p .. ".Instance", instance)
  DCT.set(mf, p .. ".State", state_val)
  DCT.set(mf, p .. ".Count", count)
end

local function first_empty_bay(mf)
  local bays
  local ok = pcall(function() bays = mf.BladeRepair.Stock.Bays end)
  if not ok or not bays then return nil end
  local n = array_len(bays)
  for i = 1, n do
    local okb, empty = pcall(function()
      local e = bays[i]
      local item = text_of(e.Item)
      local inst = tonumber(e.Instance) or 0
      local count = tonumber(e.Count) or 0
      return item == nil or item == "None" or inst <= 0 or count <= 0
    end)
    if okb and empty then return i end
  end
  -- New mainframes can have a shorter Bays array; the remaining slots up to 8 are implied empty.
  if n < BLADE_BAY_COUNT then return n + 1 end
  return nil
end

local function total_empty_slots(n, existing_empty)
  local total = existing_empty or 0
  if n < BLADE_BAY_COUNT then total = total + (BLADE_BAY_COUNT - n) end
  return total
end

-- Makes sure the Bays array has an entry for bay_idx. Appends an empty DCTItemStack copied from a
-- stable donor array (another mainframe or a hub magazine) and clears it.
local function ensure_bay_entries(mf, bay_idx)
  local bays
  local ok = pcall(function() bays = mf.BladeRepair.Stock.Bays end)
  if not ok or not bays then return false, "no bay storage" end
  local n = array_len(bays)
  if n >= bay_idx then return true, n end
  if bay_idx > BLADE_BAY_COUNT then return false, "beyond bay capacity" end

  local donor = nil
  for _, other in ipairs(DCT.find_all("DCTMainframe") or {}) do
    if DCT.valid(other) and other:GetAddress() ~= mf:GetAddress() then
      local ob
      if pcall(function() ob = other.BladeRepair.Stock.Bays end) and ob and array_len(ob) > 0 then
        local okd = pcall(function() donor = ob[1] end)
        if okd and donor then break end
      end
    end
  end
  if not donor then
    for _, hub in ipairs(DCT.find_all("DCTBotHub") or {}) do
      local mag
      if pcall(function() mag = hub.Magazine end) and mag and array_len(mag) > 0 then
        local okd = pcall(function() donor = mag[1] end)
        if okd and donor then break end
      end
    end
  end
  if not donor then return false, "no donor bay to copy" end

  local added = 0
  while n < bay_idx do
    local idx = n + 1
    local ok_add = pcall(function() bays[idx] = donor end)
    if not ok_add then return false, "could not append bay " .. idx end
    local ok_clear = pcall(function()
      DCT.set(mf, "BladeRepair.Stock.Bays[" .. idx .. "].Item", "None")
      DCT.set(mf, "BladeRepair.Stock.Bays[" .. idx .. "].Instance", 0)
      DCT.set(mf, "BladeRepair.Stock.Bays[" .. idx .. "].State", 0)
      DCT.set(mf, "BladeRepair.Stock.Bays[" .. idx .. "].Count", 0)
    end)
    if not ok_clear then return false, "could not clear bay " .. idx end
    n = n + 1
    added = added + 1
  end
  if added > 0 then
    debug_log("%s: added %d missing bay slot(s) up to %d", rack_name(mf), added, n)
  end
  return true, n
end

local function rack_has_failure_or_job(mf)
  local ok, st = pcall(function() return mf.BladeRepair.State end)
  if not ok or not st then return true end
  if (tonumber(st.Job) or 0) ~= 0 then return true end
  local bays
  local okb = pcall(function() bays = mf.BladeRepair.Stock.Bays end)
  if not okb or not bays then return true end
  local n = array_len(bays)
  for i = 1, n do
    local oks, state_val = pcall(function() return tonumber(bays[i].State) or 0 end)
    if not oks or state_val ~= 0 then return true end
  end
  return false
end

local function hub_has_blade(hub, blade_id)
  local mag
  local ok = pcall(function() mag = hub.Magazine end)
  if not ok or not mag then return false end
  local n = array_len(mag)
  for i = 1, n do
    local okb, yes = pcall(function()
      local e = mag[i]
      local item = text_of(e.Item)
      local count = tonumber(e.Count) or 0
      local inst = tonumber(e.Instance) or 0
      return inst == blade_id and count > 0 and (item == "BladeS" or item == "BladeL")
    end)
    if okb and yes then return true end
  end
  return false
end

local function count_hub_spares(hub)
  local mag
  local ok = pcall(function() mag = hub.Magazine end)
  if not ok or not mag then return 0 end
  local count = 0
  for i = 1, array_len(mag) do
    pcall(function()
      local e = mag[i]
      local item = text_of(e.Item)
      local inst = tonumber(e.Instance) or 0
      local n = tonumber(e.Count) or 0
      if (item == "BladeS" or item == "BladeL") and inst > 0 and n > 0 then count = count + 1 end
    end)
  end
  return count
end

local function count_hub_empty_bays(hub)
  local count = 0
  for _, mf in ipairs(unique_hub_mainframes(hub)) do
    local bays
    local ok = pcall(function() bays = mf.BladeRepair.Stock.Bays end)
    if ok and bays then
      local n = array_len(bays)
      local existing = 0
      for i = 1, n do
        pcall(function()
          local e = bays[i]
          local item = text_of(e.Item)
          local inst = tonumber(e.Instance) or 0
          local c = tonumber(e.Count) or 0
          if item == nil or item == "None" or inst <= 0 or c <= 0 then existing = existing + 1 end
        end)
      end
      count = count + total_empty_slots(n, existing)
    end
  end
  return count
end

-- Runtime state (plain values only, reset on world change / reload) ---------------------------------

local runtime = {
  world_addr = nil,
  hubs = {},      -- hub address -> staged/inflight record
  claims = {},    -- mainframe address -> hub address
  warned = {},    -- rack address .. ":" .. bay -> true once warned
  token = 0,
}

local function release_record(haddr, rec)
  if rec.rack_addr and runtime.claims[rec.rack_addr] == haddr then
    runtime.claims[rec.rack_addr] = nil
  end
  runtime.hubs[haddr] = nil
end

local function abort_staged(haddr, clear_bay)
  local rec = runtime.hubs[haddr]
  if not rec then return end
  if rec.phase == "staged" and clear_bay ~= false and DCT.valid(rec.rack_ref) then
    pcall(function()
      local bay = get_bay(rec.rack_ref, rec.bay_idx)
      if bay and text_of(bay.Item) == rec.blade_item
        and (tonumber(bay.Instance) or 0) == rec.blade_id
        and (tonumber(bay.State) or 0) == 0 then
        set_bay(rec.rack_ref, rec.bay_idx, "None", 0, 0, 0)
      end
    end)
  end
  release_record(haddr, rec)
end

local function reset_runtime()
  if hub_ui then pcall(hub_ui.reset) end
  -- Never drop a staged blade without taking it out of the bay again.
  local list = {}
  for haddr, rec in pairs(runtime.hubs) do list[#list + 1] = haddr end
  for _, haddr in ipairs(list) do
    local rec = runtime.hubs[haddr]
    if rec then
      if rec.phase == "staged" then
        abort_staged(haddr, true)
      else
        release_record(haddr, rec)
      end
    end
  end
  runtime.hubs = {}
  runtime.claims = {}
  runtime.warned = {}
  runtime.world_addr = nil
end

local function hub_has_failure_work(hub)
  local mfs = unique_hub_mainframes(hub)
  for _, mf in ipairs(mfs) do
    if rack_has_failure_or_job(mf) then return true end
  end
  return false
end

local function trigger_staged(haddr, expected_world, token)
  local rec = runtime.hubs[haddr]
  if not rec or rec.phase ~= "staged" or rec.token ~= token then return end
  if world_addr() ~= expected_world or rec.world_addr ~= expected_world then
    abort_staged(haddr, false)
    return
  end
  if not is_host() then
    abort_staged(haddr, true)
    return
  end
  local mf, hub = rec.rack_ref, rec.hub_ref
  if not DCT.valid(mf) or not DCT.valid(hub) then
    abort_staged(haddr, false)
    return
  end
  local bay = get_bay(mf, rec.bay_idx)
  if not bay then
    abort_staged(haddr, false)
    return
  end
  local item = text_of(bay.Item)
  local inst = tonumber(bay.Instance) or 0
  local stval = tonumber(bay.State) or 0
  local cnt = tonumber(bay.Count) or 0
  if item ~= rec.blade_item or inst ~= rec.blade_id or stval ~= 0 or cnt <= 0 then
    -- The game or another mod already changed the bay; leave it alone.
    abort_staged(haddr, false)
    return
  end
  if not hub_has_blade(hub, rec.blade_id) then
    debug_log("aborted %s: spare #%d is no longer in %s", rack_name(mf), rec.blade_id, hub_name(hub))
    abort_staged(haddr, true)
    return
  end
  if rack_has_failure_or_job(mf) or hub_has_failure_work(hub) then
    debug_log("aborted %s: a blade failure has priority", rack_name(mf))
    abort_staged(haddr, true)
    return
  end

  local ok, err = pcall(function()
    -- Clear the staged spare and request the game's own blade swap in the same step.
    set_bay(mf, rec.bay_idx, "None", 0, 0, 0)
    DCT.set(mf, "BladeRepair.State.Job", JOB_BLADE_SWAP)
    DCT.set(mf, "BladeRepair.State.Slot", rec.slot)
    DCT.set(mf, "BladeRepair.State.BayItem", rec.blade_item)
    DCT.set(mf, "BladeRepair.State.Level", 1.0)
    DCT.set(mf, "BladeRepair.State.Flags", 0)
    DCT.set(mf, "BladeRepair.State.Bits", 0)
    DCT.set(mf, "BladeRepair.State.Layout", 0)
  end)
  if not ok then
    DCT.warn("could not start blade swap for %s: %s", rack_name(mf), tostring(err))
    abort_staged(haddr, true)
    return
  end

  rec.phase = "inflight"
  rec.started_at = os.time()
  DCT.log("BladeBots: requested %s in %s (bay %d) from %s",
    describe_blade(rec.blade_size_name, rec.blade_role_name, rec.blade_bp),
    rack_name(mf), rec.bay_idx, hub_name(hub))
end

local function try_trigger(haddr, expected_world, token, attempt)
  local rec = runtime.hubs[haddr]
  if not rec or rec.phase ~= "staged" or rec.token ~= token then return end
  if rec.staged_time ~= nil then
    local now = game_time()
    if now == nil or now <= rec.staged_time then
      if attempt < STAGE_MAX_RETRIES then
        DCT.after(STAGE_RETRY_MS, function()
          local okc, errc = pcall(try_trigger, haddr, expected_world, token, attempt + 1)
          if not okc then
            DCT.warn("trigger retry for hub %s failed: %s", tostring(haddr), tostring(errc))
            local cur = runtime.hubs[haddr]
            if cur and cur.token == token then abort_staged(haddr, true) end
          end
        end)
      else
        debug_log("no game tick while staging for hub %s; cleaning up", tostring(haddr))
        abort_staged(haddr, true)
      end
      return
    end
  end
  local okc, errc = pcall(trigger_staged, haddr, expected_world, token)
  if not okc then
    DCT.warn("trigger for hub %s failed: %s", tostring(haddr), tostring(errc))
    local cur = runtime.hubs[haddr]
    if cur and cur.token == token then abort_staged(haddr, true) end
  end
end

local function stage_job(hub, haddr, mf, maddr, bay_idx, cand, target, rank, waddr)
  local ready, info = ensure_bay_entries(mf, bay_idx)
  if not ready then
    DCT.warn("could not prepare bay %d in %s: %s", bay_idx, rack_name(mf), tostring(info))
    return
  end
  local ok, err = pcall(function()
    set_bay(mf, bay_idx, cand.item, cand.id, 0, 1)
  end)
  if not ok then
    DCT.warn("could not stage spare #%d in %s: %s", cand.id, rack_name(mf), tostring(err))
    pcall(function()
      local bay = get_bay(mf, bay_idx)
      if bay and (tonumber(bay.Instance) or 0) == cand.id then set_bay(mf, bay_idx, "None", 0, 0, 0) end
    end)
    return
  end

  runtime.token = runtime.token + 1
  local token = runtime.token
  local rec = {
    phase = "staged",
    token = token,
    world_addr = waddr,
    hub_addr = haddr,
    hub_ref = hub,
    rack_addr = maddr,
    rack_ref = mf,
    bay_idx = bay_idx,
    slot = bay_idx - 1,
    blade_id = cand.id,
    blade_item = cand.item,
    blade_size = cand.size,
    blade_role = cand.role,
    blade_size_name = cand.size_name,
    blade_role_name = cand.role_name,
    blade_bp = cand.blueprint,
    target_source = target.source,
    target_rank = rank,
    started_at = os.time(),
    staged_time = game_time(),
  }
  runtime.hubs[haddr] = rec
  runtime.claims[maddr] = haddr
  runtime.warned[maddr .. ":" .. bay_idx] = nil

  debug_log("staged %s (#%d) for %s bay %d: target=%s rank=%d",
    describe_blade(cand.size_name, cand.role_name, cand.blueprint), cand.id,
    rack_name(mf), bay_idx, target.source, rank)

  DCT.after(STAGE_DELAY_MS, function()
    local okc, errc = pcall(try_trigger, haddr, waddr, token, 0)
    if not okc then
      DCT.warn("trigger for hub %s failed: %s", tostring(haddr), tostring(errc))
      local cur = runtime.hubs[haddr]
      if cur and cur.token == token then abort_staged(haddr, true) end
    end
  end)
end

local function update_runtime(waddr)
  local list = {}
  for haddr, rec in pairs(runtime.hubs) do
    list[#list + 1] = { haddr = haddr, rec = rec }
  end
  for _, item in ipairs(list) do
    local haddr, rec = item.haddr, item.rec
    if rec.world_addr ~= waddr then
      if rec.phase == "staged" then abort_staged(haddr, true) else release_record(haddr, rec) end
    elseif rec.phase == "inflight" then
      local mf = rec.rack_ref
      if not DCT.valid(mf) then
        release_record(haddr, rec)
      else
        local ok, st = pcall(function() return mf.BladeRepair.State end)
        if not ok or not st then
          release_record(haddr, rec)
        else
          local job = tonumber(st.Job) or 0
          local slot = tonumber(st.Slot) or 0
          if job == JOB_BLADE_SWAP and slot == rec.slot then
            if os.time() - (rec.started_at or 0) > INFLIGHT_TIMEOUT_S then
              DCT.warn("blade job for %s timed out; tracking released", rack_name(mf))
              local t = T()
              pcall(toast, string.format(t.timeout or t.installed or "BladeBots: job timeout", rack_name(mf)), "warning")
              release_record(haddr, rec)
            end
          else
            local bay = get_bay(mf, rec.bay_idx)
            local installed = bay and (tonumber(bay.Instance) or 0)
            if job == 0 and installed and installed > 0 then
              local size_name, role_name, bp = rec.blade_size_name, rec.blade_role_name, rec.blade_bp
              local okr = pcall(function()
                local _, rmap = read_registry_map()
                local info = rmap and rmap[installed]
                if info then
                  size_name = SIZE_NAMES[info.size] or size_name
                  role_name = ROLE_NAMES[info.role] or role_name
                  bp = info.blueprint or bp
                end
              end)
              local desc = describe_blade(size_name, role_name, bp)
              DCT.log("BladeBots: %s installed in %s (bay %d)", desc, rack_name(mf), rec.bay_idx)
              local t = T()
              pcall(toast, string.format(t.installed, desc, rack_name(mf), rec.bay_idx), "success")
            else
              debug_log("blade job for %s ended without an installed blade", rack_name(mf))
            end
            release_record(haddr, rec)
          end
        end
      end
    elseif rec.phase == "staged" then
      if os.time() - (rec.started_at or 0) > STAGE_TIMEOUT_S then
        DCT.warn("staging for %s timed out; cleaning up", rack_name(rec.rack_ref))
        abort_staged(haddr, true)
      end
    end
  end
end

local function process_hub(hub, haddr, registry_map, waddr)
  if runtime.hubs[haddr] then return end
  local hs = hub_effective(hub)
  if not hs.enabled then
    debug_log("%s is disabled for this hub", hub_name(hub))
    return
  end
  if not hub_task_enabled(hub) then
    debug_log("%s: the game's Blade swaps task is off in this hub", hub_name(hub))
    return
  end
  local mfs = unique_hub_mainframes(hub)
  if #mfs == 0 then return end

  -- A real blade failure waiting for a bot goes first: do not queue anything in this hub meanwhile.
  for _, mf in ipairs(mfs) do
    if rack_has_failure_or_job(mf) then
      debug_log("%s waits: failure job pending on %s", hub_name(hub), rack_name(mf))
      return
    end
  end

  for _, mf in ipairs(mfs) do
    local maddr = addr_of(mf)
    if maddr and not runtime.claims[maddr] then
      local bay_idx = first_empty_bay(mf)
      if bay_idx then
        local profile = read_rack_profile(mf, registry_map, hs)
        local target = make_target(hs.policy == "default" and nil or profile, hs)
        local candidates = read_hub_blades(hub, registry_map)
        if #candidates == 0 then
          local key = maddr .. ":" .. bay_idx
          if not runtime.warned[key] then
            runtime.warned[key] = true
            DCT.log("BladeBots: no spare blade in %s for %s (bay %d)",
              hub_name(hub), rack_name(mf), bay_idx)
            local t = T()
            pcall(toast, string.format(t.no_blades, hub_name(hub), rack_name(mf)), "warning")
          end
        else
          local chosen, rank = choose_blade(candidates, target, hs)
          if chosen then
            local profile_desc = profile and describe_blade(SIZE_NAMES[profile.size], ROLE_NAMES[profile.role], profile.blueprint) or "empty"
            if hs.policy == "default" then profile_desc = "default only" end
            debug_log("%s bay %d: profile=%s chosen=%s (#%d) rank=%d candidates=%d",
              rack_name(mf), bay_idx, profile_desc,
              describe_blade(chosen.size_name, chosen.role_name, chosen.blueprint), chosen.id, rank, #candidates)
            stage_job(hub, haddr, mf, maddr, bay_idx, chosen, target, rank, waddr)
          end
        end
        return -- at most one new job per hub per scan
      end
    end
  end
end

local next_scan = 0

local function scan()
  if cfg.enabled == false then return end
  if not is_host() then return end
  local waddr = world_addr()
  if not waddr then return end
  if runtime.world_addr ~= waddr then
    reset_runtime()
    runtime.world_addr = waddr
  end
  local reg, registry_map = read_registry_map()
  if not reg or not registry_map then return end
  local hubs = DCT.find_all("DCTBotHub") or {}
  for _, hub in ipairs(hubs) do
    if DCT.valid(hub) then
      local haddr = addr_of(hub)
      if haddr then
        local ok, err = pcall(process_hub, hub, haddr, registry_map, waddr)
        if not ok then DCT.warn("hub %s: %s", tostring(haddr), tostring(err)) end
      end
    end
  end
end

-- Bot Hub window section (Option A) ----------------------------------------------------------------

hub_ui = UI.create({
  DCT = DCT,
  get_global = function() return cfg end,
  get_hub = function(hub) return hub_effective(hub) end,
  set_hub = function(hub, field, value) return set_hub_field(hub, field, value) end,
  reset_hub = function(hub) reset_hub(hub) end,
  hub_status = function(hub)
    return {
      spares = count_hub_spares(hub),
      empty_bays = count_hub_empty_bays(hub),
      task_on = hub_task_enabled(hub),
    }
  end,
  is_host = function() return is_host() end,
  hub_label = function(hub) return hub_name(hub) end,
})

pcall(DCT.hook, "/Script/AITycoon.DCTPlayerController:ClientOpenBotPanel", function(_, station)
  local actor = station
  local ok = pcall(function() actor = station:get() end)
  if ok and DCT.valid(actor) then hub_ui.set_station(actor) end
end)

pcall(DCT.key, "LEFT_MOUSE_BUTTON", function()
  hub_ui.click()
end)

DCT.every(200, function()
  if not DCT.world() then return end
  hub_ui.tick()
end)

-- Events and timers --------------------------------------------------------------------------------

DCT.on("game_ready", function()
  reset_runtime()
  next_scan = os.time() + 1
end)

DCT.on("map_loaded", function()
  reset_runtime()
  next_scan = os.time() + 1
end)

DCT.on("data_reloaded", function()
  local fresh = normalize(DCT.config(DEFAULTS))
  for k, v in pairs(fresh) do cfg[k] = v end
  debug_log("config reloaded")
end)

pcall(DCT.on_spawn, "DCTGameState", function()
  reset_runtime()
  next_scan = os.time() + 1
end)

DCT.every(SCAN_TICK_MS, function()
  if not is_host() then return end
  local waddr = world_addr()
  if not waddr then return end
  if runtime.world_addr ~= waddr then
    reset_runtime()
    runtime.world_addr = waddr
  end
  update_runtime(waddr)
  if cfg.enabled == false then return end
  local now = os.time()
  if now < next_scan then return end
  next_scan = now + cfg.interval
  scan()
end)

DCT.log("Blade Bots %s loaded: %s, default %s %s, interval %ss",
  VERSION,
  cfg.enabled and "on" or "off",
  tostring(cfg.default_size), tostring(cfg.default_role), tostring(cfg.interval))

-- In-game tests (MCP run_tests) ----------------------------------------------------------------

DCT.test("BladeBots: config normalization", function(check)
  local c = normalize({ default_role = "MINING", default_size = "l", interval = 999 })
  check.equal(c.default_role, "mining", "role is case-insensitive")
  check.equal(c.default_size, "L", "size is case-insensitive")
  check.equal(c.interval, 300, "interval is clamped")
  local bad = normalize({ default_role = "nope", default_size = "XL", interval = 0 })
  check.equal(bad.default_role, "compute", "invalid role falls back")
  check.equal(bad.default_size, "S", "invalid size falls back")
  check.equal(bad.interval, 1, "interval minimum")
end)

DCT.test("BladeBots: majority blueprint and role", function(check)
  local conf = normalize(DEFAULTS)
  local infos = {
    { blueprint = "Bp1", role = 0, size = 0 },
    { blueprint = "Bp1", role = 0, size = 0 },
    { blueprint = "Bp1", role = 0, size = 0 },
    { blueprint = "Bp2", role = 0, size = 1 },
  }
  local p = majority_profile(infos, conf)
  check.equal(p.blueprint, "Bp1", "majority blueprint")
  check.equal(p.role, 0, "majority role")
  check.equal(p.size, 0, "majority size")
  local target = make_target(p, conf)
  local chosen, rank = choose_blade({
    { id = 2, blueprint = "Bp2", role = 0, size = 1 },
    { id = 3, blueprint = "Bp1", role = 0, size = 1 },
    { id = 1, blueprint = "Bp1", role = 0, size = 0 },
  }, target, conf)
  check.equal(chosen.id, 1, "exact blueprint/role/size preferred")
  check.equal(rank, 0, "exact match rank")
end)

DCT.test("BladeBots: empty mainframe uses defaults then fallback", function(check)
  local conf = normalize(DEFAULTS)
  local p = majority_profile({}, conf)
  check.equal(p, nil, "no blades means no profile")
  local target = make_target(p, conf)
  check.equal(target.source, "default", "default policy")
  check.equal(target.role, 0, "default compute")
  check.equal(target.size, 0, "default S")

  local c1, r1 = choose_blade({
    { id = 1, blueprint = "MiningS", role = 2, size = 0 },
    { id = 2, blueprint = "InferenceL", role = 1, size = 1 },
    { id = 3, blueprint = "ComputeS", role = 0, size = 0 },
  }, target, conf)
  check.equal(c1.id, 3, "default role+size beats other roles")
  check.equal(r1, 2, "default role+size rank")

  local c2, r2 = choose_blade({
    { id = 1, blueprint = "MiningS", role = 2, size = 0 },
    { id = 2, blueprint = "ComputeL", role = 0, size = 1 },
  }, target, conf)
  check.equal(c2.id, 2, "default role with other size beats other role")
  check.equal(r2, 3, "role match rank")

  local c3, r3 = choose_blade({
    { id = 1, blueprint = "StorageL", role = 3, size = 1 },
  }, target, conf)
  check.equal(c3.id, 1, "any compatible blade is the last fallback")
  check.equal(r3, 8, "any fallback rank")
end)

DCT.test("BladeBots: fallback A when majority blueprint is not in hub", function(check)
  local conf = normalize(DEFAULTS)
  local p = { blueprint = "BpStorage", role = 3, size = 1, total = 8, count = 8 }
  local target = make_target(p, conf)
  local chosen = choose_blade({
    { id = 1, blueprint = "BpInference", role = 1, size = 1 },
    { id = 2, blueprint = "BpComputeS", role = 0, size = 0 },
    { id = 3, blueprint = "BpComputeL", role = 0, size = 1 },
  }, target, conf)
  check.equal(chosen.id, 2, "default role+size is preferred over any other blade")
end)

DCT.test("BladeBots: majority tie prefers default size", function(check)
  local conf = normalize(DEFAULTS)
  local infos = {
    { blueprint = "BpL", role = 0, size = 1 },
    { blueprint = "BpL", role = 0, size = 1 },
    { blueprint = "BpS", role = 0, size = 0 },
    { blueprint = "BpS", role = 0, size = 0 },
  }
  local p = majority_profile(infos, conf)
  check.equal(p.blueprint, "BpS", "default size S breaks the tie")
  check.equal(p.size, 0, "tie size")
end)

DCT.test("BladeBots: per-hub settings and blade task bit", function(check)
  local conf = normalize(DEFAULTS)
  local d = effective_hub({}, conf)
  check.equal(d.enabled, true, "default hub enabled")
  check.equal(d.policy, "auto", "default policy auto")
  check.equal(d.default_role, "compute", "default role inherits global")
  check.equal(d.default_size, "S", "default size inherits global")
  check.equal(d.has_role, false, "no override yet")

  local c = effective_hub({ enabled = false, policy = "default", default_role = "MINING", default_size = "l" }, conf)
  check.equal(c.enabled, false, "hub override can disable")
  check.equal(c.policy, "default", "hub override policy default")
  check.equal(c.default_role, "mining", "hub override role normalized")
  check.equal(c.default_size, "L", "hub override size normalized")
  check.equal(c.has_role, true, "override flag")
  check.equal(effective_hub({ default_role = "nope", default_size = "XL" }, conf).default_role, "compute", "invalid hub role falls back")
  check.equal(task_bit_on(511), true, "511 has the blade swaps bit")
  check.equal(task_bit_on(511 - 64), false, "clearing bit 64 disables blade swaps")
  check.equal(task_bit_on(nil), true, "missing tasks does not block")
  check.equal(total_empty_slots(0, 0), 8, "an empty mainframe implies 8 bay slots")
  check.equal(total_empty_slots(4, 0), 4, "a 4-bay mainframe implies 4 more")
  check.equal(total_empty_slots(8, 0), 0, "a full mainframe has no empty slot")
  check.equal(total_empty_slots(5, 1), 4, "existing empty plus implied slots")
end)
