--- helpers.lua — Shared test utilities for GuildBankLedger busted tests
-- Loaded automatically via .busted config.

local MockWoW = require("spec.mock_wow")
local MockAce = require("spec.mock_ace")

local Helpers = {}

--- Quality color codes (WoW item quality)
local QUALITY_COLORS = {
    [0] = "ff9d9d9d", -- Poor (grey)
    [1] = "ffffffff", -- Common (white)
    [2] = "ff1eff00", -- Uncommon (green)
    [3] = "ff0070dd", -- Rare (blue)
    [4] = "ffa335ee", -- Epic (purple)
    [5] = "ffff8000", -- Legendary (orange)
}

--- Create a mock item link.
-- @param itemID number
-- @param name string
-- @param quality number (0-5, default 1)
-- @return string WoW-style item link
function Helpers.makeItemLink(itemID, name, quality)
    quality = quality or 1
    local color = QUALITY_COLORS[quality] or QUALITY_COLORS[1]
    return "|c" .. color .. "|Hitem:" .. itemID .. "::::::::70:::::|h[" .. name .. "]|h|r"
end

--- Populate a mock guild bank tab with items.
-- @param tabIndex number Tab index (1-based)
-- @param items table Array of { itemID, name, count, quality, locked } (sparse OK, nil = empty slot)
function Helpers.populateTab(tabIndex, items)
    local tab = MockWoW.guildBank.tabs[tabIndex]
    if not tab then
        error("Tab " .. tabIndex .. " does not exist. Call MockWoW.addTab() first.")
    end

    tab.slots = {}
    for slotIndex, item in pairs(items) do
        if item then
            local link = Helpers.makeItemLink(item.itemID or 12345, item.name or "Test Item", item.quality or 1)
            tab.slots[slotIndex] = {
                itemLink = link,
                texture = "Interface\\Icons\\INV_Misc_QuestionMark",
                count = item.count or 1,
                quality = item.quality or 1,
                locked = item.locked or false,
                isFiltered = false,
                itemID = item.itemID or 12345,
            }
        end
    end
end

