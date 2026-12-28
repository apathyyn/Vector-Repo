local DEFAULTS = {
	item_esp              = true,
	vehicle_esp           = false,
	garages_esp           = false,
	candycanes_esp        = true,
	garage_pot_esp        = false,
	plug_pot_esp          = false,
	pot_timer_esp         = false,
	backpack_esp          = true,
	backpack_radius       = 150,
	gun_esp               = true,
	gun_esp_radius        = 150,
	gun_esp_notify        = true,
	teammate_esp          = true,
	teammate_hp_alert     = true,
	teammate_hp_threshold = 30,
	teammate_names        = "rayanthebooss,cello2woken,poppoolthe1",
	teammate_dist         = 2000,
	esp_size              = 13,
	esp_dist              = 500,
	candy_dist            = 5000,
	esp_color             = { 1, 1, 1, 1 },
	pot_color             = { 1, 1, 1, 1 },
}

local TOOL_REFRESH_MS            = 500
local VEHICLE_REFRESH_MS         = 1000
local GARAGES_REFRESH_MS         = 2000
local CANDYCANE_REFRESH_MS       = 1000
local POT_REFRESH_MS             = 2000
local COOKING_CHECK_MS           = 250

local TOOL_POSITION_CYCLE        = 12
local VEHICLE_POSITION_CYCLE     = 6
local CANDYCANE_POSITION_CYCLE   = 8
local POT_POSITION_CYCLE         = 12

local SCREEN_SIZE_REFRESH        = 30
local COLOR_REFRESH              = 15
local MENU_CACHE_REFRESH         = 5

local BACKPACK_REFRESH           = 0.25
local BACKPACK_LEFT_MARGIN       = 10
local WINDOW_MARGIN_H            = 120

local GUN_CACHE_REFRESH          = 0.25
local GUN_ESP_WINDOW_GAP         = 8
local GUN_ESP_NOTIFY_COOLDOWN    = 5

local TEAMMATE_HP_ALERT_COOLDOWN = 8

local DURATION_PLUG              = 120
local DURATION_POT               = 120
local DURATION_LARGE_POT         = 180

local SIZE_NORMAL_X, SIZE_NORMAL_Y, SIZE_NORMAL_Z = 0.302, 1.0, 1.3
local SIZE_LARGE_X,  SIZE_LARGE_Y,  SIZE_LARGE_Z  = 0.302, 1.4, 1.82
local SIZE_TOL                   = 0.05

local COOKING_TRANS_MAX          = 0.5
local NOT_COOKING_TRANS_MIN      = 0.9
local NOT_COOKING_DEBOUNCE       = 4
local COOKING_GRAY_BASE          = 218
local COOKING_GRAY_TOL           = 5

local LABEL_OFFSET               = 10
local TAKEOUT_COLOR              = { 1, 0, 0, 1 }
local CANE_RED                   = { 1.0, 0.1, 0.1, 1 }
local CANE_WHITE                 = { 1.0, 1.0, 1.0, 1 }
local CANE_FAR_SQ                = 500 * 500

local TEAMMATE_OUTLINE           = { 0, 0, 0, 1 }
local TEAMMATE_DOT_RADIUS        = 3
local TEAMMATE_DOT_OFFSET_Y      = 18
local TEAMMATE_LABEL_GAP         = 6

local HEALTH_COLOR_STEPS         = 32

local POT_TIMER_MARGIN           = 10
local POT_TIMER_EST_W            = 240

local GUN_ATTACHMENT_PREFIX      = "Attachment_"
local GUN_ATTACHMENT_IGNORE      = { "_Switch_On", "_Switch_Off", "_Casing", "_Bullet" }
local GUN_ATTACHMENT_ALERT       = "Attachment_Switch_Switch"
local ALERT_MARKER               = "[!]"

local EMPTY_TABLE                = {}

local health_color_ramp = {}
for i = 0, HEALTH_COLOR_STEPS do
	local ratio = i / HEALTH_COLOR_STEPS
	local r, g
	if ratio >= 0.5 then
		local t = (ratio - 0.5) * 2
		r = 1 - t * 0.8
		g = 1.0
	else
		local t = ratio * 2
		r = 1.0
		g = 0.2 + t * 0.8
	end
	health_color_ramp[i] = { r, g, 0.2, 1 }
end

local function health_color(ratio)
	local idx = math.floor(ratio * HEALTH_COLOR_STEPS + 0.5)
	if idx < 0 then idx = 0 elseif idx > HEALTH_COLOR_STEPS then idx = HEALTH_COLOR_STEPS end
	return health_color_ramp[idx]
end

local ws = game.Workspace

local rebuild_garages, rebuild_garage_pots, prune_pot_states

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function safe_name(obj)
	if not obj then return "?" end
	local ok, name = pcall(function() return obj.Name end)
	return (ok and name) or "?"
end

local function ends_with(str, suffix)
	return #str >= #suffix and str:sub(-#suffix) == suffix
end

local function get_path(root, segments)
	local node = root
	for i = 1, #segments do
		if not utility.IsValid(node) then return nil end
		node = node:FindFirstChild(segments[i])
		if not node then return nil end
	end
	return node
end

local function find_position_part(obj)
	if not obj then return nil end
	if obj:IsA("BasePart") then return obj end
	local handle = obj:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then return handle end
	for _, d in ipairs(obj:GetDescendants()) do
		if d:IsA("BasePart") then return d end
	end
	return nil
end

local function new_entry(obj, part, label, parent)
	return {
		obj             = obj,
		part            = part,
		label           = label,
		pos             = part.Position,
		expected_parent = parent,
		text_w          = 0,
		text_h          = 0,
	}
end

local function _get_transparency(inst) return inst.Transparency end
local function _get_color(inst)        return inst.Color        end
local function _get_vertex_color(inst) return inst.VertexColor  end
local function _get_size(inst)         return inst.Size         end
local function _get_scale(inst)        return inst.Scale        end
local function _get_address(inst)      return inst.Address      end

local function garage_has_proximity_prompt(obj)
	if not obj then return false end
	local door = get_path(obj, { "Model", "Garagedoor" })
	if not door then return false end
	return door:FindFirstChild("ProximityPrompt") ~= nil
end

local function resolve_garage_part(obj)
	if not obj then return nil end
	local place = obj:FindFirstChild("PlacePart")
	if place then
		local part = find_position_part(place)
		if part then return part end
	end
	local mdl = obj:FindFirstChild("Model")
	if mdl then
		local part = find_position_part(mdl)
		if part then return part end
	end
	return find_position_part(obj)
end

