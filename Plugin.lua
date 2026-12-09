-- Arranger's own Titan plugin, the Arranger button on the bar. Click it to start or stop arranging; its menu has the
-- same choices as the panel. Every Titan bar's right-click menu also gets an "Arrange plugins" line, and wherever a
-- menu has Titan's "Display on Right Side" for a plugin, "Display in Centre" comes right after it.
local addonName, ns = ...

local T, L = ns.Titan, ns.L

local Plugin = {}
ns.Plugin = Plugin

Plugin.ID = "Arranger"
-- Blizzard's reorder icon (the Cooldown Manager settings use it), turned a quarter anticlockwise so its tiles sit
-- side by side like plugins on a bar. The TOC's IconAtlas shows it upright: the addon list cannot turn an icon.
Plugin.ATLAS = "icon_buffreorder"
Plugin.FALLBACK = "Interface\\Cursor\\UI-Cursor-Move"

-- Titan draws registry.icon with SetTexture and passes registry.iconCoords to SetTexCoord on every update, so the
-- atlas goes in as its file and its own corners, in the turned order.
function Plugin.Art()
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(Plugin.ATLAS)
	local file = info and ((info.file or 0) > 0 and info.file or info.filename)
	if not file then
		return Plugin.FALLBACK
	end
	local l, r, t, b = info.leftTexCoord, info.rightTexCoord, info.topTexCoord, info.bottomTexCoord
	-- Corners in SetTexCoord's order (top left, bottom left, top right, bottom right): the art's top right corner
	-- comes to the top left.
	return file, { r, t, l, t, r, b, l, b }
end

local GetMetadata = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata

function TitanArranger_TooltipText()
	if ns.A.arranging then
		return L.ARRANGING .. "\n" .. L.CLICK_TO_LOCK
	end
	return L.LOCKED .. "\n" .. L.CLICK_TO_ARRANGE
end

local function menu(_, root)
	root:CreateCheckbox(L.ARRANGE, function()
		return ns.A.arranging
	end, function()
		ns.A:Toggle("manual")
	end)
	root:CreateCheckbox(L.WITH_EDIT_MODE, function()
		return TitanArrangerDB.settings.withEditMode and true or false
	end, function()
		local s = TitanArrangerDB.settings
		s.withEditMode = not s.withEditMode
		ns.Panel.Refresh()
	end)
	local revert = root:CreateButton(L.REVERT, function()
		ns.A:Revert()
	end)
	if revert and revert.SetEnabled then
		revert:SetEnabled(ns.A.arranging and ns.A.dirty and true or false)
	end
end

-- Titan's template queues the frame for registration when it is made; Titan reads the registry at
-- PLAYER_ENTERING_WORLD.
local button = CreateFrame("Button", "TitanPanel" .. Plugin.ID .. "Button", UIParent, "TitanPanelIconTemplate")
local icon, iconCoords = Plugin.Art()
button.registry = {
	id = Plugin.ID,
	category = "Interface",
	version = GetMetadata and GetMetadata(addonName, "Version") or "",
	menuText = L.NAME,
	tooltipTitle = L.TITLE,
	tooltipTextFunction = "TitanArranger_TooltipText",
	menuContextFunction = menu,
	icon = icon,
	iconCoords = iconCoords,
	iconWidth = 16,
	savedVariables = {
		ShowIcon = 1,
		DisplayOnRightSide = 1,
	},
}
button:SetScript("OnClick", function(self, mouse)
	if mouse == "LeftButton" then
		ns.A:Toggle("manual")
	else
		Titan_G.plugins.OnClick(self, mouse)
	end
end)
Plugin.button = button

-- Titan builds a bar's right-click menu from the bar's registry.menuContextFunction each time it opens.
function Plugin.WrapBarMenus()
	for _, bar in ipairs(T.Bars()) do
		local reg = bar.frame.registry
		if type(reg) == "table" and type(reg.menuContextFunction) == "function" and not reg.arrangerWrapped then
			local original = reg.menuContextFunction
			reg.menuContextFunction = function(owner, root, ...)
				original(owner, root, ...)
				root:CreateDivider()
				root:CreateCheckbox(L.ARRANGE, function()
					return ns.A.arranging
				end, function()
					ns.A:Toggle("manual")
				end)
			end
			reg.arrangerWrapped = true
		end
	end
end

-- The first time Arranger runs, its button goes on the first shown full-width bar, at the inner end of its right
-- side, so it can be found. After that it stays wherever it is put, hidden included. (The saved flag keeps the name
-- it had when the button was a padlock.)
function Plugin.PlaceOnce()
	local s = TitanArrangerDB.settings
	if s.padlockPlaced or not T.IsRegistered(Plugin.ID) then
		return
	end
	s.padlockPlaced = true
	if T.IsListed(Plugin.ID) then
		return
	end
	for _, bar in ipairs(T.Bars()) do
		if not bar.short and T.BarShown(bar) then
			ns.Drag.Drop(Plugin.ID, { bar = bar, side = "right", k = math.huge })
			return
		end
	end
end

