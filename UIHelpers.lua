--- UIHelpers.lua - Shared styling constants and factory functions for the UI overhaul.
--- Operates on raw WoW frames (widget.frame), not AceGUI widget objects.

local _, addon = ...
local UIHelpers = {}
ObisLootAddon.UIHelpers = UIHelpers

--- Color palette
UIHelpers.Colors = {
    MS      = { r = 0.91, g = 0.27, b = 0.38 },  -- #e94560
    OS      = { r = 0.33, g = 0.66, b = 0.71 },  -- #53a8b6
    TMog    = { r = 0.88, g = 0.69, b = 1.00 },  -- #e0b0ff
    Pass    = { r = 0.65, g = 0.65, b = 0.65 },  -- #a6a6a6
    Traded  = { r = 0.18, g = 0.80, b = 0.44 },  -- #2ecc71
    Rolling = { r = 1.00, g = 0.82, b = 0.00 },  -- #ffd100
    Boss    = { r = 0.77, g = 0.12, b = 0.23 },  -- #c41e3a
    Trade   = { r = 0.90, g = 0.49, b = 0.13 },  -- #e67e22
    TradeOOR= { r = 0.91, g = 0.30, b = 0.24 },  -- #e74c3c
    Border  = { r = 1.00, g = 1.00, b = 1.00, a = 0.10 },
    BG      = { r = 0.00, g = 0.00, b = 0.00, a = 0.85 },
    BGLight = { r = 1.00, g = 1.00, b = 1.00, a = 0.04 },
    Text    = { r = 0.80, g = 0.80, b = 0.80 },
    TextDim = { r = 0.60, g = 0.60, b = 0.60 },
}

--- Roll art to color key mapping
UIHelpers.RollArtColor = {
    mainspec = "MS",
    offspec  = "OS",
    transmog = "TMog",
}

--- Backdrop table for dark semi-transparent frames
UIHelpers.BACKDROP_DARK = {
    bgFile   = "Interface\\BUTTONS\\WHITE8X8",
    edgeFile = "Interface\\BUTTONS\\WHITE8X8",
    edgeSize = 1,
}

--- Backdrop table for item rows (lighter)
UIHelpers.BACKDROP_ROW = {
    bgFile   = "Interface\\BUTTONS\\WHITE8X8",
    edgeFile = "Interface\\BUTTONS\\WHITE8X8",
    edgeSize = 1,
}

--- Backdrop for buttons
UIHelpers.BACKDROP_BUTTON = {
    bgFile   = "Interface\\BUTTONS\\WHITE8X8",
    edgeFile = "Interface\\BUTTONS\\WHITE8X8",
    edgeSize = 1,
}

---Apply the dark styled backdrop to a raw WoW frame.
---@param frame Frame
---@param opts? {bg?: table, border?: table, backdrop?: table}
function UIHelpers.ApplyDarkBackdrop(frame, opts)
    opts = opts or {}
    local bg = opts.bg or UIHelpers.Colors.BG
    local border = opts.border or UIHelpers.Colors.Border
    local backdrop = opts.backdrop or UIHelpers.BACKDROP_DARK

    if frame.SetBackdrop then
        frame:SetBackdrop(backdrop)
        frame:SetBackdropColor(bg.r, bg.g, bg.b, bg.a or 0.85)
        frame:SetBackdropBorderColor(border.r, border.g, border.b, border.a or 0.10)
    end
end

---Apply a lighter row backdrop to a raw WoW frame.
---@param frame Frame
---@param opts? {bg?: table, border?: table}
function UIHelpers.ApplyRowBackdrop(frame, opts)
    opts = opts or {}
    local bg = opts.bg or UIHelpers.Colors.BGLight
    local border = opts.border or UIHelpers.Colors.Border

    if frame.SetBackdrop then
        frame:SetBackdrop(UIHelpers.BACKDROP_ROW)
        frame:SetBackdropColor(bg.r, bg.g, bg.b, bg.a or 0.04)
        frame:SetBackdropBorderColor(border.r, border.g, border.b, border.a or 0.08)
    end
end

---Create a colored accent bar (Texture) on the left edge of a frame.
---@param frame Frame
---@param color? table {r, g, b}
---@return Texture
function UIHelpers.CreateAccentBar(frame, color)
    color = color or UIHelpers.Colors.Boss
    local bar = frame:CreateTexture(nil, "ARTWORK")
    bar:SetColorTexture(color.r, color.g, color.b, 1)
    bar:SetWidth(4)
    bar:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    bar:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    return bar
end

