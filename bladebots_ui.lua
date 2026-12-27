-- Blade Bots in-game section for the Bot Hub panel (hub "Tasks" page).
--
-- The section is built with UMG widgets at runtime inside the game's own DCTBotPanelWidget. It is shown only
-- while the panel is open for a DCTBotHub and the local player is the host. Everything is plain widgets;
-- clicks are found with IsHovered() on LEFT_MOUSE_BUTTON, like the other mods that add rows to game panels.

local M = {}

local function pad(l, t, r, b)
  return { Left = l, Top = t or l, Right = r or l, Bottom = b or t or l }
end

local function valid(o)
  if o == nil then return false end
  local ok, r = pcall(function() return o:IsValid() end)
  return ok and r == true
end

local STR = {
  en = {
    title = "BLADE BOTS",
    enabled_on = "BladeBots: ON",
    enabled_off = "BladeBots: OFF",
    policy_auto = "Policy: Majority + default",
    policy_default = "Policy: Default only",
    role = "Default role: %s",
    size = "Default size: %s",
    reset = "Use global defaults",
    status = "Hub %s  |  Spare blades: %d hub + %d shelves  |  Empty bays: %d  |  Game task: %s",
    group_title = "GROUP POLICIES (this hub)",
    group_selector = "Group %s (%d racks)",
    group_selector_unassigned = "Unassigned (%d racks)",
    group_mode_auto = "Group policy: Auto (hub)",
    group_mode_fixed = "Group policy: Fixed role/size",
    group_mode_roles = "Group policy: Varied roles",
    group_mode_sizes = "Group policy: Varied sizes",
    group_mode_both = "Group policy: Varied role + size",
    group_mode_mixed = "Group policy: Mixed layout",
    mix_slot = "Slot %d/%d: %s %s",
    mix_role = "Role: %s",
    mix_size = "Size: %s",
    mix_summary = "Mix: %s",
    mix_reset = "Reset mix",
    group_reset = "Reset group",
    inherited = "(hub)",
    on = "on",
    off = "off",
    global_off = "Disabled globally in config.json",
    task_off = "Blade swaps task is OFF in the Tasks tab",
  },
  es = {
    title = "BLADE BOTS",
    enabled_on = "BladeBots: ACTIVADO",
    enabled_off = "BladeBots: DESACTIVADO",
    policy_auto = "Política: Mayoría + default",
    policy_default = "Política: Solo default",
    role = "Rol por defecto: %s",
    size = "Tamaño por defecto: %s",
    reset = "Usar valores globales",
    status = "Hub %s  |  Blades repuesto: %d hub + %d estanterías  |  Bahías vacías: %d  |  Tarea del juego: %s",
    group_title = "POLÍTICAS POR GRUPO (este hub)",
    group_selector = "Grupo %s (%d racks)",
    group_selector_unassigned = "Sin asignar (%d racks)",
    group_mode_auto = "Política grupo: Auto (hub)",
    group_mode_fixed = "Política grupo: Rol/tamaño fijo",
    group_mode_roles = "Política grupo: Roles variados",
    group_mode_sizes = "Política grupo: Tamaños variados",
    group_mode_both = "Política grupo: Rol + tamaño variados",
    group_mode_mixed = "Política grupo: Mezcla personalizada",
    mix_slot = "Bahía %d/%d: %s %s",
    mix_role = "Rol: %s",
    mix_size = "Tamaño: %s",
    mix_summary = "Mezcla: %s",
    mix_reset = "Resetear mezcla",
    group_reset = "Resetear grupo",
    inherited = "(hub)",
    on = "activada",
    off = "apagada",
    global_off = "Desactivado globalmente en config.json",
    task_off = "La tarea Blade swaps está APAGADA en la pestaña Tasks",
  },
}

