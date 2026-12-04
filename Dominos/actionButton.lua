--------------------------------------------------------------------------------
-- ActionButtonMixin
-- Additional methods we define on action buttons
--------------------------------------------------------------------------------
local AddonName, Addon = ...
local ActionButtonMixin = {}

-- binding command prefix for each block of 12 action slots. Blocks not listed
-- here (page 2, bonus bars, etc) have no Blizzard binding command
local BINDING_PREFIXES = {
	[0] = "ACTIONBUTTON", -- 1-12
	[2] = "MULTIACTIONBAR3BUTTON", -- 25-36
	[3] = "MULTIACTIONBAR4BUTTON", -- 37-48
	[4] = "MULTIACTIONBAR2BUTTON", -- 49-60
	[5] = "MULTIACTIONBAR1BUTTON", -- 61-72
}

local function GetActionButtonCommand(id)
	if id <= 0 then
		return
	end

	local prefix = BINDING_PREFIXES[math.floor((id - 1) / 12)]
	if prefix then
		return prefix .. ((id - 1) % 12 + 1)
	end
end

function ActionButtonMixin:OnCreate(id)
	-- initialize secure state
	self:SetAttributeNoHandler("action", 0)
	self:SetAttributeNoHandler("commandName", GetActionButtonCommand(id) or self:GetName())
	self:SetAttributeNoHandler("showgrid", Addon:ShowGrid())
	self:SetAttributeNoHandler("useparent-checkfocuscast", true)
	self:SetAttributeNoHandler("useparent-checkmouseovercast", true)
	self:SetAttributeNoHandler("useparent-checkselfcast", true)

	-- register for clicks on all buttons, and enable mousewheel bindings
	self:EnableMouseWheel()
	self:RegisterForClicks("AnyUp", "AnyDown")

	-- secure handlers
	self:SetAttributeNoHandler('_childupdate-offset', [[
		local index = self:GetAttribute('index')
		if not index then return end

		local id = index + (message or 0)

		if self:GetAttribute('action') ~= id then
			self:SetAttribute('action', id)
			self:RunAttribute("UpdateShown")
		end
	]])

	self:SetAttributeNoHandler("UpdateShown", [[
		local show = false

		if not self:GetAttribute("statehidden") then
			-- 0 is truthy in Lua, so test for it explicitly
			local showgrid = self:GetAttribute("showgrid")

			show = (showgrid and showgrid ~= 0)
				or HasAction(self:GetAttribute("action"))
		end

		self:SetAlpha(show and 1 or 0)
	]])

	-- apply hooks for quick binding
	Addon.BindableButton:AddQuickBindingSupport(self)
end

function ActionButtonMixin:UpdateOverrideBindings()
	if InCombatLockdown() then return end

	self.bind:SetOverrideBindings(GetBindingKey(self:GetAttribute("commandName")))
end

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

function ActionButtonMixin:SetFlyoutDirection(direction)
	if InCombatLockdown() then return end
	if self:GetAttribute("flyoutDirection") == direction then return end

	-- the template's OnAttributeChanged handler updates the flyout
	self:SetAttribute("flyoutDirection", direction)
end

function ActionButtonMixin:SetShowCountText(show)
	self.Count:SetAlpha(show and 1 or 0)
end

function ActionButtonMixin:SetShowMacroText(show)
	self.Name:SetAlpha(show and 1 or 0)
end

function ActionButtonMixin:SetShowEquippedItemBorders(show)
	self.Border:SetAlpha(show and 1 or 0)
end

-- exports
Addon.ActionButtonMixin = ActionButtonMixin

--------------------------------------------------------------------------------
-- Action Button 
-- A pool of action buttons
--------------------------------------------------------------------------------
local ActionButton = CreateFrame('Frame', nil, nil, 'SecureHandlerAttributeTemplate')

-- constants
local ACTION_BUTTON_NAME_TEMPLATE = AddonName .. "ActionButton%d"

ActionButton.buttons = {}

ActionButton:Execute([[
	ActionButton = table.new()
]])

--------------------------------------------------------------------------------
-- Action Button Construction
--------------------------------------------------------------------------------

