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

local VERSION = "1.8.1"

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
local ROLE_CYCLE = { "compute", "inference", "mining", "storage" }
local SIZES = { S = 0, L = 1 }
local SIZE_NAMES = { [0] = "S", [1] = "L" }
local ITEM_NAMES = { [0] = "BladeS", [1] = "BladeL" }
local GROUP_MODES = { "auto", "fixed", "roles", "sizes", "both", "mixed" }
local GROUP_MODE_SET = { auto = true, fixed = true, roles = true, sizes = true, both = true, mixed = true }
local GROUP_LETTERS = "ABCDEF" -- RackGroup 1..6 = A..F; RackGroup 0 (and other values) = Unassigned
local UNASSIGNED_GROUP = 0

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
    no_blades = "BladeBots: no spare blade in %s or its shelves for %s",
    no_group_blade = "BladeBots: waiting for %s %s blade for %s (%s, bay %d)",
    no_mix_blade = "BladeBots: waiting for %s for %s (%s mix)",
    timeout = "BladeBots: blade job for %s did not finish in time; leaving it to the game",
  },
  es = {
    installed = "BladeBots: %s instalado en %s (bahía %d)",
    no_blades = "BladeBots: no hay blade repuesto en %s ni en sus estanterías para %s",
    no_group_blade = "BladeBots: esperando blade %s %s para %s (%s, bahía %d)",
    no_mix_blade = "BladeBots: esperando %s para %s (mezcla de %s)",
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
    enabled = raw.enabled == true,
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

-- Per-group (RackGroup) policies ----------------------------------------------------------------

-- Verified in game with WBP_DCT_RackService_C.GroupSelector:
--   RackGroup 0 = "-" (Unassigned), 1 = A, 2 = B, 3 = C, 4 = D, 5 = E, 6 = F.
local function group_letter(group_id)
  local n = tonumber(group_id)
  if n and n >= 1 and n <= #GROUP_LETTERS then
    return GROUP_LETTERS:sub(n, n)
  end
  return nil
end

local function group_label(group_id)
  return group_letter(group_id) or "unassigned"
end

local function group_log_label(group_id)
  local letter = group_letter(group_id)
  return letter and ("group " .. letter) or "unassigned"
end

local function rack_group_id(mf)
  local ok, g = pcall(function() return tonumber(mf.RackGroup) end)
  if ok and g and g >= 1 and g <= #GROUP_LETTERS then return g end
  return UNASSIGNED_GROUP
end

local function group_key(group_id)
  local letter = group_letter(group_id)
  if letter then return "group_" .. letter end
  return "group_unassigned"
end

-- One-time migration of the older group keys:
--   * v1.5.0 and earlier: numeric keys group_0..group_6 (raw RackGroup values)
--   * v1.5.1/v1.5.2: letter keys shifted by one (group_A meant raw 0, group_B raw 1, ...,
--     group_G/group_unassigned raw 6)
local function migrate_groups()
  local data = save_store()
  if not data then return end
  if data.groups_version == 2 then return end
  local groups = type(data.groups) == "table" and data.groups or {}
  local migrated = {}
  local function put(key, entry)
    if type(entry) == "table" and migrated[key] == nil then migrated[key] = entry end
  end
  for n = 0, #GROUP_LETTERS do
    local key = "group_" .. tostring(n)
    if type(groups[key]) == "table" then
      if n == 0 then put("group_unassigned", groups[key])
      else put("group_" .. GROUP_LETTERS:sub(n, n), groups[key]) end
    end
  end
  local old_letter = {
    group_A = "group_unassigned",
    group_B = "group_A", group_C = "group_B", group_D = "group_C",
    group_E = "group_D", group_F = "group_E", group_G = "group_F",
    group_unassigned = "group_F",
  }
  for old, target in pairs(old_letter) do
    if type(groups[old]) == "table" then put(target, groups[old]) end
  end
  for k, v in pairs(groups) do
    if type(v) == "table" and migrated[k] == nil then
      local numeric = type(k) == "string" and k:match("^group_%d+$") ~= nil
      if not numeric and old_letter[k] == nil then migrated[k] = v end
    end
  end
  data.groups = migrated
  data.groups_version = 2
  debug_log("migrated group settings to the game's A-F/Unassigned mapping")
end

local function group_override(group_id, create)
  migrate_groups()
  local data = save_store()
  if not data then return nil end
  if type(data.groups) ~= "table" then
    if not create then return nil end
    data.groups = {}
  end
  local key = group_key(group_id)
  local entry = data.groups[key]
  if type(entry) ~= "table" then
    if not create then return nil end
    entry = {}
    data.groups[key] = entry
  end
  return entry
end

-- A mixed group layout has one (role, size) entry per mainframe bay (always 8). The entry at slot i
-- is the exact blade type that physical bay i must hold.
local function normalize_mix(raw_layout, fallback_role, fallback_size)
  fallback_role = tostring(fallback_role or DEFAULTS.default_role):lower()
  if not ROLES[fallback_role] then fallback_role = DEFAULTS.default_role end
  fallback_size = tostring(fallback_size or DEFAULTS.default_size):upper()
  if not SIZES[fallback_size] then fallback_size = DEFAULTS.default_size end
  local out = {}
  for i = 1, BLADE_BAY_COUNT do
    local e = type(raw_layout) == "table" and raw_layout[i] or nil
    local role, size
    if type(e) == "table" then
      role, size = e.role or e[1], e.size or e[2]
    elseif type(e) == "string" then
      role, size = e:match("^([^:]+):(.+)$")
    end
    role = tostring(role or fallback_role):lower()
    if not ROLES[role] then role = fallback_role end
    size = tostring(size or fallback_size):upper()
    if not SIZES[size] then size = fallback_size end
    out[i] = { role = role, size = size }
  end
  return out
end

local function default_mix(role, size)
  return normalize_mix(nil, role, size)
end

local function effective_group(raw, hub_conf, conf)
  raw = type(raw) == "table" and raw or {}
  conf = conf or cfg
  local base_role = tostring((hub_conf and hub_conf.default_role) or conf.default_role):lower()
  if not ROLES[base_role] then base_role = DEFAULTS.default_role end
  local base_size = tostring((hub_conf and hub_conf.default_size) or conf.default_size):upper()
  if not SIZES[base_size] then base_size = DEFAULTS.default_size end
  local role = tostring(raw.default_role or base_role):lower()
  if not ROLES[role] then role = base_role end
  local size = tostring(raw.default_size or base_size):upper()
  if not SIZES[size] then size = base_size end
  local mode = raw.mode
  if not GROUP_MODE_SET[mode] then mode = "auto" end
  return {
    mode = mode,
    default_role = role,
    default_size = size,
    layout = normalize_mix(raw.layout, role, size),
    has_mode = raw.mode ~= nil,
    has_role = raw.default_role ~= nil,
    has_size = raw.default_size ~= nil,
    has_layout = raw.layout ~= nil,
  }
end

local function group_effective(group_id, hub_conf)
  return effective_group(group_override(group_id, false), hub_conf, cfg)
end

-- Returns the defaults a non-auto group would inherit from the hub, plus which ones are missing.
local function group_defaults_to_materialize(entry, hub_conf)
  if type(entry) ~= "table" or not hub_conf then return nil, nil, false, false end
  local mode = entry.mode
  if mode == nil or mode == "auto" then return nil, nil, false, false end
  local role = entry.default_role or hub_conf.default_role
  local size = entry.default_size or hub_conf.default_size
  return role, size, entry.default_role == nil, entry.default_size == nil
end

local function ensure_group_defaults(group_id, hub)
  if not hub then return false end
  local okh = pcall(function() return hub.Number end)
  if not okh then return false end
  local entry = group_override(group_id, false)
  if type(entry) ~= "table" then return false end
  local hs = hub_effective(hub)
  local role, size, need_role, need_size = group_defaults_to_materialize(entry, hs)
  if not role and not size then return false end
  local changed = false
  if need_role and role then entry.default_role = role; changed = true end
  if need_size and size then entry.default_size = size; changed = true end
  if entry.mode == "mixed" and type(entry.layout) ~= "table" then
    local mix_role = entry.default_role or role or hs.default_role
    local mix_size = entry.default_size or size or hs.default_size
    entry.layout = default_mix(mix_role, mix_size)
    changed = true
  end
  if changed then
    debug_log("%s materialized hub defaults: role=%s size=%s", group_log_label(group_id), tostring(entry.default_role), tostring(entry.default_size))
  end
  return changed
end

local function set_group_field(group_id, field, value, hub)
  local entry = group_override(group_id, true)
  if not entry then return false end
  entry[field] = value
  if field == "mode" and value ~= "auto" then
    ensure_group_defaults(group_id, hub)
  end
  debug_log("%s setting %s=%s", group_log_label(group_id), tostring(field), tostring(value))
  return true
end

local function set_group_mix_slot(group_id, idx, field, value, hub)
  local entry = group_override(group_id, true)
  if not entry then return false end
  if entry.mode ~= "mixed" then return false end
  ensure_group_defaults(group_id, hub)
  idx = math.floor(tonumber(idx) or 0)
  if idx < 1 or idx > BLADE_BAY_COUNT then return false end
  local hs = hub and hub_effective(hub) or { default_role = cfg.default_role, default_size = cfg.default_size }
  local layout = normalize_mix(entry.layout, entry.default_role or hs.default_role, entry.default_size or hs.default_size)
  local slot = layout[idx]
  if field == "role" then
    value = tostring(value or ""):lower()
    if not ROLES[value] then return false end
    slot.role = value
  elseif field == "size" then
    value = tostring(value or ""):upper()
    if not SIZES[value] then return false end
    slot.size = value
  else
    return false
  end
  layout[idx] = slot
  entry.layout = layout
  debug_log("%s mix slot %d %s=%s", group_log_label(group_id), idx, tostring(field), tostring(value))
  return true
end

local function reset_group_mix(group_id, hub)
  local entry = group_override(group_id, true)
  if not entry then return false end
  local hs = hub and hub_effective(hub) or { default_role = cfg.default_role, default_size = cfg.default_size }
  entry.layout = default_mix(entry.default_role or hs.default_role, entry.default_size or hs.default_size)
  debug_log("%s mix reset", group_log_label(group_id))
  return true
end

local function reset_group(group_id)
  migrate_groups()
  local data = save_store()
  if not data then return end
  if type(data.groups) == "table" then data.groups[group_key(group_id)] = nil end
  debug_log("%s settings reset", group_log_label(group_id))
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

-- Strict policies (group fixed/varied and hub "Default only") require the exact role and size.
-- They never fall back to another blade type; if none is available the rack waits.
local function strict_candidates(candidates, target, strict)
  if not strict then return candidates end
  local out = {}
  if not target then return out end
  for _, c in ipairs(candidates) do
    if c.role == target.role and c.size == target.size then out[#out + 1] = c end
  end
  return out
end

local function group_racks(group_id)
  local list = {}
  for _, mf in ipairs(DCT.find_all("DCTMainframe") or {}) do
    if DCT.valid(mf) and rack_group_id(mf) == group_id then list[#list + 1] = mf end
  end
  table.sort(list, function(a, b)
    local an, bn = rack_name(a), rack_name(b)
    if an ~= bn then return an < bn end
    local af, bf = "", ""
    pcall(function() af = a:GetFName():ToString() end)
    pcall(function() bf = b:GetFName():ToString() end)
    return af < bf
  end)
  return list
end

local function group_rack_index(mf, group_id)
  local racks = group_racks(group_id)
  local addr = addr_of(mf)
  for i, r in ipairs(racks) do
    if addr and addr_of(r) == addr then return i, #racks end
  end
  return 1, #racks
end

local function group_type_for(g, idx)
  idx = math.max(1, tonumber(idx) or 1)
  local role, size = g.default_role, g.default_size
  if g.mode == "roles" then
    local start = 1
    for i, r in ipairs(ROLE_CYCLE) do
      if r == g.default_role then start = i; break end
    end
    role = ROLE_CYCLE[((start - 1 + (idx - 1)) % #ROLE_CYCLE) + 1]
  elseif g.mode == "sizes" then
    local other = g.default_size == "S" and "L" or "S"
    size = ((idx - 1) % 2 == 0) and g.default_size or other
  elseif g.mode == "both" then
    local combos, seen = {}, {}
    local function add(r, s)
      local k = r .. "|" .. s
      if not seen[k] then seen[k] = true; combos[#combos + 1] = { role = r, size = s } end
    end
    add(g.default_role, g.default_size)
    for _, r in ipairs(ROLE_CYCLE) do
      if r ~= g.default_role then add(r, g.default_size) end
    end
    local other = g.default_size == "S" and "L" or "S"
    add(g.default_role, other)
    for _, r in ipairs(ROLE_CYCLE) do
      if r ~= g.default_role then add(r, other) end
    end
    local c = combos[((idx - 1) % #combos) + 1]
    role, size = c.role, c.size
  end
  return role, size
end

-- Returns nil when the group uses the hub's normal policy (mode auto). Otherwise returns the
-- explicit target blade type for this rack, the fallback defaults, the group id and the mode.
local function group_target_for_rack(mf, hs)
  local gid = rack_group_id(mf)
  local g = group_effective(gid, hs)
  if g.mode == "auto" or g.mode == "mixed" then return nil, nil, gid, g end
  local idx = 1
  if g.mode == "roles" or g.mode == "sizes" or g.mode == "both" then
    idx = group_rack_index(mf, gid)
  end
  local role, size = group_type_for(g, idx)
  local conf = { default_role = role, default_size = size }
  local target = make_target(nil, conf)
  target.source = "group_" .. g.mode
  local fallback = { default_role = g.default_role, default_size = g.default_size }
  return target, fallback, gid, g
end

-- Mixed group layout planning ----------------------------------------------------------------------
-- The 8-slot layout is positional: layout[i] is the blade type that physical bay i must contain.
-- Empty bays are filled with their slot type, and an occupied bay with another type is swapped for
-- its slot type. Unknown occupied blades are left alone.

local function plan_mixed_bays(layout, bays)
  layout = type(layout) == "table" and layout or {}
  bays = type(bays) == "table" and bays or {}
  local tasks = {}
  for i = 1, BLADE_BAY_COUNT do
    local e = layout[i] or {}
    local role = tostring(e.role or DEFAULTS.default_role):lower()
    if not ROLES[role] then role = DEFAULTS.default_role end
    local size = tostring(e.size or DEFAULTS.default_size):upper()
    if not SIZES[size] then size = DEFAULTS.default_size end
    local target_key = role .. ":" .. size
    local b = bays[i]
    if b == nil then
      tasks[#tasks + 1] = {
        bay_idx = i, role = role, size = size, key = target_key, replace = false,
      }
    elseif b.key and b.key ~= target_key then
      tasks[#tasks + 1] = {
        bay_idx = i, role = role, size = size, key = target_key,
        replace = true, old_key = b.key,
      }
    end
  end
  if #tasks == 0 then return nil end
  return { tasks = tasks, first_bay = tasks[1] and tasks[1].bay_idx }
end

local function describe_mix_tasks(tasks)
  local parts = {}
  for _, t in ipairs(tasks or {}) do
    parts[#parts + 1] = string.format("%d: %s %s", t.bay_idx, t.size, t.role)
  end
  return table.concat(parts, ", ")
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
      local parts = 0
      pcall(function() parts = array_len(b.Parts) end)
      return {
        id = id,
        size = tonumber(b.Size) or 0,
        role = tonumber(b.Role) or 0,
        blueprint = bp,
        failed_slot = tonumber(b.FailedSlot) or -1,
        parts_count = parts,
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
        source = "hub",
        size = info.size,
        role = info.role,
        blueprint = info.blueprint,
        parts_count = info.parts_count,
        size_name = SIZE_NAMES[info.size] or tostring(info.size),
        role_name = ROLE_NAMES[info.role] or tostring(info.role),
      }
    end)
    if okb and cand then out[#out + 1] = cand end
  end
  return out
end

-- Storage shelves (DCTSupplyShelf / BP_DCT_SupplyShelf_C) also hold spare blades. A blade on a shelf
-- is not seen by the hub's own BladeSwap job until it is in the hub Magazine, so the mod moves the
-- chosen shelf entry into that hub's Magazine when it is needed for an empty bay or a pending repair.

local function shelf_actors()
  local list, seen = {}, {}
  local function add(o)
    if DCT.valid(o) then
      local a = addr_of(o)
      if a and not seen[a] then
        seen[a] = true
        list[#list + 1] = o
      end
    end
  end
  local ok, arr = pcall(function() return DCT.find_all("DCTSupplyShelf") end)
  if ok and arr then for _, o in ipairs(arr) do add(o) end end
  local ok2, arr2 = pcall(function() return FindAllOf("BP_DCT_SupplyShelf_C") end)
  if ok2 and arr2 then for _, o in ipairs(arr2) do add(o) end end
  return list
end

local function read_shelf_blades(registry_map)
  local out = {}
  for _, shelf in ipairs(shelf_actors()) do
    local comps
    local ok = pcall(function() comps = shelf.Compartments end)
    if ok and comps then
      local cn = array_len(comps)
      for ci = 1, cn do
        local stacks
        local oks = pcall(function() stacks = comps[ci].Stacks end)
        if oks and stacks then
          for si = 1, array_len(stacks) do
            local okb, cand = pcall(function()
              local e = stacks[si]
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
                source = "shelf",
                shelf = shelf,
                shelf_addr = addr_of(shelf),
                comp_idx = ci,
                stack_idx = si,
                count = count,
                size = info.size,
                role = info.role,
                blueprint = info.blueprint,
                parts_count = info.parts_count,
                size_name = SIZE_NAMES[info.size] or tostring(info.size),
                role_name = ROLE_NAMES[info.role] or tostring(info.role),
              }
            end)
            if okb and cand then out[#out + 1] = cand end
          end
        end
      end
    end
  end
  return out
end

local function move_shelf_blade_to_hub(hub, cand)
  local shelf = cand.shelf
  if not DCT.valid(shelf) or not DCT.valid(hub) then return false, "invalid shelf or hub" end
  local entry_stack
  local ok = pcall(function()
    local comps = shelf.Compartments
    entry_stack = comps[cand.comp_idx].Stacks[cand.stack_idx]
  end)
  if not ok or not entry_stack then return false, "shelf stack not found" end
  local item = text_of(entry_stack.Item)
  local inst = tonumber(entry_stack.Instance) or 0
  local count = tonumber(entry_stack.Count) or 0
  if item ~= cand.item or inst ~= cand.id or count <= 0 then return false, "shelf stack changed" end

  local mag
  local okm = pcall(function() mag = hub.Magazine end)
  if not okm or not mag then return false, "hub magazine not found" end
  local n = array_len(mag)
  local ok_add = pcall(function() mag[n + 1] = entry_stack end)
  if not ok_add then return false, "could not append to hub magazine" end
  local new_idx = n + 1
  local ok_fill = pcall(function()
    DCT.set(hub, "Magazine[" .. new_idx .. "].Item", cand.item)
    DCT.set(hub, "Magazine[" .. new_idx .. "].Instance", cand.id)
    DCT.set(hub, "Magazine[" .. new_idx .. "].State", 0)
    DCT.set(hub, "Magazine[" .. new_idx .. "].Count", 1)
  end)
  if not ok_fill then
    pcall(function()
      DCT.set(hub, "Magazine[" .. new_idx .. "].Item", "None")
      DCT.set(hub, "Magazine[" .. new_idx .. "].Instance", 0)
      DCT.set(hub, "Magazine[" .. new_idx .. "].Count", 0)
      DCT.set(hub, "Magazine[" .. new_idx .. "].State", 0)
    end)
    return false, "could not fill hub magazine entry"
  end

  local remaining = count - 1
  local ok_clear = pcall(function()
    local p = "Compartments[" .. cand.comp_idx .. "].Stacks[" .. cand.stack_idx .. "]"
    if remaining <= 0 then
      DCT.set(shelf, p .. ".Item", "None")
      DCT.set(shelf, p .. ".Instance", 0)
      DCT.set(shelf, p .. ".State", 0)
      DCT.set(shelf, p .. ".Count", 0)
    else
      DCT.set(shelf, p .. ".Count", remaining)
    end
  end)
  if not ok_clear then
    pcall(function()
      DCT.set(hub, "Magazine[" .. new_idx .. "].Item", "None")
      DCT.set(hub, "Magazine[" .. new_idx .. "].Instance", 0)
      DCT.set(hub, "Magazine[" .. new_idx .. "].Count", 0)
      DCT.set(hub, "Magazine[" .. new_idx .. "].State", 0)
    end)
    return false, "could not clear shelf stack"
  end
  pcall(function() shelf:OnRep_Compartments() end)
  pcall(function() hub:OnRep_Hub() end)
  return true
end

-- Finds one free DCTItemStack slot in any storage shelf.
local function find_free_shelf_slot()
  for _, shelf in ipairs(shelf_actors()) do
    local comps
    local ok = pcall(function() comps = shelf.Compartments end)
    if ok and comps then
      for ci = 1, array_len(comps) do
        local stacks
        local oks = pcall(function() stacks = comps[ci].Stacks end)
        if oks and stacks then
          for si = 1, array_len(stacks) do
            local okf, free = pcall(function()
              local e = stacks[si]
              local item = text_of(e.Item)
              local inst = tonumber(e.Instance) or 0
              local cnt = tonumber(e.Count) or 0
              return item == nil or item == "None" or inst <= 0 or cnt <= 0
            end)
            if okf and free then return shelf, ci, si end
          end
        end
      end
    end
  end
  return nil
end

-- Stores a blade that was removed from a mainframe bay in a free shelf stack, keeping its Instance.
local function store_blade_on_shelf(item, instance, state_val, count)
  if item ~= "BladeS" and item ~= "BladeL" then return false, "not a blade item" end
  if not instance or instance <= 0 then return false, "invalid blade instance" end
  local shelf, ci, si = find_free_shelf_slot()
  if not shelf then return false, "no free shelf stack" end
  local path = "Compartments[" .. ci .. "].Stacks[" .. si .. "]"
  local cnt = tonumber(count) or 1
  if cnt <= 0 then cnt = 1 end
  local st = tonumber(state_val) or 0
  local ok = pcall(function()
    DCT.set(shelf, path .. ".Item", item)
    DCT.set(shelf, path .. ".Instance", instance)
    DCT.set(shelf, path .. ".State", st)
    DCT.set(shelf, path .. ".Count", cnt)
  end)
  if not ok then return false, "could not write shelf stack" end
  local okv, written = pcall(function()
    local comps = shelf.Compartments
    local e = comps[ci].Stacks[si]
    return text_of(e.Item) == item
      and (tonumber(e.Instance) or 0) == instance
      and (tonumber(e.Count) or 0) > 0
  end)
  if not okv or not written then
    pcall(function()
      DCT.set(shelf, path .. ".Item", "None")
      DCT.set(shelf, path .. ".Instance", 0)
      DCT.set(shelf, path .. ".State", 0)
      DCT.set(shelf, path .. ".Count", 0)
    end)
    return false, "shelf stack did not keep the blade"
  end
  pcall(function() shelf:OnRep_Compartments() end)
  return true, {
    shelf = shelf, shelf_addr = addr_of(shelf),
    comp_idx = ci, stack_idx = si,
    item = item, instance = instance,
  }
end

-- Removes a shelf copy written by store_blade_on_shelf when the swap could not be started.
local function remove_stored_blade(entry)
  if not entry then return end
  local shelf = entry.shelf
  if not DCT.valid(shelf) then return end
  local path = "Compartments[" .. entry.comp_idx .. "].Stacks[" .. entry.stack_idx .. "]"
  pcall(function()
    local comps = shelf.Compartments
    local e = comps[entry.comp_idx].Stacks[entry.stack_idx]
    if text_of(e.Item) == entry.item and (tonumber(e.Instance) or 0) == entry.instance then
      DCT.set(shelf, path .. ".Item", "None")
      DCT.set(shelf, path .. ".Instance", 0)
      DCT.set(shelf, path .. ".State", 0)
      DCT.set(shelf, path .. ".Count", 0)
      shelf:OnRep_Compartments()
    end
  end)
end

local function blade_matches_ref(cand, ref)
  if not cand or not ref then return false end
  if ref.size ~= nil and cand.size ~= ref.size then return false end
  if ref.role ~= nil and cand.role ~= ref.role then return false end
  if ref.blueprint ~= nil and cand.blueprint ~= ref.blueprint then return false end
  if ref.parts_count and ref.parts_count > 0 and cand.parts_count and cand.parts_count ~= ref.parts_count then
    return false
  end
  return true
end

local function pending_repair_reference(mf, registry_map)
  local st
  local ok = pcall(function() st = mf.BladeRepair.State end)
  if not ok or not st then return nil end
  if (tonumber(st.Job) or 0) ~= JOB_BLADE_SWAP then return nil end
  local ref = nil
  pcall(function() ref = mf.SwapReference end)
  local size, role, bp, parts = nil, nil, nil, 0
  if ref then
    pcall(function()
      size = tonumber(ref.Size)
      role = tonumber(ref.Role)
      local bpn = text_of(ref.Blueprint)
      if bpn ~= "" and bpn ~= "None" then bp = bpn end
      parts = array_len(ref.Parts)
    end)
  end
  if size == nil or role == nil or bp == nil then
    local slot = tonumber(st.Slot) or 0
    local inst = 0
    pcall(function()
      local bays = mf.BladeRepair.Stock.Bays
      local bay = bays[slot + 1]
      inst = bay and tonumber(bay.Instance) or 0
    end)
    local info = inst > 0 and registry_map[inst] or nil
    if info then
      size, role, bp, parts = info.size, info.role, info.blueprint, info.parts_count or parts
    end
  end
  if size == nil or role == nil then return nil end
  return { size = size, role = role, blueprint = bp, parts_count = parts }
end

local function supply_shelf_blades_for_repairs(hub, mfs, registry_map)
  local hub_blades = read_hub_blades(hub, registry_map)
  local shelves = nil
  for _, mf in ipairs(mfs) do
    local ref = pending_repair_reference(mf, registry_map)
    if ref then
      local satisfied = false
      for _, c in ipairs(hub_blades) do
        if blade_matches_ref(c, ref) then satisfied = true; break end
      end
      if not satisfied then
        if shelves == nil then shelves = read_shelf_blades(registry_map) end
        local chosen, chosen_i = nil, nil
        for i, c in ipairs(shelves) do
          if blade_matches_ref(c, ref) then chosen, chosen_i = c, i break end
        end
        if chosen then
          local ok, err = move_shelf_blade_to_hub(hub, chosen)
          if ok then
            DCT.log("BladeBots: moved %s (#%d) from shelf to %s for repair of %s",
              describe_blade(chosen.size_name, chosen.role_name, chosen.blueprint),
              chosen.id, hub_name(hub), rack_name(mf))
            hub_blades[#hub_blades + 1] = chosen
            table.remove(shelves, chosen_i)
          else
            DCT.warn("could not move shelf blade #%d to %s: %s", chosen.id, hub_name(hub), tostring(err))
          end
        end
      end
    end
  end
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

-- Reads each bay as a blade type entry (nil = empty, { unknown = true } = occupied but not in the
-- registry map). Trailing slots up to 8 are implicit empty bays.
local function read_rack_bays(mf, registry_map)
  local bays_raw
  local ok = pcall(function() bays_raw = mf.BladeRepair.Stock.Bays end)
  if not ok or not bays_raw then return {} end
  local n = array_len(bays_raw)
  local bays = {}
  for i = 1, math.min(n, BLADE_BAY_COUNT) do
    local oke, entry = pcall(function()
      local e = bays_raw[i]
      local item = text_of(e.Item)
      local count = tonumber(e.Count) or 0
      local inst = tonumber(e.Instance) or 0
      if item == nil or item == "None" or count <= 0 or inst <= 0 then return nil end
      local info = registry_map and registry_map[inst]
      if not info then return { unknown = true, instance = inst } end
      local role_name = ROLE_NAMES[info.role]
      local size_name = SIZE_NAMES[info.size]
      if not role_name or not size_name then return { unknown = true, instance = inst } end
      return {
        role = info.role, size = info.size,
        role_name = role_name, size_name = size_name,
        key = role_name .. ":" .. size_name,
        instance = inst,
      }
    end)
    if oke and entry then bays[i] = entry end
  end
  return bays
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

local function hub_group_info(hub)
  local counts, present, seen = {}, {}, {}
  for _, mf in ipairs(DCT.find_all("DCTMainframe") or {}) do
    if DCT.valid(mf) then
      local g = rack_group_id(mf)
      counts[g] = (counts[g] or 0) + 1
    end
  end
  for _, mf in ipairs(unique_hub_mainframes(hub)) do
    local g = rack_group_id(mf)
    if not seen[g] then
      seen[g] = true
      present[#present + 1] = g
    end
  end
  table.sort(present, function(a, b)
    local aa = group_letter(a) ~= nil
    local bb = group_letter(b) ~= nil
    if aa ~= bb then return aa end
    return a < b
  end)
  local out = {}
  for _, g in ipairs(present) do out[#out + 1] = { id = g, count = counts[g] or 0, assigned = group_letter(g) ~= nil } end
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

local function count_shelf_spares()
  local count = 0
  for _, shelf in ipairs(shelf_actors()) do
    local comps
    local ok = pcall(function() comps = shelf.Compartments end)
    if ok and comps then
      for ci = 1, array_len(comps) do
        local stacks
        local oks = pcall(function() stacks = comps[ci].Stacks end)
        if oks and stacks then
          for si = 1, array_len(stacks) do
            pcall(function()
              local e = stacks[si]
              local item = text_of(e.Item)
              local inst = tonumber(e.Instance) or 0
              local n = tonumber(e.Count) or 0
              if (item == "BladeS" or item == "BladeL") and inst > 0 and n > 0 then count = count + 1 end
            end)
          end
        end
      end
    end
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
        set_bay(rec.rack_ref, rec.bay_idx,
          rec.old_item or "None", rec.old_instance or 0,
          rec.old_state or 0, rec.old_count or 0)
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

  -- If a healthy blade is being replaced, keep it on a supply shelf before removing it from the bay.
  local stored = nil
  local replacing = (rec.old_item == "BladeS" or rec.old_item == "BladeL")
    and (tonumber(rec.old_instance) or 0) > 0
  if replacing then
    local ok_store, stored_or_err = store_blade_on_shelf(
      rec.old_item, rec.old_instance, rec.old_state or 0, rec.old_count or 1)
    if not ok_store then
      DCT.warn("could not store replaced %s (#%d) from %s on a shelf: %s",
        tostring(rec.old_item), tonumber(rec.old_instance) or 0, rack_name(mf), tostring(stored_or_err))
      abort_staged(haddr, true)
      return
    end
    stored = stored_or_err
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
    if stored then remove_stored_blade(stored) end
    pcall(function()
      set_bay(mf, rec.bay_idx, rec.old_item or "None", rec.old_instance or 0,
        rec.old_state or 0, rec.old_count or 0)
    end)
    DCT.warn("could not start blade swap for %s: %s", rack_name(mf), tostring(err))
    abort_staged(haddr, false)
    return
  end

  if stored then
    DCT.log("BladeBots: stored replaced %s (#%d) on a shelf from %s (bay %d)",
      rec.old_item, rec.old_instance, rack_name(mf), rec.bay_idx)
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

  -- Remember what was in the bay: for a replacement it is an existing blade, restored on abort.
  local old_item, old_instance, old_state, old_count = "None", 0, 0, 0
  pcall(function()
    local bay = get_bay(mf, bay_idx)
    if bay then
      local item = text_of(bay.Item)
      if item and item ~= "None" then old_item = item end
      old_instance = tonumber(bay.Instance) or 0
      old_state = tonumber(bay.State) or 0
      old_count = tonumber(bay.Count) or 0
    end
  end)

  local ok, err = pcall(function()
    set_bay(mf, bay_idx, cand.item, cand.id, 0, 1)
  end)
  if not ok then
    DCT.warn("could not stage spare #%d in %s: %s", cand.id, rack_name(mf), tostring(err))
    pcall(function()
      local bay = get_bay(mf, bay_idx)
      if bay and (tonumber(bay.Instance) or 0) == cand.id then
        set_bay(mf, bay_idx, old_item, old_instance, old_state, old_count)
      end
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
    old_item = old_item,
    old_instance = old_instance,
    old_state = old_state,
    old_count = old_count,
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

local function stage_chosen_blade(hub, haddr, mf, maddr, bay_idx, chosen, target, rank, waddr)
  local can_stage = true
  if chosen.source == "shelf" then
    local ok, err = move_shelf_blade_to_hub(hub, chosen)
    if ok then
      DCT.log("BladeBots: moved %s (#%d) from shelf to %s for %s",
        describe_blade(chosen.size_name, chosen.role_name, chosen.blueprint),
        chosen.id, hub_name(hub), rack_name(mf))
      chosen.source = "hub"
    else
      DCT.warn("could not move shelf blade #%d to %s: %s", chosen.id, hub_name(hub), tostring(err))
      can_stage = false
    end
  end
  if can_stage then
    stage_job(hub, haddr, mf, maddr, bay_idx, chosen, target, rank, waddr)
  end
  return can_stage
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

  -- First make sure pending blade-failure repairs can find a matching spare on the shelves.
  supply_shelf_blades_for_repairs(hub, mfs, registry_map)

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
      local gid_cur = rack_group_id(mf)
      local gcfg_cur = group_effective(gid_cur, hs)
      if gcfg_cur.mode == "mixed" then
        local mix_plan = plan_mixed_bays(gcfg_cur.layout, read_rack_bays(mf, registry_map))
        if mix_plan and mix_plan.tasks and #mix_plan.tasks > 0 then
          local tasks = mix_plan.tasks
          local candidates = read_hub_blades(hub, registry_map)
          for _, c in ipairs(read_shelf_blades(registry_map)) do candidates[#candidates + 1] = c end
          if #candidates == 0 then
            local bay_idx = tasks[1].bay_idx
            local key = maddr .. ":" .. bay_idx
            if not runtime.warned[key] then
              runtime.warned[key] = true
              DCT.log("BladeBots: no spare blade in %s or its shelves for %s (bay %d)",
                hub_name(hub), rack_name(mf), bay_idx)
              local t = T()
              pcall(toast, string.format(t.no_blades, hub_name(hub), rack_name(mf)), "warning")
            end
            return
          end

          local chosen, chosen_task, target, rank = nil, nil, nil, nil
          local choose_conf = { default_role = gcfg_cur.default_role, default_size = gcfg_cur.default_size }
          for _, task in ipairs(tasks) do
            local mt = {
              role = ROLES[task.role], size = SIZES[task.size],
              blueprint = nil, source = "group_mixed", total = BLADE_BAY_COUNT,
            }
            local pool = strict_candidates(candidates, mt, true)
            if #pool > 0 then
              local cand, cand_rank = choose_blade(pool, mt, choose_conf)
              if cand then
                chosen, chosen_task, target, rank = cand, task, mt, cand_rank
                break
              end
            end
          end

          if chosen then
            local bay_idx = chosen_task.bay_idx
            local pending_txt = describe_mix_tasks(tasks)
            local profile_desc = string.format("%s/mixed -> %s %s (bay %d, pending: %s)",
              group_log_label(gid_cur), chosen_task.size, chosen_task.role, bay_idx, pending_txt)
            debug_log("%s bay %d: profile=%s chosen=%s (#%d) rank=%d candidates=%d strict=true replace=%s",
              rack_name(mf), bay_idx, profile_desc,
              describe_blade(chosen.size_name, chosen.role_name, chosen.blueprint),
              chosen.id, rank, #candidates, tostring(chosen_task.replace))
            stage_chosen_blade(hub, haddr, mf, maddr, bay_idx, chosen, target, rank, waddr)
            return -- at most one new job per hub per scan
          else
            local pending_txt = describe_mix_tasks(tasks)
            local key = string.format("%s:mix:%s", maddr, pending_txt)
            if not runtime.warned[key] then
              runtime.warned[key] = true
              local wait_text = string.format(
                "BladeBots: waiting for %s for %s (%s mix)",
                pending_txt, rack_name(mf), group_log_label(gid_cur))
              DCT.log(wait_text)
              local t = T()
              local msg = string.format(t.no_mix_blade or "BladeBots: waiting for %s for %s (%s mix)",
                pending_txt, rack_name(mf), group_log_label(gid_cur))
              pcall(toast, msg, "warning")
            end
          end
        end
      else
        local bay_idx = first_empty_bay(mf)
        if bay_idx then
          local profile = read_rack_profile(mf, registry_map, hs)
          local group_target, group_conf, gid, gcfg = group_target_for_rack(mf, hs)
          local target, choose_conf
          if group_target then
            target, choose_conf = group_target, group_conf
          else
            target = make_target(hs.policy == "default" and nil or profile, hs)
            choose_conf = hs
          end
          local candidates = read_hub_blades(hub, registry_map)
          for _, c in ipairs(read_shelf_blades(registry_map)) do candidates[#candidates + 1] = c end
          if #candidates == 0 then
            local key = maddr .. ":" .. bay_idx
            if not runtime.warned[key] then
              runtime.warned[key] = true
              DCT.log("BladeBots: no spare blade in %s or its shelves for %s (bay %d)",
                hub_name(hub), rack_name(mf), bay_idx)
              local t = T()
              pcall(toast, string.format(t.no_blades, hub_name(hub), rack_name(mf)), "warning")
            end
            return
          else
            local strict = group_target ~= nil or hs.policy == "default"
            local pool = strict_candidates(candidates, target, strict)
            if #pool == 0 then
              local size_name = SIZE_NAMES[target.size] or tostring(target.size)
              local role_name = ROLE_NAMES[target.role] or tostring(target.role)
              local scope_txt = group_target and group_log_label(gid) or "hub default"
              local key = string.format("%s:%d:strict:%s:%s", maddr, bay_idx, role_name, size_name)
              if not runtime.warned[key] then
                runtime.warned[key] = true
                local wait_text = string.format(
                  "BladeBots: waiting for %s %s blade for %s (%s, bay %d)",
                  size_name, role_name, rack_name(mf), scope_txt, bay_idx)
                DCT.log(wait_text)
                local t = T()
                local msg = string.format(t.no_group_blade or t.no_blades,
                  size_name, role_name, rack_name(mf), scope_txt, bay_idx)
                pcall(toast, msg, "warning")
              end
            else
              local chosen, rank = choose_blade(pool, target, choose_conf)
              if chosen then
                local profile_desc = profile and describe_blade(SIZE_NAMES[profile.size], ROLE_NAMES[profile.role], profile.blueprint) or "empty"
                if hs.policy == "default" then profile_desc = "default only" end
                if group_target then
                  profile_desc = string.format("%s/%s -> %s %s", group_log_label(gid), tostring(gcfg and gcfg.mode),
                    tostring(ROLE_NAMES[target.role]), tostring(SIZE_NAMES[target.size]))
                end
                debug_log("%s bay %d: profile=%s chosen=%s (#%d) rank=%d candidates=%d strict=%s",
                  rack_name(mf), bay_idx, profile_desc,
                  describe_blade(chosen.size_name, chosen.role_name, chosen.blueprint), chosen.id, rank, #candidates, tostring(strict))
                stage_chosen_blade(hub, haddr, mf, maddr, bay_idx, chosen, target, rank, waddr)
                return -- at most one new job per hub per scan
              end
            end
          end
        end
      end
    end
  end
end

local next_scan = 0

local function scan()
  migrate_groups()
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
      shelf_spares = count_shelf_spares(),
      empty_bays = count_hub_empty_bays(hub),
      task_on = hub_task_enabled(hub),
    }
  end,
  group_info = function(hub) return hub_group_info(hub) end,
  get_group = function(group_id, hub) return group_effective(group_id, hub_effective(hub)) end,
  set_group = function(group_id, field, value, hub) return set_group_field(group_id, field, value, hub) end,
  set_group_mix_slot = function(group_id, idx, field, value, hub) return set_group_mix_slot(group_id, idx, field, value, hub) end,
  reset_group_mix = function(group_id, hub) return reset_group_mix(group_id, hub) end,
  ensure_group_defaults = function(group_id, hub) return ensure_group_defaults(group_id, hub) end,
  reset_group = function(group_id) reset_group(group_id) end,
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
  check.equal(c.enabled, true, "mod is on by default")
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
  check.equal(d.enabled, false, "default hub switch is off")
  check.equal(effective_hub({ enabled = true }, conf).enabled, true, "hub override can enable")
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

DCT.test("BladeBots: shelf blade matches a repair reference", function(check)
  local ref = { size = 1, role = 0, blueprint = "Bp2", parts_count = 10 }
  check.equal(blade_matches_ref({ size = 1, role = 0, blueprint = "Bp2", parts_count = 10 }, ref), true, "exact metadata")
  check.equal(blade_matches_ref({ size = 0, role = 0, blueprint = "Bp2", parts_count = 10 }, ref), false, "wrong size")
  check.equal(blade_matches_ref({ size = 1, role = 1, blueprint = "Bp2", parts_count = 10 }, ref), false, "wrong role")
  check.equal(blade_matches_ref({ size = 1, role = 0, blueprint = "Bp1", parts_count = 10 }, ref), false, "wrong blueprint")
  check.equal(blade_matches_ref({ size = 1, role = 0, blueprint = "Bp2", parts_count = 5 }, ref), false, "wrong parts count")
  check.equal(blade_matches_ref({ size = 1, role = 0, blueprint = "Bp2" }, { size = 1, role = 0 }), true, "reference without blueprint")
end)

DCT.test("BladeBots: per-group policies and variety cycles", function(check)
  local conf = normalize(DEFAULTS)
  local hubc = { default_role = "compute", default_size = "L" }
  local g = effective_group({}, hubc, conf)
  check.equal(g.mode, "auto", "default group mode")
  check.equal(g.default_size, "L", "inherits hub size")
  local g2 = effective_group({ mode = "roles", default_role = "MINING", default_size = "s" }, hubc, conf)
  check.equal(g2.mode, "roles", "group mode roles")
  check.equal(g2.default_role, "mining", "group role normalized")
  check.equal(g2.default_size, "S", "group size normalized")
  check.equal(effective_group({ mode = "nope" }, hubc, conf).mode, "auto", "invalid group mode falls back")
  local fixed = effective_group({ mode = "fixed", default_role = "storage", default_size = "L" }, hubc, conf)
  local r, s = group_type_for(fixed, 3)
  check.equal(r, "storage", "fixed role for every rack")
  check.equal(s, "L", "fixed size for every rack")
  local roles = effective_group({ mode = "roles", default_role = "compute", default_size = "L" }, hubc, conf)
  local r1 = group_type_for(roles, 1)
  local r2 = group_type_for(roles, 2)
  local r5 = group_type_for(roles, 5)
  check.equal(r1, "compute", "roles cycle starts at configured role")
  check.equal(r2, "inference", "roles cycle next role")
  check.equal(r5, "compute", "roles cycle wraps")
  local sizes = effective_group({ mode = "sizes", default_role = "compute", default_size = "L" }, hubc, conf)
  local _, s1 = group_type_for(sizes, 1)
  local _, s2 = group_type_for(sizes, 2)
  check.equal(s1, "L", "sizes cycle starts at configured size")
  check.equal(s2, "S", "sizes cycle alternates")
  local both = effective_group({ mode = "both", default_role = "compute", default_size = "L" }, hubc, conf)
  local br1, bs1 = group_type_for(both, 1)
  local br2, bs2 = group_type_for(both, 2)
  local br5, bs5 = group_type_for(both, 5)
  check.equal(br1, "compute", "both starts at configured role")
  check.equal(bs1, "L", "both starts at configured size")
  check.equal(br2, "inference", "both changes role")
  check.equal(br5, "compute", "both wraps roles after 4")
  check.equal(bs2, "L", "both keeps first size for first 4 racks")
  local _, bs5b = group_type_for(both, 5); check.equal(bs5b, "S", "both switches size after 4 racks")
  local target = { role = 3, size = 1 }
  local cands = {
    { id = 1, role = 0, size = 0 },
    { id = 2, role = 0, size = 1 },
    { id = 3, role = 3, size = 1 },
    { id = 4, role = 3, size = 0 },
  }
  local strict = strict_candidates(cands, target, true)
  check.equal(#strict, 1, "strict policy keeps only exact role and size")
  check.equal(strict[1] and strict[1].id, 3, "strict winner is L storage")
  local none = strict_candidates({ { id = 1, role = 0, size = 0 }, { id = 2, role = 0, size = 1 } }, target, true)
  check.equal(#none, 0, "strict policy refuses other roles/sizes")
  check.equal(#strict_candidates(cands, target, false), 4, "non-strict policy keeps all candidates")
  check.equal(group_letter(0), nil, "RackGroup 0 has no letter")
  check.equal(group_letter(1), "A", "RackGroup 1 is group A")
  check.equal(group_letter(2), "B", "RackGroup 2 is group B")
  check.equal(group_letter(5), "E", "RackGroup 5 is group E")
  check.equal(group_letter(6), "F", "RackGroup 6 is group F")
  check.equal(group_label(0), "unassigned", "RackGroup 0 is unassigned")
  check.equal(group_key(1), "group_A", "saved group key uses the game group letter")
  check.equal(group_key(5), "group_E", "group E key")
  check.equal(group_key(6), "group_F", "group F key")
  check.equal(group_key(0), "group_unassigned", "saved unassigned key")
  check.equal(rack_group_id({ RackGroup = 0 }), 0, "raw 0 normalized to unassigned")
  check.equal(rack_group_id({ RackGroup = 1 }), 1, "assigned rack group A kept")
  check.equal(rack_group_id({ RackGroup = 5 }), 5, "group E kept")
  check.equal(rack_group_id({ RackGroup = 6 }), 6, "group F kept")
  check.equal(rack_group_id({ RackGroup = 7 }), 0, "invalid group normalized to unassigned")
  check.equal(rack_group_id({ RackGroup = 255 }), 0, "other values normalized to unassigned")
  local hubc = { default_role = "storage", default_size = "L" }
  local r, sz, nr, ns = group_defaults_to_materialize({ mode = "fixed" }, hubc)
  check.equal(r, "storage", "materializes hub role")
  check.equal(sz, "L", "materializes hub size")
  check.equal(nr, true, "role was missing")
  check.equal(ns, true, "size was missing")
  local r2, sz2, nr2, ns2 = group_defaults_to_materialize({ mode = "roles", default_role = "mining" }, hubc)
  check.equal(r2, "mining", "existing role override kept")
  check.equal(sz2, "L", "missing size inherited")
  check.equal(nr2, false, "role not missing")
  check.equal(ns2, true, "size missing")
  local r3, sz3 = group_defaults_to_materialize({ mode = "auto" }, hubc)
  check.equal(r3, nil, "auto does not materialize role")
  check.equal(sz3, nil, "auto does not materialize size")
end)

DCT.test("BladeBots: mixed group layout planning", function(check)
  local function layout_of(specs)
    local out = {}
    for _, spec in ipairs(specs) do
      for _ = 1, spec[3] do out[#out + 1] = { role = spec[1], size = spec[2] } end
    end
    return normalize_mix(out, "compute", "S")
  end
  local function bay(role, size)
    return { role = ROLES[role], size = SIZES[size], role_name = role, size_name = size, key = role .. ":" .. size }
  end
  local function bays_n(n, role, size)
    local out = {}
    for i = 1, n do out[i] = bay(role, size) end
    return out
  end

  local defaults = normalize_mix(nil, "mining", "S")
  check.equal(#defaults, 8, "layout always has 8 slots")
  check.equal(defaults[1].role, "mining", "missing layout inherits role")
  check.equal(defaults[8].size, "S", "missing layout inherits size")

  local mix = layout_of({ { "compute", "L", 6 }, { "storage", "S", 2 } })
  local g = effective_group({ mode = "mixed", layout = mix }, { default_role = "mining", default_size = "S" }, normalize(DEFAULTS))
  check.equal(g.mode, "mixed", "mixed group mode kept")
  check.equal(g.layout[6].role, "compute", "layout slot kept")
  check.equal(g.layout[7].role, "storage", "layout storage slot kept")
  check.equal(g.has_layout, true, "saved layout flagged")

  local full_same = bays_n(8, "compute", "L")
  full_same[7] = bay("storage", "S")
  full_same[8] = bay("storage", "S")
  check.equal(plan_mixed_bays(mix, full_same), nil, "exact positional layout needs no work")

  -- The reported case: a full compute L rack with slots 7 and 8 set to storage L.
  local mix_ll = layout_of({ { "compute", "L", 6 }, { "storage", "L", 2 } })
  local all_compute = bays_n(8, "compute", "L")
  local p = plan_mixed_bays(mix_ll, all_compute)
  check.equal(p and #p.tasks, 2, "only bays 7 and 8 need work")
  check.equal(p and p.tasks[1].bay_idx, 7, "first task is physical bay 7")
  check.equal(p and p.tasks[1].role, "storage", "bay 7 target role")
  check.equal(p and p.tasks[1].size, "L", "bay 7 target size")
  check.equal(p and p.tasks[1].replace, true, "bay 7 is a replacement")
  check.equal(p and p.tasks[2].bay_idx, 8, "second task is physical bay 8")
  check.equal(p and p.first_bay, 7, "first pending bay is 7")

  -- Same counts but in the wrong physical bays: positions must be corrected.
  local mispositioned = bays_n(8, "compute", "L")
  mispositioned[1] = bay("storage", "L")
  mispositioned[2] = bay("storage", "L")
  local pm = plan_mixed_bays(mix_ll, mispositioned)
  check.equal(pm and #pm.tasks, 4, "four mismatched physical bays")
  check.equal(pm and pm.tasks[1].bay_idx, 1, "bay 1 needs compute")
  check.equal(pm and pm.tasks[1].role, "compute", "bay 1 target role")
  check.equal(pm and pm.tasks[2].bay_idx, 2, "bay 2 needs compute")
  check.equal(pm and pm.tasks[3].bay_idx, 7, "bay 7 needs storage")
  check.equal(pm and pm.tasks[3].role, "storage", "bay 7 target role")
  check.equal(pm and pm.tasks[4].bay_idx, 8, "bay 8 needs storage")

  local partial = bays_n(4, "compute", "L")
  local pp = plan_mixed_bays(mix, partial)
  check.equal(pp and #pp.tasks, 4, "four empty slots remain")
  check.equal(pp and pp.tasks[1].bay_idx, 5, "first empty bay is 5")
  check.equal(pp and pp.tasks[1].role, "compute", "bay 5 uses compute")
  check.equal(pp and pp.tasks[1].replace, false, "empty bay is filled, not replaced")
  check.equal(pp and pp.tasks[3].bay_idx, 7, "bay 7 gets storage")
  check.equal(pp and pp.tasks[3].size, "S", "bay 7 target size from layout")

  local wrong = bays_n(5, "compute", "L")
  wrong[6] = bay("inference", "S")
  wrong[7] = bay("storage", "S")
  wrong[8] = bay("storage", "S")
  local pw = plan_mixed_bays(mix, wrong)
  check.equal(pw and #pw.tasks, 1, "only mismatched bay 6 remains")
  check.equal(pw and pw.tasks[1].bay_idx, 6, "bay 6 is replaced")
  check.equal(pw and pw.tasks[1].role, "compute", "bay 6 target role")
  check.equal(pw and pw.tasks[1].size, "L", "bay 6 target size")
  check.equal(pw and pw.tasks[1].replace, true, "occupied mismatch is a replacement")

  local unknown = bays_n(7, "compute", "L")
  unknown[8] = { unknown = true }
  check.equal(plan_mixed_bays(layout_of({ { "compute", "L", 8 } }), unknown), nil,
    "unknown occupied blade is left alone")
  local unknown_empty = bays_n(6, "compute", "L")
  unknown_empty[8] = { unknown = true }
  local pu = plan_mixed_bays(layout_of({ { "compute", "L", 8 } }), unknown_empty)
  check.equal(pu and #pu.tasks, 1, "only the empty bay before unknown is pending")
  check.equal(pu and pu.tasks[1].bay_idx, 7, "empty bay 7 gets its type")
end)