local ROLE_ORDER = { "compute", "inference", "mining", "storage" }
local GROUP_MODES = { "auto", "fixed", "roles", "sizes", "both", "mixed" }
local GROUP_MODE_KEY = {
  auto = "group_mode_auto", fixed = "group_mode_fixed", roles = "group_mode_roles",
  sizes = "group_mode_sizes", both = "group_mode_both", mixed = "group_mode_mixed",
}
local GROUP_LETTERS = "ABCDEF"
local function group_letter(group_id)
  local n = tonumber(group_id)
  if n and n >= 1 and n <= #GROUP_LETTERS then return GROUP_LETTERS:sub(n, n) end
  return nil
end
local function group_scope_label(group_id)
  local letter = group_letter(group_id)
  return letter and ("group " .. letter) or "unassigned"
end

function M.create(api)
  local DCT = api.DCT
  local ui = {
    session = string.format("%x_%d", os.time(), math.floor(os.clock() * 1000)),
    counter = 0,
    station = nil,
    widget = nil,
    hub = nil,
    visible = false,
    status = nil,
    status_key = nil,
    status_at = 0,
    groups = nil,
    group_idx = 1,
    mix_idx = 1,
  }

  local bot_hub_class = nil
  local function is_hub(o)
    if not valid(o) then return false end
    local ok, name = pcall(function() return o:GetClass():GetName() end)
    if ok and type(name) == "string" and name:find("BotHub", 1, true) then return true end
    if bot_hub_class == nil then
      local okc, cls = pcall(function() return StaticFindObject("/Script/AITycoon.DCTBotHub") end)
      bot_hub_class = (okc and valid(cls)) and cls or false
    end
    if bot_hub_class then
      local ok2, yes = pcall(function() return o:IsA(bot_hub_class) end)
      if ok2 and yes == true then return true end
    end
    local ok3, yes = pcall(function() return o.Magazine ~= nil and o.Targets ~= nil and o.Number ~= nil end)
    return ok3 and yes == true
  end

  local function lang()
    local l = nil
    pcall(function() l = DCT.language() end)
    return STR[l] or STR.en
  end

  local function new_widget(class, tree, prefix)
    ui.counter = ui.counter + 1
    local name = string.format("%s%s_%s_%d", prefix or "BladeBots_", ui.session, class, ui.counter)
    local class_obj = StaticFindObject("/Script/UMG." .. class)
    if not valid(class_obj) then error("widget class not found: " .. class) end
    local w = StaticConstructObject(class_obj, tree, FName(name))
    if not valid(w) then error("could not create " .. class) end
    return w
  end

  local function make_box(tree, fill, outline, radius, width, padding, prefix)
    local b = new_widget("Border", tree, prefix)
    pcall(function()
      local brush = b.Background
      brush.OutlineSettings.CornerRadii = { X = radius, Y = radius, Z = radius, W = radius }
      brush.OutlineSettings.RoundingType = 0
      brush.OutlineSettings.Width = width
      brush.OutlineSettings.Color.SpecifiedColor = outline
      brush.TintColor.SpecifiedColor = { R = 1, G = 1, B = 1, A = 1 }
      brush.DrawAs = 4
    end)
    b:SetBrushColor(fill)
    pcall(function() b:SetPadding(padding) end)
    return b
  end

  local function set_text(block, cache, key, value)
    if cache[key] == value then return end
    cache[key] = value
    pcall(function() block:SetText(FText(value)) end)
  end

  local function set_color(block, cache, key, color)
    if cache[key] == color then return end
    cache[key] = color
    pcall(function() block:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end)
  end

  local function panel_open(panel)
    local ok, vis = pcall(function() return panel:GetVisibility() end)
    if not ok then return false end
    if vis == 1 or vis == 2 then return false end
    local ok2, in_view = pcall(function() return panel:IsInViewport() end)
    if ok2 and in_view == true then return true end
    local ok3, par = pcall(function() return panel:GetParent() end)
    if ok3 and valid(par) then
      local ok4, shown = pcall(function() return par:IsVisible() end)
      return ok4 and shown == true
    end
    return false
  end

  local function hub_mode(panel)
    local ok, tabs = pcall(function() return panel.HubTabs end)
    if ok and valid(tabs) then
      local okv, vis = pcall(function() return tabs:GetVisibility() end)
      if okv then return vis ~= 1 and vis ~= 2 end
    end
    return true
  end

  local function nearest_hub()
    local pc = DCT.player()
    if not valid(pc) then return nil end
    local okp, pawn = pcall(function() return pc.Pawn end)
    if not okp or not valid(pawn) then return nil end
    local okpos, pl = pcall(function() return pawn:K2_GetActorLocation() end)
    if not okpos or not pl then return nil end
    local best, best_d = nil, math.huge
    for _, hub in ipairs(DCT.find_all("DCTBotHub") or {}) do
      if valid(hub) then
        local okh, hl = pcall(function() return hub:K2_GetActorLocation() end)
        if okh and hl then
          local dx, dy, dz = hl.X - pl.X, hl.Y - pl.Y, hl.Z - pl.Z
          local d = dx * dx + dy * dy + dz * dz
          if d < best_d then best, best_d = hub, d end
        end
      end
    end
    return best
  end

  local function find_panel()
    local pc = DCT.player()
    if not valid(pc) then return nil end
    local ok, hud = pcall(function() return pc:GetHUD() end)
    if not ok or not valid(hud) then
      ok, hud = pcall(function() return pc.MyHUD end)
    end
    if not ok or not valid(hud) then return nil end
    local okp, panel = pcall(function() return hud.BotPanelWidget end)
    if okp and valid(panel) then return panel end
    return nil
  end

  local function tasks_holder(panel)
    local rows, w = nil, nil
    pcall(function() rows = panel.TaskRows end)
    if rows then pcall(function() w = rows[1] end) end
    local views = nil
    pcall(function() views = panel.SegmentViews end)
    if valid(w) and valid(views) then
      for _ = 1, 14 do
        local okp, parent = pcall(function() return w:GetParent() end)
        if not okp or not valid(parent) then break end
        if parent:GetAddress() == views:GetAddress() then return w end
        w = parent
      end
    end
    if valid(views) then
      local ok, child = pcall(function() return views:GetChildAt(1) end)
      if ok and valid(child) then return child end
    end
    return nil
  end

  local function read_slot(slot)
    local layout = {}
    if not valid(slot) then return layout end
    pcall(function()
      local sz = slot.Size
      layout.size = { SizeRule = sz.SizeRule, Value = sz.Value }
    end)
    pcall(function()
      local p = slot.Padding
      layout.padding = { Left = p.Left, Top = p.Top, Right = p.Right, Bottom = p.Bottom }
    end)
    pcall(function() layout.h = slot.HorizontalAlignment end)
    pcall(function() layout.v = slot.VerticalAlignment end)
    return layout
  end

  local function apply_slot(slot, layout)
    if not valid(slot) or not layout then return end
    if layout.size then pcall(function() slot:SetSize(layout.size) end) end
    if layout.padding then pcall(function() slot:SetPadding(layout.padding) end) end
    if layout.h ~= nil then pcall(function() slot:SetHorizontalAlignment(layout.h) end) end
    if layout.v ~= nil then pcall(function() slot:SetVerticalAlignment(layout.v) end) end
  end

  local function insert_first(holder, widget)
    local children = {}
    local okn, count = pcall(function() return holder:GetChildrenCount() end)
    if okn and type(count) == "number" then
      for i = 0, count - 1 do
        local okc, child = pcall(function() return holder:GetChildAt(i) end)
        if okc and valid(child) then
          local oks, slot = pcall(function() return child.Slot end)
          children[#children + 1] = { widget = child, layout = oks and read_slot(slot) or {} }
        end
      end
    end
    for _, entry in ipairs(children) do
      pcall(function() holder:RemoveChild(entry.widget) end)
    end
    local ok, slot = pcall(function() return holder:AddChild(widget) end)
    for _, entry in ipairs(children) do
      local oks, child_slot = pcall(function() return holder:AddChild(entry.widget) end)
      if oks then apply_slot(child_slot, entry.layout) end
    end
    if ok and valid(slot) then pcall(function() slot:SetHorizontalAlignment(0) end) end
    return ok and slot or nil
  end

  local function button_style(style)
    local bs = style.buttons and style.buttons[1]
    if bs then return bs end
    return {
      fill = style.InputFill or { R = 0.0024, G = 0.007, B = 0.0212, A = 0.94 },
      hover = style.AccentBright or { R = 0.051, G = 0.515, B = 1, A = 1 },
      outline = style.InputOutline or { R = 0.0273, G = 0.107, B = 0.3231, A = 0.86 },
      text = style.Text or { R = 0.888, G = 0.922, B = 1, A = 1 },
    }
  end

  local function log_action(hub, text)
    pcall(DCT.log, "BladeBots: %s %s", text, api.hub_label and api.hub_label(hub) or "")
  end

  local function refresh_button(W, b, label, enabled, style)
    b.enabled = enabled
    set_text(b.text, b.cache, "label", label)
    local hovered = false
    if enabled and valid(b.box) then
      local ok, h = pcall(function() return b.box:IsHovered() end)
      hovered = ok and h == true
    end
    local fill = (hovered and b.style.hover) or b.style.fill
    if b.cache.fill ~= fill then
      b.cache.fill = fill
      pcall(function() b.box:SetBrushColor(fill) end)
    end
    local tc = enabled and (b.style.text or style.Text) or (style.TextMuted or style.TextSubtle or style.Text)
    set_color(b.text, b.cache, "tc", tc)
  end

  local function build(hub, tree, holder)
    local style = DCT.ui.style()
    local panel = style.panels and (style.panels[1] or style.panels[2]) or nil
    local fill = panel and panel.fill or { R = 0.0018, G = 0.0056, B = 0.0137, A = 0.96 }
    local outline = panel and panel.outline or style.InputOutline or { R = 0.0273, G = 0.107, B = 0.3231, A = 0.86 }
    local radius = style.SmallCornerRadius or 8
    local space_xs = style.SpaceXS or 6
    local space_s = style.SpaceS or 8
    local space_m = style.SpaceM or 12
    local caption = style.CaptionSize or 13
    local bs = button_style(style)
    local text = STR.en
    local function L(key)
      local t = lang()
      return t[key] or STR.en[key] or key
    end

    local root = make_box(tree, fill, outline, radius, 1, pad(space_m, space_s), "BladeBotsSection_")
    root:SetVisibility(0)
    local col = new_widget("VerticalBox", tree)

    local title = DCT.ui.text(tree, L("title"), caption, style.Accent or style.Text, "SemiBold")
    local function add_v(child, bottom)
      local slot = col:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end
    add_v(title, space_xs)

    local status = DCT.ui.text(tree, "", caption, style.TextSubtle or style.Text, "Regular")
    add_v(status, 2)

    local warn = DCT.ui.text(tree, "", caption, style.Warning or style.Text, "Regular")
    warn:SetVisibility(1)
    add_v(warn, space_xs)

    local buttons = {}
    local function make_btn(label, on_click)
      local box = make_box(tree, bs.fill, bs.outline, radius, 1, pad(space_s, 4), "BladeBots_")
      box:SetVisibility(0)
      local label_text = DCT.ui.text(tree, label, caption, bs.text or style.Text, "SemiBold")
      box:SetContent(label_text)
      local b = {
        box = box, text = label_text, style = bs, cache = {}, enabled = true, on_click = on_click,
      }
      buttons[#buttons + 1] = b
      return b
    end

    local function make_row(list)
      local row = new_widget("HorizontalBox", tree)
      for i, b in ipairs(list) do
        local slot = row:AddChildToHorizontalBox(b.box)
        slot:SetSize({ SizeRule = 1, Value = 1.0 })
        slot:SetVerticalAlignment(2)
        if i > 1 then slot:SetPadding(pad(space_s, 0, 0, 0)) end
      end
      return row
    end

    local function button_for(hub_now)
      local hc = api.get_hub(hub_now)
      return hc
    end

    local toggle = make_btn(L("enabled_on"), function(h)
      local hc = button_for(h)
      api.set_hub(h, "enabled", not hc.enabled)
      log_action(h, hc.enabled and "disabled" or "enabled")
    end)
    local policy = make_btn(L("policy_auto"), function(h)
      local hc = button_for(h)
      api.set_hub(h, "policy", hc.policy == "default" and "auto" or "default")
      log_action(h, "policy -> " .. (hc.policy == "default" and "auto" or "default"))
    end)
    local role = make_btn(string.format(L("role"), "compute"), function(h)
      local hc = button_for(h)
      local idx = 1
      for i, r in ipairs(ROLE_ORDER) do if r == hc.default_role then idx = i break end end
      local next_role = ROLE_ORDER[(idx % #ROLE_ORDER) + 1]
      api.set_hub(h, "default_role", next_role)
      log_action(h, "default role -> " .. next_role)
    end)
    local size = make_btn(string.format(L("size"), "S"), function(h)
      local hc = button_for(h)
      api.set_hub(h, "default_size", hc.default_size == "S" and "L" or "S")
      log_action(h, "default size -> " .. (hc.default_size == "S" and "L" or "S"))
    end)
    local reset = make_btn(L("reset"), function(h)
      api.reset_hub(h)
      log_action(h, "using global defaults")
    end)

    local group_col = new_widget("VerticalBox", tree)
    local group_header = DCT.ui.text(tree, L("group_title"), caption, style.Accent or style.Text, "SemiBold")

    local function current_group(h)
      local gi = api.group_info(h) or {}
      if #gi == 0 then return nil end
      local idx = ui.group_idx
      if idx < 1 or idx > #gi then idx = 1 end
      return gi[idx], idx, #gi
    end

    local function group_id_for(h)
      local item = current_group(h)
      return item and item.id or nil
    end

    local function gc_add(child, bottom)
      local slot = group_col:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end
    gc_add(group_header, space_xs)

    local group_select = make_btn(L("group_selector"), function(h)
      local gi = api.group_info(h) or {}
      if #gi > 1 then
        ui.group_idx = (ui.group_idx % #gi) + 1
        log_action(h, "selected " .. group_scope_label(group_id_for(h)))
      end
    end)
    local group_policy = make_btn(L("group_mode_auto"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      local idx = 1
      for i, m in ipairs(GROUP_MODES) do
        if m == g.mode then idx = i; break end
      end
      local next_mode = GROUP_MODES[(idx % #GROUP_MODES) + 1]
      api.set_group(gid, "mode", next_mode, h)
      log_action(h, group_scope_label(gid) .. " policy -> " .. next_mode)
    end)
    local group_role = make_btn(string.format(L("role"), "compute"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode == "auto" then return end
      local idx = 1
      for i, r in ipairs(ROLE_ORDER) do
        if r == g.default_role then idx = i; break end
      end
      local next_role = ROLE_ORDER[(idx % #ROLE_ORDER) + 1]
      api.set_group(gid, "default_role", next_role, h)
      log_action(h, group_scope_label(gid) .. " default role -> " .. next_role)
    end)
    local group_size = make_btn(string.format(L("size"), "S"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode == "auto" then return end
      api.set_group(gid, "default_size", g.default_size == "S" and "L" or "S", h)
      log_action(h, group_scope_label(gid) .. " default size -> " .. (g.default_size == "S" and "L" or "S"))
    end)
    local group_reset = make_btn(L("group_reset"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      api.reset_group(gid)
      log_action(h, group_scope_label(gid) .. " reset")
    end)

    local mix_col = new_widget("VerticalBox", tree)
    local function selected_mix_slot(g)
      local idx = math.max(1, math.min(8, tonumber(ui.mix_idx) or 1))
      local e = type(g.layout) == "table" and g.layout[idx] or nil
      return idx, (e and e.role) or g.default_role, (e and e.size) or g.default_size
    end
    local mix_slot = make_btn(L("mix_slot"), function(h)
      ui.mix_idx = ((tonumber(ui.mix_idx) or 1) % 8) + 1
    end)
    local mix_role = make_btn(L("mix_role"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode ~= "mixed" then return end
      local idx, role = selected_mix_slot(g)
      local ri = 1
      for i, r in ipairs(ROLE_ORDER) do if r == role then ri = i; break end end
      local next_role = ROLE_ORDER[(ri % #ROLE_ORDER) + 1]
      api.set_group_mix_slot(gid, idx, "role", next_role, h)
      log_action(h, group_scope_label(gid) .. " mix slot " .. idx .. " role -> " .. next_role)
    end)
    local mix_size = make_btn(L("mix_size"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode ~= "mixed" then return end
      local idx, _, size_now = selected_mix_slot(g)
      local next_size = size_now == "S" and "L" or "S"
      api.set_group_mix_slot(gid, idx, "size", next_size, h)
      log_action(h, group_scope_label(gid) .. " mix slot " .. idx .. " size -> " .. next_size)
    end)
    local mix_reset = make_btn(L("mix_reset"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      api.reset_group_mix(gid, h)
      log_action(h, group_scope_label(gid) .. " mix reset")
    end)
    local mix_summary = DCT.ui.text(tree, "", caption, style.TextSubtle or style.Text, "Regular")
    local function mix_add(child, bottom)
      local slot = mix_col:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end
    mix_add(make_row({ mix_slot, mix_role }), space_xs)
    mix_add(make_row({ mix_size, mix_reset }), space_xs)
    mix_add(mix_summary, 0)

    gc_add(make_row({ group_select }), space_xs)
    gc_add(make_row({ group_policy, group_role }), space_xs)
    gc_add(make_row({ group_size, group_reset }), space_xs)
    gc_add(mix_col, 0)
    mix_col:SetVisibility(1)
    group_col:SetVisibility(1)

    add_v(make_row({ toggle, policy }), space_xs)
    add_v(make_row({ role, size }), space_xs)
    add_v(make_row({ reset }), space_xs)
    add_v(group_col, 0)

    root:SetContent(col)

    local W = {
      root = root, title = title, status = status, warn = warn,
      toggle = toggle, policy = policy, role = role, size = size, reset = reset,
      group_col = group_col, group_header = group_header,
      group_select = group_select, group_policy = group_policy, group_role = group_role,
      group_size = group_size, group_reset = group_reset,
      mix_col = mix_col, mix_slot = mix_slot, mix_role = mix_role, mix_size = mix_size,
      mix_reset = mix_reset, mix_summary = mix_summary,
      buttons = buttons, cache = {}, style = style,
    }
    insert_first(holder, root)
    ui.widget = W
    return W
  end

  local function ensure(panel)
    local holder = tasks_holder(panel)
    if not valid(holder) then return false end
    local tree = nil
    pcall(function() tree = holder:GetOuter() end)
    if not valid(tree) then return false end

    local mine = nil
    local okn, count = pcall(function() return holder:GetChildrenCount() end)
    if okn and type(count) == "number" then
      for i = count - 1, 0, -1 do
        local okc, child = pcall(function() return holder:GetChildAt(i) end)
        if okc and valid(child) then
          local okname, name = pcall(function() return child:GetFName():ToString() end)
          if okname and name and name:find("BladeBotsSection_", 1, true) == 1 then
            if ui.widget and ui.widget.root == child then
              mine = child
            elseif ui.widget and valid(ui.widget.root) and child:GetAddress() == ui.widget.root:GetAddress() then
              mine = child
            else
              pcall(function() child:RemoveFromParent() end)
            end
          end
        end
      end
    end
    if mine == nil then
      ui.widget = nil
      local ok, W = pcall(build, ui.hub, tree, holder)
      if not ok then
        error(W)
      end
      ui.widget = W
    end
    return true
  end

  local function update_widget()
    local W = ui.widget
    if not W or not valid(W.root) then return end
    local hub = ui.hub
    if not valid(hub) then return end
    local style = W.style
    local t = lang()
    local hc = api.get_hub(hub)
    local glob = api.get_global()

    local function L(key) return t[key] or STR.en[key] or key end

    set_text(W.title, W.cache, "title", L("title"))

    local now = os.time()
    local haddr = hub:GetAddress()
    if ui.status_key ~= haddr or now ~= ui.status_at or not ui.status then
      ui.status = api.hub_status(hub) or {}
      ui.groups = api.group_info(hub) or {}
      ui.status_key = haddr
      ui.status_at = now
    end
    if not ui.groups then ui.groups = api.group_info(hub) or {} end
    local st = ui.status
    local num = "?"
    pcall(function() num = tostring(hub.Number) end)
    local status_text = string.format(
      L("status"), num, tonumber(st.spares) or 0, tonumber(st.shelf_spares) or 0,
      tonumber(st.empty_bays) or 0, st.task_on and L("on") or L("off"))
    set_text(W.status, W.cache, "status", status_text)

    local warn_text = ""
    if glob.enabled == false then
      warn_text = L("global_off")
    elseif not st.task_on then
      warn_text = L("task_off")
    end
    if W.cache.warn ~= warn_text then
      W.cache.warn = warn_text
      if warn_text == "" then
        pcall(function() W.warn:SetVisibility(1) end)
      else
        pcall(function() W.warn:SetText(FText(warn_text)); W.warn:SetVisibility(3) end)
      end
    end

    local has_overrides = hc.has_role or hc.has_size or hc.has_policy or hc.has_enabled
    refresh_button(W, W.toggle, hc.enabled and L("enabled_on") or L("enabled_off"), true, style)
    refresh_button(W, W.policy, hc.policy == "default" and L("policy_default") or L("policy_auto"), true, style)
    refresh_button(W, W.role, string.format(L("role"), hc.default_role), true, style)
    refresh_button(W, W.size, string.format(L("size"), hc.default_size), true, style)
    refresh_button(W, W.reset, L("reset"), has_overrides, style)

    local groups = ui.groups or {}
    if #groups == 0 or not valid(W.group_col) then
      if valid(W.group_col) then pcall(function() W.group_col:SetVisibility(1) end) end
    else
      if ui.group_idx < 1 or ui.group_idx > #groups then ui.group_idx = 1 end
      local item = groups[ui.group_idx]
      local gid = item.id
      local g = api.get_group(gid, hub)
      if g.mode ~= "auto" and (not g.has_role or not g.has_size or (g.mode == "mixed" and not g.has_layout))
        and api.ensure_group_defaults then
        pcall(api.ensure_group_defaults, gid, hub)
        g = api.get_group(gid, hub)
      end
      pcall(function() W.group_col:SetVisibility(0) end)
      set_text(W.group_header, W.cache, "group_header", L("group_title"))
      local gletter = group_letter(gid)
      local gsel
      if gletter then
        gsel = string.format(L("group_selector"), gletter, tonumber(item.count) or 0)
      else
        gsel = string.format(L("group_selector_unassigned"), tonumber(item.count) or 0)
      end
      refresh_button(W, W.group_select, gsel, #groups > 1, style)
      refresh_button(W, W.group_policy, L(GROUP_MODE_KEY[g.mode] or "group_mode_auto"), true, style)
      local auto = g.mode == "auto"
      local inherited = L("inherited")
      local role_txt = g.default_role .. ((not auto and not g.has_role) and (" " .. inherited) or "")
      local size_txt = g.default_size .. ((not auto and not g.has_size) and (" " .. inherited) or "")
      refresh_button(W, W.group_role, string.format(L("role"), role_txt), not auto, style)
      refresh_button(W, W.group_size, string.format(L("size"), size_txt), not auto, style)
      local has_go = g.has_mode or g.has_role or g.has_size or g.has_layout
      refresh_button(W, W.group_reset, L("group_reset"), has_go, style)

      local mixed = g.mode == "mixed"
      if valid(W.mix_col) then pcall(function() W.mix_col:SetVisibility(mixed and 0 or 1) end) end
      if mixed then
        if ui.mix_idx < 1 or ui.mix_idx > 8 then ui.mix_idx = 1 end
        local slot = type(g.layout) == "table" and g.layout[ui.mix_idx] or nil
        if not slot then slot = { role = g.default_role, size = g.default_size } end
        refresh_button(W, W.mix_slot, string.format(L("mix_slot"), ui.mix_idx, 8, slot.size, slot.role), true, style)
        refresh_button(W, W.mix_role, string.format(L("mix_role"), slot.role), true, style)
        refresh_button(W, W.mix_size, string.format(L("mix_size"), slot.size), true, style)
        refresh_button(W, W.mix_reset, L("mix_reset"), g.has_layout, style)
        local order, counts = {}, {}
        for i = 1, 8 do
          local e = g.layout[i] or { role = g.default_role, size = g.default_size }
          local key = e.role .. ":" .. e.size
          if not counts[key] then
            counts[key] = { role = e.role, size = e.size, count = 0 }
            order[#order + 1] = key
          end
          counts[key].count = counts[key].count + 1
        end
        local parts = {}
        for _, key in ipairs(order) do
          local c = counts[key]
          parts[#parts + 1] = string.format("%dx %s %s", c.count, c.size, c.role)
        end
        set_text(W.mix_summary, W.cache, "mix_summary", string.format(L("mix_summary"), table.concat(parts, ", ")))
      end
    end
  end

  local last_warn_at, last_warn_msg = 0, ""
  local function warn_limited(fmt, ...)
    local msg = string.format(fmt, ...)
    local now = os.time()
    if msg == last_warn_msg and now - last_warn_at < 5 then return end
    last_warn_at, last_warn_msg = now, msg
    pcall(DCT.warn, "Bot Hub UI: %s", msg)
  end

  function ui.set_station(actor)
    if valid(actor) then ui.station = actor end
  end

  function ui.reset()
    ui.widget = nil
    ui.hub = nil
    ui.visible = false
    ui.status = nil
    ui.status_key = nil
    ui.status_at = 0
    ui.station = nil
    ui.groups = nil
    ui.group_idx = 1
    ui.mix_idx = 1
  end

  function ui.tick()
    if not api.is_host() then
      ui.visible = false
      if ui.widget and valid(ui.widget.root) then pcall(function() ui.widget.root:SetVisibility(1) end) end
      return
    end
    local panel = find_panel()
    if not panel or not panel_open(panel) then
      ui.visible = false
      return
    end
    local station = ui.station
    if not is_hub(station) then station = nil end
    if not station and hub_mode(panel) then station = nearest_hub() end
    if not station or not hub_mode(panel) then
      ui.visible = false
      if ui.widget and valid(ui.widget.root) then
        pcall(function() ui.widget.root:SetVisibility(1) end)
      end
      return
    end
    ui.hub = station
    local ok, err = pcall(ensure, panel)
    if not ok then
      warn_limited("build/ensure: %s", tostring(err))
      return
    end
    if ui.widget and valid(ui.widget.root) then
      pcall(function() ui.widget.root:SetVisibility(0) end)
      local ok2, err2 = pcall(update_widget)
      if not ok2 then warn_limited("update: %s", tostring(err2)) end
      ui.visible = true
    end
  end

  function ui.click()
    if not ui.visible or not api.is_host() then return end
    local W = ui.widget
    if not W or not valid(W.root) then return end
    local hub = ui.hub
    if not valid(hub) or not is_hub(hub) then return end
    for _, b in ipairs(W.buttons) do
      if b.enabled and valid(b.box) then
        local ok, hovered = pcall(function() return b.box:IsHovered() end)
        if ok and hovered == true then
          local okc, err = pcall(b.on_click, hub)
          if not okc then warn_limited("click: %s", tostring(err)) end
          ui.status_at = 0
          local ok2, err2 = pcall(update_widget)
          if not ok2 then warn_limited("update: %s", tostring(err2)) end
          return
        end
      end
    end
  end

  -- Helpers for tests (not used by the normal UI flow).
  function ui._test_build(hub, tree, holder)
    ui.hub = hub
    local W = build(hub, tree, holder)
    ui.widget = W
    return W
  end
  function ui._test_update()
    update_widget()
  end

  return ui
end

return M
