local rendering = {
	MacrosPerRow = 12,
	CharLimitMessageFormat = "%s/%s Characters Used"
}

local PopupModes = {
	New = 0,
	Edit = 1
}

local PlusTexture = 3192688--135769

local IsOpen = false
local SelectedScope = MegaMacroScopes.Global
local MacroItems = {}
local SelectedMacro = nil
local PopupMode = nil
local IconListInitialized = false
local SelectedIcon = nil
local SelectedTabIndex = 1
local CreatedSlotCount = 0

-- Blizzard's macro window has globals with the game's own names for these. Setting those from here
-- taints that window, and then it can't save a macro in combat, so ours have their own names.
local IconsPerRow = 10
local IconRows = 9
local IconsShown = IconsPerRow * IconRows
MegaMacro_IconRowHeight = 36
MegaMacroWindowTogglingMode = false

local function GetScopeFromTabIndex(tabIndex)
	if tabIndex == 1 then
		return MegaMacroScopes.Global
	elseif tabIndex == 2 then
		return MegaMacroScopes.Class
	elseif tabIndex == 3 then
		return MegaMacroScopes.Specialization
	elseif tabIndex == 4 then
		return MegaMacroScopes.Character
	elseif tabIndex == 5 then
		return MegaMacroScopes.Inactive
	end
end

local function GetMacroButtonUI(index)
	local buttonName = "MegaMacro_MacroButton" .. index
	return _G[buttonName], _G[buttonName].Name, _G[buttonName].Icon
end

-- Creates the button frames for the macro slots
local function CreateMacroSlotFrames(count)
	for i=CreatedSlotCount+1, count do
		local button = CreateFrame("CheckButton", "MegaMacro_MacroButton" .. i, MegaMacro_ButtonContainer, "MegaMacro_ButtonTemplate")
		button:SetID(i)
		if i == 1 then
			button:SetPoint("TOPLEFT", MegaMacro_ButtonContainer, "TOPLEFT", 6, -6)
		elseif mod(i, rendering.MacrosPerRow) == 1 then
			button:SetPoint("TOP", "MegaMacro_MacroButton"..(i-rendering.MacrosPerRow), "BOTTOM", 0, -10)
		else
			button:SetPoint("LEFT", "MegaMacro_MacroButton"..(i-1), "RIGHT", 13, 0)
		end
		CreatedSlotCount = i
	end
end

-- BuildIconArray no longer exists in the game's UI code
local function CreateIconButtons()
	local firstInRow
	local previous

	for i=1, IconsShown do
		local button = CreateFrame("CheckButton", "MegaMacro_PopupButton"..i, MegaMacro_PopupFrame, "MegaMacro_PopupButtonTemplate")
		button:SetID(i)

		if i == 1 then
			button:SetPoint("TOPLEFT", 26, -125)
			firstInRow = button
		elseif i % IconsPerRow == 1 then
			button:SetPoint("TOPLEFT", firstInRow, "BOTTOMLEFT", 0, -8)
			firstInRow = button
		else
			button:SetPoint("LEFT", previous, "RIGHT", 10, 0)
		end

		previous = button
	end
end

local function InitializeIconListPanel()
	if not IconListInitialized then
		CreateIconButtons()
		IconListInitialized = true
	end
end

local function InitializeTabs()
	local playerName = UnitName("player")
	MegaMacro_FrameTab2:SetText(MegaMacroCachedClass)
	MegaMacro_FrameTab4:SetText(playerName)
	MegaMacro_FrameTab5:SetText("Inactive")
	MegaMacro_FrameTab6:SetText("Options")

	if MegaMacroIsForever then
		-- The class tab holds the spec macros, so the next tab moves into this one's place
		MegaMacro_FrameTab3:Hide()
		MegaMacro_FrameTab4:ClearAllPoints()
		MegaMacro_FrameTab4:SetPoint("LEFT", MegaMacro_FrameTab2, "RIGHT", 0, 0)
	elseif MegaMacroCachedSpecialization == '' then
		MegaMacro_FrameTab3:SetText("Locked")
		MegaMacro_FrameTab3:Disable()
	else
		MegaMacro_FrameTab3:SetText(MegaMacroCachedSpecialization)
		MegaMacro_FrameTab3:Enable()
	end
end