-- The centre in Titan's menus. Titan offers a plugin's side as one checkbox, "Display on Right Side" (ticked right,
-- unticked left), so a centre plugin read as a left one there and no menu could put a plugin in the centre. Arranger's
-- "Display in Centre" goes right after Titan's checkbox in each kind of menu that has it: a plugin's right-click
-- menu, each plugin in a bar's Plugins menu, the older dropdown menus, and the Elib menus Titan Panel [Spacer] uses.

-- Titan's own label, which is how Arranger finds its checkbox.
local function rightSideLabel()
	local AceLocale = LibStub and LibStub("AceLocale-3.0", true)
	local loc = AceLocale and AceLocale:GetLocale("Titan", true)
	return type(loc) == "table" and rawget(loc, "TITAN_CLOCK_MENU_DISPLAY_ON_RIGHT_SIDE") or nil
end
Plugin.RightSideLabel = rightSideLabel

local function offersCentre(id)
	return T.IsRegistered(id) and not T.IsPinnedRight(id)
end

function Plugin.IsCentre(id)
	return ns.A:CenterFlags()[id] and not Titan_G.plugins.ToRight(id) and true or false
end

-- Ticked, the plugin moves into the centre; unticked, out to the left, as unticking Titan's checkbox does.
function Plugin.ToggleCentre(id)
	ns.A:MoveToSide(id, Plugin.IsCentre(id) and "left" or "center")
end

-- Blizzard's menus, which Titan builds its own with: the menu description's CreateCheckbox is wrapped so Arranger's
-- checkbox is made right after Titan's. A description is made afresh for every menu, so the wrapper stays on it.
local watched = setmetatable({}, { __mode = "k" })

local function watchCheckboxes(owner, id)
	local label = rightSideLabel()
	local create = type(owner) == "table" and owner.CreateCheckbox
	if watched[owner] or not label or type(create) ~= "function" or not offersCentre(id) then
		return
	end
	watched[owner] = true
	owner.CreateCheckbox = function(self, text, ...)
		local description = create(self, text, ...)
		if text == label then
			create(self, L.DISPLAY_IN_CENTRE, function()
				return Plugin.IsCentre(id)
			end, function()
				Plugin.ToggleCentre(id)
			end)
		end
		return description
	end
end

function Plugin.HookTitanMenus()
	local TM = Titan_Menu
	if type(TM) == "table" and type(TM.AddContextMenu) == "function" then
		-- Titan adds a plugin's Display on Right Side after the plugin's own generator, on the same description.
		local addContextMenu = TM.AddContextMenu
		TM.AddContextMenu = function(owner, generator, ...)
			local id = type(owner) == "table" and type(owner.registry) == "table" and owner.registry.id
			if id and type(generator) == "function" then
				local own = generator
				generator = function(frame, root, ...)
					watchCheckboxes(root, id)
					return own(frame, root, ...)
				end
			end
			return addContextMenu(owner, generator, ...)
		end
	end
	if type(TM) == "table" and type(TM.AddControlVars) == "function" then
		local addControlVars = TM.AddControlVars
		TM.AddControlVars = function(owner, id, ...)
			watchCheckboxes(owner, id)
			return addControlVars(owner, id, ...)
		end
	end
	-- The older dropdown menus add Titan's checkbox through this function, so Arranger's can go straight after it.
	if
		type(TitanPanelRightClickMenu_AddToggleRightSide) == "function"
		and type(TitanPanelRightClickMenu_AddButton) == "function"
	then
		hooksecurefunc("TitanPanelRightClickMenu_AddToggleRightSide", function(id, level)
			local plugin = Titan_G.plugins.Get(id)
			if
				offersCentre(id)
				and plugin
				and plugin.controlVariables
				and plugin.controlVariables.DisplayOnRightSide
			then
				TitanPanelRightClickMenu_AddButton({
					text = L.DISPLAY_IN_CENTRE,
					checked = Plugin.IsCentre(id),
					func = function()
						Plugin.ToggleCentre(id)
					end,
				}, level or 1)
			end
		end)
	end
end

-- Elib, Eliote's library for Titan plugins, builds its menus with its own copy of the dropdown code. A plugin that
-- builds its own menu with it, as Titan Panel [Spacer] does, passes its id with Titan's checkbox as arg1.
local elibHooked

function Plugin.HookElibMenus()
	local menu = LibStub and LibStub("ElioteDropDownMenu-1.0", true)
	local add = type(menu) == "table" and menu.UIDropDownMenu_AddButton
	if type(add) ~= "function" or add == elibHooked then
		return
	end
	hooksecurefunc(menu, "UIDropDownMenu_AddButton", function(info, level)
		local id = type(info) == "table" and info.arg1
		if id and info.text == rightSideLabel() and offersCentre(id) then
			menu.UIDropDownMenu_AddButton({
				text = L.DISPLAY_IN_CENTRE,
				checked = Plugin.IsCentre(id),
				func = function()
					Plugin.ToggleCentre(id)
				end,
			}, level)
		end
	end)
	elibHooked = menu.UIDropDownMenu_AddButton
end
