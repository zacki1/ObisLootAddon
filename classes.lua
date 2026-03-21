---@meta classes
---@class roster<guid, player>: {[string]: player}

---@class roll
---@field player player
---@field roll integer
---@field rollArt string

---@class tradeInfo
---@field itemLink string
---@field winnerGuid string
---@field traded boolean
---@field tradedAt string?

---@class itemRoll
---@field count integer
---@field rolls roll[]
---@field gewinner roll[]
---@field traded {[string]: string}?
---@field isToken boolean?

---@class itemDict<itemLink, itemroll>: { [string]: itemRoll}


---@class id
---@field id integer
---@field raidId string?  -- Weekly reset ID (e.g. "W-2026-03-18")
---@field items itemDict
---@field rerollArchive itemDict
---@field roster roster

---@class player
---@field name string
---@field realm string
---@field guid string
---@field class string
---@field coloredName string
---@field isMain boolean

---@class syncWinnersPayload
---@field type "WINNERS"
---@field raidId string
---@field itemLink string
---@field count integer
---@field gewinner roll[]
---@field traded {[string]: string}?

---@class syncFullPayload
---@field type "FULL_SYNC"
---@field raidId string
---@field items itemDict

---@class syncRequestPayload
---@field type "SYNC_REQUEST"
---@field raidId string

---@class tokenPlayerInfo
---@field eligible boolean
---@field setPieces integer

---@class lootPoolEntry
---@field rollIDs integer[]
---@field count integer
---@field preSelections {[string]: string}
---@field isToken boolean?
---@field setName string?
---@field tokenInfo {[string]: tokenPlayerInfo}?

---@class lootPool: {[string]: lootPoolEntry}

---@class preRollPayload
---@field type "PRE_ROLL"
---@field raidId string
---@field itemLink string
---@field playerGuid string
---@field playerName string
---@field selection string

---@class rollStartPayload
---@field type "ROLL_START"
---@field raidId string
---@field itemLink string

---@class preRollSyncPayload
---@field type "PRE_ROLL_SYNC"
---@field raidId string
---@field lootPool {[string]: {preSelections: {[string]: string}}}

---@class lootMasterPayload
---@field type "LOOT_MASTER"
---@field raidId string
---@field active boolean
---@field playerName string