---Create a FontString with pulsing alpha animation.
---@param parent Frame
---@param text string
---@param color? table {r, g, b}
---@return FontString
function UIHelpers.CreatePulsingText(parent, text, color)
    color = color or UIHelpers.Colors.Rolling
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetText(text)
    fs:SetTextColor(color.r, color.g, color.b)

    local ag = fs:CreateAnimationGroup()
    ag:SetLooping("BOUNCE")
    local fade = ag:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.3)
    fade:SetDuration(0.75)
    fade:SetSmoothing("IN_OUT")
    ag:Play()

    fs._animGroup = ag
    return fs
end

local BUTTON_PADDING = 4
local ACE_BUTTON_PADDING = 15  -- set by the AceGUI button constructor

local function SetButtonPadding(button, padding, wordWrap)
    button.text:ClearAllPoints()
    button.text:SetPoint("TOPLEFT", padding, -1)
    button.text:SetPoint("BOTTOMRIGHT", -padding, 1)
    button.text:SetWordWrap(wordWrap)
end

local buttonHighlights = {}  -- button frame -> texture, kept because frames are reused

---Reduce the text padding of a narrow AceGUI button and keep its label on one line.
---AceGUI shares its buttons with other addons, so everything is undone on release.
---@param button AceGUIButton
function UIHelpers.CompactButton(button)
    SetButtonPadding(button, BUTTON_PADDING, false)
    button:SetCallback("OnRelease", function(widget)
        SetButtonPadding(widget, ACE_BUTTON_PADDING, true)
        widget.frame:SetAlpha(1)
        if buttonHighlights[widget.frame] then buttonHighlights[widget.frame]:Hide() end
    end)
end

---Mark a compact button as the chosen one of a group, or remove the mark.
---@param button AceGUIButton must have been passed to CompactButton
---@param color table? {r, g, b}, nil removes the mark
function UIHelpers.HighlightButton(button, color)
    local texture = buttonHighlights[button.frame]
    if not color then
        if texture then texture:Hide() end
        return
    end
    if not texture then
        texture = button.frame:CreateTexture(nil, "BORDER")
        texture:SetPoint("TOPLEFT", 3, -3)
        texture:SetPoint("BOTTOMRIGHT", -3, 3)
        buttonHighlights[button.frame] = texture
    end
    texture:SetColorTexture(color.r * 0.7, color.g * 0.7, color.b * 0.7, 1)
    texture:Show()
end

local ACE_MIN_WIDTH, ACE_MIN_HEIGHT = 400, 200  -- set by the AceGUI frame constructor

---Prepare an AceGUI window: remember size and position and close with Escape.
---Keep the AceGUI frame strata: its containers have a fixed one, so changing only
---the window puts frame and content on different layers. AceGUI shares its frames with other addons, so
---everything it does not reset itself is undone on release.
---@param window AceGUIFrame
---@param name string global frame name, also the key of the saved position
---@param size {width: number, height: number, minWidth: number, minHeight: number} defaults
---@param onRelease fun()? undo further changes to the frame
function UIHelpers.SetupWindow(window, name, size, onRelease)
    ObisLootCharDB.windows = ObisLootCharDB.windows or {}
    local status = ObisLootCharDB.windows[name] or {}
    ObisLootCharDB.windows[name] = status
    status.width = math.max(status.width or size.width, size.minWidth)
    status.height = math.max(status.height or size.height, size.minHeight)
    window:SetStatusTable(status)

    local frame = window.frame
    frame:SetResizeBounds(size.minWidth, size.minHeight)
    frame:SetClampedToScreen(true)

    _G[name] = frame
    if not tContains(UISpecialFrames, name) then table.insert(UISpecialFrames, name) end

    window:SetCallback("OnRelease", function()
        frame:SetResizeBounds(ACE_MIN_WIDTH, ACE_MIN_HEIGHT)
        frame:SetClampedToScreen(false)
        _G[name] = nil
        if onRelease then onRelease() end
    end)
end

local RESIZE_SETTLE_DELAY = 0.1  -- seconds without a size change
local RESIZE_SETTLE_FRAMES = 3
local DEFER_KEY = "olaDeferLayout"
local hookedFrames = {}          -- raw frames that already have our resize hook

---Pause or resume the layout of a container and everything in it.
function UIHelpers.SetLayoutPaused(widget, paused)
    if not widget.children then return end
    if paused then widget:PauseLayout() else widget:ResumeLayout() end
    for _, child in ipairs(widget.children) do UIHelpers.SetLayoutPaused(child, paused) end
end

---Lay out a container with "Flow" rows. AceGUI aligns a row by the text heights of
---the previous pass, so a new width needs a second pass to line up correctly.
function UIHelpers.LayoutRows(container)
    container:DoLayout()
    container:DoLayout()
end