local function scan_buildings()
	local names   = {}
	local entries = {}
	local folder  = get_path(ws, { "Map", "Map", "Buildings" })
	if folder then
		for _, obj in ipairs(folder:GetChildren()) do
			local place = obj:FindFirstChild("PlacePart")
			if place then
				names[#names + 1] = obj.Name
				local part = find_position_part(place)
				if part then
					entries[#entries + 1] = new_entry(obj, part, obj.Name, folder)
				end
			end
		end
	end
	return names, entries
end

local function scan_garages()
	local names   = {}
	local entries = {}
	local folder  = get_path(ws, { "Map", "Map", "Garages" })
	if folder then
		for _, obj in ipairs(folder:GetChildren()) do
			if garage_has_proximity_prompt(obj) then
				local part = resolve_garage_part(obj)
				if part then
					names[#names + 1] = obj.Name
					entries[#entries + 1] = new_entry(obj, part, obj.Name, folder)
				end
			end
		end
	end
	return names, entries
end

local function extract_number(name)
	if type(name) ~= "string" then return nil end
	local num = name:match("Building%s*(%d+)")
	if num then return tonumber(num) end
	num = name:match("Garage%s*(%d+)")
	if num then return tonumber(num) end
	num = name:match("(%d+)")
	if num then return tonumber(num) end
	return nil
end

local function build_garage_dropdown()
	local entries   = {}
	local seen_keys = {}

	local building_scan_names = scan_buildings()
	for _, name in ipairs(building_scan_names) do
		local num = extract_number(name)
		if num then
			local key = "B:" .. name
			if not seen_keys[key] then
				seen_keys[key] = true
				entries[#entries + 1] = {
					display = "Garage " .. num,
					source  = "Buildings",
					name    = name,
					number  = num,
				}
			end
		end
	end

	for i = 201, 250 do
		local bname = "Building" .. i
		local key   = "B:" .. bname
		if not seen_keys[key] then
			seen_keys[key] = true
			entries[#entries + 1] = {
				display = "Garage " .. i,
				source  = "Buildings",
				name    = bname,
				number  = i,
			}
		end
	end

	local garage_scan_names = scan_garages()
	for _, name in ipairs(garage_scan_names) do
		local num = extract_number(name)
		if num then
			local key = "G:" .. name
			if not seen_keys[key] then
				seen_keys[key] = true
				entries[#entries + 1] = {
					display = "Garage " .. num,
					source  = "Garages",
					name    = name,
					number  = num,
				}
			end
		end
	end

	table.sort(entries, function(a, b)
		if a.number ~= b.number then return a.number < b.number end
		if a.source ~= b.source then return a.source < b.source end
		return a.name < b.name
	end)

	local counts = {}
	for _, e in ipairs(entries) do
		counts[e.display] = (counts[e.display] or 0) + 1
	end
	for _, e in ipairs(entries) do
		if counts[e.display] > 1 then
			local tag = e.source == "Buildings" and "B" or "G"
			e.display = e.display .. " [" .. tag .. "]"
		end
	end

	local names = {}
	for i, e in ipairs(entries) do
		names[i] = e.display
	end

	return names, entries
end

local garage_dropdown_names, garage_dropdown_entries = build_garage_dropdown()

menu.AddTab("Visuals", "V")

menu.AddGroup("Visuals", "World")
menu.AddCheckbox("Visuals", "World", "item_esp",       "Item ESP",        DEFAULTS.item_esp)
menu.AddCheckbox("Visuals", "World", "vehicle_esp",    "Vehicle ESP",     DEFAULTS.vehicle_esp)
menu.AddCheckbox("Visuals", "World", "garages_esp",    "Garages ESP",     DEFAULTS.garages_esp)
menu.AddCheckbox("Visuals", "World", "candycanes_esp", "Candy Canes ESP", DEFAULTS.candycanes_esp)
menu.AddSliderInt("Visuals", "World", "candy_dist", "Candy distance",
	50, 10000, DEFAULTS.candy_dist, "%d studs", { parent = "candycanes_esp" })
menu.AddSliderInt("Visuals", "World", "esp_dist", "Max distance",
	50, 2000, DEFAULTS.esp_dist, "%d studs")

menu.AddGroup("Visuals", "Pots")
menu.AddCheckbox("Visuals", "Pots", "garage_pot_esp", "Garage Pots ESP", DEFAULTS.garage_pot_esp)
menu.AddCombo("Visuals", "Pots", "garage_building", "Garage",
	garage_dropdown_names, 0, { parent = "garage_pot_esp" })
menu.AddButton("Visuals", "Pots", "rescan_garages", "Rescan garages", function()
	local old_idx    = menu.Get("garage_building") or 0
	local old_entry  = garage_dropdown_entries[old_idx + 1]
	local old_count  = #garage_dropdown_entries

	local new_names, new_entries = build_garage_dropdown()
	garage_dropdown_names   = new_names
	garage_dropdown_entries = new_entries

	local new_idx = 0
	if old_entry then
		for i, e in ipairs(new_entries) do
			if e.number == old_entry.number and e.source == old_entry.source then
				new_idx = i - 1
				break
			end
		end
	end
	menu.Set("garage_building", new_idx)

	if rebuild_garages then rebuild_garages() end
	if rebuild_garage_pots then rebuild_garage_pots() end
	if prune_pot_states then prune_pot_states() end

	notify.Success("Garage list refreshed",
		string.format("%d \xE2\x86\x92 %d entries", old_count, #new_entries))
end)
menu.AddCheckbox("Visuals", "Pots", "plug_pot_esp",  "Plug Pots ESP", DEFAULTS.plug_pot_esp)
menu.AddCheckbox("Visuals", "Pots", "pot_timer_esp", "Pot Timers UI", DEFAULTS.pot_timer_esp)

menu.AddGroup("Visuals", "Players")
menu.AddCheckbox("Visuals", "Players", "backpack_esp", "Backpack ESP", DEFAULTS.backpack_esp)
menu.AddSliderInt("Visuals", "Players", "backpack_radius", "Backpack FOV",
	20, 300, DEFAULTS.backpack_radius, "%d px", { parent = "backpack_esp" })
menu.AddCheckbox("Visuals", "Players", "gun_esp", "Gun ESP", DEFAULTS.gun_esp)
menu.AddSliderInt("Visuals", "Players", "gun_esp_radius", "Gun FOV",
	20, 300, DEFAULTS.gun_esp_radius, "%d px", { parent = "gun_esp" })
menu.AddCheckbox("Visuals", "Players", "gun_esp_notify", "Alert on Switch",
	DEFAULTS.gun_esp_notify, { parent = "gun_esp" })

menu.AddGroup("Visuals", "Teammates")
menu.AddCheckbox("Visuals", "Teammates", "teammate_esp", "Teammate ESP", DEFAULTS.teammate_esp)
menu.AddSliderInt("Visuals", "Teammates", "teammate_dist", "Distance",
	50, 10000, DEFAULTS.teammate_dist, "%d studs", { parent = "teammate_esp" })
menu.AddCheckbox("Visuals", "Teammates", "teammate_hp_alert", "Low HP Alert",
	DEFAULTS.teammate_hp_alert)
menu.AddSliderInt("Visuals", "Teammates", "teammate_hp_threshold", "Alert threshold",
	5, 100, DEFAULTS.teammate_hp_threshold, "%d%%", { parent = "teammate_hp_alert" })
menu.AddInput("Visuals", "Teammates", "teammate_names", "Names (comma-sep)",
	DEFAULTS.teammate_names)

local function refresh_teammate_names_visibility()
	local on = menu.Get("teammate_esp") or menu.Get("teammate_hp_alert")
	menu.SetVisible("teammate_names", on)
end

refresh_teammate_names_visibility()
menu.SetCallback("teammate_esp", refresh_teammate_names_visibility)
menu.SetCallback("teammate_hp_alert", refresh_teammate_names_visibility)

menu.AddGroup("Visuals", "Style")
menu.AddSliderInt("Visuals", "Style", "esp_size", "Font size",
	8, 48, DEFAULTS.esp_size, "%d")
menu.AddColorpicker("Visuals", "Style", "esp_color", "ESP Color", DEFAULTS.esp_color)
menu.AddColorpicker("Visuals", "Style", "pot_color", "Pot Color", DEFAULTS.pot_color)

local tools       = {}
local vehicles    = {}
local garages     = {}
local candycanes  = {}
local garage_pots = {}
local plug_pots   = {}

local tool_rr       = 1
local veh_rr        = 1
local candy_rr      = 1
local garage_pot_rr = 1
local plug_pot_rr   = 1

local frame_count              = 0
local screen_w, screen_h       = 0, 0
local screen_refresh_frame     = -1000
local cached_color             = DEFAULTS.esp_color
local color_refresh_frame      = -1000
local cached_pot_color         = DEFAULTS.pot_color
local pot_color_refresh_frame  = -1000

local cached_fov               = -1
local cached_frustum_sw        = 0
local cached_frustum_sh        = 0
local cached_cos_sq            = 0

local menu_cache = {
	item_esp              = DEFAULTS.item_esp,
	vehicle_esp           = DEFAULTS.vehicle_esp,
	garages_esp           = DEFAULTS.garages_esp,
	candycanes_esp        = DEFAULTS.candycanes_esp,
	garage_pot_esp        = DEFAULTS.garage_pot_esp,
	plug_pot_esp          = DEFAULTS.plug_pot_esp,
	backpack_esp          = DEFAULTS.backpack_esp,
	backpack_radius       = DEFAULTS.backpack_radius,
	gun_esp               = DEFAULTS.gun_esp,
	gun_esp_radius        = DEFAULTS.gun_esp_radius,
	gun_esp_notify        = DEFAULTS.gun_esp_notify,
	pot_timer_esp         = DEFAULTS.pot_timer_esp,
	teammate_esp          = DEFAULTS.teammate_esp,
	teammate_hp_alert     = DEFAULTS.teammate_hp_alert,
	teammate_hp_threshold = DEFAULTS.teammate_hp_threshold,
	teammate_names        = DEFAULTS.teammate_names,
	teammate_dist         = DEFAULTS.teammate_dist,
	esp_size              = DEFAULTS.esp_size,
	esp_dist              = DEFAULTS.esp_dist,
	candy_dist            = DEFAULTS.candy_dist,
}
local menu_refresh_frame = -1000

local backpack_cache  = { userid = nil, items = {}, time = 0 }
local gun_cache       = { tool = nil, name = nil, attachments = EMPTY_TABLE, has_alert = false, time = 0 }
local pot_states      = {}

local pot_ui_w        = POT_TIMER_EST_W
local pot_ui_measured = false

local cane_label_cache = {}

local teammate_set          = {}
local teammate_input_last   = nil
local teammate_hp_alerted   = {}
local teammate_label_cache  = {}

local last_backpack_window_bottom = -1
local gun_alert_notified          = {}

local function refresh_menu_cache()
	if frame_count - menu_refresh_frame < MENU_CACHE_REFRESH then return end
	menu_refresh_frame = frame_count
	menu_cache.item_esp              = menu.Get("item_esp")
	menu_cache.vehicle_esp           = menu.Get("vehicle_esp")
	menu_cache.garages_esp           = menu.Get("garages_esp")
	menu_cache.candycanes_esp        = menu.Get("candycanes_esp")
	menu_cache.garage_pot_esp        = menu.Get("garage_pot_esp")
	menu_cache.plug_pot_esp          = menu.Get("plug_pot_esp")
	menu_cache.backpack_esp          = menu.Get("backpack_esp")
	menu_cache.backpack_radius       = menu.Get("backpack_radius")
	menu_cache.gun_esp               = menu.Get("gun_esp")
	menu_cache.gun_esp_radius        = menu.Get("gun_esp_radius")
	menu_cache.gun_esp_notify        = menu.Get("gun_esp_notify")
	menu_cache.pot_timer_esp         = menu.Get("pot_timer_esp")
	menu_cache.teammate_esp          = menu.Get("teammate_esp")
	menu_cache.teammate_hp_alert     = menu.Get("teammate_hp_alert")
	menu_cache.teammate_hp_threshold = menu.Get("teammate_hp_threshold")
	menu_cache.teammate_names        = menu.Get("teammate_names")
	menu_cache.teammate_dist         = menu.Get("teammate_dist")
	menu_cache.esp_size              = menu.Get("esp_size")
	menu_cache.esp_dist              = menu.Get("esp_dist")
	menu_cache.candy_dist            = menu.Get("candy_dist")
end

local function refresh_teammate_set()
	local raw = menu_cache.teammate_names or ""
	if raw == teammate_input_last then return end
	teammate_input_last = raw

	teammate_set = {}
	for entry in raw:gmatch("[^,]+") do
		entry = entry:match("^%s*(.-)%s*$")
		if entry ~= "" then
			teammate_set[entry:lower()] = true
		end
	end
	teammate_hp_alerted  = {}
	teammate_label_cache = {}
end

local function pot_state_key(inside)
	if not utility.IsValid(inside) then return nil end
	local ok, addr = pcall(_get_address, inside)
	if ok and addr and addr ~= 0 then return addr end
	return inside
end

local function ensure_state(key)
	if key == nil then return nil end
	local s = pot_states[key]
	if not s then
		s = { cooking = false, start = 0, not_cooking_count = 0, hidden = false }
		pot_states[key] = s
	end
	return s
end

prune_pot_states = function()
	local valid = {}
	for i = 1, #garage_pots do
		local k = garage_pots[i].state_key
		if k then valid[k] = true end
	end
	for i = 1, #plug_pots do
		local k = plug_pots[i].state_key
		if k then valid[k] = true end
	end
	for k in pairs(pot_states) do
		if not valid[k] then pot_states[k] = nil end
	end
end

local function new_pot_entry(pot, inside, label, parent, duration)
	local part = find_position_part(pot)
	if not part then return nil end
	local e = new_entry(pot, part, label, parent)
	e.inside    = inside
	e.duration  = duration
	e.state_key = pot_state_key(inside)
	return e
end

local function read_size(part)
	if not utility.IsValid(part) then return nil end
	local x, y, z
	local ok, s = pcall(_get_size, part)
	if ok and s then
		x, y, z = s.X, s.Y, s.Z
		if x == nil then x, y, z = s.x, s.y, s.z end
	end
	if not x then
		local ok2, s2 = pcall(_get_scale, part)
		if ok2 and s2 then
			x, y, z = s2.X, s2.Y, s2.Z
			if x == nil then x, y, z = s2.x, s2.y, s2.z end
		end
	end
	return x, y, z
end

local function classify_garage_pot(inside)
	local x, y, z = read_size(inside)
	if not x then return nil, 0 end

	if math.abs(x - SIZE_NORMAL_X) <= SIZE_TOL
	   and math.abs(y - SIZE_NORMAL_Y) <= SIZE_TOL
	   and math.abs(z - SIZE_NORMAL_Z) <= SIZE_TOL
	then
		return "normal", DURATION_POT
	end

	if math.abs(x - SIZE_LARGE_X) <= SIZE_TOL
	   and math.abs(y - SIZE_LARGE_Y) <= SIZE_TOL
	   and math.abs(z - SIZE_LARGE_Z) <= SIZE_TOL
	then
		return "large", DURATION_LARGE_POT
	end

	return nil, 0
end

local function is_stove_name(name)
	if name == "Stove" then return true end
	return name:match("^Stove[ _%-]?%d+$") ~= nil
end

local function collect_stoves(root)
	local stoves = {}
	if not utility.IsValid(root) then return stoves end
	for _, d in ipairs(root:GetDescendants()) do
		if is_stove_name(d.Name) then
			stoves[#stoves + 1] = d
		end
	end
	return stoves
end

local function collect_pots(stove)
	local pots = {}
	local seen = {}
	if not utility.IsValid(stove) then return pots end
	for _, d in ipairs(stove:GetDescendants()) do
		if d.Name == "Inside" then
			local pot = d.Parent
			if pot and not seen[pot] then
				seen[pot] = true
				pots[#pots + 1] = { pot = pot, inside = d }
			end
		end
	end
	return pots
end

local function get_selected_building()
	local idx = menu.Get("garage_building")
	if idx == nil then idx = 0 end
	return garage_dropdown_entries[idx + 1]
end

local function rebuild_tools()
	local list = {}
	for _, obj in ipairs(ws:GetChildren()) do
		if obj.ClassName == "Tool" then
			local part = find_position_part(obj)
			if part then
				list[#list + 1] = new_entry(obj, part, obj.Name, ws)
			end
		end
	end
	tools   = list
	tool_rr = 1
end

local function rebuild_vehicles()
	local list = {}
	local folder = ws:FindFirstChild("Vehicles")
	if folder then
		for _, obj in ipairs(folder:GetChildren()) do
			local part = find_position_part(obj)
			if part then
				list[#list + 1] = new_entry(obj, part, obj.Name, folder)
			end
		end
	end
	vehicles = list
	veh_rr   = 1
end

rebuild_garages = function()
	local list = {}
	local function add(entries)
		for i = 1, #entries do
			local e   = entries[i]
			local num = extract_number(e.label)
			if num then
				e.label = "Garage " .. num
			end
			list[#list + 1] = e
		end
	end
	local _, bentries = scan_buildings()
	add(bentries)
	local _, gentries = scan_garages()
	add(gentries)
	garages = list
end

local function rebuild_candycanes()
	local list = {}
	local seen = {}

	local function add_part(part, parent)
		if not part or seen[part] then return end
		seen[part] = true
		list[#list + 1] = new_entry(part, part, "CandyCane", parent)
	end

	local function model_single_cane_part(node)
		for _, pname in ipairs({ "Handle", "Main" }) do
			local p = node:FindFirstChild(pname)
			if p and p:IsA("BasePart") then return p end
		end
		local pp = node.PrimaryPart
		if pp and pp:IsA("BasePart") then return pp end

		local children = node:GetChildren()
		if #children >= 1 then
			local all_parts = true
			local same_name = true
			local first_name = children[1].Name
			for i = 1, #children do
				local c = children[i]
				if not c:IsA("BasePart") then all_parts = false; break end
				if c.Name ~= first_name then same_name = false end
			end
			if all_parts and not same_name then
				return children[1]
			end
		end
		return nil
	end

	local function scan(node, depth)
		if not utility.IsValid(node) or depth > 10 then return end

		if node:IsA("BasePart") then
			add_part(node, node.Parent)
			return
		end

		if node:IsA("Model") then
			local part = model_single_cane_part(node)
			if part then
				add_part(part, node)
				return
			end
		end

		local children = node:GetChildren()
		if #children == 0 then
			local part = find_position_part(node)
			if part then add_part(part, node.Parent) end
			return
		end

		for _, child in ipairs(children) do
			scan(child, depth + 1)
		end
	end

	local folder = ws:FindFirstChild("ChristmasCanes")
	if utility.IsValid(folder) then
		for _, child in ipairs(folder:GetChildren()) do
			if child.Name == "CandyCane" then
				scan(child, 0)
			end
		end
	end

	candycanes = list
	candy_rr   = 1
end

rebuild_garage_pots = function()
	local list = {}
	local seen = {}
	local sel  = get_selected_building()
	if not sel then
		garage_pots   = list
		garage_pot_rr = 1
		return
	end
	local building_obj = get_path(ws, { "Map", "Map", sel.source, sel.name })
	if utility.IsValid(building_obj) then
		for _, stove in ipairs(collect_stoves(building_obj)) do
			for _, p in ipairs(collect_pots(stove)) do
				if not seen[p.pot] then
					seen[p.pot] = true
					local pot_type, duration = classify_garage_pot(p.inside)
					if pot_type then
						local label = pot_type == "large" and "Large Pot" or "Pot"
						local entry = new_pot_entry(p.pot, p.inside, label, p.pot.Parent, duration)
						if entry then list[#list + 1] = entry end
					end
				end
			end
		end
	end
	garage_pots   = list
	garage_pot_rr = 1
end

local function rebuild_plug_pots()
	local list = {}
	local seen = {}
	local building_obj = get_path(ws, { "Map", "Map", "Buildings", "Gundealerbuilding" })
	if utility.IsValid(building_obj) then
		for _, stove in ipairs(collect_stoves(building_obj)) do
			for _, p in ipairs(collect_pots(stove)) do
				if not seen[p.pot] then
					seen[p.pot] = true
					local entry = new_pot_entry(p.pot, p.inside, "Plug Pot", p.pot.Parent, DURATION_PLUG)
					if entry then list[#list + 1] = entry end
				end
			end
		end
	end
	plug_pots   = list
	plug_pot_rr = 1
end

local function rebuild_pots()
	rebuild_garage_pots()
	rebuild_plug_pots()
	prune_pot_states()
end

local function get_screen_size()
	if frame_count - screen_refresh_frame >= SCREEN_SIZE_REFRESH then
		screen_w, screen_h   = draw.GetScreenSize()
		screen_refresh_frame = frame_count
	end
	return screen_w, screen_h
end

local function get_color()
	if frame_count - color_refresh_frame >= COLOR_REFRESH then
		cached_color        = menu.GetColor("esp_color")
		color_refresh_frame = frame_count
	end
	return cached_color
end

local function get_pot_color()
	if frame_count - pot_color_refresh_frame >= COLOR_REFRESH then
		cached_pot_color        = menu.GetColor("pot_color")
		pot_color_refresh_frame = frame_count
	end
	return cached_pot_color
end

local function measure(item, label, size)
	if item.text_size ~= size or item.text_label ~= label then
		item.text_w, item.text_h = draw.GetTextSize(label, size)
		item.text_size  = size
		item.text_label = label
	end
	return item.text_w, item.text_h
end

local function entry_valid(item)
	if not utility.IsValid(item.obj) then return false end
	return item.obj.Parent == item.expected_parent
end

local function refresh_positions(list, cursor, budget)
	local n = #list
	if n == 0 then return cursor end
	for _ = 1, math.min(budget, n) do
		if cursor > n then cursor = 1 end
		local item = list[cursor]
		if item then
			if entry_valid(item) and utility.IsValid(item.part) then
				item.pos = item.part.Position
			else
				item.pos = nil
			end
		end
		cursor = cursor + 1
	end
	return cursor
end

local function frustum_cos_sq(sw, sh)
	local fov = camera.GetFov()
	if fov == cached_fov and sw == cached_frustum_sw and sh == cached_frustum_sh then
		return cached_cos_sq
	end
	cached_fov        = fov
	cached_frustum_sw = sw
	cached_frustum_sh = sh

	if not fov or fov <= 0 or sw <= 0 or sh <= 0 then
		cached_cos_sq = 0
		return 0
	end
	local tan_v = math.tan(math.rad(fov) * 0.5)
	local tan_h = tan_v * (sw / sh)
	local max_angle = math.atan(math.sqrt(tan_v * tan_v + tan_h * tan_h))
	local c = math.cos(max_angle)
	cached_cos_sq = c * c
	return cached_cos_sq
end

local function project_and_cull(pos, max_sq, cos_sq, cx, cy, cz, lx, ly, lz, sw, sh)
	local dx, dy, dz = pos.X - cx, pos.Y - cy, pos.Z - cz
	local d2 = dx * dx + dy * dy + dz * dz
	if d2 > max_sq then return nil end
	local dot = dx * lx + dy * ly + dz * lz
	if dot < 0 or dot * dot < d2 * cos_sq then return nil end
	local sx, sy, on = draw.WorldToScreen(pos.X, pos.Y, pos.Z)
	if not on or sx < 0 or sx > sw or sy < 0 or sy > sh then return nil end
	return sx, sy
end

local function render_list(list, size, color, max_sq, cos_sq, cx, cy, cz, lx, ly, lz, sw, sh)
	for i = 1, #list do
		local item = list[i]
		local pos  = item.pos
		if pos and utility.IsValid(item.part) then
			local sx, sy = project_and_cull(pos, max_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
			if sx then
				local tw, th = measure(item, item.label, size)
				draw.Text(sx - tw / 2, sy - th / 2, item.label, color, size)
			end
		end
	end
end

local function get_cane_char_layout(label, size)
	local key = label .. "|" .. tostring(size)
	local cached = cane_label_cache[key]
	if cached then return cached end

	local chars  = {}
	local prefix = ""
	local prev_w = 0
	for c = 1, #label do
		local ch = label:sub(c, c)
		prefix = prefix .. ch
		local w = draw.GetTextSize(prefix, size)
		chars[#chars + 1] = {
			ch     = ch,
			offset = prev_w,
			red    = (c % 2 == 1),
		}
		prev_w = w
	end

	local total_w, total_h = draw.GetTextSize(label, size)
	local layout = { chars = chars, total_w = total_w, total_h = total_h }
	cane_label_cache[key] = layout
	return layout
end

local function render_candycanes(list, size, max_sq, cos_sq, cx, cy, cz, lx, ly, lz, sw, sh)
	for i = 1, #list do
		local item = list[i]
		local pos  = item.pos
		if pos and utility.IsValid(item.part) then
			local sx, sy = project_and_cull(pos, max_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
			if sx then
				local dx, dy, dz = pos.X - cx, pos.Y - cy, pos.Z - cz
				local far = (dx * dx + dy * dy + dz * dz) > CANE_FAR_SQ

				if far then
					local tw, th = measure(item, item.label, size)
					draw.Text(sx - tw / 2, sy - th / 2, item.label, CANE_RED, size)
				else
					local layout = get_cane_char_layout(item.label, size)
					local x0 = sx - layout.total_w / 2
					local y0 = sy - layout.total_h / 2
					local chars = layout.chars
					for c = 1, #chars do
						local ch  = chars[c]
						local col = ch.red and CANE_RED or CANE_WHITE
						draw.Text(x0 + ch.offset, y0, ch.ch, col, size)
					end
				end
			end
		end
	end
end

local function process_teammates(size, max_sq, cos_sq, cx, cy, cz, lx, ly, lz, sw, sh,
	do_draw, do_alert, hp_threshold, has_cam)
	if not next(teammate_set) then return end

	local players = entity.GetPlayers()
	local now     = utility.GetTime()

	for i = 1, #players do
		local p = players[i]
		if not p.IsLocal and p.IsAlive then
			local pname = p.Name or ""
			local dname = p.DisplayName
			if not dname or dname == "" then dname = pname end

			if teammate_set[pname:lower()] or teammate_set[dname:lower()] then
				local health    = p.Health or 0
				local maxhealth = p.MaxHealth or 100
				if maxhealth <= 0 then maxhealth = 100 end
				local ratio = health / maxhealth
				if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
				local pct = math.floor(ratio * 100 + 0.5)

				if do_alert and ratio <= hp_threshold then
					local last = teammate_hp_alerted[pname] or 0
					if now - last >= TEAMMATE_HP_ALERT_COOLDOWN then
						teammate_hp_alerted[pname] = now
						notify.Warning(dname .. " needs help",
							string.format("HP %d%%", pct), 3)
					end
				end

				if do_draw and has_cam then
					local pos = p.HeadPosition or p.Position
					if pos then
						local sx, sy = project_and_cull(pos, max_sq, cos_sq,
							cx, cy, cz, lx, ly, lz, sw, sh)
						if sx then
							local col = health_color(ratio)
							local dot_y = sy - TEAMMATE_DOT_OFFSET_Y

							draw.CircleFilled(sx, dot_y, TEAMMATE_DOT_RADIUS + 2, TEAMMATE_OUTLINE)
							draw.CircleFilled(sx, dot_y, TEAMMATE_DOT_RADIUS, col)

							local label = string.format("%s %d%%", dname, pct)
							local cache = teammate_label_cache[pname]
							if not cache or cache.text ~= label or cache.size ~= size then
								local tw, th = draw.GetTextSize(label, size)
								cache = { text = label, size = size, w = tw, h = th }
								teammate_label_cache[pname] = cache
							end
							draw.Text(sx - cache.w / 2,
								dot_y - TEAMMATE_DOT_RADIUS - cache.h - TEAMMATE_LABEL_GAP,
								label, col, size)
						end
					end
				end
			end
		end
	end
end

local function read_inside(inside)
	if not utility.IsValid(inside) then return nil end
	local ok, trans = pcall(_get_transparency, inside)
	if not ok or trans == nil then return nil end

	local r, g, b
	local from_color3 = false
	local okc, c = pcall(_get_color, inside)
	if okc and c then
		r, g, b = c.R, c.G, c.B
		if r == nil then r, g, b = c.r, c.g, c.b end
		if r ~= nil then from_color3 = true end
	end
	if r == nil then
		local okv, v = pcall(_get_vertex_color, inside)
		if okv and v then
			r, g, b = v.X, v.Y, v.Z
			if r == nil then r, g, b = v.x, v.y, v.z end
		end
	end
	if r and from_color3 then
		r = r * 255
		g = g * 255
		b = b * 255
	end

	return trans, r, g, b
end

local function is_pot_visible(pot, part)
	if not utility.IsValid(pot) then return false end
	local ok, trans = pcall(_get_transparency, pot)
	if ok and trans ~= nil then
		return trans < 1
	end
	if part and utility.IsValid(part) then
		local ok2, t2 = pcall(_get_transparency, part)
		if ok2 and t2 ~= nil then
			return t2 < 1
		end
	end
	return true
end

local function check_pot_cooking(item)
	local inside = item.inside
	local key    = item.state_key or pot_state_key(inside)
	if not key then return end
	item.state_key = key
	local state = ensure_state(key)
	if not state then return end

	state.hidden = not is_pot_visible(item.obj, item.part)
	if state.hidden then
		state.cooking           = false
		state.start             = 0
		state.not_cooking_count = 0
		return
	end

	local trans, r, g, b = read_inside(inside)
	if trans == nil then return end

	local is_gray = false
	if r then
		is_gray = math.abs(r - COOKING_GRAY_BASE) <= COOKING_GRAY_TOL
			and math.abs(g - COOKING_GRAY_BASE) <= COOKING_GRAY_TOL
			and math.abs(b - COOKING_GRAY_BASE) <= COOKING_GRAY_TOL
	end

	local cooking_trans     = trans < COOKING_TRANS_MAX
	local not_cooking_trans = trans > NOT_COOKING_TRANS_MIN

	local signal
	if r then
		if cooking_trans and not is_gray then
			signal = "cooking"
		elseif not_cooking_trans and is_gray then
			signal = "not_cooking"
		else
			signal = "ambiguous"
		end
	else
		if cooking_trans then
			signal = "cooking"
		elseif not_cooking_trans then
			signal = "not_cooking"
		else
			signal = "ambiguous"
		end
	end

	if signal == "cooking" then
		state.not_cooking_count = 0
		if not state.cooking then
			state.cooking = true
			state.start   = utility.GetTime()
		end
	elseif signal == "not_cooking" then
		state.not_cooking_count = state.not_cooking_count + 1
		if state.cooking and state.not_cooking_count >= NOT_COOKING_DEBOUNCE then
			state.cooking = false
			state.not_cooking_count = 0
		end
	end
end

local function check_cooking()
	for i = 1, #garage_pots do check_pot_cooking(garage_pots[i]) end
	for i = 1, #plug_pots   do check_pot_cooking(plug_pots[i])   end
end

local function pot_label(item, now)
	local key   = item.state_key or pot_state_key(item.inside)
	local state = key and pot_states[key]
	if state and state.cooking then
		local remaining = item.duration - (now - state.start)
		if remaining <= 0 then
			return "Take out now", true
		end
		local mins = math.floor(remaining / 60)
		local secs = math.floor(remaining % 60)
		return string.format("Cooking (%d:%02d)", mins, secs), false
	end
	return item.label, false
end

local function render_pots(list, size, color, max_sq, cos_sq, cx, cy, cz, lx, ly, lz, sw, sh)
	local now = utility.GetTime()
	for i = 1, #list do
		local item = list[i]
		local pos  = item.pos
		if pos and utility.IsValid(item.part) then
			local key   = item.state_key or pot_state_key(item.inside)
			local state = key and pot_states[key]
			if not (state and state.hidden) then
				local sx, sy = project_and_cull(pos, max_sq, cos_sq,
					cx, cy, cz, lx, ly, lz, sw, sh)
				if sx then
					local label, is_takeout = pot_label(item, now)
					local tw, th = measure(item, label, size)
					local col    = is_takeout and TAKEOUT_COLOR or color
					draw.Text(sx - tw / 2, sy - th - LABEL_OFFSET, label, col, size)
				end
			end
		end
	end
end

local function collect_pot_timer_entries()
	local entries = {}
	local now = utility.GetTime()
	local function process(list)
		for i = 1, #list do
			local item  = list[i]
			local key   = item.state_key or pot_state_key(item.inside)
			local state = key and pot_states[key]
			if state and state.cooking and not state.hidden then
				entries[#entries + 1] = {
					remaining = item.duration - (now - state.start),
					label     = item.label,
				}
			end
		end
	end
	process(garage_pots)
	if menu_cache.plug_pot_esp then
		process(plug_pots)
	end
	table.sort(entries, function(a, b) return a.remaining < b.remaining end)
	return entries
end

local function format_timer_line(e)
	if e.remaining <= 0 then
		return e.label .. "  " .. ALERT_MARKER .. " TAKE OUT"
	end
	if e.remaining < 10 then
		return string.format("%s  %s 0:%02d", e.label, ALERT_MARKER,
			math.max(0, math.floor(e.remaining)))
	end
	local mins = math.floor(e.remaining / 60)
	local secs = math.floor(e.remaining % 60)
	return string.format("%s  %d:%02d", e.label, mins, secs)
end

local function render_pot_timers_ui()
	local sw, sh = get_screen_size()
	if sw <= 0 or sh <= 0 then return end

	local entries = collect_pot_timer_entries()
	if #entries == 0 then return end

	local items = {}
	for i = 1, #entries do
		items[i] = format_timer_line(entries[i])
	end

	local w = pot_ui_measured and pot_ui_w or POT_TIMER_EST_W
	local x = sw - w - POT_TIMER_MARGIN
	local y = POT_TIMER_MARGIN
	if x < 0 then x = 0 end

	local actual_w = draw.Window(x, y, "pot_timers", "Pot Timers", items)
	if actual_w then
		pot_ui_w        = actual_w
		pot_ui_measured = true
	end
end

local function find_backpack_instance(target)
	local pinst = target.Player
	if not utility.IsValid(pinst) then
		local uid = target.UserId
		if uid then
			for _, plr in ipairs(game.Players:GetChildren()) do
				if plr.UserId == uid then pinst = plr; break end
			end
		end
	end
	if utility.IsValid(pinst) then
		return pinst:FindFirstChildOfClass("Backpack")
	end
	return nil
end

local function get_backpack_items(target)
	local now = utility.GetTime()
	if target.UserId
	   and backpack_cache.userid == target.UserId
	   and now - backpack_cache.time <= BACKPACK_REFRESH
	then
		return backpack_cache.items
	end

	backpack_cache.userid = target.UserId
	backpack_cache.time   = now

	local counts = {}
	local order  = {}
	local function add(name)
		local c = counts[name]
		if c then counts[name] = c + 1
		else counts[name] = 1; order[#order + 1] = name end
	end

	local char = target.Character
	if utility.IsValid(char) then
		local equipped = char:FindFirstChildOfClass("Tool")
		if equipped then add(equipped.Name) end
	end

	local backpack = find_backpack_instance(target)
	if utility.IsValid(backpack) then
		for _, child in ipairs(backpack:GetChildren()) do
			if child.ClassName == "Tool" then add(child.Name) end
		end
	end

	local items = {}
	for _, name in ipairs(order) do
		local c = counts[name]
		items[#items + 1] = c > 1 and (name .. " x" .. c) or name
	end

	backpack_cache.items = items
	return items
end

local function should_ignore_gun_attachment(name)
	for i = 1, #GUN_ATTACHMENT_IGNORE do
		if ends_with(name, GUN_ATTACHMENT_IGNORE[i]) then
			return true
		end
	end
	return false
end

local function is_gun_tool(tool)
	if not utility.IsValid(tool) then return false end
	local handle = tool:FindFirstChild("Handle")
	if not handle then return false end
	return handle:FindFirstChild("AimPoint") ~= nil
end

local function format_attachment_display(name)
	return (name:gsub("_", " "))
end

local function build_gun_attachments(tool)
	local groups      = {}
	local group_order = {}
	local has_alert   = false
	local prefix_len  = #GUN_ATTACHMENT_PREFIX

	for _, child in ipairs(tool:GetChildren()) do
		local name = child.Name
		if name:sub(1, prefix_len) == GUN_ATTACHMENT_PREFIX
		   and not should_ignore_gun_attachment(name)
		then
			local raw  = name:sub(prefix_len + 1)
			local base = raw:match("^([^_]+)") or raw
			local is_alert = (name == GUN_ATTACHMENT_ALERT)

			local g = groups[base]
			if not g then
				g = { count = 0, alert = false, single = raw }
				groups[base] = g
				group_order[#group_order + 1] = base
			end
			g.count = g.count + 1
			if g.count > 1 then g.single = nil end
			if is_alert then
				g.alert   = true
				has_alert = true
			end
		end
	end

	local attachments = {}
	for i = 1, #group_order do
		local base = group_order[i]
		local g    = groups[base]
		local display = (g.count == 1)
			and format_attachment_display(g.single)
			or base
		if g.alert then
			display = ALERT_MARKER .. " " .. display
		end
		attachments[#attachments + 1] = display
	end

	table.sort(attachments, function(a, b)
		local a_alert = a:sub(1, #ALERT_MARKER) == ALERT_MARKER
		local b_alert = b:sub(1, #ALERT_MARKER) == ALERT_MARKER
		if a_alert ~= b_alert then return a_alert end
		return a < b
	end)

	return attachments, has_alert
end

local function get_gun_attachments(target)
	local char = target.Character
	if not utility.IsValid(char) then return nil, EMPTY_TABLE, false end

	local tool = char:FindFirstChildOfClass("Tool")
	if not utility.IsValid(tool) then
		if gun_cache.tool ~= nil then
			gun_cache.tool        = nil
			gun_cache.name        = nil
			gun_cache.attachments = EMPTY_TABLE
			gun_cache.has_alert   = false
			gun_cache.time        = 0
		end
		return nil, EMPTY_TABLE, false
	end

	local now = utility.GetTime()
	if gun_cache.tool == tool and now - gun_cache.time <= GUN_CACHE_REFRESH then
		if not gun_cache.name then return nil, EMPTY_TABLE, false end
		return gun_cache.name, gun_cache.attachments, gun_cache.has_alert
	end

	if not is_gun_tool(tool) then
		gun_cache.tool        = tool
		gun_cache.name        = nil
		gun_cache.attachments = EMPTY_TABLE
		gun_cache.has_alert   = false
		gun_cache.time        = now
		return nil, EMPTY_TABLE, false
	end

	local attachments, has_alert = build_gun_attachments(tool)
	local tool_name = safe_name(tool)

	gun_cache.tool        = tool
	gun_cache.name        = tool_name
	gun_cache.attachments = attachments
	gun_cache.has_alert   = has_alert
	gun_cache.time        = now

	return tool_name, attachments, has_alert
end

local function find_hovered_player(cx, cy, radius)
	local best, best_d2 = nil, radius * radius
	for _, p in ipairs(entity.GetPlayers()) do
		if not p.IsLocal and p.IsAlive then
			local pos = p.Position or p.HeadPosition
			if pos then
				local sx, sy, on = draw.WorldToScreen(pos.X, pos.Y, pos.Z)
				if on then
					local dx, dy = cx - sx, cy - sy
					local d2 = dx * dx + dy * dy
					if d2 < best_d2 then best, best_d2 = p, d2 end
				end
			end
		end
	end
	return best, best_d2
end

local function compute_player_window_y(target, sh)
	local wy
	local b = target:GetBounds()
	if b.valid then
		wy = b.y
	else
		local pos = target.Position or target.HeadPosition
		if pos then
			local sx, sy, on = draw.WorldToScreen(pos.X, pos.Y, pos.Z)
			if on then wy = sy - 40 end
		end
	end
	if not wy then wy = sh / 2 - WINDOW_MARGIN_H / 2 end
	return clamp(wy, 0, math.max(0, sh - WINDOW_MARGIN_H))
end

local function render_backpack_esp(target, wy)
	local items = get_backpack_items(target)
	local _, h = draw.Window(BACKPACK_LEFT_MARGIN, wy, "backpack_esp",
		safe_name(target) .. "'s Backpack", items)
	last_backpack_window_bottom = wy + (h or 80)
end

local function render_gun_esp(target, wy, sh)
	local gun_name, atts, has_alert = get_gun_attachments(target)
	if not gun_name then return end

	local wx = BACKPACK_LEFT_MARGIN

	if last_backpack_window_bottom > 0 and last_backpack_window_bottom > wy then
		wy = last_backpack_window_bottom + GUN_ESP_WINDOW_GAP
		wy = clamp(wy, 0, math.max(0, sh - WINDOW_MARGIN_H))
	end

	local tname = safe_name(target)
	local items = (#atts > 0) and atts or { "(no attachments)" }
	local title = tname .. "'s " .. gun_name
	if has_alert then
		title = title .. "  [AUTO SWITCH]"
	end

	draw.Window(wx, wy, "gun_esp", title, items)

	if has_alert and menu_cache.gun_esp_notify then
		local now  = utility.GetTime()
		local last = gun_alert_notified[tname]
		if not last or now - last > GUN_ESP_NOTIFY_COOLDOWN then
			gun_alert_notified[tname] = now
			notify.Warning(tname .. " has a Switch",
				gun_name .. " full-auto mod", 3)
			for k, t in pairs(gun_alert_notified) do
				if now - t > 60 then gun_alert_notified[k] = nil end
			end
		end
	end
end

menu.SetCallback("garage_building", function()
	rebuild_garage_pots()
	prune_pot_states()
end)

rebuild_tools()
rebuild_vehicles()
rebuild_garages()
rebuild_candycanes()
rebuild_pots()

thread.Create(rebuild_tools,      TOOL_REFRESH_MS)
thread.Create(rebuild_vehicles,   VEHICLE_REFRESH_MS)
thread.Create(rebuild_garages,    GARAGES_REFRESH_MS)
thread.Create(rebuild_candycanes, CANDYCANE_REFRESH_MS)
thread.Create(rebuild_pots,       POT_REFRESH_MS)
thread.Create(check_cooking,      COOKING_CHECK_MS)

OnFrame = function()
	frame_count = frame_count + 1
	last_backpack_window_bottom = -1
	refresh_menu_cache()
	refresh_teammate_set()

	local show_tools       = menu_cache.item_esp
	local show_vehicles    = menu_cache.vehicle_esp
	local show_garages     = menu_cache.garages_esp
	local show_candycanes  = menu_cache.candycanes_esp
	local show_garage_pots = menu_cache.garage_pot_esp
	local show_plug_pots   = menu_cache.plug_pot_esp
	local show_backpack    = menu_cache.backpack_esp
	local show_gun         = menu_cache.gun_esp
	local show_pot_timer   = menu_cache.pot_timer_esp
	local show_teammate    = menu_cache.teammate_esp
	local show_teammate_hp = menu_cache.teammate_hp_alert

	if not (show_tools or show_vehicles or show_garages
	        or show_candycanes or show_garage_pots or show_plug_pots
	        or show_backpack or show_gun or show_pot_timer
	        or show_teammate or show_teammate_hp)
	then
		return
	end

	local n_tools       = #tools
	local n_vehicles    = #vehicles
	local n_garages     = #garages
	local n_candycanes  = #candycanes
	local n_garage_pots = #garage_pots
	local n_plug_pots   = #plug_pots

	local want_tools       = show_tools       and n_tools       > 0
	local want_vehicles    = show_vehicles    and n_vehicles    > 0
	local want_garages     = show_garages     and n_garages     > 0
	local want_candycanes  = show_candycanes  and n_candycanes  > 0
	local want_garage_pots = show_garage_pots and n_garage_pots > 0
	local want_plug_pots   = show_plug_pots   and n_plug_pots   > 0
	local want_teammate    = show_teammate    and next(teammate_set) ~= nil
	local want_teammate_hp = show_teammate_hp and next(teammate_set) ~= nil

	local size          = menu_cache.esp_size
	local max_dist      = menu_cache.esp_dist
	local candy_dist    = menu_cache.candy_dist
	local teammate_dist = menu_cache.teammate_dist

	if want_tools then
		tool_rr = refresh_positions(tools, tool_rr,
			math.max(1, math.ceil(n_tools / TOOL_POSITION_CYCLE)))
	end
	if want_vehicles then
		veh_rr = refresh_positions(vehicles, veh_rr,
			math.max(1, math.ceil(n_vehicles / VEHICLE_POSITION_CYCLE)))
	end
	if want_candycanes then
		candy_rr = refresh_positions(candycanes, candy_rr,
			math.max(1, math.ceil(n_candycanes / CANDYCANE_POSITION_CYCLE)))
	end
	if want_garage_pots then
		garage_pot_rr = refresh_positions(garage_pots, garage_pot_rr,
			math.max(1, math.ceil(n_garage_pots / POT_POSITION_CYCLE)))
	end
	if want_plug_pots then
		plug_pot_rr = refresh_positions(plug_pots, plug_pot_rr,
			math.max(1, math.ceil(n_plug_pots / POT_POSITION_CYCLE)))
	end

	local sw, sh = get_screen_size()
	local cam    = camera.GetPosition()
	local look   = camera.GetLookVector()
	local has_cam = cam ~= nil and look ~= nil and sw > 0 and sh > 0

	local cx, cy, cz, lx, ly, lz, cos_sq
	if has_cam then
		cx, cy, cz = cam.X, cam.Y, cam.Z
		lx, ly, lz = look.X, look.Y, look.Z
		cos_sq = frustum_cos_sq(sw, sh)
	end

	if has_cam and (want_tools or want_vehicles or want_garages
	   or want_candycanes or want_garage_pots or want_plug_pots) then
		local esp_col  = get_color()
		local pot_col  = get_pot_color()
		local max_sq   = max_dist * max_dist
		local candy_sq = candy_dist * candy_dist

		if want_tools then
			render_list(tools, size, esp_col, max_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
		end
		if want_vehicles then
			render_list(vehicles, size, esp_col, max_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
		end
		if want_garages then
			render_list(garages, size, esp_col, max_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
		end
		if want_candycanes then
			render_candycanes(candycanes, size, candy_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
		end
		if want_garage_pots then
			render_pots(garage_pots, size, pot_col, max_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
		end
		if want_plug_pots then
			render_pots(plug_pots, size, pot_col, max_sq, cos_sq,
				cx, cy, cz, lx, ly, lz, sw, sh)
		end
	end

	if want_teammate or want_teammate_hp then
		process_teammates(
			size,
			teammate_dist * teammate_dist,
			cos_sq or 0,
			cx or 0, cy or 0, cz or 0,
			lx or 0, ly or 0, lz or 0,
			sw, sh,
			want_teammate, want_teammate_hp,
			menu_cache.teammate_hp_threshold * 0.01,
			has_cam)
	end

	if show_backpack or show_gun then
		local hcx, hcy = input.GetScreenCenter()
		local max_r = 0
		if show_backpack then max_r = math.max(max_r, menu_cache.backpack_radius) end
		if show_gun      then max_r = math.max(max_r, menu_cache.gun_esp_radius)  end
		if max_r > 0 then
			local target, d2 = find_hovered_player(hcx, hcy, max_r)
			if target and sw > 0 and sh > 0 then
				local wy = compute_player_window_y(target, sh)
				if show_backpack and d2 <= menu_cache.backpack_radius * menu_cache.backpack_radius then
					render_backpack_esp(target, wy)
				end
				if show_gun and d2 <= menu_cache.gun_esp_radius * menu_cache.gun_esp_radius then
					render_gun_esp(target, wy, sh)
				end
			end
		end
	end

	if show_pot_timer then
		render_pot_timers_ui()
	end
end