-- Shows and hides macro slot buttons based on the number of slots available in the scope
local function InitializeMacroSlots()
	local scopeSlotCount = MegaMacro.GetTabSlotCount(SelectedScope)

	-- The Inactive tab only needs as many as it has macros to list
	if SelectedScope == MegaMacroScopes.Inactive then
		scopeSlotCount = math.max(HighestMaxMacroCount, #MacroItems)
	end

	for i=1, scopeSlotCount do
		local buttonFrame = _G["MegaMacro_MacroButton" .. i]

		if buttonFrame == nil then
			break
		end

		buttonFrame:Show()
	end

	for i=scopeSlotCount+1, CreatedSlotCount do
		local buttonFrame = _G["MegaMacro_MacroButton" .. i]

		if buttonFrame == nil then
			break
		end

		buttonFrame:Hide()
	end
end

local function SortByName(left, right)
	return (left.DisplayName or "") < (right.DisplayName or "")
end

-- The macros a tab shows, in the order it shows them. A copy, since the saved lists are saved data.
local function GetTabItems(scope)
	local items = {}

	for _, macro in ipairs(MegaMacro.GetMacrosOnTab(scope) or {}) do
		table.insert(items, macro)
	end

	table.sort(items, SortByName)

	-- Macros we don't manage go after the inactive ones
	if scope == MegaMacroScopes.Inactive then
		local unmanagedMacros = MegaMacroEngine.GetUnmanagedMacros()
		table.sort(unmanagedMacros, SortByName)

		for _, macro in ipairs(unmanagedMacros) do
			table.insert(items, macro)
		end
	end

	return items
end

-- Searching fades the macros that don't match and the tabs with none, so the layout never moves
local SearchText = ""
local SearchFadedAlpha = 0.2
local SearchFadedTabAlpha = 0.45

local function IsSearching()
	return SearchText ~= ""
end

local function MacroMatchesSearch(macro)
	if not IsSearching() then
		return true
	end

	return string.find(string.lower(macro.DisplayName or ""), SearchText, 1, true) ~= nil
		or string.find(string.lower(macro.Code or ""), SearchText, 1, true) ~= nil
end

local function IsMacroTabOpen(tabIndex)
	return SelectedScope ~= 'config' and SelectedTabIndex == tabIndex
end

-- Not whether the tab is enabled: the game disables the open tab's button
local function IsTabSearchable(tabIndex)
	local isLockedSpecTab = tabIndex == 3 and MegaMacroCachedSpecialization == ''
	return _G["MegaMacro_FrameTab" .. tabIndex]:IsShown() and not isLockedSpecTab
end

local function ApplySearch()
	for i=1, 5 do
		local tab = _G["MegaMacro_FrameTab" .. i]
		local isFaded = false

		if IsSearching() and not IsMacroTabOpen(i) and IsTabSearchable(i) then
			isFaded = true

			for _, macro in ipairs(GetTabItems(GetScopeFromTabIndex(i))) do
				if MacroMatchesSearch(macro) then
					isFaded = false
					break
				end
			end
		end

		tab:SetAlpha(isFaded and SearchFadedTabAlpha or 1)
	end

	-- Options has no macros, so it fades too, unless it's the open tab
	local isOptionsFaded = IsSearching() and SelectedScope ~= 'config'
	MegaMacro_FrameTab6:SetAlpha(isOptionsFaded and SearchFadedTabAlpha or 1)

	if SelectedScope == 'config' then
		return
	end

	for i=1, CreatedSlotCount do
		local buttonFrame = _G["MegaMacro_MacroButton" .. i]
		local isMatch = buttonFrame.Macro and MacroMatchesSearch(buttonFrame.Macro)

		if IsSearching() and not isMatch then
			buttonFrame:SetAlpha(SearchFadedAlpha)
		else
			buttonFrame:SetAlpha(buttonFrame.BaseAlpha or 1)
		end
	end
end

-- Scrolls the macro list so the slot can be seen
local function ScrollToSlot(slot)
	local button = _G["MegaMacro_MacroButton" .. slot]
	local containerTop = MegaMacro_ButtonContainer:GetTop()
	local buttonTop = button and button:GetTop()

	if not containerTop or not buttonTop then
		return
	end

	local scrollFrame = MegaMacro_ButtonScrollFrame
	local top = containerTop - buttonTop
	local bottom = top + button:GetHeight()
	local scroll = scrollFrame:GetVerticalScroll()
	local height = scrollFrame:GetHeight()

	if top < scroll then
		scrollFrame:SetVerticalScroll(math.max(top - 6, 0))
	elseif bottom > scroll + height then
		scrollFrame:SetVerticalScroll(math.min(bottom - height + 6, scrollFrame:GetVerticalScrollRange()))
	end
end

local function SaveMacro()
	local newCode = MegaMacro_FrameText:GetText()
	if SelectedMacro ~= nil and not SelectedMacro.IsUnmanaged and SelectedMacro.Code ~= newCode then
		MegaMacro.UpdateCode(SelectedMacro, newCode)

		-- The saved text is what's searched, so a macro can start or stop matching here
		if IsSearching() then
			ApplySearch()
		end
	end

	MegaMacro_SaveButton:Disable()
	MegaMacro_CancelButton:Disable()
end

local function RefreshSelectedMacroIcon()
	local displayedTexture = ""

	if SelectedMacro and SelectedMacro.IsUnmanaged then
		displayedTexture = SelectedMacro.StaticTexture
	elseif SelectedMacro then
		if SelectedIcon == MegaMacroTexture then
			local data = MegaMacroIconEvaluator.GetCachedData(SelectedMacro.Id)
			displayedTexture = data and data.Icon or MegaMacroTexture
		else
			local isStaticTextureFallback = MegaMacro_FallbackTextureCheckBox:GetChecked()
			displayedTexture = select(4, MegaMacroIconEvaluator.ComputeMacroIcon(SelectedMacro, SelectedIcon, isStaticTextureFallback))
		end
	end

	MegaMacro_FrameSelectedMacroButtonIcon:SetTexture(displayedTexture)
end

local function SelectIcon(texture)
	SelectedIcon = texture or MegaMacroTexture
	RefreshSelectedMacroIcon()

	local i = 1
	while true do
		local iconButton = _G["MegaMacro_PopupButton"..i]
		local iconButtonIcon = _G["MegaMacro_PopupButton"..i.."Icon"]

		if not iconButton then
			break
		end

		iconButton:SetChecked(SelectedIcon == iconButtonIcon:GetTexture())
		i = i + 1
	end
end

local function SelectMacro(macro)
	SaveMacro()
	SelectedMacro = nil
	MegaMacro_PopupFrame:Hide()
	MegaMacro_FrameSelectedMacroName:SetText("")
	MegaMacro_FrameSelectedMacroButtonIcon:SetTexture("")
	MegaMacro_FrameText:SetText("")
	MegaMacro_EditButton:Disable();
	MegaMacro_DeleteButton:Disable();
	MegaMacro_SaveButton:Disable()
	MegaMacro_CancelButton:Disable()
	MegaMacro_FrameText:Disable()

	for i=1, CreatedSlotCount do
		local buttonFrame, _, buttonIcon = GetMacroButtonUI(i)

		if macro and buttonFrame.Macro == macro then
			buttonFrame:SetChecked(true)
			SelectedMacro = macro
			MegaMacro_FrameSelectedMacroName:SetText(macro.DisplayName)
			MegaMacro_FrameSelectedMacroButtonIcon:SetTexture(buttonIcon:GetTexture())
			MegaMacro_FrameText:SetText(macro.Code)
			MegaMacro_DeleteButton:Enable();
			if not macro.IsUnmanaged then
				MegaMacro_EditButton:Enable();
				MegaMacro_FrameText:Enable()
			end
		else
			buttonFrame:SetChecked(false)
		end
	end

	SelectIcon(macro and macro.StaticTexture)
end

local function SetMacroItems()
	MacroItems = GetTabItems(SelectedScope)

	if SelectedScope == MegaMacroScopes.Inactive then
		CreateMacroSlotFrames(#MacroItems)
		InitializeMacroSlots()
	end

	local newMacroButtonCreated = false
	-- Slots past this are dimmed: they need an ID or game macro that something on the Inactive tab is using
	local lastUsableSlot = #MacroItems
	local slotCount = MegaMacro.GetTabSlotCount(SelectedScope)

	if SelectedScope ~= MegaMacroScopes.Inactive then
		lastUsableSlot = #MacroItems + MegaMacroEngine.GetTabAvailableSlotCount(SelectedScope)
	end

	for i=1, CreatedSlotCount do
		local buttonFrame, buttonName, buttonIcon = GetMacroButtonUI(i)

		local macro = MacroItems[i]
		local isBlockedSlot = not macro and SelectedScope ~= MegaMacroScopes.Inactive and i > lastUsableSlot and i <= slotCount
		buttonFrame.IsBlockedSlot = isBlockedSlot
		buttonFrame.BaseAlpha = isBlockedSlot and 0.3 or 1
		buttonFrame:SetAlpha(buttonFrame.BaseAlpha)

		if macro and macro.IsUnmanaged then
			buttonFrame.Macro = macro
			buttonFrame.IsNewButton = false
			buttonName:SetText(macro.DisplayName)
			buttonIcon:SetTexture(macro.StaticTexture)
			buttonIcon:SetTexCoord(0, 1, 0, 1)
			buttonIcon:SetAlpha(0.5)
			buttonIcon:SetDesaturated(true)
		elseif macro then
			buttonFrame.Macro = macro
			buttonFrame.IsNewButton = false
			-- buttonFrame:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
			buttonName:SetText(macro.DisplayName)
			MegaMacroIconEvaluator.UpdateMacro(macro)
			local data = MegaMacroIconEvaluator.GetCachedData(macro.Id)
			buttonIcon:SetTexture(data and data.Icon or MegaMacroTexture)
			buttonIcon:SetDesaturated(false)
			buttonIcon:SetTexCoord(0, 1, 0, 1)
			buttonIcon:SetAlpha(1)
			if not MegaMacroEngine.GetMacroIndexFromId(macro.Id) then
				buttonIcon:SetAlpha(0.5)
				buttonIcon:SetDesaturated(true)
			end
		elseif not newMacroButtonCreated and SelectedScope ~= MegaMacroScopes.Inactive and i <= lastUsableSlot then
			buttonFrame.Macro = nil
			buttonFrame.IsNewButton = true
			-- buttonFrame:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
			buttonName:SetText("")
			buttonIcon:SetTexture(PlusTexture)
			buttonIcon:SetDesaturated(true)
			buttonIcon:SetTexCoord(.08, .92, .08, .92)
			buttonIcon:SetAlpha(0.5)
			newMacroButtonCreated = true
		else
			buttonFrame.Macro = nil
			buttonFrame.IsNewButton = false
			-- buttonFrame:SetHighlightTexture(nil)
			buttonName:SetText("")
			buttonIcon:SetTexture("")
			buttonIcon:SetDesaturated(false)
			buttonIcon:SetTexCoord(0, 1, 0, 1)
			buttonIcon:SetAlpha(1)
		end
	end

	local savedMacros = MegaMacro.GetMacrosOnTab(SelectedScope)
	-- The Inactive tab is leftovers from every class and spec, not a set to hand to someone
	MegaMacro_ExportTabButton:SetEnabled(SelectedScope ~= MegaMacroScopes.Inactive and savedMacros ~= nil and #savedMacros > 0)
	-- Macros there don't work, so imports go on the tab they're for
	MegaMacro_ImportButton:SetEnabled(SelectedScope ~= MegaMacroScopes.Inactive)

	local firstMacro = MacroItems[1]

	if IsSearching() then
		for _, macro in ipairs(MacroItems) do
			if MacroMatchesSearch(macro) then
				firstMacro = macro
				break
			end
		end
	end

	SelectMacro(firstMacro)
	ApplySearch()
end

-- Selects the next (or previous) match, across the tabs in order, switching tab when it has to
local function StepThroughSearch(direction)
	local matches = {}
	local currentMatch = nil

	for tabIndex=1, 5 do
		if IsTabSearchable(tabIndex) then
			-- The open tab's own list, so unmanaged macros compare as the same ones
			local items = IsMacroTabOpen(tabIndex) and MacroItems or GetTabItems(GetScopeFromTabIndex(tabIndex))

			for slot, macro in ipairs(items) do
				if MacroMatchesSearch(macro) then
					table.insert(matches, { TabIndex = tabIndex, Slot = slot })

					if IsMacroTabOpen(tabIndex) and macro == SelectedMacro then
						currentMatch = #matches
					end
				end
			end
		end
	end

	if #matches == 0 then
		return
	end

	local nextMatch

	if currentMatch then
		nextMatch = (currentMatch - 1 + direction) % #matches + 1
	else
		-- Start from the open tab
		nextMatch = direction > 0 and 1 or #matches

		for i, match in ipairs(matches) do
			if SelectedScope ~= 'config' and match.TabIndex >= SelectedTabIndex then
				nextMatch = i
				break
			end
		end
	end

	local target = matches[nextMatch]

	if IsMacroTabOpen(target.TabIndex) then
		SelectMacro(MacroItems[target.Slot])
		ScrollToSlot(target.Slot)
	else
		MegaMacro_FrameTab_OnClick(_G["MegaMacro_FrameTab" .. target.TabIndex])
		SelectMacro(MacroItems[target.Slot])
		-- The new tab's slots aren't laid out until the next frame, so there's nothing to scroll to yet
		C_Timer.After(0, function()
			if IsOpen and IsMacroTabOpen(target.TabIndex) then
				ScrollToSlot(target.Slot)
			end
		end)
	end
end

-- Adding and removing macros needs a free macro slot and action bar changes, which have to wait
local function IsBlockedByCombat()
	if InCombatLockdown() then
		print("Mega Macro: You can't do that in combat.")
		return true
	end

	return false
end

local function NewMacro()
	SelectMacro(nil)

	local button = _G["MegaMacro_MacroButton"..(#MacroItems + 1)]

	if button then
		button:SetChecked(true)
	end

	PopupMode = PopupModes.New
	MegaMacro_PopupEditBox:SetText("")
	MegaMacro_FallbackTextureCheckBox:SetChecked(true)
	MegaMacro_IconSearchBox:SetText("")
	MegaMacro_PopupFrame:Show()
end

local function DeleteMegaMacro()
	if SelectedMacro ~= nil and not IsBlockedByCombat() then
		if SelectedMacro.IsUnmanaged then
			MegaMacroEngine.DeleteUnmanagedMacro(SelectedMacro)
		else
			MegaMacro.Delete(SelectedMacro)
		end
		SetMacroItems()
	end
end

local function UpdateTooltipIfButtonIsHovered(updatedMacroId)
	local mouseFocus = GetMouseFoci()[1]

	if mouseFocus then
		local focusFrame = mouseFocus:GetName()

		if focusFrame then
			if string.find(focusFrame, "^MegaMacro_MacroButton%d+$") then
				local macro = _G[focusFrame].Macro

				if macro and macro.Id == updatedMacroId then
					ShowToolTipForMegaMacro(macro.Id)
				end
			elseif focusFrame == "MegaMacro_FrameSelectedMacroButton" and SelectedMacro and SelectedMacro.Id == updatedMacroId then
				ShowToolTipForMegaMacro(SelectedMacro.Id)
			end
		end
	end
end

local function ShowMacroTooltip(owner, macro)
	if macro.IsUnmanaged then
		GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
		GameTooltip:AddLine(macro.DisplayName, 1, 1, 1)
		if macro.IsTextLost then
			GameTooltip:AddLine("Text was lost. Drag to another tab to keep its name, icon and action bar spots, then rewrite it.", nil, nil, nil, true)
		elseif macro.HeldId and macro.HeldId > MacroIndexOffsets.PerClass and macro.HeldId <= MacroIndexOffsets.PerCharacter then
			local belongsTo = MegaMacroIsForever and "class" or "class or spec"
			GameTooltip:AddLine("Saved data is missing. It may be for a different " .. belongsTo .. ". Drag to the right tab to import it.", nil, nil, nil, true)
		elseif macro.HeldId then
			GameTooltip:AddLine("Saved data is missing. Drag to another tab to import it.", nil, nil, nil, true)
		else
			GameTooltip:AddLine("Not managed by Mega Macro. Drag it to another tab to import it.", nil, nil, nil, true)
		end
		if macro.HeldId then
			local tabName = macro.HeldId <= MacroIndexOffsets.PerClass and "global"
				or macro.HeldId <= MacroIndexOffsets.PerSpecialization and "class"
				or macro.HeldId <= MacroIndexOffsets.PerCharacter and (MegaMacroIsForever and "class" or "specialization")
				or macro.HeldId <= MacroIndexOffsets.Inactive and "character"
			-- One that was already inactive gives no hint where it belongs
			if tabName then
				GameTooltip:AddLine("Came from the " .. tabName .. " tab.", 0.6, 0.6, 0.6, true)
			end
		end
		GameTooltip:Show()
	else
		ShowToolTipForMegaMacro(macro.Id)
	end
end

local function PrintTabIsFull(scope)
	if #MegaMacro.GetMacrosOnTab(scope) < MegaMacro.GetTabSlotCount(scope) then
		print("Mega Macro: There's no room on that tab. Macros on the Inactive tab are taking up its space. Import or delete some of them to free it.")
	else
		print("Mega Macro: That tab is full. Import or delete macros on the Inactive tab to free up space.")
	end
end

-- While a macro is being dragged, the other tabs light up to show it can be dropped on them
local DropTargetWatcher = CreateFrame("Frame")

local function SetDropTargetTabsHighlighted(highlighted)
	for i=1, 5 do
		local tab = _G["MegaMacro_FrameTab"..i]

		if highlighted and i ~= SelectedTabIndex then
			tab:LockHighlight()
		else
			tab:UnlockHighlight()
		end
	end

	-- Clear the highlight once the macro leaves the cursor, however that happens
	if highlighted then
		DropTargetWatcher:SetScript("OnUpdate", function()
			if GetCursorInfo() ~= "macro" then
				SetDropTargetTabsHighlighted(false)
			end
		end)
	else
		DropTargetWatcher:SetScript("OnUpdate", nil)
	end
end

local function PickupMegaMacro(macro)
	local macroIndex

	if macro.IsUnmanaged then
		macroIndex = MegaMacroEngine.FindUnmanagedMacroIndex(macro)
	else
		macroIndex = MegaMacroEngine.GetMacroIndexFromId(macro.Id)
	end

	if macroIndex then
		SetDropTargetTabsHighlighted(true)
		PickupMacro(macroIndex)
	end
end

local function HandleReceiveDrag(targetScope)
	local type, macroIndex = GetCursorInfo()

	if type == "macro" then
		if IsBlockedByCombat() then
			ClearCursor()
			return true
		end

		local macroId = MegaMacroEngine.GetMacroIdFromIndex(macroIndex)
		local macro = MegaMacro.GetById(macroId)

		if macro then
			ClearCursor()

			if IsControlKeyDown() then
				local newDisplayName = MegaMacro.IsOnTab(macro, targetScope) and macro.DisplayName.." copy" or macro.DisplayName
				local newMacro = MegaMacro.Create(newDisplayName, targetScope, macro.StaticTexture)

				if newMacro then
					MegaMacro.UpdateCode(newMacro, macro.Code)
				else
					PrintTabIsFull(targetScope)
				end

				if newMacro and targetScope == SelectedScope then
					SetMacroItems()
					SelectMacro(newMacro)
				end
			elseif MegaMacro.IsOnTab(macro, targetScope) then
				-- do nothing
			else
				local newMacro = MegaMacro.Move(macro, targetScope)

				if not newMacro then
					PrintTabIsFull(targetScope)
				elseif targetScope == SelectedScope then
					SetMacroItems()
					SelectMacro(newMacro)
				elseif MegaMacro.IsOnTab(macro, SelectedScope) then
					SetMacroItems()
				end
			end
		elseif macroId and MegaMacro.IsKnownId(macroId) then
			ClearCursor()
			print("Mega Macro: That macro belongs to another " .. (MegaMacroIsForever and "class." or "class or specialization."))
		elseif targetScope == MegaMacroScopes.Inactive then
			ClearCursor()
			print("Mega Macro: Drag it to another tab to import it.")
		else
			ClearCursor()
			local newMacro = MegaMacroEngine.ImportNativeMacro(macroIndex, targetScope)

			if not newMacro then
				PrintTabIsFull(targetScope)
			end

			SetMacroItems()

			if newMacro and targetScope == SelectedScope then
				SelectMacro(newMacro)
			end
		end
	end

	return type ~= nil
end

local function UpdateSearchPlaceholder()
	if MegaMacro_IconSearchBox:GetText() == "" then
		MegaMacro_IconSearchPlaceholder:SetAlpha(0.4)
	else
		MegaMacro_IconSearchPlaceholder:SetAlpha(0.0)
	end
end

StaticPopupDialogs["CONFIRM_DELETE_SELECTED_MEGA_MACRO"] = {
	text = CONFIRM_DELETE_MACRO,
	button1 = OKAY,
	button2 = CANCEL,
	OnAccept = DeleteMegaMacro,
	timeout = 0,
	whileDead = 1,
	showAlert = 1
}

local function ShowRecoveryPrompt(info)
	local lines = { "Mega Macro found macros left from an earlier install." }
	local recoverableCount = info.GlobalCount + info.CharacterCount

	table.insert(lines, recoverableCount .. " are global and character macros, which can be fully recovered.")

	if info.ClassOrSpecCount > 0 then
		if MegaMacroIsForever then
			table.insert(lines, info.ClassOrSpecCount .. " are class macros. Those slots are shared, so they may be for a different class. Review them on the Inactive tab and drag them to the right tab.")
		else
			table.insert(lines, info.ClassOrSpecCount .. " are class or spec macros. Those slots are shared, so they may be for a different class or spec. Review them on the Inactive tab and drag them to the right tab.")
		end
	end

	if info.LostCount > 0 then
		table.insert(lines, info.LostCount .. " lost their text. Only their name and icon are left on the Inactive tab.")
	end

	table.insert(lines, "Recover the " .. recoverableCount .. " global and character macros now?")

	StaticPopupDialogs["MEGAMACRO_RECOVER_MACROS"] = {
		text = "%s",
		button1 = "Recover",
		button2 = "Not now",
		OnAccept = function()
			if not IsBlockedByCombat() then
				local recovered = MegaMacroEngine.RecoverMacros()
				local info = MegaMacroEngine.GetRecoveryInfo()
				MegaMacroGlobalData.RecoverableMacroCount = info.GlobalCount
				MegaMacroCharacterData.RecoverableMacroCount = info.CharacterCount
				print("Mega Macro: Recovered " .. recovered .. " macros.")

				local leftCount = info.GlobalCount + info.CharacterCount
				if leftCount > 0 then
					print("Mega Macro: " .. leftCount .. " didn't fit and are still on the Inactive tab.")
				end

				if MegaMacro_Frame:IsShown() then
					SetMacroItems()
				end
			end
		end,
		timeout = 0,
		whileDead = true,
		hideOnEscape = true,
		preferredIndex = 3, -- to avoid UI taint
	}

	StaticPopup_Show("MEGAMACRO_RECOVER_MACROS", table.concat(lines, "\n\n"))
end

MegaMacroWindow = {
	ShowRecoveryPrompt = ShowRecoveryPrompt,
	Show = function()
		if MegaMacroConfig_IsWindowDialog() then
			MegaMacro_Frame:SetMovable(false)
			MegaMacro_ToggleWindowModeButton:SetText("Unlock")
			ShowUIPanel(MegaMacro_Frame);
		else
			local relativePoint, x, y = MegaMacroConfig_GetWindowPosition()
			MegaMacro_Frame:SetMovable(true)
			MegaMacro_Frame:SetSize(640, 524)
			MegaMacro_Frame:ClearAllPoints()
			MegaMacro_Frame:SetPoint(relativePoint, x, y)
			MegaMacro_ToggleWindowModeButton:SetText("Lock")
			MegaMacro_Frame:Show()
		end
	end,
	IsOpen = function()
		return IsOpen
	end,
	SaveMacro = function()
		SaveMacro()
	end,
	OnSpecializationChanged = function(oldValue, newValue)
		InitializeTabs()
		SetMacroItems()
	end,
	IsBlockedByCombat = function()
		return IsBlockedByCombat()
	end,
	-- Shows the macro if it's on the open tab, otherwise refreshes whichever tab is open
	ShowMacro = function(macro)
		if IsOpen and SelectedScope ~= 'config' then
			SetMacroItems()

			if macro and MegaMacro.IsOnTab(macro, SelectedScope) then
				SelectMacro(macro)
			end
		end
	end
}

function MegaMacro_OnIconUpdated(macroId, texture)
	if IsOpen then
		if SelectedMacro and SelectedMacro.Id == macroId then
			RefreshSelectedMacroIcon()
		end

		local macroItemsLength = #MacroItems

		for i=1, macroItemsLength do
			if MacroItems[i].Id == macroId then
				local _, _, buttonIcon = GetMacroButtonUI(i)
				buttonIcon:SetTexture(texture)
			end
		end

		UpdateTooltipIfButtonIsHovered(macroId)
	end
end

function MegaMacro_Window_OnLoad()
    -- Global, Class, ClassSpec, Character, CharacterSpec
	PanelTemplates_SetNumTabs(MegaMacro_Frame, 6)
	PanelTemplates_SetTab(MegaMacro_Frame, 1)
	MegaMacroIconEvaluator.OnIconUpdated(function(macroId, texture)
		MegaMacro_OnIconUpdated(macroId, texture)
	end)
end

function MegaMacro_Window_OnShow()
	IsOpen = true
	InitializeTabs()
	InitializeIconListPanel()
	UpdateSearchPlaceholder()
	MegaMacro_FallbackTextureDescription:SetAlpha(0.6)
end

function MegaMacro_Window_OnHide()
	SaveMacro()
	-- A search left over next time would look like missing macros
	MegaMacro_MacroSearchBox:SetText("")
	MegaMacro_MacroSearchBox:ClearFocus()
	IsOpen = false
	SetDropTargetTabsHighlighted(false)
    MegaMacro_PopupFrame:Hide()
	MegaMacroIconNavigator.Release()
end

function MegaMacro_Window_OnDragStop()
	local _, _, relativePoint, xOfs, yOfs = MegaMacro_Frame:GetPoint()
	MegaMacroGlobalData.WindowInfo.RelativePoint = relativePoint
	MegaMacroGlobalData.WindowInfo.X = xOfs
	MegaMacroGlobalData.WindowInfo.Y = yOfs
end

function MegaMacro_FrameTab_OnClick(self)
	local tabIndex = self:GetID()
	local scope = GetScopeFromTabIndex(tabIndex)

	if not HandleReceiveDrag(scope) then
		PanelTemplates_SetTab(MegaMacro_Frame, tabIndex);
		MegaMacro_ButtonScrollFrame:SetVerticalScroll(0)

		if tabIndex == 6 then
			SelectMacro(nil)
			SelectedScope = 'config'
			MegaMacroOptions.Show()
			return
		end

		SelectedScope = scope
		SelectedTabIndex = tabIndex
		MegaMacroOptions.Hide()

		InitializeMacroSlots()
		SetMacroItems()
		InitializeTabs()

	end
end

-- The template's border art is a fixed 20 high, the same as the title bar, so it would cover the bar's edges
function MegaMacro_MacroSearchBox_OnLoad(self)
	SearchBoxTemplate_OnLoad(self)
	self.Left:SetHeight(16)
	self.Middle:SetHeight(16)
	self.Right:SetHeight(16)
end

function MegaMacro_MacroSearchBox_OnTextChanged(self)
	SearchBoxTemplate_OnTextChanged(self)

	local text = string.lower(self:GetText() or "")
	text = string.match(text, "^%s*(.-)%s*$")

	if text ~= SearchText then
		SearchText = text
		ApplySearch()
	end
end

-- Enter goes to the next match, Shift-Enter the one before. The box keeps focus so it can be pressed again.
function MegaMacro_MacroSearchBox_OnEnterPressed(self)
	if IsSearching() then
		StepThroughSearch(IsShiftKeyDown() and -1 or 1)
	else
		self:ClearFocus()
	end
end

-- The first Escape clears the search, the next leaves the box
function MegaMacro_MacroSearchBox_OnEscapePressed(self)
	if self:GetText() ~= "" then
		self:SetText("")
	else
		self:ClearFocus()
	end
end

function MegaMacro_ExportTabButton_OnClick()
	if SelectedScope ~= MegaMacroScopes.Inactive and #MacroItems > 0 then
		SaveMacro()
		local tabName = _G["MegaMacro_FrameTab" .. SelectedTabIndex]:GetText()
		-- In the order the tab shows them
		MegaMacroCodeDialog.ShowTabExport(tabName, MacroItems)
	end
end

function MegaMacro_ImportButton_OnClick()
	MegaMacroCodeDialog.ShowImport(SelectedScope)
end

function MegaMacro_FrameTab_OnReceiveDrag(self)
	local tabIndex = self:GetID()
	local scope = GetScopeFromTabIndex(tabIndex)
	HandleReceiveDrag(scope)
end

function MegaMacro_ButtonContainer_OnLoad()
	CreateMacroSlotFrames(HighestMaxMacroCount)
end

function MegaMacro_ButtonContainer_OnShow()
	InitializeMacroSlots()
	SetMacroItems()
end

function MegaMacro_ButtonContainer_OnReceiveDrag()
	HandleReceiveDrag(SelectedScope)
end

function MegaMacro_MacroButton_OnClick(self)
	if not HandleReceiveDrag(SelectedScope) then
		if self.Macro then
			SelectMacro(self.Macro)
		elseif self.IsNewButton and not IsBlockedByCombat() then
			NewMacro()
		else
			self:SetChecked(false)
		end
	end
end

function MegaMacro_MacroButton_OnEnter(self)
	if self.Macro then
		ShowMacroTooltip(self, self.Macro)
	elseif self.IsBlockedSlot then
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Slot in use", 1, 1, 1)
		GameTooltip:AddLine("Macros on the Inactive tab are taking up this space. Import or delete some of them to free it.", nil, nil, nil, true)
		GameTooltip:Show()
	end
end

function MegaMacro_MacroButton_OnLeave(self)
	GameTooltip:Hide()
end

function MegaMacro_MacroButton_OnDragStart(self)
	if self.Macro then
		PickupMegaMacro(self.Macro)
	end
end

function MegaMacro_MacroButton_OnDragStop(self)
	-- The macro stays on the cursor if it's let go over nothing, so only clear once it's gone
	if GetCursorInfo() ~= "macro" then
		SetDropTargetTabsHighlighted(false)
	end
end

function MegaMacro_MacroButton_OnReceiveDrag(self)
	HandleReceiveDrag(SelectedScope)
end

function MegaMacro_FrameSelectedMacroButton_OnEnter()
	if SelectedMacro then
		ShowMacroTooltip(MegaMacro_FrameSelectedMacroButton, SelectedMacro)
	end
end

function MegaMacro_FrameSelectedMacroButton_OnLeave()
	GameTooltip:Hide()
end

function MegaMacro_FrameSelectedMacroButton_OnDragStart()
	if SelectedMacro then
		PickupMegaMacro(SelectedMacro)
	end
end

function MegaMacro_FrameTextButton_OnClick()
	if SelectedMacro and not SelectedMacro.IsUnmanaged then
		MegaMacro_FrameText:SetFocus();
	end
end

function MegaMacro_TextBox_OnKeyDown(_, key)
	if SelectedMacro then
		if key == "S" and IsControlKeyDown() then
			MegaMacro_SaveButton_OnClick()
			MegaMacro_FrameText:SetFocus()
		end
	end
end

function MegaMacro_TextBox_TextChanged(self)
	local text = MegaMacro_FrameText:GetText()
	if SelectedMacro ~= nil and SelectedMacro.Code ~= text then
		MegaMacro_SaveButton:Enable()
		MegaMacro_CancelButton:Enable()
	else
		MegaMacro_SaveButton:Disable()
		MegaMacro_CancelButton:Disable()
	end

    MegaMacro_FrameCharLimitText:SetFormattedText(
		rendering.CharLimitMessageFormat,
		MegaMacro_FrameText:GetNumLetters(),
		MegaMacroCodeMaxLength)
	-- Set color of text based on length
	if MegaMacro_FrameText:GetNumLetters() > MegaMacroCodeMaxLength then
		MegaMacro_FrameCharLimitText:SetTextColor(1, 0.267, 0.267)
	elseif MegaMacro_FrameText:GetNumLetters() > MegaMacroCodeMaxLengthForNative then
		MegaMacro_FrameCharLimitText:SetTextColor(1, 0.85, 0)
	else
		MegaMacro_FrameCharLimitText:SetTextColor(1,1,1) --0.2, 0.867, 1.0
	end
	-- Limit. Custom hover tooltip
	MegaMacro_FrameCharLimitText:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
		GameTooltip:AddLine("MegaMacro: Character Limit", 1, 1, 1)
		GameTooltip:AddLine("\nMacros over 250 characters rely on custom macro logic. They will not have a dynamic icon if you are not using MegaMacros icon rendering. This option can be set in the config tab.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	MegaMacro_FrameCharLimitText:SetScript("OnLeave", function(self)
		GameTooltip:Hide()
	end)

	ScrollingEdit_OnTextChanged(self, self:GetParent())
	MegaMacroEditorInsights.Refresh()
end

function MegaMacro_CancelButton_OnClick()
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)

	if SelectedMacro ~= nil then
		MegaMacro_FrameText:SetText(SelectedMacro.Code)
	end

	MegaMacro_PopupFrame:Hide()
	MegaMacro_FrameText:ClearFocus()
	MegaMacro_CancelButton:Disable()
end

function MegaMacro_SaveButton_OnClick()
	PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	SaveMacro()
	MegaMacro_PopupFrame:Hide()
	MegaMacro_FrameText:ClearFocus()
end

function MegaMacro_EditButton_OnClick()
	if SelectedMacro ~= nil then
		MegaMacro_PopupEditBox:SetText(SelectedMacro.DisplayName)
		MegaMacro_FallbackTextureCheckBox:SetChecked(SelectedMacro.IsStaticTextureFallback)
		MegaMacro_IconSearchBox:SetText("")
		MegaMacro_DisplayNameLabel:SetText("(#"..SelectedMacro.Id .. ") Display Name")
		MegaMacro_PopupFrame:Show()
		PopupMode = PopupModes.Edit
	end
end

function MegaMacro_BlizMacro_Toggle()
	-- re-initialize macros
	MegaMacroEngine.SafeInitialize()
	-- update macro char length limit
	MegaMacro_InitialiseConfig()
	MegaMacro_FrameCharLimitText:SetFormattedText(
		rendering.CharLimitMessageFormat,
		MegaMacro_FrameText:GetNumLetters(),
		MegaMacroCodeMaxLength)
end



function MegaMacro_EditOkButton_OnClick()
	local enteredText = MegaMacro_PopupEditBox:GetText()
	local isStaticTextureFallback = MegaMacro_FallbackTextureCheckBox:GetChecked()

	if PopupMode == PopupModes.Edit and SelectedMacro ~= nil then
		local selectedMacro = SelectedMacro
		MegaMacro.UpdateDetails(SelectedMacro, enteredText, SelectedIcon, isStaticTextureFallback)
		SetMacroItems()
		SelectMacro(selectedMacro)
	elseif PopupMode == PopupModes.New then
		if IsBlockedByCombat() then
			return
		end

		local createdMacro = MegaMacro.Create(enteredText, SelectedScope, SelectedIcon, isStaticTextureFallback)
		SetMacroItems()
		SelectMacro(createdMacro)

		if createdMacro then
			MegaMacro_FrameText:SetFocus()
		else
			PrintTabIsFull(SelectedScope)
		end
	end

	MegaMacro_PopupFrame:Hide()
end

function MegaMacro_EditOkButton_OnClick_Wrapper()
	MegaMacro_EditOkButton_OnClick()
end

function MegaMacro_EditCancelButton_OnClick()
	if SelectedMacro then
		SelectIcon(SelectedMacro.StaticTexture)
	else
		SelectMacro(MacroItems[1])
	end

	MegaMacro_PopupFrame:Hide()
end

function MegaMacro_EditCancelButton_OnClick_Wrapper()
	MegaMacro_EditCancelButton_OnClick()
end

function MegaMacro_PopupFrame_OnShow()
	MegaMacroIconNavigator.SetSearch(MegaMacro_IconSearchBox:GetText())
end

function MegaMacro_PopupFrame_OnHide()
	MegaMacroIconNavigator.EndSearch()
end

function MegaMacro_PopupFrame_OnUpdate()
	MegaMacroIconNavigator.OnUpdate()

	-- The first slot is always "no icon", followed by the results
	local numMacroIcons = MegaMacroIconNavigator.GetResultCount() + 1;
	local macroPopupIcon, macroPopupButton;
	local macroPopupOffset = FauxScrollFrame_GetOffset(MegaMacro_PopupScrollFrame);
	local index;

	-- Icon list
	for i=1, IconsShown do
		macroPopupButton = _G["MegaMacro_PopupButton"..i];
		macroPopupIcon = _G["MegaMacro_PopupButton"..i.."Icon"];
		index = (macroPopupOffset * IconsPerRow) + i;
		local icon, spellId

		if index == 1 then
			icon = MegaMacroTexture
		elseif index <= numMacroIcons then
			icon, spellId = MegaMacroIconNavigator.GetResult(index - 1)
		end

		if icon then
			macroPopupIcon:SetTexture(icon);
			macroPopupButton.SpellId = spellId
			macroPopupButton:Show();
		else
			macroPopupIcon:SetTexture("");
			macroPopupButton.SpellId = nil
			macroPopupButton:Hide();
		end

		macroPopupButton:SetChecked(icon and SelectedIcon == icon)
	end

	-- Scrollbar stuff
	FauxScrollFrame_Update(MegaMacro_PopupScrollFrame, ceil(numMacroIcons / IconsPerRow) + 1, IconRows, MegaMacro_IconRowHeight );
end

function MegaMacro_PopupButton_OnClick(self)
	local buttonIcon = _G[self:GetName().."Icon"]
	SelectIcon(buttonIcon:GetTexture())
end

function MegaMacro_PopupButton_OnEnter(self)
	if self.SpellId then
		GameTooltip:Hide()
		GameTooltip_SetDefaultAnchor(GameTooltip, UIParent)
		GameTooltip:SetSpellByID(self.SpellId)
		GameTooltip:Show()
	end
end

function MegaMacro_PopupButton_OnLeave(self)
	GameTooltip:Hide()
end

function MegaMacro_ToggleWindowModeButton_OnClick()
	if MegaMacroConfig_IsWindowDialog() then
		local _, _, relativePoint, xOfs, yOfs = MegaMacro_Frame:GetPoint()
		MegaMacroGlobalData.WindowInfo = {
			IsDialog = false,
			RelativePoint = relativePoint,
			X = xOfs,
			Y = yOfs
		}
	else
		MegaMacroGlobalData.WindowInfo = nil
	end

	MegaMacroWindowTogglingMode = true
	HideUIPanel(MegaMacro_Frame)
	MegaMacroWindow.Show()
	MegaMacroWindowTogglingMode = false
end

function MegaMacro_FallbackTextureCheckBox_OnClick()
	RefreshSelectedMacroIcon()
end

function MegaMacro_IconSearchBox_TextChanged()
	UpdateSearchPlaceholder()

	if MegaMacro_PopupFrame:IsShown() then
		MegaMacroIconNavigator.SetSearch(MegaMacro_IconSearchBox:GetText())
	end
end

-- The game only inserts shift-clicked links into its own macro window, so do the same for ours.
-- Everything that can be shift-clicked (spellbook, bags, toys, character page) ends up here.
function MegaMacro_RegisterShiftClicks()
	hooksecurefunc(ChatFrameUtil, "InsertLink", function(text)
		if not text or not MegaMacro_FrameText:HasFocus() then
			return
		end

		local isItem = string.find(text, "item:", 1, true) ~= nil
		local name = isItem and C_Item.GetItemInfo(text) or string.match(text, "%[(.-)%]") or text
		local cursorPosition = MegaMacro_FrameText:GetCursorPosition()
		local isLineStart = cursorPosition == 0 or string.sub(MegaMacro_FrameText:GetText(), cursorPosition, cursorPosition) == "\n"

		if not isLineStart then
			MegaMacro_FrameText:Insert(name)
		elseif not isItem then
			MegaMacro_FrameText:Insert(SLASH_CAST1.." "..name.."\n")
		elseif C_Item.GetItemSpell(text) then
			MegaMacro_FrameText:Insert(SLASH_USE1.." "..name.."\n")
		else
			MegaMacro_FrameText:Insert(SLASH_EQUIP1.." "..name.."\n")
		end
	end)
end