---Lay out one row after its content changed. The rows below are anchored to it and
---move along, so the "List" containers around it only need their new height.
---@param row AceGUIContainer
function UIHelpers.LayoutRow(row)
    UIHelpers.LayoutRows(row)
    local list = LibStub("AceGUI-3.0"):GetLayout("List")
    local parent = row.parent
    while parent and parent.LayoutFunc == list do
        local height = 0
        for _, child in ipairs(parent.children) do
            height = height + (child.frame.height or child.frame:GetHeight() or 0)
        end
        parent:LayoutFinished(nil, height)
        parent = parent.parent
    end
end

---Lay out a window after its size changed. A "Fill" layout does not lay out its child, so descend
---through those until a layout that does.
local function LayoutWindow(widget)
    local fill = LibStub("AceGUI-3.0"):GetLayout("Fill")
    while widget and widget.children do
        if widget.LayoutFunc ~= fill then return UIHelpers.LayoutRows(widget) end
        widget:DoLayout()
        widget = widget.children[1]
    end
end

---Lay out an AceGUI window only once after resizing. By default every container
---lays out all its rows on each step of the drag, which freezes the game.
---AceGUI reuses frames and hooks cannot be removed, so each frame is hooked once
---and the hook only acts while the window has our user data (cleared on release).
---@param window AceGUIFrame
function UIHelpers.DeferLayoutOnResize(window)
    window:SetUserData(DEFER_KEY, {})
    local rawFrame = window.frame
    if hookedFrames[rawFrame] then return end
    hookedFrames[rawFrame] = true

    local watcher = CreateFrame("Frame")
    watcher:Hide()
    local state, quietTime, quietFrames

    watcher:SetScript("OnUpdate", function(_, elapsed)
        -- Closed, or closed and reused, in the meantime
        if window:GetUserData(DEFER_KEY) ~= state then
            watcher:Hide()
            return
        end
        quietTime, quietFrames = quietTime + elapsed, quietFrames + 1
        -- Count frames too: one slow frame can take longer than the delay
        if quietTime < RESIZE_SETTLE_DELAY or quietFrames < RESIZE_SETTLE_FRAMES
            or IsMouseButtonDown("LeftButton") then
            return
        end
        watcher:Hide()
        UIHelpers.SetLayoutPaused(window, false)
        LayoutWindow(window)
    end)

    rawFrame:HookScript("OnSizeChanged", function()
        state = window:GetUserData(DEFER_KEY)
        if not state then return end
        quietTime, quietFrames = 0, 0
        UIHelpers.SetLayoutPaused(window, true)
        watcher:Show()
    end)
end

---Format a roll value as a colored string based on roll art.
---@param roll number? nil or 0 if the winner was assigned without a roll
---@param rollArt string
---@return string
function UIHelpers.FormatRollBadge(roll, rollArt)
    local colorKey = UIHelpers.RollArtColor[rollArt] or "MS"
    local c = UIHelpers.Colors[colorKey]
    local label = rollArt == "mainspec" and "MS" or rollArt == "offspec" and "OS" or "TMog"
    if (roll or 0) > 0 then label = label .. " " .. roll end
    return UIHelpers.Colorize(label, c)
end

---Show an important message in the middle of the screen, with a sound. The chat
---gets it too, there the item can be clicked.
---@param text string
---@param isWin boolean? play the loot sound
function ObisLootAddon:ShowNotice(text, isWin)
    self:Print(text)
    RaidNotice_AddMessage(RaidWarningFrame, text, ChatTypeInfo["RAID_WARNING"])
    PlaySound(isWin and SOUNDKIT.UI_EPICLOOT_TOAST or SOUNDKIT.RAID_WARNING)
end

---Get a hex color string for a color table.
---@param color table {r, g, b}
---@return string e.g. "ff00ff"
function UIHelpers.ColorToHex(color)
    return string.format("%02x%02x%02x",
        math.floor(color.r * 255), math.floor(color.g * 255), math.floor(color.b * 255))
end

---Wrap text in a WoW color escape.
---@param text string
---@param color table {r, g, b}
---@return string
function UIHelpers.Colorize(text, color)
    return "|cff" .. UIHelpers.ColorToHex(color) .. text .. "|r"
end

---Get the item quality color as an {r,g,b} table from an item link.
---@param itemLink string
---@return table {r, g, b}
function UIHelpers.GetItemQualityColor(itemLink)
    local _, _, quality = GetItemInfo(itemLink)
    if quality then
        local r, g, b = GetItemQualityColor(quality)
        return { r = r, g = g, b = b }
    end
    return { r = 0.62, g = 0.62, b = 0.62 } -- grey fallback
end
