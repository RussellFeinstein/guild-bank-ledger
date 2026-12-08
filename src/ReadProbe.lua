------------------------------------------------------------------------
-- GuildBankLedger: ReadProbe.lua
-- TEMPORARY (step 2 of #366). What the bank's own log does between two
-- reads. It stores nothing and changes nothing the read keeps.
--
-- Two readings, and nothing else:
--   1. Does a tab's log keep its order between two reads, and which end
--      is newest? (#366's open question: can a read be lined up against
--      the previous one?)
--   2. Does a move between two tabs show in both tabs' logs in the same
--      read? (#372)
--
-- The two read loops in src/Ledger.lua hand over the entries they already
-- fetch, so the probe makes no bank log call of its own. After each read
-- every log is lined up against its previous read of this session, entry
-- by entry, on type, player, item id, count and tabs. Never on link text,
-- which can change when the client loads the item, and never on age.
--
-- Three lines on the ledger channel, key=value tokens, no names:
--
--   Bank log probe: on=close reads= logs= same= shifted= gap= irregular=
--       unanswered= at=tail:N,head:N,either:N new=
--       moves=paired:N,src:N,dst:N,other:N,unjudged:N detail=N/BUDGET
--     One per bank visit, written when the window closes, only when a log
--     did something other than read the same. A person closing the window
--     writes it, so it is not budgeted. The five kinds add up to logs, and
--     at= adds up to shifted. new= counts what arrived in shifted logs
--     only: the entries of a gap or an irregular read are not known to be
--     new.
--
--   Bank log probe log: on= log= kind= at= n= prev= kept= new= gone= why=
--       was= now=
--     A detail line: the two reads as one letter per entry, equal entries
--     equal letters. Written for the first three shifted logs (why=example,
--     the check of this probe against raw sequences), for each irregular,
--     and for a gap on a rescan. On a gap or irregular line kept=, new= and
--     gone= are what the best shift would give, so read the letters.
--
--   Bank log probe budget: N detail lines spent, ...
--     Detail lines repeat with nobody acting, when another member's
--     activity moves a log while the window sits open, so they are held to
--     READ_PROBE_LINE_BUDGET. The budget protects one login's 300-line
--     ledger capture and starts again with the capture: at a login, or
--     when the capture is cleared (src/AuditCapture.lua). Clearing the
--     ledger log does not restart it; the visit line's detail= says where
--     it stands.
--
-- Kinds: same (identical), shifted (one read is the other moved along),
-- gap (nothing in common), irregular (the reads share more entries, in
-- order, than any shift explains). An open read that lines up nowhere is
-- a gap whatever it shares: a whole log can turn over while the window is
-- closed.
--
-- A move is judged only where both tabs' logs can be trusted: both lined
-- up this read against the read just before, and each lines up one way
-- only. Otherwise it is unjudged. That keeps a tab that answers late
-- (#336), a stale previous read or a run of identical entries from
-- reading as a move with no partner. paired counts pairs; src, dst, other
-- and unjudged count log entries.
--
-- RETIRE with the PR that ships #366's rule: delete this file, its entries
-- in the .toc, spec/helpers.lua and .github/labeler.yml, its spec, and the
-- guarded calls in src/Ledger.lua (two loops, two finishers),
-- src/Core.lua (OnBankClosed) and src/AuditCapture.lua (ClearAuditCapture).
------------------------------------------------------------------------

local ADDON_NAME = "GuildBankLedger"
local GBL = LibStub("AceAddon-3.0"):GetAddon(ADDON_NAME)

--- The switch. Off, the read loops collect nothing and no line is written.
GBL.READ_PROBE_ENABLED = true

--- Detail lines per budget period, examples included. One login's ledger
--- capture holds 300 lines: the heaviest saved session used 148 and the
--- count cleanup may spend 120 after receives, which leaves 32 for this
--- notice, these lines and the visit lines.
GBL.READ_PROBE_LINE_BUDGET = 12

--- How many shifted logs are written out as examples per budget period.
GBL.READ_PROBE_EXAMPLES = 3

local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
local SEP = "\1"

------------------------------------------------------------------------
-- The alignment
------------------------------------------------------------------------

--- Every overlap length at which two reads agree at one end.
-- Tail: new entries arrive at the tail and old ones leave the head, so
-- the last L of the old read are the first L of the new one. Head is the
-- mirror.
local function fitsAt(old, new, tail)
    local nOld, nNew = #old, #new
    local found = {}
    for len = 1, math.min(nOld, nNew) do
        local agree = true
        for i = 1, len do
            local a, b
            if tail then
                a, b = old[nOld - len + i], new[i]
            else
                a, b = old[i], new[nNew - len + i]
            end
            if a ~= b then
                agree = false
                break
            end
        end
        if agree then found[#found + 1] = len end
    end
    return found
end

--- Length of the longest common subsequence of two reads.
local function sharedInOrder(old, new)
    local prev = {}
    for j = 0, #new do prev[j] = 0 end
    for i = 1, #old do
        local row = { [0] = 0 }
        for j = 1, #new do
            if old[i] == new[j] then
                row[j] = prev[j - 1] + 1
            elseif prev[j] >= row[j - 1] then
                row[j] = prev[j]
            else
                row[j] = row[j - 1]
            end
        end
        prev = row
    end
    return prev[#new]
end

--- Line one read of a log up against the previous one. Pure.
-- @param old table Array of entry keys, the previous read
-- @param new table Array of entry keys, this read
-- @return table { kind, at, side, kept, new, gone, fits }: kind is same,
--   shifted, gap or irregular; at is the end new entries arrived at (tail,
--   head, either, or nil when no end applies); side is the end the chosen
--   overlap was found at; fits is how many ways the reads line up
function GBL:_AlignLogReads(old, new)
    local nOld, nNew = #old, #new
    local tailFits = fitsAt(old, new, true)
    local headFits = fitsAt(old, new, false)
    local kTail = tailFits[#tailFits] or 0
    local kHead = headFits[#headFits] or 0

    if nOld == nNew and kTail == nOld then
        -- Identical. The unshifted reading is found from both ends: once.
        local fits = #tailFits + #headFits
        if nOld > 0 then fits = fits - 1 end
        return { kind = "same", kept = nOld, new = 0, gone = 0, fits = fits }
    end

    local side = (kHead > kTail) and "head" or "tail"
    local kept = math.max(kTail, kHead)
    local at
    if #tailFits > 0 and #headFits > 0 then
        at = "either"
    elseif #tailFits > 0 then
        at = "tail"
    elseif #headFits > 0 then
        at = "head"
    end

    local kind
    if sharedInOrder(old, new) > kept then
        kind = "irregular"
    elseif kept == 0 then
        kind = "gap"
    else
        kind = "shifted"
    end
    return {
        kind = kind, at = at, side = side,
        kept = kept, new = nNew - kept, gone = nOld - kept,
        fits = #tailFits + #headFits,
    }
end

------------------------------------------------------------------------
-- Lines and budget
------------------------------------------------------------------------

--- The capture was cleared: the budget protects it, so it starts again,
--- examples included.
function GBL:ResetReadProbeBudget()
    self._readProbeDetail = nil
    self._readProbeExamples = nil
    self._readProbeBudgetSaid = nil
end

local function budgetNotice(self)
    if self._readProbeBudgetSaid then return end
    self._readProbeBudgetSaid = true
    self:LedgerInfo("Bank log probe budget: %d detail lines spent,"
        .. " later reads are counted on the visit line only", self.READ_PROBE_LINE_BUDGET)
end

--- The two reads as letters, one per entry, equal entries equal letters.
-- A 53rd distinct entry is "?".
local function asLetters(old, new)
    local letterOf, used = {}, 0
    local function spell(keys)
        local out = {}
        for i, key in ipairs(keys) do
            local letter = letterOf[key]
            if not letter then
                used = used + 1
                letter = (used <= #LETTERS) and LETTERS:sub(used, used) or "?"
                letterOf[key] = letter
            end
            out[i] = letter
        end
        return table.concat(out)
    end
    local was = spell(old)
    return was, spell(new)
end

--- Write one detail line if the budget allows, and say so when it is the
-- line that spends it.
-- @return boolean true when the line was written
local function writeDetail(self, on, logKey, r, why, old, new)
    local used = self._readProbeDetail or 0
    if used >= self.READ_PROBE_LINE_BUDGET then
        budgetNotice(self)
        return false
    end
    local was, now = asLetters(old, new)
    self:LedgerInfo("Bank log probe log: on=%s log=%s kind=%s at=%s n=%d prev=%d"
        .. " kept=%d new=%d gone=%d why=%s was=%s now=%s",
        on, logKey, r.kind, r.at or "none", #new, #old, r.kept, r.new, r.gone, why, was, now)
    used = used + 1
    self._readProbeDetail = used
    if used >= self.READ_PROBE_LINE_BUDGET then budgetNotice(self) end
    return true
end

------------------------------------------------------------------------
-- One read
------------------------------------------------------------------------

local function newVisit()
    return {
        reads = 0, logs = 0, same = 0, shifted = 0, gap = 0, irregular = 0,
        unanswered = 0, tail = 0, head = 0, either = 0, new = 0,
        paired = 0, src = 0, dst = 0, other = 0, unjudged = 0,
    }
end

--- What an entry is matched on: type, player, item id, count and tabs.
local function entryKey(self, entry)
    return table.concat({
        tostring(entry.type), tostring(entry.name),
        tostring(self:ExtractItemID(entry.link)), tostring(entry.count),
        tostring(entry.tab1), tostring(entry.tab2),
    }, SEP)
end

local function onRead(self, on, guildData, summary)
    local st = self._readProbe
    if not (st and st.guildData == guildData) then
        st = { guildData = guildData, cycle = 0, logs = {} }
        self._readProbe = st
    end
    st.cycle = st.cycle + 1
    local cycle = st.cycle
    local visit = st.visit
    if not visit then
        visit = newVisit()
        st.visit = visit
    end
    visit.reads = visit.reads + 1

    -- Per tab: whether its log can be trusted this read, and the moves
    -- that arrived in it.
    local clean, arrived = {}, {}

    for _, d in ipairs(summary.tabs or {}) do
        local entries = d.entries
        if entries then
            local keys = {}
            for i, entry in ipairs(entries) do keys[i] = entryKey(self, entry) end
            local prev = st.logs[d.key]

            if #keys == 0 then
                -- A read that holds nothing is never kept. After a read
                -- that held entries it is a tab that has not answered
                -- (#336), and the previous read stands.
                if prev then
                    visit.logs = visit.logs + 1
                    visit.unanswered = visit.unanswered + 1
                end
            else
                if prev then
                    local r = self:_AlignLogReads(prev.keys, keys)
                    if on == "open" and r.kind == "irregular" and r.kept == 0 then
                        r.kind = "gap"
                    end
                    visit.logs = visit.logs + 1
                    visit[r.kind] = visit[r.kind] + 1

                    local lined = (r.kind == "same" or r.kind == "shifted")
                    local tab = tonumber(d.key:match("^T(%d+)$"))
                    if tab and lined then
                        clean[tab] = (prev.cycle == cycle - 1 and r.fits == 1)
                        local first, last = 1, 0
                        if r.kind == "shifted" then
                            if r.side == "tail" then
                                first, last = r.kept + 1, #keys
                            else
                                first, last = 1, #keys - r.kept
                            end
                        end
                        for i = first, last do
                            if entries[i].type == "move" then
                                arrived[#arrived + 1] =
                                    { tab = tab, entry = entries[i], key = keys[i] }
                            end
                        end
                    end

                    if r.kind == "shifted" then
                        visit.new = visit.new + r.new
                        visit[r.at] = visit[r.at] + 1
                        if (self._readProbeExamples or 0) < self.READ_PROBE_EXAMPLES
                            and writeDetail(self, on, d.key, r, "example", prev.keys, keys) then
                            self._readProbeExamples = (self._readProbeExamples or 0) + 1
                        end
                    elseif r.kind == "irregular" or (r.kind == "gap" and on == "rescan") then
                        writeDetail(self, on, d.key, r, r.kind, prev.keys, keys)
                    end
                end
                st.logs[d.key] = { keys = keys, cycle = cycle }
            end
        end
    end

    -- Moves between two tabs, by the log each copy was read from.
    local srcCount, dstCount, order = {}, {}, {}
    for _, move in ipairs(arrived) do
        local from, to = move.entry.tab1, move.entry.tab2
        if type(from) ~= "number" or type(to) ~= "number" or from == to
            or (move.tab ~= from and move.tab ~= to) then
            visit.other = visit.other + 1
        elseif not (clean[from] and clean[to]) then
            visit.unjudged = visit.unjudged + 1
        else
            if not srcCount[move.key] then
                srcCount[move.key], dstCount[move.key] = 0, 0
                order[#order + 1] = move.key
            end
            if move.tab == from then
                srcCount[move.key] = srcCount[move.key] + 1
            else
                dstCount[move.key] = dstCount[move.key] + 1
            end
        end
    end
    for _, key in ipairs(order) do
        local matched = math.min(srcCount[key], dstCount[key])
        visit.paired = visit.paired + matched
        visit.src = visit.src + srcCount[key] - matched
        visit.dst = visit.dst + dstCount[key] - matched
    end
end

local function onBankClosed(self)
    local st = self._readProbe
    local visit = st and st.visit
    if not visit then return end
    st.visit = nil
    if visit.shifted + visit.gap + visit.irregular + visit.unanswered == 0 then return end
    self:LedgerInfo("Bank log probe: on=close reads=%d logs=%d same=%d shifted=%d gap=%d"
        .. " irregular=%d unanswered=%d at=tail:%d,head:%d,either:%d new=%d"
        .. " moves=paired:%d,src:%d,dst:%d,other:%d,unjudged:%d detail=%d/%d",
        visit.reads, visit.logs, visit.same, visit.shifted, visit.gap,
        visit.irregular, visit.unanswered, visit.tail, visit.head, visit.either, visit.new,
        visit.paired, visit.src, visit.dst, visit.other, visit.unjudged,
        self._readProbeDetail or 0, self.READ_PROBE_LINE_BUDGET)
end

------------------------------------------------------------------------
-- Entry points (each caller guards on existence and calls under pcall)
------------------------------------------------------------------------

--- A raise inside the probe: drop what it held, so the next read starts
--- clean, and say so once a login.
local function failed(self, err)
    self._readProbe = nil
    if self._readProbeWarned then return end
    self._readProbeWarned = true
    -- A pipe would read as an escape in chat, and the line stays ASCII.
    local text = tostring(err):gsub("|", "/"):gsub("[^%w%p ]", "?")
    pcall(self.LedgerWarn, self, "Bank log probe error: %s", text)
end

--- Called by the two read finishers after the read's own line.
-- @param on string "open" or "rescan"
-- @param guildData table The guild the read was for
-- @param summary table The second return of ReadAllTransactions
function GBL:_ReadProbeOnRead(on, guildData, summary)
    if not (self.READ_PROBE_ENABLED and guildData and summary) then return end
    local ok, err = pcall(onRead, self, on, guildData, summary)
    if not ok then failed(self, err) end
end

--- Called by OnBankClosed: the visit's line.
function GBL:_ReadProbeOnBankClosed()
    if not self.READ_PROBE_ENABLED then return end
    local ok, err = pcall(onBankClosed, self)
    if not ok then failed(self, err) end
end
