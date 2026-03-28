local AceGUI = LibStub("AceGUI-3.0")
local MainFrame = ObisLootAddon.Interface.MainFrame


function ObisLootAddon:CreateMainFrame()
	local frame = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
	frame:SetCallback("OnClose", function (widget) AceGUI:Release(widget) end)
	frame:SetTitle("Obis Loot Addon")
	frame:SetLayout("Flow")
	frame:SetStatusText("")
---@diagnostic disable-next-line: invisible
	frame.statustext:GetParent():Hide()
	return frame
end
---Add items from a single id to a scroll container, in drop order with boss headings
---@param scroll AceGUIScrollFrame
---@param id id
---@param isCurrent boolean
local function AddItemsToScroll(scroll, id, isCurrent)
	local lastBoss = false  -- use false to distinguish "not set" from nil
	local itemOrder = id.dropOrder and #id.dropOrder > 0 and id.dropOrder

	local function addItem(itemLink, data)
		if type(itemLink) ~= "string" then
			id.items[itemLink] = nil
			return
		end
		-- Boss heading
		local boss = data.bossName
		if boss ~= lastBoss and lastBoss ~= false then
			-- Transition: insert heading or separator
			local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
			heading:SetText(boss or "")
			heading:SetFullWidth(true)
			scroll:AddChild(heading)
		elseif boss and lastBoss == false then
			-- First item with a boss name
			local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
			heading:SetText(boss)
			heading:SetFullWidth(true)
			scroll:AddChild(heading)
		end
		lastBoss = boss

		if #data.gewinner > 0 then
			for _, winner in pairs(data.gewinner) do
				scroll:AddChild(ObisLootAddon:CreateItemListItem(itemLink, winner, isCurrent))
			end
		else
			scroll:AddChild(ObisLootAddon:CreateUnresolvedItem(itemLink, data, isCurrent))
		end
	end

	if itemOrder then
		for _, itemLink in ipairs(itemOrder) do
			local data = id.items[itemLink]
			if data then addItem(itemLink, data) end
		end
	else
		-- Legacy fallback: no dropOrder
		for itemLink, data in pairs(id.items) do
			addItem(itemLink, data)
		end
	end
end

---Create a list of items — shows roll button for unresolved, winner info for resolved
---@param id id
---@param isCurrent boolean
---@return AceGUIContainer
function ObisLootAddon:CreateItemList(id, isCurrent)
	local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
	scroll:SetLayout("Flow")
	scroll:SetFullWidth(true)
	scroll:SetFullHeight(true)
	AddItemsToScroll(scroll, id, isCurrent or false)
	return scroll
end

---Create a combined list of items from all raids
---@return AceGUIContainer
function ObisLootAddon:CreateAllRaidsList()
	local scroll = AceGUI:Create("ScrollFrame") --[[@as AceGUIScrollFrame]]
	scroll:SetLayout("Flow")
	scroll:SetFullWidth(true)
	scroll:SetFullHeight(true)

	-- Current raid first
	if self.currentId.raidId and next(self.currentId.items) then
		local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
		heading:SetText(self.currentId.raidId .. " (aktuell)")
		heading:SetFullWidth(true)
		scroll:AddChild(heading)
		AddItemsToScroll(scroll, self.currentId, true)
	end

	-- Past raids
	for raidId, id in pairs(ObisLootCharDB.History or {}) do
		if raidId ~= (self.currentId.raidId or "") and next(id.items) then
			local heading = AceGUI:Create("Heading") --[[@as AceGUIHeading]]
			heading:SetText(raidId)
			heading:SetFullWidth(true)
			scroll:AddChild(heading)
			AddItemsToScroll(scroll, id, false)
		end
	end

	return scroll
end

local function ChangeWinner(widget, event, index)
	local item = widget:GetUserData("item")
	local gewinner = widget:GetUserData("winner")
	for _, winner in pairs(ObisLootCharDB.Ids[0].items[item].gewinner) do
		if winner.player.guid == gewinner.player.guid then
			winner.player = ObisLootAddon:GetPlayer(widget.list[index])
		end
	end
	ObisLootAddon:SaveId()
	ObisLootAddon:BroadcastWinners(item)
end

