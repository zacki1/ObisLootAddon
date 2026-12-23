---@meta classes
---@class roster<guid, player>: {[string]: player}

---@class roll
---@field player player
---@field roll integer
---@field rollArt string
---@field traded string?        -- date this copy was handed over
---@field variantLink string?   -- assigned variant link (nil for single-variant items)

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
---@field drawCandidates roll[]?     -- players tied after a draw, waiting for a reroll
---@field rerollCandidates roll[]?   -- players allowed to roll in the running reroll
---@field isToken boolean
---@field bossName string?          -- encounter name from ENCOUNTER_END
---@field difficulty integer?       -- instance difficulty the item dropped on
---@field variants itemVariant[]?   -- variant links when grouped (nil for single items)
---@field present {[string]: boolean}? -- guids of the raid members at the drop, local only

---@class itemDict<itemLink, itemroll>: { [string]: itemRoll}


---@class id
---@field id integer
---@field raidId string?  -- Weekly reset ID (e.g. "W-2026-03-18")
---@field items itemDict
---@field rerollArchive itemDict
---@field roster roster
---@field dropOrder string[]?       -- itemLinks in detection order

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
---@field bossName string?           -- NEW: boss name for item creation on receiver
---@field difficulty integer?
---@field isToken boolean?
---@field variants itemVariant[]?    -- variant data for grouped items
---@field closed boolean?            -- roll has ended, remove the item from the loot pool
---@field rolls roll[]?              -- full roll list for expand/collapse display

---@class syncFullPayload
---@field type "FULL_SYNC"
---@field raidId string
---@field items itemDict
---@field dropOrder string[]?        -- NEW: item display order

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
---@field isToken boolean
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
---@field type "ROLL_START"|"REROLL_START"
---@field raidId string
---@field itemLink string
---@field bossName string?
---@field difficulty integer?
---@field guids string[]?            -- REROLL_START: the tied players

---@class preRollSyncPayload
---@field type "PRE_ROLL_SYNC"
---@field raidId string
---@field lootPool {[string]: {preSelections: {[string]: string}}}

---@class lootMasterPayload
---@field type "LOOT_MASTER"
---@field raidId string
---@field active boolean
---@field playerName string

---@class itemVariant
---@field link string           -- Full item link for this specific variant
---@field bonusCount integer    -- Number of bonus IDs (higher = better)

---@class pendingTradeEntry
---@field groupKey string       -- key in currentId.items (for MarkAsTraded)
---@field variantLink string    -- specific item link (for FindItemInBags)
---@field winnerGuid string     -- winner's GUID (for MarkAsTraded)
---@field winner roll           -- winner entry (for MarkAsTraded)
---@field placed boolean?       -- true once the item is in the trade window

---@class candidate
---@field guid string
---@field unknown boolean? Gear not inspected yet
