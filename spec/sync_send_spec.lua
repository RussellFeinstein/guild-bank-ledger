------------------------------------------------------------------------
-- spec/sync_send_spec.lua — Sync send path
--
-- Split out of spec/sync_spec.lua (#116). Shared plumbing lives in
-- spec/sync_helpers.lua.
------------------------------------------------------------------------

local Helpers = require("spec.helpers")
local MockAce = Helpers.MockAce
local MockWoW = Helpers.MockWoW
local Sync = require("spec.sync_helpers")

local fireAckTimeout = Sync.fireAckTimeout
local fireNextChunkDelay = Sync.fireNextChunkDelay
local fireReceiveTimeout = Sync.fireReceiveTimeout

describe("Sync send path", function()
    local GBL
    local guildData

    local function request(fields) return Sync.request(GBL, fields) end

    before_each(function()
        GBL, guildData = Sync.setup()
    end)

    ---------------------------------------------------------------------------
    -- ACK timer callback behavior
    ---------------------------------------------------------------------------

    describe("ACK timer callback", function()
        it("MAX_RECORDS_PER_CHUNK constant is 4", function()
            assert.equals(4, GBL.SYNC_CHUNK_SIZE)
        end)

        it("ACK timer starts after send callback, not immediately", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Override SendCommMessage to NOT invoke callback
            local storedCallback, storedArg
            local origSend = GBL.SendCommMessage
            GBL.SendCommMessage = function(self, prefix, text, dist, target, prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist, target = target,
                })
                storedCallback = cbFn
                storedArg = cbArg
            end

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "h1",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Count ACK timers — hard timer exists but ACK timer should NOT yet
            local ackTimerCount = 0
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == GBL.SYNC_ACK_TIMEOUT and not timer.cancelled then
                    ackTimerCount = ackTimerCount + 1
                end
            end
            assert.equals(0, ackTimerCount, "ACK timer should not exist before callback")

            -- Now invoke the callback (message fully sent)
            assert.is_not_nil(storedCallback)
            storedCallback(storedArg, 100, 100)

            -- ACK timer should now exist
            ackTimerCount = 0
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == GBL.SYNC_ACK_TIMEOUT and not timer.cancelled then
                    ackTimerCount = ackTimerCount + 1
                end
            end
            assert.equals(1, ackTimerCount, "ACK timer should exist after callback")

            GBL.SendCommMessage = origSend
        end)

        it("ACK timer does not start on partial send progress", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            local storedCallback, storedArg
            local origSend = GBL.SendCommMessage
            GBL.SendCommMessage = function(self, prefix, text, dist, target, prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist, target = target,
                })
                storedCallback = cbFn
                storedArg = cbArg
            end

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "h1",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Invoke callback with partial progress
            storedCallback(storedArg, 50, 1000)

            local ackTimerCount = 0
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == GBL.SYNC_ACK_TIMEOUT and not timer.cancelled then
                    ackTimerCount = ackTimerCount + 1
                end
            end
            assert.equals(0, ackTimerCount, "ACK timer should not exist on partial send")

            -- Complete the send
            storedCallback(storedArg, 1000, 1000)

            ackTimerCount = 0
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == GBL.SYNC_ACK_TIMEOUT and not timer.cancelled then
                    ackTimerCount = ackTimerCount + 1
                end
            end
            assert.equals(1, ackTimerCount, "ACK timer should exist after full send")

            GBL.SendCommMessage = origSend
        end)

        it("ACK entry includes wire-to-ACK latency when wire anchor is set", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Capture + invoke AceComm progress callback so wire anchor is set.
            local storedCallback, storedArg
            local origSend = GBL.SendCommMessage
            GBL.SendCommMessage = function(self, prefix, text, dist, target, prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist, target = target,
                })
                storedCallback = cbFn
                storedArg = cbArg
            end

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "wireack1:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Complete the send so sendChunkTransmittedAt is stamped
            assert.is_not_nil(storedCallback)
            storedCallback(storedArg, 100, 100)

            -- Send the ACK for chunk 1 (which is always logged: first chunk)
            GBL:HandleAck("OfficerB", { chunk = 1 })

            local trail = GBL:GetAuditTrail()
            local ackEntry
            for _, entry in ipairs(trail) do
                if entry.message:find("ACK from") and entry.message:find("chunk 1/") then
                    ackEntry = entry.message
                    break
                end
            end
            assert.is_not_nil(ackEntry, "chunk 1 ACK entry should be logged")
            assert.is_not_nil(ackEntry:find("wire%-to%-ACK="),
                "ACK entry should include wire-to-ACK=: " .. tostring(ackEntry))

            GBL.SendCommMessage = origSend
        end)

        it("hard timeout fires if callback never completes", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Override SendCommMessage to suppress callback entirely
            local origSend = GBL.SendCommMessage
            GBL.SendCommMessage = function(self, prefix, text, dist, target, prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist, target = target,
                })
                -- Do NOT invoke callback
            end

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "h1",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Should be sending
            assert.is_true(GBL:GetSyncStatus().sending)

            -- Find and fire the hard timeout (120s)
            local fired = false
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 120 and not timer.cancelled then
                    timer.callback()
                    fired = true
                    break
                end
            end
            assert.is_true(fired, "hard timeout timer should exist")
            assert.is_false(GBL:GetSyncStatus().sending, "should have aborted")

            GBL.SendCommMessage = origSend
        end)
    end)

    ---------------------------------------------------------------------------
    -- A send-completion callback that outlives its session (#273)
    ---------------------------------------------------------------------------

    describe("late send-completion callback (#273)", function()
        -- AceComm calls back once per ChatThrottleLib piece and nothing can
        -- cancel it, so a chunk still queued when its session is torn down
        -- completes after the teardown. SendCommMessage holds every callback
        -- here instead of firing it, which is what lets a test fire one late.
        local LATE = "transmitted after its session ended"
        local held

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            held = {}
            GBL.SendCommMessage = function(_self, prefix, text, dist, target,
                    _prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist, target = target,
                })
                if cbFn then
                    table.insert(held, { target = target, fn = cbFn, arg = cbArg })
                end
            end
        end)

        local function complete(entry)
            entry.fn(entry.arg, 100, 100)
        end

        local function liveAckTimers()
            return Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT)
        end

        -- Tolerates none, unlike Sync.fireAckTimeout and Helpers.fireTimersAt,
        -- because none is exactly what the fixed code leaves behind.
        local function fireAckTimers()
            MockWoW.serverTime = MockWoW.serverTime + GBL.SYNC_ACK_TIMEOUT + 1
            if liveAckTimers() > 0 then
                Helpers.fireTimersAt(GBL.SYNC_ACK_TIMEOUT)
            end
        end

        local function logLines(fragment)
            local found = {}
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message and entry.message:find(fragment, 1, true) then
                    found[#found + 1] = entry.message
                end
            end
            return found
        end

        local function sentTo(name)
            local n = 0
            for _, m in ipairs(MockAce.sentCommMessages) do
                if m.target == name then n = n + 1 end
            end
            return n
        end

        local function seedOne()
            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "late_cb:0",
            })
        end

        -- Serve OfficerB, end that session with a BUSY, then accept OfficerC,
        -- so a late callback from the first can land in the second.
        local function twoSessions()
            seedOne()
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.equals(1, #held, "fixture: OfficerB's first chunk should be queued")
            GBL:HandleBusy("OfficerB", { reason = "combat" })
            assert.is_false(GBL:GetSyncStatus().sending,
                "fixture: the BUSY should end OfficerB's session")
            GBL:HandleSyncRequest("OfficerC", request{ sinceTimestamp = 0 })
            assert.equals("OfficerC", GBL:GetSyncStatus().sendTarget)
            assert.equals(2, #held, "fixture: OfficerC's first chunk should be queued")
            return held[1], held[2]
        end

        -- Every teardown that can end a send with a chunk still queued.
        local teardowns = {
            { name = "a BUSY from the peer being served", run = function()
                GBL:HandleBusy("OfficerB", { reason = "combat" })
            end },
            { name = "combat", run = function()
                GBL:OnCombatStart()
            end },
            { name = "sync being switched off", run = function()
                GBL:DisableSync()
            end },
            -- Fired through its own handle: 120s is also the HELLO heartbeat's
            -- interval, so matching on the delay can fire the wrong timer.
            { name = "the send hard timeout", run = function()
                local hard = GBL:GetSyncStateForTests().sendHardTimer
                assert.is_not_nil(hard, "fixture: the chunk should arm the hard timeout")
                hard.callback()
            end },
            { name = "the server saying the peer is offline",
              init = function() GBL:InitSync() end,
              run = function()
                local filters = MockWoW.chatMessageFilters["CHAT_MSG_SYSTEM"]
                filters[#filters](nil, "CHAT_MSG_SYSTEM",
                    "No player named 'OfficerB' is currently playing.")
            end },
        }

        for _, case in ipairs(teardowns) do
            it("drops a callback that completes after " .. case.name, function()
                if case.init then case.init() end
                seedOne()
                GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
                assert.equals(1, #held, "fixture: the first chunk should be queued")
                case.run()
                assert.is_false(GBL:GetSyncStatus().sending,
                    "fixture: the teardown should end the send")

                -- Queued for three seconds past its session. The teardown
                -- zeroed the live issue time, so the figure has to come from
                -- the value captured when the chunk was issued.
                MockWoW.serverTime = MockWoW.serverTime + 3
                complete(held[1])

                local state = GBL:GetSyncStateForTests()
                assert.is_nil(state.sendTimer,
                    "no ACK ticker for a session that has ended")
                assert.equals(0, liveAckTimers())
                assert.equals(0, state.sendChunkTransmittedAt)
                assert.equals(0, #logLines("Chunk 1 transmitted ("),
                    "the live-session line would read as part of the next session")
                local lines = logLines(LATE)
                assert.equals(1, #lines)
                assert.truthy(lines[1]:find("(3.00s queue-to-wire)", 1, true), lines[1])
            end)
        end

        -- The likeliest real shape: the same peer asks again after the session
        -- ends, and since both sessions' chunks share ChatThrottleLib's queue
        -- for that peer, the old chunk completes first. Every other case here
        -- serves two different peers, where "same session" and "same peer"
        -- cannot be told apart.
        it("tells a new session with the same peer from the one that ended",
        function()
            seedOne()
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.equals(1, #held, "fixture: the first chunk should be queued")
            GBL:HandleBusy("OfficerB", { reason = "combat" })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending,
                "fixture: OfficerB's second request should be accepted")
            assert.equals(2, #held, "fixture: the new session's chunk should be queued")

            complete(held[1])
            assert.equals(0, liveAckTimers(),
                "the ended session's callback must not install a ticker")

            fireAckTimers()

            local state = GBL:GetSyncStateForTests()
            assert.equals(0, state.sendRetryCount)
            assert.same({}, state.chunkOutcomes[1].retryReasons)
            assert.equals(2, sentTo("OfficerB"), "one chunk per session, no resend")
            assert.equals(1, #logLines(LATE))
        end)

        -- Inside one live session a NACK can queue a second attempt of a chunk
        -- behind the first, and the resend rewrites the live issue time. Each
        -- attempt's line has to measure from its own issue.
        it("measures each attempt's queue time from that attempt's own issue",
        function()
            seedOne()
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.equals(1, #held, "fixture: the first attempt should be queued")

            MockWoW.serverTime = MockWoW.serverTime + 1
            local before = #MockWoW.pendingTimers
            GBL:HandleNack("OfficerB", { chunk = 1 })
            assert.equals(before + 1, #MockWoW.pendingTimers,
                "fixture: the NACK should schedule its resend")
            local resend = MockWoW.pendingTimers[#MockWoW.pendingTimers]
            MockWoW.serverTime = MockWoW.serverTime + 0.5
            resend.callback()
            assert.equals(2, #held, "fixture: the resend should be queued too")

            MockWoW.serverTime = MockWoW.serverTime + 0.5
            complete(held[1])
            complete(held[2])

            local lines = logLines("Chunk 1 transmitted (")
            assert.equals(2, #lines)
            local first, second = 0, 0
            for _, line in ipairs(lines) do
                if line:find("(2.00s queue-to-wire", 1, true) then first = first + 1 end
                if line:find("(0.50s queue-to-wire", 1, true) then second = second + 1 end
            end
            assert.equals(1, first, "the first attempt was queued 2s: " .. table.concat(lines, " | "))
            assert.equals(1, second, "the resend was queued 0.5s: " .. table.concat(lines, " | "))
        end)

        it("starts no ACK timer, retry or resend inside the next session",
        function()
            local late = twoSessions()

            complete(late)
            assert.equals(0, liveAckTimers(),
                "OfficerB's callback must not install a ticker in OfficerC's session")

            fireAckTimers()

            local state = GBL:GetSyncStateForTests()
            assert.is_true(state.sending)
            assert.equals("OfficerC", state.sendTarget)
            assert.equals(1, state.sendChunkIndex)
            assert.equals(0, state.sendRetryCount)
            assert.same({}, state.chunkOutcomes[1].retryReasons,
                "a phantom ackTimeout here lands in chunkFail and p_frag")
            assert.equals(1, sentTo("OfficerC"), "no resend of OfficerC's chunk")
            local lines = logLines(LATE)
            assert.equals(1, #lines)
            assert.truthy(lines[1]:find("OfficerB", 1, true), lines[1])
            assert.falsy(lines[1]:find("OfficerC", 1, true), lines[1])
        end)

        -- More records than one preparation tick covers, so a second session's
        -- preparation is still running when the test acts on it.
        local function seedPastOneTick()
            local BASE_SLOT = 475000
            for i = 1, GBL.SYNC_PREP_RECORDS_PER_TICK + 50 do
                local slot = BASE_SLOT + i
                table.insert(guildData.transactions, {
                    type = "deposit", player = "P" .. i, itemID = 1000, count = 1,
                    tab = 1, timestamp = slot * 3600, scanTime = slot * 3600,
                    scannedBy = "OfficerA", id = "d|" .. slot .. ":0",
                })
            end
            GBL:ResetHashCache()
        end

        it("leaves the next session's preparation to finish and send", function()
            seedPastOneTick()
            Sync.serveRequest(GBL, "OfficerB", request{ sinceTimestamp = 0 })
            assert.equals(1, #held, "fixture: OfficerB's first chunk should be queued")
            GBL:HandleBusy("OfficerB", { reason = "combat" })
            GBL:HandleSyncRequest("OfficerC", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().preparing,
                "fixture: OfficerC's preparation should still be running")

            complete(held[1])
            assert.equals(0, liveAckTimers())
            fireAckTimers()

            assert.is_true(GBL:GetSyncStatus().sending,
                "a dead session's ticker must not free the slot under a preparation")
            local ended = logLines("Send complete to OfficerC")
            assert.equals(0, #ended, ended[1])

            Helpers.drainZeroDelayTimers()
            assert.equals(2, #held, "OfficerC's first chunk should go out")
            assert.equals("OfficerC", held[2].target)
        end)

        -- The callback is not the only thing a dead session leaves scheduled.
        -- The inter-chunk delay an ACK sets, a NACK's resend, the gap floor
        -- and the CTL backoff all call SendNextChunk later with no session of
        -- their own. During the next session's preparation that call finds
        -- the empty chunk list the accept installed.
        it("keeps a dead session's scheduled next chunk out of the next"
            .. " preparation", function()
            seedPastOneTick()
            Sync.serveRequest(GBL, "OfficerB", request{ sinceTimestamp = 0 })
            assert.equals(1, #held, "fixture: OfficerB's first chunk should be queued")
            complete(held[1])
            local before = #MockWoW.pendingTimers
            GBL:HandleAck("OfficerB", { chunk = 1 })
            assert.equals(before + 1, #MockWoW.pendingTimers,
                "fixture: the ACK should schedule the next chunk")
            local stale = MockWoW.pendingTimers[#MockWoW.pendingTimers]
            GBL:HandleBusy("OfficerB", { reason = "combat" })
            GBL:HandleSyncRequest("OfficerC", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().preparing,
                "fixture: OfficerC's preparation should still be running")

            stale.callback()

            assert.is_true(GBL:GetSyncStatus().sending,
                "a dead session's next chunk must not free the slot under a preparation")
            local ended = logLines("Send complete to OfficerC")
            assert.equals(0, #ended, ended[1])

            Helpers.drainZeroDelayTimers()
            assert.equals(2, #held, "OfficerC's first chunk should go out")
            assert.equals("OfficerC", held[2].target)
        end)

        it("leaves the next session's ACK timer and wire anchor in place",
        function()
            local late, current = twoSessions()
            MockWoW.serverTime = MockWoW.serverTime + 1
            complete(current)
            local state = GBL:GetSyncStateForTests()
            local ticker = state.sendTimer
            local stamp = state.sendChunkTransmittedAt
            assert.is_not_nil(ticker,
                "fixture: OfficerC's callback should start its ACK timer")

            MockWoW.serverTime = MockWoW.serverTime + 1
            complete(late)

            assert.equals(ticker, state.sendTimer)
            assert.is_falsy(ticker.cancelled)
            assert.equals(stamp, state.sendChunkTransmittedAt)
            assert.equals(1, liveAckTimers())
        end)
    end)

    ---------------------------------------------------------------------------
    -- Retry logic
    ---------------------------------------------------------------------------

    describe("retry logic", function()
        it("retries same chunk on ACK timeout instead of aborting", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Add tx (fits in 1 chunk with MAX_RECORDS_PER_CHUNK=25)
            for i = 1, 4 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000 + i, id = "h" .. i,
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Should be sending chunk 1
            assert.is_true(GBL:GetSyncStatus().sending)
            local sentBefore = #MockAce.sentCommMessages

            -- Advance time past the inter-chunk gap floor so the retry fires
            -- immediately (in production a retry follows one ACK_TIMEOUT after the last send).
            MockWoW.serverTime = MockWoW.serverTime + 10

            -- Fire ACK timeout — should retry, not abort
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

            assert.is_true(GBL:GetSyncStatus().sending, "should still be sending after retry")
            -- A new SYNC_DATA message should have been sent (the retry)
            assert.is_true(#MockAce.sentCommMessages > sentBefore,
                "retry should send another message")
        end)

        it("aborts after MAX_RETRIES exceeded", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Override SendCommMessage to suppress callback (no ACK possible)
            local origSend = GBL.SendCommMessage
            GBL.SendCommMessage = function(self, prefix, text, dist, target, prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist, target = target,
                })
                -- Simulate immediate transmit so ACK timer starts
                if cbFn then cbFn(cbArg, 100, 100) end
            end

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "h1",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending)

            -- Fire ACK timeout MAX_RETRIES times (should keep retrying).
            -- Advance time between firings so the inter-chunk gap floor is
            -- satisfied for each retry (one ACK_TIMEOUT elapses per retry in production).
            for attempt = 1, GBL.SYNC_MAX_RETRIES do
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                assert.is_true(GBL:GetSyncStatus().sending,
                    "should still be sending after retry " .. attempt)
            end

            -- One more timeout — should abort
            MockWoW.serverTime = MockWoW.serverTime + 10
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
            assert.is_false(GBL:GetSyncStatus().sending,
                "should have aborted after max retries")

            GBL.SendCommMessage = origSend
        end)

        it("resets retry counter on successful ACK", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Enough records to span more than one chunk, so there is a chunk 2
            -- for the reset retry counter to be observed on. Four records fit a
            -- single chunk and always have, which left the second half of this
            -- test firing at a timer that was never there.
            for i = 1, 8 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000 + i, id = "h" .. i,
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending)

            -- Advance past the gap floor so the retry issues immediately.
            MockWoW.serverTime = MockWoW.serverTime + 10

            -- Fire one ACK timeout (retry attempt 1)
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

            -- Advance past the gap floor again BEFORE the ACK, so the chunk 2
            -- send it schedules is not additionally deferred by the gap floor.
            MockWoW.serverTime = MockWoW.serverTime + 10
            GBL:HandleAck("OfficerB", { chunk = 1 })

            -- Chunk 2 goes out on the adaptive inter-chunk delay, not inline.
            fireNextChunkDelay()

            -- Fire ACK timeout for chunk 2 — retry counter should be reset,
            -- so this should retry (not abort)
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
            assert.is_true(GBL:GetSyncStatus().sending,
                "retry counter should have reset — still sending")
        end)
    end)

    ---------------------------------------------------------------------------
    -- ACK timeout target liveness tag (v0.30.2)
    ---------------------------------------------------------------------------

    describe("ACK timeout target liveness", function()
        -- Already the shape #117 wants: a named wrapper over the shared
        -- Sync.fireAckTimeout, where the local part is the intent. The clock
        -- advance is the scenario, a peer that has gone quiet long enough for
        -- the timeout to mean something, not a way of finding the timer.
        local function fireOneAckTimeout()
            MockWoW.serverTime = MockWoW.serverTime + 10
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
        end

        local function findRetryEntry()
            local trail = GBL:GetAuditTrail()
            for _, entry in ipairs(trail) do
                -- Match the distinctive "retrying chunk" substring; the
                -- audit message itself contains an em dash before it
                -- (pre-existing pre-v0.30.2 wording), so don't anchor on that.
                if entry.message:find("retrying chunk", 1, true) then
                    return entry.message
                end
            end
            return nil
        end

        -- Sets up state with target online (HandleSyncRequest gates on
        -- IsGuildMemberOnline via SendSyncWhisper at Sync.lua:222). Tests
        -- that need a different liveness must flip the roster AFTER setup,
        -- before firing the ACK timeout — that mirrors the real-world
        -- scenario of a peer who goes offline mid-stream.
        local function setupSendingState()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            MockWoW.guildRoster = {
                { name = "OfficerB-TestRealm", isOnline = true },
            }
            for i = 1, 4 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000 + i, id = "h" .. i,
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending)
        end

        it("appends target=online when send target is in roster and online", function()
            setupSendingState()
            fireOneAckTimeout()

            local entry = findRetryEntry()
            assert.is_not_nil(entry, "expected an ACK timeout retry entry")
            assert.is_not_nil(entry:match("target=online"),
                "retry entry should include target=online; got: " .. entry)
        end)

        it("appends target=offline when send target goes offline mid-stream", function()
            setupSendingState()
            -- Peer disconnects after we already started sending
            MockWoW.guildRoster = {
                { name = "OfficerB-TestRealm", isOnline = false },
            }
            fireOneAckTimeout()

            local entry = findRetryEntry()
            assert.is_not_nil(entry, "expected an ACK timeout retry entry")
            assert.is_not_nil(entry:match("target=offline"),
                "retry entry should include target=offline; got: " .. entry)
        end)

        it("appends target=unknown when send target leaves the guild mid-stream", function()
            setupSendingState()
            -- Peer drops out of roster entirely — IsGuildMemberOnline returns nil
            MockWoW.guildRoster = {}
            fireOneAckTimeout()

            local entry = findRetryEntry()
            assert.is_not_nil(entry, "expected an ACK timeout retry entry")
            assert.is_not_nil(entry:match("target=unknown"),
                "retry entry should include target=unknown; got: " .. entry)
        end)
    end)

    ---------------------------------------------------------------------------
    -- Inter-chunk gap floor (v0.28.5)
    ---------------------------------------------------------------------------

    describe("inter-chunk gap floor", function()
        it("exposes SYNC_INTER_CHUNK_GAP_FLOOR constant as 1.0", function()
            assert.equals(1.0, GBL.SYNC_INTER_CHUNK_GAP_FLOOR)
        end)

        it("first chunk is not deferred by gap floor", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "gapfloor_first:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- First chunk should have gone out immediately (no prior
            -- lastSendIssuedAt means gap check short-circuits on the > 0 guard).
            local foundSyncData = false
            for _, msg in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(msg.text)
                if ok and data.type == "SYNC_DATA" and data.chunk == 1 then
                    foundSyncData = true
                    break
                end
            end
            assert.is_true(foundSyncData,
                "first chunk should send immediately without gap-floor deferral")
        end)

        it("second chunk issued inside the gap window defers until floor", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            MockWoW.serverTime = 1000

            -- Enough records to need at least 2 chunks at 25/chunk
            for i = 1, 30 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000 + i,
                    id = "gapfloor_second_" .. i .. ":0",
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local function countSyncData()
                local c = 0
                for _, msg in ipairs(MockAce.sentCommMessages) do
                    local ok, data = GBL:Deserialize(msg.text)
                    if ok and data.type == "SYNC_DATA" then c = c + 1 end
                end
                return c
            end
            -- Deliberately NOT folded into Sync.fireNextChunkDelay at #117,
            -- though the two look alike. That one takes the NEWEST match in
            -- 0.05 < delay <= 1.0 and errors on none; this one takes the
            -- OLDEST in 0 < delay <= maxDelay and returns nil, which the two
            -- callers below turn into their own assertion message. This test
            -- is about which of two pending timers fires and in what order,
            -- so the direction is the thing under test rather than an
            -- implementation detail, and swapping it could quietly change
            -- what the case exercises. Left as a test-specific pump on
            -- purpose; the shared family is in spec/helpers.lua.
            local function fireFirstShortTimer(maxDelay)
                for _, timer in ipairs(MockWoW.pendingTimers) do
                    if not timer.cancelled and not timer.fired
                        and timer.delay and timer.delay <= maxDelay
                        and timer.delay > 0 then
                        timer.callback()
                        timer.fired = true
                        return timer.delay
                    end
                end
                return nil
            end

            local afterChunk1 = countSyncData()
            assert.is_true(afterChunk1 >= 1, "chunk 1 should have been sent")

            -- Acknowledge chunk 1 — this schedules a post-ACK SendNextChunk via
            -- GetSyncDelay(). Fire only that timer (not the 120s hard timer)
            -- so we isolate the gap-floor behavior.
            GBL:HandleAck("OfficerB", { chunk = 1 })
            local firedDelay = fireFirstShortTimer(1.0)
            assert.is_not_nil(firedDelay,
                "should have found the post-ACK SendNextChunk timer to fire")

            -- With no time advancement, the deferred timer is still pending
            -- and chunk 2 is NOT yet sent.
            assert.equals(afterChunk1, countSyncData(),
                "chunk 2 should NOT send while still inside the gap window")

            -- Advance past the gap floor and fire the deferred SendNextChunk.
            MockWoW.serverTime = MockWoW.serverTime + 2.0
            local firedDefer = fireFirstShortTimer(1.0)
            assert.is_not_nil(firedDefer,
                "should have found the gap-floor deferral timer to fire")
            assert.is_true(countSyncData() > afterChunk1,
                "chunk 2 should send once gap floor has elapsed")
        end)

        it("ACK-timeout retry does not defer when gap already exceeds floor", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            MockWoW.serverTime = 1000

            -- Suppress auto-callback so we control the ACK timer manually.
            local origSend = GBL.SendCommMessage
            local savedCb, savedArg
            GBL.SendCommMessage = function(_self, prefix, text, dist, target, _prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist, target = target,
                })
                savedCb, savedArg = cbFn, cbArg
            end

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "gapfloor_acktimeout:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Complete the send so the ACK timer is scheduled.
            assert.is_not_nil(savedCb)
            savedCb(savedArg, 100, 100)

            -- Advance past ACK_TIMEOUT; retries from here satisfy gap ≥ floor.
            MockWoW.serverTime = MockWoW.serverTime + 10

            local sentBefore = #MockAce.sentCommMessages
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
            local sentAfter = #MockAce.sentCommMessages
            assert.is_true(sentAfter > sentBefore,
                "ACK-timeout retry should fire immediately when gap > floor")

            GBL.SendCommMessage = origSend
        end)
    end)

    ---------------------------------------------------------------------------
    -- NACK retry
    ---------------------------------------------------------------------------

    describe("NACK retry", function()
        it("NACK is sent with ALERT priority", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up receiver state
            GBL:HandleSyncData("OfficerB", {
                type = "SYNC_DATA", chunk = 1, totalChunks = 3,
                transactions = {{
                    type = "deposit", player = "Thrall-TestRealm",
                    itemID = 12345, count = 5, tab = 1,
                    timestamp = 1000, id = "nacktest:0", _occurrence = 0,
                }},
                moneyTransactions = {},
            })
            MockAce.sentCommMessages = {}

            -- Manually send a NACK
            GBL:SendNack("OfficerB", 2)

            assert.is_true(#MockAce.sentCommMessages >= 1)
            local nackSent = MockAce.sentCommMessages[#MockAce.sentCommMessages]
            assert.equals("ALERT", nackSent.prio,
                "NACK should be sent with ALERT priority")
        end)

        it("receiver sends NACK on chunk timeout instead of aborting", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up receiver state: received chunk 1, waiting for chunk 2.
            -- Requested, since only a session we asked for NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                type = "SYNC_DATA", chunk = 1, totalChunks = 3,
                transactions = {{
                    type = "deposit", player = "X", timestamp = 5000,
                    scanTime = 5000, id = "nack1:0", itemID = 100, count = 1, tab = 1,
                }},
                moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            assert.is_true(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}

            -- Fire the receive timeout — should NACK, not abort
            fireReceiveTimeout()

            assert.is_true(GBL:GetSyncStatus().receiving,
                "should still be receiving after NACK")
            -- Should have sent a NACK message
            assert.is_true(#MockAce.sentCommMessages >= 1)
            local ok, data = GBL:Deserialize(MockAce.sentCommMessages[#MockAce.sentCommMessages].text)
            assert.is_true(ok)
            assert.equals("NACK", data.type)
            assert.equals(2, data.chunk)
        end)

        it("sender re-transmits chunk on NACK receipt", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up sender with 2 chunks
            for i = 1, 8 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000 + i, id = "nk" .. i .. ":0",
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending)

            local sentBefore = #MockAce.sentCommMessages

            -- Send NACK for chunk 1
            GBL:HandleNack("OfficerB", { chunk = 1 })

            -- Advance past the inter-chunk gap floor so the NACK retransmit
            -- satisfies gap >= 1.0s (production NACKs arrive several seconds
            -- after the failed send).
            MockWoW.serverTime = MockWoW.serverTime + 2

            -- Fire the 0.5s delayed re-send
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 0.5 and not timer.fired then
                    timer.callback()
                    timer.fired = true
                    break
                end
            end

            assert.is_true(#MockAce.sentCommMessages > sentBefore,
                "should have re-sent chunk after NACK")
        end)

        it("receiver aborts after MAX_NACK_RETRIES for same chunk", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up receiver: got chunk 1, waiting for chunk 2.
            -- Requested, since only a session we asked for NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                type = "SYNC_DATA", chunk = 1, totalChunks = 3,
                transactions = {{
                    type = "deposit", player = "X", timestamp = 5000,
                    scanTime = 5000, id = "nklim1:0", itemID = 100, count = 1, tab = 1,
                }},
                moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })

            -- Fire timeout MAX_NACK_RETRIES times (with backoff: 20→30→45)
            for attempt = 1, GBL.SYNC_MAX_NACK_RETRIES do
                fireReceiveTimeout()
                if attempt < GBL.SYNC_MAX_NACK_RETRIES then
                    assert.is_true(GBL:GetSyncStatus().receiving,
                        "should still be receiving after NACK attempt " .. attempt)
                end
            end

            -- One more — should abort
            fireReceiveTimeout()
            assert.is_false(GBL:GetSyncStatus().receiving,
                "should have aborted after max NACK retries")
        end)

        it("NACK counter resets on successful chunk receipt", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Receive chunk 1 of a session we asked for: only that kind
            -- NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                type = "SYNC_DATA", chunk = 1, totalChunks = 4,
                transactions = {{
                    type = "deposit", player = "X", timestamp = 5000,
                    scanTime = 5000, id = "nkrst1:0", itemID = 100, count = 1, tab = 1,
                }},
                moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })

            -- Fire timeout twice (2 NACKs sent, with backoff)
            for _ = 1, 2 do
                fireReceiveTimeout()
            end

            -- Now receive chunk 2 — should reset counter
            GBL:HandleSyncData("OfficerB", {
                type = "SYNC_DATA", chunk = 2, totalChunks = 4,
                transactions = {{
                    type = "deposit", player = "X", timestamp = 5001,
                    scanTime = 5001, id = "nkrst2:0", itemID = 101, count = 1, tab = 1,
                }},
                moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })

            -- Fire timeout MAX_NACK_RETRIES times — should still be receiving
            -- because counter was reset (backoff restarts from 20s)
            for _ = 1, GBL.SYNC_MAX_NACK_RETRIES do
                fireReceiveTimeout()
            end
            -- Should still be receiving (counter was reset after chunk 2)
            assert.is_true(GBL:GetSyncStatus().receiving,
                "NACK counter should have reset — still receiving")
        end)

        -- A NACK from someone we are not sending to does not move our send.
        -- Since #320 it is answered with a BUSY rather than ignored, so the
        -- peer stops NACKing a send we are not making.
        it("NACK from wrong sender does not move our send, and draws a BUSY", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up sender
            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "nkign:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            local progress = GBL:GetSyncStatus().sendProgress
            MockAce.sentCommMessages = {}

            -- NACK from wrong sender
            GBL:HandleNack("OfficerC", { chunk = 1 })

            -- Fire any pending timers
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 0.5 and not timer.fired then
                    timer.callback()
                    timer.fired = true
                end
            end

            assert.equals(0, #Sync.messagesOfType(GBL, "SYNC_DATA"),
                "the NACK must not resend OfficerB's chunk")
            assert.equals(progress, GBL:GetSyncStatus().sendProgress)
            local busy = Sync.busySent(GBL)
            assert.equals(1, #busy)
            assert.equals("OfficerC", busy[1].target)
        end)

        it("NACK for out-of-range chunk is ignored", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up sender with 1 chunk
            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "nkoor:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local sentBefore = #MockAce.sentCommMessages

            -- NACK for chunk 0 (invalid)
            GBL:HandleNack("OfficerB", { chunk = 0 })
            -- NACK for chunk 99 (out of range)
            GBL:HandleNack("OfficerB", { chunk = 99 })

            -- Fire any pending timers
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 0.5 and not timer.fired then
                    timer.callback()
                    timer.fired = true
                end
            end

            assert.equals(sentBefore, #MockAce.sentCommMessages)
        end)

        -- Silence at zero chunks means the request itself went missing, so
        -- the thing to repeat is the request. NACKing chunk 1 asks a peer to
        -- retransmit a chunk it never built, and since #320 HandleNack
        -- answers that with BUSY, which would end the receive over a request
        -- that merely went missing. Once chunks are arriving the NACK is
        -- right again.
        it("resends the request when the timeout fires at zero chunks", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 0)
            assert.is_true(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}

            fireReceiveTimeout()

            assert.is_true(GBL:GetSyncStatus().receiving,
                "should still be receiving after the first resend")
            assert.is_true(#MockAce.sentCommMessages >= 1)
            local ok, data = GBL:Deserialize(
                MockAce.sentCommMessages[#MockAce.sentCommMessages].text)
            assert.is_true(ok)
            assert.equals("SYNC_REQUEST", data.type)
        end)

        it("resends with the timestamp the original request used", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 4242)
            MockAce.sentCommMessages = {}

            fireReceiveTimeout()

            local _, data = GBL:Deserialize(
                MockAce.sentCommMessages[#MockAce.sentCommMessages].text)
            assert.equals(4242, data.sinceTimestamp)
        end)

        it("resends a manifest, not an empty request", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            local ts = 80000 * GBL.BUCKET_SECONDS
            table.insert(guildData.transactions, {
                type = "deposit", player = "P", itemID = 1, count = 1, tab = 1,
                timestamp = ts, scanTime = ts, scannedBy = "OfficerA",
                id = "resend_rec:0",
            })

            GBL:RequestSync("OfficerB", 0)
            MockAce.sentCommMessages = {}

            fireReceiveTimeout()

            local _, data = GBL:Deserialize(
                MockAce.sentCommMessages[#MockAce.sentCommMessages].text)
            assert.is_table(data.bucketHashes)
            assert.is_not_nil(data.bucketHashes[80000])
        end)

        it("still NACKs a stall once chunks have started arriving", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 3,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockAce.sentCommMessages = {}

            fireReceiveTimeout()

            local _, data = GBL:Deserialize(
                MockAce.sentCommMessages[#MockAce.sentCommMessages].text)
            assert.equals("NACK", data.type)
            assert.equals(2, data.chunk)
        end)

        it("RequestSync timeout resends and aborts after MAX_NACK_RETRIES", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 0)
            assert.is_true(GBL:GetSyncStatus().receiving)

            for _ = 1, GBL.SYNC_MAX_NACK_RETRIES do
                fireReceiveTimeout()
                assert.is_true(GBL:GetSyncStatus().receiving,
                    "should still be receiving while resends remain")
            end

            -- One more timeout, and the budget is spent
            fireReceiveTimeout()
            assert.is_false(GBL:IsSyncing(),
                "should no longer be syncing after the retry budget is spent")
            assert.is_false(GBL:GetSyncStatus().receiving)
        end)

        it("MAX_RECEIVE_DURATION safety net aborts stuck receive", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 0)
            assert.is_true(GBL:GetSyncStatus().receiving)

            -- Simulate receiving having started long ago by backdating receiveStartTime
            local status = GBL:GetSyncStatus()
            -- Access internal state via GetSyncStatus — need to set it directly
            -- Use a SYNC_DATA chunk to get past initial state, then backdate
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 100,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            assert.is_true(GBL:GetSyncStatus().receiving)

            -- Backdate receiveStartTime to exceed MAX_RECEIVE_DURATION
            GBL:SetReceiveStartTime(
                MockWoW.serverTime - GBL.SYNC_MAX_RECEIVE_DURATION - 1)

            -- Fire timeout — should abort due to duration safety net
            fireReceiveTimeout()
            assert.is_false(GBL:GetSyncStatus().receiving,
                "should abort after MAX_RECEIVE_DURATION exceeded")
        end)
    end)

    ---------------------------------------------------------------------------
    -- A NACK we cannot serve (#320)
    --
    -- A requester whose sender has stopped (a /reload mid-send, the 120s
    -- send-stall teardown, an ACK ladder run out) NACKed into silence for the
    -- whole ladder, 140s. A BUSY ends its receive at the first NACK that
    -- lands. Our live receive source gets one too (#334): the silence it used
    -- to get was for a build that read the word as ending both sessions, and
    -- the v0.43.0 floor keeps every such build out of a session with us.
    ---------------------------------------------------------------------------

    describe("a NACK we cannot serve (#320)", function()
        local function hasLine(needle)
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message and entry.message:find(needle, 1, true) then
                    return true
                end
            end
            return false
        end

        local function dataSent()
            return #Sync.messagesOfType(GBL, "SYNC_DATA")
        end

        --- Serve one peer one record, and hand back a clean slate.
        local function serve(peer)
            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "nkserve:" .. peer,
            })
            GBL:HandleSyncRequest(peer, request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending,
                "the fixture must leave a send running")
            MockAce.sentCommMessages = {}
            GBL:ClearLog("sync")
        end

        --- A receive we asked for, with its first chunk in.
        local function receiveFrom(peer)
            GBL:RequestSync(peer, 0)
            GBL:HandleSyncData(peer, {
                chunk = 1, totalChunks = 3,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            assert.is_true(GBL:GetSyncStatus().receiving,
                "the fixture must leave a receive open")
            MockAce.sentCommMessages = {}
            GBL:ClearLog("sync")
        end

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
        end)

        it("answers with BUSY when we are not sending at all", function()
            GBL:HandleNack("OfficerB", { chunk = 3 })

            local busy = Sync.busySent(GBL)
            assert.equals(1, #busy)
            assert.equals("OfficerB", busy[1].target)
            assert.equals("not-sending", busy[1].reason)
            assert.equals("NORMAL", busy[1].prio)
            assert.is_true(hasLine(
                "NACK from OfficerB for chunk 3, not sending to them - sent BUSY"))
        end)

        it("answers with BUSY while preparing a serve for someone else", function()
            for i = 1, GBL.SYNC_PREP_RECORDS_PER_TICK + 50 do
                local slot = 476000 + i
                table.insert(guildData.transactions, {
                    type = "deposit", player = "P" .. i, itemID = 1000, count = 1,
                    tab = 1, timestamp = slot * 3600, scanTime = slot * 3600,
                    scannedBy = "OfficerA", id = "d|" .. slot .. ":0",
                })
            end
            GBL:ResetHashCache()
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().preparing,
                "the fixture must leave a preparation running")
            MockAce.sentCommMessages = {}

            GBL:HandleNack("OfficerC", { chunk = 1 })

            local busy = Sync.busySent(GBL)
            assert.equals(1, #busy)
            assert.equals("OfficerC", busy[1].target)
            assert.equals("not-sending", busy[1].reason)
            assert.is_true(GBL:GetSyncStatus().preparing,
                "the serve OfficerB asked for goes on")
            assert.equals("OfficerB", GBL:GetSyncStatus().sendTarget)
        end)

        it("answers a peer other than our receive source while we receive", function()
            receiveFrom("OfficerB")

            GBL:HandleNack("OfficerC", { chunk = 2 })

            local busy = Sync.busySent(GBL)
            assert.equals(1, #busy)
            assert.equals("OfficerC", busy[1].target)
            assert.is_true(GBL:GetSyncStatus().receiving,
                "our own receive from OfficerB is untouched")
        end)

        -- A NACK carries the chunk it wants, but the answer does not depend
        -- on it: there is nothing of ours for any chunk to name.
        it("answers a NACK that names no chunk", function()
            GBL:HandleNack("OfficerB", {})

            assert.equals(1, #Sync.busySent(GBL))
        end)

        -- The peer sending to us is answered like anyone else (#334). Its
        -- build reads the word as a refusal of its NACK, so it ends the
        -- receive that NACKed and keeps its send to us, which is why our own
        -- receive from it has to stay open here.
        it("answers our live receive source, and keeps receiving from it", function()
            receiveFrom("OfficerB")

            GBL:HandleNack("OfficerB", { chunk = 2 })

            local busy = Sync.busySent(GBL)
            assert.equals(1, #busy)
            assert.equals("OfficerB", busy[1].target)
            assert.equals("not-sending", busy[1].reason)
            assert.equals("NORMAL", busy[1].prio)
            assert.equals(1, #MockAce.sentCommMessages, "the BUSY and nothing else")
            assert.is_true(GBL:GetSyncStatus().receiving,
                "our own receive from OfficerB stays open")
            assert.equals("OfficerB", GBL:GetSyncStatus().receiveSource)
            assert.is_true(hasLine(
                "NACK from OfficerB for chunk 2, not sending to them - sent BUSY"))
            assert.is_false(hasLine("no BUSY"))
        end)

        it("answers our receive source while we send to someone else", function()
            serve("OfficerC")
            local progress = GBL:GetSyncStatus().sendProgress
            receiveFrom("OfficerB")

            GBL:HandleNack("OfficerB", { chunk = 2 })

            local busy = Sync.busySent(GBL)
            assert.equals(1, #busy)
            assert.equals("OfficerB", busy[1].target)
            assert.equals("not-sending", busy[1].reason)
            assert.is_true(GBL:GetSyncStatus().receiving,
                "our own receive from OfficerB stays open")
            assert.equals(0, dataSent(), "OfficerC's send is not resent")
            assert.equals("OfficerC", GBL:GetSyncStatus().sendTarget)
            assert.equals(progress, GBL:GetSyncStatus().sendProgress)
        end)

        -- The send target is stored canonical; the NACK arrives in whatever
        -- form AceComm gives. Both sides of the compare go through
        -- CanonicalPeerKey, or our own target's NACK reads as a stranger's
        -- and draws the BUSY that ends the receive we are feeding.
        it("knows our send target by its realm-qualified name", function()
            serve("OfficerB")

            GBL:HandleNack("OfficerB-TestRealm", { chunk = 1 })

            assert.equals(0, #Sync.busySent(GBL), "our own target is not told we stopped")
            assert.is_true(hasLine(
                "NACK from OfficerB-TestRealm for chunk 1 - re-transmitting"))
        end)

        -- The #279 rule: a log never claims a BUSY the roster refused.
        it("does not claim a BUSY to a requester gone offline", function()
            MockWoW.guildRoster = {
                { name = "OfficerB-TestRealm", isOnline = false },
            }

            GBL:HandleNack("OfficerB", { chunk = 3 })

            assert.equals(0, #Sync.busySent(GBL))
            assert.is_true(hasLine("NACK from OfficerB for chunk 3, not sending to them"))
            assert.is_false(hasLine("sent BUSY"))
        end)

        -- Our own send target's NACK for a chunk we never built is not this
        -- branch's to answer: the range check ahead of the chunk-owed rule
        -- drops it with one log line and no BUSY (#296).
        it("still ignores our send target's NACK for a chunk out of range", function()
            serve("OfficerB")

            GBL:HandleNack("OfficerB", { chunk = 0 })
            GBL:HandleNack("OfficerB", { chunk = 99 })

            assert.equals(0, #MockAce.sentCommMessages)
        end)
    end)

    ---------------------------------------------------------------------------
    -- A NACK past any chunk we sent (#290)
    --
    -- A NACK for chunk K says the receiver holds chunk K-1. A receiver on a
    -- build before #290 named the chunk by a count of chunks taken, which a
    -- copy put ahead, and the send jumped past chunks it had never sent and
    -- still ended complete. A NACK whose K-1 was never issued cannot be true,
    -- so it is ignored and the ACK ladder carries on. The other direction, a
    -- NACK below the chunk owed, is #296's.
    ---------------------------------------------------------------------------

    describe("a NACK past any chunk we sent (#290)", function()
        local function state() return GBL:GetSyncStateForTests() end

        local function lineWith(needle)
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message and entry.message:find(needle, 1, true) then
                    return entry
                end
            end
            return nil
        end

        --- The SYNC_DATA chunk numbers sent since `mark`, in order.
        local function chunksSentSince(mark)
            local out = {}
            for i = mark + 1, #MockAce.sentCommMessages do
                local ok, data = GBL:Deserialize(MockAce.sentCommMessages[i].text)
                if ok and type(data) == "table" and data.type == "SYNC_DATA" then
                    out[#out + 1] = data.chunk
                end
            end
            return out
        end

        local function liveTimers()
            local n = 0
            for _, t in ipairs(MockWoW.pendingTimers) do
                if not t.cancelled and not t.fired then n = n + 1 end
            end
            return n
        end

        --- A send of three or more chunks, with chunk 1 in flight.
        local function startSend()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            MockWoW.guildRoster = {
                { name = "OfficerB-TestRealm", isOnline = true },
            }
            for i = 1, 12 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000, id = "nackpast_" .. i .. ":0",
                })
            end
            Sync.serveRequest(GBL, "OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending,
                "fixture must reach a live send")
            assert.is_true(#state().sendChunks >= 3, "fixture needs three chunks")
            assert.equals(1, state().sendChunkIndex, "fixture: chunk 1 in flight")
        end

        --- Let a NACK's resend go, clear of the gap floor.
        local function fireResend()
            MockWoW.serverTime = MockWoW.serverTime + 10
            Helpers.fireTimersAt(0.5)
        end

        it("ignores a NACK for a chunk past any it has sent", function()
            startSend()
            local timer = state().sendTimer
            assert.is_truthy(timer, "fixture: chunk 1's ACK timer is armed")
            local timers = liveTimers()
            local mark = #MockAce.sentCommMessages

            GBL:HandleNack("OfficerB", { chunk = 3 })

            assert.equals(1, state().sendChunkIndex, "the send stays on chunk 1")
            assert.equals(timer, state().sendTimer)
            assert.is_false(timer.cancelled, "chunk 1's ACK ladder carries on")
            assert.equals(timers, liveTimers(), "and no resend is scheduled")
            assert.equals(0, state().nacksReceivedDuringSync,
                "a NACK that cannot be true is not counted as one")
            assert.same({}, chunksSentSince(mark))
            local entry = lineWith(
                "NACK from OfficerB for chunk 3, but chunk 2 was never sent - ignored")
            assert.is_truthy(entry, "the refusal must say so in the sync log")
            assert.equals("INFO", entry.level)
        end)

        it("follows a NACK for the chunk after the one in flight", function()
            startSend()
            local mark = #MockAce.sentCommMessages

            GBL:HandleNack("OfficerB", { chunk = 2 })

            assert.is_nil(lineWith("was never sent"),
                "chunk 1 was sent, so a NACK for chunk 2 is a true one")
            fireResend()
            assert.same({ 2 }, chunksSentSince(mark),
                "the receiver holds chunk 1, so chunk 2 goes")
        end)

        it("resends chunk 1 on a NACK for it", function()
            startSend()
            local mark = #MockAce.sentCommMessages

            GBL:HandleNack("OfficerB", { chunk = 1 })

            assert.is_nil(lineWith("was never sent"),
                "a NACK for chunk 1 has no chunk below it to check")
            fireResend()
            assert.same({ 1 }, chunksSentSince(mark))
        end)
    end)

    ---------------------------------------------------------------------------
    -- NACK backoff
    ---------------------------------------------------------------------------

    describe("NACK backoff", function()
        it("computes correct backoff values", function()
            assert.equals(20, GBL._nackBackoff(0))
            assert.equals(30, GBL._nackBackoff(1))
            assert.equals(45, GBL._nackBackoff(2))
            assert.equals(45, GBL._nackBackoff(3))  -- capped at 45
            assert.equals(45, GBL._nackBackoff(10)) -- still capped
        end)

        it("uses progressive delays for successive NACKs", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Receive chunk 1 of 3 (triggers timeout for chunk 2), in a
            -- session we asked for: only that kind NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 3,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })

            -- First timeout should be at 20s (nackCount=0)
            local firstTimer = nil
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if not t.cancelled and t.delay >= 10 then
                    firstTimer = t
                    break
                end
            end
            assert.is_not_nil(firstTimer)
            assert.equals(20, firstTimer.delay)

            -- Fire the first NACK (schedules a new timer with backoff)
            firstTimer.callback()
            local secondTimer = nil
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if not t.cancelled and t.delay >= 10 then
                    secondTimer = t
                    break
                end
            end
            assert.is_not_nil(secondTimer)
            assert.equals(30, secondTimer.delay)
        end)

        it("resets backoff after successful chunk receipt", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Receive chunk 1 of 4, in a session we asked for: only that
            -- kind NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 4,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })

            -- Fire 2 NACKs to advance backoff
            fireReceiveTimeout()
            fireReceiveTimeout()

            -- Receive chunk 2 (resets nackCount)
            GBL:HandleSyncData("OfficerB", {
                chunk = 2, totalChunks = 4,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })

            -- New timeout should be 20s (reset backoff)
            local timer = nil
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if not t.cancelled and t.delay >= 10 then
                    timer = t
                    break
                end
            end
            assert.is_not_nil(timer)
            assert.equals(20, timer.delay)
        end)
    end)

    ---------------------------------------------------------------------------
    -- FPS-adaptive throttling
    ---------------------------------------------------------------------------

    describe("FPS-adaptive throttling", function()
        it("uses slow delay when FPS below threshold", function()
            MockWoW.framerate = 15
            GBL:StartFpsMonitor()

            -- Fire OnUpdate with enough elapsed time
            local frame = MockWoW.frames[#MockWoW.frames]
            local onUpdate = frame:GetScript("OnUpdate")
            assert.is_not_nil(onUpdate)

            -- Advance time past sample interval
            MockWoW.serverTime = MockWoW.serverTime + 2
            onUpdate(frame, 2)

            assert.equals(0.5, GBL:GetSyncDelay())
            GBL:StopFpsMonitor()
        end)

        it("recovers to normal delay when FPS above recover threshold", function()
            MockWoW.framerate = 15
            GBL:StartFpsMonitor()

            local frame = MockWoW.frames[#MockWoW.frames]
            local onUpdate = frame:GetScript("OnUpdate")

            -- Trigger low FPS
            MockWoW.serverTime = MockWoW.serverTime + 2
            onUpdate(frame, 2)
            assert.equals(0.5, GBL:GetSyncDelay())

            -- Recover FPS
            MockWoW.framerate = 30
            MockWoW.serverTime = MockWoW.serverTime + 2
            onUpdate(frame, 2)

            assert.equals(0.1, GBL:GetSyncDelay())
            GBL:StopFpsMonitor()
        end)

        it("FPS monitor starts on sync begin and stops on FinishSending", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            local framesBefore = #MockWoW.frames
            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "fps1:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- FPS frame should have been created
            assert.is_true(#MockWoW.frames > framesBefore,
                "FPS monitor frame should be created on sync start")

            -- Finish sending
            GBL:FinishSending()
            assert.equals(0.1, GBL:GetSyncDelay(),
                "delay should reset to normal after FinishSending")
        end)

        it("HandleAck uses adaptive delay value", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up sending with slow delay
            for i = 1, 8 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000 + i, id = "fps2_" .. i .. ":0",
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Simulate low FPS — manually set delay
            MockWoW.framerate = 10
            local frame = MockWoW.frames[#MockWoW.frames]
            local onUpdate = frame:GetScript("OnUpdate")
            if onUpdate then
                MockWoW.serverTime = MockWoW.serverTime + 2
                onUpdate(frame, 2)
            end
            assert.equals(0.5, GBL:GetSyncDelay())

            -- Send ACK — the scheduled delay should use adaptive value
            GBL:HandleAck("OfficerB", { chunk = 1 })

            -- Verify a one-shot timer was created with the slow delay
            local foundSlowDelay = false
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 0.5 and not timer.fired then
                    foundSlowDelay = true
                    break
                end
            end
            assert.is_true(foundSlowDelay,
                "HandleAck should schedule next chunk with adaptive delay (0.5s)")
        end)
    end)

    describe("ChatThrottleLib awareness", function()
        it("defers SendNextChunk when CTL bandwidth is low", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up CTL with low bandwidth
            _G.ChatThrottleLib = { avail = 100 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl1:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            -- HandleSyncRequest calls SendNextChunk which should defer
            -- No SYNC_DATA sent immediately because CTL bandwidth is low
            local foundSyncData = false
            for _, msg in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(msg.text)
                if ok and data.type == "SYNC_DATA" then
                    foundSyncData = true
                end
            end
            assert.is_false(foundSyncData,
                "should defer SYNC_DATA when CTL bandwidth is low")

            _G.ChatThrottleLib = nil
        end)

        it("sends normally when CTL bandwidth is sufficient", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            _G.ChatThrottleLib = { avail = 1000 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl2:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Should have sent normally (no CTL deferral)
            local trail = GBL:GetAuditTrail()
            local ctlDeferred = false
            for _, entry in ipairs(trail) do
                if entry.message:find("CTL bandwidth low") then
                    ctlDeferred = true
                    break
                end
            end
            assert.is_false(ctlDeferred)
            assert.is_true(#MockAce.sentCommMessages >= 1)

            _G.ChatThrottleLib = nil
        end)

        it("sends normally when ChatThrottleLib is absent", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            _G.ChatThrottleLib = nil
            assert.is_true(GBL:HasSyncBandwidth())

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl3:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(#MockAce.sentCommMessages >= 1)
        end)

        it("graceful fallback when CTL has no avail field", function()
            _G.ChatThrottleLib = {}
            assert.is_true(GBL:HasSyncBandwidth())
            _G.ChatThrottleLib = nil
        end)

        it("defers at avail=300 (below floor threshold of 400)", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            _G.ChatThrottleLib = { avail = 300 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_thresh:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- avail=300 < CTL_BANDWIDTH_MIN=400 floor → should defer
            local foundSyncData = false
            for _, msg in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(msg.text)
                if ok and data.type == "SYNC_DATA" then
                    foundSyncData = true
                end
            end
            assert.is_false(foundSyncData,
                "avail=300 should defer (below 400 floor)")

            _G.ChatThrottleLib = nil
        end)

        it("uses dynamic threshold based on last chunk size", function()
            _G.ChatThrottleLib = { avail = 500 }

            -- Before any chunk sent, lastChunkBytes=0, threshold=max(400,0)=400
            assert.is_true(GBL:HasSyncBandwidth(),
                "avail=500 > floor=400 → should allow")

            -- Simulate a previous chunk being 800 bytes
            GBL._syncState_setLastChunkBytes(800)
            assert.is_false(GBL:HasSyncBandwidth(),
                "avail=500 < dynamic threshold 800 → should defer")

            _G.ChatThrottleLib = { avail = 900 }
            assert.is_true(GBL:HasSyncBandwidth(),
                "avail=900 > dynamic threshold 800 → should allow")

            GBL._syncState_setLastChunkBytes(0)
            _G.ChatThrottleLib = nil
        end)

        it("increments ctlDeferTotal on each deferral", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = { avail = 100 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_counter:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            assert.is_true(GBL:GetCtlDeferTotal() >= 1,
                "ctlDeferTotal should increment on CTL deferral")

            _G.ChatThrottleLib = nil
        end)

        it("rate-limits CTL deferral audit entries", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = { avail = 100 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_ratelimit:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Fire timers repeatedly to simulate multiple deferrals
            for _ = 1, 25 do
                MockWoW.fireTimers()
            end

            -- Count CTL audit entries
            local trail = GBL:GetAuditTrail()
            local ctlEntries = 0
            for _, entry in ipairs(trail) do
                if entry.message:find("CTL low") then
                    ctlEntries = ctlEntries + 1
                end
            end

            -- Should have first 10 verbose + 20th = 11, NOT all 25+
            assert.is_true(ctlEntries <= 15,
                "CTL deferral entries should be rate-limited (got " .. ctlEntries .. ")")

            _G.ChatThrottleLib = nil
        end)

        it("records a drain sample and opens an episode on deferral", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = { avail = 100 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_sample:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local drain = GBL._ctlDrain
            assert.is_true(#drain.samples >= 1, "expected a drain sample")
            local s = drain.samples[#drain.samples]
            assert.equals(100, s.avail)
            assert.is_true(s.threshold >= 400)
            assert.is_not_nil(drain.episodeStart, "expected an open episode")
            assert.equals(1, drain.episodeDefers)
            assert.equals(100, drain.minAvail)

            _G.ChatThrottleLib = nil
        end)

        it("counts overlapping deferral timers without dedup'ing them", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = { avail = 100 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_overlap:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local drain = GBL._ctlDrain
            local pendingAfterFirst = drain.timersPending
            assert.is_true(pendingAfterFirst >= 1)
            local timersBefore = #MockWoW.pendingTimers

            -- A second caller invokes SendNextChunk while the first deferral
            -- timer is still pending: the overlap is COUNTED and the second
            -- timer is STILL scheduled (measurement only, no dedup). Exactly
            -- one new timer is expected because the CTL defer path returns
            -- before any other C_Timer.After site (StartFpsMonitor is an
            -- OnUpdate frame, not a timer).
            GBL:SendNextChunk()
            assert.equals(pendingAfterFirst + 1, drain.timersPending)
            assert.is_true(drain.overlapCount >= 1)
            assert.is_true(drain.overlapTotal >= 1)
            assert.equals(timersBefore + 1, #MockWoW.pendingTimers,
                "second deferral timer must still be scheduled")

            _G.ChatThrottleLib = nil
        end)

        it("emits a CTL recovered summary when bandwidth returns", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = { avail = 100 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_recover:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_not_nil(GBL._ctlDrain.episodeStart)

            -- Bandwidth returns; the pending deferral timer re-enters
            -- SendNextChunk, which should summarize and close the episode.
            -- Relies on MockAce dispatching send callbacks synchronously, so
            -- the episode-close code runs inside this single fireTimers()
            -- (which snapshots pendingTimers and cannot cascade).
            _G.ChatThrottleLib.avail = 4000
            MockWoW.fireTimers()

            local found = false
            for _, entry in ipairs(GBL:GetLog("sync")) do
                if entry.message:find("CTL recovered", 1, true) then
                    found = true
                    break
                end
            end
            assert.is_true(found, "expected a CTL recovered summary line")
            assert.is_nil(GBL._ctlDrain.episodeStart, "episode should be closed")

            _G.ChatThrottleLib = nil
        end)

        it("Sync stats line carries overlapped timers and longest stall", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_stats:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            GBL:HandleAck("OfficerB", { chunk = 1 })
            MockWoW.fireTimers()

            local found = false
            for _, entry in ipairs(GBL:GetLog("sync")) do
                -- Assert the VALUES for the no-CTL case, not just the field
                -- names, so a misplaced counter reset cannot pass unnoticed.
                if entry.message:find("Sync stats: ", 1, true)
                    and entry.message:find("0 overlapped timers", 1, true)
                    and entry.message:find("longest stall 0.0", 1, true) then
                    found = true
                    break
                end
            end
            assert.is_true(found,
                "expected the extended Sync stats line in FinishSending")
        end)

        it("folds a still-open drain episode into the longest stall", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = { avail = 100 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_truncated:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            assert.is_not_nil(GBL._ctlDrain.episodeStart, "expected an open episode")

            -- Mode A shape: the send aborts while CTL is still starved (in
            -- production the 120s sendHardTimer), so SendNextChunk's recovery
            -- block never runs and the episode is open at FinishSending. That
            -- episode is the longest of the session by definition, because it
            -- is the one that ended it.
            MockWoW.serverTime = MockWoW.serverTime + 12
            GBL:FinishSending()

            local stats, truncated
            for _, entry in ipairs(GBL:GetLog("sync")) do
                if entry.message:find("Sync stats: ", 1, true) then
                    stats = entry.message
                end
                if entry.message:find("CTL still starved at send end", 1, true) then
                    truncated = entry.message
                end
            end

            assert.is_not_nil(stats, "expected a Sync stats line")
            assert.is_nil(stats:find("longest stall 0.0", 1, true),
                "a truncated episode must not report a 0.0s longest stall")
            assert.is_not_nil(truncated,
                "expected a truncated-episode line naming the open stall")
            assert.is_not_nil(truncated:find("1 deferrals", 1, true),
                "truncated line should carry the episode deferral count")
            assert.is_nil(GBL._ctlDrain.episodeStart,
                "episode should be closed after FinishSending")

            _G.ChatThrottleLib = nil
        end)

        it("no drain episode when ChatThrottleLib is absent", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = nil

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_absent:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            assert.is_nil(GBL._ctlDrain.episodeStart)
            -- Only the session boundary marker lands; no deferral samples.
            assert.equals(1, #GBL._ctlDrain.samples)
            assert.equals("session", GBL._ctlDrain.samples[1].marker)
        end)

        it("Sending chunk entry includes CTLq= when CTL.Prio is present", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = {
                avail = 5000,
                Prio = {
                    ALERT  = { nSize = 0 },
                    NORMAL = { nSize = 2 },
                    BULK   = { nSize = 0 },
                },
            }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctlq1:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local trail = GBL:GetAuditTrail()
            local foundCtlq = false
            for _, entry in ipairs(trail) do
                if entry.message:find("Sending chunk") and entry.message:find("CTLq=") then
                    foundCtlq = true
                    break
                end
            end
            assert.is_true(foundCtlq,
                "Sending chunk entry should include CTLq= when CTL.Prio is present")

            _G.ChatThrottleLib = nil
        end)

        -- The per-chunk line used to report percent reduction while the
        -- FinishSending summary reported compressed-over-raw, so one chunk read
        -- as "31% compressed" in one line and 69% in the other. Both are
        -- percent-of-raw now; a capture is unreadable if they ever diverge again.
        it("reports compression as percent of raw in both send lines", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ratioconv1:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            GBL:HandleAck("OfficerB", { chunk = 1 })
            MockWoW.fireTimers()

            local trail = GBL:GetAuditTrail()
            local chunkLine, summaryLine
            for _, entry in ipairs(trail) do
                if entry.message:find("Sending chunk") then
                    chunkLine = chunkLine or entry.message
                end
                if entry.message:find("Compression for OfficerB") then
                    summaryLine = summaryLine or entry.message
                end
            end

            assert.is_truthy(chunkLine, "should emit a Sending chunk line")
            assert.is_truthy(summaryLine, "should emit a Compression for <peer> line")
            assert.is_truthy(chunkLine:find("% of raw", 1, true),
                "per-chunk line should report percent of raw, got: " .. tostring(chunkLine))
            assert.is_nil(chunkLine:find("compressed", 1, true),
                "per-chunk line should not use the old percent-reduction wording")
            assert.is_truthy(summaryLine:find("of raw", 1, true),
                "summary line should name the percent-of-raw convention, got: "
                .. tostring(summaryLine))
        end)

        it("suppresses HELLO replies during sync", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            _G.ChatThrottleLib = { avail = 5000 }

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "ctl_hellotag:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local msgsBefore = #MockAce.sentCommMessages

            -- Simulate receiving a HELLO while sending
            GBL:HandleHello("ThirdPartyPeer", {
                version = GBL.version,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = GBL:GetGuildName(),
                txCount = 1,
                dataHash = 999,
            })

            -- No reply whisper should have been sent
            local replyCount = 0
            for i = msgsBefore + 1, #MockAce.sentCommMessages do
                local ok, data = GBL:Deserialize(MockAce.sentCommMessages[i].text)
                if ok and data.type == "HELLO" and data.isReply then
                    replyCount = replyCount + 1
                end
            end
            assert.equals(0, replyCount,
                "HELLO reply should be suppressed during sync")

            -- But suppression should be logged
            local trail = GBL:GetAuditTrail()
            local foundSuppressed = false
            for _, entry in ipairs(trail) do
                if entry.message:find("reply=sync-active", 1, true) then
                    foundSuppressed = true
                    break
                end
            end
            assert.is_true(foundSuppressed,
                "the round line should record the reply suppressed by a live session")

            _G.ChatThrottleLib = nil
        end)
    end)

    ---------------------------------------------------------------------------
    -- Chunk count accuracy
    ---------------------------------------------------------------------------

    describe("chunk count in FinishSending", function()
        it("reports correct chunk count (N/N, not N+1/N)", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Add enough records for 2 chunks
            for i = 1, 20 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "ChunkTest",
                    timestamp = 1000 + i, scanTime = 1000 + i,
                    id = "chunk_count_test_" .. i .. ":0",
                })
            end

            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            -- Capture the audit trail
            local trail = GBL:GetAuditTrail()
            local sendComplete = nil
            for _, entry in ipairs(trail) do
                if entry.message:find("Send complete") then
                    sendComplete = entry.message
                end
            end

            if sendComplete then
                -- Extract "X/Y chunks" from the message
                local sent, total = sendComplete:match("(%d+)/(%d+) chunks")
                if sent and total then
                    assert.equals(sent, total,
                        "sent count should equal total count, got: " .. sendComplete)
                end
            end
        end)
    end)

    ---------------------------------------------------------------------------
    -- Per-sync retry histogram (v0.28.4 → v0.28.7 diagnostics)
    ---------------------------------------------------------------------------

    describe("FinishSending outcomes histogram", function()
        it("emits three per-peer diagnostic entries after Sync stats", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "hist_basic:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            GBL:HandleAck("OfficerB", { chunk = 1 })
            MockWoW.fireTimers()

            local trail = GBL:GetAuditTrail()
            local foundOutcomes, foundCauses, foundCompression = false, false, false
            for _, entry in ipairs(trail) do
                if entry.message:find("Sync outcomes for OfficerB")
                    and entry.message:find("on 1st")
                    and entry.message:find("on 2nd")
                    and entry.message:find("on 3rd%+")
                    and entry.message:find("aborted:")
                    and entry.message:find("combat") and entry.message:find("zone")
                    and entry.message:find("busy") and entry.message:find("offline") then
                    foundOutcomes = true
                end
                if entry.message:find("Retry causes for OfficerB")
                    and entry.message:find("ackTimeout=")
                    and entry.message:find("nack=")
                    and entry.message:find("chunkFail=")
                    and entry.message:find("p_frag=") then
                    foundCauses = true
                end
                if entry.message:find("Compression for OfficerB") then
                    foundCompression = true
                end
            end
            assert.is_true(foundOutcomes, "should emit Sync outcomes for <peer> line")
            assert.is_true(foundCauses, "should emit Retry causes for <peer> line")
            assert.is_true(foundCompression, "should emit Compression for <peer> line")
        end)

        it("reports p_frag=n/a when fewer than 3 chunks observed", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "hist_nacount:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            GBL:HandleAck("OfficerB", { chunk = 1 })
            MockWoW.fireTimers()

            local trail = GBL:GetAuditTrail()
            local causesEntry
            for _, entry in ipairs(trail) do
                if entry.message:find("Retry causes for") then
                    causesEntry = entry.message
                    break
                end
            end
            assert.is_not_nil(causesEntry, "retry causes entry should exist")
            assert.is_not_nil(causesEntry:find("p_frag=n/a"),
                "single-chunk sync should report p_frag=n/a, got: "
                    .. tostring(causesEntry))
        end)
    end)

    ---------------------------------------------------------------------------
    -- #202: a BUSY-aborted send reports itself
    --
    -- The send-target branch of HandleBusy tagged the in-flight chunk
    -- busyAbort, cleared the send fields inline and returned, so a
    -- BUSY-killed send had no summary block at all and the only renderer of
    -- that tag was the line it skipped. Every `+ N busy +` figure this repo
    -- has ever captured read 0 by construction. OnCombatStart is the working
    -- pattern: tag, then hand the teardown to FinishSending.
    --
    -- GetAuditTrail is newest-first (Logger's record() does
    -- table.insert(buf, 1, entry)), so a line emitted EARLIER sits at a
    -- HIGHER index. The ordering assertion below reads that way round.
    ---------------------------------------------------------------------------

    describe("BUSY abort on a live send", function()
        --- Reach a genuinely live send, past the preparation, with a chunk on
        --- the wire and its ACK outstanding.
        local function startSend(target)
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            for i = 1, 4 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000, id = "busy_abort_" .. i .. ":0",
                })
            end
            Sync.serveRequest(GBL, target, request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending,
                "fixture must reach a live send before the BUSY")
            assert.is_false(GBL:GetSyncStatus().preparing,
                "fixture must be past the preparation, which reports nothing")
        end

        local function messages()
            local out = {}
            for i, entry in ipairs(GBL:GetAuditTrail()) do out[i] = entry.message end
            return out
        end

        --- Index in the newest-first trail, or nil.
        local function indexOf(list, needle)
            for i, msg in ipairs(list) do
                if msg and msg:find(needle, 1, true) then return i end
            end
            return nil
        end

        it("writes the summary block a send that ends any other way writes",
        function()
            startSend("OfficerB")

            GBL:HandleBusy("OfficerB", { reason = "combat" })

            local msgs = messages()
            for _, needle in ipairs({
                "Send complete to OfficerB",
                "Sync stats: ",
                "Sync outcomes for OfficerB",
                "Retry causes for OfficerB",
                "Compression for OfficerB",
                "Wire-to-ACK for OfficerB",
            }) do
                assert.is_not_nil(indexOf(msgs, needle),
                    "a BUSY-aborted send must still write: " .. needle)
            end
        end)

        local function outcomesLine()
            for _, msg in ipairs(messages()) do
                if msg:find("Sync outcomes for OfficerB", 1, true) then return msg end
            end
            return nil
        end

        -- The per-chunk tag cannot answer "how did this session end", and the
        -- first cut of this fix assumed it could. sendChunkIndex advances at
        -- ISSUE time and HandleAck marks the acked chunk "ok" without
        -- advancing, so between an ACK and the next issue (at least the 1.0s
        -- INTER_CHUNK_GAP_FLOOR, against a measured 0.2 to 0.5s wire-to-ACK)
        -- the indexed chunk is already "ok" and no chunk is on the wire at
        -- all. Tagging nothing is honest there; claiming the session ended
        -- cleanly is not. So the session verdict is its own clause, and the
        -- chunk histogram stays a count of chunks.
        it("names how the session ended, whatever the in-flight chunk was",
        function()
            startSend("OfficerB")

            GBL:HandleBusy("OfficerB", { reason = "combat" })

            local outcomes = outcomesLine()
            assert.is_not_nil(outcomes, "no Sync outcomes line to read")
            assert.is_not_nil(outcomes:find("session ended by busy", 1, true),
                "the session verdict should name BUSY, got: " .. outcomes)
        end)

        it("names the ending even when the last chunk was already acked",
        function()
            startSend("OfficerB")
            -- ACK the chunk in flight, so nothing is on the wire and
            -- sendChunkIndex points at a chunk already marked "ok". This is
            -- the majority of a real chunk cycle, and the state in which the
            -- first cut of this fix reported an all-zero abort histogram under
            -- a "Send complete" heading.
            local idx = GBL:GetSyncStateForTests().sendChunkIndex
            GBL:HandleAck("OfficerB", { chunk = idx })
            assert.equals("ok",
                GBL:GetSyncStateForTests().chunkOutcomes[idx].outcome,
                "fixture must leave the indexed chunk settled")

            GBL:HandleBusy("OfficerB", { reason = "combat" })

            local outcomes = outcomesLine()
            assert.is_not_nil(outcomes, "no Sync outcomes line to read")
            assert.is_not_nil(outcomes:find("session ended by busy", 1, true),
                "an abort with no chunk in flight is still a busy abort, got: "
                    .. outcomes)
        end)

        it("still tags the chunk when one really was in flight", function()
            startSend("OfficerB")
            local idx = GBL:GetSyncStateForTests().sendChunkIndex
            assert.equals("pending",
                GBL:GetSyncStateForTests().chunkOutcomes[idx].outcome)

            GBL:HandleBusy("OfficerB", { reason = "combat" })

            -- The per-chunk histogram keeps counting chunks, so this figure is
            -- a reading about the wire rather than about the session.
            local outcomes = outcomesLine()
            assert.is_not_nil(outcomes:find("+ 1 busy +", 1, true),
                "a chunk genuinely in flight should be tagged, got: " .. outcomes)
        end)

        it("says a clean finish is one, rather than leaving it unsaid",
        function()
            startSend("OfficerB")

            Sync.drainSend(GBL, "OfficerB")

            local outcomes = outcomesLine()
            assert.is_not_nil(outcomes, "no Sync outcomes line to read")
            assert.is_not_nil(outcomes:find("session complete", 1, true),
                "a finished send should say so, got: " .. outcomes)
            assert.is_nil(outcomes:find("session ended by", 1, true))
        end)

        it("names the abort before the block that explains it", function()
            startSend("OfficerB")

            GBL:HandleBusy("OfficerB", { reason = "combat" })

            local msgs = messages()
            local abortAt = indexOf(msgs, "busy - aborting send")
            local blockAt = indexOf(msgs, "Send complete to OfficerB")
            assert.is_not_nil(abortAt, "the abort line must survive the change")
            assert.is_not_nil(blockAt, "no summary block to order against")
            -- Newest-first, so earlier-emitted is the larger index.
            assert.is_true(abortAt > blockAt,
                "the abort line must be emitted before its block, as"
                    .. " 'Combat started - aborting sync' is")
        end)

        it("clears every send field FinishSending clears, not the eight it"
            .. " used to clear by hand", function()
            startSend("OfficerB")
            local state = GBL:GetSyncStateForTests()

            -- The six the inline teardown left behind, so they leaked into
            -- whatever send came next. Read live rather than held: the trap in
            -- project_sync_test_patterns is that chunkOutcomes is replaced
            -- with a fresh table rather than emptied.
            assert.is_true((state.lastChunkBytes or 0) > 0,
                "fixture must put a chunk on the wire for this to mean anything")
            assert.is_true((state.sendChunkSentAt or 0) > 0)
            assert.is_true(next(state.chunkOutcomes) ~= nil)

            GBL:HandleBusy("OfficerB", { reason = "combat" })

            local after = GBL:GetSyncStateForTests()
            assert.equals(0, after.lastChunkBytes)
            assert.equals(0, after.sendChunkSentAt)
            assert.equals(0, after.lastSendIssuedAt)
            assert.equals(0, after.sendChunkTransmittedAt)
            assert.equals(0, after.nacksForCurrentChunk)
            assert.is_nil(next(after.chunkOutcomes),
                "chunkOutcomes must not carry this session into the next send")
            -- And the eight it did clear stay cleared.
            assert.is_false(after.sending)
            assert.is_nil(after.sendTarget)
            assert.same({}, after.sendChunks)
            assert.equals(0, after.sendChunkIndex)
        end)

        --- Fire the bidirectional check FinishSending schedules.
        local function fireBidirectionalCheck()
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then
                    t.callback()
                    return true
                end
            end
            return false
        end

        -- This is the branch a real BUSY abort takes and the first cut of this
        -- fix left it untested. We were serving the peer because it was
        -- behind, so `localCount > remoteTxCount` is the expected state 0.5s
        -- later and the IsPeerBusy arm below it is never reached. Unguarded,
        -- the check whispers a HELLO reply at a peer that has just declined
        -- and stamps lastSupersetNudge, and SUPERSET_NUDGE_THROTTLE (60s)
        -- outlives BUSY_COOLDOWN (30s), so the peer becomes eligible again
        -- while the nudge that would reach it stays suppressed for another 30.
        it("sends the superset nudge nowhere while the peer is on cooldown",
        function()
            startSend("OfficerB")
            -- We hold more than the peer, which is why we were serving it.
            GBL:UpdatePeer("OfficerB", {
                version = GBL.version, txCount = 0, dataHash = 999,
            })
            GBL:ClearLog("sync")
            MockAce.sentCommMessages = {}

            GBL:HandleBusy("OfficerB", { reason = "combat" })
            assert.is_true(fireBidirectionalCheck(),
                "FinishSending must schedule the bidirectional check")

            local hellos = 0
            for _, msg in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(msg.text)
                if ok and data.type == "HELLO" then hellos = hellos + 1 end
            end
            assert.equals(0, hellos,
                "no HELLO may be whispered at a peer that just said BUSY")
            assert.is_nil(
                GBL:GetSyncStateForTests().lastSupersetNudge["OfficerB"],
                "and the shared 60s nudge window must stay free, or the peer"
                    .. " goes eligible at 30s with the nudge still suppressed")
        end)

        it("does not pull from a peer that just declined, either", function()
            startSend("OfficerB")
            -- The other arm: hashes differ and the peer holds more, so every
            -- ground for requesting is present except the cooldown.
            GBL:UpdatePeer("OfficerB", {
                version = GBL.version, txCount = 9999, dataHash = 999,
            })
            GBL:ClearLog("sync")

            GBL:HandleBusy("OfficerB", { reason = "combat" })
            assert.is_true(fireBidirectionalCheck())

            -- peerBusyUntil is stamped synchronously in HandleBusy, so it is
            -- always set before this timer runs.
            assert.is_false(GBL:GetSyncStatus().receiving,
                "we must not pull from a peer that just said it is busy")
            assert.is_not_nil(indexOf(messages(), "busy cooldown"),
                "the check should name the cooldown as the reason it skipped")
        end)

        it("writes no block for a BUSY from a peer we are not sending to",
        function()
            startSend("OfficerB")
            GBL:ClearLog("sync")

            GBL:HandleBusy("PeerZ", { reason = "combat" })

            assert.is_true(GBL:GetSyncStatus().sending,
                "an unrelated peer's BUSY must not end our send")
            assert.is_nil(indexOf(messages(), "Send complete to"),
                "nor report a send that is still running")
        end)
    end)

    ---------------------------------------------------------------------------
    -- v0.28.7 diagnostics bundle: per-retry cause tags and per-chunk compression
    ---------------------------------------------------------------------------

    describe("v0.28.7 retry cause tagging", function()
        it("tags ackTimeout in chunkOutcomes.retryReasons on ACK timer retry", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            for i = 1, 2 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000, id = "ack_tag_" .. i .. ":0",
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local syncState = GBL:GetSyncStateForTests()
            assert.is_not_nil(syncState.chunkOutcomes[1], "chunk 1 outcome should exist")
            assert.same({}, syncState.chunkOutcomes[1].retryReasons)

            -- Advance time past gap floor + ACK timeout so the retry fires cleanly
            MockWoW.serverTime = MockWoW.serverTime + 10
            -- Fire only the ACK timer (avoid firing gap-floor timers that would
            -- cascade through the retry and re-arm new timers indefinitely)
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

            assert.is_table(syncState.chunkOutcomes[1].retryReasons)
            local found = false
            for _, r in ipairs(syncState.chunkOutcomes[1].retryReasons) do
                if r == "ackTimeout" then found = true end
            end
            assert.is_true(found,
                "retryReasons should contain 'ackTimeout' after ACK timeout retry")
        end)

        it("tags nack in retryReasons on NACK receipt", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            for i = 1, 2 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000, id = "nack_tag_" .. i .. ":0",
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })
            GBL:HandleNack("OfficerB", { chunk = 1 })

            local syncState = GBL:GetSyncStateForTests()
            assert.is_not_nil(syncState.chunkOutcomes[1])
            local found = false
            for _, r in ipairs(syncState.chunkOutcomes[1].retryReasons) do
                if r == "nack" then found = true end
            end
            assert.is_true(found, "retryReasons should contain 'nack' after NACK")
        end)

        it("tags outcome=combatAbort on the in-flight chunk at combat start", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            for i = 1, 2 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000, id = "combat_abort_" .. i .. ":0",
                })
            end
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local syncState = GBL:GetSyncStateForTests()
            local activeIdx = syncState.sendChunkIndex
            -- Grab a reference before FinishSending reassigns chunkOutcomes = {}
            local outcomesRef = syncState.chunkOutcomes
            assert.is_not_nil(outcomesRef[activeIdx])
            assert.equals("pending", outcomesRef[activeIdx].outcome)

            GBL:OnCombatStart()

            assert.equals("combatAbort",
                outcomesRef[activeIdx].outcome,
                "active chunk outcome should be combatAbort after OnCombatStart")
        end)

        it("captures compressed bytes and ratio per chunk", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            table.insert(guildData.transactions, {
                type = "deposit", player = "X", timestamp = 1000,
                scanTime = 1000, id = "compression_capture:0",
            })
            GBL:HandleSyncRequest("OfficerB", request{ sinceTimestamp = 0 })

            local syncState = GBL:GetSyncStateForTests()
            assert.is_not_nil(syncState.chunkOutcomes[1])
            assert.is_true(syncState.chunkOutcomes[1].bytes > 0,
                "chunkOutcomes[1].bytes should be > 0 after send")
            -- Mock LibDeflate is identity, so ratio is 1.0. Real LibDeflate < 1.
            assert.is_true(syncState.chunkOutcomes[1].ratio > 0,
                "chunkOutcomes[1].ratio should be > 0 after send")
        end)
    end)

    ---------------------------------------------------------------------------
    -- #281: the in-flight chunk tag
    --
    -- Six places tag the chunk on the wire with how its session ended, and
    -- until #281 each was a hand-written copy. Three of them had no spec at
    -- all: the ACK ladder's give-up, the refused whisper and the loading
    -- screen (the last lives in spec/sync_lifecycle_spec.lua beside the other
    -- zone cases). FinishSending replaces chunkOutcomes, so every case holds a
    -- reference to the session's table from before the abort.
    ---------------------------------------------------------------------------

    describe("in-flight chunk tag (#281)", function()
        local function state() return GBL:GetSyncStateForTests() end

        --- A live send to OfficerB, who is online in the roster so a later
        --- case can take them offline.
        local function startSend(records)
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            MockWoW.guildRoster = {
                { name = "OfficerB-TestRealm", isOnline = true },
            }
            for i = 1, records do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "X", timestamp = 1000 + i,
                    scanTime = 1000, id = "inflight_" .. i .. ":0",
                })
            end
            Sync.serveRequest(GBL, "OfficerB", request{ sinceTimestamp = 0 })
            assert.is_true(GBL:GetSyncStatus().sending,
                "fixture must reach a live send")
            assert.is_false(GBL:GetSyncStatus().preparing,
                "fixture must be past the preparation")
        end

        local function outcomesLine()
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message:find("Sync outcomes for OfficerB", 1, true) then
                    return entry.message
                end
            end
            return nil
        end

        --- Hold every send-completion callback instead of firing it, the way
        --- ChatThrottleLib holds a queued message. Returns a function that
        --- completes the oldest held one (one queue drains oldest first), and
        --- the held list itself.
        local function holdCallbacks()
            local held = {}
            GBL.SendCommMessage = function(_self, prefix, text, dist, target,
                    prio, cbFn, cbArg)
                table.insert(MockAce.sentCommMessages, {
                    prefix = prefix, text = text, distribution = dist,
                    target = target, prio = prio,
                })
                if cbFn then
                    table.insert(held, { fn = cbFn, arg = cbArg })
                end
            end
            local function completeOldest()
                local entry = table.remove(held, 1)
                entry.fn(entry.arg, 100, 100)
            end
            return completeOldest, held
        end

        --- Run the ACK ladder out: every retry, then the timeout that gives
        --- up. The clock moves each round so the gap floor lets a retry issue.
        local function exhaustLadder()
            for attempt = 1, GBL.SYNC_MAX_RETRIES do
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                assert.is_true(GBL:GetSyncStatus().sending,
                    "the ladder should still be retrying at attempt " .. attempt)
            end
            MockWoW.serverTime = MockWoW.serverTime + 10
            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
            assert.is_false(GBL:GetSyncStatus().sending,
                "the ladder should have given up")
        end

        describe("_TagInFlightChunk", function()
            it("tags the pending chunk at the send index", function()
                startSend(4)
                local idx = state().sendChunkIndex
                GBL:_TagInFlightChunk("busyAbort")
                assert.equals("busyAbort", state().chunkOutcomes[idx].outcome)
            end)

            it("leaves a chunk that was already acked alone", function()
                startSend(4)
                local idx = state().sendChunkIndex
                GBL:HandleAck("OfficerB", { chunk = idx })
                assert.equals("ok", state().chunkOutcomes[idx].outcome,
                    "fixture must leave the indexed chunk settled")
                GBL:_TagInFlightChunk("busyAbort")
                assert.equals("ok", state().chunkOutcomes[idx].outcome)
            end)

            it("does nothing when no send is live", function()
                assert.equals(0, state().sendChunkIndex)
                assert.is_nil(next(state().chunkOutcomes))
                GBL:_TagInFlightChunk("busyAbort")
                assert.is_nil(next(state().chunkOutcomes))
            end)
        end)

        it("tags the chunk the ACK ladder gives up on", function()
            startSend(4)
            local outcomes = state().chunkOutcomes
            local idx = state().sendChunkIndex
            assert.equals("pending", outcomes[idx].outcome,
                "fixture must have a chunk waiting on its ACK")

            exhaustLadder()

            assert.equals("aborted", outcomes[idx].outcome)
            local line = outcomesLine()
            assert.is_not_nil(line, "no Sync outcomes line to read")
            assert.is_not_nil(line:find("aborted: 1 ackTimeout", 1, true),
                "the give-up should be counted as an ACK timeout, got: " .. line)
            assert.is_not_nil(line:find("session ended by ack timeout", 1, true),
                "got: " .. line)
        end)

        it("tags the chunk a refused whisper was carrying", function()
            startSend(8)
            assert.is_true(#state().sendChunks >= 2,
                "fixture needs a second chunk to refuse")
            GBL:HandleAck("OfficerB", { chunk = 1 })
            -- OfficerB logs off before chunk 2 goes out, so SendSyncWhisper
            -- refuses it.
            MockWoW.guildRoster = {
                { name = "OfficerB-TestRealm", isOnline = false },
            }
            MockWoW.serverTime = MockWoW.serverTime + 10
            local outcomes = state().chunkOutcomes

            fireNextChunkDelay()

            assert.is_false(GBL:GetSyncStatus().sending)
            assert.equals("sendFailed", outcomes[2].outcome)
            local line = outcomesLine()
            assert.is_not_nil(line, "no Sync outcomes line to read")
            assert.is_not_nil(line:find("+ 1 offline +", 1, true),
                "the refused chunk should be counted as offline, got: " .. line)
            assert.is_not_nil(line:find("session ended by peer offline at chunk 2/", 1, true),
                "got: " .. line)
        end)

        -- A NACK can name a chunk the peer has already acked: a receiver
        -- before #290 did that after joining a stream part-way. Since #296 a
        -- NACK below the chunk owed names a chunk the receiver confirmed and
        -- is ignored, so the ladder stays on the chunk in flight, and when
        -- the peer goes quiet it is that chunk, not the delivered one, that
        -- is counted lost.
        it("leaves an acked chunk alone when the ladder gives up on it", function()
            startSend(8)
            assert.is_true(#state().sendChunks >= 2, "fixture needs two chunks")
            GBL:HandleAck("OfficerB", { chunk = 1 })
            MockWoW.serverTime = MockWoW.serverTime + 10
            fireNextChunkDelay()
            assert.equals(2, state().sendChunkIndex, "chunk 2 should be in flight")
            local outcomes = state().chunkOutcomes
            assert.equals("ok", outcomes[1].outcome)

            GBL:HandleNack("OfficerB", { chunk = 1 })
            assert.equals(2, state().sendChunkIndex,
                "a NACK for a chunk the peer acknowledged must not move the send")

            exhaustLadder()

            assert.equals("ok", outcomes[1].outcome,
                "a delivered chunk must not be counted as lost")
            assert.equals("aborted", outcomes[2].outcome,
                "the chunk in flight is the one the ladder ran out on")
            local line = outcomesLine()
            assert.is_not_nil(line, "no Sync outcomes line to read")
            assert.is_not_nil(line:find("aborted: 1 ackTimeout", 1, true),
                "got: " .. line)
            assert.is_not_nil(line:find("session ended by ack timeout at chunk 2/", 1, true),
                "the verdict names the chunk in flight, got: " .. line)
        end)

        -- A send-completion callback cannot be cancelled. The receiver NACKs
        -- chunk 2 while that chunk's last attempt is still queued. Since #296
        -- the NACK asks for the chunk owed rather than moving the index below
        -- it, and an attempt the receiver has already refused arms no ladder
        -- when it finally transmits: the resend's own completion does. The
        -- ladder then gives up on chunk 2, the chunk it was waiting on. The
        -- first cut of #281 tagged the index here and so tagged nothing; its
        -- code review found this shape.
        it("gives up on the chunk its own timer was waiting on, not the send index", function()
            local completeOldest, held = holdCallbacks()

            startSend(8)
            assert.is_true(#state().sendChunks >= 2, "fixture needs two chunks")
            completeOldest()
            GBL:HandleAck("OfficerB", { chunk = 1 })
            MockWoW.serverTime = MockWoW.serverTime + 10
            fireNextChunkDelay()
            completeOldest()
            assert.equals(2, state().sendChunkIndex, "chunk 2 should be in flight")

            -- Every retry of chunk 2 but the last completes; the last one's
            -- callback is still queued when the NACK arrives.
            for attempt = 1, GBL.SYNC_MAX_RETRIES do
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                if attempt < GBL.SYNC_MAX_RETRIES then completeOldest() end
            end
            assert.equals(1, #held, "chunk 2's last attempt should still be queued")

            GBL:HandleNack("OfficerB", { chunk = 2 })
            assert.equals(2, state().sendChunkIndex,
                "the NACK asks for the chunk owed and moves nothing")
            -- Chunk 2's refused attempt finishes transmitting. The NACK's
            -- resend has not gone out yet, and this completion arms nothing.
            completeOldest()
            assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                "an attempt the receiver refused arms no ladder")
            MockWoW.serverTime = MockWoW.serverTime + 10
            fireNextChunkDelay()
            assert.equals(1, #held, "the resend should be queued")
            completeOldest()
            assert.equals(1, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                "the resend's completion arms the ladder")
            local outcomes = state().chunkOutcomes

            fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

            assert.is_false(GBL:GetSyncStatus().sending, "the ladder should have given up")
            assert.equals("aborted", outcomes[2].outcome,
                "chunk 2 is the one that used up its attempts")
            assert.equals("ok", outcomes[1].outcome)
            local line = outcomesLine()
            assert.is_not_nil(line, "no Sync outcomes line to read")
            assert.is_not_nil(line:find("aborted: 1 ackTimeout", 1, true),
                "got: " .. line)
        end)

        -- A loading screen tags the chunk in flight zoneAbort, and the resume
        -- puts that chunk back on the wire (#295). When the peer then goes
        -- quiet and its ladder runs out, it is counted as an ACK timeout, not
        -- as the loading screen it outlived. Until #295 this case had the
        -- resume move on to chunk 3 and a NACK put chunk 2 back, which pinned
        -- the skip as correct behaviour.
        it("counts a chunk resent after a loading screen by how it finally ended", function()
            startSend(12)
            assert.is_true(#state().sendChunks >= 3, "fixture needs three chunks")
            GBL:HandleAck("OfficerB", { chunk = 1 })
            MockWoW.serverTime = MockWoW.serverTime + 10
            fireNextChunkDelay()
            local outcomes = state().chunkOutcomes
            GBL:OnLoadingScreenStart()
            assert.equals("zoneAbort", outcomes[2].outcome,
                "fixture must have the loading screen tag chunk 2")
            GBL:OnLoadingScreenEnd()
            MockWoW.serverTime = MockWoW.serverTime + 10
            Helpers.fireTimersAt(GBL.SYNC_ZONE_COOLDOWN)
            assert.equals(2, state().sendChunkIndex,
                "the resume should have put chunk 2 back on the wire")

            exhaustLadder()

            assert.equals("aborted", outcomes[2].outcome)
            local line = outcomesLine()
            assert.is_not_nil(line, "no Sync outcomes line to read")
            assert.is_not_nil(line:find("aborted: 1 ackTimeout + 0 combat + 0 zone", 1, true),
                "got: " .. line)
        end)

        -- A loading screen pauses a live send: OnLoadingScreenStart tags the
        -- chunk in flight zoneAbort and cancels its ACK timer, and the cooldown
        -- resume calls SendNextChunk. Until #295 that moved on to the next
        -- chunk, so the paused one never went out again and the next chunk
        -- ran on what was left of its retries. Nested here to reuse startSend
        -- and outcomesLine; #299 lifts them into spec/sync_helpers.lua.
        describe("loading-screen resume (#295)", function()
            --- The SYNC_DATA chunk numbers sent since `mark`, in order.
            local function chunksSentSince(mark)
                local out = {}
                for i = mark + 1, #MockAce.sentCommMessages do
                    local ok, data = GBL:Deserialize(MockAce.sentCommMessages[i].text)
                    if ok and type(data) == "table" and data.type == "SYNC_DATA" then
                        out[#out + 1] = data.chunk
                    end
                end
                return out
            end

            --- ACK each chunk below `k` so chunk `k` is the one in flight.
            local function advanceTo(k)
                for c = 1, k - 1 do
                    GBL:HandleAck("OfficerB", { chunk = c })
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                end
                assert.equals(k, state().sendChunkIndex,
                    "fixture should have chunk " .. k .. " in flight")
            end

            --- Let the zone cooldown run out, clear of the gap floor.
            local function cooldown()
                MockWoW.serverTime = MockWoW.serverTime + 10
                Helpers.fireTimersAt(GBL.SYNC_ZONE_COOLDOWN)
            end

            local function logged(fragment)
                for _, entry in ipairs(GBL:GetAuditTrail()) do
                    if entry.message:find(fragment, 1, true) then return true end
                end
                return false
            end

            it("puts the chunk the loading screen paused back on the wire", function()
                startSend(12)
                advanceTo(2)
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 2 }, chunksSentSince(mark),
                    "the resume should resend chunk 2, not move on to chunk 3")
                assert.equals(2, state().sendChunkIndex)
                assert.equals("pending", state().chunkOutcomes[2].outcome)
                assert.equals(2, state().chunkOutcomes[2].attempts)
                assert.is_true(logged("Resending chunk 2 to OfficerB after the loading screen"),
                    "a capture should show the resend")
            end)

            it("gives the chunk after it a full set of retries", function()
                startSend(12)
                advanceTo(2)
                -- Chunk 2 times out twice, so it is on its third attempt.
                for _ = 1, 2 do
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                end
                assert.equals(2, state().sendRetryCount, "fixture: two retries on chunk 2")
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages
                cooldown()
                -- Before #295 chunk 3 went out here, carrying chunk 2's two
                -- retries, so it got nine attempts instead of eleven.
                assert.same({ 2 }, chunksSentSince(mark),
                    "chunk 3 must not go out on what is left of chunk 2's retries")

                -- The receiver gets the resend and ACKs it, so chunk 3 goes out.
                GBL:HandleAck("OfficerB", { chunk = 2 })
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireNextChunkDelay()
                assert.equals(3, state().sendChunkIndex, "chunk 3 should be in flight")
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

                local expected = "retrying chunk 3 (attempt 2/" .. (GBL.SYNC_MAX_RETRIES + 1) .. ")"
                assert.is_true(logged(expected),
                    "chunk 3's first timeout should read as its first retry: " .. expected)
            end)

            it("resends a paused final chunk instead of reporting the send complete", function()
                startSend(12)
                local total = #state().sendChunks
                advanceTo(total)
                local outcomes = state().chunkOutcomes
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.is_true(GBL:GetSyncStatus().sending,
                    "the final chunk was never ACKed, so the send is not complete")
                assert.same({ total }, chunksSentSince(mark))
                assert.is_nil(outcomesLine(), "no block until the final chunk is ACKed")

                GBL:HandleAck("OfficerB", { chunk = total })
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireNextChunkDelay()

                assert.is_false(GBL:GetSyncStatus().sending)
                assert.equals("ok", outcomes[total].outcome)
                assert.equals(0, #outcomes[total].retryReasons,
                    "a resend after a loading screen is not a wire-loss retry")
                local line = outcomesLine()
                assert.is_not_nil(line, "no Sync outcomes line to read")
                assert.is_not_nil(line:find("+ 0 zone +", 1, true), "got: " .. line)
                assert.is_not_nil(line:find("session complete", 1, true), "got: " .. line)
            end)

            it("resends once after two loading screens back to back", function()
                startSend(12)
                advanceTo(2)
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                -- The second screen comes before the first cooldown runs out.
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 2 }, chunksSentSince(mark))
            end)

            -- Pins from here on: each passes on the code before #295 too, and
            -- each holds a way the fix could go wrong.

            it("moves on when the paused chunk's ACK arrived during the pause", function()
                startSend(12)
                advanceTo(2)
                GBL:OnLoadingScreenStart()
                GBL:HandleAck("OfficerB", { chunk = 2 })
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 3 }, chunksSentSince(mark))
            end)

            -- A pending chunk at the index has its own ACK timer to resend it.
            -- A stray SendNextChunk, the call a stale deferred chain makes (the
            -- overlap overlapTotal counts), must not put it out a second time:
            -- only a chunk the pause left unanswered is resent. Since #296
            -- nothing goes out at all: the call finds the chunk owed and
            -- returns, pinned in the chunk-owed describe below.
            it("does not resend a chunk the pause never touched", function()
                startSend(12)
                assert.equals("pending", state().chunkOutcomes[1].outcome,
                    "fixture: chunk 1 in flight")
                MockWoW.serverTime = MockWoW.serverTime + 10
                local mark = #MockAce.sentCommMessages

                GBL:SendNextChunk()

                assert.equals(1, state().chunkOutcomes[1].attempts)
                for _, c in ipairs(chunksSentSince(mark)) do
                    assert.are_not.equal(1, c, "chunk 1 went out a second time")
                end
            end)

            -- Stepping the index back at the resume, the fix #295 first
            -- proposed, leaves it one below the chunk owed while the resume's
            -- send defers on ChatThrottleLib, which is usual straight after a
            -- loading screen. A genuine ACK in that window then reads as stale.
            -- The ACK's own next-chunk timer is still pending at the end, a
            -- second send chain beside the backoff's; it used to advance past
            -- chunk 3 unacknowledged (#306), and since #296 it finds chunk 3
            -- owed and issues nothing.
            it("accepts the paused chunk's ACK while the resume waits on ChatThrottleLib", function()
                startSend(12)
                advanceTo(2)
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                _G.ChatThrottleLib = { avail = 100 }
                local mark = #MockAce.sentCommMessages
                cooldown()
                assert.same({}, chunksSentSince(mark), "fixture: the resume should defer")

                GBL:HandleAck("OfficerB", { chunk = 2 })

                assert.equals("ok", state().chunkOutcomes[2].outcome)
                assert.is_false(logged("Discarded stale ACK for chunk 2"))
                _G.ChatThrottleLib = nil
                Helpers.fireTimersAt(GBL.SYNC_CTL_BACKOFF_DELAY)
                assert.same({ 3 }, chunksSentSince(mark))
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireNextChunkDelay()
                assert.is_true(GBL:GetSyncStatus().sending,
                    "the second chain must not run off the end and report the send complete")
                assert.same({ 3 }, chunksSentSince(mark),
                    "the second chain must not move past chunk 3 unacknowledged")
                assert.equals(3, state().sendChunkIndex)
                assert.equals("pending", state().chunkOutcomes[3].outcome)
            end)

            -- #284: a chunk still queued at the loading screen finishes during
            -- the cooldown. Its callback used to arm an ACK timer that fired
            -- inside the pause, stepped the index back and booked an
            -- ackTimeout, and the resume then reached the chunk by advancing
            -- onto it. No timer is armed while sync is paused: the resume
            -- resends the chunk because the loading screen tagged it, once.
            it("arms no ACK timer for a chunk that completes in the cooldown, and resends it once", function()
                local completeOldest = holdCallbacks()

                startSend(12)
                completeOldest()
                GBL:HandleAck("OfficerB", { chunk = 1 })
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireNextChunkDelay()
                assert.equals(2, state().sendChunkIndex, "chunk 2 should be queued")
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                completeOldest()

                assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                    "no ACK timer while sync is paused")
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 2 }, chunksSentSince(mark))
                assert.equals(2, state().sendChunkIndex)
                assert.is_true(logged("Resending chunk 2 to OfficerB after the loading screen"),
                    "the resume, not a timer, should have put chunk 2 back")
                assert.same({}, state().chunkOutcomes[2].retryReasons,
                    "a loading screen is not wire loss")
                assert.equals(0, state().sendRetryCount)
            end)

            -- The receiver has chunk 2, its ACK was lost to our loading screen,
            -- and its receive timeout asks for chunk 3. The NACK moves the index
            -- onto chunk 2, and the resume must follow the NACK, not the tag.
            it("follows a NACK for the next chunk that arrived during the pause", function()
                startSend(12)
                advanceTo(2)
                GBL:OnLoadingScreenStart()
                GBL:HandleNack("OfficerB", { chunk = 3 })
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 3 }, chunksSentSince(mark))
            end)

            it("follows a NACK for the next chunk that arrived just before the pause", function()
                startSend(12)
                advanceTo(2)
                GBL:HandleNack("OfficerB", { chunk = 3 })
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 3 }, chunksSentSince(mark))
            end)

            -- A NACK for chunk 1 leaves the index at 0, with no chunk there.
            it("sends chunk 1 once when a NACK for it arrived during the pause", function()
                startSend(12)
                GBL:OnLoadingScreenStart()
                GBL:HandleNack("OfficerB", { chunk = 1 })
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 1 }, chunksSentSince(mark))
            end)

            -- A NACK that moves the send past the paused chunk settles that
            -- chunk (#296), and the chunk now in flight is what a later
            -- loading screen pauses and resends.
            it("resends the chunk in flight at a second pause after a NACK moved past the first", function()
                startSend(12)
                advanceTo(2)
                GBL:OnLoadingScreenStart()
                GBL:HandleNack("OfficerB", { chunk = 3 })
                GBL:OnLoadingScreenEnd()
                cooldown()
                assert.equals(3, state().sendChunkIndex, "fixture: chunk 3 in flight")
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                local mark = #MockAce.sentCommMessages

                cooldown()

                assert.same({ 3 }, chunksSentSince(mark))
                assert.equals("ok", state().chunkOutcomes[2].outcome,
                    "the NACK settled chunk 2 and nothing resends it")
            end)

            -- A NACK past the chunk in flight says the receiver has it, so the
            -- retries that chunk ran up are spent and must not pass to the
            -- next one. The code review of #295 found this path still did.
            local function nackPastPausedChunk(nackBeforePause)
                startSend(12)
                advanceTo(2)
                for _ = 1, 2 do
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                end
                assert.equals(2, state().sendRetryCount, "fixture: two retries on chunk 2")
                if nackBeforePause then
                    GBL:HandleNack("OfficerB", { chunk = 3 })
                    GBL:OnLoadingScreenStart()
                else
                    GBL:OnLoadingScreenStart()
                    GBL:HandleNack("OfficerB", { chunk = 3 })
                end
                GBL:OnLoadingScreenEnd()
                cooldown()
                assert.equals(3, state().sendChunkIndex, "fixture: chunk 3 in flight")
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

                local expected = "retrying chunk 3 (attempt 2/" .. (GBL.SYNC_MAX_RETRIES + 1) .. ")"
                assert.is_true(logged(expected),
                    "chunk 3's first timeout should read as its first retry: " .. expected)
            end

            it("gives the next chunk a full set of retries when a NACK during the pause moves past", function()
                nackPastPausedChunk(false)
            end)

            it("gives the next chunk a full set of retries when a NACK before the pause moves past", function()
                nackPastPausedChunk(true)
            end)

            -- The reset is for a NACK past the chunk in flight. While a ladder
            -- retry waits on ChatThrottleLib the chunk owed is still the one
            -- in flight (#296), and a NACK for it is its own ladder asking
            -- again: the count stays.
            it("keeps the retries of a chunk whose deferred retry a NACK asks for", function()
                startSend(12)
                advanceTo(2)
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                _G.ChatThrottleLib = { avail = 100 }
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                assert.equals(2, state().sendChunkIndex,
                    "fixture: retry of chunk 2 deferred, the index stays on the chunk owed")
                assert.equals(2, state().sendRetryCount, "fixture: two retries on chunk 2")

                GBL:HandleNack("OfficerB", { chunk = 2 })
                _G.ChatThrottleLib = nil
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireNextChunkDelay()
                assert.equals(2, state().sendChunkIndex, "fixture: chunk 2 back in flight")
                MockWoW.serverTime = MockWoW.serverTime + 10
                fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

                local expected = "retrying chunk 2 (attempt 4/" .. (GBL.SYNC_MAX_RETRIES + 1) .. ")"
                assert.is_true(logged(expected),
                    "chunk 2's ladder should carry on from its third attempt: " .. expected)
            end)

            -- An ACK landing after the resend is issued but before its own
            -- callback fires answers a transmission from before the loading
            -- screen. Timed from that anchor, the whole pause would go into the
            -- Wire-to-ACK figure, which is read as ACK_TIMEOUT headroom.
            it("records no wire-to-ACK across the pause for the resent chunk", function()
                startSend(12)
                advanceTo(2)
                GBL:OnLoadingScreenStart()
                GBL:OnLoadingScreenEnd()
                MockWoW.serverTime = MockWoW.serverTime + 30
                holdCallbacks()
                cooldown()
                assert.equals(2, state().sendChunkIndex, "fixture: chunk 2 resent, still queued")

                GBL:HandleAck("OfficerB", { chunk = 2 })

                assert.equals("ok", state().chunkOutcomes[2].outcome)
                assert.is_nil(state().chunkOutcomes[2].wireToAck,
                    "a reading across the loading screen is not a wire-to-ACK time")
            end)

            -- The sender holds one number, the chunk it owes: issued and not
            -- yet confirmed, written only at issue, never stepped back (#296).
            -- A resend is a request SendNextChunk answers; a confirmation is
            -- the outcome word ok that it advances past. A stray deferred
            -- chain, a late callback, a NACK for any other chunk and a
            -- duplicate ACK are all refused by reading those two facts, which
            -- is what closes #306's three routes and #296's three results.
            -- Nested here for the #295 helpers; #299 lifts them.
            describe("the chunk owed (#296)", function()
                it("issues one chunk when the same ACK arrives twice", function()
                    startSend(12)
                    assert.equals("pending", state().chunkOutcomes[1].outcome,
                        "fixture: chunk 1 in flight")
                    GBL:HandleAck("OfficerB", { chunk = 1 })
                    local timers = #MockWoW.pendingTimers
                    GBL:HandleAck("OfficerB", { chunk = 1 })
                    assert.equals(timers, #MockWoW.pendingTimers,
                        "a duplicate ACK must schedule nothing")
                    assert.is_true(logged("Duplicate ACK from OfficerB for chunk 1 - ignored"))
                    local mark = #MockAce.sentCommMessages
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                    assert.same({ 2 }, chunksSentSince(mark))
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                    assert.same({ 2 }, chunksSentSince(mark),
                        "a second chain must not issue chunk 3 with chunk 2 unacknowledged")
                    assert.equals("pending", state().chunkOutcomes[2].outcome)
                    assert.is_nil(state().chunkOutcomes[3])
                end)

                it("issues nothing on a stray call while the chunk owed is unacknowledged", function()
                    startSend(12)
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    local mark = #MockAce.sentCommMessages

                    GBL:SendNextChunk()

                    assert.same({}, chunksSentSince(mark))
                    assert.equals(1, state().sendChunkIndex)
                    assert.equals(1, state().chunkOutcomes[1].attempts)
                    assert.is_true(GBL:GetSyncStatus().sending)
                end)

                -- #296's first result: the NACK's resend defers, and the ACK
                -- ladder of the attempt the receiver refused used to step the
                -- index onto chunk 1 and resend it, booking an ackTimeout onto
                -- a delivered chunk.
                it("resends only the chunk owed when a NACK's resend is deferred", function()
                    local completeOldest = holdCallbacks()
                    startSend(8)
                    completeOldest()
                    GBL:HandleAck("OfficerB", { chunk = 1 })
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                    assert.equals(2, state().sendChunkIndex, "fixture: chunk 2 queued")
                    local outcomes = state().chunkOutcomes

                    GBL:HandleNack("OfficerB", { chunk = 2 })
                    assert.equals(2, state().sendChunkIndex, "the index stays on the chunk owed")
                    completeOldest()
                    assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                        "a NACKed attempt's completion arms no ladder")
                    _G.ChatThrottleLib = { avail = 100 }
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    local mark = #MockAce.sentCommMessages
                    fireNextChunkDelay()
                    assert.same({}, chunksSentSince(mark), "fixture: the resend should defer")
                    MockWoW.serverTime = MockWoW.serverTime + GBL.SYNC_ACK_TIMEOUT
                    assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                        "nothing may retry chunk 1 while chunk 2 waits on ChatThrottleLib")
                    assert.same({}, outcomes[1].retryReasons)
                    assert.equals("ok", outcomes[1].outcome)
                    _G.ChatThrottleLib = nil
                    Helpers.fireTimersAt(GBL.SYNC_CTL_BACKOFF_DELAY)
                    assert.same({ 2 }, chunksSentSince(mark),
                        "the deferred resend puts chunk 2 out once and chunk 1 never")
                end)

                -- #296's second result: a ladder retry deferred on
                -- ChatThrottleLib used to leave the index one below the chunk
                -- owed, so the chunk's genuine ACK read as stale.
                it("accepts the owed chunk's ACK while a ladder retry waits on ChatThrottleLib", function()
                    startSend(12)
                    advanceTo(2)
                    _G.ChatThrottleLib = { avail = 100 }
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    local mark = #MockAce.sentCommMessages
                    fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                    assert.same({}, chunksSentSince(mark), "fixture: the retry should defer")
                    assert.equals(2, state().sendChunkIndex, "the index stays on the chunk owed")

                    GBL:HandleAck("OfficerB", { chunk = 2 })

                    assert.equals("ok", state().chunkOutcomes[2].outcome)
                    assert.is_false(logged("Discarded stale ACK for chunk 2"))
                    assert.equals(0, state().sendRetryCount)
                    _G.ChatThrottleLib = nil
                    Helpers.fireTimersAt(GBL.SYNC_CTL_BACKOFF_DELAY)
                    assert.same({ 3 }, chunksSentSince(mark),
                        "the deferred retry finds chunk 2 acknowledged and moves on")
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                    assert.same({ 3 }, chunksSentSince(mark),
                        "the ACK's own chain finds chunk 3 owed and issues nothing")
                end)

                -- #296's third result: a NACK for chunk 1 used to set the
                -- index to 0, and a deferred resend then reported the send
                -- complete from a chunk that does not exist.
                it("keeps the send on chunk 1 when a NACK asks for it", function()
                    local completeOldest = holdCallbacks()
                    startSend(12)

                    GBL:HandleNack("OfficerB", { chunk = 1 })

                    assert.equals(1, state().sendChunkIndex,
                        "the index never goes below the first chunk")
                    completeOldest()
                    assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                        "the refused attempt arms no ladder")
                    _G.ChatThrottleLib = { avail = 100 }
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    local mark = #MockAce.sentCommMessages
                    fireNextChunkDelay()
                    assert.same({}, chunksSentSince(mark), "fixture: the resend should defer")
                    MockWoW.serverTime = MockWoW.serverTime + GBL.SYNC_ACK_TIMEOUT
                    assert.is_true(GBL:GetSyncStatus().sending)
                    assert.is_nil(outcomesLine(), "no block: the send is not over")
                    assert.is_false(logged("session complete"))
                    _G.ChatThrottleLib = nil
                    Helpers.fireTimersAt(GBL.SYNC_CTL_BACKOFF_DELAY)
                    assert.same({ 1 }, chunksSentSince(mark))
                    assert.equals(1, state().sendChunkIndex)
                end)

                it("refuses a NACK whose chunk is not a number without raising", function()
                    startSend(12)
                    local timer = state().sendTimer
                    assert.is_not_nil(timer, "fixture: chunk 1's ladder is armed")

                    assert.has_no.errors(function()
                        GBL:HandleNack("OfficerB", { chunk = "2" })
                    end)

                    assert.equals(1, state().sendChunkIndex)
                    assert.equals(timer, state().sendTimer)
                    assert.falsy(timer.cancelled, "the ladder stays armed")
                    assert.equals(0, state().nacksReceivedDuringSync or 0)
                    assert.is_true(logged("NACK from OfficerB for chunk 2, outside chunks 1 to"))
                end)

                -- The backward half: every chunk below the one owed is one the
                -- receiver confirmed, so a NACK for it is stale.
                it("ignores a NACK for a chunk below the one owed", function()
                    startSend(12)
                    advanceTo(3)
                    local timer = state().sendTimer

                    GBL:HandleNack("OfficerB", { chunk = 1 })

                    assert.equals(3, state().sendChunkIndex)
                    assert.equals(timer, state().sendTimer)
                    assert.falsy(timer.cancelled, "the ladder stays armed")
                    assert.equals(0, state().nacksReceivedDuringSync or 0)
                    assert.is_true(logged("NACK from OfficerB for chunk 1,"
                        .. " but chunk 1 was already acknowledged - ignored"))
                end)

                it("ignores a NACK for the chunk owed once its ACK has landed", function()
                    startSend(12)
                    advanceTo(2)
                    GBL:HandleAck("OfficerB", { chunk = 2 })
                    local outcomes = state().chunkOutcomes

                    GBL:HandleNack("OfficerB", { chunk = 2 })

                    assert.equals(2, state().sendChunkIndex)
                    assert.same({}, outcomes[2].retryReasons,
                        "no nack is booked onto a delivered chunk")
                    assert.equals(0, state().nacksReceivedDuringSync or 0)
                    assert.is_true(logged("NACK from OfficerB for chunk 2,"
                        .. " but chunk 2 was already acknowledged - ignored"))
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    local mark = #MockAce.sentCommMessages
                    fireNextChunkDelay()
                    assert.same({ 3 }, chunksSentSince(mark))
                end)

                -- A NACK for the chunk after the owed one confirms the owed
                -- one, and the send moves on before that chunk's queued
                -- attempt has transmitted. Its late completion belongs to a
                -- chunk the send has passed: no anchor, no ladder.
                it("stamps no wire anchor for a chunk the send has moved past", function()
                    local completeOldest = holdCallbacks()
                    startSend(12)
                    assert.equals(0, state().sendChunkTransmittedAt,
                        "fixture: nothing transmitted yet")

                    GBL:HandleNack("OfficerB", { chunk = 2 })

                    assert.equals("ok", state().chunkOutcomes[1].outcome,
                        "a NACK for the chunk after the owed one confirms it")
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                    assert.equals(2, state().sendChunkIndex, "fixture: chunk 2 issued")
                    completeOldest()
                    assert.equals(0, state().sendChunkTransmittedAt,
                        "chunk 1's late completion is not the anchor for chunk 2")
                    assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT))
                    assert.is_true(logged("send on chunk 2, no ACK timer"))
                    completeOldest()
                    assert.is_true(state().sendChunkTransmittedAt > 0)
                    assert.equals(1, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT))
                end)

                -- A late ACK answers the first attempt of a chunk while its
                -- retry is still queued. The retry's completion then finds its
                -- chunk acknowledged and arms nothing: a ladder armed here
                -- would book an ackTimeout onto a delivered chunk and issue the
                -- next chunk early. Late ACKs are what the 2026-09-02 record is
                -- made of. Found by a surviving mutation (dropping the pending
                -- check from the arm guard), which the pause case alone could
                -- not catch because the pause also sets the resend request.
                it("arms no ladder for a retry whose chunk was acknowledged while it was queued", function()
                    local completeOldest = holdCallbacks()
                    startSend(12)
                    completeOldest()
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)
                    assert.equals(1, state().sendChunkIndex, "fixture: chunk 1's retry queued")
                    local outcomes = state().chunkOutcomes
                    assert.same({ "ackTimeout" }, outcomes[1].retryReasons,
                        "fixture: one retry booked")

                    GBL:HandleAck("OfficerB", { chunk = 1 })
                    completeOldest()

                    assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                        "a retry completing after its chunk's ACK arms no ladder")
                    assert.is_true(logged("acked, no ACK timer"))
                    MockWoW.serverTime = MockWoW.serverTime + GBL.SYNC_ACK_TIMEOUT
                    assert.same({ "ackTimeout" }, outcomes[1].retryReasons,
                        "no ackTimeout is booked onto a delivered chunk")
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    local mark = #MockAce.sentCommMessages
                    fireNextChunkDelay()
                    assert.same({ 2 }, chunksSentSince(mark))
                end)

                -- #298: the 120s hard timer tags its own chunk, so a send the
                -- game never finished transmitting has a word of its own.
                it("counts a send the hard timer ended as stalled, on the chunk it was waiting on", function()
                    holdCallbacks()
                    startSend(12)
                    local outcomes = state().chunkOutcomes

                    Helpers.fireTimersAt(GBL.SYNC_SEND_HARD_TIMEOUT)

                    assert.is_false(GBL:GetSyncStatus().sending)
                    assert.equals("stallAbort", outcomes[1].outcome)
                    local line = outcomesLine()
                    assert.is_not_nil(line, "no Sync outcomes line to read")
                    assert.is_not_nil(line:find("+ 1 stalled", 1, true), "got: " .. line)
                    assert.is_not_nil(line:find("session ended by send stalled at chunk 1/", 1, true),
                        "got: " .. line)
                end)

                -- #298: a chunk left pending at the end of a send is counted,
                -- so the outcomes line accounts for every chunk. No path leaves
                -- a settled chunk pending once the send holds one owed chunk;
                -- the term is the invariant's reader, so the state is set by
                -- hand.
                it("counts the chunks a send ended with still unanswered", function()
                    startSend(12)
                    advanceTo(2)
                    local outcomes = state().chunkOutcomes
                    outcomes[1].outcome = "pending"

                    GBL:HandleBusy("OfficerB", { reason = "combat" })

                    local line = outcomesLine()
                    assert.is_not_nil(line, "no Sync outcomes line to read")
                    assert.is_not_nil(line:find("+ 1 busy", 1, true), "got: " .. line)
                    assert.is_not_nil(line:find("+ 1 unresolved", 1, true), "got: " .. line)
                end)

                it("reports no stall and nothing unresolved on a send that completes", function()
                    startSend(12)

                    Sync.drainSend(GBL, "OfficerB")

                    assert.is_false(GBL:GetSyncStatus().sending)
                    local line = outcomesLine()
                    assert.is_not_nil(line, "no Sync outcomes line to read")
                    assert.is_not_nil(line:find("+ 0 stalled + 0 unresolved, session complete", 1, true),
                        "got: " .. line)
                end)
            end)

            -- #284: a send-completion callback that lands while sync is
            -- paused arms no ACK timer. The loading screen cancelled the
            -- chunk's timer and the resume resends it (above), so a timer
            -- armed in between could only book a retry for the loading
            -- screen, or fire while the resume waits on ChatThrottleLib and
            -- step the index below a chunk whose genuine ACK is then
            -- discarded as stale. The wire anchor is timed from a completion
            -- inside the pause and never from one before it.
            describe("the ACK timer and wire anchor across a pause (#284)", function()
                --- Chunk 1 acked, chunk 2 issued and held in the queue.
                local function queueChunk2()
                    local completeOldest = holdCallbacks()
                    startSend(12)
                    completeOldest()
                    GBL:HandleAck("OfficerB", { chunk = 1 })
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                    assert.equals(2, state().sendChunkIndex,
                        "fixture: chunk 2 should be queued")
                    return completeOldest
                end

                --- Let ACK_TIMEOUT of wall clock pass. A timer armed for it
                --- fires; none armed is the behaviour under test, so this
                --- does not insist on one the way fireAckTimeout does.
                local function passAckTimeout()
                    MockWoW.serverTime = MockWoW.serverTime + GBL.SYNC_ACK_TIMEOUT
                    if Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT) > 0 then
                        Helpers.fireTimersAt(GBL.SYNC_ACK_TIMEOUT)
                    end
                end

                local function transmittedLine(chunk)
                    local found
                    for _, entry in ipairs(GBL:GetAuditTrail()) do
                        if entry.message:find("Chunk " .. chunk .. " transmitted (", 1, true) then
                            found = entry.message
                        end
                    end
                    return found
                end

                it("arms no ACK timer for a chunk that completes during the loading screen", function()
                    local completeOldest = queueChunk2()
                    GBL:OnLoadingScreenStart()
                    completeOldest()

                    assert.equals(0, Helpers.timersAt(GBL.SYNC_ACK_TIMEOUT),
                        "no ACK timer while sync is paused")
                    passAckTimeout()
                    GBL:OnLoadingScreenEnd()
                    local mark = #MockAce.sentCommMessages
                    cooldown()

                    assert.same({ 2 }, chunksSentSince(mark))
                    assert.same({}, state().chunkOutcomes[2].retryReasons,
                        "a loading screen is not wire loss")
                    assert.equals(0, state().sendRetryCount)
                end)

                -- As in the #295 case above, the ACK's own next-chunk timer
                -- is left pending: a second send chain (#306), which since
                -- #296 finds chunk 3 owed and issues nothing.
                it("accepts the chunk's ACK while the resume waits on ChatThrottleLib", function()
                    local completeOldest = queueChunk2()
                    GBL:OnLoadingScreenStart()
                    GBL:OnLoadingScreenEnd()
                    completeOldest()
                    _G.ChatThrottleLib = { avail = 100 }
                    local mark = #MockAce.sentCommMessages
                    cooldown()
                    assert.same({}, chunksSentSince(mark), "fixture: the resume should defer")

                    passAckTimeout()
                    GBL:HandleAck("OfficerB", { chunk = 2 })

                    assert.equals("ok", state().chunkOutcomes[2].outcome)
                    assert.is_false(logged("Discarded stale ACK for chunk 2"))
                    assert.same({}, state().chunkOutcomes[2].retryReasons)
                    _G.ChatThrottleLib = nil
                    Helpers.fireTimersAt(GBL.SYNC_CTL_BACKOFF_DELAY)
                    assert.same({ 3 }, chunksSentSince(mark))
                    MockWoW.serverTime = MockWoW.serverTime + 10
                    fireNextChunkDelay()
                    assert.is_true(GBL:GetSyncStatus().sending,
                        "the ACK's own chain must not run off the end and report the send complete")
                    assert.same({ 3 }, chunksSentSince(mark),
                        "the ACK's own chain must not move past chunk 3 unacknowledged")
                    assert.equals("pending", state().chunkOutcomes[3].outcome)
                end)

                it("times no ACK across the pause for a chunk sent before the loading screen", function()
                    startSend(12)
                    advanceTo(2)
                    assert.is_true(state().sendChunkTransmittedAt > 0,
                        "fixture: chunk 2 should be on the wire before the loading screen")
                    GBL:OnLoadingScreenStart()
                    MockWoW.serverTime = MockWoW.serverTime + 20

                    GBL:HandleAck("OfficerB", { chunk = 2 })

                    assert.equals("ok", state().chunkOutcomes[2].outcome)
                    assert.is_nil(state().chunkOutcomes[2].wireToAck,
                        "a reading across the loading screen is not a wire-to-ACK time")
                    GBL:OnLoadingScreenEnd()
                    local mark = #MockAce.sentCommMessages
                    cooldown()
                    assert.same({ 3 }, chunksSentSince(mark))
                end)

                it("names the pause on the line of a chunk that completes in it", function()
                    local completeOldest = queueChunk2()
                    GBL:OnLoadingScreenStart()
                    GBL:OnLoadingScreenEnd()
                    completeOldest()

                    local line = transmittedLine(2)
                    assert.is_not_nil(line, "no transmitted line for chunk 2")
                    assert.truthy(line:find("paused, no ACK timer", 1, true), line)
                    local before = transmittedLine(1)
                    assert.is_not_nil(before, "no transmitted line for chunk 1")
                    assert.falsy(before:find("paused", 1, true), before)
                end)

                -- Pin: passes before the fix too, and holds the anchor stamp
                -- for a completion inside the pause.
                it("times an ACK in the pause from the chunk's completion in it", function()
                    local completeOldest = queueChunk2()
                    GBL:OnLoadingScreenStart()
                    GBL:OnLoadingScreenEnd()
                    completeOldest()
                    MockWoW.serverTime = MockWoW.serverTime + 1

                    GBL:HandleAck("OfficerB", { chunk = 2 })

                    assert.equals("ok", state().chunkOutcomes[2].outcome)
                    assert.equals(1, state().chunkOutcomes[2].wireToAck)
                    local mark = #MockAce.sentCommMessages
                    cooldown()
                    assert.same({ 3 }, chunksSentSince(mark))
                end)

                -- The resend is still queued when the ACK lands, so the ACK
                -- answers the transmission that completed in the pause, and
                -- that completion's stamp is a valid anchor. The resend used
                -- to zero it (#295), which since the loading screen zeroes
                -- the anchor itself only ever threw this reading away.
                it("times an ACK that beats the resend from the chunk's completion in the pause", function()
                    local completeOldest = queueChunk2()
                    GBL:OnLoadingScreenStart()
                    GBL:OnLoadingScreenEnd()
                    completeOldest()
                    local completedAt = MockWoW.serverTime
                    local mark = #MockAce.sentCommMessages
                    cooldown()
                    assert.same({ 2 }, chunksSentSince(mark),
                        "fixture: chunk 2 resent and still queued")
                    MockWoW.serverTime = MockWoW.serverTime + 1

                    GBL:HandleAck("OfficerB", { chunk = 2 })

                    assert.equals("ok", state().chunkOutcomes[2].outcome)
                    assert.equals(MockWoW.serverTime - completedAt,
                        state().chunkOutcomes[2].wireToAck)
                end)
            end)
        end)

        -- Structural, on the shape of schema_version_spec's rung scan: it
        -- reads src/Sync.lua, so a tag written by hand, or an outcome word
        -- FinishSending never counts, fails here without anyone having to
        -- remember this case. It checks three things: every literal write of
        -- an outcome word, in either quote or the bracket spelling, is pinned
        -- to the function making it; every helper call names its word
        -- literally; and each word named is a counter FinishSending keeps.
        -- Sets rather than counts, so an empty scan fails and one word can be
        -- used at more than one site. Comments are dropped before any of it.
        it("keeps every abort outcome on one writer, in words the histogram counts", function()
            local fh = io.open("src/Sync.lua", "rb")
            assert.is_not_nil(fh, "could not read src/Sync.lua, so this proves nothing")
            local source = fh:read("*a")
            fh:close()

            local literalWrites, variableWrites, words, code = {}, {}, {}, {}
            local current
            for raw in source:gmatch("[^\r\n]+") do
                local fn = raw:match("^function GBL:([%w_]+)")
                if fn then
                    current = fn
                elseif raw:match("^function ") or raw:match("^local function ") then
                    current = nil
                end
                local line = raw:gsub("%-%-.*$", "")
                code[#code + 1] = line
                for _, pattern in ipairs({
                    "[%.%s]outcome%s*=%s*[\"']([%w_]+)[\"']",
                    "%[%s*[\"']outcome[\"']%s*%]%s*=%s*[\"']([%w_]+)[\"']",
                }) do
                    for word in line:gmatch(pattern) do
                        literalWrites[tostring(current) .. ":" .. word] = true
                    end
                end
                if line:match("[%.%s]outcome%s*=%s*[%a_]") then
                    variableWrites[tostring(current)] = true
                end
                if not line:match("^function GBL:_TagInFlightChunk") then
                    for args in line:gmatch("_TagInFlightChunk%s*(%b())") do
                        local word = args:match("^%(%s*[\"']([%w_]+)[\"']")
                        assert.is_not_nil(word,
                            "every _TagInFlightChunk call must name its outcome, got " .. args)
                        words[word] = true
                    end
                end
            end
            local function sorted(set)
                local out = {}
                for key in pairs(set) do out[#out + 1] = key end
                table.sort(out)
                return out
            end

            assert.same({ "HandleAck:ok", "HandleNack:ok", "SendNextChunk:pending" },
                sorted(literalWrites),
                "only the ACK, a NACK for the chunk after the owed one (#296),"
                    .. " and the chunk's own issue may write an outcome word")
            assert.same({ "_TagInFlightChunk" }, sorted(variableWrites),
                "only the helper may write an outcome it was handed")
            local tagged = sorted(words)
            assert.same({ "aborted", "busyAbort", "combatAbort", "disabledAbort",
                "sendFailed", "stallAbort", "zoneAbort" }, tagged)

            local counter = table.concat(code, "\n"):match("local outcomes = (%b{})")
            assert.is_not_nil(counter, "could not find FinishSending's outcome counter")
            for _, word in ipairs(tagged) do
                assert.is_not_nil(counter:find("[%s{,]" .. word .. "%s*=%s*0"),
                    word .. " is tagged but FinishSending never counts it")
            end
        end)
    end)

    ---------------------------------------------------------------------------
    -- Sender offline detection
    ---------------------------------------------------------------------------

    describe("sender offline detection", function()
        it("aborts receive when sender is offline", function()
            -- Set up guild roster with OfficerB offline
            MockWoW.guildRoster = {
                { name = "OfficerA-TestRealm", isOnline = true },
                { name = "OfficerB-TestRealm", isOnline = false },
            }

            -- Start receiving from OfficerB
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 3,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            assert.is_true(GBL:GetSyncStatus().receiving)

            -- Fire receive timeout — should detect offline and abort
            fireReceiveTimeout()

            assert.is_false(GBL:GetSyncStatus().receiving)
            -- Check audit trail mentions offline
            local trail = GBL:GetAuditTrail()
            local foundOffline = false
            for _, entry in ipairs(trail) do
                if entry.message:find("offline") then
                    foundOffline = true
                    break
                end
            end
            assert.is_true(foundOffline, "audit trail should mention offline")
        end)

        it("proceeds with NACK when sender is online", function()
            MockWoW.guildRoster = {
                { name = "OfficerA-TestRealm", isOnline = true },
                { name = "OfficerB-TestRealm", isOnline = true },
            }

            -- Requested, since only a session we asked for NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 3,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockAce.sentCommMessages = {}

            -- Fire timeout — should send NACK (sender is online)
            assert.is_true(fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals(1, #Sync.messagesOfType(GBL, "NACK", "OfficerB"))
        end)

        it("proceeds with NACK when sender not found in roster", function()
            MockWoW.guildRoster = {
                { name = "OfficerA-TestRealm", isOnline = true },
            }

            -- Requested, since only a session we asked for NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 3,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockAce.sentCommMessages = {}

            -- Fire timeout — nil return means proceed with NACK
            assert.is_true(fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals(1, #Sync.messagesOfType(GBL, "NACK", "OfficerB"))
        end)

        it("proceeds with NACK when roster is empty", function()
            MockWoW.guildRoster = {}

            -- Requested, since only a session we asked for NACKs (#309).
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 3,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockAce.sentCommMessages = {}

            assert.is_true(fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals(1, #Sync.messagesOfType(GBL, "NACK", "OfficerB"))
        end)
    end)

    ---------------------------------------------------------------------------
    -- Offline abort during sync operations
    ---------------------------------------------------------------------------

    describe("offline abort", function()
        it("SendChunk aborts send when target is offline", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Set up a sending state
            local tx = {
                id = "tx1", tab = 1, type = "deposit", player = "Someone",
                timestamp = MockWoW.serverTime - 100, itemID = 12345,
                itemName = "Test Item", count = 1,
            }
            table.insert(guildData.transactions, tx)

            -- Simulate receiving a sync request from OnlinePeer
            MockWoW.guildRoster = {
                { name = "OnlinePeer-TestRealm", isOnline = true },
            }
            GBL:UpdatePeer("OnlinePeer", {
                version = GBL.version, txCount = 0, dataHash = 99,
                lastScanTime = MockWoW.serverTime,
            })

            local requestMsg = GBL:Serialize({
                type = "SYNC_REQUEST",
                sinceTimestamp = 0,
                version = GBL.version,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            requestMsg = GBL._compressMessage(requestMsg)
            GBL:OnSyncMessage("GBLSync", requestMsg, "WHISPER", "OnlinePeer")

            assert.is_true(GBL:IsSyncing())

            -- Now mark peer as offline. The next attempt is the ACK ladder's
            -- retry of the chunk in flight, which the whisper gate refuses.
            -- (A bare SendNextChunk used to stand in for it, and passed only
            -- because it ran off the end of this one-chunk send and reported
            -- it complete, which is the false completion #306 describes; the
            -- offline check was never reached. Since #296 a stray call issues
            -- nothing.)
            MockWoW.guildRoster = {
                { name = "OnlinePeer-TestRealm", isOnline = false },
            }
            MockAce.sentCommMessages = {}

            -- Advance past the inter-chunk gap floor so the retry proceeds
            -- to the offline check instead of deferring.
            MockWoW.serverTime = MockWoW.serverTime + 2

            Sync.fireAckTimeout(GBL.SYNC_ACK_TIMEOUT)

            -- Aborted: the sending state is cleared and the block says why.
            assert.is_false(GBL:IsSyncing())
            local ended
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message:find("session ended by peer offline at chunk 1/1", 1, true) then
                    ended = entry.message
                end
            end
            assert.is_not_nil(ended, "the outcomes line should name the offline ending")
        end)

        it("RequestSync aborts receive when target is offline", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            MockWoW.guildRoster = {
                { name = "OfflinePeer-TestRealm", isOnline = false },
            }

            MockAce.sentCommMessages = {}
            GBL:RequestSync("OfflinePeer", 0)

            -- Should not have sent the request
            assert.equals(0, #MockAce.sentCommMessages)
            -- Receiving state should be cleaned up
            assert.is_false(GBL:IsSyncing())
        end)

        it("SendNack skips send when target is offline", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            MockWoW.guildRoster = {
                { name = "OfflinePeer-TestRealm", isOnline = false },
            }

            MockAce.sentCommMessages = {}
            GBL:SendNack("OfflinePeer", 1)

            -- No message sent
            assert.equals(0, #MockAce.sentCommMessages)
        end)
    end)

    ---------------------------------------------------------------------------
    -- SendSyncWhisper (safe whisper wrapper)
    ---------------------------------------------------------------------------

    describe("SendSyncWhisper", function()
        it("blocks whisper to offline target", function()
            MockWoW.guildRoster = {
                { name = "OfflinePeer-TestRealm", isOnline = false },
            }
            MockAce.sentCommMessages = {}

            local result = GBL:SendSyncWhisper("GBLSync", "test", "OfflinePeer")
            assert.is_false(result)
            assert.equals(0, #MockAce.sentCommMessages)
        end)

        it("allows whisper to online target", function()
            MockWoW.guildRoster = {
                { name = "OnlinePeer-TestRealm", isOnline = true },
            }
            MockAce.sentCommMessages = {}

            local result = GBL:SendSyncWhisper("GBLSync", "test", "OnlinePeer")
            assert.is_true(result)
            assert.equals(1, #MockAce.sentCommMessages)
            assert.equals("WHISPER", MockAce.sentCommMessages[1].distribution)
            assert.equals("OnlinePeer", MockAce.sentCommMessages[1].target)
        end)

        it("allows whisper when target not in roster (unknown)", function()
            MockWoW.guildRoster = {}
            MockAce.sentCommMessages = {}

            local result = GBL:SendSyncWhisper("GBLSync", "test", "UnknownPeer")
            assert.is_true(result)
            assert.equals(1, #MockAce.sentCommMessages)
        end)

        it("tracks whisper target in recentWhisperTargets", function()
            MockWoW.guildRoster = {
                { name = "OnlinePeer-TestRealm", isOnline = true },
            }

            GBL:SendSyncWhisper("GBLSync", "test", "OnlinePeer")
            assert.is_not_nil(GBL._recentWhisperTargets["OnlinePeer"])
            assert.equals(MockWoW.serverTime, GBL._recentWhisperTargets["OnlinePeer"])
        end)

        it("does not track offline target", function()
            MockWoW.guildRoster = {
                { name = "OfflinePeer-TestRealm", isOnline = false },
            }

            GBL:SendSyncWhisper("GBLSync", "test", "OfflinePeer")
            assert.is_nil(GBL._recentWhisperTargets["OfflinePeer"])
        end)
    end)
end)