local ROLL_ART_LIST = { "mainspec", "offspec", "transmog" }
local ROLL_ART_LABELS = { "MS", "OS", "TMog" }

local function ChangeRollArt(widget, event, index)
	local item = widget:GetUserData("item")
	local gewinner = widget:GetUserData("winner")
	for _, winner in pairs(ObisLootCharDB.Ids[0].items[item].gewinner) do
		if winner.player.guid == gewinner.player.guid then
			winner.rollArt = ROLL_ART_LIST[index]
		end
	end
	ObisLootAddon:SaveId()
	ObisLootAddon:BroadcastWinners(item)
end

---Creates a group widget with the item and the winner
---@param itemLink string
---@param gewinner roll
---@param isCurrent boolean
---@return AceGUISimpleGroup
function ObisLootAddon:CreateItemListItem(itemLink, gewinner, isCurrent)
	local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
	local item = Item:CreateFromItemLink(itemLink)
	local itemText = AceGUI:Create("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
	group:SetRelativeWidth(1)
	group:SetLayout("Flow")
	itemText:SetRelativeWidth(0.24)
	itemText:SetImage(item:GetItemIcon() --[[@as number]])
	itemText:SetText(itemLink)
	itemText:SetFullHeight(false)
	itemText:SetCallback("OnEnter", function (widget)
---@diagnostic disable-next-line: invisible
		GameTooltip:SetOwner(itemText.frame, "ANCHOR_TOP")
		GameTooltip:SetHyperlink(itemLink)
		GameTooltip:Show()
	end
	)
	itemText:SetCallback("OnLeave", function (widget)
		GameTooltip:Hide()
	end)
	local playerText = AceGUI:Create("Dropdown")--[[@as AceGUIDropdown]]
	local player = ObisLootAddon:GetPlayer(gewinner.player.guid)
	local names = ObisLootAddon:GetMemberNamesOfCurrentId()
	playerText:SetLabel("Gewinner: ")
	playerText:SetRelativeWidth(0.24)
	playerText:SetUserData("item", itemLink)
	playerText:SetUserData("winner", gewinner)
	playerText:SetText(player:GetColoredName())
	playerText:SetList(names)
	playerText:SetCallback("OnValueChanged", ChangeWinner)
	if not ObisLootAddon:IsManager() or not isCurrent then
		playerText:SetDisabled(true)
	end

	-- Dynamic pullout size: fits entries but never exceeds main frame
---@diagnostic disable-next-line: invisible, undefined-field
	playerText.button:HookScript("OnClick", function()
---@diagnostic disable-next-line: undefined-field
		if playerText.pullout then
			local listHeight = #names * 24 + 16
---@diagnostic disable-next-line: invisible
			local frameHeight = MainFrame.frame:GetHeight()
---@diagnostic disable-next-line: undefined-field
			playerText.pullout:SetMaxHeight(math.min(listHeight, frameHeight))
---@diagnostic disable-next-line: invisible, undefined-field
			playerText.pullout.frame:SetWidth(math.max(200, playerText.frame:GetWidth()))
		end
	end)

	local rollArtDropdown = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
	rollArtDropdown:SetLabel("Typ:")
	rollArtDropdown:SetRelativeWidth(0.14)
	rollArtDropdown:SetUserData("item", itemLink)
	rollArtDropdown:SetUserData("winner", gewinner)
	rollArtDropdown:SetList(ROLL_ART_LABELS)
	-- Set current value
	for i, art in ipairs(ROLL_ART_LIST) do
		if art == gewinner.rollArt then
			rollArtDropdown:SetValue(i)
			break
		end
	end
	rollArtDropdown:SetCallback("OnValueChanged", ChangeRollArt)
	if not ObisLootAddon:IsManager() or not isCurrent then
		rollArtDropdown:SetDisabled(true)
	end

	local button = AceGUI:Create("Button")--[[@as AceGUIButton]]
	button:SetText("Rolls ausgeben")
	button:SetRelativeWidth(0.14)
	button:SetCallback("OnClick", function() ObisLootAddon:PrintListInChat(itemLink) end)
	if not ObisLootAddon:IsManager() then
---@diagnostic disable-next-line: invisible
		button.frame:Hide()
	end

	group:AddChild(itemText)
	group:AddChild(playerText)
	group:AddChild(rollArtDropdown)
	group:AddChild(button)

	-- Trade controls (manager only)
	if ObisLootAddon:IsManager() then
		local traded = ObisLootAddon:IsTraded(itemLink, gewinner.player.guid)

		if traded then
			local tradedLabel = AceGUI:Create("Label")--[[@as AceGUILabel]]
			tradedLabel:SetText("|cff00ff00Gehandelt|r")
			tradedLabel:SetRelativeWidth(0.20)
			group:AddChild(tradedLabel)
		else
			local tradeButton = AceGUI:Create("Button")--[[@as AceGUIButton]]
			local winnerName = gewinner.player.name

			-- Update range indicator on a ticker
			local function UpdateRangeText()
				local inRange = ObisLootAddon:IsInTradeRange(winnerName)
				if inRange then
					tradeButton:SetText("|cff00ff00●|r Handeln")
				else
					tradeButton:SetText("|cffff0000●|r Handeln")
				end
			end
			UpdateRangeText()

			tradeButton:SetRelativeWidth(0.20)
			tradeButton:SetCallback("OnClick", function()
				ObisLootAddon:StartTrade(winnerName, itemLink)
			end)
			group:AddChild(tradeButton)

			-- Range ticker: update every 2 seconds, cancel on release
			local ticker = C_Timer.NewTicker(2, function()
---@diagnostic disable-next-line: invisible
				if group.frame and group.frame:IsShown() then
					UpdateRangeText()
				end
			end)
			group:SetCallback("OnRelease", function()
				ticker:Cancel()
			end)
		end
	end

	return group
end


---Creates a group for an item that has no winner yet (pending or rolling)
---@param itemLink string
---@param data itemRoll
---@param isCurrent boolean
---@return AceGUISimpleGroup
function ObisLootAddon:CreateUnresolvedItem(itemLink, data, isCurrent)
	local group = AceGUI:Create("SimpleGroup") --[[@as AceGUISimpleGroup]]
	local item = Item:CreateFromItemLink(itemLink)
	group:SetRelativeWidth(1)
	group:SetLayout("Flow")

	local itemText = AceGUI:Create("InteractiveLabel") --[[@as AceGUIInteractiveLabel]]
	itemText:SetRelativeWidth(0.5)
	itemText:SetImage(item:GetItemIcon() --[[@as number]])
	itemText:SetText(itemLink .. (data.count > 1 and " x" .. data.count or ""))
	itemText:SetCallback("OnEnter", function()
---@diagnostic disable-next-line: invisible
		GameTooltip:SetOwner(itemText.frame, "ANCHOR_TOP")
		GameTooltip:SetHyperlink(itemLink)
		GameTooltip:Show()
	end)
	itemText:SetCallback("OnLeave", function()
		GameTooltip:Hide()
	end)
	group:AddChild(itemText)

	if ObisLootAddon:IsManager() and isCurrent then
		-- Manual assignment controls
		local names = ObisLootAddon:GetMemberNamesOfCurrentId()

		local manualRollArt = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
		manualRollArt:SetLabel("Typ:")
		manualRollArt:SetRelativeWidth(0.12)
		manualRollArt:SetList({ "MS", "OS", "TMog" })
		manualRollArt:SetValue(1)  -- default mainspec
		group:AddChild(manualRollArt)

		local manualPlayer = AceGUI:Create("Dropdown") --[[@as AceGUIDropdown]]
		manualPlayer:SetLabel("Gewinner:")
		manualPlayer:SetRelativeWidth(0.20)
		manualPlayer:SetList(names)
		manualPlayer:SetCallback("OnValueChanged", function(widget, _, index)
			local selectedName = widget.list[index]
			local player = ObisLootAddon:GetPlayer(selectedName)
			if not player then return end

			-- Prevent duplicate assignment
			for _, w in ipairs(data.gewinner) do
				if w.player.guid == player.guid then
					ObisLootAddon:Print("Spieler bereits zugewiesen.")
					return
				end
			end

			local rollArts = { "mainspec", "offspec", "transmog" }
			local artIndex = manualRollArt:GetValue() or 1
			table.insert(data.gewinner, {
				player = player,
				roll = 0,
				rollArt = rollArts[artIndex],
			})
			ObisLootAddon:SaveId()
			ObisLootAddon:BroadcastWinners(itemLink)
			ObisLootAddon:ToggleMainFrame()
			ObisLootAddon:ToggleMainFrame()
		end)
		group:AddChild(manualPlayer)

		-- Roll starten button
		local isRolling = self.currentItem == itemLink
		if isRolling then
			local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
			label:SetText("|cffffcc00Würfeln läuft...|r")
			label:SetRelativeWidth(0.18)
			group:AddChild(label)
		else
			local rollBtn = AceGUI:Create("Button") --[[@as AceGUIButton]]
			rollBtn:SetText("Roll starten")
			rollBtn:SetRelativeWidth(0.18)
			rollBtn:SetCallback("OnClick", function()
				self.currentItem = itemLink
				self.currentId.items[itemLink].rolls = {}
				SendChatMessage("Gewürfelt wird für: " .. itemLink, "RAID")
				self:UpdateRollDisplay()
				self:RegisterEvent("CHAT_MSG_SYSTEM")
			end)
			group:AddChild(rollBtn)
		end
	else
		-- Non-manager or historical: just show status
		local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
		if self.currentItem == itemLink then
			label:SetText("|cffffcc00Würfeln läuft...|r")
		else
			label:SetText("Warte auf Roll...")
		end
		label:SetRelativeWidth(0.5)
		group:AddChild(label)
	end

	return group
end

function ObisLootAddon:ToggleMainFrame()
    if not MainFrame or not MainFrame:IsShown() then
        MainFrame = ObisLootAddon:CreateMainFrame()

        -- Raid history selector
        local historyDropdown = AceGUI:Create("Dropdown")--[[@as AceGUIDropdown]]
        historyDropdown:SetLabel("Raid:")
        historyDropdown:SetRelativeWidth(1)

        local historyList = {}
        local historyOrder = {}
        -- "All raids" option first
        historyList["__ALL__"] = "Alle Raids"
        table.insert(historyOrder, "__ALL__")
        -- Current raid
        if self.currentId.raidId then
            historyList[self.currentId.raidId] = self.currentId.raidId .. " (aktuell)"
            table.insert(historyOrder, self.currentId.raidId)
        end
        -- Past raids
        for raidId, _ in pairs(ObisLootCharDB.History or {}) do
            if raidId ~= (self.currentId.raidId or "") then
                historyList[raidId] = raidId
                table.insert(historyOrder, raidId)
            end
        end

        historyDropdown:SetList(historyList, historyOrder)
        historyDropdown:SetValue("__ALL__")

---@diagnostic disable-next-line: invisible, undefined-field
        historyDropdown.button:HookScript("OnClick", function()
---@diagnostic disable-next-line: undefined-field
            if historyDropdown.pullout then
                local listHeight = #historyOrder * 24 + 16
---@diagnostic disable-next-line: invisible
                local frameHeight = MainFrame.frame:GetHeight()
---@diagnostic disable-next-line: undefined-field
                historyDropdown.pullout:SetMaxHeight(math.min(listHeight, frameHeight))
            end
        end)

        -- Persistent wrapper: ReleaseChildren() cleans children without removing
        -- the wrapper itself from MainFrame.children (AceGUI has no RemoveChild).
        local contentArea = AceGUI:Create("SimpleGroup")--[[@as AceGUISimpleGroup]]
        contentArea:SetLayout("Fill")
        contentArea:SetFullWidth(true)
        contentArea:SetFullHeight(true)

        historyDropdown:SetCallback("OnValueChanged", function(_, _, raidId)
            contentArea:ReleaseChildren()
            if raidId == "__ALL__" then
                contentArea:AddChild(self:CreateAllRaidsList())
            else
                local id = ObisLootCharDB.History[raidId] or self.currentId
                local isCurrent = (id == self.currentId)
                contentArea:AddChild(self:CreateItemList(id, isCurrent))
            end
        end)

        MainFrame:AddChild(historyDropdown)

        -- Default: show all raids
        contentArea:AddChild(self:CreateAllRaidsList())
        MainFrame:AddChild(contentArea)
    else
        MainFrame:Release()
    end
end