--- Populate a mock player bag with items (#139).
-- Slot entries mirror the retail C_Container.GetContainerItemInfo table:
-- stackCount, isLocked, isBound, hyperlink, itemID, quality, iconFileID.
-- Defaults follow the real producer: an occupied slot always has a
-- stackCount (>= 1) and boolean lock/bound flags; only hyperlink may be
-- nil (item data not streamed), which tests opt into via noHyperlink.
-- @param bagID number Bag index (0 = backpack, 1-4 bags, 5 reagent bag)
-- @param items table Array of { itemID, name, count, quality, locked,
--   isBound, noHyperlink, link } (sparse OK, nil = empty slot)
-- @param numSlots number|nil Bag size (default 32)
function Helpers.populateBag(bagID, items, numSlots)
    local bag = { numSlots = numSlots or 32, slots = {} }
    MockWoW.bags[bagID] = bag
    for slotIndex, item in pairs(items or {}) do
        if item then
            local link
            if item.noHyperlink then
                link = nil
            elseif item.link then
                link = item.link
            else
                link = Helpers.makeItemLink(item.itemID or 12345,
                    item.name or "Test Item", item.quality or 1)
            end
            bag.slots[slotIndex] = {
                hyperlink = link,
                iconFileID = 134400,
                stackCount = item.count or 1,
                quality = item.quality or 1,
                isLocked = item.locked or false,
                isBound = item.isBound or false,
                itemID = item.itemID or 12345,
            }
        end
    end
end

--- Full reset: clear all mock state and reload the addon.
function Helpers.resetAll()
    MockWoW.reset()
    MockAce.reset()

    -- Production-code global SavedVariable; mock reinstall does not clear it.
    _G.GuildBankLedgerAuditDB = nil

    -- Tests that fail mid-body skip their trailing cleanup, so a leaked CTL
    -- stub would silently flip HasSyncBandwidth for every later test.
    _G.ChatThrottleLib = nil

    -- Clear any previously loaded addon modules
    package.loaded["Core"] = nil
    package.loaded["Logger"] = nil
    package.loaded["Scanner"] = nil
    package.loaded["Categories"] = nil
    package.loaded["Dedup"] = nil
    package.loaded["Ledger"] = nil
    package.loaded["Fingerprint"] = nil
    package.loaded["Sync"] = nil
    package.loaded["UI.Accessibility"] = nil
    package.loaded["UI.FilterBar"] = nil
    package.loaded["UI.ConsumptionView"] = nil
    package.loaded["UI.LedgerView"] = nil
    package.loaded["UI.UI"] = nil
end

--- Initialize mocks (call in before_each).
function Helpers.setupMocks()
    Helpers.resetAll()
    MockWoW.install()
    MockAce.install()
end

--- Safely load a Lua file (no error if file does not exist).
local function safeDofile(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        dofile(path)
    end
end

--- Load the addon modules after mocks are installed.
-- Core and Scanner are required; M2+ modules are loaded if present.
-- @return table The addon object
function Helpers.loadAddon()
    package.loaded["Core"] = nil
    package.loaded["Logger"] = nil
    package.loaded["Scanner"] = nil
    package.loaded["Categories"] = nil
    package.loaded["Dedup"] = nil
    package.loaded["Ledger"] = nil
    package.loaded["Sync"] = nil
    dofile("src/Core.lua")
    dofile("src/Logger.lua")
    safeDofile("src/AuditCapture.lua")
    dofile("src/Scanner.lua")
    safeDofile("src/Categories.lua")
    safeDofile("src/ChatFilters.lua")
    safeDofile("src/Dedup.lua")
    safeDofile("src/Ledger.lua")
    safeDofile("src/ReadProbe.lua")
    safeDofile("src/Fingerprint.lua")
    safeDofile("src/ItemCache.lua")
    safeDofile("src/Sync.lua")
    safeDofile("src/BankLayout.lua")
    safeDofile("src/SortPlanner.lua")
    safeDofile("src/SortExecutor.lua")
    safeDofile("src/Restock.lua")
    -- UI modules (M3+)
    safeDofile("UI/Accessibility.lua")
    safeDofile("UI/FilterBar.lua")
    safeDofile("UI/ConsumptionView.lua")
    safeDofile("UI/LedgerView.lua")
    safeDofile("UI/SyncStatus.lua")
    safeDofile("UI/ChangelogView.lua")
    safeDofile("UI/AboutView.lua")
    safeDofile("UI/LayoutEditor.lua")
    safeDofile("UI/SortView.lua")
    safeDofile("UI/RestockView.lua")
    safeDofile("UI/UI.lua")
    -- Defensive: ensure no test bleed of the dev-build override.
    -- Tests that exercise dev-build behavior set this on the returned instance.
    if MockAce.addon then MockAce.addon._testDevBuild = nil end
    return MockAce.addon
end

--- Get captured print lines.
-- @return table Array of print output strings
function Helpers.getPrints()
    return MockWoW.getPrints()
end

--- Clear captured prints.
function Helpers.clearPrints()
    MockWoW.clearPrints()
end

--- Check if any captured print contains the given substring.
-- @param substring string
-- @return boolean
function Helpers.printContains(substring)
    for _, line in ipairs(MockWoW.prints) do
        if line:find(substring, 1, true) then
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------
-- M2 transaction helpers
---------------------------------------------------------------------------

--- Create a mock item transaction log entry.
-- @param txType string "deposit"|"withdraw"|"move"
-- @param name string Player name
-- @param itemLink string Item link (use makeItemLink)
-- @param count number Stack count
-- @param tab number Source tab index
-- @param destTab number|nil Destination tab (for moves)
-- @param hoursAgo number Hours ago the transaction occurred
-- @return table Transaction entry for mock log
function Helpers.makeTransaction(txType, name, itemLink, count, tab, destTab, hoursAgo)
    hoursAgo = hoursAgo or 0
    return {
        type = txType,
        name = name,
        itemLink = itemLink,
        count = count or 1,
        tab1 = tab or 1,
        tab2 = destTab,
        year = 0,
        month = 0,
        day = math.floor(hoursAgo / 24),
        hour = hoursAgo % 24,
    }
end

--- Create a mock money transaction log entry.
-- These values are what the WoW API hands back, not what gets stored. The API
-- returns "withdrawal" for money where items say "withdraw"; CreateMoneyTxRecord
-- normalizes it. Pass "withdrawal" here when a test needs the real API string.
-- @param txType string "deposit"|"withdrawal"|"repair"|"buyTab"|"depositSummary"
-- @param name string Player name
-- @param amount number Copper amount
-- @param hoursAgo number Hours ago the transaction occurred
-- @return table Money transaction entry for mock log
function Helpers.makeMoneyTransaction(txType, name, amount, hoursAgo)
    hoursAgo = hoursAgo or 0
    return {
        type = txType,
        name = name,
        amount = amount or 0,
        year = 0,
        month = 0,
        day = math.floor(hoursAgo / 24),
        hour = hoursAgo % 24,
    }
end

--- Configure C_Item.GetItemInfoInstant return values for a specific itemID.
-- @param itemID number
-- @param classID number
-- @param subclassID number
function Helpers.setItemInfo(itemID, classID, subclassID)
    MockWoW.itemInfo[itemID] = { classID = classID, subclassID = subclassID }
end

--- Populate a tab's transaction log.
-- @param tab number Tab index
-- @param transactions table Array of transaction entries (from makeTransaction)
function Helpers.addTabTransactions(tab, transactions)
    MockWoW.guildBank.transactionLogs[tab] = transactions
end

--- Populate the money transaction log.
-- @param transactions table Array of money transaction entries (from makeMoneyTransaction)
function Helpers.addMoneyTransactions(transactions)
    MockWoW.guildBank.moneyTransactions = transactions
end

-- Export mocks for direct access in tests
Helpers.MockWoW = MockWoW
Helpers.MockAce = MockAce

------------------------------------------------------------------------
-- Driving the mock timer queue (#117)
--
-- Five helpers, each with its own filter rule, and the rule is the whole
-- point: a pump that stops discriminating passes vacuously. Pick by what
-- the test means, not by what happens to make it green.
--
--   fireTimersAt(delay)     exactly one delay, errors on no match
--   timersAt(delay)         counts without firing
--   drainZeroDelayTimers()  delay == 0 only, one hop per round
--   fireZeroDelayRound()    one of those rounds, for work between two hops
--   drainAllTimers()        everything, to empty, bounded
--
-- The sync suite keeps its own beside these in spec/sync_helpers.lua
-- (fireAckTimeout, fireNextChunkDelay, drainSend, fireReceiveTimeout).
-- The difference is QUEUE SEMANTICS, not subject matter: Sync.fireAckTimeout
-- matches an exact delay from a production export and errors on no match,
-- which is fireTimersAt's rule exactly, but it fires only the FIRST match and
-- LEAVES it in the queue, relying on production's own Cancel to retire it.
-- The retry loop in spec/sync_send_spec.lua walks forward past cancelled
-- timers and several sites count #MockWoW.pendingTimers directly, so swapping
-- one family for the other silently changes what those tests observe. They
-- are not interchangeable; do not fold them on the strength of the signature.
--
-- Four traps in the harness, in one place rather than rediscovered per
-- spec. Each has cost a session at least once.
--
--   1. MockWoW.fireTimers SNAPSHOTS the queue and cannot cascade
--      (spec/mock_wow.lua). A self-rescheduling chain needs one call per
--      hop, so a single call looks like a chain that stopped.
--   2. C_Timer.NewTicker inserts into the same MockWoW.pendingTimers as
--      After, so anything that drains to empty also fires the 120s send
--      hard timer and the HELLO heartbeat, aborting the thing under test.
--      That is why the two narrow drains exist.
--   3. Wall-clock gates (INTER_CHUNK_GAP_FLOOR) read MockWoW.serverTime,
--      which nothing advances on its own. A drive-to-completion loop has
--      to move it or it spins on chunk one forever; Sync.drainSend is the
--      one that does, by 2s a round.
--   4. A SPENT timer is not always gone. The sync family marks `t.fired`
--      and leaves the timer in the queue, so anything that only checks
--      `cancelled` counts it as live and fires it again. These helpers
--      skip `fired` for that reason, and they remove what they fire, so
--      the two conventions can be mixed in one spec without a spent ACK
--      timer reading as pending.
------------------------------------------------------------------------

--- The live timers at exactly this delay: uncancelled, unfired, not run yet.
--
-- Takes the delay from a production export rather than a literal. Thirteen
-- spec sites once searched for a hardcoded `timer.delay == 8`, and when the
-- constant moved to 3 every one of them matched nothing and passed anyway.
-- A nil delay is an error rather than a count of zero. Every use of this in an
-- `assert.equals(0, ...)` position would otherwise keep passing the day its
-- constant is renamed or removed, which is that same failure wearing the other
-- face: fireTimersAt guards it by erroring on no match, and a counter that
-- returns a number cannot.
-- @param delay number The delay to match, from the production constant
-- @return number How many are pending
function Helpers.timersAt(delay)
    if delay == nil then
        error("timersAt(nil): the delay constant is missing or renamed", 2)
    end
    local n = 0
    for _, t in ipairs(MockWoW.pendingTimers) do
        if not t.cancelled and not t.fired and t.delay == delay then
            n = n + 1
        end
    end
    return n
end

--- Fire only the timers at exactly this delay, leaving every other one alone.
--
-- Errors when it matches nothing rather than returning quietly, which is what
-- keeps it from being a vacuous pass: a test that means "the step timeout
-- fires" has not tested anything if no such timer was pending.
-- @param delay number The delay to match, from the production constant
-- @return number How many fired
function Helpers.fireTimersAt(delay)
    if delay == nil then
        error("fireTimersAt(nil): the delay constant is missing or renamed")
    end
    local keep, fire = {}, {}
    for _, t in ipairs(MockWoW.pendingTimers) do
        if not t.cancelled and not t.fired and t.delay == delay then
            fire[#fire + 1] = t
        else
            keep[#keep + 1] = t
        end
    end
    -- No level on the error: every caller reaches this through a wrapper that
    -- binds the constant (fireStepTimers and its siblings), so blaming the
    -- caller's line would name the wrapper for all of them. The delay in the
    -- message is what identifies which one refused.
    if #fire == 0 then
        error("no timer pending at delay " .. tostring(delay))
    end
    MockWoW.pendingTimers = keep
    local fired = 0
    for _, t in ipairs(fire) do
        -- Re-checked rather than trusted from the partition above: a callback
        -- may cancel a sibling in the same batch, which production does
        -- routinely (arming a step timer cancels the previous one).
        if not t.cancelled then
            t.callback()
            fired = fired + 1
        end
    end
    return fired
end

--- Drive every pending timer repeatedly until the queue empties or the cap.
--
-- The blunt one, and the right one when a test wants the whole cascade: the
-- sort executor's pump self-reschedules and its end of pass adds settle and
-- scan timers, so a run needs several rounds. Read trap 2 above before
-- reaching for it anywhere a long-lived ticker is pending.
--
-- It returns quietly at the cap, and unlike drainZeroDelayTimers one screen
-- down it deliberately does NOT error there. That difference was measured, not
-- assumed: making it error reds 78 sort executor cases, because a finished run
-- normally leaves something pending (the stall watchdog re-arms, the end of
-- pass schedules a settle and a scan), so an empty queue is not this helper's
-- success condition the way it is for a zero-delay chain. What the caller gets
-- instead is the round count, so a test that does care can assert it came in
-- under the cap.
-- @param maxRounds number|nil Safety cap (default 60)
-- @return number How many rounds ran
function Helpers.drainAllTimers(maxRounds)
    maxRounds = maxRounds or 60
    for round = 1, maxRounds do
        if #MockWoW.pendingTimers == 0 then return round - 1 end
        MockWoW.fireTimers()
    end
    return maxRounds
end

--- Fire pending zero-delay timers until none are left, one round at a time.
--
-- For driving a C_Timer.After(0) work chain, where each hop schedules the next
-- (the sliced serve preparation in src/Sync.lua is the one this was written
-- for). Three things it deliberately does NOT do, each learned from the mock:
--
--   MockWoW.fireTimers is not usable here. It empties the whole queue, so it
--   would also fire the 120s send hard timer and the HELLO heartbeat, aborting
--   the very thing the test is driving. This keeps every other timer in place.
--
--   It snapshots before firing, so a callback that schedules the next hop
--   lands in the queue the NEXT round reads. One round advances a chain by
--   exactly one hop, which is what makes "how many rounds did that take" a
--   meaningful assertion about slicing.
--
--   It stops when a round fires nothing, rather than looping to a fixed count,
--   and errors at the cap instead of returning quietly. A chain that stops
--   advancing is a bug worth failing on, not a test that silently passes.
-- @param maxRounds number|nil Safety cap (default 200)
-- @return number How many rounds actually fired something
function Helpers.drainZeroDelayTimers(maxRounds)
    maxRounds = maxRounds or 200
    for round = 1, maxRounds do
        if Helpers.fireZeroDelayRound() == 0 then return round - 1 end
    end
    error("drainZeroDelayTimers hit its cap of " .. maxRounds
        .. " rounds; the chain is not finishing", 2)
end

--- Fire one round of pending zero-delay timers: one hop of a work chain.
--
-- The single round drainZeroDelayTimers repeats, for a spec that has to do
-- something between two hops (land a receive after the walk has handed its
-- map on, or reset the cache before every tick). Same queue rules: every
-- other timer stays where it is, and a hop scheduled by a callback waits for
-- the next round.
-- @return number How many timers fired
function Helpers.fireZeroDelayRound()
    local keep, toFire = {}, {}
    for _, t in ipairs(MockWoW.pendingTimers) do
        if not t.cancelled and t.delay == 0 then
            toFire[#toFire + 1] = t
        else
            keep[#keep + 1] = t
        end
    end
    MockWoW.pendingTimers = keep
    for _, t in ipairs(toFire) do t.callback() end
    return #toFire
end

return Helpers
