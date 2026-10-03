------------------------------------------------------------------------
-- spec/sync_convergence_spec.lua — Sync convergence
--
-- Split out of spec/sync_spec.lua (#116). Shared plumbing lives in
-- spec/sync_helpers.lua.
------------------------------------------------------------------------

local Helpers = require("spec.helpers")
local MockAce = Helpers.MockAce
local MockWoW = Helpers.MockWoW
local Sync = require("spec.sync_helpers")

describe("Sync convergence", function()
    local GBL
    local guildData

    local function request(fields) return Sync.request(GBL, fields) end

    before_each(function()
        GBL, guildData = Sync.setup()
    end)

    ---------------------------------------------------------------------------
    -- Bidirectional convergence (E8, F9)
    ---------------------------------------------------------------------------

    describe("bidirectional convergence", function()
        it("sender-wins ensures convergence: B adopts A ID, then A sees exact match", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- === Step 1: Operate as Peer B, receiving from Peer A ===
            local bRecord = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, bRecord)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|475101:0"] = 3600 * 475101 + 1800

            local aTimestamp = 3600 * 475100 + 2400
            local aId = "deposit|Thrall-TestRealm|12345|5|1|475100:0"

            GBL:HandleSyncData("PeerA", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = aTimestamp,
                        id = aId, _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- B now has A's ID
            assert.equals(aId, bRecord.id)
            local bHash = GBL:ComputeDataHash(guildData)
            local expectedHash = GBL:HashString(aId)
            assert.equals(expectedHash, bHash)

            -- === Step 2: Operate as Peer A, receiving from Peer B ===
            -- Snapshot B's converged record
            local bConvergedId = bRecord.id
            local bConvergedTs = bRecord.timestamp

            -- Reset for Peer A's perspective
            GBL:ResetSyncState()
            guildData.transactions = {}
            guildData.moneyTransactions = {}
            guildData.seenTxHashes = {}

            local aRecord = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = aTimestamp,
                id = aId, _occurrence = 0,
            }
            table.insert(guildData.transactions, aRecord)
            guildData.seenTxHashes[aId] = aTimestamp
            GBL:ResetHashCache()

            GBL:HandleSyncData("PeerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = bConvergedTs,
                        id = bConvergedId, _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- Exact match — no normalization, no new records
            assert.equals(1, #guildData.transactions)
            assert.equals(aId, aRecord.id)  -- unchanged

            local aHash = GBL:ComputeDataHash(guildData)
            assert.equals(bHash, aHash)
        end)

        it("no normalization or data transfer on third sync cycle after convergence", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Both peers already have identical records
            local sharedId = "deposit|Thrall|12345|5|1|475100:0"
            local sharedTs = 3600 * 475100 + 2400

            local localTx = {
                type = "deposit", player = "Thrall", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = sharedTs,
                id = sharedId, _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx)
            guildData.seenTxHashes[sharedId] = sharedTs

            local hashBefore = GBL:ComputeDataHash(guildData)

            GBL:HandleSyncData("PeerA", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = sharedTs,
                        id = sharedId, _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- Zero new, zero normalized
            assert.equals(1, #guildData.transactions)
            assert.equals(sharedId, localTx.id)
            assert.equals(hashBefore, GBL:ComputeDataHash(guildData))
        end)
    end)

    ---------------------------------------------------------------------------
    -- Bidirectional sync after FinishSending
    ---------------------------------------------------------------------------

    describe("bidirectional sync", function()
        it("schedules bidirectional check after FinishSending", function()
            -- Set up a send to PeerA
            table.insert(guildData.transactions, {
                type = "deposit", player = "P1", tab = 1, itemID = 123,
                classID = 0, subclassID = 0, count = 1,
                timestamp = 1000 * 3600, id = "bidir:277:0", _occurrence = 0,
                scanTime = 1000 * 3600, scannedBy = "OfficerA",
            })
            guildData.seenTxHashes["bidir:277:0"] = 1000 * 3600
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            assert.is_true(GBL:GetSyncStatus().sending)
            MockWoW.pendingTimers = {}

            GBL:FinishSending()

            -- Check that a 0.5s timer was scheduled
            local found = false
            for _, timer in ipairs(MockWoW.pendingTimers) do
                if timer.delay == 0.5 and not timer.cancelled then
                    found = true
                end
            end
            assert.is_true(found, "Bidirectional check timer should be scheduled (0.5s)")
        end)

        it("requests sync when hashes differ after sending", function()
            -- Set peer info with different hash
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 20, dataHash = 999 })

            -- Enter and finish sending state
            table.insert(guildData.transactions, {
                type = "deposit", player = "P1", tab = 1, itemID = 123,
                classID = 0, subclassID = 0, count = 1,
                timestamp = 1000 * 3600, id = "bidir2:277:0", _occurrence = 0,
                scanTime = 1000 * 3600, scannedBy = "OfficerA",
            })
            guildData.seenTxHashes["bidir2:277:0"] = 1000 * 3600
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            GBL:FinishSending()

            -- Fire the 0.5s bidirectional check timer
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then
                    t.callback()
                    break
                end
            end

            -- Should now be receiving from PeerA
            assert.is_true(GBL:GetSyncStatus().receiving)
            assert.equals("PeerA", GBL:GetSyncStatus().receiveSource)
        end)

        it("starts nothing when hashes match", function()
            -- Set peer info with matching hash
            local localHash = GBL:GetDataHash(guildData)
            local localCount = #guildData.transactions + #guildData.moneyTransactions
            GBL:UpdatePeer("PeerA", {
                version = GBL.version, txCount = localCount, dataHash = localHash,
            })

            -- Enter and finish sending to PeerA
            table.insert(guildData.transactions, {
                type = "deposit", player = "P1", tab = 1, itemID = 123,
                classID = 0, subclassID = 0, count = 1,
                timestamp = 1000 * 3600, id = "bidir3:277:0", _occurrence = 0,
                scanTime = 1000 * 3600, scannedBy = "OfficerA",
            })
            guildData.seenTxHashes["bidir3:277:0"] = 1000 * 3600
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            -- Update peer hash to match after we added data
            local newHash = GBL:GetDataHash(guildData)
            local newCount = #guildData.transactions + #guildData.moneyTransactions
            GBL:UpdatePeer("PeerA", {
                version = GBL.version, txCount = newCount, dataHash = newHash,
            })

            GBL:FinishSending()

            -- Fire the 0.5s bidirectional check timer
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then
                    t.callback()
                    break
                end
            end

            -- Converged, so there is nothing to ask anyone for. We are free
            -- and the next HELLO decides what happens next.
            assert.is_false(GBL:GetSyncStatus().receiving)
        end)

        it("skips request when local has more than peer (superset skip)", function()
            Sync.holdSmallerPull(GBL, "PeerA")
            -- Add several local transactions so local count > peer count
            for i = 1, 10 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "P1", tab = 1, itemID = 100 + i,
                    classID = 0, subclassID = 0, count = 1,
                    timestamp = 1000 * 3600 + i, id = "bidir_ss" .. i .. ":277:0",
                    _occurrence = 0, scanTime = 1000 * 3600 + i, scannedBy = "OfficerA",
                })
                guildData.seenTxHashes["bidir_ss" .. i .. ":277:0"] = 1000 * 3600 + i
            end

            -- Peer has fewer records and a different hash
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 3, dataHash = 999 })

            -- Enter and finish sending to PeerA
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            -- A session that ended early: the check skips and nudges after one,
            -- and pulls only after a session that ran to the end (#345).
            GBL:FinishSending("ack timeout")

            -- Fire the 0.5s bidirectional check timer
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then
                    t.callback()
                    break
                end
            end

            -- Should NOT be requesting from PeerA: we hold more than they do,
            -- and the pull from a smaller peer is stamped for this interval.
            -- Holding more does not mean they hold nothing we lack, which is
            -- why that pull exists (#345). The nudge in the next test is what
            -- they get inside the interval.
            assert.is_false(GBL:GetSyncStatus().receiving,
                "should not request from a peer holding fewer records inside the pull interval")
        end)

        it("re-nudges the behind peer on a bidirectional superset skip", function()
            Sync.holdSmallerPull(GBL, "PeerA")
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            -- Local holds more records than the peer.
            for i = 1, 10 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "P1", tab = 1, itemID = 100 + i,
                    classID = 0, subclassID = 0, count = 1,
                    timestamp = 1000 * 3600 + i, id = "bidir_nudge" .. i .. ":277:0",
                    _occurrence = 0, scanTime = 1000 * 3600 + i, scannedBy = "OfficerA",
                })
                guildData.seenTxHashes["bidir_nudge" .. i .. ":277:0"] = 1000 * 3600 + i
            end

            -- Peer is behind: fewer records, different hash.
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 3, dataHash = 999 })

            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            -- A session that ended early: the check skips and nudges after one,
            -- and pulls only after a session that ran to the end (#345).
            GBL:FinishSending("ack timeout")
            MockAce.sentCommMessages = {}

            -- Fire the 0.5s bidirectional check timer.
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then
                    t.callback()
                    break
                end
            end

            -- The behind peer should be re-nudged with an isReply HELLO whisper.
            local expectedKey = GBL:CanonicalPeerKey("PeerA")
            local nudged = false
            for _, sent in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(sent.text)
                if ok and data.type == "HELLO" and data.isReply
                    and sent.distribution == "WHISPER"
                    and GBL:CanonicalPeerKey(sent.target) == expectedKey then
                    nudged = true
                end
            end
            assert.is_true(nudged,
                "behind peer should be re-nudged after a bidirectional superset skip")

            local audited = false
            for _, entry in ipairs(GBL:GetAuditTrail()) do
                if entry.message
                    and entry.message:find("bidirectional hash-gate bypass", 1, true) then
                    audited = true
                end
            end
            assert.is_true(audited, "audit trail should record the bidirectional nudge")
        end)

        it("throttles the bidirectional superset nudge to one per window per peer", function()
            Sync.holdSmallerPull(GBL, "PeerA")
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            for i = 1, 10 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "P1", tab = 1, itemID = 100 + i,
                    classID = 0, subclassID = 0, count = 1,
                    timestamp = 1000 * 3600 + i, id = "bidir_thr" .. i .. ":277:0",
                    _occurrence = 0, scanTime = 1000 * 3600 + i, scannedBy = "OfficerA",
                })
                guildData.seenTxHashes["bidir_thr" .. i .. ":277:0"] = 1000 * 3600 + i
            end
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 3, dataHash = 999 })

            -- First skip sets lastSupersetNudge for the peer.
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockWoW.pendingTimers = {}
            -- A session that ended early: the check skips and nudges after one,
            -- and pulls only after a session that ran to the end (#345).
            GBL:FinishSending("ack timeout")
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then t.callback() break end
            end
            MockAce.sentCommMessages = {}

            -- Second skip at the same server time is inside the throttle window.
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockWoW.pendingTimers = {}
            GBL:FinishSending("ack timeout")
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then t.callback() break end
            end

            for _, sent in ipairs(MockAce.sentCommMessages) do
                local ok, data = GBL:Deserialize(sent.text)
                assert.is_false(ok and data.type == "HELLO" and data.isReply == true,
                    "no second bidirectional nudge within the throttle window")
            end
        end)
    end)

    ---------------------------------------------------------------------------
    -- Pull from a smaller peer after a send (#345)
    --
    -- The check after a send skipped a peer holding fewer records for the same
    -- reason HandleHello did. It now pulls from that peer only after a send
    -- that ran to the end with nothing held back: the peer then holds every
    -- record we have in the buckets that differed, so whatever still differs
    -- is theirs, and if nothing does the answer is one empty chunk. That is
    -- evidence rather than a guess, so it does not wait out the interval, and
    -- any store may do it, not only the one nobody is ahead of. It stamps, so
    -- the next HELLO from that peer does not pull again straight after.
    ---------------------------------------------------------------------------

    describe("pull from a smaller peer after a send (#345)", function()
        local function interval() return Sync.pullInterval(GBL) end
        local function stamps() return Sync.pullStamps(GBL) end
        local function stampOf(key) return Sync.pullStampOf(GBL, key) end
        local function requestsTo(target) return Sync.requestsTo(GBL, target) end
        local function logged(text) return Sync.logged(GBL, text) end

        -- Serve PeerA a session, end it the way the arguments say, and run the
        -- check that follows. No cause is a session that ran to the end.
        local function serveAndCheck(abortCause, remaining)
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockWoW.pendingTimers = {}
            if remaining then
                GBL:GetSyncStateForTests().sendRemainingBuckets = remaining
            end
            GBL:FinishSending(abortCause)
            GBL:ClearLog("sync")
            MockAce.sentCommMessages = {}
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then
                    t.callback()
                    return
                end
            end
            error("FinishSending did not schedule the bidirectional check", 2)
        end

        local function helloFromPeerA()
            GBL:HandleHello("PeerA", {
                version = GBL.version, minSyncVersion = GBL.MIN_SYNC_VERSION,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION, guild = "Test Guild",
                txCount = 3, dataHash = 999, lastScanTime = 1000,
            })
        end

        before_each(function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            for i = 1, 10 do
                table.insert(guildData.transactions, {
                    type = "deposit", player = "P1", tab = 1, itemID = 100 + i,
                    classID = 0, subclassID = 0, count = 1,
                    timestamp = 1000 * 3600 + i, id = "pull345_" .. i .. ":277:0",
                    _occurrence = 0, scanTime = 1000 * 3600 + i, scannedBy = "OfficerA",
                })
                guildData.seenTxHashes["pull345_" .. i .. ":277:0"] = 1000 * 3600 + i
            end
            -- Fewer records than we hold, and a hash that cannot be ours.
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 3, dataHash = 999 })
        end)

        it("pulls from a smaller peer whose hash still differs after a whole session", function()
            serveAndCheck()

            assert.is_true(GBL:GetSyncStatus().receiving,
                "the check after a send should pull from a smaller peer whose hash differs")
            assert.equals(1, requestsTo("PeerA"))
            assert.is_true(logged("pulling from the smaller peer"))
            assert.equals(MockWoW.serverTime, stamps()["PeerA"])
        end)

        it("pulls after a whole session even inside the pull interval", function()
            -- Ten seconds into the interval, nowhere near its end.
            assert.is_true(interval() > 10)
            stamps()["PeerA"] = MockWoW.serverTime - 10

            serveAndCheck()

            assert.equals(1, requestsTo("PeerA"))
            assert.equals(MockWoW.serverTime, stamps()["PeerA"],
                "the pull stamps, so the next HELLO does not pull again straight after")
        end)

        it("pulls after a whole session even while a peer heard from lately holds more", function()
            GBL:UpdatePeer("OfficerC", {
                version = GBL.version, minSyncVersion = GBL.MIN_SYNC_VERSION,
                txCount = 99, dataHash = 54321,
            })

            serveAndCheck()

            assert.equals(1, requestsTo("PeerA"))
        end)

        -- The peer is still behind us after a session that ended early or held
        -- buckets back, so asking it would mostly bring back our own records.
        it("skips and nudges after a session that ended early, as before", function()
            serveAndCheck("ack timeout")

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, requestsTo("PeerA"))
            assert.is_true(logged("skipped - likely superset"))
            assert.equals(1, #Sync.messagesOfType(GBL, "HELLO", "PeerA"),
                "the behind peer still gets its nudge")
            assert.is_nil(stampOf("PeerA"))
        end)

        it("skips and nudges after a session that held buckets back, as before", function()
            serveAndCheck(nil, 2)

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, requestsTo("PeerA"))
            assert.is_true(logged("skipped - likely superset"))
            assert.is_nil(stampOf("PeerA"))
        end)

        it("does not pull from a peer that advertises no records", function()
            GBL:UpdatePeer("PeerA", { version = GBL.version, txCount = 0, dataHash = 0 })

            serveAndCheck()

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, requestsTo("PeerA"))
            assert.is_nil(stampOf("PeerA"))
        end)

        -- The branch is entered on a count difference alone, and a count says
        -- nothing about which records either side holds that the other lacks.
        -- Without a hash difference there is nothing to pull.
        it("does not pull when the hashes match", function()
            GBL:HandleSyncRequest("PeerA", request{
                sinceTimestamp = 0,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION,
                guild = "Test Guild",
            })
            MockWoW.pendingTimers = {}
            GBL:FinishSending()
            GBL:UpdatePeer("PeerA", {
                version = GBL.version, txCount = 3, dataHash = GBL:GetDataHash(guildData),
            })
            MockAce.sentCommMessages = {}
            for i = #MockWoW.pendingTimers, 1, -1 do
                local t = MockWoW.pendingTimers[i]
                if t.delay == 0.5 and not t.cancelled then t.callback() break end
            end

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, requestsTo("PeerA"))
            assert.is_nil(stampOf("PeerA"))
        end)

        it("leaves the next HELLO alone after a pull from the check in the same interval", function()
            serveAndCheck()
            assert.equals(MockWoW.serverTime, stamps()["PeerA"],
                "the check should have pulled and stamped")
            GBL:FinishReceiving("PeerA")
            MockAce.sentCommMessages = {}

            helloFromPeerA()

            assert.is_false(GBL:GetSyncStatus().receiving)
            assert.equals(0, requestsTo("PeerA"))
        end)
    end)

    ---------------------------------------------------------------------------
    -- A record only the smaller store holds (#345), end to end
    --
    -- One addon instance plays both stores in turn, the way the sender-wins
    -- case above plays two peers: the larger store asks, the smaller one
    -- answers that exact request through its real serve, and the larger one
    -- takes what comes back. Before #345 the first step never happened.
    ---------------------------------------------------------------------------

    describe("a record only the smaller store holds (#345)", function()
        local function rec(player, itemID, hour)
            return {
                type = "deposit", player = player, itemID = itemID,
                classID = 0, subclassID = 1, count = 1, tab = 1,
                timestamp = 3600 * hour,
                id = ("deposit|%s|%d|1|1|%d:0"):format(player, itemID, hour),
                _occurrence = 0,
            }
        end

        local function install(records)
            guildData.transactions = {}
            guildData.moneyTransactions = {}
            guildData.seenTxHashes = {}
            for _, r in ipairs(records) do
                local copy = {}
                for k, v in pairs(r) do copy[k] = v end
                table.insert(guildData.transactions, copy)
                guildData.seenTxHashes[copy.id] = copy.timestamp
            end
            GBL:ResetHashCache()
        end

        it("reaches the larger store through the pull", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            local larger = {
                rec("Thrall-TestRealm", 11111, 475100),
                rec("Jaina-TestRealm", 22222, 475200),
                rec("Arthas-TestRealm", 33333, 475300),
            }
            local onlySmaller = rec("Varian-TestRealm", 77777, 475400)

            install({ onlySmaller })
            local smallerHash = GBL:GetDataHash(guildData)
            install(larger)
            MockAce.sentCommMessages = {}

            -- The larger store hears the smaller one and asks it.
            GBL:HandleHello("PeerS", {
                version = GBL.version, minSyncVersion = GBL.MIN_SYNC_VERSION,
                protocolVersion = GBL.SYNC_PROTOCOL_VERSION, guild = "Test Guild",
                txCount = 1, dataHash = smallerHash, lastScanTime = 1000,
            })
            local requests = Sync.messagesOfType(GBL, "SYNC_REQUEST", "PeerS")
            assert.equals(1, #requests, "the larger store should ask the smaller one")
            local ask = requests[1].data

            -- The smaller store answers that request.
            local largerTx, largerSeen = guildData.transactions, guildData.seenTxHashes
            install({ onlySmaller })
            MockAce.sentCommMessages = {}
            Sync.serveRequest(GBL, "PeerL", ask)
            Sync.drainSend(GBL, "PeerL")
            local chunks = Sync.messagesOfType(GBL, "SYNC_DATA", "PeerL")
            assert.is_true(#chunks > 0, "the smaller store should have sent something")

            -- Back to the larger store, still receiving from PeerS.
            guildData.transactions, guildData.seenTxHashes = largerTx, largerSeen
            guildData.moneyTransactions = {}
            GBL:ResetHashCache()
            MockWoW.pendingTimers = {}
            assert.is_true(GBL:GetSyncStatus().receiving)
            for _, c in ipairs(chunks) do GBL:HandleSyncData("PeerS", c.data) end

            local found = false
            for _, tx in ipairs(guildData.transactions) do
                if tx.player == "Varian-TestRealm" and tx.itemID == 77777 then found = true end
            end
            assert.is_true(found, "the record only the smaller store held should arrive")
            assert.equals(4, #guildData.transactions)
            assert.is_false(GBL:GetSyncStatus().receiving)
        end)
    end)

    ---------------------------------------------------------------------------
    -- End-to-end sync convergence (L20)
    ---------------------------------------------------------------------------

    describe("end-to-end sync convergence", function()
        it("two peers with divergent records converge after full sync cycle", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- Record definitions (shared events scanned at different hours)
            local shared1_A = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475100 + 2400,
                id = "deposit|Thrall-TestRealm|12345|5|1|475100:0", _occurrence = 0,
            }
            local shared1_B = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 475101 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|475101:0", _occurrence = 0,
            }
            local shared2_A = {
                type = "withdraw", player = "Jaina-TestRealm", itemID = 99999,
                classID = 0, subclassID = 1,
                count = 10, tab = 2, timestamp = 3600 * 475200 + 2400,
                id = "withdraw|Jaina-TestRealm|99999|10|2|475200:0", _occurrence = 0,
            }
            local shared2_B = {
                type = "withdraw", player = "Jaina-TestRealm", itemID = 99999,
                classID = 0, subclassID = 1,
                count = 10, tab = 2, timestamp = 3600 * 475201 + 1800,
                id = "withdraw|Jaina-TestRealm|99999|10|2|475201:0", _occurrence = 0,
            }
            local aOnly = {
                type = "deposit", player = "Arthas-TestRealm", itemID = 55555,
                classID = 0, subclassID = 1,
                count = 3, tab = 2, timestamp = 3600 * 475300,
                id = "deposit|Arthas-TestRealm|55555|3|2|475300:0", _occurrence = 0,
            }
            local bOnly = {
                type = "deposit", player = "Varian-TestRealm", itemID = 77777,
                classID = 0, subclassID = 1,
                count = 1, tab = 1, timestamp = 3600 * 475400,
                id = "deposit|Varian-TestRealm|77777|1|1|475400:0", _occurrence = 0,
            }

            -- === Step 1: A sends to B ===
            -- Set up as Peer B (has shared1_B, shared2_B, bOnly)
            table.insert(guildData.transactions, {
                type = shared1_B.type, player = shared1_B.player,
                itemID = shared1_B.itemID, classID = shared1_B.classID,
                subclassID = shared1_B.subclassID,
                count = shared1_B.count, tab = shared1_B.tab,
                timestamp = shared1_B.timestamp,
                id = shared1_B.id, _occurrence = shared1_B._occurrence,
            })
            table.insert(guildData.transactions, {
                type = shared2_B.type, player = shared2_B.player,
                itemID = shared2_B.itemID, classID = shared2_B.classID,
                subclassID = shared2_B.subclassID,
                count = shared2_B.count, tab = shared2_B.tab,
                timestamp = shared2_B.timestamp,
                id = shared2_B.id, _occurrence = shared2_B._occurrence,
            })
            table.insert(guildData.transactions, {
                type = bOnly.type, player = bOnly.player,
                itemID = bOnly.itemID, classID = bOnly.classID,
                subclassID = bOnly.subclassID,
                count = bOnly.count, tab = bOnly.tab,
                timestamp = bOnly.timestamp,
                id = bOnly.id, _occurrence = bOnly._occurrence,
            })
            guildData.seenTxHashes[shared1_B.id] = shared1_B.timestamp
            guildData.seenTxHashes[shared2_B.id] = shared2_B.timestamp
            guildData.seenTxHashes[bOnly.id] = bOnly.timestamp

            -- A sends its 3 records (shared1_A, shared2_A, aOnly)
            GBL:HandleSyncData("PeerA", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = shared1_A.type, player = shared1_A.player,
                        itemID = shared1_A.itemID, classID = shared1_A.classID,
                        subclassID = shared1_A.subclassID,
                        count = shared1_A.count, tab = shared1_A.tab,
                        timestamp = shared1_A.timestamp,
                        id = shared1_A.id, _occurrence = shared1_A._occurrence,
                    },
                    {
                        type = shared2_A.type, player = shared2_A.player,
                        itemID = shared2_A.itemID, classID = shared2_A.classID,
                        subclassID = shared2_A.subclassID,
                        count = shared2_A.count, tab = shared2_A.tab,
                        timestamp = shared2_A.timestamp,
                        id = shared2_A.id, _occurrence = shared2_A._occurrence,
                    },
                    {
                        type = aOnly.type, player = aOnly.player,
                        itemID = aOnly.itemID, classID = aOnly.classID,
                        subclassID = aOnly.subclassID,
                        count = aOnly.count, tab = aOnly.tab,
                        timestamp = aOnly.timestamp,
                        id = aOnly.id, _occurrence = aOnly._occurrence,
                    },
                },
                moneyTransactions = {},
            })

            -- B should now have 4 records: shared1(A's ID), shared2(A's ID), bOnly, aOnly
            assert.equals(4, #guildData.transactions)

            -- Snapshot B's final state
            local bFinalHash = GBL:ComputeDataHash(guildData)
            local bFinalBuckets = GBL:ComputeBucketHashes(guildData)
            local bFinalIds = {}
            for _, tx in ipairs(guildData.transactions) do
                bFinalIds[#bFinalIds + 1] = { id = tx.id, ts = tx.timestamp }
            end

            -- === Step 2: B sends to A ===
            GBL:ResetSyncState()
            guildData.transactions = {}
            guildData.moneyTransactions = {}
            guildData.seenTxHashes = {}
            GBL:ResetHashCache()

            -- Set up as Peer A (has shared1_A, shared2_A, aOnly)
            table.insert(guildData.transactions, {
                type = shared1_A.type, player = shared1_A.player,
                itemID = shared1_A.itemID, classID = shared1_A.classID,
                subclassID = shared1_A.subclassID,
                count = shared1_A.count, tab = shared1_A.tab,
                timestamp = shared1_A.timestamp,
                id = shared1_A.id, _occurrence = shared1_A._occurrence,
            })
            table.insert(guildData.transactions, {
                type = shared2_A.type, player = shared2_A.player,
                itemID = shared2_A.itemID, classID = shared2_A.classID,
                subclassID = shared2_A.subclassID,
                count = shared2_A.count, tab = shared2_A.tab,
                timestamp = shared2_A.timestamp,
                id = shared2_A.id, _occurrence = shared2_A._occurrence,
            })
            table.insert(guildData.transactions, {
                type = aOnly.type, player = aOnly.player,
                itemID = aOnly.itemID, classID = aOnly.classID,
                subclassID = aOnly.subclassID,
                count = aOnly.count, tab = aOnly.tab,
                timestamp = aOnly.timestamp,
                id = aOnly.id, _occurrence = aOnly._occurrence,
            })
            guildData.seenTxHashes[shared1_A.id] = shared1_A.timestamp
            guildData.seenTxHashes[shared2_A.id] = shared2_A.timestamp
            guildData.seenTxHashes[aOnly.id] = aOnly.timestamp

            -- B sends all 4 records to A
            local bPayload = {}
            for _, rec in ipairs(bFinalIds) do
                -- Find the full record definition
                local fullRec
                if rec.id == shared1_A.id then fullRec = shared1_A
                elseif rec.id == shared2_A.id then fullRec = shared2_A
                elseif rec.id == aOnly.id then fullRec = aOnly
                elseif rec.id == bOnly.id then fullRec = bOnly
                end
                bPayload[#bPayload + 1] = {
                    type = fullRec.type, player = fullRec.player,
                    itemID = fullRec.itemID, classID = fullRec.classID,
                    subclassID = fullRec.subclassID,
                    count = fullRec.count, tab = fullRec.tab,
                    timestamp = rec.ts, id = rec.id,
                    _occurrence = fullRec._occurrence,
                }
            end

            GBL:HandleSyncData("PeerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = bPayload,
                moneyTransactions = {},
            })

            -- A should now have 4 records: shared1(A), shared2(A), aOnly, bOnly
            assert.equals(4, #guildData.transactions)

            -- Both peers' hashes must match
            local aFinalHash = GBL:ComputeDataHash(guildData)
            assert.equals(bFinalHash, aFinalHash)

            -- Bucket hashes must match too
            local aFinalBuckets = GBL:ComputeBucketHashes(guildData)
            for key, bHash in pairs(bFinalBuckets) do
                assert.equals(bHash, aFinalBuckets[key],
                    "bucket " .. key .. " hash mismatch")
            end
            for key, aHash in pairs(aFinalBuckets) do
                assert.equals(aHash, bFinalBuckets[key],
                    "bucket " .. key .. " hash mismatch (A-only key)")
            end
        end)
    end)

    ---------------------------------------------------------------------------
    -- Mixed outcomes in same bucket (I14)
    ---------------------------------------------------------------------------

    describe("mixed outcomes in same bucket", function()
        it("handles normalize + exact dup + new in same bucket correctly", function()
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")

            -- All in bucket = floor(480001/6) = 80000
            local localTx1 = {
                type = "deposit", player = "Thrall-TestRealm", itemID = 12345,
                classID = 0, subclassID = 5,
                count = 5, tab = 1, timestamp = 3600 * 480001 + 1800,
                id = "deposit|Thrall-TestRealm|12345|5|1|480001:0", _occurrence = 0,
            }
            local localTx2 = {
                type = "deposit", player = "Jaina-TestRealm", itemID = 99999,
                classID = 0, subclassID = 1,
                count = 10, tab = 2, timestamp = 3600 * 480002,
                id = "deposit|Jaina-TestRealm|99999|10|2|480002:0", _occurrence = 0,
            }
            table.insert(guildData.transactions, localTx1)
            table.insert(guildData.transactions, localTx2)
            guildData.seenTxHashes["deposit|Thrall-TestRealm|12345|5|1|480001:0"] = 3600 * 480001 + 1800
            guildData.seenTxHashes["deposit|Jaina-TestRealm|99999|10|2|480002:0"] = 3600 * 480002

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    -- 1. Fuzzy match for localTx1 (normalizes)
                    {
                        type = "deposit", player = "Thrall",
                        itemID = 12345, classID = 0, subclassID = 5,
                        count = 5, tab = 1,
                        timestamp = 3600 * 480000 + 2400,
                        id = "deposit|Thrall-TestRealm|12345|5|1|480000:0",
                        _occurrence = 0,
                    },
                    -- 2. Exact match for localTx2 (deduped)
                    {
                        type = "deposit", player = "Jaina",
                        itemID = 99999, classID = 0, subclassID = 1,
                        count = 10, tab = 2,
                        timestamp = 3600 * 480002,
                        id = "deposit|Jaina-TestRealm|99999|10|2|480002:0",
                        _occurrence = 0,
                    },
                    -- 3. New record
                    {
                        type = "withdraw", player = "Arthas",
                        itemID = 55555, classID = 0, subclassID = 1,
                        count = 3, tab = 2,
                        timestamp = 3600 * 480003,
                        id = "withdraw|Arthas-TestRealm|55555|3|2|480003:0",
                        _occurrence = 0,
                    },
                },
                moneyTransactions = {},
            })

            -- localTx1 normalized, localTx2 unchanged, new record added
            assert.equals("deposit|Thrall-TestRealm|12345|5|1|480000:0", localTx1.id)
            assert.equals("deposit|Jaina-TestRealm|99999|10|2|480002:0", localTx2.id)
            assert.equals(3, #guildData.transactions)

            -- Verify bucket hash = XOR of all three final record IDs
            GBL:ResetHashCache()
            local buckets = GBL:ComputeBucketHashes(guildData)
            local expected = GBL:XOR32(
                GBL:XOR32(
                    GBL:HashString("deposit|Thrall-TestRealm|12345|5|1|480000:0"),
                    GBL:HashString("deposit|Jaina-TestRealm|99999|10|2|480002:0")
                ),
                GBL:HashString("withdraw|Arthas-TestRealm|55555|3|2|480003:0")
            )
            assert.equals(expected, buckets[80000])
        end)
    end)

    ---------------------------------------------------------------------------
    -- eventCounts sync
    ---------------------------------------------------------------------------

    describe("eventCounts sync", function()
        it("receiver merges remote counts with max", function()
            -- Local has count=1 for a baseHash
            guildData.eventCounts = {
                ["withdraw|Thrall|12345|5|1|100"] = { count = 1, asOf = 1000 },
            }

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    ["withdraw|Thrall|12345|5|1|100"] = { count = 3, asOf = 2000 },
                },
            })

            assert.equals(3, guildData.eventCounts["withdraw|Thrall|12345|5|1|100"].count)
        end)

        it("receiver keeps higher local count", function()
            guildData.eventCounts = {
                ["withdraw|Thrall|12345|5|1|100"] = { count = 5, asOf = 3000 },
            }

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    ["withdraw|Thrall|12345|5|1|100"] = { count = 2, asOf = 2000 },
                },
            })

            assert.equals(5, guildData.eventCounts["withdraw|Thrall|12345|5|1|100"].count)
        end)

        it("receiver creates eventCounts when local has none", function()
            guildData.eventCounts = nil

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    ["deposit|Jaina|99999|5|2|200"] = { count = 2, asOf = 1000 },
                },
            })

            assert.is_not_nil(guildData.eventCounts)
            assert.equals(2, guildData.eventCounts["deposit|Jaina|99999|5|2|200"].count)
        end)

        it("backwards compat: old peer sends no eventCounts", function()
            guildData.eventCounts = {
                ["withdraw|Thrall|12345|5|1|100"] = { count = 1, asOf = 1000 },
            }

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                -- no eventCounts field
            })

            -- Local counts preserved, no crash
            assert.equals(1, guildData.eventCounts["withdraw|Thrall|12345|5|1|100"].count)
        end)

        it("ignores corrupted remote entries", function()
            guildData.eventCounts = {}

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    ["bad1"] = "garbage",
                    ["bad2"] = { count = "not a number" },
                    ["good"] = { count = 2, asOf = 1000 },
                },
            })

            assert.is_nil(guildData.eventCounts["bad1"])
            assert.is_nil(guildData.eventCounts["bad2"])
            assert.equals(2, guildData.eventCounts["good"].count)
        end)

        it("merges multiple baseHashes in one payload", function()
            guildData.eventCounts = {
                ["withdraw|Thrall|12345|5|1|100"] = { count = 1, asOf = 1000 },
            }

            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    ["withdraw|Thrall|12345|5|1|100"] = { count = 3, asOf = 2000 },
                    ["deposit|Jaina|99999|5|2|200"] = { count = 2, asOf = 2000 },
                },
            })

            assert.equals(3, guildData.eventCounts["withdraw|Thrall|12345|5|1|100"].count)
            assert.equals(2, guildData.eventCounts["deposit|Jaina|99999|5|2|200"].count)
        end)
    end)

    ---------------------------------------------------------------------------
    -- Multi-peer eventCounts convergence
    ---------------------------------------------------------------------------

    describe("multi-peer eventCounts convergence", function()
        local baseHash

        before_each(function()
            baseHash = "withdraw|Thrall-TestRealm|12345|5|1|475100"
        end)

        it("two-peer: receiver adopts higher count and stores new records", function()
            -- Local: 1 record, count=1
            local r1 = {
                type = "withdraw", player = "Thrall-TestRealm",
                itemID = 12345, count = 5, tab = 1,
                timestamp = 3600 * 475100, scanTime = 1000,
                scannedBy = "OfficerA-TestRealm",
                _occurrence = 0,
            }
            r1.id = baseHash .. ":0"
            table.insert(guildData.transactions, r1)
            guildData.seenTxHashes[r1.id] = r1.timestamp
            guildData.eventCounts = {
                [baseHash] = { count = 1, asOf = 1000 },
            }

            -- Peer B sends 2 records + count=2
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "withdraw", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 3600 * 475100, scanTime = 900,
                        scannedBy = "OfficerB",
                        id = baseHash .. ":0", _occurrence = 0,
                    },
                    {
                        type = "withdraw", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 50, scanTime = 900,
                        scannedBy = "OfficerB",
                        id = baseHash .. ":1", _occurrence = 1,
                    },
                },
                moneyTransactions = {},
                eventCounts = {
                    [baseHash] = { count = 2, asOf = 900 },
                },
            })

            -- Count merged to max(1,2)=2
            assert.equals(2, guildData.eventCounts[baseHash].count)
            -- 1 original + 1 new (the :0 was deduplicated)
            assert.equals(2, #guildData.transactions)
        end)

        it("diverged indices cleaned by post-sync cleanup", function()
            -- Local: 1 record as :0, count=1
            local r1 = {
                type = "withdraw", player = "Thrall-TestRealm",
                itemID = 12345, count = 5, tab = 1,
                timestamp = 3600 * 475100, scanTime = 1000,
                scannedBy = "OfficerA-TestRealm",
                _occurrence = 0,
            }
            r1.id = baseHash .. ":0"
            table.insert(guildData.transactions, r1)
            guildData.seenTxHashes[r1.id] = r1.timestamp
            guildData.eventCounts = {
                [baseHash] = { count = 1, asOf = 1000 },
            }

            -- Peer sends same event but as :2 (diverged index) + count=1
            -- HandleSyncData stores it (IsDuplicate misses diverged occurrence),
            -- then FinishReceiving runs CleanupWithEventCounts which trims to 1.
            GBL:HandleSyncData("OfficerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "withdraw", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 30, scanTime = 900,
                        scannedBy = "OfficerB",
                        id = baseHash .. ":2", _occurrence = 2,
                    },
                },
                moneyTransactions = {},
                eventCounts = {
                    [baseHash] = { count = 1, asOf = 900 },
                },
            })

            -- After FinishReceiving's post-sync cleanup: only 1 record remains
            assert.equals(1, guildData.eventCounts[baseHash].count)
            assert.equals(1, #guildData.transactions)
        end)

        it("three-peer convergence: order independent", function()
            -- Simulate A's state after syncing with B then C
            guildData.eventCounts = {}
            guildData.transactions = {}
            guildData.seenTxHashes = {}

            -- Peer B: count=1 (same event, diverged)
            GBL:HandleSyncData("PeerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "withdraw", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 3600 * 475100, scanTime = 500,
                        scannedBy = "PeerB",
                        id = baseHash .. ":0", _occurrence = 0,
                    },
                },
                moneyTransactions = {},
                eventCounts = {
                    [baseHash] = { count = 1, asOf = 500 },
                },
            })

            assert.equals(1, #guildData.transactions)
            assert.equals(1, guildData.eventCounts[baseHash].count)

            -- Peer C: count=2 (saw a genuine second event)
            GBL:HandleSyncData("PeerC", {
                chunk = 1,
                totalChunks = 1,
                transactions = {
                    {
                        type = "withdraw", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 10, scanTime = 600,
                        scannedBy = "PeerC",
                        id = baseHash .. ":0", _occurrence = 0,
                    },
                    {
                        type = "withdraw", player = "Thrall",
                        itemID = 12345, count = 5, tab = 1,
                        timestamp = 3600 * 475100 + 50, scanTime = 600,
                        scannedBy = "PeerC",
                        id = baseHash .. ":1", _occurrence = 1,
                    },
                },
                moneyTransactions = {},
                eventCounts = {
                    [baseHash] = { count = 2, asOf = 600 },
                },
            })

            -- Count merged to max(1,2)=2
            assert.equals(2, guildData.eventCounts[baseHash].count)
            -- After cleanup: exactly 2 records
            GBL:CleanupWithEventCounts(guildData)
            assert.equals(2, #guildData.transactions)
        end)

        it("concurrent different counts: max wins", function()
            guildData.eventCounts = {}

            -- Peer A sends count=1
            GBL:HandleSyncData("PeerA", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    [baseHash] = { count = 1, asOf = 100 },
                },
            })
            assert.equals(1, guildData.eventCounts[baseHash].count)

            -- Peer C sends count=3
            GBL:HandleSyncData("PeerC", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    [baseHash] = { count = 3, asOf = 300 },
                },
            })
            assert.equals(3, guildData.eventCounts[baseHash].count)

            -- Peer B sends count=2 (lower than what we already have)
            GBL:HandleSyncData("PeerB", {
                chunk = 1,
                totalChunks = 1,
                transactions = {},
                moneyTransactions = {},
                eventCounts = {
                    [baseHash] = { count = 2, asOf = 200 },
                },
            })
            -- max(3, 2) = 3 — stays at 3
            assert.equals(3, guildData.eventCounts[baseHash].count)
        end)
    end)
end)
