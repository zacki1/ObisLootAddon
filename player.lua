---@class player
local Player = ObisLootAddon.Player

---Adds the player to the main roster list if not already in it
---@param player player
function ObisLootAddon:AddToMainRoster(player)
    if player.unresolved then return end
    local saved = ObisLootAddonDB.MainRoster[player.guid]
    if not saved or not saved.name then
        ObisLootAddonDB.MainRoster[player.guid] = player
    end
end

---@return string playername
function Player:GetName() return self.name end
---@return string realmName
function Player:GetRealm() return self.realm end
---@return string class
function Player:GetClass() return self.class end
---@return string GUID
function Player:GetGUID() return self.guid end
---@return string coloredName
function Player:CreateColoredName()
    local color = RAID_CLASS_COLORS[self.class or "PRIEST"] or RAID_CLASS_COLORS.PRIEST
    return color:WrapTextInColorCode(self.name or "Unbekannt") --[[@as string]]
end
---Returns playername in class color. If not saved already creates it
---@return string coloredName
function Player:GetColoredName()
    if not self.coloredName then self.coloredName = self:CreateColoredName() end
    return self.coloredName
end



local PLAYER_MT = {
	__index = Player,
	--- @param self player
	__tostring = function(self) return self.name end,
	--- @param a player|string
	--- @param b player|string
	__eq = function(a, b)
		if a.guid and b.guid then return a.guid == b.guid end
		return a == b end,
}


---Returns the player from the main roster or creates a new one.
---The client only knows name and class of players it has seen. For everyone else
---the data in `fallback` is used, so the result always has a displayable name.
---@param playerid string? GUID or character name
---@param fallback {name: string?, class: string?, realm: string?, guid: string?, isMain: boolean?}?
---@return player? player nil if the player cannot be identified at all
function ObisLootAddon:GetPlayer(playerid, fallback)
    if type(playerid) ~= "string" then return nil end

    local player = ObisLootAddonDB.MainRoster[playerid]
    if player and player.name then
        return setmetatable(player, PLAYER_MT)
    end

    -- Decide if input is a name or guid
    local guid
    if strmatch(playerid, "^Player%-%d+%-%x+$") then
        guid = playerid
    elseif strmatch(playerid, "^%d+%-%x%x%x%x%x%x%x%x$") then
        -- GUID without "Player-"
        guid = "Player-" .. playerid
    else
        local name = strmatch(playerid, "|cff%x%x%x%x%x%x(.-)|r") or Ambiguate(playerid, "none")
        guid = UnitGUID(name)
    end

    fallback = fallback or self.currentId.roster[playerid] or {}
    guid = guid or fallback.guid
    if not guid then return nil end

    -- Resolved from a name: prefer the saved entry, it knows main/alt
    local saved = ObisLootAddonDB.MainRoster[guid]
    if saved and saved.name then
        return setmetatable(saved, PLAYER_MT)
    end

    local _, class, _, _, _, name, realm = GetPlayerInfoByGUID(guid)
    if realm == "" then realm = GetRealmName() end
    local isMain = true
    if saved and saved.isMain ~= nil then
        isMain = saved.isMain
    elseif fallback.isMain ~= nil then
        isMain = fallback.isMain
    end
    return setmetatable({
        guid   = guid,
        name   = name or fallback.name or "Unbekannt",
        class  = class or fallback.class,
        realm  = realm or fallback.realm,
        isMain = isMain,
        -- Never save placeholder names in the main roster
        unresolved = not (name or fallback.name) or nil,
    }, PLAYER_MT)
end
