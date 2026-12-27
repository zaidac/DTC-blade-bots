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
    state_on = "Active",
    state_off = "Off",
    control_title = "Blade Bots",
    control_desc = "Installs spare blades in empty bays",
    stat_spares = "Spare blades",
    stat_spares_sub = "%d hub · %d shelves",
    stat_empty = "Empty bays",
    stat_empty_sub = "in assigned racks",
    stat_task = "Blade swaps",
    stat_task_sub = "required for installs",
    defaults_title = "HUB DEFAULTS",
    group_title_short = "GROUP POLICIES",
    hub_role_label = "Role",
    hub_size_label = "Size",
    role_compute = "Compute",
    role_inference = "Inference",
    role_mining = "Mining",
    role_storage = "Storage",
    role_short_compute = "Co",
    role_short_inference = "In",
    role_short_mining = "Mi",
    role_short_storage = "St",
    group_uses_hub = "Using hub defaults: %s · %s",
    mix_selected = "Bay %d: %s · %s",
    policy_label = "Policy",
    role_label = "Default role",
    size_label = "Default size",
    policy_auto_val = "Majority + default",
    policy_default_val = "Default only",
    chip_hub = "Hub %s",
    chip_spares = "Spares: %d hub + %d shelves",
    chip_empty = "Empty bays: %d",
    chip_task = "Blade swaps task: %s",
    group_label = "Group",
    group_selector_value = "%s (%d racks)",
    group_policy_label = "Policy",
    group_mode_auto_val = "Auto (hub)",
    group_mode_fixed_val = "Fixed role/size",
    group_mode_roles_val = "Varied roles",
    group_mode_sizes_val = "Varied sizes",
    group_mode_both_val = "Varied role + size",
    group_mode_mixed_val = "Mixed layout",
    group_role_label = "Role",
    group_size_label = "Size",
    mix_role_label = "Role",
    mix_size_label = "Size",
    mix_cell = "%d  %s %s",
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
    state_on = "Activo",
    state_off = "Desactivado",
    control_title = "Blade Bots",
    control_desc = "Instala blades repuestos en bahías vacías",
    stat_spares = "Blades repuesto",
    stat_spares_sub = "%d hub · %d estanterías",
    stat_empty = "Bahías vacías",
    stat_empty_sub = "en racks asignados",
    stat_task = "Tarea Blade swaps",
    stat_task_sub = "necesaria para instalar",
    defaults_title = "VALORES DEL HUB",
    group_title_short = "POLÍTICAS POR GRUPO",
    hub_role_label = "Rol",
    hub_size_label = "Tamaño",
    role_compute = "Cómputo",
    role_inference = "Inferencia",
    role_mining = "Minería",
    role_storage = "Almacenamiento",
    role_short_compute = "Có",
    role_short_inference = "In",
    role_short_mining = "Mi",
    role_short_storage = "Al",
    group_uses_hub = "Usa los valores del hub: %s · %s",
    mix_selected = "Bahía %d: %s · %s",
    policy_label = "Política",
    role_label = "Rol por defecto",
    size_label = "Tamaño por defecto",
    policy_auto_val = "Mayoría + default",
    policy_default_val = "Solo default",
    chip_hub = "Hub %s",
    chip_spares = "Repuestos: %d hub + %d estanterías",
    chip_empty = "Bahías vacías: %d",
    chip_task = "Tarea Blade swaps: %s",
    group_label = "Grupo",
    group_selector_value = "%s (%d racks)",
    group_policy_label = "Política",
    group_mode_auto_val = "Auto (hub)",
    group_mode_fixed_val = "Rol/tamaño fijo",
    group_mode_roles_val = "Roles variados",
    group_mode_sizes_val = "Tamaños variados",
    group_mode_both_val = "Rol + tamaño variados",
    group_mode_mixed_val = "Mezcla personalizada",
    group_role_label = "Rol",
    group_size_label = "Tamaño",
    mix_role_label = "Rol",
    mix_size_label = "Tamaño",
    mix_cell = "%d  %s %s",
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
local ROLE_LABEL_KEY = {
  compute = "role_compute", inference = "role_inference",
  mining = "role_mining", storage = "role_storage",
}
local ROLE_SHORT_KEY = {
  compute = "role_short_compute", inference = "role_short_inference",
  mining = "role_short_mining", storage = "role_short_storage",
}
local ROLE_COLOR_KEY = {
  compute = "Success", inference = "AccentBright", mining = "Warning", storage = "Text",
}
local GROUP_MODES = { "auto", "fixed", "roles", "sizes", "both", "mixed" }
local GROUP_MODE_KEY = {
  auto = "group_mode_auto", fixed = "group_mode_fixed", roles = "group_mode_roles",
  sizes = "group_mode_sizes", both = "group_mode_both", mixed = "group_mode_mixed",
}
local GROUP_MODE_VALUE_KEY = {
  auto = "group_mode_auto_val", fixed = "group_mode_fixed_val", roles = "group_mode_roles_val",
  sizes = "group_mode_sizes_val", both = "group_mode_both_val", mixed = "group_mode_mixed_val",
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

  local FALLBACK_COLORS = {
    Text = { R = 0.888, G = 0.922, B = 1, A = 1 },
    TextSubtle = { R = 0.402, G = 0.491, B = 0.645, A = 1 },
    TextMuted = { R = 0.238, G = 0.296, B = 0.413, A = 1 },
    TextOnBright = { R = 0.0012, G = 0.0044, B = 0.013, A = 1 },
    Accent = { R = 0.003, G = 0.231, B = 1, A = 1 },
    AccentBright = { R = 0.051, G = 0.515, B = 1, A = 1 },
    Success = { R = 0.034, G = 0.651, B = 0.188, A = 1 },
    Warning = { R = 1, G = 0.552, B = 0.047, A = 1 },
    Danger = { R = 1, G = 0.156, B = 0.156, A = 1 },
    InputFill = { R = 0.0024, G = 0.007, B = 0.0212, A = 0.94 },
    InputOutline = { R = 0.0273, G = 0.107, B = 0.3231, A = 0.86 },
  }
  local function scol(style, key)
    return (type(style) == "table" and style[key]) or FALLBACK_COLORS[key] or FALLBACK_COLORS.Text
  end

  local function button_style(style, kind)
    kind = kind or 1
    local bs = style.buttons and style.buttons[kind]
    if bs then return bs end
    if kind == 0 then
      return {
        fill = scol(style, "Accent"), hover = scol(style, "AccentBright"),
        outline = scol(style, "AccentBright"), text = scol(style, "Text"),
      }
    elseif kind == 5 then
      return {
        fill = scol(style, "Danger"), hover = scol(style, "Danger"),
        outline = scol(style, "Danger"), text = scol(style, "Text"),
      }
    end
    return {
      fill = scol(style, "InputFill"), hover = { R = 0.006, G = 0.03, B = 0.09, A = 0.94 },
      outline = scol(style, "InputOutline"), text = scol(style, "Text"),
    }
  end

  local function panel_style(style, kind)
    kind = kind or 1
    local p = style.panels and style.panels[kind]
    if p and p.fill then
      return { fill = p.fill, outline = p.outline or scol(style, "InputOutline"), width = p.width or 1 }
    end
    if kind == 1 then
      return {
        fill = { R = 0.0018, G = 0.0056, B = 0.0137, A = 0.96 },
        outline = scol(style, "InputOutline"), width = 1,
      }
    end
    return { fill = scol(style, "InputFill"), outline = scol(style, "InputOutline"), width = 1 }
  end

  local function log_action(hub, text)
    pcall(DCT.log, "BladeBots: %s %s", text, api.hub_label and api.hub_label(hub) or "")
  end

  local function set_outline(block, cache, key, color, width)
    local wkey = key .. "_w"
    if cache[key] == color and cache[wkey] == width then return end
    cache[key] = color
    cache[wkey] = width
    pcall(function()
      local brush = block.Background
      brush.OutlineSettings.Color.SpecifiedColor = color
      brush.OutlineSettings.Width = width
    end)
  end

  local function set_visible(widget, cache, key, visible, shown_visibility)
    if cache[key] == visible then return end
    cache[key] = visible
    pcall(function() widget:SetVisibility(visible and (shown_visibility or 0) or 1) end)
  end

  local function refresh_button(W, b, label, enabled, style, visible)
    b.enabled = enabled == true
    set_text(b.text, b.cache, "label", label)
    if visible == false then
      set_visible(b.box, b.cache, "visible", false)
      return
    end
    set_visible(b.box, b.cache, "visible", true)
    local hovered = false
    if b.enabled and valid(b.box) then
      local ok, h = pcall(function() return b.box:IsHovered() end)
      hovered = ok and h == true
    end
    local fill = (hovered and b.style.hover) or b.style.fill
    if b.cache.fill ~= fill then
      b.cache.fill = fill
      pcall(function() b.box:SetBrushColor(fill) end)
    end
    local tc = b.enabled and (b.style.text or scol(style, "Text")) or scol(style, "TextMuted")
    set_color(b.text, b.cache, "tc", tc)
  end

  local function refresh_row(b, label, value, interactive, style, dim)
    b.enabled = interactive == true
    if dim == nil then dim = not b.enabled end
    set_text(b.label_text, b.cache, "label", label)
    set_text(b.text, b.cache, "value", value)
    local hovered = false
    if b.enabled and valid(b.box) then
      local ok, h = pcall(function() return b.box:IsHovered() end)
      hovered = ok and h == true
    end
    local fill = (hovered and b.style.hover) or b.base_fill
    if b.cache.fill ~= fill then
      b.cache.fill = fill
      pcall(function() b.box:SetBrushColor(fill) end)
    end
    local vc
    if dim then
      vc = scol(style, "TextMuted")
    elseif b.enabled then
      vc = scol(style, "AccentBright")
    else
      vc = scol(style, "Text")
    end
    set_color(b.text, b.cache, "vc", vc)
    local lc = dim and scol(style, "TextMuted") or scol(style, "TextSubtle")
    set_color(b.label_text, b.cache, "lc", lc)
  end

  local function refresh_toggle(b, on, enabled, style)
    b.enabled = enabled == true
    local hovered = false
    if b.enabled and valid(b.box) then
      local ok, h = pcall(function() return b.box:IsHovered() end)
      hovered = ok and h == true
    end
    local fill
    if on then
      fill = hovered and scol(style, "AccentBright") or scol(style, "Accent")
    else
      fill = hovered and button_style(style, 1).hover or scol(style, "InputFill")
    end
    if b.cache.fill ~= fill then
      b.cache.fill = fill
      pcall(function() b.box:SetBrushColor(fill) end)
    end
    set_outline(b.box, b.cache, "outline", on and scol(style, "AccentBright") or scol(style, "InputOutline"), 1)
    pcall(function() b.box:SetHorizontalAlignment(on and 3 or 1) end)
  end

  local function refresh_chip(b, selected, enabled, style)
    b.enabled = enabled == true
    b.selected = selected == true
    local hovered = false
    if b.enabled and valid(b.box) then
      local ok, h = pcall(function() return b.box:IsHovered() end)
      hovered = ok and h == true
    end
    local fill, outline, tc
    if b.selected then
      fill = hovered and scol(style, "AccentBright") or scol(style, "Accent")
      outline = scol(style, "AccentBright")
      tc = scol(style, "TextOnBright")
    elseif not b.enabled then
      fill = b.base_fill
      outline = b.base_outline
      tc = scol(style, "TextMuted")
    else
      fill = hovered and b.style.hover or b.base_fill
      outline = b.base_outline
      tc = hovered and scol(style, "Text") or scol(style, "TextSubtle")
    end
    if b.cache.fill ~= fill then
      b.cache.fill = fill
      pcall(function() b.box:SetBrushColor(fill) end)
    end
    set_outline(b.box, b.cache, "outline", outline, 1)
    set_color(b.text, b.cache, "tc", tc)
  end

  local function refresh_segment(seg, selected, enabled, style)
    for _, chip in ipairs(seg.chips or {}) do
      refresh_chip(chip, chip.value == selected, enabled, style)
    end
  end

  local function refresh_bay(b, number, role_short, size, selected, enabled, style, role_tint)
    b.enabled = enabled == true
    b.selected = selected == true
    set_text(b.number, b.cache, "number", tostring(number))
    set_text(b.role, b.cache, "role", role_short)
    set_text(b.size, b.cache, "size", size)
    local hovered = false
    if b.enabled and valid(b.box) then
      local ok, h = pcall(function() return b.box:IsHovered() end)
      hovered = ok and h == true
    end
    local fill
    if selected then
      fill = hovered and scol(style, "AccentBright") or scol(style, "Accent")
    elseif hovered then
      fill = button_style(style, 1).hover
    else
      fill = b.base_fill
    end
    if b.cache.fill ~= fill then
      b.cache.fill = fill
      pcall(function() b.box:SetBrushColor(fill) end)
    end
    set_outline(b.box, b.cache, "outline",
      selected and scol(style, "AccentBright") or b.base_outline, selected and 2 or 1)
    local muted = not enabled and not selected
    set_color(b.number, b.cache, "nc",
      selected and scol(style, "TextOnBright") or (muted and scol(style, "TextMuted") or scol(style, "TextSubtle")))
    set_color(b.role, b.cache, "rc",
      selected and scol(style, "TextOnBright") or (muted and scol(style, "TextMuted") or role_tint))
    set_color(b.size, b.cache, "sc",
      selected and scol(style, "TextOnBright") or (muted and scol(style, "TextMuted") or scol(style, "TextSubtle")))
  end

  local function build(hub, tree, holder)
    local style = DCT.ui.style()
    local root_panel = panel_style(style, 1)
    local inset_panel = panel_style(style, 2)
    local radius = style.SmallCornerRadius or 8
    local card_radius = style.CornerRadius or 12
    local chip_radius = style.ChipRadius or 6
    local sx = style.SpaceXS or 4
    local ss = style.SpaceS or 8
    local sm = style.SpaceM or 12
    local sl = style.SpaceL or 16
    local cap = style.CaptionSize or 13
    local small = style.SmallSize or 15
    local body = style.BodySize or 17
    local bs_secondary = button_style(style, 1)

    local function L(key)
      local t = lang()
      return t[key] or STR.en[key] or key
    end
    local function role_label(role)
      return L(ROLE_LABEL_KEY[role] or "role_compute")
    end
    local function role_short(role)
      return L(ROLE_SHORT_KEY[role] or "role_short_compute")
    end
    local function role_color(role)
      return scol(style, ROLE_COLOR_KEY[role] or "Text")
    end

    local root = make_box(tree, root_panel.fill, root_panel.outline, card_radius, root_panel.width, pad(sl, sm), "BladeBotsSection_")
    root:SetVisibility(0)
    local col = new_widget("VerticalBox", tree)

    local function add_v(child, bottom)
      local slot = col:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end

    local buttons = {}
    local function make_text(value, size, color, face, justify)
      local t = DCT.ui.text(tree, value, size, color, face)
      if justify then pcall(function() t:SetJustification(justify) end) end
      return t
    end

    local function make_sized(child, width, height)
      local box = new_widget("SizeBox", tree)
      pcall(function()
        if width then box:SetWidthOverride(width) end
        if height then box:SetHeightOverride(height) end
      end)
      box:SetContent(child)
      return box
    end

    local function make_spacer()
      local b = new_widget("Border", tree, "BladeBots_Spacer_")
      pcall(function() b:SetBrushColor({ R = 0, G = 0, B = 0, A = 0 }) end)
      return b
    end

    local function make_row(list, gap)
      gap = gap or ss
      local row = new_widget("HorizontalBox", tree)
      for i, item in ipairs(list) do
        local widget, weight = item, 1
        if type(item) == "table" then
          if item.box then widget, weight = item.box, item.weight or 1
          elseif item.widget then widget, weight = item.widget, item.weight or 1 end
        end
        local slot = row:AddChildToHorizontalBox(widget)
        slot:SetSize({ SizeRule = 1, Value = weight })
        slot:SetVerticalAlignment(2)
        if i > 1 then slot:SetPadding(pad(gap, 0, 0, 0)) end
      end
      return row
    end

    local function make_toggle(on_click)
      local track = make_box(tree, scol(style, "InputFill"), scol(style, "InputOutline"), 15, 1, pad(4, 0), "BladeBots_Track_")
      pcall(function() track:SetVerticalAlignment(2) end)
      local thumb = make_box(tree, scol(style, "Text"), scol(style, "Text"), 11, 0, pad(0), "BladeBots_Thumb_")
      track:SetContent(make_sized(thumb, 22, 22))
      track:SetVisibility(0)
      local holder = make_sized(track, 52, 30)
      pcall(function() holder:SetVerticalAlignment(2) end)
      local b = {
        box = track, holder = holder, style = bs_secondary, cache = {},
        enabled = true, on_click = on_click, kind = "toggle",
      }
      buttons[#buttons + 1] = b
      return b
    end

    local function make_button(label, on_click, kind, height)
      local st = button_style(style, kind or 6)
      local fill = st.fill or scol(style, "InputFill")
      local hover = st.hover or scol(style, "AccentBright")
      local outline = st.outline or scol(style, "InputOutline")
      local box = make_box(tree, fill, outline, radius, 1, pad(10, 4), "BladeBots_Btn_")
      box:SetVisibility(0)
      local label_text = make_text(label, cap, st.text or scol(style, "Text"), "SemiBold", 1)
      box:SetContent(label_text)
      local b = {
        box = box, text = label_text,
        style = { fill = fill, hover = hover, outline = outline, text = st.text or scol(style, "Text") },
        cache = {}, enabled = true, on_click = on_click, kind = "button",
      }
      if height then b.holder = make_sized(box, nil, height) end
      buttons[#buttons + 1] = b
      return b
    end

    local function make_row_button(label, value, on_click)
      local fill, outline = scol(style, "InputFill"), scol(style, "InputOutline")
      local box = make_box(tree, fill, outline, radius, 1, pad(sm, 8), "BladeBots_Row_")
      box:SetVisibility(0)
      local line = new_widget("HorizontalBox", tree)
      local label_text = make_text(label, small, scol(style, "TextSubtle"), "Regular")
      local value_text = make_text(value, small, scol(style, "Text"), "SemiBold", 2)
      local lslot = line:AddChildToHorizontalBox(label_text)
      lslot:SetSize({ SizeRule = 1, Value = 1 })
      lslot:SetVerticalAlignment(2)
      local vslot = line:AddChildToHorizontalBox(value_text)
      vslot:SetVerticalAlignment(2)
      vslot:SetPadding(pad(ss, 0, 0, 0))
      box:SetContent(line)
      local b = {
        box = box, label_text = label_text, text = value_text,
        style = bs_secondary, base_fill = fill, cache = {}, enabled = true,
        on_click = on_click, kind = "row",
      }
      buttons[#buttons + 1] = b
      return b
    end

    local function make_chip(label, value, on_click)
      local fill = scol(style, "InputFill")
      local outline = scol(style, "InputOutline")
      local box = make_box(tree, fill, outline, chip_radius, 1, pad(8, 5), "BladeBots_Chip_")
      box:SetVisibility(0)
      local text = make_text(label, cap, scol(style, "TextSubtle"), "SemiBold", 1)
      box:SetContent(text)
      local b = {
        box = box, text = text, value = value, style = bs_secondary,
        base_fill = fill, base_outline = outline, cache = {},
        enabled = true, selected = false, on_click = on_click, kind = "chip",
      }
      buttons[#buttons + 1] = b
      return b
    end

    local function make_chip_row(options, on_select, fill_width)
      local row = new_widget("HorizontalBox", tree)
      local chips = {}
      for i, option in ipairs(options) do
        local chip = make_chip(option.label, option.value, function(h) on_select(h, option.value) end)
        local slot = row:AddChildToHorizontalBox(chip.box)
        slot:SetVerticalAlignment(2)
        if fill_width then slot:SetSize({ SizeRule = 1, Value = 1 }) end
        if i > 1 then slot:SetPadding(pad(sx, 0, 0, 0)) end
        chips[#chips + 1] = chip
      end
      return row, chips
    end

    local function make_setting_segment(label, options, on_select)
      local row = new_widget("HorizontalBox", tree)
      local label_text = make_text(label, small, scol(style, "TextSubtle"), "Regular")
      local lslot = row:AddChildToHorizontalBox(label_text)
      lslot:SetVerticalAlignment(2)
      lslot:SetPadding(pad(0, 0, sm, 0))
      local chips_row, chips = make_chip_row(options, on_select, true)
      local cslot = row:AddChildToHorizontalBox(chips_row)
      cslot:SetSize({ SizeRule = 1, Value = 1 })
      cslot:SetVerticalAlignment(2)
      return { box = row, chips = chips, label_text = label_text }
    end

    local function make_stat(label)
      local box = new_widget("VerticalBox", tree)
      local label_text = make_text(label, cap, scol(style, "TextMuted"), "SemiBold")
      local value_text = make_text("", body, scol(style, "Text"), "SemiBold")
      local sub_text = make_text("", cap, scol(style, "TextSubtle"), "Regular")
      local lslot = box:AddChildToVerticalBox(label_text)
      lslot:SetPadding(pad(0, 0, 0, 2))
      local vslot = box:AddChildToVerticalBox(value_text)
      local sslot = box:AddChildToVerticalBox(sub_text)
      sslot:SetPadding(pad(0, 1, 0, 0))
      return { box = box, label = label_text, value = value_text, sub = sub_text, cache = {} }
    end

    local function make_bay_cell(on_click)
      local fill = scol(style, "InputFill")
      local outline = scol(style, "InputOutline")
      local box = make_box(tree, fill, outline, chip_radius, 1, pad(2, 4), "BladeBots_Bay_")
      box:SetVisibility(0)
      local inner = new_widget("VerticalBox", tree)
      local number = make_text("", cap, scol(style, "TextSubtle"), "SemiBold", 1)
      local role = make_text("", body, scol(style, "Text"), "Bold", 1)
      local size_text = make_text("", cap, scol(style, "TextSubtle"), "Regular", 1)
      for _, t in ipairs({ number, role, size_text }) do
        local slot = inner:AddChildToVerticalBox(t)
        slot:SetHorizontalAlignment(2)
      end
      box:SetContent(inner)
      local b = {
        box = box, number = number, role = role, size = size_text,
        style = bs_secondary, base_fill = fill, base_outline = outline, cache = {},
        enabled = true, selected = false, on_click = on_click, kind = "bay",
      }
      buttons[#buttons + 1] = b
      return b
    end

    local role_opts = {}
    for _, r in ipairs(ROLE_ORDER) do
      role_opts[#role_opts + 1] = { value = r, label = role_label(r) }
    end
    local policy_opts = {
      { value = "auto", label = L("policy_auto_val") },
      { value = "default", label = L("policy_default_val") },
    }
    local size_opts = { { value = "S", label = "S" }, { value = "L", label = "L" } }
    local group_policy_opts = {}
    for _, mode in ipairs(GROUP_MODES) do
      group_policy_opts[#group_policy_opts + 1] = { value = mode, label = L(GROUP_MODE_VALUE_KEY[mode]) }
    end

    -- Header --------------------------------------------------------------------------------

    local header = new_widget("HorizontalBox", tree)
    local section_label = make_text(L("title"), cap, scol(style, "TextMuted"), "SemiBold")
    local hlabel_slot = header:AddChildToHorizontalBox(section_label)
    hlabel_slot:SetVerticalAlignment(2)

    local state_pill = make_box(tree, scol(style, "InputFill"), scol(style, "InputOutline"), chip_radius, 1, pad(8, 2), "BladeBots_State_")
    state_pill:SetVerticalAlignment(2)
    local state_text = make_text("", cap, scol(style, "TextMuted"), "SemiBold", 1)
    state_pill:SetContent(state_text)
    local state_slot = header:AddChildToHorizontalBox(state_pill)
    state_slot:SetVerticalAlignment(2)
    state_slot:SetPadding(pad(ss, 0, 0, 0))

    local hspacer = header:AddChildToHorizontalBox(make_spacer())
    hspacer:SetSize({ SizeRule = 1, Value = 1 })
    hspacer:SetVerticalAlignment(2)

    local reset_global = make_button(L("reset"), function(h)
      api.reset_hub(h)
      log_action(h, "using global defaults")
    end, 6)
    local reset_slot = header:AddChildToHorizontalBox(reset_global.box)
    reset_slot:SetVerticalAlignment(2)
    add_v(header, ss)

    -- Main switch and metrics ----------------------------------------------------------------

    local control_card = make_box(tree, inset_panel.fill, inset_panel.outline, radius, inset_panel.width, pad(sm, sm), "BladeBots_Control_")
    local control_col = new_widget("VerticalBox", tree)
    control_card:SetContent(control_col)
    local function cc_add(child, bottom)
      local slot = control_col:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end

    local control_row = new_widget("HorizontalBox", tree)
    local title_col = new_widget("VerticalBox", tree)
    local control_title = make_text(L("control_title"), body, scol(style, "Text"), "SemiBold")
    local control_desc = make_text(L("control_desc"), cap, scol(style, "TextSubtle"), "Regular")
    title_col:AddChildToVerticalBox(control_title)
    local desc_slot = title_col:AddChildToVerticalBox(control_desc)
    desc_slot:SetPadding(pad(0, 2, 0, 0))
    local tc_slot = control_row:AddChildToHorizontalBox(title_col)
    tc_slot:SetSize({ SizeRule = 1, Value = 1 })
    tc_slot:SetVerticalAlignment(2)

    local toggle = make_toggle(function(h)
      local hc = api.get_hub(h)
      api.set_hub(h, "enabled", not hc.enabled)
      log_action(h, hc.enabled and "disabled" or "enabled")
    end)
    local tg_slot = control_row:AddChildToHorizontalBox(toggle.holder)
    tg_slot:SetVerticalAlignment(2)
    tg_slot:SetPadding(pad(ss, 0, 0, 0))
    cc_add(control_row, ss)

    local stats = {
      spares = make_stat(L("stat_spares")),
      empty = make_stat(L("stat_empty")),
      task = make_stat(L("stat_task")),
    }
    cc_add(make_row({ stats.spares.box, stats.empty.box, stats.task.box }), ss)

    local warn_box = make_box(tree, scol(style, "InputFill"), scol(style, "Warning"), radius, 1, pad(ss, 4), "BladeBots_Warn_")
    local warn = make_text("", cap, scol(style, "Warning"), "SemiBold")
    warn_box:SetContent(warn)
    warn_box:SetVisibility(1)
    cc_add(warn_box, 0)
    add_v(control_card, sm)

    -- Hub defaults --------------------------------------------------------------------------

    add_v(make_text(L("defaults_title"), cap, scol(style, "TextMuted"), "SemiBold"), sx)

    local policy_seg = make_setting_segment(L("policy_label"), policy_opts, function(h, value)
      local hc = api.get_hub(h)
      if hc.policy == value then return end
      api.set_hub(h, "policy", value)
      log_action(h, "policy -> " .. value)
    end)
    add_v(policy_seg.box, sx)

    local role_seg = make_setting_segment(L("hub_role_label"), role_opts, function(h, value)
      local hc = api.get_hub(h)
      if hc.default_role == value then return end
      api.set_hub(h, "default_role", value)
      log_action(h, "default role -> " .. value)
    end)
    add_v(role_seg.box, sx)

    local size_seg = make_setting_segment(L("hub_size_label"), size_opts, function(h, value)
      local hc = api.get_hub(h)
      if hc.default_size == value then return end
      api.set_hub(h, "default_size", value)
      log_action(h, "default size -> " .. value)
    end)
    add_v(size_seg.box, sm)

    -- Group policies ------------------------------------------------------------------------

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
    local function selected_mix_slot(g)
      local idx = math.max(1, math.min(8, tonumber(ui.mix_idx) or 1))
      local e = type(g.layout) == "table" and g.layout[idx] or nil
      return idx, (e and e.role) or g.default_role, (e and e.size) or g.default_size
    end

    local group_wrap = new_widget("VerticalBox", tree)
    local function gw_add(child, bottom)
      local slot = group_wrap:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end

    local group_header_row = new_widget("HorizontalBox", tree)
    local group_header = make_text(L("group_title_short"), cap, scol(style, "TextMuted"), "SemiBold")
    local gh_slot = group_header_row:AddChildToHorizontalBox(group_header)
    gh_slot:SetSize({ SizeRule = 1, Value = 1 })
    gh_slot:SetVerticalAlignment(2)
    local group_reset = make_button(L("group_reset"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      api.reset_group(gid)
      log_action(h, group_scope_label(gid) .. " reset")
    end, 6)
    local gr_slot = group_header_row:AddChildToHorizontalBox(group_reset.box)
    gr_slot:SetVerticalAlignment(2)
    gw_add(group_header_row, sx)

    local group_select = make_row_button(L("group_label"), "", function(h)
      local gi = api.group_info(h) or {}
      if #gi > 1 then
        ui.group_idx = (ui.group_idx % #gi) + 1
        log_action(h, "selected " .. group_scope_label(group_id_for(h)))
      end
    end)
    gw_add(group_select.box, sx)

    local group_policy = make_row_button(L("group_policy_label"), "", function(h)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      local idx = 1
      for i, mode in ipairs(GROUP_MODES) do
        if mode == g.mode then idx = i; break end
      end
      local next_mode = GROUP_MODES[(idx % #GROUP_MODES) + 1]
      api.set_group(gid, "mode", next_mode, h)
      log_action(h, group_scope_label(gid) .. " policy -> " .. next_mode)
    end)
    gw_add(group_policy.box, sx)

    local group_auto_text = make_text("", cap, scol(style, "TextSubtle"), "Regular")

    local group_advanced = new_widget("VerticalBox", tree)
    local function ga_add(child, bottom)
      local slot = group_advanced:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end

    local group_role_seg = make_setting_segment(L("group_role_label"), role_opts, function(h, value)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode == "auto" then return end
      api.set_group(gid, "default_role", value, h)
      log_action(h, group_scope_label(gid) .. " default role -> " .. value)
    end)
    ga_add(group_role_seg.box, sx)

    local group_size_seg = make_setting_segment(L("group_size_label"), size_opts, function(h, value)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode == "auto" then return end
      api.set_group(gid, "default_size", value, h)
      log_action(h, group_scope_label(gid) .. " default size -> " .. value)
    end)
    ga_add(group_size_seg.box, ss)

    -- Mixed layout: eight bay cells, then the editor for the selected bay --------------------

    local mix_block = new_widget("VerticalBox", tree)
    local function mb_add(child, bottom)
      local slot = mix_block:AddChildToVerticalBox(child)
      if bottom then slot:SetPadding(pad(0, 0, 0, bottom)) end
      return slot
    end

    local mix_cells = {}
    for i = 1, 8 do
      mix_cells[i] = make_bay_cell(function(h) ui.mix_idx = i end)
    end
    mb_add(make_row(mix_cells, sx), ss)

    local mix_summary = make_text("", cap, scol(style, "TextSubtle"), "Regular")
    local mix_reset = make_button(L("mix_reset"), function(h)
      local gid = group_id_for(h)
      if not gid then return end
      api.reset_group_mix(gid, h)
      log_action(h, group_scope_label(gid) .. " mix reset")
    end, 6)
    local summary_row = new_widget("HorizontalBox", tree)
    local sum_slot = summary_row:AddChildToHorizontalBox(mix_summary)
    sum_slot:SetSize({ SizeRule = 1, Value = 1 })
    sum_slot:SetVerticalAlignment(2)
    local mr_slot = summary_row:AddChildToHorizontalBox(mix_reset.box)
    mr_slot:SetVerticalAlignment(2)
    mr_slot:SetPadding(pad(ss, 0, 0, 0))
    mb_add(summary_row, ss)

    local mix_selected = make_text("", cap, scol(style, "AccentBright"), "SemiBold")
    local mix_size_label = make_text(L("mix_size_label"), cap, scol(style, "TextMuted"), "SemiBold")
    local mix_size_row, mix_size_chips = make_chip_row(size_opts, function(h, value)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode ~= "mixed" then return end
      local idx = selected_mix_slot(g)
      api.set_group_mix_slot(gid, idx, "size", value, h)
      log_action(h, group_scope_label(gid) .. " mix slot " .. idx .. " size -> " .. value)
    end, false)
    local mix_size_seg = { chips = mix_size_chips }

    local selected_row = new_widget("HorizontalBox", tree)
    local sel_slot = selected_row:AddChildToHorizontalBox(mix_selected)
    sel_slot:SetSize({ SizeRule = 1, Value = 1 })
    sel_slot:SetVerticalAlignment(2)
    local msl_slot = selected_row:AddChildToHorizontalBox(mix_size_label)
    msl_slot:SetVerticalAlignment(2)
    msl_slot:SetPadding(pad(ss, 0, 0, 0))
    local msr_slot = selected_row:AddChildToHorizontalBox(mix_size_row)
    msr_slot:SetVerticalAlignment(2)
    msr_slot:SetPadding(pad(sx, 0, 0, 0))
    mb_add(selected_row, sx)

    local mix_role_seg = make_setting_segment(L("mix_role_label"), role_opts, function(h, value)
      local gid = group_id_for(h)
      if not gid then return end
      local g = api.get_group(gid, h)
      if g.mode ~= "mixed" then return end
      local idx = selected_mix_slot(g)
      api.set_group_mix_slot(gid, idx, "role", value, h)
      log_action(h, group_scope_label(gid) .. " mix slot " .. idx .. " role -> " .. value)
    end)
    mb_add(mix_role_seg.box, 0)

    mix_block:SetVisibility(1)
    ga_add(mix_block, 0)

    group_advanced:SetVisibility(1)
    gw_add(group_auto_text, 0)
    gw_add(group_advanced, 0)
    add_v(group_wrap, 0)

    root:SetContent(col)

    local W = {
      root = root, title = section_label, state_pill = state_pill, state_text = state_text,
      reset_global = reset_global,
      control_title = control_title, control_desc = control_desc, toggle = toggle,
      stats = stats, warn = warn, warn_box = warn_box,
      policy_seg = policy_seg, role_seg = role_seg, size_seg = size_seg,
      group_wrap = group_wrap,
      group_header = group_header, group_reset = group_reset,
      group_select = group_select, group_policy = group_policy,
      group_auto_text = group_auto_text, group_advanced = group_advanced,
      group_role_seg = group_role_seg, group_size_seg = group_size_seg,
      mix_block = mix_block, mix_cells = mix_cells,
      mix_summary = mix_summary, mix_reset = mix_reset, mix_selected = mix_selected,
      mix_size_seg = mix_size_seg, mix_role_seg = mix_role_seg,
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
    local function role_name(role) return L(ROLE_LABEL_KEY[role] or "role_compute") end
    local function role_short(role) return L(ROLE_SHORT_KEY[role] or "role_short_compute") end
    local function role_tint(role) return scol(style, ROLE_COLOR_KEY[role] or "Text") end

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
    local spares = tonumber(st.spares) or 0
    local shelf_spares = tonumber(st.shelf_spares) or 0
    local empty_bays = tonumber(st.empty_bays) or 0
    local task_on = st.task_on == true
    local enabled = hc.enabled == true

    -- Header state pill.
    set_text(W.state_text, W.cache, "state", enabled and L("state_on") or L("state_off"))
    set_color(W.state_text, W.cache, "state_color", enabled and scol(style, "Success") or scol(style, "TextMuted"))
    set_outline(W.state_pill, W.cache, "state_outline", enabled and scol(style, "Success") or scol(style, "InputOutline"), 1)

    -- Metrics inside the switch card.
    set_text(W.stats.spares.value, W.stats.spares.cache, "v", tostring(spares + shelf_spares))
    set_text(W.stats.spares.sub, W.stats.spares.cache, "v", string.format(L("stat_spares_sub"), spares, shelf_spares))
    set_text(W.stats.empty.value, W.stats.empty.cache, "v", tostring(empty_bays))
    set_text(W.stats.empty.sub, W.stats.empty.cache, "v", L("stat_empty_sub"))
    set_text(W.stats.task.value, W.stats.task.cache, "v", task_on and L("on") or L("off"))
    set_text(W.stats.task.sub, W.stats.task.cache, "v", L("stat_task_sub"))
    set_color(W.stats.task.value, W.stats.task.cache, "c", task_on and scol(style, "Success") or scol(style, "Warning"))
    set_color(W.stats.task.sub, W.stats.task.cache, "c", scol(style, "TextSubtle"))

    local warn_text = ""
    if glob.enabled == false then
      warn_text = L("global_off")
    elseif not task_on then
      warn_text = L("task_off")
    end
    set_text(W.warn, W.cache, "warn_text", warn_text)
    set_visible(W.warn_box, W.cache, "warn_visible", warn_text ~= "")

    local has_overrides = hc.has_role or hc.has_size or hc.has_policy or hc.has_enabled
    refresh_toggle(W.toggle, enabled, true, style)
    refresh_button(W, W.reset_global, L("reset"), has_overrides, style, has_overrides)
    refresh_segment(W.policy_seg, hc.policy == "default" and "default" or "auto", true, style)
    refresh_segment(W.role_seg, hc.default_role, true, style)
    refresh_segment(W.size_seg, hc.default_size, true, style)

    local groups = ui.groups or {}
    local has_groups = #groups > 0 and valid(W.group_wrap)
    set_visible(W.group_wrap, W.cache, "group_wrap", has_groups)
    if not has_groups then
      refresh_button(W, W.group_reset, L("group_reset"), false, style, false)
      return
    end

    if ui.group_idx < 1 or ui.group_idx > #groups then ui.group_idx = 1 end
    local item = groups[ui.group_idx]
    local gid = item.id
    local g = api.get_group(gid, hub)
    if g.mode ~= "auto" and (not g.has_role or not g.has_size or (g.mode == "mixed" and not g.has_layout))
      and api.ensure_group_defaults then
      pcall(api.ensure_group_defaults, gid, hub)
      g = api.get_group(gid, hub)
    end

    local gletter = group_letter(gid)
    local gsel
    if gletter then
      gsel = string.format(L("group_selector_value"), gletter, tonumber(item.count) or 0)
    else
      gsel = string.format(L("group_selector_unassigned"), tonumber(item.count) or 0)
    end
    local can_cycle_group = #groups > 1
    local function arrows(value)
      return "‹ " .. value .. " ›"
    end
    refresh_row(W.group_select, L("group_label"),
      can_cycle_group and arrows(gsel) or gsel, can_cycle_group, style, false)
    refresh_row(W.group_policy, L("group_policy_label"),
      arrows(L(GROUP_MODE_VALUE_KEY[g.mode] or "group_mode_auto_val")), true, style)

    local auto = g.mode == "auto"
    set_text(W.group_auto_text, W.cache, "group_auto",
      string.format(L("group_uses_hub"), role_name(g.default_role), g.default_size))
    set_visible(W.group_auto_text, W.cache, "group_auto_visible", auto, 3)
    set_visible(W.group_advanced, W.cache, "group_advanced", not auto)

    local has_go = g.has_mode or g.has_role or g.has_size or g.has_layout
    refresh_button(W, W.group_reset, L("group_reset"), has_go, style, has_go)

    local mix_visible = false
    if not auto then
      local inherited = " " .. L("inherited")
      set_text(W.group_role_seg.label_text, W.cache, "group_role_label",
        L("group_role_label") .. ((not g.has_role) and inherited or ""))
      set_text(W.group_size_seg.label_text, W.cache, "group_size_label",
        L("group_size_label") .. ((not g.has_size) and inherited or ""))
      refresh_segment(W.group_role_seg, g.default_role, true, style)
      refresh_segment(W.group_size_seg, g.default_size, true, style)

      local mixed = g.mode == "mixed"
      mix_visible = mixed
      if mixed then
        if ui.mix_idx < 1 or ui.mix_idx > 8 then ui.mix_idx = 1 end
        local slot = type(g.layout) == "table" and g.layout[ui.mix_idx] or nil
        if not slot then slot = { role = g.default_role, size = g.default_size } end
        refresh_button(W, W.mix_reset, L("mix_reset"), g.has_layout, style, g.has_layout)
        refresh_segment(W.mix_role_seg, slot.role, true, style)
        refresh_segment(W.mix_size_seg, slot.size, true, style)
        set_text(W.mix_selected, W.cache, "mix_selected",
          string.format(L("mix_selected"), ui.mix_idx, role_name(slot.role), slot.size))
        for i = 1, 8 do
          local e = (type(g.layout) == "table" and g.layout[i]) or { role = g.default_role, size = g.default_size }
          local cell = W.mix_cells[i]
          if cell then
            refresh_bay(cell, i, role_short(e.role), e.size, i == ui.mix_idx, true, style, role_tint(e.role))
          end
        end
        local order, counts = {}, {}
        for i = 1, 8 do
          local e = (type(g.layout) == "table" and g.layout[i]) or { role = g.default_role, size = g.default_size }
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
          parts[#parts + 1] = string.format("%d× %s %s", c.count, role_name(c.role), c.size)
        end
        set_text(W.mix_summary, W.cache, "mix_summary", string.format(L("mix_summary"), table.concat(parts, ", ")))
      end
    end
    set_visible(W.mix_block, W.cache, "mix_block", mix_visible)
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
