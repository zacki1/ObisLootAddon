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
    Pass    = { r = 0.40, g = 0.40, b = 0.40 },  -- #666666
    Traded  = { r = 0.18, g = 0.80, b = 0.44 },  -- #2ecc71
    Rolling = { r = 1.00, g = 0.82, b = 0.00 },  -- #ffd100
    Boss    = { r = 0.77, g = 0.12, b = 0.23 },  -- #c41e3a
    Trade   = { r = 0.90, g = 0.49, b = 0.13 },  -- #e67e22
    TradeOOR= { r = 0.91, g = 0.30, b = 0.24 },  -- #e74c3c
    Border  = { r = 1.00, g = 1.00, b = 1.00, a = 0.10 },
    BG      = { r = 0.00, g = 0.00, b = 0.00, a = 0.85 },
    BGLight = { r = 1.00, g = 1.00, b = 1.00, a = 0.04 },
    Text    = { r = 0.80, g = 0.80, b = 0.80 },
    TextDim = { r = 0.33, g = 0.33, b = 0.33 },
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

---Format a roll value as a colored string based on roll art.
---@param roll number
---@param rollArt string
---@return string
function UIHelpers.FormatRollBadge(roll, rollArt)
    local colorKey = UIHelpers.RollArtColor[rollArt] or "MS"
    local c = UIHelpers.Colors[colorKey]
    local label = rollArt == "mainspec" and "MS" or rollArt == "offspec" and "OS" or "TMog"
    return string.format("|cff%02x%02x%02x%s %d|r",
        math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255),
        label, roll)
end

---Format a count badge string (e.g. "3 MS") with appropriate color.
---@param count number
---@param rollArt string "mainspec"|"offspec"|"transmog"
---@return string
function UIHelpers.FormatCountBadge(count, rollArt)
    local colorKey = UIHelpers.RollArtColor[rollArt] or "MS"
    local c = UIHelpers.Colors[colorKey]
    local label = rollArt == "mainspec" and "MS" or rollArt == "offspec" and "OS" or "TMog"
    return string.format("|cff%02x%02x%02x%d %s|r",
        math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255),
        count, label)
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
