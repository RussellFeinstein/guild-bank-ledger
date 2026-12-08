------------------------------------------------------------------------
-- GuildBankLedger: ReadProbe.lua
-- TEMPORARY (step 2 of #366). What the bank's own log does between two
-- reads. It stores nothing and changes nothing the read keeps.
--
-- Two readings, and nothing else:
--   1. Does a tab's log keep its order between two reads, and which end
--      is newest? (#366's open question: can a read be lined up against
--      the previous one?)
--   2. Does a move between two tabs show in both tabs' logs? (#372)
--
-- The two read loops in src/Ledger.lua hand over the entries they already
-- fetch, so the probe makes no bank log call of its own. After each read
-- every log is lined up against its previous read of this session, entry
-- by entry, on type, player, what the link names (item:12345, or
-- battlepet:868 for a link with no item id), count and tabs. Never on link
-- text, which can change when the client loads the item, and never on age.
--
-- Four lines on the ledger channel, key=value tokens, no names:
--
--   Bank log probe: on=close reads= logs= same= shifted= gap= irregular=
--       unanswered= at=tail:N,head:N,either:N new=
--       moves=paired:N,late:N,src:N,dst:N,other:N,unjudged:N detail=N/BUDGET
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
--     equal letters. why=example for the first three shifted logs, the
--     check of this probe against raw sequences, which are not charged to
--     the budget. why=irregular and why=gap for a read that lines up
--     nowhere within READ_PROBE_FRESH_SECONDS of the read before it: there
--     kept= is 0, so read the letters.
--
--   Bank log probe budget: N detail lines spent, ...
--     The irregular and gap lines repeat with nobody acting, when another
--     member's activity moves a log while the window sits open, so they
--     are held to READ_PROBE_LINE_BUDGET. The budget protects one login's
--     300-line ledger capture and starts again with the capture: at a
--     login, or when the capture is cleared (src/AuditCapture.lua).
--     Clearing the ledger log does not restart it; the visit line's
--     detail= says where it stands.
--
--   Bank log probe error: ... (WARN, once a login)
--     The probe raised. It dropped what it held, so the visit it was in
--     counts only the reads after it.
--
-- Kinds: same (identical), shifted (the reads line up at one end, with
-- entries arrived at the other), gap (nothing lines up and nothing is
-- shared), irregular (nothing lines up, yet the reads share entries: a
-- reorder). A shift whose arrivals repeat earlier entries is a shift. A
-- read that lines up nowhere long after the read before it is a gap
-- whatever it shares, since a whole log can turn over in that time, and
-- writes no detail line. What decides is the time since the log was last
-- read, not whether this is the open read: a tab that answers late at
-- bank open (#336) gets its first read of the visit on a rescan.
--
-- A move is judged only where both tabs' logs can be trusted: both lined
-- up this read against the read just before, and each lines up one way
-- only. Otherwise it is unjudged. That keeps a tab that has not answered,
-- a stale previous read or a run of identical entries from reading as a
-- move with no partner. A judged move is paired when both logs show it in
-- the same read, late when they show it one read apart (one tab answered
-- a read after the other), and src or dst when the other log has not
-- shown it by the read after. paired and late count pairs; src, dst,
-- other and unjudged count log entries.
--
-- RETIRE with the PR that ships #366's rule. Delete this file and its
-- spec; its entries in the .toc, spec/helpers.lua and .github/labeler.yml;
-- in src/Ledger.lua the collection in the two read loops, safeReadProbe
-- and its two calls; the guarded calls in src/Core.lua (OnBankClosed) and
-- src/AuditCapture.lua (ClearAuditCapture); the after_each in
-- spec/ledger_log_spec.lua; the bullet in CLAUDE.md; and the clause in
-- README.md and docs/CURSEFORGE-DESCRIPTION.md.
------------------------------------------------------------------------

local ADDON_NAME = "GuildBankLedger"
local GBL = LibStub("AceAddon-3.0"):GetAddon(ADDON_NAME)

--- The switch. Off, the read loops collect nothing and no line is written.
GBL.READ_PROBE_ENABLED = true

--- Irregular and gap detail lines per budget period. One login's ledger
--- capture holds 300 lines: the heaviest saved session used 148 and the
--- count cleanup may spend 120 after receives, which leaves 32 for these
--- twelve, the three examples, the notice and the visit lines.
GBL.READ_PROBE_LINE_BUDGET = 12

--- How many shifted logs are written out as examples per budget period.
--- They are not charged to the budget, or reorders that spent it first
--- would cost the one check of the probe against raw sequences.
GBL.READ_PROBE_EXAMPLES = 3

--- How long after a log's previous read a comparison still says something
--- when nothing lines up. The periodic rescan runs every 3 seconds and a
--- sort reads every 15 ops, so 30 covers both. Past it a whole log can
--- have turned over: a bank reopened later, or a tab that answers late.
GBL.READ_PROBE_FRESH_SECONDS = 30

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

--- Whether the two reads hold any entry in common.
local function sharesAny(old, new)
    local held = {}
    for _, key in ipairs(old) do held[key] = true end
    for _, key in ipairs(new) do
        if held[key] then return true end
    end
    return false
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

    -- Any overlap is a shift, whatever else the reads share: arrivals
    -- that repeat earlier entries are ordinary. A reorder is what is left
    -- when the reads share entries and line up at neither end.
    local kind
    if kept > 0 then
        kind = "shifted"
    elseif sharesAny(old, new) then
        kind = "irregular"
    else
        kind = "gap"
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

--- Write one detail line. A charged line is written only while the budget
-- allows, and the one that spends it is followed by the notice.
-- @param charged boolean false for an example, which the budget does not count
-- @return boolean true when the line was written
local function writeDetail(self, charged, on, logKey, r, why, old, new)
    local used = self._readProbeDetail or 0
    if charged and used >= self.READ_PROBE_LINE_BUDGET then
        budgetNotice(self)
        return false
    end
    local was, now = asLetters(old, new)
    self:LedgerInfo("Bank log probe log: on=%s log=%s kind=%s at=%s n=%d prev=%d"
        .. " kept=%d new=%d gone=%d why=%s was=%s now=%s",
        on, logKey, r.kind, r.at or "none", #new, #old, r.kept, r.new, r.gone, why, was, now)
    if charged then
        used = used + 1
        self._readProbeDetail = used
        if used >= self.READ_PROBE_LINE_BUDGET then budgetNotice(self) end
    end
    return true
end

------------------------------------------------------------------------
-- One read
------------------------------------------------------------------------

local function newVisit()
    return {
        reads = 0, logs = 0, same = 0, shifted = 0, gap = 0, irregular = 0,
        unanswered = 0, tail = 0, head = 0, either = 0, new = 0,
        paired = 0, late = 0, src = 0, dst = 0, other = 0, unjudged = 0,
    }
end

--- What a link names, without its text: "item:12345", or "battlepet:868"
-- for a caged pet, whose link carries no item id.
local function linkIdentity(link)
    if type(link) ~= "string" then return nil end
    return link:match("|H(%a+:%-?%d+)") or link:match("(%a+:%-?%d+)")
end

--- What an entry is matched on: type, player, what its link names, count
--- and tabs.
local function entryKey(entry)
    return table.concat({
        tostring(entry.type), tostring(entry.name),
        tostring(linkIdentity(entry.link)), tostring(entry.count),
        tostring(entry.tab1), tostring(entry.tab2),
    }, SEP)
end

--- Count the copies a read left without a partner, once the read after it
-- has had its chance to show the other one.
local function settle(visit, held)
    if not held then return end
    for _, copies in pairs(held) do
        visit.src = visit.src + copies.src
        visit.dst = visit.dst + copies.dst
    end
end

local function onRead(self, on, guildData, summary)
    local st = self._readProbe
    if not (st and st.guildData == guildData) then
        st = { guildData = guildData, cycle = 0, logs = {} }
        self._readProbe = st
    end
    st.cycle = st.cycle + 1
    local cycle = st.cycle
    local now = GetServerTime()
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
            for i, entry in ipairs(entries) do keys[i] = entryKey(entry) end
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
                    -- Long after the previous read a whole log can have
                    -- turned over, so a read that lines up nowhere says
                    -- nothing then, whatever it shares.
                    local fresh = (now - prev.time) <= self.READ_PROBE_FRESH_SECONDS
                    if r.kind == "irregular" and not fresh then r.kind = "gap" end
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
                            and writeDetail(self, false, on, d.key, r, "example", prev.keys, keys) then
                            self._readProbeExamples = (self._readProbeExamples or 0) + 1
                        end
                    elseif fresh and (r.kind == "irregular" or r.kind == "gap") then
                        writeDetail(self, true, on, d.key, r, r.kind, prev.keys, keys)
                    end
                end
                st.logs[d.key] = { keys = keys, cycle = cycle, time = now }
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

    -- A copy pairs with its partner in this read, or with one the read
    -- before left waiting: one tab can answer a read after the other, and
    -- until it does the client gives its previous log. What is still
    -- alone after that waits one read in turn.
    local held, waiting = st.held, nil
    for _, key in ipairs(order) do
        local src, dst = srcCount[key], dstCount[key]
        local matched = math.min(src, dst)
        visit.paired = visit.paired + matched
        src, dst = src - matched, dst - matched

        local before = held and held[key]
        if before then
            local withDst = math.min(src, before.dst)
            local withSrc = math.min(dst, before.src)
            visit.late = visit.late + withDst + withSrc
            src, dst = src - withDst, dst - withSrc
            before.dst, before.src = before.dst - withDst, before.src - withSrc
        end

        if src > 0 or dst > 0 then
            waiting = waiting or {}
            waiting[key] = { src = src, dst = dst }
        end
    end
    settle(visit, held)
    st.held = waiting
end

local function onBankClosed(self)
    local st = self._readProbe
    local visit = st and st.visit
    if not visit then return end
    settle(visit, st.held)
    st.held = nil
    st.visit = nil
    if visit.shifted + visit.gap + visit.irregular + visit.unanswered == 0 then return end
    self:LedgerInfo("Bank log probe: on=close reads=%d logs=%d same=%d shifted=%d gap=%d"
        .. " irregular=%d unanswered=%d at=tail:%d,head:%d,either:%d new=%d"
        .. " moves=paired:%d,late:%d,src:%d,dst:%d,other:%d,unjudged:%d detail=%d/%d",
        visit.reads, visit.logs, visit.same, visit.shifted, visit.gap,
        visit.irregular, visit.unanswered, visit.tail, visit.head, visit.either, visit.new,
        visit.paired, visit.late, visit.src, visit.dst, visit.other, visit.unjudged,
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
