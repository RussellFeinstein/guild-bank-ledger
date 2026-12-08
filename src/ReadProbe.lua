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
-- every log is lined up against its previous read, entry by entry, on
-- type, player, what the link names (item:12345, or battlepet:868 for a
-- link with no item id), count and tabs. Never on link text, which can
-- change when the client loads the item, and never on age.
--
-- THE MODEL is a queue: entries arrive at one end and leave the other,
-- and they leave only when the log is full. A read is held to that.
--   same       identical to the read before.
--   shifted    lines up with it at one end as a queue step: nothing left,
--              or the log is full, and no more arrived than
--              READ_PROBE_MAX_ARRIVALS.
--   irregular  shares entries with it and no line-up is a queue step: the
--              reads agree at neither end, or only by entries leaving a
--              log that was not full, by the log shrinking, or by more
--              arriving than anything issues. A shift whose arrivals
--              repeat earlier entries is a shift, not this.
--   gap        shares nothing with it.
-- Only the line-ups a queue allows are counted, and only they name an end.
-- "Full" is the longest log of its kind (a tab's, the money log) seen this
-- session.
--
-- A previous read older than READ_PROBE_FRESH_SECONDS is no baseline, and
-- the read is lined up against nothing: a whole log can turn over in that
-- time, and an entry that happens to repeat at an end would read as a
-- shift. What decides is the time since the log was last read, not which
-- read this is: a tab that answers late at bank open (#336) has its first
-- read of the visit on a rescan. A read that holds nothing is never a
-- baseline either, and after one that held entries it is counted
-- unanswered.
--
-- A MOVE is judged only where both tabs' logs can be trusted: each lined
-- up on this read, one way only, against the read just before, and that
-- read had lined up in turn. Otherwise it is unjudged. A judged copy is
--   paired    with its partner in the same read,
--   late      with its partner one read apart: one tab can answer a read
--             after the other, and until then the client may give its
--             previous log. A waiting copy pairs before a newer one,
--   src, dst  when the read after could judge both tabs and the other log
--             holds nothing like it,
--   unjudged  when the other log does hold one like it (listed before the
--             probe first read that log, or a like move's), when that read
--             could not judge, or when the window closed before it.
-- paired and late count pairs; src, dst, other and unjudged count log
-- entries. So a lone copy is claimed only against a log that was read
-- cleanly and holds no such entry.
--
-- WHAT IT CANNOT TELL (each is pinned in the spec, most in a case whose
-- title opens "cannot"):
--   * In the longest log of its kind seen, a reorder that happens to line
--     up by an entry at one end reads as a shift. The money log is the
--     only log of its kind, so it is always its own longest.
--   * A busy log from a reorder, once more arrived than the limit. That
--     can happen honestly: a tab that did not answer one read during a
--     sort, a bank reopened inside the fresh window, a rescan interval
--     set long. The read is counted irregular, or gap when nothing of the
--     previous read is left, and its letters are written out while the
--     detail budget lasts. The limit does not grow with the time or the
--     reads between, because twice the limit is more than a log holds and
--     one entry repeated at an end would then read as a shift.
--   * What a tab returns before it has answered. At a later visit that may
--     be the log as the client kept it from the visit before, and the read
--     after then shows everything since as arrived. That is why a move is
--     not judged on the read after a log's first. A log kept for two reads
--     running gets past that: it reads the same twice, which is what a
--     quiet live log looks like, and a move it then shows can read src or
--     dst when its partner has already left the other log. Whether the
--     client keeps a tab's log across visits at all is not recorded.
--   * Which of two like moves a copy belongs to: an entry carries no id.
--     A partner two reads late reads src (or dst) and then unjudged.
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
--     only.
--
--   Bank log probe log: on= log= kind= at= n= prev= kept= new= gone= why=
--       was= now=
--     A detail line: the two reads as one letter per entry, equal entries
--     equal letters. why=example for the first three shifted logs, the
--     check of this probe against raw sequences, which are not charged to
--     the budget. why=irregular and why=gap for those kinds: at= is none,
--     and kept=, new= and gone= are what the largest overlap would give,
--     so read the letters.
--
--   Bank log probe budget: N irregular and gap lines spent, ...
--     Those lines repeat with nobody acting, when another member's
--     activity moves a log while the window sits open, so they are held to
--     READ_PROBE_LINE_BUDGET. The budget protects one login's 300-line
--     ledger capture and starts again with the capture: at a login, or
--     when the capture is cleared (src/AuditCapture.lua). Clearing the
--     ledger log does not restart it; the visit line's detail= says where
--     it stands.
--
--   Bank log probe error: ... (WARN, once a login)
--     The probe raised. It dropped what it held, so the visit it was in
--     counts only the reads after it.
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

--- How old a log's previous read may be and still be lined up against.
--- The periodic rescan reads every 3 seconds. A sort reads every 15 issued
--- ops at a second each, and a pass boundary adds a 3.5 second settle and
--- up to 10 seconds of scan wait, with a tick more for each refused op.
--- Past this a whole log can have turned over: a bank reopened later, a
--- tab that answers late, a rescan interval set longer than this.
GBL.READ_PROBE_FRESH_SECONDS = 60

--- The most entries one log can gain between two reads and still be lined
--- up. A sort issues 15 ops between two of its reads, and nothing else
--- moves that many. Flat on purpose: scaled by the reads a tab missed it
--- passed a log's own length and limited nothing (see the header).
GBL.READ_PROBE_MAX_ARRIVALS = 20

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

--- Whether keeping `len` entries is a step a queue can take: no more
--- arrived than the limit, and nothing left unless the log is full (it did
--- not shrink, and it is as long as the longest of its kind seen).
local function isQueueStep(nOld, nNew, len, fullLength, limit)
    if nNew - len > limit then return false end
    if nOld == len then return true end
    return nNew >= nOld and (fullLength == nil or nNew >= fullLength)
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
-- @param fullLength number|nil The length a full log of this kind has,
--   when one has been seen. Unknown, a read as long as the one before it
--   is taken as possibly full.
-- @return table { kind, at, side, kept, new, gone, fits }: kind is same,
--   shifted, gap or irregular; at is the end new entries arrived at (tail,
--   head, either), nil unless shifted; side is the end the kept overlap
--   was found at; fits is how many line-ups a queue allows
function GBL:_AlignLogReads(old, new, fullLength)
    local nOld, nNew = #old, #new
    local limit = self.READ_PROBE_MAX_ARRIVALS
    local tailFits = fitsAt(old, new, true)
    local headFits = fitsAt(old, new, false)

    -- The line-ups a queue allows at each end, and the largest of them.
    local tailOk, headOk, kept, side = 0, 0, 0, nil
    for _, len in ipairs(tailFits) do
        if isQueueStep(nOld, nNew, len, fullLength, limit) then
            tailOk = tailOk + 1
            if len > kept then kept, side = len, "tail" end
        end
    end
    for _, len in ipairs(headFits) do
        if isQueueStep(nOld, nNew, len, fullLength, limit) then
            headOk = headOk + 1
            if len > kept then kept, side = len, "head" end
        end
    end

    if nOld == nNew and (tailFits[#tailFits] or 0) == nOld then
        -- Identical. The unshifted reading is found from both ends: once.
        local fits = tailOk + headOk
        if nOld > 0 then fits = fits - 1 end
        return { kind = "same", kept = nOld, new = 0, gone = 0, fits = fits }
    end

    if side then
        return {
            kind = "shifted",
            at = (tailOk > 0 and headOk > 0) and "either" or side,
            side = side,
            kept = kept, new = nNew - kept, gone = nOld - kept,
            fits = tailOk + headOk,
        }
    end

    -- No line-up a queue allows. The counts are what the largest overlap
    -- would give, for a person reading the detail line.
    local best = math.max(tailFits[#tailFits] or 0, headFits[#headFits] or 0)
    return {
        kind = sharesAny(old, new) and "irregular" or "gap",
        kept = best, new = nNew - best, gone = nOld - best,
        fits = 0,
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
    self:LedgerInfo("Bank log probe budget: %d irregular and gap lines spent,"
        .. " later ones are counted on the visit line only", self.READ_PROBE_LINE_BUDGET)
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

--- Count the copies the read before left waiting for a partner that did
-- not come. A copy is src or dst only when this read could judge both of
-- its tabs and the other tab's log holds nothing like it. If that log
-- does hold one, or the read could not judge them, or the window closed
-- first (no `clean`), the copy is unjudged.
-- @param clean table|nil tab -> whether its log can be trusted this read
-- @param holds table|nil tab -> the set of entry keys its log holds now
local function settle(visit, held, clean, holds)
    if not held then return end
    for key, copies in pairs(held) do
        local judged = clean and clean[copies.from] and clean[copies.to]
        local function alone(otherTab)
            return judged and not (holds[otherTab] and holds[otherTab][key])
        end
        -- A source copy waits on the destination log, and the reverse.
        if alone(copies.to) then
            visit.src = visit.src + copies.src
        else
            visit.unjudged = visit.unjudged + copies.src
        end
        if alone(copies.from) then
            visit.dst = visit.dst + copies.dst
        else
            visit.unjudged = visit.unjudged + copies.dst
        end
    end
end

local function onRead(self, on, guildData, summary)
    local st = self._readProbe
    if not (st and st.guildData == guildData) then
        st = { guildData = guildData, cycle = 0, logs = {}, longest = {} }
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

    -- Per tab: whether its log can be trusted this read, the entries it
    -- holds, and the moves that arrived in it.
    local clean, holds, arrived = {}, {}, {}

    for _, d in ipairs(summary.tabs or {}) do
        local entries = d.entries
        if entries then
            local keys = {}
            for i, entry in ipairs(entries) do keys[i] = entryKey(entry) end

            local prev = st.logs[d.key]
            if prev and (now - prev.time) > self.READ_PROBE_FRESH_SECONDS then
                -- Too old to line anything up against.
                st.logs[d.key] = nil
                prev = nil
            end

            if #keys == 0 then
                -- A read that holds nothing is never kept. After a read
                -- that held entries it is a tab that has not answered
                -- (#336), and the previous read stands.
                if prev then
                    visit.logs = visit.logs + 1
                    visit.unanswered = visit.unanswered + 1
                end
            else
                -- Two kinds of log, and nothing says they hold the same.
                local tab = tonumber(d.key:match("^T(%d+)$"))
                local kindOfLog = tab and "tab" or d.key
                if #keys > (st.longest[kindOfLog] or 0) then st.longest[kindOfLog] = #keys end

                if tab then
                    local set = {}
                    for _, key in ipairs(keys) do set[key] = true end
                    holds[tab] = set
                end

                local lined = false
                if prev then
                    local r = self:_AlignLogReads(prev.keys, keys, st.longest[kindOfLog])
                    visit.logs = visit.logs + 1
                    visit[r.kind] = visit[r.kind] + 1
                    lined = (r.kind == "same" or r.kind == "shifted")

                    if tab and lined then
                        -- Trusted for moves: lined up one way against the
                        -- read just before, which had lined up in turn. A
                        -- log's first read may be one the client had kept.
                        clean[tab] = (prev.lined and prev.cycle == cycle - 1 and r.fits == 1)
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
                    elseif r.kind == "irregular" or r.kind == "gap" then
                        writeDetail(self, true, on, d.key, r, r.kind, prev.keys, keys)
                    end
                end
                st.logs[d.key] = { keys = keys, cycle = cycle, time = now, lined = lined }
            end
        end
    end

    -- Moves between two tabs, by the log each copy was read from.
    local srcCount, dstCount, order, tabsOf = {}, {}, {}, {}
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
                tabsOf[move.key] = { from = from, to = to }
            end
            if move.tab == from then
                srcCount[move.key] = srcCount[move.key] + 1
            else
                dstCount[move.key] = dstCount[move.key] + 1
            end
        end
    end

    -- A copy pairs first with one the read before left waiting, which is
    -- the older, and then with its partner in this read. What is still
    -- alone waits one read in turn.
    local held, waiting = st.held, nil
    for _, key in ipairs(order) do
        local src, dst = srcCount[key], dstCount[key]

        local before = held and held[key]
        if before then
            local withDst = math.min(src, before.dst)
            local withSrc = math.min(dst, before.src)
            visit.late = visit.late + withDst + withSrc
            src, dst = src - withDst, dst - withSrc
            before.dst, before.src = before.dst - withDst, before.src - withSrc
        end

        local matched = math.min(src, dst)
        visit.paired = visit.paired + matched
        src, dst = src - matched, dst - matched

        if src > 0 or dst > 0 then
            waiting = waiting or {}
            waiting[key] = { src = src, dst = dst, from = tabsOf[key].from, to = tabsOf[key].to }
        end
    end
    settle(visit, held, clean, holds)
    st.held = waiting
end

local function onBankClosed(self)
    local st = self._readProbe
    local visit = st and st.visit
    if not visit then return end
    settle(visit, st.held, nil, nil)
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
