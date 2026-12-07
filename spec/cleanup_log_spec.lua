------------------------------------------------------------------------
-- cleanup_log_spec.lua: what the count cleanup writes to the ledger log
-- channel when it removes records (step 1 of #366)
--
-- CleanupWithEventCounts trims every cluster of identical records to the
-- event count stored for it. Until this line existed a pass named none of
-- what it removed, and the login pass wrote nothing at all, so 58 records
-- went on 2026-10-07 with no trace in any log.
--
-- Three kinds of line, each one self-identifying so a grep of an
-- interleaved log finds them:
--
--   Count cleanup: on=<origin> list=<items|money> removed=N clusters=N
--       named=N [detail=capped] [guild=<name>]
--   Count cleanup cluster: type=.. item=.. count=.. tab=.. size=N limit=N
--       removed=N slots=A..B kept=scan:N,sync:N,lag:A..B
--       gone=scan:N,sync:N,lag:A..B player=<name>
--   Count cleanup more: clusters=N removed=N
--
-- The one free-text field of a line is its last, because a guild or a
-- player name can hold a space. Everything before it is key=value with
-- no space inside a value.
--
-- A session writes at most GBL.CLEANUP_LINE_BUDGET of these lines, of every
-- kind, then says once that the budget is spent and lists no later pass.
--
-- Every assertion here reads the log after the call returns. The line is
-- written under pcall, so an assertion made from inside a stub would be
-- swallowed along with the raise it was guarding against.
------------------------------------------------------------------------

local Helpers = require("spec.helpers")
local Sync = require("spec.sync_helpers")

describe("Count cleanup lines (#366 step 1)", function()
    local GBL
    local MockWoW
    local guildData

    -- An hour slot inside the WoW era, days before the mock clock.
    local SLOT = 475103
    local OWN = "TestOfficer-TestRealm"
    local PEER = "sync:PeerA-TestRealm"

    local SUMMARY = "Count cleanup: on="
    local CLUSTER = "Count cleanup cluster: "
    local MORE = "Count cleanup more: "

    local function build()
        Helpers.setupMocks()
        MockWoW = Helpers.MockWoW
        MockWoW.guild.name = "Test Guild"
        GBL = Helpers.loadAddon()
        GBL:OnInitialize()
        guildData = GBL:GetGuildData()
        guildData.eventCounts = guildData.eventCounts or {}
        GBL:ClearLog(nil)
    end

    before_each(build)

    --- One channel's lines at one level (nil for every level), oldest first.
    local function logLines(channel, level)
        local out = {}
        local log = GBL:GetLog(channel)
        for i = #log, 1, -1 do
            if level == nil or log[i].level == level then
                out[#out + 1] = log[i].message
            end
        end
        return out
    end

    --- The ledger lines that open with `prefix`, oldest first.
    local function startingWith(prefix)
        local out = {}
        for _, line in ipairs(logLines("ledger")) do
            if line:sub(1, #prefix) == prefix then out[#out + 1] = line end
        end
        return out
    end

    local function summaries() return startingWith(SUMMARY) end
    local function clusters() return startingWith(CLUSTER) end
    local function mores() return startingWith(MORE) end

    --- Every line the cleanup wrote, of any kind, oldest first.
    local function cleanupLines() return startingWith("Count cleanup") end

    local function has(s, needle)
        return s ~= nil and s:find(needle, 1, true) ~= nil
    end

    --- A stored item record. `at` is seconds into the hour slot and `lag` the
    --- whole hours between its timestamp and when this client stored it.
    local function itemRecord(f)
        f = f or {}
        local ts = (f.slot or SLOT) * 3600 + (f.at or 10)
        return {
            type = f.type or "move",
            player = f.player or "Thrall-TestRealm",
            itemID = f.itemID or 272195,
            count = f.count or 1,
            tab = f.tab or 7,
            timestamp = ts,
            scanTime = ts + (f.lag or 0) * 3600 + 30,
            scannedBy = f.scannedBy or OWN,
        }
    end

    local function moneyRecord(f)
        f = f or {}
        local ts = (f.slot or SLOT) * 3600 + (f.at or 10)
        return {
            type = f.type or "repair",
            player = f.player or "Thrall-TestRealm",
            amount = f.amount or 50000,
            timestamp = ts,
            scanTime = ts + (f.lag or 0) * 3600 + 30,
            scannedBy = f.scannedBy or OWN,
        }
    end

    --- Store an event count for a record's key, at the record's own slot.
    local function setCount(data, record, count)
        local slot = math.floor(record.timestamp / 3600)
        data.eventCounts[GBL:BuildTxPrefix(record) .. slot] = { count = count, asOf = 0 }
    end

    --- Append `size` copies of one item event against a count of `limit`, so
    --- the next pass removes `size - limit` of them. Later copies were stored
    --- later, which is the order the cleanup trims in.
    local function surplusItems(data, itemID, size, limit, fields)
        local made = {}
        for i = 1, size do
            local f = { itemID = itemID, at = i * 10 }
            for k, v in pairs(fields or {}) do f[k] = v end
            made[i] = itemRecord(f)
            data.transactions[#data.transactions + 1] = made[i]
        end
        setCount(data, made[1], limit or 1)
        return made
    end

    local function surplusMoney(data, amount, size, limit)
        local made = {}
        for i = 1, size do
            made[i] = moneyRecord({ amount = amount, at = i * 10 })
            data.moneyTransactions[#data.moneyTransactions + 1] = made[i]
        end
        setCount(data, made[1], limit or 1)
        return made
    end

    describe("a pass that removes nothing", function()
        it("writes no line", function()
            -- Two records against a count of two: nothing to trim.
            surplusItems(guildData, 272195, 2, 2)

            local removed = GBL:CleanupWithEventCounts(guildData, "manual")

            assert.equals(0, removed)
            assert.equals(0, #cleanupLines())
        end)
    end)

    describe("one trimmed item cluster", function()
        -- Five records of one move against a count of two. The two stored when
        -- the entry was new stay; the three stored one and two hours later go.
        local function fiveAgainstTwo()
            guildData.transactions = {
                itemRecord({ at = 10, lag = 0 }),
                itemRecord({ at = 20, lag = 0 }),
                itemRecord({ at = 30, lag = 1 }),
                itemRecord({ at = 40, lag = 2 }),
                itemRecord({ at = 50, lag = 2 }),
            }
            setCount(guildData, guildData.transactions[1], 2)
        end

        it("writes one summary line and one cluster line, token for token", function()
            fiveAgainstTwo()

            local removed = GBL:CleanupWithEventCounts(guildData, "manual")

            assert.equals(3, removed)
            assert.same({
                "Count cleanup: on=manual list=items removed=3 clusters=1 named=1",
            }, summaries())
            assert.same({
                "Count cleanup cluster: type=move item=272195 count=1 tab=7"
                    .. " size=5 limit=2 removed=3 slots=475103..475103"
                    .. " kept=scan:2,sync:0,lag:0..0 gone=scan:3,sync:0,lag:1..2"
                    .. " player=Thrall-TestRealm",
            }, clusters())
            assert.equals(0, #mores())
        end)

        it("writes at INFO, so the capture keeps it", function()
            fiveAgainstTwo()

            GBL:CleanupWithEventCounts(guildData, "manual")

            local info = {}
            for _, line in ipairs(logLines("ledger", "INFO")) do
                if has(line, "Count cleanup") then info[#info + 1] = line end
            end
            assert.equals(2, #info)
        end)

        it("spans the hour slots the cleanup looked at", function()
            -- Two records either side of an hour boundary, under an hour apart,
            -- are one cluster across two slots.
            guildData.transactions = {
                itemRecord({ slot = SLOT, at = 3590 }),
                itemRecord({ slot = SLOT + 1, at = 5 }),
                itemRecord({ slot = SLOT + 1, at = 15 }),
            }
            setCount(guildData, guildData.transactions[1], 1)

            GBL:CleanupWithEventCounts(guildData, "manual")

            local line = clusters()[1]
            assert.is_true(has(line, "slots=475103..475104"), line)
        end)
    end)

    describe("what a cluster is described from", function()
        it("gives a money cluster its amount and no item fields", function()
            surplusMoney(guildData, 50000, 3, 1)

            GBL:CleanupWithEventCounts(guildData, "manual")

            assert.same({
                "Count cleanup: on=manual list=money removed=2 clusters=1 named=1",
            }, summaries())
            local line = clusters()[1]
            assert.is_true(has(line, "type=repair"), line)
            assert.is_true(has(line, "amount=50000"), line)
            assert.is_false(has(line, "item="), line)
            assert.is_false(has(line, " count="), line)
            assert.is_false(has(line, "tab="), line)
        end)

        -- 124 records in the measured item array carry no item, and their key
        -- is the money-shaped one. The line describes the key, not the array.
        it("reads an item-array record with no item as its key does", function()
            for i = 1, 3 do
                local rec = itemRecord({ at = i * 10 })
                rec.itemID, rec.count, rec.tab = nil, nil, nil
                guildData.transactions[i] = rec
            end
            setCount(guildData, guildData.transactions[1], 1)

            GBL:CleanupWithEventCounts(guildData, "manual")

            assert.is_true(has(summaries()[1], "list=items"), summaries()[1])
            local line = clusters()[1]
            assert.is_true(has(line, "amount=0"), line)
            assert.is_false(has(line, "item="), line)
        end)

        it("reads a record missing the key's fields as the key has them", function()
            for i = 1, 3 do
                local rec = itemRecord({ at = i * 10 })
                rec.type, rec.player, rec.count, rec.tab = nil, nil, nil, nil
                rec.scannedBy = 42
                guildData.transactions[i] = rec
            end
            setCount(guildData, guildData.transactions[1], 1)

            local removed = GBL:CleanupWithEventCounts(guildData, "manual")

            assert.equals(2, removed)
            local line = clusters()[1]
            assert.is_true(has(line, "type=? item=272195 count=0 tab=0 "), line)
            assert.is_true(has(line, "kept=scan:0,sync:0,"), line)
            assert.is_true(has(line, "gone=scan:0,sync:0,"), line)
            assert.equals(" player=?", line:sub(-#" player=?"), line)
        end)

        -- An empty value would leave `type= item=..`, which no longer splits
        -- into key=value fields.
        it("reads an empty field as a question mark, so no field is ever empty", function()
            for i = 1, 3 do
                guildData.transactions[i] = itemRecord({ at = i * 10, type = "", player = "" })
            end
            setCount(guildData, guildData.transactions[1], 1)

            GBL:CleanupWithEventCounts(guildData, "login", "")

            local summary, line = summaries()[1], clusters()[1]
            assert.equals(" guild=?", summary:sub(-#" guild=?"), summary)
            assert.is_true(has(line, "type=? item=272195 "), line)
            assert.equals(" player=?", line:sub(-#" player=?"), line)
        end)
    end)

    describe("kept= and gone=", function()
        it("count records scanned here apart from records received", function()
            -- Stored in this order: scanned, scanned again an hour on, then
            -- two received from a peer. Against a count of three the last goes.
            guildData.transactions = {
                itemRecord({ at = 10, lag = 0 }),
                itemRecord({ at = 20, lag = 3, scannedBy = PEER }),
                itemRecord({ at = 30, lag = 5, scannedBy = PEER }),
                itemRecord({ at = 40, lag = 1 }),
            }
            setCount(guildData, guildData.transactions[1], 3)

            GBL:CleanupWithEventCounts(guildData, "manual")

            local line = clusters()[1]
            assert.is_true(has(line, "kept=scan:2,sync:1,lag:0..3 "), line)
            assert.is_true(has(line, "gone=scan:0,sync:1,lag:5..5 "), line)
        end)

        it("mark a lag they cannot read with a question mark", function()
            -- No scan time sorts first, so that record is kept. With a count of
            -- two it is kept beside one whose lag can be read.
            local blind = itemRecord({ at = 10 })
            blind.scanTime = nil
            guildData.transactions = {
                blind,
                itemRecord({ at = 20, lag = 0 }),
                itemRecord({ at = 30, lag = 1 }),
            }
            setCount(guildData, guildData.transactions[1], 2)

            GBL:CleanupWithEventCounts(guildData, "manual")

            local line = clusters()[1]
            assert.is_true(has(line, "kept=scan:2,sync:0,lag:0..0? "), line)
            assert.is_true(has(line, "gone=scan:1,sync:0,lag:1..1 "), line)
        end)

        it("read no lag at all off timestamps from before the game existed", function()
            -- The epoch-0 records of #93: slot 0, and no lag worth printing.
            for i = 1, 3 do
                local rec = itemRecord({ at = i * 10 })
                rec.timestamp = 100 + i
                guildData.transactions[i] = rec
            end
            setCount(guildData, guildData.transactions[1], 1)

            GBL:CleanupWithEventCounts(guildData, "manual")

            local line = clusters()[1]
            assert.is_true(has(line, "slots=0..0 "), line)
            assert.is_true(has(line, "kept=scan:1,sync:0,lag:? "), line)
            assert.is_true(has(line, "gone=scan:2,sync:0,lag:? "), line)
        end)
    end)

    describe("on= names the caller", function()
        it("lists the four origins a caller may name", function()
            assert.same({ "login", "scan", "sync", "manual" }, GBL.CLEANUP_ORIGINS)
        end)

        it("says login for the pass over every guild, and names the guild last", function()
            local other = GBL.db.global.guilds["Other Guild"]
            other.eventCounts = other.eventCounts or {}
            surplusItems(other, 272195, 3, 1)
            -- The logged-in guild holds records and nothing to trim.
            surplusItems(guildData, 5, 2, 2)

            GBL:DeduplicateAllGuilds()

            local lines = summaries()
            assert.equals(1, #lines, "only the guild that lost records gets a line")
            assert.is_true(has(lines[1], "on=login "), lines[1])
            assert.equals(" guild=Other Guild", lines[1]:sub(-#" guild=Other Guild"), lines[1])
            assert.equals(1, #other.transactions)
        end)

        it("says scan for the pass that follows the bank-open read", function()
            MockWoW.guildBank.numTabs = 1
            surplusItems(guildData, 272195, 3, 1)

            GBL:OnBankOpened()
            -- Three deferrals deep (the outer After(0), the scan's completion,
            -- the inner After(0)), plus one round of slack.
            for _ = 1, 4 do MockWoW.fireTimers() end

            assert.is_true(GBL._initialScanComplete, "the chain never reached the cleanup")
            local lines = summaries()
            assert.equals(1, #lines)
            assert.is_true(has(lines[1], "on=scan "), lines[1])
            assert.is_false(has(lines[1], "guild="), lines[1])
            -- The total the system channel already carried is still written.
            local found = false
            for _, line in ipairs(logLines("system")) do
                if line == "Post-scan cleanup: removed 2 duplicate record(s)" then found = true end
            end
            assert.is_true(found, "the post-scan total is gone from the system channel")
        end)

        it("says sync for the pass that ends a receive, and leaves its total alone", function()
            GBL, guildData = Sync.setup()
            guildData.eventCounts = guildData.eventCounts or {}
            GBL:ClearLog(nil)
            GBL:RegisterComm(GBL.SYNC_PREFIX, "OnSyncMessage")
            surplusItems(guildData, 272195, 3, 1)

            -- Three records this client does not hold, so the receive stores
            -- three and the cleanup then takes two of the surplus away.
            local incoming = {}
            for i = 1, 3 do
                incoming[i] = {
                    type = "deposit", player = "Thrall", itemID = 20000 + i,
                    count = 5, tab = 1,
                    timestamp = (SLOT + 50) * 3600 + 10,
                    id = "deposit|Thrall|" .. (20000 + i) .. "|5|1|" .. (SLOT + 50) .. ":0",
                }
            end
            GBL:HandleSyncData("OfficerB", {
                chunk = 1, totalChunks = 1,
                transactions = incoming, moneyTransactions = {},
            })

            local lines = summaries()
            assert.equals(1, #lines)
            assert.is_true(has(lines[1], "on=sync "), lines[1])
            assert.is_true(has(lines[1], "removed=2 "), lines[1])

            local syncLog = logLines("sync")
            local total, complete = false, nil
            for _, line in ipairs(syncLog) do
                if line == "Post-sync cleanup: removed 2 excess record(s)" then total = true end
                if has(line, "Sync complete from OfficerB") then complete = line end
            end
            assert.is_true(total, "the post-sync total is gone from the sync channel")
            assert.is_not_nil(complete, "the receive never completed")
            -- Three stored less two removed: the receipt's figure is net.
            assert.is_true(has(complete, " - 1 new, "), complete)
        end)

        it("says manual for /gbl cleanup, and leaves its chat line alone", function()
            surplusItems(guildData, 272195, 3, 1)
            Helpers.clearPrints()

            GBL:RunCleanup()

            local lines = summaries()
            assert.equals(1, #lines)
            assert.is_true(has(lines[1], "on=manual "), lines[1])
            assert.is_true(Helpers.printContains(
                "Cleanup: removed 2 duplicate records (1 item tx, 0 money tx remain)."))
        end)

        it("says unknown for a caller that names no origin, or one off the list", function()
            surplusItems(guildData, 272195, 3, 1)
            GBL:CleanupWithEventCounts(guildData)
            surplusItems(guildData, 272196, 3, 1)
            GBL:CleanupWithEventCounts(guildData, "some other place")

            local lines = summaries()
            assert.equals(2, #lines)
            assert.is_true(has(lines[1], "on=unknown "), lines[1])
            assert.is_true(has(lines[2], "on=unknown "), lines[2])
        end)

        -- The cases above each drive one caller. This one reads the shipped
        -- sources, so a call site added later cannot quietly write on=unknown.
        -- Every line that names either function outside a comment, a string
        -- or the function's own definition is a call site, and a call site
        -- the matcher cannot read fails by name instead of dropping out of
        -- the count. It cuts a line at its first `--` and does not follow a
        -- call across lines, so a call it cannot read on healthy code needs
        -- reshaping, not an exemption.
        it("is passed as a literal off the list by every production call site", function()
            local allowed = {}
            for _, origin in ipairs(GBL.CLEANUP_ORIGINS or {}) do allowed[origin] = true end

            --- Whether `text` holds `fn` as a whole identifier, so that
            --- MigrateDeduplicateRecords does not count as DeduplicateRecords.
            local function names(text, fn)
                return text:find("%f[%w_]" .. fn .. "%f[^%w_]") ~= nil
            end

            local toc = assert(io.open("GuildBankLedger.toc", "rb"))
            local tocText = toc:read("*a")
            toc:close()

            local sites, forwarders, offenders = 0, {}, {}
            for entry in tocText:gmatch("[^\r\n]+") do
                local path = entry:match("^%s*([%w_\\/%.%-]+%.lua)%s*$")
                if path and not path:match("^Libs") then
                    path = path:gsub("\\", "/")
                    local fh = assert(io.open(path, "rb"), "could not read " .. path)
                    local lineNo = 0
                    for line in (fh:read("*a") .. "\n"):gmatch("(.-)\r?\n") do
                        lineNo = lineNo + 1
                        local code = line:gsub("%-%-.*$", "")
                        -- A name inside a string literal is prose, not a call.
                        local bare = code:gsub('"[^"]*"', '""')
                        if (names(bare, "DeduplicateRecords")
                                or names(bare, "CleanupWithEventCounts"))
                            and not code:match("^%s*function%s") then
                            sites = sites + 1
                            local where = path .. ":" .. lineNo
                            local args = code:match(":DeduplicateRecords%s*%((.-)%)")
                                or code:match(":CleanupWithEventCounts%s*%((.-)%)")
                                or code:match("%.DeduplicateRecords%s*,%s*self%s*,(.-)%)")
                                or code:match("%.CleanupWithEventCounts%s*,%s*self%s*,(.-)%)")
                            local second = args and args:match("^%s*[%w_%.]+%s*,%s*([^,]+)")
                            second = second and second:match("^%s*(.-)%s*$")
                            local literal = second and second:match('^"(%a+)"$')
                            if not args then
                                offenders[#offenders + 1] = where
                                    .. " is a call the guard cannot read"
                            elseif second == "origin" then
                                forwarders[#forwarders + 1] = where
                            elseif not (literal and allowed[literal]) then
                                offenders[#offenders + 1] = where .. " passes " .. tostring(second)
                            end
                        end
                    end
                    fh:close()
                end
            end

            -- The denominator, so a matcher that finds nothing cannot pass.
            assert.is_true(sites >= 5, "found " .. sites .. " call sites, which is too few")
            assert.same({}, offenders)
            -- DeduplicateRecords hands its own parameter on, and nothing else may.
            assert.equals(1, #forwarders, table.concat(forwarders, ", "))
            assert.is_true(has(forwarders[1], "src/Core.lua:"), forwarders[1])
        end)
    end)

    describe("how many clusters a pass names", function()
        it("ships naming ten clusters, inside a session budget of 120 lines", function()
            assert.equals(10, GBL.CLEANUP_NAMED_CLUSTERS)
            assert.equals(120, GBL.CLEANUP_LINE_BUDGET)
        end)

        it("names the ten largest removals first, ties in stored order, then counts the rest",
        function()
            -- Twelve clusters, items 101 to 112, removing 1,1,2,2 .. 6,6.
            for n = 1, 12 do
                surplusItems(guildData, 100 + n, math.ceil(n / 2) + 1, 1)
            end

            local removed = GBL:CleanupWithEventCounts(guildData, "manual")

            assert.equals(42, removed)
            assert.same({
                "Count cleanup: on=manual list=items removed=42 clusters=12 named=10",
            }, summaries())
            local named = {}
            for i, line in ipairs(clusters()) do
                named[i] = tonumber(line:match(" item=(%d+) "))
            end
            assert.same({ 111, 112, 109, 110, 107, 108, 105, 106, 103, 104 }, named)
            assert.same({ "Count cleanup more: clusters=2 removed=2" }, mores())
        end)

        it("writes the line set in order: the summary, its clusters, the rest", function()
            for n = 1, 12 do
                surplusItems(guildData, 100 + n, math.ceil(n / 2) + 1, 1)
            end

            GBL:CleanupWithEventCounts(guildData, "manual")

            local lines = cleanupLines()
            assert.equals(12, #lines)
            assert.equals(SUMMARY, lines[1]:sub(1, #SUMMARY))
            for i = 2, 11 do
                assert.equals(CLUSTER, lines[i]:sub(1, #CLUSTER), "line " .. i)
            end
            assert.equals(MORE, lines[12]:sub(1, #MORE))
        end)

        it("reads the number of named clusters when the pass runs", function()
            GBL.CLEANUP_NAMED_CLUSTERS = 2
            for n = 1, 4 do surplusItems(guildData, 100 + n, n + 1, 1) end

            GBL:CleanupWithEventCounts(guildData, "manual")

            assert.is_true(has(summaries()[1], "clusters=4 named=2"), summaries()[1])
            assert.equals(2, #clusters())
            assert.same({ "Count cleanup more: clusters=2 removed=3" }, mores())
        end)
    end)

    -- One budget for every line the cleanup writes in a session: summaries,
    -- clusters, the line for the rest and the warning. The first version
    -- budgeted the detail alone, and the review found that a client trimming
    -- after every receive then wrote a summary a pass with no end.
    describe("the session budget for the cleanup's lines", function()
        --- Run one pass that trims `count` fresh clusters, items from `first`.
        local function pass(first, count)
            for n = 0, count - 1 do surplusItems(guildData, first + n, 2, 1) end
            return GBL:CleanupWithEventCounts(guildData, "manual")
        end

        it("counts every line, and writes a pass's detail only when all of it fits", function()
            GBL.CLEANUP_LINE_BUDGET = 7

            pass(201, 1)   -- a summary and one cluster: two of seven
            pass(211, 5)   -- six lines will not fit the five left: the summary alone
            pass(221, 3)   -- four lines fit the four left exactly
            pass(231, 1)   -- nothing is left

            local lines = summaries()
            assert.equals(3, #lines, "the pass after the budget was spent is not listed")
            assert.is_true(has(lines[1], "clusters=1 named=1"), lines[1])
            assert.is_false(has(lines[1], "detail=capped"), lines[1])
            assert.is_true(has(lines[2], "removed=5 clusters=5 named=0 detail=capped"), lines[2])
            assert.is_true(has(lines[3], "clusters=3 named=3"), lines[3])
            assert.is_false(has(lines[3], "detail=capped"), lines[3])
            assert.equals(4, #clusters())
        end)

        it("says once that the budget is spent, and lists no pass after it", function()
            GBL.CLEANUP_LINE_BUDGET = 2

            pass(201, 1)   -- spends both lines
            pass(211, 1)
            pass(221, 1)

            assert.same({
                "Count cleanup: line budget of 2 spent, later passes this session are not listed",
            }, startingWith("Count cleanup: line budget"))
            assert.equals(1, #summaries())
            -- The set's two lines and the notice, which is not charged.
            assert.equals(3, #cleanupLines())
        end)

        it("counts the summary and the line for the rest against the budget", function()
            -- Eleven clusters make twelve lines: the summary, ten clusters and
            -- the line for the eleventh.
            GBL.CLEANUP_LINE_BUDGET = 11
            pass(301, 11)
            assert.is_true(has(summaries()[1], "detail=capped"), summaries()[1])
            assert.equals(0, #clusters())
            assert.equals(0, #mores())

            build()
            GBL.CLEANUP_LINE_BUDGET = 12
            pass(401, 11)
            assert.is_false(has(summaries()[1], "detail=capped"), summaries()[1])
            assert.equals(10, #clusters())
            assert.equals(1, #mores())
        end)

        it("names the guild after detail=capped, so the guild stays the last field", function()
            GBL.CLEANUP_LINE_BUDGET = 1
            surplusItems(guildData, 272195, 3, 1)

            GBL:CleanupWithEventCounts(guildData, "login", "Test Guild")

            assert.same({
                "Count cleanup: on=login list=items removed=2 clusters=1 named=0"
                    .. " detail=capped guild=Test Guild",
            }, summaries())
        end)

        it("charges a set that could not be written only for its warning", function()
            GBL.CLEANUP_LINE_BUDGET = 3
            surplusItems(guildData, 272195, 3, 1)
            local original = GBL.LedgerInfo
            GBL.LedgerInfo = function() error("the log is on fire") end
            GBL:CleanupWithEventCounts(guildData, "manual")   -- the warning: one line
            GBL.LedgerInfo = original

            surplusItems(guildData, 272196, 3, 1)
            GBL:CleanupWithEventCounts(guildData, "manual")   -- a summary and a cluster

            assert.equals(1, #clusters(), "two of the three lines were still there to spend")
        end)

        it("charges the warning, so a pass that fails every time cannot write without end",
        function()
            GBL.CLEANUP_LINE_BUDGET = 2
            surplusItems(guildData, 272195, 3, 1)
            local original = GBL.LedgerInfo
            GBL.LedgerInfo = function() error("the log is on fire") end
            GBL:CleanupWithEventCounts(guildData, "manual")
            GBL.LedgerInfo = original

            surplusItems(guildData, 272196, 3, 1)
            GBL:CleanupWithEventCounts(guildData, "manual")

            -- One line was left, which holds a summary and not its cluster.
            assert.is_true(has(summaries()[1], "detail=capped"), summaries()[1])
        end)

        it("charges a set that stopped partway for the lines that reached the log", function()
            GBL.CLEANUP_LINE_BUDGET = 10
            for n = 0, 2 do surplusItems(guildData, 501 + n, 2, 1) end
            -- The summary and the first cluster line are written, the second
            -- cluster line raises and the warning follows: three lines.
            local original, calls = GBL.LedgerInfo, 0
            GBL.LedgerInfo = function(self, ...)
                calls = calls + 1
                if calls == 3 then error("the log caught fire partway") end
                return original(self, ...)
            end
            GBL:CleanupWithEventCounts(guildData, "manual")
            GBL.LedgerInfo = original
            assert.equals(1, #clusters())
            assert.equals(1, #logLines("ledger", "WARN"))

            pass(511, 5)   -- six lines fit the seven left
            pass(521, 1)   -- two do not fit the one left

            local lines = summaries()
            assert.equals(3, #lines)
            assert.is_false(has(lines[2], "detail=capped"), lines[2])
            assert.is_true(has(lines[3], "detail=capped"), lines[3])
        end)
    end)

    -- The receive merges any number a peer sends as a count, and the trim's
    -- loop keeps the whole part of it. The line says what the trim did.
    describe("a count that is not a whole number", function()
        it("is described as the trim applied it", function()
            surplusItems(guildData, 272195, 3, 1.5)

            GBL:CleanupWithEventCounts(guildData, "manual")

            -- Two records left the array, whatever the trim's own sum came to.
            assert.same({
                "Count cleanup: on=manual list=items removed=2 clusters=1 named=1",
            }, summaries())
            local line = clusters()[1]
            assert.is_true(has(line, " size=3 limit=1.5 removed=2 "), line)
            assert.is_true(has(line, "kept=scan:1,sync:0,lag:0..0 "), line)
            assert.is_true(has(line, "gone=scan:2,sync:0,lag:0..0 "), line)
            assert.equals(0, #logLines("ledger", "WARN"))
        end)

        it("describes a count below one, which keeps nothing", function()
            surplusItems(guildData, 272195, 2, 0.5)

            GBL:CleanupWithEventCounts(guildData, "manual")

            assert.is_true(has(summaries()[1], "removed=2 "), summaries()[1])
            local line = clusters()[1]
            assert.is_true(has(line, " size=2 limit=0.5 removed=2 "), line)
            assert.is_true(has(line, "kept=scan:0,sync:0,lag:? "), line)
            assert.is_true(has(line, "gone=scan:2,sync:0,lag:0..0 "), line)
        end)
    end)

    describe("a pass over both arrays", function()
        it("writes one line set per array it removed from", function()
            surplusItems(guildData, 272195, 3, 1)
            surplusMoney(guildData, 50000, 4, 1)

            local removed = GBL:CleanupWithEventCounts(guildData, "manual")

            assert.equals(5, removed)
            local lines = cleanupLines()
            assert.equals(4, #lines)
            assert.is_true(has(lines[1], "list=items removed=2 "), lines[1])
            assert.is_true(has(lines[2], "item=272195"), lines[2])
            assert.is_true(has(lines[3], "list=money removed=3 "), lines[3])
            assert.is_true(has(lines[4], "amount=50000"), lines[4])
        end)

        it("writes no line for the array it left alone", function()
            surplusItems(guildData, 272195, 2, 2)
            surplusMoney(guildData, 50000, 4, 1)

            GBL:CleanupWithEventCounts(guildData, "manual")

            local lines = summaries()
            assert.equals(1, #lines)
            assert.is_true(has(lines[1], "list=money"), lines[1])
        end)

        it("has written the first array's lines when the second array raises", function()
            surplusItems(guildData, 272195, 3, 1)
            -- Building this record's key raises: a table cannot be joined into
            -- a string.
            guildData.moneyTransactions = {
                { type = {}, player = "Bob-TestRealm", amount = 500,
                    timestamp = SLOT * 3600 + 10 },
            }

            local ok = pcall(GBL.CleanupWithEventCounts, GBL, guildData, "manual")

            assert.is_false(ok, "the fixture must make the money pass raise")
            assert.same({
                "Count cleanup: on=manual list=items removed=2 clusters=1 named=1",
            }, summaries())
            assert.equals(1, #clusters())
        end)
    end)

    describe("what a line may hold", function()
        it("holds no pipe, and no space or line break inside any field but the last", function()
            -- \1 is a control character that is not whitespace: a field has to
            -- lose those too, or the line check below passes on spaces alone.
            for i = 1, 3 do
                guildData.transactions[i] = itemRecord({
                    at = i * 10,
                    type = "odd type|x\1y",
                    player = "Odd|Name Here\nAnd There",
                })
            end
            setCount(guildData, guildData.transactions[1], 1)

            GBL:CleanupWithEventCounts(guildData, "login", "Pipe|Guild Name")

            local lines = cleanupLines()
            assert.equals(2, #lines)
            for _, line in ipairs(lines) do
                assert.is_false(has(line, "|"), line)
                assert.is_nil(line:find("%c"), line)
            end

            -- Everything between the line's label and its last field is
            -- key=value tokens with no space inside a value.
            local function fixedFields(line, lastKey)
                local body = line:match("^[^:]+: (.*)$")
                local cut = body:find(" " .. lastKey .. "=", 1, true)
                assert.is_not_nil(cut, lastKey .. " is missing from: " .. line)
                for field in body:sub(1, cut - 1):gmatch("[^ ]+") do
                    assert.is_not_nil(field:match("^%a+=[^%s]+$"), field .. " in: " .. line)
                end
                return body:sub(cut + #lastKey + 2)
            end
            assert.equals("Pipe/Guild Name", fixedFields(lines[1], "guild"))
            assert.equals("Odd/Name Here And There", fixedFields(lines[2], "player"))
            assert.is_true(has(lines[2], "type=odd_type_x_y "), lines[2])
        end)
    end)

    describe("a line that cannot be written", function()
        it("leaves the pass as it was, and says the pass went undescribed", function()
            surplusItems(guildData, 272195, 3, 1)
            local original = GBL.LedgerInfo
            GBL.LedgerInfo = function() error("the log is on fire") end

            local ok, removed = pcall(GBL.CleanupWithEventCounts, GBL, guildData, "manual")

            GBL.LedgerInfo = original
            assert.is_true(ok, tostring(removed))
            assert.equals(2, removed)
            assert.equals(1, #guildData.transactions)
            -- The rebuild after the trim ran: the survivor has its id, and the
            -- id is the one the seen-set holds.
            local survivor = guildData.transactions[1]
            assert.is_string(survivor.id)
            assert.is_not_nil(guildData.seenTxHashes[survivor.id])

            local warned = logLines("ledger", "WARN")
            assert.equals(1, #warned)
            assert.is_true(has(warned[1], "Count cleanup failed to describe a pass"), warned[1])
            assert.is_true(has(warned[1], "on=manual"), warned[1])
            assert.is_true(has(warned[1], "list=items"), warned[1])
            assert.is_true(has(warned[1], "removed=2"), warned[1])
            assert.is_true(has(warned[1], "the log is on fire"), warned[1])
        end)

        -- A logger that raises once raises twice: the warning goes through
        -- the same writer as the line it stands in for.
        it("leaves the pass as it was when the warning cannot be written either", function()
            surplusItems(guildData, 272195, 3, 1)
            local info, warn = GBL.LedgerInfo, GBL.LedgerWarn
            GBL.LedgerInfo = function() error("the log is on fire") end
            GBL.LedgerWarn = function() error("so is the warning") end

            local ok, removed = pcall(GBL.CleanupWithEventCounts, GBL, guildData, "manual")

            GBL.LedgerInfo, GBL.LedgerWarn = info, warn
            assert.is_true(ok, tostring(removed))
            assert.equals(2, removed)
            assert.equals(1, #guildData.transactions)
            assert.is_string(guildData.transactions[1].id)
        end)
    end)
end)
