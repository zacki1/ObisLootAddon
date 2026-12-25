--- SettingsGUI.lua - Settings window, opened with /ola config, the button in the
--- loot panel or a shift click on the minimap button.

local AceGUI = LibStub("AceGUI-3.0")
local UI = ObisLootAddon.UIHelpers

local SETTINGS_SIZE = { width = 420, height = 330, minWidth = 400, minHeight = 300 }

local OPTIONS = {
    {
        key = "isLootMaster", label = "Loot Master Modus", setter = "SetLootMaster", manager = true,
        text = "Du sammelst den Loot automatisch ein und verteilst ihn. Endet beim Verlassen des Raids.",
    },
    {
        key = "tokenHandling", label = "Set-Tokens getrennt zählen", setter = "SetTokenHandling", manager = true,
        text = "Gewonnene Set-Tokens zählen nur bei Set-Tokens, andere Gewinne nur bei anderen Items.",
    },
    {
        key = "autoPass", label = "Auto-Pass", setter = "SetAutoPass",
        text = "Passt automatisch im Loot-Fenster des Spiels, damit der Loot Master alles bekommt. "
            .. "Endet beim Verlassen des Raids.",
    },
}

local window = nil
local checkboxes = {}  -- setting -> checkbox

---Show changes from outside, e.g. if another player becomes loot master.
function ObisLootAddon:RefreshSettings()
    if not window then return end
    local isManager = self:IsManager()
    for _, option in ipairs(OPTIONS) do
        checkboxes[option.key]:SetValue(ObisLootCharDB[option.key])
        checkboxes[option.key]:SetDisabled(option.manager and not isManager or false)
    end
end

function ObisLootAddon:ToggleSettings()
    if window then
        window:Release()
        return
    end

    window = AceGUI:Create("Frame") --[[@as AceGUIFrame]]
    window:SetTitle("Einstellungen")
    window:SetLayout("List")
---@diagnostic disable-next-line: invisible
    window.statustext:GetParent():Hide()
    window:SetCallback("OnClose", function(widget)
        window, checkboxes = nil, {}
        AceGUI:Release(widget)
    end)
    UI.SetupWindow(window, "ObisLootAddonSettings", SETTINGS_SIZE)
---@diagnostic disable-next-line: invisible
    UI.ApplyDarkBackdrop(window.frame)

    for _, option in ipairs(OPTIONS) do
        local checkbox = AceGUI:Create("CheckBox") --[[@as AceGUICheckBox]]
        checkbox:SetLabel(option.label)
        checkbox:SetFullWidth(true)
        checkbox:SetCallback("OnValueChanged", function(_, _, value)
            ObisLootAddon[option.setter](ObisLootAddon, value and true or false)
        end)
        window:AddChild(checkbox)
        checkboxes[option.key] = checkbox

        local text = option.text
        if option.manager then text = text .. " Nur für Raidleiter und Assistenten." end
        local label = AceGUI:Create("Label") --[[@as AceGUILabel]]
        label:SetFullWidth(true)
        label:SetText(UI.Colorize(text, UI.Colors.TextDim) .. "\n ")
        window:AddChild(label)
    end

    local rosterButton = AceGUI:Create("Button") --[[@as AceGUIButton]]
    rosterButton:SetText("Mains und Twinks")
    rosterButton:SetWidth(180)
    rosterButton:SetCallback("OnClick", function() ObisLootAddon:ToggleRosterMainFrame() end)
    window:AddChild(rosterButton)

    self:RefreshSettings()
end