local function SafeMixin(button, trait)
	-- check every key first, so that a conflict can't leave a half mixed button
	for k in pairs(trait) do
		if rawget(button, k) ~= nil then
			error(("%s[%q] has already been set"):format(button:GetName(), k), 2)
		end
	end

	Mixin(button, trait)
end

function ActionButton:GetOrCreateActionButton(id, parent)
	if type(id) ~= "number" or id <= 0 then
		error(("Invalid Action ID %s"):format(tostring(id)), 2)
	end

	local name = ACTION_BUTTON_NAME_TEMPLATE:format(id)
	local button = _G[name]

	-- already registered, nothing to do
	if button and self.buttons[button] then
		return button
	end

	if button then
		-- button found, but not yet registered, reuse
		SafeMixin(button, Addon.ActionButtonMixin)

		-- reset the id of a button to zero to avoid triggering the paging
		-- logic of the standard UI
		button:SetParent(parent)
		button:SetID(0)

		-- drop the reference to the bar's original parent, which would otherwise
		-- call thing we do not want
		button.bar = nil
	else
		button = CreateFrame("CheckButton", name, parent, "ActionBarButtonTemplate")
		SafeMixin(button, Addon.ActionButtonMixin)
	end

	-- initialize the button
	button:OnCreate(id)

	-- add secure handlers
	self:AddCastOnKeyPressSupport(button)

	-- register the button with the controller
	self:SetFrameRef("add", button)
	self:Execute([[
		local b = self:GetFrameRef("add")
		ActionButton[b] = b:GetAttribute("action") or 0
	]])

	self.buttons[button] = 0

	return button
end

-- update the pushed state of our parent button when pressing and releasing
-- the button's hotkey
local function bindButton_PreClick(self, _, down)
	local owner = self:GetParent()
	local from, to = "PUSHED", "NORMAL"

	if down then
		from, to = to, from
	end

	if owner:GetButtonState() == from then
		owner:SetButtonState(to)
	end
end

local function bindButton_SetOverrideBindings(self, ...)
	ClearOverrideBindings(self)

	local name = self:GetName()
	for i = 1, select("#", ...) do
		SetOverrideBindingClick(self, false, select(i, ...), name, "HOTKEY")
	end
end

function ActionButton:AddCastOnKeyPressSupport(button)
	local bind = CreateFrame("Button", "$parentHotkey", button, "SecureActionButtonTemplate")

	bind:SetAttributeNoHandler("type", "action")
	bind:SetAttributeNoHandler("typerelease", "actionrelease")
	bind:SetAttributeNoHandler("useparent-action", true)
	bind:SetAttributeNoHandler("useparent-checkfocuscast", true)
	bind:SetAttributeNoHandler("useparent-checkmouseovercast", true)
	bind:SetAttributeNoHandler("useparent-checkselfcast", true)
	bind:SetAttributeNoHandler("useparent-flyoutDirection", true)
	bind:SetAttributeNoHandler("useparent-pressAndHoldAction", true)
	bind:SetAttributeNoHandler("useparent-unit", true)

	-- needs the real frame. secure code can only store a handle, which the
	-- click action can't use
	bind:SetAttributeNoHandler("clickbutton", button)

	bind:EnableMouseWheel()
	bind:RegisterForClicks("AnyUp", "AnyDown")

	bind:SetScript("PreClick", bindButton_PreClick)

	bind.SetOverrideBindings = bindButton_SetOverrideBindings

	-- HOTKEY -> LeftButton. flyouts need their own button to open, so those
	-- click the owner instead (type click + clickbutton)
	self:WrapScript(bind, "OnClick", [[
		if button == "HOTKEY" then
			if GetActionInfo(self:GetEffectiveAttribute("action")) == "flyout" then
				self:SetAttribute("type", "click")

				return "LeftButton", "flyout"
			end

			return "LeftButton"
		end
	]], [[
		if message == "flyout" then
			self:SetAttribute("type", "action")
		end
	]])

	button.bind = bind
	button:UpdateOverrideBindings()
end

-- exports
Addon.ActionButton = ActionButton