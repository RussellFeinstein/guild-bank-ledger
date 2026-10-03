------------------------------------------------------------------------
-- spec/sync_receive_spec.lua — Sync receive and intake
--
-- Split out of spec/sync_spec.lua (#116). Shared plumbing lives in
-- spec/sync_helpers.lua.
------------------------------------------------------------------------

local Helpers = require("spec.helpers")
local MockAce = Helpers.MockAce
local MockWoW = Helpers.MockWoW
local Sync = require("spec.sync_helpers")

describe("Sync receive and intake", function()
    local GBL
    local guildData

    local function request(fields) return Sync.request(GBL, fields) end

    before_each(function()
        GBL, guildData = Sync.setup()
    end)

    ---------------------------------------------------------------------------
    -- HandleSyncData (receiver side)
    ---------------------------------------------------------------------------

    describe("HandleSyncData", function()
        it("ACK is sent with ALERT priority", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = {}, moneyTransactions = {},
            })

            -- Find the ACK message
            local foundAck = false
            for _, sent in ipairs(MockAce.sentCommMessages) do
                if sent.distribution == "WHISPER" then
                    local ok, data = GBL:Deserialize(sent.text)
                    if ok and data.type == "ACK" then
                        assert.equals("ALERT", sent.prio,
                            "ACK should be sent with ALERT priority")
                        foundAck = true
                    end
                end
            end
            assert.is_true(foundAck, "expected an ACK message")
        end)

        it("stores non-duplicate transactions via StoreTx", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 2000, scanTime = 2000,
                        scannedBy = "OfficerB",
                        id = "deposit|Thrall|12345|5|1|0",
                    },
                },
                moneyTransactions = {},
            })

            assert.equals(1, #guildData.transactions)
            assert.equals("Thrall-TestRealm", guildData.transactions[1].player)
        end)

        it("drops duplicate transactions via dedup", function()
            -- Pre-mark a hash as seen
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|0"] = 2000

            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 2000, scanTime = 2000,
                        scannedBy = "OfficerB",
                        id = "deposit|Thrall|12345|5|1|0",
                    },
                },
                moneyTransactions = {},
            })

            -- Should NOT have stored (duplicate)
            assert.equals(0, #guildData.transactions)
        end)

        it("sends ACK after processing chunk", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
            })

            -- Should have sent an ACK
            assert.is_true(#MockAce.sentCommMessages > 0)
            local ack = MockAce.sentCommMessages[1]
            assert.equals("WHISPER", ack.distribution)
            assert.equals("OfficerB", ack.target)

            local ok, data = GBL:Deserialize(ack.text)
            assert.is_true(ok)
            assert.equals("ACK", data.type)
            assert.equals(1, data.chunk)
        end)

        it("fires GBL_SYNC_COMPLETE on last chunk", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
            })

            -- Check for GBL_SYNC_COMPLETE message
            local found = false
            for _, msg in ipairs(MockAce.sentMessages) do
                if msg.message == "GBL_SYNC_COMPLETE" then
                    found = true
                end
            end
            assert.is_true(found)
        end)

        it("updates syncState.lastSyncTimestamp on completion", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
            })

            assert.is_true(guildData.syncState.lastSyncTimestamp > 0)
        end)

        it("stores money transactions from sync", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {
                    {
                        type = "repair", player = "Jaina",
                        amount = 50000, timestamp = 3000,
                        scanTime = 3000, scannedBy = "OfficerB",
                        id = "repair|Jaina|50000|0",
                    },
                },
            })

            assert.equals(1, #guildData.moneyTransactions)
            assert.equals("Jaina-TestRealm", guildData.moneyTransactions[1].player)
        end)

        -- v0.30.2: receiver-side auto-bootstrap diagnostic. When a SYNC_DATA
        -- chunk arrives at chunk N>1 with no active receive session, it means
        -- the receiver missed an earlier abort signal — log it.
        it("logs auto-bootstrap when chunk > 1 arrives with no receive state", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 5,
                totalChunks = 10,
                transactions = {},
                moneyTransactions = {},
            })

            local trail = GBL:GetAuditTrail()
            local found = false
            for _, entry in ipairs(trail) do
                if entry.message:match("Auto%-bootstrap at chunk 5") then
                    found = true
                    break
                end
            end
            assert.is_true(found, "expected auto-bootstrap audit entry for chunk 5")
        end)

        it("does NOT log auto-bootstrap on legitimate chunk = 1 fresh start", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 3,
                transactions = {},
                moneyTransactions = {},
            })

            local trail = GBL:GetAuditTrail()
            for _, entry in ipairs(trail) do
                assert.is_nil(entry.message:match("Auto%-bootstrap"),
                    "chunk = 1 should not trigger auto-bootstrap log")
            end
        end)

        it("does NOT log auto-bootstrap or crash when chunk is nil", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Defensive: malformed payload with no chunk field. Existing
            -- code already silently ignores; the new audit gate must too.
            GBL:HandleSyncData("OfficerB", {
                totalChunks = 3,
                transactions = {},
                moneyTransactions = {},
            })

            local trail = GBL:GetAuditTrail()
            for _, entry in ipairs(trail) do
                assert.is_nil(entry.message:match("Auto%-bootstrap"),
                    "chunk = nil should not trigger auto-bootstrap log")
            end
        end)
    end)

    ---------------------------------------------------------------------------
    -- Initial chunk timeout
    ---------------------------------------------------------------------------

    describe("initial chunk timeout", function()
        it("uses ScheduleReceiveTimeout for initial request", function()
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 10, dataHash = 123 })
            MockWoW.pendingTimers = {}
            GBL:RequestSync("PeerA", 0)

            -- RequestSync now uses ScheduleReceiveTimeout (nackBackoff(0) = 20s)
            local found = false
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 20 and not timer.cancelled then
                    found = true
                end
            end
            assert.is_true(found,
                "Initial receive timeout should use ScheduleReceiveTimeout (20s)")
        end)

        it("subsequent chunk timeout uses standard RECEIVE_CHUNK_TIMEOUT", function()
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 10, dataHash = 123 })
            GBL:RequestSync("PeerA", 0)
            MockWoW.pendingTimers = {}

            -- Receive chunk 1 of 2 (triggers new timer for chunk 2)
            GBL:HandleSyncData("PeerA", {
                chunk = 1, totalChunks = 2,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })

            -- Inter-chunk timeout should use the standard 20s
            local found = false
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 20 and not timer.cancelled then
                    found = true
                end
            end
            assert.is_true(found, "Inter-chunk timeout should use 20s")
        end)
    end)

    ---------------------------------------------------------------------------
    -- Receive backstop (#280)
    --
    -- The MAX_RECEIVE_DURATION watchdog is gated on receiveStartTime > 0.
    -- RequestSync stamps it and the HandleSyncData auto-bootstrap did not, so
    -- a session opened by data we never asked for had no absolute cap, and
    -- FinishReceiving reported its length as the whole server clock. These
    -- move MockWoW.serverTime and never call SetReceiveStartTime, which
    -- would overwrite the stamp under test.
    ---------------------------------------------------------------------------

    describe("receive backstop (#280)", function()
        local function chunk(n, total)
            GBL:HandleSyncData("OfficerB", {
                chunk = n, totalChunks = total,
                transactions = {}, moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
        end

        local function startTime()
            return GBL:GetSyncStateForTests().receiveStartTime
        end

        local function logLine(pattern)
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message:match(pattern) then return entry.message end
            end
            return nil
        end

        local function nacksSent()
            local n = 0
            for _, msg in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(msg.text)
                if ok and type(data) == "table" and data.type == "NACK" then
                    n = n + 1
                end
            end
            return n
        end

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
        end)

        it("stamps the start time on a session opened by unsolicited data", function()
            chunk(1, 100)
            assert.is_true(GBL:GetSyncStatus().receiving,
                "fixture must bootstrap a receive from unsolicited data")
            assert.equals(MockWoW.serverTime, startTime())
        end)

        it("aborts an unsolicited session held past MAX_RECEIVE_DURATION", function()
            chunk(5, 100)
            assert.is_true(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}
            MockWoW.serverTime = MockWoW.serverTime + GBL.SYNC_MAX_RECEIVE_DURATION + 1

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_truthy(logLine("Receive timeout: stuck for >"),
                "the watchdog must end the session")
            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, nacksSent(), "an ended session must not NACK")
        end)

        it("keeps the first chunk's stamp for the rest of the session", function()
            chunk(1, 100)
            local t0 = MockWoW.serverTime
            MockWoW.serverTime = t0 + 100
            chunk(2, 100)
            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals(t0, startTime(),
                "a later chunk must not restart the clock the watchdog reads")
        end)

        it("reports the unsolicited session's own length when it completes", function()
            chunk(1, 2)
            MockWoW.serverTime = MockWoW.serverTime + 7
            chunk(2, 2)
            assert.is_false(GBL:GetSyncStatus().receiving)

            local line = logLine("Sync complete from OfficerB")
            assert.is_truthy(line, "expected the completion line")
            local chunks, secs = line:match("(%d+) chunks, (%d+)s")
            assert.equals(2, tonumber(chunks))
            assert.equals(7, tonumber(secs))
        end)

        it("aborts a requested session held past MAX_RECEIVE_DURATION", function()
            GBL:RequestSync("OfficerB", 0)
            chunk(1, 100)
            assert.is_true(GBL:GetSyncStatus().receiving)
            -- Still true only if RequestSync opened the session. Had it bailed,
            -- the chunk would have bootstrapped one stamped at the same instant
            -- and this case would stop pinning RequestSync's own stamp.
            assert.is_true(GBL:GetSyncStateForTests().receiveRequested,
                "RequestSync must have opened this session, not the bootstrap")
            MockAce.sentCommMessages = {}
            MockWoW.serverTime = MockWoW.serverTime + GBL.SYNC_MAX_RECEIVE_DURATION + 1

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_truthy(logLine("Receive timeout: stuck for >"),
                "the watchdog must end the session")
            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, nacksSent(), "an ended session must not NACK")
        end)
    end)

    ---------------------------------------------------------------------------
    -- Combat gate on unsolicited data (#289)
    --
    -- OnCombatStart ends a live receive and BUSYs the sender, but a chunk the
    -- sender issued before that BUSY landed still arrives. The auto-bootstrap
    -- opened a fresh receive on it with no combat check, and that receive ran
    -- the whole NACK ladder through the fight. Every case here enters through
    -- a state the client reaches: combat itself, the combat cooldown tail, and
    -- a loading screen's pause and tail, which the gate leaves alone.
    ---------------------------------------------------------------------------

    describe("combat gate on unsolicited data (#289)", function()
        -- Built fresh per call: the intake rewrites a record in place.
        local function payload(n, total)
            return {
                chunk = n, totalChunks = total,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 2000, scanTime = 2000,
                        scannedBy = "OfficerB",
                        id = "deposit|Thrall|12345|5|1|0",
                    },
                },
                moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            }
        end

        local function sentOfType(target, msgType)
            local out = {}
            for _, msg in ipairs(MockAce.sentCommMessages) do
                if msg.target == target then
                    local ok, data = GBL:Deserialize(msg.text)
                    if ok and type(data) == "table" and data.type == msgType then
                        out[#out + 1] = { data = data, prio = msg.prio }
                    end
                end
            end
            return out
        end

        -- Plain find, unlike the backstop describe's logLine, which matches a
        -- Lua pattern. The names differ so neither can be hoisted over the other.
        local function lineWith(text)
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message and entry.message:find(text, 1, true) then
                    return entry.message
                end
            end
            return nil
        end

        -- A receive from OfficerC ended by combat, the fight over, and the
        -- combat cooldown still running.
        local function enterCombatCooldown()
            GBL:RequestSync("OfficerC", 0)
            MockWoW.inCombat = true
            GBL:OnCombatStart()
            MockWoW.inCombat = false
            GBL:OnCombatEnd()
            assert.is_true(GBL:GetSyncStatus().combatPaused,
                "fixture: the cooldown has not run out")
            assert.is_false(GBL:GetSyncStatus().receiving)
        end

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
        end)

        after_each(function()
            MockWoW.inCombat = false
        end)

        it("opens no session in combat, where the same chunk out of combat does", function()
            MockWoW.inCombat = true
            GBL:HandleSyncData("OfficerB", payload(5, 10))

            assert.is_false(GBL:GetSyncStatus().receiving,
                "a chunk arriving in combat must not open a receive")
            assert.equals(0, #guildData.transactions, "nothing is stored in combat")
            assert.equals(0, #sentOfType("OfficerB", "ACK"), "nothing is acknowledged")
            assert.is_nil(GBL:GetSyncStateForTests().receiveTimer,
                "no receive timer is armed")

            -- The denominator: out of combat the same chunk opens the session
            -- and stores its record, so the zero above is a refusal and not a
            -- fixture that stores nothing.
            MockWoW.inCombat = false
            GBL:HandleSyncData("OfficerB", payload(5, 10))
            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals(1, #guildData.transactions)
        end)

        it("answers the sender with one BUSY naming combat, at NORMAL", function()
            MockWoW.inCombat = true
            GBL:HandleSyncData("OfficerB", payload(5, 10))

            local busy = sentOfType("OfficerB", "BUSY")
            assert.equals(1, #busy, "one chunk draws one BUSY")
            assert.equals("combat", busy[1].data.reason)
            -- At ALERT it could leave ahead of a message still queued for that
            -- peer at NORMAL, and the peer acts on whichever arrives second (#279).
            assert.equals("NORMAL", busy[1].prio)
        end)

        it("names the refusal in the sync log, and bootstraps nothing", function()
            MockWoW.inCombat = true
            GBL:HandleSyncData("OfficerB", payload(5, 10))

            assert.is_truthy(lineWith("Declined chunk 5 from OfficerB (in combat) - sent BUSY"))
            assert.is_nil(lineWith("Auto-bootstrap"),
                "a refused chunk opens no session, so nothing bootstraps")
        end)

        -- The sender can drop offline between its chunk and our answer. The
        -- line reports a whisper that went out, not one that was meant (#279).
        it("does not claim a BUSY the roster refused", function()
            MockWoW.guildRoster = {
                { name = "OfficerB-TestRealm", isOnline = false },
            }
            MockWoW.inCombat = true
            GBL:HandleSyncData("OfficerB", payload(5, 10))

            assert.equals(0, #sentOfType("OfficerB", "BUSY"))
            assert.is_truthy(lineWith("Blocked whisper to offline player: OfficerB"))
            local line = lineWith("Declined chunk 5 from OfficerB (in combat)")
            assert.is_truthy(line, "the refusal is logged either way")
            assert.is_nil(line:find("sent BUSY", 1, true),
                "no BUSY went out, got: " .. line)
            assert.is_false(GBL:GetSyncStatus().receiving)
        end)

        -- InCombatLockdown reads false the moment the fight ends, and the
        -- sender's ACK ladder can still be retransmitting the chunk then.
        it("refuses in the combat cooldown, where the live API already reads false", function()
            enterCombatCooldown()
            MockAce.sentCommMessages = {}

            GBL:HandleSyncData("OfficerC", payload(5, 10))

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, #guildData.transactions)
            assert.equals(1, #sentOfType("OfficerC", "BUSY"))
            assert.is_truthy(lineWith("Declined chunk 5 from OfficerC (combat cooldown)"))
        end)

        -- A fight inside a loading screen's tail runs both tails at once. The
        -- gate ignores the zone half, and must not drop the combat half with it.
        it("still refuses in the combat tail when a loading screen's tail overlaps it", function()
            GBL:RequestSync("OfficerC", 0)
            GBL:OnLoadingScreenStart()
            GBL:OnLoadingScreenEnd()
            MockWoW.inCombat = true
            GBL:OnCombatStart()
            MockWoW.inCombat = false
            GBL:OnCombatEnd()
            local status = GBL:GetSyncStatus()
            assert.is_true(status.zonePaused, "fixture: the zone tail is running")
            assert.is_true(status.combatPaused, "fixture: the combat tail is running")
            MockAce.sentCommMessages = {}

            GBL:HandleSyncData("OfficerC", payload(5, 10))

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(1, #sentOfType("OfficerC", "BUSY"))
            assert.is_truthy(lineWith("Declined chunk 5 from OfficerC (combat cooldown)"))
        end)

        -- A loading screen sends nobody a BUSY, so a chunk landing in its tail
        -- comes from a guildmate who is still sending. Refusing it only turned
        -- live partners away (a delivered session logged as ended by busy, a
        -- partner's receive of our paused send torn down), so the gate is
        -- combat only.
        it("takes a chunk in a loading screen's tail, which told nobody to stop", function()
            -- OnLoadingScreenStart only pauses a live session, so enter one,
            -- let the loading screen end, and end the session inside the tail.
            GBL:RequestSync("OfficerC", 0)
            GBL:OnLoadingScreenStart()
            GBL:OnLoadingScreenEnd()
            GBL:FinishReceiving("OfficerC")
            assert.is_true(GBL:GetSyncStatus().zonePaused, "fixture: the zone tail is running")
            assert.is_false(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}

            GBL:HandleSyncData("OfficerB", payload(5, 10))

            assert.is_true(GBL:GetSyncStatus().receiving, "the chunk opens a receive")
            assert.equals(1, #guildData.transactions)
            assert.equals(1, #sentOfType("OfficerB", "ACK"))
            assert.equals(0, #sentOfType("OfficerB", "BUSY"))
        end)

        -- An idle client sets no combatPaused at the pull, so nothing else
        -- would re-advertise after the fight and the refused records would
        -- wait for a heartbeat. HandleHello's combat arm sets the same flag.
        it("re-advertises after the fight when it refused a chunk while idle", function()
            MockWoW.inCombat = true
            GBL:OnCombatStart()
            assert.is_false(GBL:GetSyncStatus().combatPaused, "fixture: idle at the pull")
            GBL:HandleSyncData("OfficerB", payload(5, 10))
            assert.is_false(GBL:GetSyncStatus().receiving)

            MockWoW.inCombat = false
            MockAce.sentCommMessages = {}
            GBL:OnCombatEnd()

            local scheduled = 0
            for _, t in ipairs(MockWoW.pendingTimers) do
                if t.delay == 2 and not t.cancelled and not t.fired then
                    scheduled = scheduled + 1
                end
            end
            assert.equals(1, scheduled, "the fight's end should schedule a re-advertise")
            Helpers.fireTimersAt(2)

            local hello = false
            for _, msg in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(msg.text)
                if ok and type(data) == "table" and data.type == "HELLO"
                    and msg.distribution == "GUILD" then
                    hello = true
                end
            end
            assert.is_true(hello, "the re-advertise goes out to the guild")
        end)

        -- A loading screen pauses a live receive rather than ending it, so the
        -- sender's chunks keep arriving with zonePaused set, and nothing may
        -- turn them away. No door opens a receive while a combat term holds,
        -- so this pins the pause, not where the gate sits in the function.
        it("keeps taking the sender's chunks on a receive a loading screen paused", function()
            GBL:RequestSync("OfficerB", 0)
            GBL:OnLoadingScreenStart()
            GBL:OnLoadingScreenEnd()
            assert.is_true(GBL:GetSyncStatus().zonePaused,
                "fixture: the zone cooldown has not run out")
            assert.is_true(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}

            GBL:HandleSyncData("OfficerB", payload(1, 2))

            assert.equals(1, #guildData.transactions, "the chunk is stored")
            assert.equals(1, #sentOfType("OfficerB", "ACK"), "and acknowledged")
            assert.equals(0, #sentOfType("OfficerB", "BUSY"))
            assert.is_true(GBL:GetSyncStatus().receiving)
        end)
    end)

    ---------------------------------------------------------------------------
    -- A quiet receive nobody asked for (#309)
    --
    -- The auto-bootstrap opens a receive on any chunk that arrives with none
    -- open. When that chunk is a straggler from a sender that has stopped, the
    -- receive ran the whole NACK ladder at a peer discarding every NACK, and
    -- each HELLO round in those 140 seconds answered verdict=receiving. It now
    -- closes at its first timeout, and a sender still going reopens it with
    -- its next chunk.
    ---------------------------------------------------------------------------

    describe("quiet unrequested receive (#309)", function()
        -- Built fresh per call: the intake rewrites a record in place. With no
        -- k the chunk carries no records, so the receive stores nothing.
        local function payload(n, total, k)
            local transactions = {}
            if k then
                transactions[1] = {
                    type = "deposit", player = "Thrall" .. k,
                    itemID = 12340 + k, count = 5, tab = 1,
                    timestamp = 2000, scanTime = 2000,
                    scannedBy = "OfficerB",
                    id = "deposit|Thrall" .. k .. "|" .. (12340 + k) .. "|5|1|0",
                }
            end
            return {
                chunk = n, totalChunks = total,
                transactions = transactions,
                moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            }
        end

        local function sent(kind) return Sync.messagesOfType(GBL, kind) end

        local function logEntry(text)
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message:find(text, 1, true) then return entry end
            end
            return nil
        end

        local function state() return GBL:GetSyncStateForTests() end

        -- The post-sync HELLO goes out on a 0.5 to 2s timer. Only timers
        -- queued after `mark` count, so nothing the fixture scheduled in that
        -- range fires with it. Collected first, because a callback can
        -- schedule more.
        local function firePostSyncTimers(mark)
            local due = {}
            for i = mark + 1, #MockWoW.pendingTimers do
                local t = MockWoW.pendingTimers[i]
                if not t.cancelled and not t.fired
                    and t.delay >= 0.5 and t.delay <= 2 then
                    due[#due + 1] = t
                end
            end
            for _, t in ipairs(due) do
                t.fired = true
                t.callback()
            end
        end

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
        end)

        it("closes at its first timeout instead of sending a NACK", function()
            GBL:HandleSyncData("OfficerB", payload(5, 100, 1))
            assert.is_true(GBL:GetSyncStatus().receiving,
                "fixture must bootstrap a receive from unsolicited data")
            assert.is_false(state().receiveRequested)
            MockAce.sentCommMessages = {}

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_false(GBL:GetSyncStatus().receiving,
                "a quiet receive nobody asked for must close, not NACK")
            assert.equals(0, #sent("NACK"))
            local entry = logEntry(
                "Unrequested receive from OfficerB went quiet after 1 chunk(s), closing")
            assert.is_truthy(entry, "the close must say why in the sync log")
            assert.equals("INFO", entry.level, "a DEBUG line never reaches a capture")
        end)

        it("lets the next HELLO round pull instead of answering receiving", function()
            GBL:HandleSyncData("OfficerB", payload(5, 100, 1))
            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")
            assert.is_false(GBL:GetSyncStatus().receiving,
                "the quiet receive must be closed before the HELLO lands")
            GBL:ClearLog("sync")

            GBL:HandleHello("OfficerC", {
                type = "HELLO", version = GBL.version,
                minSyncVersion = GBL.MIN_SYNC_VERSION,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
                txCount = 99, dataHash = 12345, lastScanTime = 1000,
            })

            local round = logEntry("HELLO round OfficerC")
            assert.is_truthy(round, "expected the round line")
            assert.is_truthy(round.message:find("verdict=requested", 1, true),
                round.message)
            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.is_true(state().receiveRequested)
        end)

        -- Read off the wire, not the log: the post-sync line is written even
        -- when the forced-HELLO throttle drops the broadcast.
        it("advertises what the closed receive stored", function()
            GBL:HandleSyncData("OfficerB", payload(5, 100, 1))
            assert.equals(1, #guildData.transactions, "fixture must store the chunk")
            local mark = #MockWoW.pendingTimers
            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")
            assert.is_false(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}

            firePostSyncTimers(mark)

            local hellos = sent("HELLO")
            assert.equals(1, #hellos,
                "the post-sync HELLO is what restarts the pull after the close")
            assert.equals("GUILD", hellos[1].distribution)
        end)

        it("advertises nothing when the closed receive stored nothing", function()
            GBL:HandleSyncData("OfficerB", payload(5, 100))
            assert.equals(0, #guildData.transactions)
            local mark = #MockWoW.pendingTimers
            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")
            assert.is_false(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}

            firePostSyncTimers(mark)

            assert.equals(0, #sent("HELLO"))
        end)

        it("tells the sender nothing: no BUSY and no receipt", function()
            GBL:HandleSyncData("OfficerB", payload(5, 100, 1))
            MockAce.sentCommMessages = {}

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")
            assert.is_false(GBL:GetSyncStatus().receiving)

            assert.equals(0, #Sync.busySent(GBL),
                "a sender still going must not be told to stop")
            assert.equals(0, #sent("SYNC_RECEIPT"))
        end)

        it("reopens on the same sender's next chunk", function()
            GBL:HandleSyncData("OfficerB", payload(5, 100, 1))
            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")
            assert.is_false(GBL:GetSyncStatus().receiving)
            MockAce.sentCommMessages = {}

            GBL:HandleSyncData("OfficerB", payload(6, 100, 2))

            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals("OfficerB", state().receiveSource)
            assert.equals(1, state().receiveGot, "a fresh session, not the closed one")
            assert.equals(2, #guildData.transactions, "the chunk is stored")
            assert.equals(1, #sent("ACK"), "and acknowledged")
            assert.is_truthy(logEntry("Auto-bootstrap at chunk 6 from OfficerB"
                .. " (no receive open: a missed abort, or a quiet stream we closed)"),
                "the reopen must not blame a missed abort alone")
        end)

        it("leaves a requested receive on the NACK ladder", function()
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", payload(1, 100, 1))
            assert.is_true(state().receiveRequested,
                "RequestSync must have opened this session, not the bootstrap")
            MockAce.sentCommMessages = {}

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals(1, #sent("NACK"))
            assert.is_nil(logEntry("went quiet"))
        end)

        -- #293's state: a chunk that lands before the guild name is read
        -- opens a receive and returns before counting it or arming a timer.
        -- A loading screen's resume arms one. That receive sent no request,
        -- so it has none to repeat: the close comes before the zero-chunk
        -- resend.
        it("closes rather than resend a request it never sent", function()
            MockWoW.guild.name = nil
            GBL._cachedGuildName = nil
            GBL:HandleSyncData("OfficerB", payload(5, 100, 1))
            assert.is_true(GBL:GetSyncStatus().receiving,
                "fixture must open a receive before the guild name is read")
            assert.equals(0, state().receiveGot)
            assert.is_nil(state().receiveTimer, "and arm no timer (#293)")

            MockWoW.guild.name = "Test Guild"
            GBL:OnLoadingScreenStart()
            GBL:OnLoadingScreenEnd()
            Helpers.fireTimersAt(GBL.SYNC_ZONE_COOLDOWN)
            MockAce.sentCommMessages = {}

            assert.is_true(Sync.fireReceiveTimeout(),
                "the loading screen's resume must arm a receive timer")

            assert.is_false(GBL:GetSyncStatus().receiving,
                "a receive we never asked for must not resend a request")
            assert.equals(0, #sent("SYNC_REQUEST"))
            assert.is_truthy(logEntry(
                "Unrequested receive from OfficerB went quiet after 0 chunk(s), closing"))
        end)

        -- The offline arm comes first. Reading only "offline" from the trail
        -- would not show it: the bootstrap's ACK to an offline sender already
        -- logs "Blocked whisper to offline player" before the timer fires.
        it("leaves a sender gone offline to the offline arm", function()
            MockWoW.guildRoster = {
                { name = "OfficerA-TestRealm", isOnline = true },
                { name = "OfficerB-TestRealm", isOnline = false },
            }
            GBL:HandleSyncData("OfficerB", payload(5, 100, 1))
            assert.is_true(GBL:GetSyncStatus().receiving)

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.is_truthy(logEntry("Sender OfficerB offline, aborting receive"),
                "an offline sender is named as offline, not as quiet")
            assert.is_nil(logEntry("went quiet"))
        end)
    end)

    ---------------------------------------------------------------------------
    -- The receive position (#290, #321)
    --
    -- The NACK named receiveGot + 1, and receiveGot counts chunks taken, not
    -- the chunk the stream is on. A copy of the chunk just taken (its ACK was
    -- lost or late, or a loading screen resent it) put the count one ahead,
    -- and a receive that joined a stream part-way counted from zero. The NACK
    -- now names the chunk after the last one taken, read from the chunk's own
    -- number, and a copy of that chunk is acknowledged and skipped.
    ---------------------------------------------------------------------------

    describe("NACK names the chunk after the last one taken (#290)", function()
        -- One record per chunk, keyed on k, so a copy whose records are
        -- walked moves the stored or the duped count.
        local function chunkOf(n, total, k)
            return {
                chunk = n, totalChunks = total,
                transactions = {
                    {
                        type = "deposit", player = "Thrall" .. k,
                        itemID = 12340 + k, count = 5, tab = 1,
                        timestamp = 2000, scanTime = 2000,
                        scannedBy = "OfficerB",
                        id = "deposit|Thrall" .. k .. "|" .. (12340 + k) .. "|5|1|0",
                    },
                },
                moneyTransactions = {},
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            }
        end

        local function deliver(n, total, k)
            GBL:HandleSyncData("OfficerB", chunkOf(n, total, k or n))
        end

        local function sent(kind) return Sync.messagesOfType(GBL, kind) end

        local function chunksOf(kind)
            local out = {}
            for _, msg in ipairs(sent(kind)) do
                out[#out + 1] = msg.data.chunk
            end
            return out
        end

        local function logEntry(text)
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message:find(text, 1, true) then return entry end
            end
            return nil
        end

        local function state() return GBL:GetSyncStateForTests() end

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            GBL:RequestSync("OfficerB", 0)
            assert.is_true(state().receiveRequested,
                "fixture: a receive we asked for")
            MockAce.sentCommMessages = {}
        end)

        it("names the chunk after a copy of the last one", function()
            deliver(1, 5)
            deliver(2, 5)
            deliver(2, 5)
            MockAce.sentCommMessages = {}

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

            assert.same({ 3 }, chunksOf("NACK"))
        end)

        it("acknowledges a copy of the last chunk and skips its records", function()
            deliver(1, 5)
            deliver(2, 5)
            -- A real copy carries the records the first one did. This one
            -- carries a record nothing has seen, so a walk would store it.
            deliver(2, 5, 99)

            assert.same({ 1, 2, 2 }, chunksOf("ACK"), "the copy is acknowledged")
            assert.equals(2, #guildData.transactions, "the copy's records are not walked")
            assert.equals(2, state().receiveGot, "a copy is not a chunk taken")
            local entry = logEntry(
                "Repeated chunk 2/5 from OfficerB, already taken - ACKed, records skipped")
            assert.is_truthy(entry, "the skip must say so in the sync log")
            assert.equals("INFO", entry.level, "a DEBUG line never reaches a capture")
        end)

        -- The figures measure what the bucket filter sent twice, not what
        -- the wire did: a copy's records counted as duped inflated both the
        -- Redundancy line and the receipt the sender reads.
        it("leaves a copy out of the session's figures", function()
            deliver(1, 3)
            deliver(2, 3)
            deliver(2, 3)
            deliver(3, 3)

            assert.is_false(GBL:GetSyncStatus().receiving,
                "fixture: the session completed")
            local redundancy = logEntry("Redundancy from OfficerB: ")
            assert.is_truthy(redundancy, "fixture: a session with figures")
            assert.is_truthy(
                redundancy.message:find("0% duped (0/3 received)", 1, true),
                redundancy.message)
            local receipts = sent("SYNC_RECEIPT")
            assert.equals(1, #receipts)
            assert.equals(0, receipts[1].data.duped)
            assert.equals(3, receipts[1].data.stored)
            local complete = logEntry("Sync complete from OfficerB")
            assert.is_truthy(complete)
            assert.is_truthy(complete.message:find(", 3 chunks, 1 repeated, ", 1, true),
                complete.message)
        end)

        it("re-arms the receive timer on a copy, as on any chunk", function()
            deliver(1, 5)
            deliver(2, 5)
            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")
            assert.equals(1, state().receiveNackCount, "fixture: one NACK out")
            local before = state().receiveTimer

            deliver(2, 5)

            assert.equals(0, state().receiveNackCount,
                "a copy shows the sender is alive, so the NACK ladder starts over")
            assert.is_true(before.cancelled, "the NACK's timer is replaced")
            assert.is_truthy(state().receiveTimer)
            assert.are_not.equals(before, state().receiveTimer)
        end)

        it("takes a chunk with the same number and a different total", function()
            deliver(1, 5)
            deliver(2, 5)
            deliver(2, 6, 3)

            assert.equals(3, #guildData.transactions,
                "a different total is a different stream")
            assert.equals(3, state().receiveGot)
            assert.is_nil(logEntry("Repeated chunk"))
        end)

        -- Before anything is taken the position and the total are both 0,
        -- so a malformed chunk numbered 0 with a total of 0 matches them. A
        -- copy needs a chunk taken first; this one is read, as it was before.
        it("reads a chunk numbered 0 that arrives before any other", function()
            deliver(0, 0, 1)

            assert.equals(1, #guildData.transactions, "its record is read")
            assert.is_nil(logEntry("Repeated chunk"))
        end)

        -- In stop-and-wait a copy is of the chunk just taken. One from
        -- further back is walked and the position follows it, which costs
        -- that chunk once more. "At or below the highest" would instead skip
        -- a new stream's first chunks after a straggler from a dead one.
        it("walks a copy from further back and follows its number", function()
            deliver(1, 5)
            deliver(2, 5)
            deliver(1, 5)
            assert.equals(1, state().receiveDuped,
                "the copy's record is walked and counted as duped")
            MockAce.sentCommMessages = {}

            assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

            assert.same({ 2 }, chunksOf("NACK"))
        end)

        it("names the chunk after the last one taken when the NACKs run out", function()
            deliver(1, 5)
            deliver(2, 5)
            deliver(1, 5)

            for _ = 1, GBL.SYNC_MAX_NACK_RETRIES do
                assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")
            end
            assert.is_true(Sync.fireReceiveTimeout(), "the last timer gives up")

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.is_truthy(
                logEntry("Retry limit reached waiting on chunk 2 from OfficerB"),
                "the give-up names the chunk after the last one taken, not a count")
        end)

        it("reports the chunk a joined stream is on", function()
            deliver(5, 7)

            assert.equals("5/7", GBL:GetSyncStatus().receiveProgress)
            GBL:DisableSync()
            assert.is_truthy(logEntry("aborted - sync disabled at chunk 5/7"),
                "the disable names the chunk the stream was on, not a count")
        end)

        it("adds no repeat count to a clean session's summary", function()
            deliver(1, 3)
            deliver(2, 3)
            deliver(3, 3)

            local complete = logEntry("Sync complete from OfficerB")
            assert.is_truthy(complete)
            assert.is_truthy(complete.message:find(", 3 chunks, ", 1, true),
                complete.message)
            assert.is_nil(complete.message:find("repeated", 1, true), complete.message)
        end)

        -- The sender waits for each chunk's ACK before the next, so a stream
        -- we asked for starts at chunk 1. One that starts later was already
        -- running, and our request was ignored as a repeat.
        describe("a requested receive that joins a stream part-way (#321)", function()
            it("is marked as one we did not ask for", function()
                deliver(5, 7)

                assert.is_false(state().receiveRequested)
                local entry = logEntry("Receive from OfficerB opened at chunk 5:"
                    .. " joined a stream already running, not the one we asked for"
                    .. " (no receipt)")
                assert.is_truthy(entry, "the join must say so in the sync log")
                assert.equals("INFO", entry.level)
            end)

            it("sends no receipt for the part it saw", function()
                deliver(5, 7)
                deliver(6, 7)
                deliver(7, 7)

                assert.is_false(GBL:GetSyncStatus().receiving,
                    "fixture: the stream completed")
                assert.is_truthy(logEntry("Redundancy from OfficerB: "),
                    "fixture: a session with figures, which a request would earn a receipt for")
                assert.equals(0, #sent("SYNC_RECEIPT"))
            end)

            it("closes when it goes quiet instead of sending a NACK", function()
                deliver(5, 7)
                MockAce.sentCommMessages = {}

                assert.is_true(Sync.fireReceiveTimeout(), "a receive timer must be armed")

                assert.is_false(GBL:GetSyncStatus().receiving)
                assert.equals(0, #sent("NACK"))
                assert.is_truthy(logEntry(
                    "Unrequested receive from OfficerB went quiet after 1 chunk(s), closing"))
            end)

            it("keeps a receive that opens at chunk 1 as ours", function()
                deliver(1, 7)

                assert.is_true(state().receiveRequested)
                assert.is_nil(logEntry("joined a stream"))
            end)
        end)
    end)

    ---------------------------------------------------------------------------
    -- NormalizeRecordId
    ---------------------------------------------------------------------------

    describe("NormalizeRecordId", function()
        it("always adopts sender ID (sender-wins)", function()
            -- Local record stored with hour-101 ID
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475101,
                id = "deposit|Thrall|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"] = 3600 * 475101

            local idIndex = { ["deposit|Thrall|12345|5|1|475101:0"] = localTx }

            -- Incoming record with hour-100 ID (sender's ID adopted regardless)
            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475101:0", guildData, idIndex)
            assert.is_true(result)
            assert.equals("deposit|Thrall|12345|5|1|475100:0", localTx.id)
            assert.is_not_nil(guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"])
            assert.is_nil(guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"])
        end)

        it("adopts sender ID even when local ID is smaller", function()
            -- Local has smaller ID (hour-100), but sender-wins still adopts incoming
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"] = 3600 * 475100

            local idIndex = { ["deposit|Thrall|12345|5|1|475100:0"] = localTx }

            -- Incoming with hour-101 (larger, but sender-wins)
            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475101,
                id = "deposit|Thrall|12345|5|1|475101:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475100:0", guildData, idIndex)
            assert.is_true(result)
            assert.equals("deposit|Thrall|12345|5|1|475101:0", localTx.id)
            assert.equals(3600 * 475101, localTx.timestamp)
        end)

        it("handles money transactions and normalizes timestamp", function()
            local localTx = {
                type = "repair", player = "Thrall", amount = 50000,
                timestamp = 3600 * 475101,
                id = "repair|Thrall|50000|475101:0", _occurrence = 0,
            }
            table.insert(guildData.moneyTransactions, localTx)
            guildData.seenTxHashes["repair|Thrall|50000|475101:0"] = 3600 * 475101

            local idIndex = { ["repair|Thrall|50000|475101:0"] = localTx }

            local incoming = {
                type = "repair", player = "Thrall", amount = 50000,
                timestamp = 3600 * 475100,
                id = "repair|Thrall|50000|475100:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "repair|Thrall|50000|475101:0", guildData, idIndex)
            assert.is_true(result)
            assert.equals("repair|Thrall|50000|475100:0", localTx.id)
            assert.equals(3600 * 475100, localTx.timestamp)
        end)

        it("handles compacted record (not in transactions)", function()
            -- seenTxHashes has an entry but no corresponding record in transactions
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"] = 3600 * 475101

            local idIndex = {}  -- empty, record was compacted

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475101:0", guildData, idIndex)
            assert.is_true(result)
            -- seenTxHashes updated even though record not found
            assert.is_not_nil(guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"])
            assert.is_nil(guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"])
        end)

        it("updates idIndex after normalization", function()
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475101,
                id = "deposit|Thrall|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"] = 3600 * 475101

            local idIndex = { ["deposit|Thrall|12345|5|1|475101:0"] = localTx }

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }

            GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475101:0", guildData, idIndex)

            -- Caller should update idIndex; verify the record reference is still valid
            assert.equals("deposit|Thrall|12345|5|1|475100:0", localTx.id)
        end)
    end)

    ---------------------------------------------------------------------------
    -- HandleSyncData ID normalization
    ---------------------------------------------------------------------------

    describe("HandleSyncData normalization", function()
        it("normalizes IDs on fuzzy match during sync receive", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Pre-store a local record with hour-101 ID
            local localTx = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"] = 3600 * 475101 + 1800

            -- Receive same event with hour-100 ID (smaller, will win tiebreaker)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 2400,
                        id = "deposit|Thrall-TestRealm|12345|5|1|475100:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- Local record should be normalized to the sender's ID
            assert.equals("deposit|Thrall-TestRealm|12345|5|1|475100:0", localTx.id)
            -- No new record stored (it was a duplicate)
            assert.equals(1, #guildData.transactions)
            -- seenTxHashes updated
            assert.is_not_nil(guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475100:0"])
        end)

        it("stores new records normally alongside normalizations", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Pre-store a local record
            local localTx = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"] = 3600 * 475101 + 1800

            -- Receive: one fuzzy dup (normalize) + one genuinely new record
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 2400,
                        id = "deposit|Thrall-TestRealm|12345|5|1|475100:0",
                        _occurrence = 0,
                    },
                    {
                        type = "withdraw", player = "Jaina",
                        itemID = 99999, classID = 0, subclassID = 1,
                        count = 10, tab = 2,
                        timestamp = 5000,
                        id = "withdraw|Jaina-TestRealm|99999|10|2|1:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- 1 original (normalized) + 1 new = 2 total
            assert.equals(2, #guildData.transactions)
            assert.equals("deposit|Thrall-TestRealm|12345|5|1|475100:0", localTx.id)
        end)

        it("hash converges after normalization", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Local record with hour-101 ID
            local localTx = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"] = 3600 * 475101 + 1800

            -- Compute sender's hash (with hour-100 ID)
            local senderHash = GBL:HashString("deposit|Thrall-TestRealm|12345|5|1|475100:0")

            -- Receive with hour-100 ID
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 2400,
                        id = "deposit|Thrall-TestRealm|12345|5|1|475100:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- After FinishReceiving, our hash should match the sender's
            local localHash = GBL:ComputeDataHash(guildData)
            assert.equals(senderHash, localHash)
        end)
    end)

    ---------------------------------------------------------------------------
    -- NormalizeRecordId edge cases (J15-J18, G10)
    ---------------------------------------------------------------------------

    describe("NormalizeRecordId edge cases", function()
        it("returns false when incoming id is nil", function()
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475101,
                id = "deposit|Thrall|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"] = 3600 * 475101

            local idIndex = { ["deposit|Thrall|12345|5|1|475101:0"] = localTx }

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = nil, _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475101:0", guildData, idIndex)
            assert.is_false(result)
            -- Local record unchanged
            assert.equals("deposit|Thrall|12345|5|1|475101:0", localTx.id)
            assert.is_not_nil(guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"])
        end)

        it("returns false when incoming id equals matched key", function()
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"] = 3600 * 475100

            local idIndex = { ["deposit|Thrall|12345|5|1|475100:0"] = localTx }

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475100:0", guildData, idIndex)
            assert.is_false(result)
            -- Nothing changed
            assert.equals(3600 * 475100, localTx.timestamp)
        end)

        it("uses GetServerTime when incoming timestamp is nil", function()
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475101,
                id = "deposit|Thrall|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"] = 3600 * 475101

            local idIndex = { ["deposit|Thrall|12345|5|1|475101:0"] = localTx }

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = nil,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475101:0", guildData, idIndex)
            assert.is_true(result)
            -- nil timestamp now falls back to GetServerTime() instead of 0
            assert.equals(Helpers.MockWoW.serverTime, localTx.timestamp)
            assert.equals(Helpers.MockWoW.serverTime, guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"])
        end)

        it("updates seenTxHashes even when idIndex is nil", function()
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"] = 3600 * 475101

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475101:0", guildData, nil)
            assert.is_true(result)
            assert.is_not_nil(guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"])
            assert.is_nil(guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"])
        end)

        it("normalizes record with matching _occurrence=0", function()
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475101,
                id = "deposit|Thrall|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475101:0"] = 3600 * 475101

            local idIndex = { ["deposit|Thrall|12345|5|1|475101:0"] = localTx }

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }

            local result = GBL:NormalizeRecordId(incoming, "deposit|Thrall|12345|5|1|475101:0", guildData, idIndex)
            assert.is_true(result)
            assert.equals(0, localTx._occurrence)
        end)
    end)

    ---------------------------------------------------------------------------
    -- Multi-record normalization in same chunk (B3, B4)
    ---------------------------------------------------------------------------

    describe("multi-record normalization", function()
        it("normalizes two records in same chunk with correct idIndex updates", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            local localTx1 = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            local localTx2 = {
                type = "withdraw", player = "Jaina-TestRealm", itemID = 99999,
                classID = 0, subclassID = 1,
                count = 10, tab = 2, timestamp = 3600 * 475201 + 1800,
                id = "withdraw|Jaina-TestRealm|99999|10|2|475201:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx1)
            table.insert(guildData.transactions, localTx2)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"] = 3600 * 475101 + 1800
            guildData.seenTxHashes["withdraw|Jaina-TestRealm|99999|10|2|475201:0"] = 3600 * 475201 + 1800

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 2400,
                        id = "deposit|Thrall-TestRealm|12345|5|1|475100:0",
                        _occurrence = 0,
                    },
                    {
                        type = "withdraw", player = "Jaina",
                        itemID = 99999, classID = 0, subclassID = 1,
                        count = 10, tab = 2,
                        timestamp = 3600 * 475200 + 2400,
                        id = "withdraw|Jaina-TestRealm|99999|10|2|475200:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- Both records normalized
            assert.equals("deposit|Thrall-TestRealm|12345|5|1|475100:0", localTx1.id)
            assert.equals("withdraw|Jaina-TestRealm|99999|10|2|475200:0", localTx2.id)
            -- No new records stored
            assert.equals(2, #guildData.transactions)
            -- seenTxHashes updated
            assert.is_not_nil(guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475100:0"])
            assert.is_not_nil(guildData.seenTxHashes["withdraw|Jaina-TestRealm|99999|10|2|475200:0"])
            assert.is_nil(guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"])
            assert.is_nil(guildData.seenTxHashes["withdraw|Jaina-TestRealm|99999|10|2|475201:0"])
        end)

        it("handles mix of normalization and new record in same chunk", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            local localTx = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"] = 3600 * 475101 + 1800

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 2400,
                        id = "deposit|Thrall-TestRealm|12345|5|1|475100:0",
                        _occurrence = 0,
                    },
                    {
                        type = "deposit", player = "Arthas",
                        itemID = 55555, classID = 0, subclassID = 1,
                        count = 3, tab = 2,
                        timestamp = 3600 * 475300,
                        id = "deposit|Arthas-TestRealm|55555|3|2|475300:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            assert.equals("deposit|Thrall-TestRealm|12345|5|1|475100:0", localTx.id)
            assert.equals(2, #guildData.transactions)
            assert.is_not_nil(guildData.seenTxHashes["deposit|Arthas-TestRealm|55555|3|2|475300:0"])
        end)
    end)

    ---------------------------------------------------------------------------
    -- Hash cache invalidation after normalization (D6, D7)
    ---------------------------------------------------------------------------

    describe("hash cache invalidation after normalization", function()
        it("resets hash cache after normalization so GetDataHash recomputes", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            local localTx = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"] = 3600 * 475101 + 1800

            -- Populate cache
            local hashBefore = GBL:GetDataHash(guildData)
            assert.is_not.equals(0, hashBefore)

            -- Normalize via HandleSyncData (single chunk triggers FinishReceiving)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 2400,
                        id = "deposit|Thrall-TestRealm|12345|5|1|475100:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- Hash should be different (cache was invalidated and recomputed)
            local hashAfter = GBL:GetDataHash(guildData)
            assert.are_not.equals(hashBefore, hashAfter)
            -- Should match the hash of the normalized ID
            assert.equals(GBL:HashString("deposit|Thrall-TestRealm|12345|5|1|475100:0"), hashAfter)
        end)

        it("does NOT reset hash cache when no normalization occurred", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"] = 3600 * 475100

            -- Spy on ResetHashCache
            local originalReset = GBL.ResetHashCache
            local resetCalled = false
            GBL.ResetHashCache = function(self)
                resetCalled = true
                return originalReset(self)
            end

            -- Send exact duplicate (no normalization)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100,
                        id = "deposit|Thrall|12345|5|1|475100:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            GBL.ResetHashCache = originalReset
            assert.is_false(resetCalled)
        end)

        -- #330. The two cases above pin the reset at the end of a completed
        -- session. These pin the outcome wherever the session ends: both
        -- caches in src/Fingerprint.lua key on the guild table and the record
        -- count, an id rewritten in place moves neither, and a receive turned
        -- off by the Enable Sync checkbox ends through _ClearReceiveSession,
        -- which is not FinishReceiving. Asserted against an uncached compute
        -- of the records as they now are, as #265's pins are, rather than by
        -- counting resets.
        describe("an in-place rewrite and the cached fingerprint (#330)", function()
            local NEW_ID = Sync.REWRITE_NEW_ID

            -- GetBucketHashes hands back the cache's own table, so a read is
            -- copied before anything is compared with it.
            local function copyOf(map)
                local copy = {}
                for k, v in pairs(map) do copy[k] = v end
                return copy
            end

            --- The local copy under the id the sender will replace, with both
            -- caches warm over it, as a client that has been running has them.
            -- @return number, table The uncached hash and bucket map before
            local function seedWarm()
                GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
                Sync.seedRewritable(guildData)
                GBL:GetDataHash(guildData)
                GBL:GetBucketHashes(guildData)
                return GBL:ComputeDataHash(guildData),
                    copyOf(GBL:ComputeBucketHashes(guildData))
            end

            --- Chunk `n` of `total`, carrying the same event under the sender's
            -- id, so the receive adopts it in place and stores nothing.
            local function deliverRewrite(n, total)
                GBL:HandleSyncData("OfficerB", Sync.rewriteChunk(n, total))
            end

            --- Both cached answers against an uncached compute, after proving
            -- the fixture moved that compute: a cache that was never warm would
            -- otherwise pass by computing fresh.
            local function assertCurrent(hashBefore, bucketsBefore)
                assert.equals(NEW_ID, guildData.transactions[1].id,
                    "the fixture must have rewritten the id in place")
                assert.equals(1, #guildData.transactions,
                    "the rewrite must store nothing, or the record count moves")
                local hashNow = GBL:ComputeDataHash(guildData)
                local bucketsNow = copyOf(GBL:ComputeBucketHashes(guildData))
                assert.are_not.equals(hashBefore, hashNow,
                    "the rewrite must change the dataset hash")
                assert.are_not.same(bucketsBefore, bucketsNow,
                    "the rewrite must change a bucket hash")

                assert.equals(hashNow, GBL:GetDataHash(guildData))
                assert.same(bucketsNow, copyOf(GBL:GetBucketHashes(guildData)))
            end

            it("leaves no stale fingerprint when sync is turned off mid-receive",
            function()
                local hashBefore, bucketsBefore = seedWarm()

                deliverRewrite(1, 3)
                assert.is_true(GBL:GetSyncStatus().receiving,
                    "the receive must still be open when sync is turned off")
                GBL:DisableSync()

                assertCurrent(hashBefore, bucketsBefore)
            end)

            it("is current as soon as the chunk that rewrote the id is taken",
            function()
                local hashBefore, bucketsBefore = seedWarm()

                deliverRewrite(1, 2)
                assert.is_true(GBL:GetSyncStatus().receiving,
                    "the session must still be open, so FinishReceiving has not run")

                assertCurrent(hashBefore, bucketsBefore)
            end)

            it("holds every id rewrite in src/Sync.lua to the reset contract",
            function()
                -- Structural on purpose, after #265's case for the migration
                -- ladder: it reads which methods rewrite an id out of the
                -- source rather than from a list kept by hand, so a rewrite
                -- added later joins this case. Any other function defined at
                -- column zero ends the method above it: a file-scope local
                -- function, which is what keeps the incoming record
                -- reconstructSyncRecord fills out of the list, and an assigned
                -- one, the form the serve chain's prepStages and prepStep use.
                -- What it cannot see: an id written as ["id"] or through
                -- rawset, a whole record replaced at the same index, and
                -- whether the reset is on the path the rewrite takes. The
                -- behavioural cases above are what cover the one rewrite there is.
                local fh = io.open("src/Sync.lua", "rb")
                assert.is_not_nil(fh, "could not read src/Sync.lua, so this proves nothing")
                local source = fh:read("*a")
                fh:close()

                -- An assignment to a field named id, not a comparison with one.
                local function assignsId(line)
                    return line:match("%.id%s*=[^=]") or line:match("%.id%s*=%s*$")
                end

                local rewriters, writes, resets, current = {}, {}, {}, nil
                for line in source:gmatch("[^\r\n]+") do
                    -- Both spellings of a method: the file defines some with a
                    -- dot (GBL._syncState_setLastChunkBytes).
                    local fn = line:match("^function GBL[:.]([%w_]+)")
                    if fn then
                        current = fn
                    elseif line:match("^function ") or line:match("^local function ")
                        or line:match("^[%w_%.%[%]]+%s*=%s*function") then
                        current = nil
                    end
                    if current and not line:match("^%s*%-%-") then
                        if assignsId(line) and not writes[current] then
                            writes[current] = true
                            rewriters[#rewriters + 1] = current
                        end
                        if line:match("ResetHashCache%s*%(") then resets[current] = true end
                    end
                end

                -- Pinned as a list, because a scan that finds nothing would
                -- otherwise pass the loop below having checked nothing.
                assert.same({ "NormalizeRecordId" }, rewriters)
                for _, name in ipairs(rewriters) do
                    assert.is_true(resets[name] or false,
                        name .. " rewrites record.id and never calls ResetHashCache (#330)")
                end
            end)
        end)
    end)

    ---------------------------------------------------------------------------
    -- seenTxHashes atomic update (K19)
    ---------------------------------------------------------------------------

    describe("seenTxHashes atomic update", function()
        it("seenTxHashes has only new key after normalization (old key removed)", function()
            local oldKey = "deposit|Thrall|12345|5|1|475101:0"
            local newKey = "deposit|Thrall|12345|5|1|475100:0"
            guildData.seenTxHashes[oldKey] = 3600 * 475101

            -- Count keys before
            local countBefore = 0
            for _ in pairs(guildData.seenTxHashes) do countBefore = countBefore + 1 end
            assert.equals(1, countBefore)

            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475101,
                id = oldKey, _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            local idIndex = { [oldKey] = localTx }

            local incoming = {
                type = "deposit", player = "Thrall", itemID = 12345,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = newKey, _occurrence = 0,
            }

            GBL:NormalizeRecordId(incoming, oldKey, guildData, idIndex)

            -- Count keys after
            local countAfter = 0
            for _ in pairs(guildData.seenTxHashes) do countAfter = countAfter + 1 end
            assert.equals(1, countAfter)

            assert.equals(3600 * 475100, guildData.seenTxHashes[newKey])
            assert.is_nil(guildData.seenTxHashes[oldKey])
        end)
    end)

    ---------------------------------------------------------------------------
    -- Occurrence index during sync (G11)
    ---------------------------------------------------------------------------

    describe("occurrence index during sync", function()
        it("different occurrence in sync chunk treated as new record, not normalized", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Local has :0 occurrence
            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes["deposit|Thrall|12345|5|1|475100:0"] = 3600 * 475100

            -- Incoming has :1 occurrence (second identical tx in same hour)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100,
                        id = "deposit|Thrall|12345|5|1|475100:1",
                        _occurrence = 1,
                    },
                },
                moneyTransactions = {},
            })

            -- Should be stored as a new record, not normalized
            assert.equals(2, #guildData.transactions)
            assert.equals("deposit|Thrall|12345|5|1|475100:0", localTx.id)
        end)
    end)

    ---------------------------------------------------------------------------
    -- Field reconstruction on receive
    ---------------------------------------------------------------------------

    describe("reconstructSyncRecord", function()
        it("restores stripped fields on received item transactions", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Simulate receiving a stripped record (no category, tabName, scanTime, etc.)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        classID = 0, subclassID = 3,
                        timestamp = 2000,
                        id = "deposit|Thrall|12345|5|1|0:2",
                    },
                },
                moneyTransactions = {},
            })

            assert.equals(1, #guildData.transactions)
            local stored = guildData.transactions[1]
            -- Reconstructed fields
            assert.equals("flask", stored.category)
            assert.equals(2, stored._occurrence)
            assert.equals("sync:OfficerB-TestRealm", stored.scannedBy)
            assert.is_number(stored.scanTime)
        end)

        it("restores fields on money transactions", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {
                    {
                        type = "deposit", player = "Jaina",
                        amount = 50000, timestamp = 3000,
                        id = "deposit|Jaina|50000|0:0",
                    },
                },
            })

            assert.equals(1, #guildData.moneyTransactions)
            local stored = guildData.moneyTransactions[1]
            assert.equals(0, stored._occurrence)
            assert.equals("sync:OfficerB-TestRealm", stored.scannedBy)
            assert.is_number(stored.scanTime)
        end)

        it("recovers timestamp from id when missing (old-version records)", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "withdraw", player = "Flamess",
                        itemID = 243954, count = 2, classID = 8, subclassID = 2,
                        id = "withdraw|Flamess|243954|2|0|493180",
                        -- no timestamp, no tab — simulates old-version record
                    },
                },
                moneyTransactions = {},
            })

            assert.equals(1, #guildData.transactions)
            local stored = guildData.transactions[1]
            -- timestamp recovered from timeSlot 493180 * 3600
            assert.equals(493180 * 3600, stored.timestamp)
            assert.equals("sync:OfficerB-TestRealm", stored.scannedBy)
        end)
    end)

    ---------------------------------------------------------------------------
    -- reconstructSyncRecord pipeline (H12, H13)
    ---------------------------------------------------------------------------

    describe("reconstructSyncRecord pipeline", function()
        it("reconstructs record without timestamp or id and stores it", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        -- No id, no timestamp
                    },
                },
                moneyTransactions = {},
            })

            assert.equals(1, #guildData.transactions)
            local stored = guildData.transactions[1]
            assert.is_not_nil(stored.id)
            assert.is_truthy(stored.id:find(":0$"))
            assert.equals(MockWoW.serverTime, stored.timestamp)
            assert.is_truthy(stored.scannedBy:find("^sync:"))
        end)

        it("recovers timestamp from ID timeSlot when timestamp is missing", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        id = "deposit|Thrall|12345|5|1|475100:0",
                        -- No timestamp — should recover from ID
                    },
                },
                moneyTransactions = {},
            })

            assert.equals(1, #guildData.transactions)
            local stored = guildData.transactions[1]
            assert.equals(475100 * 3600, stored.timestamp)
            assert.equals("deposit|Thrall|12345|5|1|475100:0", stored.id)
        end)
    end)

    ---------------------------------------------------------------------------
    -- Corrupted record rejection (v0.12.2)
    ---------------------------------------------------------------------------

    describe("corrupted record rejection", function()
        it("rejects record with missing type from sync", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        -- Missing type field (AceSerializer corruption)
                        player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 475100,
                        id = "|Thrall|12345|5|1|475100:0",
                    },
                    {
                        -- Valid record
                        type = "deposit", player = "Jaina",
                        itemID = 99999, classID = 0, subclassID = 1,
                        count = 10, tab = 2,
                        timestamp = 3600 * 475200,
                        id = "deposit|Jaina|99999|10|2|475200:0",
                    },
                },
                moneyTransactions = {
                    {
                        -- Missing player field
                        type = "repair",
                        amount = 50000,
                        timestamp = 3600 * 475300,
                        id = "repair||50000|475300:0",
                    },
                },
            })

            -- Only the valid record should be stored
            assert.equals(1, #guildData.transactions)
            assert.equals("Jaina-TestRealm", guildData.transactions[1].player)
            assert.equals(0, #guildData.moneyTransactions)
        end)
    end)

    ---------------------------------------------------------------------------
    -- Sync intake validation (#68)
    --
    -- DATA-MODEL.md section 8 measured what got through: 223 of 1,912 records
    -- received via sync carried at least one mangled key name, against zero of
    -- 10,398 locally scanned ones. Intake checked only that type and player were
    -- non-empty, so a type reading "wN260370" was stored happily.
    ---------------------------------------------------------------------------
    describe("sync intake validation", function()
        local BASE_TS = 3600 * 475100

        --- A well-formed item record, for tests to damage one field of.
        local function itemRecord(overrides)
            local rec = {
                type = "deposit", player = "Thrall", itemID = 12345,
                classID = 0, subclassID = 5, count = 5, tab = 1,
                timestamp = BASE_TS,
                id = "deposit|Thrall|12345|5|1|475100:0",
            }
            for k, v in pairs(overrides or {}) do
                if v == "\0nil" then rec[k] = nil else rec[k] = v end
            end
            return rec
        end

        local function receive(records)
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = records, moneyTransactions = {},
            })
        end

        describe("rejects", function()
            it("a type outside the enum", function()
                -- The exact damage shape from the measured population.
                receive({ itemRecord{ type = "wN260370" } })
                assert.equals(0, #guildData.transactions)
            end)

            it("a record that is neither an item nor a money record", function()
                -- buildPrefix branches on itemID, so a record with neither field
                -- takes the money path and collides with every other such record
                -- from the same player, type and hour.
                receive({ itemRecord{ itemID = "\0nil" } })
                assert.equals(0, #guildData.transactions)
            end)

            it("a record claiming to be both", function()
                receive({ itemRecord{ amount = 50000 } })
                assert.equals(0, #guildData.transactions)
            end)

            it("a non-numeric count", function()
                receive({ itemRecord{ count = "5" } })
                assert.equals(0, #guildData.transactions)
            end)

            it("a non-numeric timestamp", function()
                -- This one was invisible before: IsValidTimestamp checks the
                -- type first, so a string timestamp was silently replaced with
                -- receipt time and the record was filed in the wrong 6-hour
                -- bucket, where it differed from every peer forever.
                receive({ itemRecord{ timestamp = "1775580307" } })
                assert.equals(0, #guildData.transactions)
            end)

            it("a non-string id", function()
                -- reconstructSyncRecord calls record.id:match before any of the
                -- old checks ran, so this crashed intake rather than failing it.
                receive({ itemRecord{ id = 12345 } })
                assert.equals(0, #guildData.transactions)
            end)

            it("a non-string player", function()
                receive({ itemRecord{ player = 99 } })
                assert.equals(0, #guildData.transactions)
            end)
        end)

        describe("repairs rather than rejects", function()
            it("an item record that lost subclassID in transit", function()
                -- 195 of the 223 damaged records lost only this. It is derivable
                -- from itemID through the same call CreateTxRecord uses, so
                -- rejecting them would throw away recoverable data.
                MockWoW.itemInfo[12345] = {
                    name = "Test Flask", classID = 0, subclassID = 3,
                }
                receive({ itemRecord{ subclassID = "\0nil", timessID = 3 } })

                assert.equals(1, #guildData.transactions)
                assert.equals(3, guildData.transactions[1].subclassID)
            end)

            it("and recomputes the category from the repaired fields", function()
                MockWoW.itemInfo[12345] = {
                    name = "Test Flask", classID = 0, subclassID = 3,
                }
                receive({ itemRecord{ subclassID = "\0nil", category = "unknown" } })

                assert.equals(1, #guildData.transactions)
                assert.equals("flask", guildData.transactions[1].category)
            end)

            it("a non-numeric classID, before the type check can reject it", function()
                -- Ordering guard: repair has to run first or the type check
                -- rejects exactly the records repair exists to save.
                MockWoW.itemInfo[12345] = {
                    name = "Test Flask", classID = 0, subclassID = 3,
                }
                receive({ itemRecord{ classID = "0" } })

                assert.equals(1, #guildData.transactions)
                assert.equals(0, guildData.transactions[1].classID)
            end)
        end)

        it("leaves an unknown key untouched", function()
            -- The forward-tolerance guard, and the most important test here.
            -- A whitelist at intake would turn every future additive field into
            -- a compatibility break needing a floor raise.
            receive({ itemRecord{ someFutureField = "hello" } })

            assert.equals(1, #guildData.transactions)
            assert.equals("hello", guildData.transactions[1].someFutureField)
        end)

        describe("accounting", function()
            it("counts a reject as a reject, not as a duplicate", function()
                -- Before this, a rejected record incremented the dupe counter,
                -- so total rejection was indistinguishable from perfect
                -- convergence: the redundancy line read 100% duped, which the
                -- decision rule in .claude/rules/sync.md reads as "the bucket filter is
                -- doing the work, skip". Asserted through the emitted summary
                -- rather than the counters, because FinishReceiving clears
                -- those before anything outside the sync can read them.
                receive({
                    itemRecord{ type = "wN260370" },
                    itemRecord{ id = "deposit|Thrall|12345|5|1|475101:0",
                                timestamp = BASE_TS + 3600 },
                })

                local rejectLine, redundancyLine
                for _, e in ipairs(GBL:GetLog("sync")) do
                    if e.message:find("Rejected 1 record", 1, true) then
                        rejectLine = e.message
                    elseif e.message:find("Redundancy from", 1, true) then
                        redundancyLine = e.message
                    end
                end

                assert.is_string(rejectLine)
                assert.is_string(redundancyLine)
                -- One good record in, none duplicated. The rejected one is not
                -- in this line's denominator at all.
                assert.truthy(redundancyLine:find("0% duped (0/1 received)", 1, true),
                    "redundancy line should not count the reject: " .. redundancyLine)
            end)

            it("names the failing field in the sync log", function()
                receive({ itemRecord{ count = "5" } })

                local found = false
                for _, e in ipairs(GBL:GetLog("sync")) do
                    if e.message:find("count", 1, true)
                        and e.message:lower():find("reject", 1, true) then
                        found = true
                    end
                end
                assert.is_true(found, "expected a reject entry naming count")
            end)
        end)
    end)

    ---------------------------------------------------------------------------
    -- Epoch-0 (bucket 0) diagnostic
    ---------------------------------------------------------------------------

    describe("epoch-0 diagnostic", function()
        it("CollectEpochZeroRecords classifies bucket-0 records", function()
            local gd = {
                transactions = {
                    -- epoch-0 id, invalid timestamp (legacy corrupt record)
                    { type = "deposit", player = "P1", itemID = 123, count = 1, tab = 1,
                      id = "deposit|P1|123|1|1|0:0", timestamp = 0,
                      scannedBy = "sync:PeerX-Realm" },
                    -- epoch-0 id but repaired (valid) timestamp: the leak case where
                    -- the timestamp was fixed at intake but the id still says slot 0
                    { type = "deposit", player = "P1", itemID = 123, count = 1, tab = 1,
                      id = "deposit|P1|123|1|1|0:1", timestamp = 475100 * 3600,
                      scannedBy = "sync:PeerX-Realm" },
                    -- no-pipe id + epoch-0 timestamp: bucket 0 via the timestamp fallback
                    { type = "deposit", player = "P3", itemID = 7, count = 1, tab = 1,
                      id = "nopipe:0", timestamp = 0, scannedBy = "sync:PeerY-Realm" },
                    -- valid record in a real bucket: must be excluded
                    { type = "deposit", player = "P4", itemID = 9, count = 1, tab = 1,
                      id = "deposit|P4|9|1|1|475100:0", timestamp = 475100 * 3600,
                      scannedBy = "Me-Realm" },
                },
                moneyTransactions = {
                    -- epoch-0 id money record
                    { type = "withdraw", player = "P2", amount = 500,
                      id = "withdraw|P2|500|0:0", timestamp = 0, scannedBy = "Me-Realm" },
                },
            }

            local r = GBL:CollectEpochZeroRecords(gd)
            assert.equals(4, r.count)
            assert.equals(3, r.items)
            assert.equals(1, r.money)
            assert.equals(1, r.validTs)
            assert.equals(3, r.invalidTs)
            assert.equals(3, r.sources)
            assert.equals(2, r.byScannedBy["sync:PeerX-Realm"])
            assert.equals(1, r.byScannedBy["sync:PeerY-Realm"])
            assert.equals(1, r.byScannedBy["Me-Realm"])
            assert.equals(4, #r.samples)
        end)

        it("CollectEpochZeroRecords returns zeros for clean data", function()
            local gd = {
                transactions = {
                    { type = "deposit", player = "P1", itemID = 123, count = 1, tab = 1,
                      id = "deposit|P1|123|1|1|475100:0", timestamp = 475100 * 3600,
                      scannedBy = "Me-Realm" },
                },
                moneyTransactions = {},
            }
            local r = GBL:CollectEpochZeroRecords(gd)
            assert.equals(0, r.count)
            assert.equals(0, r.items)
            assert.equals(0, r.money)
            assert.equals(0, r.sources)
            assert.equals(0, #r.samples)
        end)

        it("CollectEpochZeroRecords caps samples at 10", function()
            local txs = {}
            for i = 1, 15 do
                txs[i] = { type = "deposit", player = "P1", itemID = 1, count = 1, tab = 1,
                           id = "deposit|P1|1|1|1|0:" .. i, timestamp = 0,
                           scannedBy = "sync:PeerX-Realm" }
            end
            local r = GBL:CollectEpochZeroRecords({ transactions = txs, moneyTransactions = {} })
            assert.equals(15, r.count)
            assert.equals(10, #r.samples)
        end)

        it("CollectEpochZeroRecords tolerates nil guildData", function()
            local r = GBL:CollectEpochZeroRecords(nil)
            assert.equals(0, r.count)
            assert.equals(0, #r.samples)
        end)
    end)

    ---------------------------------------------------------------------------
    -- v0.28.8: receiver-side redundancy metric
    ---------------------------------------------------------------------------
    describe("v0.28.8 redundancy metric", function()
        local function findRedundancyLine()
            local trail = GBL:GetAuditTrail()
            for _, entry in ipairs(trail) do
                if entry.message:find("Redundancy from") then
                    return entry.message
                end
            end
            return nil
        end

        local function makeItemTx(idSuffix)
            return {
                type = "deposit", player = "Thrall",
                itemID = 12345, classID = 0, subclassID = 5,
                count = 5, tab = 1,
                timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:" .. idSuffix,
            }
        end

        local function makeMoneyTx(idSuffix)
            return {
                type = "deposit", player = "Thrall",
                amount = 10000,
                timestamp = 3600 * 475100,
                id = "money|Thrall|deposit|10000|" .. idSuffix,
            }
        end

        it("emits items+money split with mixed dupes (50% items, 75% money)", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Pre-mark 2 of 4 items + 3 of 4 money tx as already seen
            guildData.seenTxHashes[makeItemTx("a").id] = 3600 * 475100
            guildData.seenTxHashes[makeItemTx("b").id] = 3600 * 475100
            guildData.seenTxHashes[makeMoneyTx("a").id] = 3600 * 475100
            guildData.seenTxHashes[makeMoneyTx("b").id] = 3600 * 475100
            guildData.seenTxHashes[makeMoneyTx("c").id] = 3600 * 475100

            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = {
                    makeItemTx("a"), makeItemTx("b"),  -- dupes
                    makeItemTx("c"), makeItemTx("d"),  -- new
                },
                moneyTransactions = {
                    makeMoneyTx("a"), makeMoneyTx("b"), makeMoneyTx("c"),  -- dupes
                    makeMoneyTx("d"),  -- new
                },
            })

            local line = findRedundancyLine()
            assert.is_not_nil(line, "Redundancy line should be emitted")
            assert.is_truthy(line:find("Redundancy from OfficerB"))
            -- 5 dupes / 8 received = 62.5% → rounds to 63%
            assert.is_truthy(line:find("63%% duped %(5/8 received%)"),
                "expected '63% duped (5/8 received)', got: " .. line)
            assert.is_truthy(line:find("items: 50%% %(2/4%)"),
                "expected 'items: 50% (2/4)', got: " .. line)
            assert.is_truthy(line:find("money: 75%% %(3/4%)"),
                "expected 'money: 75% (3/4)', got: " .. line)
        end)

        it("emits 100% duped when all records are duplicates", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            guildData.seenTxHashes[makeItemTx("a").id] = 3600 * 475100
            guildData.seenTxHashes[makeMoneyTx("a").id] = 3600 * 475100

            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = { makeItemTx("a") },
                moneyTransactions = { makeMoneyTx("a") },
            })

            local line = findRedundancyLine()
            assert.is_not_nil(line)
            assert.is_truthy(line:find("100%% duped %(2/2 received%)"),
                "expected '100% duped (2/2 received)', got: " .. line)
        end)

        it("emits 0% duped when all records are new", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = { makeItemTx("a"), makeItemTx("b") },
                moneyTransactions = { makeMoneyTx("a") },
            })

            local line = findRedundancyLine()
            assert.is_not_nil(line)
            assert.is_truthy(line:find("0%% duped %(0/3 received%)"),
                "expected '0% duped (0/3 received)', got: " .. line)
        end)

        it("suppresses redundancy line entirely on empty sync", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
            })

            local line = findRedundancyLine()
            assert.is_nil(line, "Redundancy line should NOT appear for empty sync")
        end)

        it("omits items segment when only money records received", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = {},
                moneyTransactions = { makeMoneyTx("a") },
            })

            local line = findRedundancyLine()
            assert.is_not_nil(line)
            assert.is_nil(line:find("items:"),
                "items segment should be omitted, got: " .. line)
            assert.is_truthy(line:find("money: 0%% %(0/1%)"),
                "expected 'money: 0% (0/1)', got: " .. line)
        end)

        it("per-chunk audit includes running dup percentage", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            guildData.seenTxHashes[makeItemTx("a").id] = 3600 * 475100

            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 2,
                transactions = { makeItemTx("a"), makeItemTx("b") },
                moneyTransactions = {},
            })

            local trail = GBL:GetAuditTrail()
            local chunkLine = nil
            for _, entry in ipairs(trail) do
                if entry.message:find("Received chunk 1/2") then
                    chunkLine = entry.message
                    break
                end
            end
            assert.is_not_nil(chunkLine)
            -- 1 dupe / 2 received = 50%
            assert.is_truthy(chunkLine:find("50%% dup"),
                "expected '50% dup' in per-chunk line, got: " .. chunkLine)
        end)
    end)

    ---------------------------------------------------------------------------
    -- SYNC_RECEIPT (#237)
    --
    -- The receiver whispers its redundancy figures to the peer that served it,
    -- so the number the v0.28.8 decision rule asks for exists on the side that
    -- holds capLastTranche. Log-only: nothing on the sending side acts on it.
    ---------------------------------------------------------------------------

    describe("SYNC_RECEIPT", function()
        local function makeItemTx(idSuffix)
            return {
                type = "deposit", player = "Thrall",
                itemID = 12345, classID = 0, subclassID = 5,
                count = 5, tab = 1,
                timestamp = 3600 * 475100,
                id = "deposit|Thrall|12345|5|1|475100:" .. idSuffix,
            }
        end

        local function makeMoneyTx(idSuffix)
            return {
                type = "deposit", player = "Thrall",
                amount = 10000,
                timestamp = 3600 * 475100,
                id = "money|Thrall|deposit|10000|" .. idSuffix,
            }
        end

        -- No id and no itemID, so intake refuses it rather than storing or
        -- deduping it.
        local function makeJunkTx()
            return { type = "deposit", player = "Thrall", count = 1 }
        end

        local function findReceipt()
            for _, sent in ipairs(MockAce.sentCommMessages) do
                if sent.distribution == "WHISPER" then
                    local ok, data = GBL:Deserialize(sent.text)
                    if ok and type(data) == "table"
                        and data.type == "SYNC_RECEIPT" then
                        return data, sent
                    end
                end
            end
            return nil
        end

        local function findLine(needle)
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message:find(needle, 1, true) then
                    return entry.message
                end
            end
            return nil
        end

        --- Drive a receive that ends the way the completion branch ends it:
        -- we asked for it, and the last chunk arrives.
        local function completeReceive(fields)
            fields = fields or {}
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            GBL:RequestSync("OfficerB", 0)
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = fields.transactions or {},
                moneyTransactions = fields.moneyTransactions or {},
                remaining = fields.remaining,
            })
        end

        describe("the receiver's emit", function()
            it("whispers a receipt to the peer that served the session", function()
                completeReceive({ transactions = { makeItemTx("a") } })

                local receipt, sent = findReceipt()
                assert.is_not_nil(receipt, "expected a SYNC_RECEIPT whisper")
                assert.equals("OfficerB", sent.target)
                assert.equals("WHISPER", sent.distribution)
            end)

            it("carries the guild and the protocol version, like BUSY", function()
                completeReceive({ transactions = { makeItemTx("a") } })

                local receipt = findReceipt()
                assert.equals("Test Guild", receipt.guild)
                assert.equals(GBL.SYNC_PROTOCOL_VERSION, receipt.protocolVersion)
            end)

            it("reports the same figures the Redundancy line reports", function()
                -- 2 of 4 items and 3 of 4 money already held, which is the
                -- fixture the redundancy-metric describe above uses.
                guildData.seenTxHashes[makeItemTx("a").id] = 3600 * 475100
                guildData.seenTxHashes[makeItemTx("b").id] = 3600 * 475100
                guildData.seenTxHashes[makeMoneyTx("a").id] = 3600 * 475100
                guildData.seenTxHashes[makeMoneyTx("b").id] = 3600 * 475100
                guildData.seenTxHashes[makeMoneyTx("c").id] = 3600 * 475100

                completeReceive({
                    transactions = {
                        makeItemTx("a"), makeItemTx("b"),
                        makeItemTx("c"), makeItemTx("d"),
                    },
                    moneyTransactions = {
                        makeMoneyTx("a"), makeMoneyTx("b"), makeMoneyTx("c"),
                        makeMoneyTx("d"),
                    },
                })

                local receipt = findReceipt()
                assert.equals(3, receipt.stored)
                assert.equals(5, receipt.duped)
                assert.equals(2, receipt.itemStored)
                assert.equals(2, receipt.itemDuped)
                assert.equals(1, receipt.moneyStored)
                assert.equals(3, receipt.moneyDuped)
                assert.equals(0, receipt.rejected)
            end)

            it("writes one line saying whether the receipt went out", function()
                completeReceive({ transactions = { makeItemTx("a") } })

                assert.is_not_nil(findLine("Receipt to OfficerB: sent"),
                    "a missing Receipt line on the serving side is unreadable "
                    .. "without the sending side saying what it did")
            end)

            it("sends nothing at all for an empty session", function()
                completeReceive()

                assert.is_nil(findReceipt(),
                    "an empty session has nothing to report")
            end)

            it("does not send on an aborted receive", function()
                GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
                GBL:RequestSync("OfficerB", 0)
                -- Chunk 1 of 2 arrives, so records were stored, and then the
                -- session is torn down the way every abort path tears it down.
                GBL:HandleSyncData("OfficerB", {
                    chunk = 1, totalChunks = 2,
                    transactions = { makeItemTx("a") },
                    moneyTransactions = {},
                })
                GBL:FinishReceiving("OfficerB")

                assert.is_nil(findReceipt(),
                    "a partial session's redundancy is not the session's")
            end)

            it("does not send for a session we never asked for", function()
                -- No RequestSync. This is the retransmitted-final-chunk shape:
                -- the ACK was lost, the sender resends the last chunk, and we
                -- are no longer receiving, so HandleSyncData bootstraps a
                -- one-chunk session of pure duplicates and reaches the
                -- completion branch again.
                GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
                GBL:HandleSyncData("OfficerB", {
                    chunk = 1, totalChunks = 1,
                    transactions = { makeItemTx("a") },
                    moneyTransactions = {},
                })

                assert.is_nil(findReceipt(),
                    "one session must not produce two receipts")
            end)

            it("reports a session in which every record was refused", function()
                completeReceive({ transactions = { makeJunkTx(), makeJunkTx() } })

                local receipt = findReceipt()
                assert.is_not_nil(receipt,
                    "the peer serving records nobody can accept is the peer "
                    .. "that most needs telling")
                assert.equals(0, receipt.stored)
                assert.equals(0, receipt.duped)
                assert.equals(2, receipt.rejected)
            end)

            it("hands on the same reject wording the receiver printed", function()
                completeReceive({
                    transactions = { makeItemTx("a"), makeJunkTx() },
                })

                local receipt = findReceipt()
                assert.equals(1, receipt.stored)
                assert.equals(1, receipt.rejected)
                assert.is_true(#receipt.rejectFields > 0,
                    "the sender holds the records and is the only side that "
                    .. "can act on which field failed")

                local warned = findLine("Rejected 1 record(s) from OfficerB")
                assert.is_not_nil(warned)
                assert.is_truthy(warned:find(receipt.rejectFields, 1, true),
                    "both sides should read the same words, got "
                    .. receipt.rejectFields .. " against: " .. warned)
            end)

            it("does not carry the remaining bucket count the sender authored", function()
                completeReceive({
                    transactions = { makeItemTx("a") },
                    remaining = 4,
                })

                assert.is_nil(findReceipt().remaining,
                    "the sender attached that number to the final chunk, so "
                    .. "echoing it back carries nothing it does not hold")
            end)

            -- The per-type and reject counters had two teardown sites that
            -- left them standing: HandleBusy, which zeroed four of the
            -- thirteen, and HandleSyncData's auto-bootstrap, which zeroed two.
            -- Both are needed to reach the leak and each masks the other,
            -- since RequestSync always cleared the lot: a session ended by
            -- BUSY and picked up by a bootstrapped one carried the first
            -- session's item, money and reject counts into the second
            -- session's Redundancy line. One writer for all thirteen is the
            -- fix. It had to land with #237 rather than after it, because
            -- since #237 that figure crosses the wire to the peer that served
            -- the records.
            it("does not carry a torn-down session's split into the next one", function()
                GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

                -- Session one: three item duplicates, then BUSY tears it down.
                guildData.seenTxHashes[makeItemTx("a").id] = 3600 * 475100
                guildData.seenTxHashes[makeItemTx("b").id] = 3600 * 475100
                guildData.seenTxHashes[makeItemTx("c").id] = 3600 * 475100
                GBL:RequestSync("OfficerB", 0)
                GBL:HandleSyncData("OfficerB", {
                    chunk = 1, totalChunks = 2,
                    transactions = {
                        makeItemTx("a"), makeItemTx("b"), makeItemTx("c"),
                    },
                    moneyTransactions = {},
                })
                GBL:HandleBusy("OfficerB", { reason = "combat" })
                GBL:ClearLog("sync")

                -- Session two arrives without a request of ours, which is the
                -- path that used to reset two counters and leave eleven.
                GBL:HandleSyncData("OfficerB", {
                    chunk = 1, totalChunks = 1,
                    transactions = { makeItemTx("d") },
                    moneyTransactions = {},
                })

                local line = findLine("Redundancy from OfficerB")
                assert.is_not_nil(line)
                assert.is_truthy(line:find("items: 0%% %(0/1%)"),
                    "the first session's three duplicates must not be counted "
                    .. "into the second session's split, got: " .. line)
            end)
        end)

        describe("the sender's handler", function()
            local function receipt(fields)
                fields = fields or {}
                local function pick(name, fallback)
                    if fields[name] ~= nil then return fields[name] end
                    return fallback
                end
                return {
                    type = "SYNC_RECEIPT",
                    protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                    guild = "Test Guild",
                    stored = pick("stored", 3),
                    duped = pick("duped", 5),
                    itemStored = pick("itemStored", 2),
                    itemDuped = pick("itemDuped", 2),
                    moneyStored = pick("moneyStored", 1),
                    moneyDuped = pick("moneyDuped", 3),
                    rejected = pick("rejected", 0),
                    rejectFields = pick("rejectFields", ""),
                }
            end

            local function findReceiptLine() return findLine("Receipt from") end

            it("writes one line carrying the peer and the whole-session figure", function()
                GBL:HandleReceipt("OfficerB", receipt())

                local line = findReceiptLine()
                assert.is_not_nil(line, "expected a Receipt line on the sync log")
                assert.is_truthy(line:find("Receipt from OfficerB", 1, true))
                -- 5 duped of 8 received = 62.5%, rounded the way the
                -- Redundancy line rounds it.
                assert.is_truthy(line:find("63%% duped %(5/8 received%)"),
                    "expected '63% duped (5/8 received)', got: " .. line)
            end)

            it("carries the item and money split", function()
                GBL:HandleReceipt("OfficerB", receipt())

                local line = findReceiptLine()
                assert.is_truthy(line:find("items: 50%% %(2/4%)"),
                    "expected 'items: 50% (2/4)', got: " .. line)
                assert.is_truthy(line:find("money: 75%% %(3/4%)"),
                    "expected 'money: 75% (3/4)', got: " .. line)
            end)

            it("omits a segment whose record type was absent", function()
                GBL:HandleReceipt("OfficerB", receipt({
                    stored = 2, duped = 2,
                    itemStored = 2, itemDuped = 2,
                    moneyStored = 0, moneyDuped = 0,
                }))

                local line = findReceiptLine()
                assert.is_nil(line:find("money:", 1, true),
                    "money segment should be omitted, got: " .. line)
                assert.is_truthy(line:find("items:", 1, true))
            end)

            it("names rejected records only when there were some", function()
                GBL:HandleReceipt("OfficerB", receipt())
                assert.is_nil(findReceiptLine():find("rejected", 1, true),
                    "rejected should be absent at zero")

                GBL:ClearLog("sync")
                GBL:HandleReceipt("OfficerB", receipt({ rejected = 7 }))
                assert.is_truthy(findReceiptLine():find("rejected 7", 1, true))
            end)

            it("names which field failed when the receipt says", function()
                GBL:HandleReceipt("OfficerB", receipt({
                    rejected = 7, rejectFields = "itemID x5, timestamp x2",
                }))

                assert.is_truthy(
                    findReceiptLine():find("(itemID x5, timestamp x2)", 1, true))
            end)

            it("reports a session that stored nothing and refused everything", function()
                GBL:HandleReceipt("OfficerB", receipt({
                    stored = 0, duped = 0,
                    itemStored = 0, itemDuped = 0,
                    moneyStored = 0, moneyDuped = 0,
                    rejected = 300,
                }))

                local line = findReceiptLine()
                assert.is_not_nil(line,
                    "a peer serving 300 records nobody can accept must hear so")
                assert.is_truthy(line:find("rejected 300", 1, true))
            end)

            it("stays silent on a receipt with nothing in it at all", function()
                GBL:HandleReceipt("OfficerB", receipt({
                    stored = 0, duped = 0,
                    itemStored = 0, itemDuped = 0,
                    moneyStored = 0, moneyDuped = 0,
                    rejected = 0,
                }))

                assert.is_nil(findReceiptLine())
            end)

            it("refuses a figure that cannot be a measurement", function()
                GBL:HandleReceipt("OfficerB", receipt({ stored = -5, duped = 10 }))

                assert.is_nil(findReceiptLine(),
                    "'200% duped' would read as a reading rather than damage")
                assert.is_not_nil(findLine("Unreadable receipt from OfficerB"),
                    "the drop has to be named or it is invisible")
            end)

            it("refuses a receipt carrying no figures at all", function()
                assert.has_no.errors(function()
                    GBL:HandleReceipt("OfficerB", { type = "SYNC_RECEIPT" })
                end)
                assert.is_nil(findReceiptLine())
                assert.is_not_nil(findLine("Unreadable receipt from OfficerB"))
            end)

            it("marks a receipt from a peer it never served", function()
                GBL:HandleReceipt("Stranger", receipt())

                assert.is_truthy(findReceiptLine():find("unsolicited", 1, true),
                    "this log is what the redundancy decision is read from")
            end)

            it("does not mark a receipt from a peer it did serve", function()
                -- Actually serve OfficerB, which is what stamps the per-target
                -- tranche record the marker is read from.
                table.insert(guildData.transactions, makeItemTx("served"))
                GBL:HandleSyncRequest("OfficerB", request({
                    sinceTimestamp = 0,
                    protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                    guild = "Test Guild",
                }))
                Helpers.drainZeroDelayTimers()

                GBL:HandleReceipt("OfficerB", receipt())

                assert.is_nil(findReceiptLine():find("unsolicited", 1, true),
                    "a receipt for a session we served is the ordinary case")
            end)

            it("is reached through the dispatch chain", function()
                GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

                GBL:OnSyncMessage(GBL.SYNC_PREFIX,
                    GBL:Serialize(receipt()), "WHISPER", "OfficerB")

                assert.is_not_nil(findReceiptLine(),
                    "OnSyncMessage should route SYNC_RECEIPT to HandleReceipt")
            end)
        end)
    end)

    ---------------------------------------------------------------------------
    -- The smaller-peer pull stamp after a receive (#345)
    --
    -- A pull that leaves records we did not hold lifts that peer's stamp, so
    -- its next HELLO pulls again. "Leaves" is counted after the post-sync
    -- cleanup and the twin check: a pull whose records those take straight
    -- back stored nothing, and lifting the stamp then would pull from that
    -- peer back to back for good.
    ---------------------------------------------------------------------------

    describe("the smaller-peer pull stamp after a receive (#345)", function()
        local NEW_ID = "deposit|Varian-TestRealm|77777|1|1|475400:0"

        local function chunkWith(id)
            return {
                chunk = 1, totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Varian-TestRealm", itemID = 77777,
                        classID = 0, subclassID = 1, count = 1, tab = 1,
                        timestamp = 3600 * 475400, id = id, _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            }
        end

        local function stampOf(key)
            local t = GBL:GetSyncStateForTests().lastSmallerPull
            return t and t[key]
        end

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            GBL:GetSyncStateForTests().lastSmallerPull = { OfficerB = MockWoW.serverTime }
            GBL:RequestSync("OfficerB", 0)
        end)

        it("is lifted by a receive that left new records", function()
            GBL:HandleSyncData("OfficerB", chunkWith(NEW_ID))

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(1, #guildData.transactions)
            assert.is_nil(stampOf("OfficerB"),
                "a pull that brought new records should leave the next one free")
        end)

        it("stays after a receive that stored nothing", function()
            table.insert(guildData.transactions, chunkWith(NEW_ID).transactions[1])
            guildData.seenTxHashes[NEW_ID] = 3600 * 475400

            GBL:HandleSyncData("OfficerB", chunkWith(NEW_ID))

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(MockWoW.serverTime, stampOf("OfficerB"))
        end)

        it("stays when the cleanup took back what the receive stored", function()
            local orig = GBL.CleanupWithEventCounts
            GBL.CleanupWithEventCounts = function() return 1 end
            local ok, err = pcall(function()
                GBL:HandleSyncData("OfficerB", chunkWith(NEW_ID))
            end)
            GBL.CleanupWithEventCounts = orig
            if not ok then error(err, 0) end

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(MockWoW.serverTime, stampOf("OfficerB"))
        end)

        it("stays when the twin check took back what the receive stored", function()
            local orig = GBL.DropForeignRealmTwins
            GBL.DropForeignRealmTwins = function() return 1 end
            local ok, err = pcall(function()
                GBL:HandleSyncData("OfficerB", chunkWith(NEW_ID))
            end)
            GBL.DropForeignRealmTwins = orig
            if not ok then error(err, 0) end

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(MockWoW.serverTime, stampOf("OfficerB"))
        end)
    end)
end)
