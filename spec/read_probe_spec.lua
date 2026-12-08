------------------------------------------------------------------------
-- read_probe_spec.lua: the temporary probe of the bank log read
-- (step 2 of #366, src/ReadProbe.lua)
--
-- The probe answers two things about the bank's own log, and stores
-- nothing: whether a tab's log keeps its order between two reads (and
-- which end is newest), and whether a move between two tabs shows in
-- both tabs' logs, in one read or one read apart (#372).
--
-- Four lines on the ledger channel, each with its own prefix, and the
-- needles here carry the colon so one never matches another:
--   "Bank log probe: "        one per bank visit, written at close
--   "Bank log probe log: "    a detail line: three examples, which are
--                             free, then irregular and gap lines, which
--                             are budgeted
--   "Bank log probe budget: " the notice that the budget is spent
--   "Bank log probe error: "  a raise inside the probe, once a login
--
-- The model the cases hold the probe to is a queue: entries arrive at
-- one end and leave the other only when the log is full. A read that
-- lines up with the one before it as a queue step is same or shifted.
-- One that cannot be a queue step is irregular. A previous read older
-- than READ_PROBE_FRESH_SECONDS is no baseline at all.
--
-- A move is judged only where both logs lined up, one way only, against
-- the read just before, and that read had lined up in turn. Its copy is
-- src or dst only when the other log, on the read after, holds nothing
-- like it; if that log holds one, or the read cannot be judged, or the
-- window closes first, the copy is unjudged.
--
-- What the probe cannot tell is pinned too, most of it in the cases whose
-- titles open "cannot". The rest: a first read that may be a log the
-- client had kept ("is unjudged on the read after a log's first read"),
-- and two like moves ("pairs each copy once, ..." and "is src and then
-- unjudged when the two logs show it two reads apart").
--
-- Fixtures: a deposit carries no tab1, as the client sends it. The shared
-- Helpers.makeTransaction fills `tab1 = tab or 1`, the default that hid
-- #67, so these entries are built by hand.
--
-- The cases through the real read path drive ScanTransactions and
-- RescanTransactionLogs with their timers and close the bank through
-- OnBankClosed, never by calling the probe.
------------------------------------------------------------------------

local Helpers = require("spec.helpers")

describe("Bank log read probe (step 2 of #366)", function()
    local GBL
    local MockWoW
    local MockAce

    local VISIT = "Bank log probe: "
    local DETAIL = "Bank log probe log: "
    local BUDGET = "Bank log probe budget: "
    local ERR = "Bank log probe error: "
    local READ = "Bank log read: "

    local function build()
        Helpers.setupMocks()
        MockWoW = Helpers.MockWoW
        MockAce = Helpers.MockAce
        MockWoW.guild.name = "Test Guild"
        MockWoW.guildBank.numTabs = 3
        GBL = Helpers.loadAddon()
        GBL:OnInitialize()
        GBL.bankOpen = true
        GBL:ClearLog(nil)
    end

    before_each(build)

    --- Ledger lines that open with `prefix`, oldest first.
    local function probeLines(prefix)
        local out = {}
        local log = GBL:GetLog("ledger")
        for i = #log, 1, -1 do
            if log[i].message:sub(1, #prefix) == prefix then
                out[#out + 1] = log[i].message
            end
        end
        return out
    end

    --- The level of the newest ledger line that opens with `prefix`.
    local function levelOf(prefix)
        for _, entry in ipairs(GBL:GetLog("ledger")) do
            if entry.message:sub(1, #prefix) == prefix then return entry.level end
        end
        return nil
    end

    local function has(s, needle)
        return s ~= nil and s:find(needle, 1, true) ~= nil
    end

    --- One `key=value` token of a line, by its key.
    local function token(line, key)
        return line and (" " .. line):match(" " .. key .. "=(%S+)")
    end

    local function item(id)
        return Helpers.makeItemLink(id, "Item" .. id, 1)
    end

    --- A deposit as the client sends it: no tab1, no tab2.
    local function dep(name, id, count)
        return { type = "deposit", name = name, itemLink = item(id), count = count,
            year = 0, month = 0, day = 0, hour = 0 }
    end

    --- A move between tabs, which the client lists with both tabs.
    local function mv(name, id, count, from, to)
        return { type = "move", name = name, itemLink = item(id), count = count,
            tab1 = from, tab2 = to, year = 0, month = 0, day = 0, hour = 0 }
    end

    --- Set a tab's log to a copy of `list`.
    local function setLog(tab, list)
        local copy = {}
        for i, entry in ipairs(list) do copy[i] = entry end
        MockWoW.guildBank.transactionLogs[tab] = copy
    end

    --- The bank-open read, run by the debounce after one log event.
    local function openRead()
        local result
        GBL:ScanTransactions(function(n) result = n end)
        MockAce.fireEvent("GUILDBANKLOG_UPDATE")
        Helpers.fireTimersAt(GBL.LEDGER_SCAN_DEBOUNCE)
        return result
    end

    --- A periodic rescan, run by its debounce after one log event.
    local function rescan()
        local result
        GBL:RescanTransactionLogs(function(n) result = n end)
        MockAce.fireEvent("GUILDBANKLOG_UPDATE")
        Helpers.fireTimersAt(GBL.LEDGER_RESCAN_DEBOUNCE)
        return result
    end

    local function closeBank()
        GBL:OnBankClosed()
    end

    local function reopenBank()
        GBL.bankOpen = true
    end

    --- The one visit line a close wrote, or nil.
    local function visitLine()
        local lines = probeLines(VISIT)
        return lines[#lines]
    end

    local A, B, C = "Raider1", "Raider2", "Raider3"

    --------------------------------------------------------------------
    -- The alignment, as a pure function
    --------------------------------------------------------------------

    describe("lining one read up against the previous one", function()
        --- @param fullLength number|nil the length a full log has, when known
        local function align(old, new, fullLength)
            return GBL:_AlignLogReads(old, new, fullLength)
        end

        --- n distinct entry keys, named from `first`.
        local function run(first, n)
            local out = {}
            for i = 1, n do out[i] = "e" .. (first + i - 1) end
            return out
        end

        local function concat(a, b)
            local out = {}
            for _, v in ipairs(a) do out[#out + 1] = v end
            for _, v in ipairs(b) do out[#out + 1] = v end
            return out
        end

        it("reads identical reads as same (1)", function()
            local r = align({ "a", "b", "c" }, { "a", "b", "c" })
            assert.equals("same", r.kind)
            assert.is_nil(r.at)
            assert.equals(3, r.kept)
            assert.equals(0, r.new)
            assert.equals(0, r.gone)
            assert.equals(1, r.fits)
        end)

        it("reads one entry added at the tail of a log that is not full (2)", function()
            local r = align({ "a", "b" }, { "a", "b", "c" })
            assert.equals("shifted", r.kind)
            assert.equals("tail", r.at)
            assert.equals(2, r.kept)
            assert.equals(1, r.new)
            assert.equals(0, r.gone)
            assert.equals(1, r.fits)
        end)

        it("reads three entries added at the tail of a full log (2)", function()
            local old = run(1, 25)
            local new = run(4, 25)
            local r = align(old, new)
            assert.equals("shifted", r.kind)
            assert.equals("tail", r.at)
            assert.equals(22, r.kept)
            assert.equals(3, r.new)
            assert.equals(3, r.gone)
        end)

        it("reads one entry added at the head of a log that is not full (2)", function()
            local r = align({ "a", "b" }, { "c", "a", "b" })
            assert.equals("shifted", r.kind)
            assert.equals("head", r.at)
            assert.equals(2, r.kept)
            assert.equals(1, r.new)
            assert.equals(0, r.gone)
        end)

        it("reads three entries added at the head of a full log (2)", function()
            local old = run(4, 25)
            local new = concat(run(1, 3), run(4, 22))
            local r = align(old, new)
            assert.equals("shifted", r.kind)
            assert.equals("head", r.at)
            assert.equals(22, r.kept)
            assert.equals(3, r.new)
            assert.equals(3, r.gone)
        end)

        it("reads two reads with nothing in common as a gap (3)", function()
            local r = align({ "a", "b", "c" }, { "x", "y" })
            assert.equals("gap", r.kind)
            assert.is_nil(r.at)
            assert.equals(0, r.kept)
            assert.equals(2, r.new)
            assert.equals(3, r.gone)
            assert.equals(0, r.fits)
        end)

        it("reads a new entry identical to the one that left as shifted (4)", function()
            -- Old A left the head and a new A arrived at the tail. The same
            -- reads also fit with one entry kept at the head, so the end
            -- cannot be told, but it is a shift and not a reorder.
            local r = align({ "A", "B", "C" }, { "B", "C", "A" })
            assert.equals("shifted", r.kind)
            assert.equals("either", r.at)
            assert.equals(2, r.kept)
            assert.equals(1, r.new)
        end)

        it("reads an entry inserted in the middle as irregular (5)", function()
            local r = align({ "a", "b", "c", "d" }, { "a", "b", "X", "c", "d" })
            assert.equals("irregular", r.kind)
        end)

        it("reads two entries swapped as irregular (5)", function()
            local r = align({ "a", "b", "c", "d" }, { "a", "c", "b", "d" })
            assert.equals("irregular", r.kind)
        end)

        it("reads a shift whose arrivals repeat earlier entries as shifted (5)", function()
            -- A plain shift by two, where the two arrivals are an A and a
            -- B like the ones still in the log. The reads share four
            -- entries in order and only three line up, which is what a
            -- member repeating the same withdrawals looks like. It is not
            -- a reorder: the reads line up.
            local r = align({ "A", "B", "C", "A", "B" }, { "C", "A", "B", "A", "B" })
            assert.equals("shifted", r.kind)
            assert.equals(3, r.kept)
            assert.equals(2, r.new)
        end)

        it("reads entries that left a log which was not full as irregular (5)", function()
            -- Two middle entries swapped and nothing arrived, read three
            -- seconds apart. The A at each end lines up, so as a shift this
            -- is four arrivals pushing four entries out of a five-entry
            -- log. A queue loses entries only when it is full, and logs run
            -- to 25.
            local r = align({ "A", "B", "C", "D", "A" }, { "A", "C", "B", "D", "A" }, 25)
            assert.equals("irregular", r.kind)
            assert.equals(1, r.kept)
            assert.equals(4, r.gone)
            -- No end is named: neither line-up is one a queue allows.
            assert.is_nil(r.at)
            assert.equals(0, r.fits)
        end)

        it("cannot tell that reorder from a shift when the log may be full (5)", function()
            -- The limit of the rule: with no longer log seen, five entries
            -- may be all a log holds.
            local r = align({ "A", "B", "C", "D", "A" }, { "A", "C", "B", "D", "A" })
            assert.equals("shifted", r.kind)
            local r5 = align({ "A", "B", "C", "D", "A" }, { "A", "C", "B", "D", "A" }, 5)
            assert.equals("shifted", r5.kind)
        end)

        it("reads a log that shrank as irregular (5)", function()
            -- A queue never gets shorter. These line up, at the head.
            local r = align({ "a", "b", "c", "d" }, { "a", "b" })
            assert.equals("irregular", r.kind)
            assert.equals(2, r.kept)
        end)

        it("reads more arrivals than anything issues between two reads as irregular (5)", function()
            -- A full log that kept its last entry and gained 24: one entry
            -- that happens to line up is not a shift.
            local limit = GBL.READ_PROBE_MAX_ARRIVALS
            assert.equals(20, limit)
            local old = run(1, 25)
            local thin = concat({ "e25" }, run(101, 24))
            assert.equals("irregular", align(old, thin, 25).kind)

            -- At the limit it is still a shift: a sort issues 15 moves
            -- between two reads.
            local busy = concat(run(21, 5), run(201, limit))
            local r = align(old, busy, 25)
            assert.equals("shifted", r.kind)
            assert.equals(limit, r.new)
        end)

        it("reads either when the reads line up at both ends (6)", function()
            local r = align({ "P", "Q", "R", "S" }, { "R", "S", "P", "Q" })
            assert.equals("shifted", r.kind)
            assert.equals("either", r.at)
            assert.equals(2, r.kept)
            assert.equals(2, r.fits)
        end)

        it("names the end and reports two fits when one end lines up two ways (6)", function()
            local r = align({ "X", "Y", "A", "A" }, { "A", "A", "A", "A" })
            assert.equals("shifted", r.kind)
            assert.equals("tail", r.at)
            assert.equals(2, r.kept)
            assert.equals(2, r.new)
            assert.equals(2, r.gone)
            assert.equals(2, r.fits)
        end)

        it("reports every way a run of one identical entry lines up (6)", function()
            -- Four identical entries read twice: the reads agree at every
            -- overlap from either end, and the unshifted reading is one of
            -- them, counted once.
            local r = align({ "A", "A", "A", "A" }, { "A", "A", "A", "A" })
            assert.equals("same", r.kind)
            assert.equals(7, r.fits)
            -- In a log known not to be full nothing can have left, so the
            -- unshifted reading is the only one.
            assert.equals(1, align({ "A", "A", "A", "A" }, { "A", "A", "A", "A" }, 25).fits)
        end)

        it("counts only the line-ups a queue allows (6)", function()
            -- One entry arrived at the tail of a three-entry log. The reads
            -- also agree with one entry kept, which would take two entries
            -- leaving a log that is not full.
            local r = align({ "A", "B", "A" }, { "A", "B", "A", "M" }, 6)
            assert.equals("shifted", r.kind)
            assert.equals("tail", r.at)
            assert.equals(3, r.kept)
            assert.equals(1, r.new)
            assert.equals(1, r.fits)
            -- With no longer log seen, four entries may be a full log.
            assert.equals(2, align({ "A", "B", "A" }, { "A", "B", "A", "M" }).fits)
        end)

        it("names an end only by a line-up a queue allows (6)", function()
            -- The head lines up by one entry, which a log that is not full
            -- cannot have done.
            local r = align({ "A", "B", "A" }, { "A", "B", "A", "A" }, 25)
            assert.equals("shifted", r.kind)
            assert.equals("tail", r.at)
            assert.equals(1, r.fits)
            local unknown = align({ "A", "B", "A" }, { "A", "B", "A", "A" })
            assert.equals("either", unknown.at)
            assert.equals(3, unknown.fits)
        end)

        it("does not raise on an empty read on either side (7)", function()
            local both = align({}, {})
            assert.equals("same", both.kind)
            assert.equals(0, both.kept)

            local fresh = align({}, { "a" })
            assert.equals("gap", fresh.kind)
            assert.equals(1, fresh.new)

            local emptied = align({ "a" }, {})
            assert.equals("gap", emptied.kind)
            assert.equals(1, emptied.gone)
        end)

        it("never counts more arrivals than a queue had, nor reads a queue as a reorder (8)", function()
            -- Park-Miller, so the histories are the same on every machine.
            local seed = 20261207
            local function rnd(n)
                seed = (seed * 16807) % 2147483647
                return (seed % n) + 1
            end

            local CAP = 25
            local limit = GBL.READ_PROBE_MAX_ARRIVALS
            local nextId = 0
            local trials, shifts, repeats, busyRepeats, tooMany = 0, 0, 0, 0, 0
            for trial = 1, 600 do
                local distinct = (trial % 2 == 0)
                local atTail = (trial % 4 < 2)
                local function entry()
                    if distinct then
                        nextId = nextId + 1
                        return "u" .. nextId
                    end
                    return "r" .. rnd(4)
                end

                local nOld = rnd(CAP + 1) - 1
                local old = {}
                for i = 1, nOld do old[i] = entry() end
                local queue = {}
                for i = 1, nOld do queue[i] = old[i] end

                local added = rnd(31) - 1
                for _ = 1, added do
                    if atTail then
                        queue[#queue + 1] = entry()
                        if #queue > CAP then table.remove(queue, 1) end
                    else
                        table.insert(queue, 1, entry())
                        if #queue > CAP then table.remove(queue) end
                    end
                end

                local r = align(old, queue, CAP)
                local label = string.format("trial %d (%s, %s, old=%d, added=%d)",
                    trial, distinct and "distinct" or "repeats",
                    atTail and "tail" or "head", nOld, added)
                assert.is_true(r.new <= added, label .. ": new=" .. tostring(r.new))
                trials = trials + 1

                local survivors = nOld - math.max(0, nOld + added - CAP)
                if survivors < 0 then survivors = 0 end
                -- A queue that still holds one old entry lines up as a
                -- queue step, whatever its arrivals repeat: never a
                -- reorder, as long as no more arrived than the limit.
                if survivors >= 1 and added <= limit then
                    assert.is_true(r.kind == "same" or r.kind == "shifted",
                        label .. ": kind=" .. tostring(r.kind))
                    if not distinct and added >= 6 then busyRepeats = busyRepeats + 1 end
                end

                if distinct and nOld > 0 then
                    if added == 0 then
                        assert.equals("same", r.kind, label)
                    elseif survivors >= 1 and added <= limit then
                        assert.equals("shifted", r.kind, label)
                        assert.equals(added, r.new, label)
                        assert.equals(atTail and "tail" or "head", r.at, label)
                        assert.equals(1, r.fits, label)
                        shifts = shifts + 1
                    elseif survivors >= 1 then
                        assert.equals("irregular", r.kind, label)
                        tooMany = tooMany + 1
                    else
                        assert.equals("gap", r.kind, label)
                    end
                elseif not distinct then
                    repeats = repeats + 1
                end
            end
            -- The fixture reached what it claims to test.
            assert.equals(600, trials)
            assert.is_true(shifts > 100, "distinct shifted histories: " .. shifts)
            assert.is_true(repeats > 100, "histories with repeats: " .. repeats)
            -- Six or more arrivals that repeat earlier entries is where a
            -- shift used to read as a reorder.
            assert.is_true(busyRepeats > 50, "busy histories with repeats: " .. busyRepeats)
            assert.is_true(tooMany > 5, "histories past the arrival limit: " .. tooMany)
        end)
    end)

    --------------------------------------------------------------------
    -- Through the real read path
    --------------------------------------------------------------------

    describe("through the read path", function()
        it("compares nothing on the first read of a session, and writes nothing (9)", function()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            assert.equals(2, openRead())
            closeBank()
            assert.equals(0, #probeLines("Bank log probe"))

            -- It was kept all the same: the next visit's one read is
            -- lined up against it.
            reopenBank()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3), dep(C, 103, 7) })
            openRead()
            closeBank()
            local line = visitLine()
            assert.equals("1", token(line, "reads"))
            assert.equals("1", token(line, "logs"))
            assert.equals("1", token(line, "shifted"))
        end)

        it("writes no visit line when nothing changed, and nothing on a second close (10)", function()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            openRead()
            rescan()
            rescan()
            closeBank()
            closeBank()
            assert.equals(0, #probeLines("Bank log probe"))

            -- The quiet visit was compared, not skipped: the next visit
            -- starts its own count and reads the log against it.
            reopenBank()
            openRead()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3), dep(C, 103, 7) })
            rescan()
            closeBank()
            local line = visitLine()
            assert.equals(1, #probeLines(VISIT))
            assert.equals("2", token(line, "reads"))
            assert.equals("2", token(line, "logs"))
            assert.equals("1", token(line, "same"))
            assert.equals("1", token(line, "shifted"))
        end)

        it("counts one new deposit on a rescan as one shifted log (11)", function()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            openRead()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3), dep(C, 103, 7) })
            assert.equals(1, rescan())
            closeBank()

            local line = visitLine()
            assert.equals(1, #probeLines(VISIT))
            assert.equals("2", token(line, "reads"))
            assert.equals("1", token(line, "logs"))
            assert.equals("1", token(line, "shifted"))
            assert.equals("1", token(line, "new"))
            assert.equals("tail:1,head:0,either:0", token(line, "at"))
        end)

        it("lines up an entry with no name as part of the read (11)", function()
            -- The read loop drops an entry with no name (#335). The probe
            -- still has to see it, or every entry after it sits one place
            -- off from where the client has it.
            local nameless = dep(nil, 102, 3)
            setLog(1, { dep(A, 101, 5), nameless })
            openRead()
            setLog(1, { dep(A, 101, 5), nameless, dep(C, 103, 7) })
            rescan()

            local detail = probeLines(DETAIL)[1]
            assert.equals("3", token(detail, "n"))
            assert.equals("2", token(detail, "prev"))
            assert.equals("AB", token(detail, "was"))
            assert.equals("ABC", token(detail, "now"))
        end)

        it("lines the money log up as it does a tab's (11)", function()
            Helpers.addMoneyTransactions({
                Helpers.makeMoneyTransaction("deposit", A, 10000, 0),
            })
            openRead()
            Helpers.addMoneyTransactions({
                Helpers.makeMoneyTransaction("deposit", A, 10000, 0),
                Helpers.makeMoneyTransaction("repair", B, 500, 0),
            })
            rescan()
            closeBank()

            local line = visitLine()
            assert.equals("1", token(line, "logs"))
            assert.equals("1", token(line, "shifted"))
            assert.equals("1", token(line, "new"))
            assert.equals("M", token(probeLines(DETAIL)[1], "log"))
        end)

        it("writes the visit line once and starts the next visit from zero (11)", function()
            setLog(1, { dep(A, 101, 5) })
            openRead()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            rescan()
            closeBank()
            closeBank()
            assert.equals(1, #probeLines(VISIT))

            reopenBank()
            openRead()
            rescan()
            closeBank()
            assert.equals(1, #probeLines(VISIT), "a visit that only read the same wrote a line")
        end)

        it("compares a log that read empty and then holds entries with nothing (12)", function()
            -- A tab that has not answered at bank open reads 0 (#336), and
            -- at the next read every old entry in it would look new.
            setLog(1, { dep(A, 101, 5) })
            openRead()
            setLog(1, { dep(A, 101, 5), dep(C, 103, 7) })
            setLog(2, { dep(B, 102, 3), dep(B, 104, 1), mv(A, 200, 10, 1, 2) })
            rescan()
            closeBank()

            local line = visitLine()
            assert.equals("1", token(line, "logs"))
            assert.equals("0", token(line, "gap"))
            assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:0", token(line, "moves"))
            for _, detail in ipairs(probeLines(DETAIL)) do
                assert.is_false(has(detail, "log=T2"), detail)
            end
        end)

        it("keeps the previous read of a log that reads empty, and counts it unanswered (13)", function()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            openRead()
            setLog(1, {})
            rescan()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3), dep(C, 103, 7) })
            rescan()
            closeBank()

            local line = visitLine()
            assert.equals("2", token(line, "logs"))
            assert.equals("1", token(line, "unanswered"))
            assert.equals("1", token(line, "shifted"))
            assert.equals("0", token(line, "gap"))
            assert.equals("1", token(line, "new"))
        end)

        it("cannot tell a busy log from a reorder after a read the tab missed (13)", function()
            -- A known limit, pinned. A full log, one read the tab does not
            -- answer, and 22 entries arrived by the read after. That is
            -- more than one read brings, so the three entries that still
            -- agree at the end may be a coincidence: letting the limit
            -- grow with the reads missed let a log that had turned over
            -- read as a shift. It is counted irregular, and its letters
            -- are written out for a person to judge.
            local old = {}
            for i = 1, 25 do old[i] = dep(A, 300 + i, 1) end
            setLog(1, old)
            openRead()
            setLog(1, {})
            rescan()
            local new = { old[23], old[24], old[25] }
            for i = 1, 22 do new[#new + 1] = dep(B, 400 + i, 1) end
            setLog(1, new)
            rescan()
            closeBank()

            local line = visitLine()
            assert.equals("1", token(line, "unanswered"))
            assert.equals("0", token(line, "shifted"))
            assert.equals("1", token(line, "irregular"))
            assert.equals("0", token(line, "new"))
            assert.equals("1/" .. GBL.READ_PROBE_LINE_BUDGET, token(line, "detail"))
            local detail = probeLines(DETAIL)
            assert.equals(1, #detail)
            assert.equals("irregular", token(detail[1], "why"))
            assert.equals("3", token(detail[1], "kept"))
            assert.equals("22", token(detail[1], "new"))
        end)

        describe("a move between two tabs (14)", function()
            before_each(function()
                setLog(1, { dep(A, 101, 5) })
                setLog(2, { dep(B, 102, 3) })
                setLog(3, { dep(C, 103, 1) })
                openRead()
                -- A quiet read, so that every log has lined up once: a
                -- move is not judged on the read after a log's first.
                rescan()
            end)

            it("is paired when both logs show it on one rescan", function()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:1,late:0,src:0,dst:0,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is src when the destination log has had its read and does not show it", function()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:1,dst:0,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is dst when the source log has had its read and does not show it", function()
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:1,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is unjudged when the bank closes before the other log has had its read", function()
                -- Moving an item and closing the window inside one rescan
                -- is how a person is likely to try this. The destination
                -- log may show its copy a read later, and there is none.
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:1",
                    token(visitLine(), "moves"))
            end)

            it("is unjudged when the other tab does not answer the read after", function()
                -- The copy waits one read for its partner, and that read
                -- cannot be judged: the destination tab reads 0 (#336).
                -- When it answers a read later its own previous read is
                -- two reads old, so its copy is unjudged too. No lone src.
                local second = MockWoW.guildBank.transactionLogs[2]
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                setLog(2, {})
                rescan()
                setLog(2, { second[1], mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:2",
                    token(visitLine(), "moves"))
            end)

            it("is unjudged when the tab that showed it does not answer the read after", function()
                local first = MockWoW.guildBank.transactionLogs[1]
                setLog(1, { first[1], mv(A, 200, 10, 1, 2) })
                rescan()
                setLog(1, {})
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:2",
                    token(visitLine(), "moves"))
            end)

            it("pairs each copy once, and claims no lone copy while the other log holds one like it", function()
                -- Two like moves in the source log and one in the
                -- destination log. Which of the two the destination's
                -- entry belongs to is not something an entry says, and
                -- across reads that is the difference between a late
                -- partner and none. So the rule is the plain one.
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2), dep(A, 105, 2),
                    mv(A, 200, 10, 1, 2) })
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:1,late:0,src:0,dst:0,other:0,unjudged:1",
                    token(visitLine(), "moves"))
            end)

            it("is other when read from a third log, or with both tabs equal", function()
                setLog(3, { dep(C, 103, 1), mv(A, 200, 10, 1, 2) })
                setLog(1, { dep(A, 101, 5), mv(A, 201, 4, 1, 1) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:2,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is counted on the rescan it arrives, not again on the next", function()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:1,late:0,src:0,dst:0,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is late when the two logs show it one read apart", function()
                -- The destination tab answers a read after the source tab
                -- does, and until then the client gives its previous log.
                -- Both logs list the move: counted src and then dst, that
                -- would read as two moves with no partner.
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:1,src:0,dst:0,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is late whichever log shows it first", function()
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:1,src:0,dst:0,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is src and then unjudged when the two logs show it two reads apart", function()
                -- The source copy waited its read and the destination log
                -- held nothing like it: src. The destination copy then
                -- arrives while the source log holds one like it, which
                -- nothing ties to it: unjudged, and not a second lone copy.
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:1,dst:0,other:0,unjudged:1",
                    token(visitLine(), "moves"))
            end)

            it("does not pair a late copy with a different move", function()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                setLog(2, { dep(B, 102, 3), mv(A, 201, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:1,dst:1,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("pairs a waiting copy before a newer one like it", function()
                -- The same move made twice, the destination tab a read
                -- behind each time. Each copy's partner is the one that
                -- came a read after it, not the one that came with it.
                local move = mv(A, 200, 10, 1, 2)
                setLog(1, { dep(A, 101, 5), move })
                rescan()
                setLog(1, { dep(A, 101, 5), move, move })
                setLog(2, { dep(B, 102, 3), move })
                rescan()
                setLog(2, { dep(B, 102, 3), move, move })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:0,late:2,src:0,dst:0,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("claims no lone copy when the window was closed between the two", function()
                -- The source log shows the move, the window closes inside
                -- that rescan, and five seconds later the destination log
                -- shows it on the open read. Both logs listed it.
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:1",
                    token(visitLine(), "moves"))

                MockWoW.serverTime = MockWoW.serverTime + 5
                reopenBank()
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                openRead()
                rescan()
                closeBank()
                assert.equals(2, #probeLines(VISIT))
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:1",
                    token(visitLine(), "moves"))
            end)
        end)

        describe("a move that cannot be judged (15)", function()
            it("is unjudged on the read after a log's first read", function()
                -- A log's first read may be what the client had kept from
                -- an earlier visit. The read after it then shows everything
                -- since as arrived, moves whose partner has long left the
                -- other log among them.
                setLog(1, { dep(A, 101, 5) })
                setLog(2, { dep(B, 102, 3) })
                openRead()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                rescan()
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:1",
                    token(visitLine(), "moves"))
            end)

            it("cannot tell a log the client kept for two reads from a live one", function()
                -- A known limit, pinned. At a later visit the destination
                -- tab gives the log it had at the visit before, twice
                -- running, while the source log has turned over and lost
                -- its copy of a move made in between. When the tab
                -- answers, the move reads as arrived in a trusted log with
                -- no partner anywhere. One read of a kept log is caught
                -- (the case above). Two cannot be: a log that reads the
                -- same twice is what a quiet live log looks like.
                setLog(1, { dep(A, 101, 5) })
                setLog(2, { dep(B, 102, 3) })
                openRead()
                closeBank()
                MockWoW.serverTime = MockWoW.serverTime + 600
                reopenBank()
                setLog(1, { dep(C, 131, 1) })
                openRead()
                MockWoW.serverTime = MockWoW.serverTime + 3
                rescan()
                MockWoW.serverTime = MockWoW.serverTime + 3
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                MockWoW.serverTime = MockWoW.serverTime + 3
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:1,other:0,unjudged:0",
                    token(visitLine(), "moves"))
            end)

            it("is unjudged on the read after a read that did not line up", function()
                -- Tab 1 reads reordered. The read after it lines up, one
                -- way only, against a read that had not: what arrived
                -- since is measured from a log the probe could not place.
                local reordered = { dep(A, 105, 2), dep(A, 101, 5), dep(C, 106, 1) }
                setLog(1, { dep(A, 101, 5), dep(A, 105, 2), dep(C, 106, 1) })
                setLog(2, { dep(B, 102, 3) })
                openRead()
                rescan()
                setLog(1, reordered)
                rescan()
                setLog(1, { reordered[1], reordered[2], reordered[3], mv(A, 200, 10, 1, 2) })
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("1", token(line, "irregular"))
                assert.equals("2", token(line, "shifted"))
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:2",
                    token(line, "moves"))
            end)

            it("is unjudged when the other tab's log had no previous read", function()
                setLog(1, { dep(A, 101, 5) })
                openRead()
                rescan()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                setLog(2, { mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:1",
                    token(visitLine(), "moves"))
            end)

            it("is unjudged when the other tab's log did not answer", function()
                setLog(1, { dep(A, 101, 5) })
                setLog(2, { dep(B, 102, 3) })
                openRead()
                rescan()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                setLog(2, {})
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:1", token(line, "moves"))
                assert.equals("1", token(line, "unanswered"))
            end)

            it("is unjudged when the other tab's log was last read more than one cycle ago", function()
                setLog(1, { dep(A, 101, 5) })
                setLog(2, { dep(B, 102, 3) })
                openRead()
                rescan()
                local saved = MockWoW.guildBank.transactionLogs[2]
                setLog(2, {})
                rescan()
                setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                setLog(2, { saved[1], mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                -- Both copies are seen and neither can be judged: the two
                -- previous reads are of different ages.
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:2",
                    token(visitLine(), "moves"))
            end)

            it("is unjudged when a log lines up more than one way", function()
                -- Two identical deposits: the new read fits with one of them
                -- kept or with both, so which entries are new is not known.
                -- (Three entries is the longest log seen, so it may be a
                -- full one, and an entry may have left it.)
                setLog(1, { dep(A, 101, 5), dep(A, 101, 5) })
                setLog(2, { dep(B, 102, 3) })
                openRead()
                rescan()
                setLog(1, { dep(A, 101, 5), dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                rescan()
                closeBank()
                assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:2",
                    token(visitLine(), "moves"))
            end)
        end)

        describe("a second bank visit, ten minutes later (16)", function()
            before_each(function()
                setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
                openRead()
                closeBank()
                -- Long enough for a whole log to have turned over.
                MockWoW.serverTime = MockWoW.serverTime + 600
                reopenBank()
            end)

            it("lines its reads up against nothing from the first visit", function()
                -- A previous read that old is no baseline: a whole log can
                -- have turned over since.
                setLog(1, { dep(B, 102, 3), dep(C, 103, 7) })
                openRead()
                MockWoW.serverTime = MockWoW.serverTime + 3
                setLog(1, { dep(B, 102, 3), dep(C, 103, 7), dep(C, 104, 1) })
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("2", token(line, "reads"))
                assert.equals("1", token(line, "logs"))
                assert.equals("1", token(line, "shifted"))
                assert.equals("1", token(line, "new"))
                local detail = probeLines(DETAIL)
                assert.equals(1, #detail)
                assert.equals("rescan", token(detail[1], "on"))
                assert.equals("example", token(detail[1], "why"))
            end)

            it("does not call a log that turned over while the window was closed a gap", function()
                setLog(1, { dep(A, 111, 1), dep(B, 112, 2) })
                openRead()
                closeBank()
                assert.equals(0, #probeLines("Bank log probe"))
            end)

            it("writes a detail line for a gap between two reads seconds apart", function()
                openRead()
                MockWoW.serverTime = MockWoW.serverTime + 3
                setLog(1, { dep(A, 111, 1), dep(B, 112, 2) })
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("1", token(line, "gap"))
                -- new= counts what arrived in shifted logs. A gap's two
                -- entries are not known to be new.
                assert.equals("0", token(line, "new"))
                local detail = probeLines(DETAIL)
                assert.equals(1, #detail)
                assert.equals("gap", token(detail[1], "why"))
                assert.equals("none", token(detail[1], "at"))
            end)

            it("reads a read that shares entries and lines up nowhere, seconds apart, as irregular", function()
                local shuffled = { dep(C, 121, 1), dep(A, 101, 5), dep(C, 122, 1),
                    dep(B, 102, 3), dep(C, 123, 1) }
                setLog(1, shuffled)
                openRead()
                MockWoW.serverTime = MockWoW.serverTime + 3
                setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("1", token(line, "irregular"))
                assert.equals("0", token(line, "gap"))
                local detail = probeLines(DETAIL)
                assert.equals(1, #detail)
                assert.equals("irregular", token(detail[1], "why"))
            end)

            it("does not call a tab that answers late a gap, or unanswered", function()
                -- At bank open the tab has not answered and reads 0 (#336).
                -- Three seconds later it answers with a log that turned
                -- over while the window was closed. That read is the tab's
                -- first of the visit, whichever read it arrives on.
                local turned = { dep(A, 111, 1), dep(B, 112, 2) }
                setLog(1, {})
                openRead()
                MockWoW.serverTime = MockWoW.serverTime + 3
                setLog(1, turned)
                rescan()
                MockWoW.serverTime = MockWoW.serverTime + 3
                setLog(1, { turned[1], turned[2], dep(C, 113, 1) })
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("0", token(line, "unanswered"))
                assert.equals("0", token(line, "gap"))
                assert.equals("1", token(line, "shifted"))
                assert.equals("1", token(line, "logs"))
                assert.equals(1, #probeLines(DETAIL))
            end)
        end)

        it("does not call a log that turned over a shift when one old entry repeats at an end (16)", function()
            -- Ten minutes on, tab 1 holds three new entries, and the last
            -- is like the old first one: the same raider taking the same
            -- flask. Lined up against the old read, that is one entry kept
            -- at the head and a move with no partner. It is not lined up.
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            setLog(2, { dep(B, 105, 2) })
            openRead()
            closeBank()
            MockWoW.serverTime = MockWoW.serverTime + 600
            reopenBank()
            setLog(1, { dep(C, 121, 1), mv(A, 200, 10, 2, 1), dep(A, 101, 5) })
            openRead()
            closeBank()
            assert.equals(0, #probeLines("Bank log probe"))
        end)

        it("claims no lone copy for a move one log listed before the visit's first read (16)", function()
            setLog(1, { dep(A, 101, 5) })
            setLog(2, { dep(B, 102, 3) })
            openRead()
            closeBank()
            MockWoW.serverTime = MockWoW.serverTime + 600
            reopenBank()
            -- The destination tab answers at open with the move already in
            -- its log. The source tab answers a read later.
            setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
            openRead()
            MockWoW.serverTime = MockWoW.serverTime + 3
            setLog(1, { dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
            rescan()
            MockWoW.serverTime = MockWoW.serverTime + 3
            rescan()
            closeBank()
            assert.equals("paired:0,late:0,src:0,dst:0,other:0,unjudged:1",
                token(visitLine(), "moves"))
        end)

        describe("a bank reopened within seconds (16)", function()
            it("is lined up against the last read", function()
                -- What decides is how long ago the log was last read, not
                -- which kind of read this is: nothing turns a whole log
                -- over in five seconds.
                setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
                openRead()
                closeBank()
                MockWoW.serverTime = MockWoW.serverTime + 5
                reopenBank()
                setLog(1, { dep(A, 111, 1), dep(B, 112, 2) })
                openRead()
                closeBank()

                local detail = probeLines(DETAIL)
                assert.equals(1, #detail)
                assert.equals("gap", token(detail[1], "why"))
                assert.equals("open", token(detail[1], "on"))
            end)

            it("stops being that past the limit", function()
                local limit = GBL.READ_PROBE_FRESH_SECONDS
                assert.equals(60, limit)
                setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
                openRead()
                MockWoW.serverTime = MockWoW.serverTime + limit
                setLog(1, { dep(A, 111, 1), dep(B, 112, 2) })
                rescan()
                assert.equals(1, #probeLines(DETAIL), "a read at the limit is still lined up")

                MockWoW.serverTime = MockWoW.serverTime + limit + 1
                setLog(1, { dep(A, 121, 1), dep(B, 122, 2) })
                rescan()
                assert.equals(1, #probeLines(DETAIL), "a read past the limit was lined up")

                -- And it is the baseline for the read after it.
                MockWoW.serverTime = MockWoW.serverTime + 3
                setLog(1, { dep(A, 121, 1), dep(B, 122, 2), dep(C, 123, 1) })
                rescan()
                closeBank()
                local line = visitLine()
                assert.equals("1", token(line, "gap"))
                assert.equals("1", token(line, "shifted"))
                assert.equals("2", token(line, "logs"))
            end)
        end)

        it("drops the previous reads on a guild change (17)", function()
            setLog(1, { dep(A, 101, 5) })
            openRead()
            rescan()

            MockWoW.guild.name = "Other Guild"
            setLog(1, { dep(B, 102, 3) })
            openRead()
            setLog(1, { dep(B, 102, 3), dep(C, 103, 7) })
            rescan()
            closeBank()

            local line = visitLine()
            -- The other guild's first read compared nothing, so it is not
            -- a gap against the first guild's log, and the visit counts
            -- only the reads made for the guild it ends in.
            assert.equals("2", token(line, "reads"))
            assert.equals("1", token(line, "logs"))
            assert.equals("0", token(line, "gap"))
            assert.equals("1", token(line, "shifted"))
        end)
    end)

    --------------------------------------------------------------------
    -- Lines and budget
    --------------------------------------------------------------------

    describe("its lines", function()
        it("writes every token of the visit line and of a detail line, in order (18)", function()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            openRead()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3), dep(C, 103, 7) })
            rescan()
            closeBank()

            assert.equals("Bank log probe log: on=rescan log=T1 kind=shifted at=tail"
                .. " n=3 prev=2 kept=2 new=1 gone=0 why=example was=AB now=ABC",
                probeLines(DETAIL)[1])
            assert.equals("Bank log probe: on=close reads=2 logs=1 same=0 shifted=1 gap=0"
                .. " irregular=0 unanswered=0 at=tail:1,head:0,either:0 new=1"
                .. " moves=paired:0,late:0,src:0,dst:0,other:0,unjudged:0 detail=0/"
                .. GBL.READ_PROBE_LINE_BUDGET,
                visitLine())
            assert.equals("INFO", levelOf(DETAIL))
            assert.equals("INFO", levelOf(VISIT))
            -- Oldest first: the open read, the rescan's own line, then the
            -- probe's detail for that rescan, then the visit at close.
            local all = probeLines("Bank log ")
            assert.equals(4, #all)
            assert.is_true(has(all[1], READ) and has(all[1], "on=open"), all[1])
            assert.is_true(has(all[2], READ) and has(all[2], "on=rescan"), all[2])
            assert.is_true(has(all[3], DETAIL), all[3])
            assert.is_true(has(all[4], VISIT), all[4])
        end)

        it("counts every kind into logs, and every shifted log into at (18)", function()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            setLog(2, { dep(B, 104, 1) })
            setLog(3, { dep(C, 105, 2), dep(C, 106, 2), dep(C, 107, 2) })
            openRead()
            -- Tab 1 gains an entry at the head, tab 2 reads the same, and
            -- tab 3 reads its first two entries swapped, so that neither
            -- end lines up.
            setLog(1, { dep(C, 103, 7), dep(A, 101, 5), dep(B, 102, 3) })
            setLog(3, { dep(C, 106, 2), dep(C, 105, 2), dep(C, 107, 2) })
            rescan()
            closeBank()

            local line = visitLine()
            assert.equals("3", token(line, "logs"))
            assert.equals("1", token(line, "same"))
            assert.equals("1", token(line, "shifted"))
            assert.equals("1", token(line, "irregular"))
            assert.equals("tail:0,head:1,either:0", token(line, "at"))
        end)

        describe("a reorder that one repeated entry would hide (18)", function()
            local was, now

            before_each(function()
                -- Two middle entries swapped, nothing arrived, and the same
                -- withdrawal at both ends: each end lines up by one entry.
                local a = dep(A, 101, 5)
                local b, c, d = dep(B, 102, 3), dep(C, 103, 7), dep(B, 104, 1)
                was = { a, b, c, d, a }
                now = { a, c, b, d, a }
            end)

            it("is irregular in a log shorter than another this session has shown", function()
                -- Entries leave a log only when it is full, and tab 1 shows
                -- that a log holds more than five.
                local six = {}
                for i = 1, 6 do six[i] = dep(C, 700 + i, 1) end
                setLog(1, six)
                setLog(2, was)
                openRead()
                setLog(2, now)
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("1", token(line, "irregular"))
                assert.equals("0", token(line, "shifted"))
                assert.equals("0", token(line, "new"))
                local detail = probeLines(DETAIL)
                assert.equals(1, #detail)
                assert.equals("irregular", token(detail[1], "why"))
                assert.equals("T2", token(detail[1], "log"))
                assert.equals("none", token(detail[1], "at"))
                assert.equals("1", token(detail[1], "kept"))
                assert.equals("ABCDA", token(detail[1], "was"))
                assert.equals("ACBDA", token(detail[1], "now"))
            end)

            it("cannot tell that reorder from a shift in the longest log seen", function()
                -- The limit: five entries may be all a log holds, and then
                -- this is four arrivals pushing four out.
                setLog(2, was)
                openRead()
                setLog(2, now)
                rescan()
                closeBank()
                assert.equals("1", token(visitLine(), "shifted"))
            end)

            it("holds the money log to the longest money log, not to a tab's", function()
                -- Two kinds of log, and nothing says they hold the same.
                local six = {}
                for i = 1, 6 do six[i] = dep(C, 700 + i, 1) end
                setLog(1, six)
                local m1 = Helpers.makeMoneyTransaction("deposit", A, 100, 0)
                local m2 = Helpers.makeMoneyTransaction("repair", B, 200, 0)
                local m3 = Helpers.makeMoneyTransaction("deposit", C, 300, 0)
                Helpers.addMoneyTransactions({ m1, m2, m3 })
                openRead()
                -- One left the head and one arrived at the tail of a
                -- three-entry money log, the longest money log seen.
                Helpers.addMoneyTransactions({ m2, m3,
                    Helpers.makeMoneyTransaction("deposit", A, 400, 0) })
                rescan()
                closeBank()

                local line = visitLine()
                assert.equals("1", token(line, "shifted"))
                assert.equals("0", token(line, "irregular"))
            end)
        end)

        it("gives equal entries equal letters, and no name (19)", function()
            setLog(1, { dep(A, 101, 5), dep(A, 101, 5), dep(B, 102, 3) })
            openRead()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3), dep(C, 103, 7) })
            rescan()
            closeBank()

            local detail = probeLines(DETAIL)[1]
            assert.equals("AAB", token(detail, "was"))
            assert.equals("ABC", token(detail, "now"))
            for _, entry in ipairs(GBL:GetLog("ledger")) do
                local line = entry.message
                if has(line, "Bank log probe") then
                    assert.is_false(has(line, "Raider"), line)
                    assert.is_false(has(line, "Item1"), line)
                    assert.is_false(has(line, "|"), line)
                    for i = 1, #line do
                        local byte = line:byte(i)
                        assert.is_true(byte >= 32 and byte < 127, line)
                    end
                end
            end
        end)

        it("matches entries on type, player, what the link names, count and tabs, and on nothing else (19)", function()
            --- The base deposit with some fields changed.
            local function like(changes)
                local entry = dep(A, 101, 5)
                for field, value in pairs(changes) do entry[field] = value end
                return entry
            end
            --- A caged battle pet's link: no item id, a species id instead.
            local function pet(species, name)
                return "|cff0070dd|Hbattlepet:" .. species
                    .. ":1:3:158:10:12:0000000000000000|h[" .. name .. "]|h|r"
            end
            -- Ten entries, each one field away from the first. The last two
            -- are two different pets: a link with no item id is matched on
            -- its own kind and id, or every pet would be one entry.
            local log = {
                dep(A, 101, 5),
                like({ count = 6 }),
                like({ name = B }),
                like({ type = "withdraw" }),
                like({ itemLink = item(102) }),
                mv(A, 101, 5, 1, 2),
                mv(A, 101, 5, 1, 3),
                mv(A, 101, 5, 3, 2),
                like({ itemLink = pet(868, "Pandaren Water Spirit") }),
                like({ itemLink = pet(1167, "Emerald Proto-Whelp") }),
            }
            setLog(1, log)
            openRead()
            -- Two more that are the first entry again: one whose link text
            -- differs (the item's name and quality) and one that is older.
            log[#log + 1] = like({ itemLink = Helpers.makeItemLink(101, "Renamed", 4) })
            log[#log + 1] = like({ hour = 5 })
            setLog(1, log)
            rescan()

            local detail = probeLines(DETAIL)[1]
            assert.equals("ABCDEFGHIJ", token(detail, "was"))
            assert.equals("ABCDEFGHIJAA", token(detail, "now"))
        end)

        it("matches a pet on its species and not on its name (19)", function()
            local function pet(species, name)
                return "|cff0070dd|Hbattlepet:" .. species
                    .. ":1:3:158:10:12:0000000000000000|h[" .. name .. "]|h|r"
            end
            local first = dep(A, 101, 1)
            first.itemLink = pet(868, "Pandaren Water Spirit")
            local again = dep(A, 101, 1)
            again.itemLink = pet(868, "Renamed Spirit")
            setLog(1, { first, dep(B, 102, 3) })
            openRead()
            setLog(1, { first, dep(B, 102, 3), again })
            rescan()

            local detail = probeLines(DETAIL)[1]
            assert.equals("AB", token(detail, "was"))
            assert.equals("ABA", token(detail, "now"))
        end)

        it("writes a 53rd distinct entry as a question mark (19)", function()
            local first, second = {}, {}
            for i = 1, 30 do
                first[i] = dep(A, 1000 + i, 1)
                second[i] = dep(A, 2000 + i, 1)
            end
            setLog(1, first)
            openRead()
            setLog(1, second)
            rescan()

            local detail = probeLines(DETAIL)[1]
            assert.equals("gap", token(detail, "why"))
            assert.equals("ABCDEFGHIJKLMNOPQRSTUVWXYZabcd", token(detail, "was"))
            assert.equals("efghijklmnopqrstuvwxyz????????", token(detail, "now"))
        end)

        it("writes three examples and not a fourth (20)", function()
            local log = { dep(A, 101, 5) }
            setLog(1, log)
            openRead()
            for i = 1, 4 do
                log[#log + 1] = dep(B, 300 + i, 1)
                setLog(1, log)
                rescan()
            end
            closeBank()

            local detail = probeLines(DETAIL)
            assert.equals(3, #detail)
            for _, line in ipairs(detail) do
                assert.equals("example", token(line, "why"))
            end
            local line = visitLine()
            assert.equals("4", token(line, "shifted"))
            -- The examples are not charged to the budget.
            assert.equals("0/" .. GBL.READ_PROBE_LINE_BUDGET, token(line, "detail"))
        end)

        describe("the detail budget", function()
            local straight, swapped, isSwapped

            --- Open the bank on a one-entry tab 1 and a four-entry tab 2.
            -- Returns tab 1's log, to grow.
            local function open()
                local log = { dep(A, 101, 5) }
                setLog(1, log)
                setLog(2, straight)
                isSwapped = false
                openRead()
                return log
            end

            --- `n` rescans that each read tab 2 reordered against the read
            -- before it. Each is an irregular log.
            local function reorder(n)
                for _ = 1, n do
                    isSwapped = not isSwapped
                    setLog(2, isSwapped and swapped or straight)
                    rescan()
                end
            end

            --- One more entry in tab 1, read on a rescan: a shifted log.
            local function grow(log)
                log[#log + 1] = dep(B, 300 + #log, 1)
                setLog(1, log)
                rescan()
            end

            before_each(function()
                straight = { dep(C, 401, 1), dep(C, 402, 1), dep(C, 403, 1), dep(C, 404, 1) }
                swapped = { straight[2], straight[1], straight[3], straight[4] }
            end)

            it("is twelve lines", function()
                assert.equals(12, GBL.READ_PROBE_LINE_BUDGET)
            end)

            it("follows the last line it allows with the notice (21)", function()
                local budget = GBL.READ_PROBE_LINE_BUDGET
                open()
                reorder(budget)

                assert.equals(budget, #probeLines(DETAIL))
                local notice = probeLines(BUDGET)
                assert.equals(1, #notice)
                assert.equals("Bank log probe budget: " .. budget .. " irregular and gap lines"
                    .. " spent, later ones are counted on the visit line only", notice[1])
                assert.equals("INFO", levelOf(BUDGET))
                -- Newest first: the notice directly follows the last detail line.
                local log = GBL:GetLog("ledger")
                assert.is_true(has(log[1].message, BUDGET), log[1].message)
                assert.is_true(has(log[2].message, DETAIL), log[2].message)
            end)

            it("writes nothing more once spent, and still counts on the visit line (21)", function()
                local budget = GBL.READ_PROBE_LINE_BUDGET
                open()
                reorder(budget + 2)
                closeBank()

                assert.equals(budget, #probeLines(DETAIL))
                assert.equals(1, #probeLines(BUDGET))
                local line = visitLine()
                assert.equals(tostring(budget + 2), token(line, "irregular"))
                assert.equals(budget .. "/" .. budget, token(line, "detail"))
            end)

            it("writes no notice while lines are left (21)", function()
                open()
                reorder(GBL.READ_PROBE_LINE_BUDGET - 1)
                assert.equals(0, #probeLines(BUDGET))
            end)

            it("does not charge the examples to it (20)", function()
                -- The examples are the check of the probe against raw
                -- sequences, so reorders that spend the budget first must
                -- not cost them.
                local budget = GBL.READ_PROBE_LINE_BUDGET
                local log = open()
                reorder(budget + 1)
                for _ = 1, 4 do grow(log) end
                closeBank()

                local detail = probeLines(DETAIL)
                assert.equals(budget + 3, #detail)
                for i = budget + 1, budget + 3 do
                    assert.equals("example", token(detail[i], "why"))
                end
                assert.equals(budget .. "/" .. budget, token(visitLine(), "detail"))
            end)

            it("starts again when the capture is cleared, examples included (22)", function()
                local budget = GBL.READ_PROBE_LINE_BUDGET
                local log = open()
                for _ = 1, 4 do grow(log) end
                -- One reorder past the budget, which wrote no line.
                reorder(budget + 1)
                assert.equals(budget + 3, #probeLines(DETAIL))

                GBL:ClearAuditCapture()
                reorder(1)
                grow(log)

                local detail = probeLines(DETAIL)
                assert.equals(budget + 5, #detail)
                assert.equals("irregular", token(detail[budget + 4], "why"))
                assert.equals("example", token(detail[budget + 5], "why"))
                assert.equals(1, #probeLines(BUDGET))
            end)

            it("does not start again when the ledger log is cleared (22)", function()
                local budget = GBL.READ_PROBE_LINE_BUDGET
                local log = open()
                for _ = 1, 3 do grow(log) end
                reorder(budget)
                GBL:ClearLog("ledger")

                reorder(1)
                grow(log)
                closeBank()

                -- Neither a detail line nor the notice again: the visit
                -- line is what says the budget is spent.
                assert.equals(0, #probeLines(DETAIL))
                assert.equals(0, #probeLines(BUDGET))
                local line = visitLine()
                assert.equals(budget .. "/" .. budget, token(line, "detail"))
                assert.equals(tostring(budget + 1), token(line, "irregular"))
                assert.equals("4", token(line, "shifted"))
            end)
        end)
    end)

    --------------------------------------------------------------------
    -- Isolation
    --------------------------------------------------------------------

    describe("kept apart from the read", function()
        it("leaves the read as it was when the probe raises, and warns once (23)", function()
            local align = GBL._AlignLogReads
            GBL._AlignLogReads = function() error("probe explosion") end

            local log = { dep(A, 101, 5) }
            setLog(1, log)
            assert.equals(1, openRead())
            -- Rescan 1 lines up and raises. Rescan 2 is a first read again,
            -- since what the probe held went with the raise. Rescan 3
            -- lines up and raises a second time.
            for i = 1, 3 do
                log[#log + 1] = dep(B, 600 + i, 1)
                setLog(1, log)
                assert.equals(1, rescan())
            end

            assert.equals(4, #GBL:GetGuildData().transactions)
            local reads = probeLines(READ)
            assert.equals(4, #reads)
            assert.is_true(has(reads[4], "new=1"), reads[4])
            local errors = probeLines(ERR)
            assert.equals(1, #errors, "the second raise warned again")
            assert.is_true(has(errors[1], "probe explosion"), errors[1])
            assert.equals("WARN", levelOf(ERR))

            -- With the fault gone the next read is a first read, and the
            -- one after it is compared with that.
            GBL._AlignLogReads = align
            rescan()
            log[#log + 1] = dep(C, 104, 1)
            setLog(1, log)
            rescan()
            closeBank()
            local line = visitLine()
            assert.equals("2", token(line, "reads"))
            assert.equals("1", token(line, "logs"))
            assert.equals("1", token(line, "shifted"))
        end)

        it("leaves the read chain whole when the probe's entry point itself raises (23)", function()
            local calls = 0
            GBL._ReadProbeOnRead = function()
                calls = calls + 1
                error("hook explosion")
            end

            setLog(1, { dep(A, 101, 5) })
            assert.equals(1, openRead())
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            assert.equals(1, rescan())
            assert.equals(2, calls, "the reads never reached the probe's entry point")
            assert.equals(2, #GBL:GetGuildData().transactions)
            assert.equals(2, #probeLines(READ))
            for _, entry in ipairs(GBL:GetLog("ledger")) do
                assert.are_not.equal("ERROR", entry.level, entry.message)
            end
        end)

        it("leaves the rest of the bank close done when the close hook raises (24)", function()
            local calls = 0
            GBL._ReadProbeOnBankClosed = function()
                calls = calls + 1
                error("close explosion")
            end
            MockAce.sentMessages = {}

            assert.has_no.errors(function() GBL:OnBankClosed() end)

            assert.equals(1, calls, "the bank close never reached the probe's hook")
            assert.is_false(GBL.bankOpen)
            local sent = false
            for _, m in ipairs(MockAce.sentMessages) do
                if m.message == "GBL_BANK_CLOSED" then sent = true end
            end
            assert.is_true(sent, "the close message was not sent")
        end)

        it("keeps nothing and writes nothing when switched off (25)", function()
            GBL.READ_PROBE_ENABLED = false

            setLog(1, { dep(A, 101, 5) })
            openRead()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3) })
            rescan()
            closeBank()

            assert.equals(0, #probeLines("Bank log probe"))
            assert.is_nil(GBL._readProbe)
            local _, detail = GBL:ReadTabTransactions(1, GBL:GetGuildData())
            assert.is_nil(detail.entries)

            -- The switch is what kept it quiet. Switched on, the read
            -- hands its entries over, and the first read after it is a
            -- first read, since nothing was kept while it was off.
            GBL.READ_PROBE_ENABLED = true
            _, detail = GBL:ReadTabTransactions(1, GBL:GetGuildData())
            assert.equals(2, #detail.entries)
            reopenBank()
            openRead()
            setLog(1, { dep(A, 101, 5), dep(B, 102, 3), dep(C, 103, 7) })
            rescan()
            closeBank()
            local line = visitLine()
            assert.equals("2", token(line, "reads"))
            assert.equals("1", token(line, "logs"))
            assert.equals("1", token(line, "shifted"))
        end)

        describe("on against off", function()
            --- Run one scripted visit on a fresh addon and return what it
            -- stored, what the read logged and what it asked the client.
            local function run(enabled)
                build()
                local calls = 0
                for _, name in ipairs({ "GetGuildBankTransaction", "GetNumGuildBankTransactions",
                    "GetGuildBankMoneyTransaction", "GetNumGuildBankMoneyTransactions",
                    "QueryGuildBankLog" }) do
                    local real = _G[name]
                    _G[name] = function(...)
                        calls = calls + 1
                        return real(...)
                    end
                end
                GBL.READ_PROBE_ENABLED = enabled

                setLog(1, { dep(A, 101, 5), dep(A, 101, 5) })
                setLog(2, { dep(B, 102, 3) })
                Helpers.addMoneyTransactions({
                    Helpers.makeMoneyTransaction("deposit", A, 10000, 0),
                })
                openRead()
                setLog(1, { dep(A, 101, 5), dep(A, 101, 5), mv(A, 200, 10, 1, 2) })
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2) })
                Helpers.addMoneyTransactions({
                    Helpers.makeMoneyTransaction("deposit", A, 10000, 0),
                    Helpers.makeMoneyTransaction("repair", B, 500, 0),
                })
                rescan()
                setLog(2, { dep(B, 102, 3), mv(A, 200, 10, 1, 2), dep(C, 103, 7) })
                rescan()
                closeBank()

                local guildData = GBL:GetGuildData()
                local ids, keys = {}, {}
                for _, record in ipairs(guildData.transactions) do ids[#ids + 1] = record.id end
                for _, record in ipairs(guildData.moneyTransactions) do ids[#ids + 1] = record.id end
                table.sort(ids)
                for key in pairs(guildData) do keys[#keys + 1] = tostring(key) end
                table.sort(keys)
                return {
                    ids = ids,
                    eventCounts = guildData.eventCounts,
                    reads = probeLines(READ),
                    calls = calls,
                    keys = keys,
                    probe = #probeLines("Bank log probe"),
                }
            end

            it("stores the same records and counts, and writes the same read lines (26)", function()
                local on = run(true)
                local off = run(false)

                assert.is_true(#on.ids >= 6, "the script stored " .. #on.ids .. " records")
                assert.is_true(on.probe > 0, "the probe wrote nothing with it on")
                assert.equals(0, off.probe)
                assert.same(off.ids, on.ids)
                assert.same(off.eventCounts, on.eventCounts)
                assert.same(off.reads, on.reads)
            end)

            it("asks the client for nothing more, and puts no key on the guild (27)", function()
                local on = run(true)
                local off = run(false)

                assert.is_true(on.probe > 0, "the probe wrote nothing with it on")
                assert.is_true(off.calls > 0)
                assert.equals(off.calls, on.calls)
                assert.same(off.keys, on.keys)
            end)
        end)
    end)
end)
