------------------------------------------------------------------------
-- GuildBankLedger — Sync.lua
-- Guild-wide transaction sync via AceComm
------------------------------------------------------------------------

local ADDON_NAME = "GuildBankLedger"
local GBL = LibStub("AceAddon-3.0"):GetAddon(ADDON_NAME)

-- Protocol constants
local PREFIX = "GBLSync"
local PROTOCOL_VERSION = 4
-- Oldest addon version this build will exchange records with.
--
-- Until v0.37.0 the gate was exact-match, so every release, patch included,
-- split the guild into non-communicating islands until every member updated.
-- This replaces that with a range: we sync with a peer at or above our floor
-- whose own floor we also meet. v0.37.0 spends one last lockstep update to
-- establish the baseline, and normal releases after it cost nothing.
--
-- Raise this ONLY for a wire, record-identity or fingerprint break, never for
-- an ordinary release. Raising it re-imposes the split it exists to remove.
-- Raised to 0.43.0 for #332: that release deletes records one client stamped
-- with its own realm, and an older peer would hand them back as new.
local MIN_SYNC_VERSION = "0.43.0"
-- Chunk size tuning (#92 — the budget covers the whole message)
--
-- AceComm splits a message into 255-byte wire fragments, and whole-chunk loss
-- compounds per fragment: 1-(1-p)^n. One fragment per chunk has been the design
-- target since v0.28.7 and has never once held. The 2026-08-10 capture measured
-- n=3.0 fragments per chunk, chunkFail 46.1% against p_frag 18.7%.
--
-- Two causes, both fixed here. The 900-byte budget could never fire at 4 records
-- per chunk (4 records estimate ~790, so the record cap always won first), and
-- it only ever weighed records: the event count rider and the envelope attach at
-- serialize time, after chunking. Measured on a real first chunk: 1,637 raw
-- bytes, of which 736 were the records the budget counted, 768 were the ten
-- event count entries it did not, and 133 were the envelope.
--
-- So the budget now governs the whole serialized message, and PrepareChunks
-- fills each chunk with records and event count entries against it together.
--
-- Where 510 comes from: wire = raw × ratio, and the ratio measured across every
-- capture is 23–49% (money-heavy chunks compress worst). Guaranteeing one
-- fragment at the worst ratio ever seen gives raw ≤ 255 / 0.50 = 510. This is
-- the same formula that produced the 900, with the measured worst ratio instead
-- of an assumed 26% and with the whole message counted instead of the records
-- alone. Do not re-derive it from a median: the v0.28.5→28.6→28.7 arc missed
-- three times running by predicting ratios, which is why this takes the max.
local MAX_RECORDS_PER_CHUNK = 4
local CHUNK_TARGET_BYTES = 510
-- ACK_TIMEOUT and MAX_RETRIES move together, and the product is the number that
-- matters: it is how long a chunk keeps trying before the send gives up.
--
-- 8s dates from v0.23.0, when a chunk was 25 records across several fragments.
-- At one fragment the 2026-08-10 capture measured wire-to-ACK at 0.50-0.67s on
-- every logged success, so 8s spent most of each retry cycle waiting on a timer
-- that had already told us what it was going to. 3s keeps ~4.5x headroom over
-- the worst observation and cuts the cost of a lost fragment by more than half.
--
-- MAX_RETRIES rises with it so patience does not collapse: 6 attempts x 8s was
-- ~40s, 6 x 3s would be ~18s, and a receiver on a 20-30s loading screen would
-- start failing sends that survive today. 11 x 3s restores ~33s. Exhausting an
-- 11-attempt ladder at ~19% per-attempt loss is ~1e-8, and a genuinely offline
-- target still aborts early through the offline check rather than the ladder.
local MAX_RETRIES = 10
local ACK_TIMEOUT = 3
local RECEIVE_CHUNK_TIMEOUT = 20
local MAX_NACK_RETRIES = 3
local HELLO_COOLDOWN = 60
local SUPERSET_NUDGE_THROTTLE = 60  -- min seconds between re-nudges to one behind peer
-- How long a store holding more records waits before pulling from the same
-- smaller peer again (#345). A first number, to be read off a capture: each
-- pull is at most one capped session, and its Redundancy line says what it
-- brought.
local SMALLER_PEER_PULL_INTERVAL = 1800
local WHISPER_SAFE_BYTES = 2000
local ZONE_COOLDOWN = 5
local COMBAT_COOLDOWN = 2
local INTER_CHUNK_DELAY_NORMAL = 0.1
local INTER_CHUNK_DELAY_SLOW = 0.5
local FPS_THRESHOLD_LOW = 20
local FPS_THRESHOLD_RECOVER = 25
local FPS_SAMPLE_INTERVAL = 1.0
local CTL_BANDWIDTH_MIN = 400
local CTL_BACKOFF_DELAY = 1.0
local INTER_CHUNK_GAP_FLOOR = 1.0     -- v0.28.5: min seconds between chunk issues
                                       -- (server-side per-recipient whisper throttle)
local PEER_STALE_SECONDS = 300
local HELLO_HEARTBEAT_INTERVAL = 120
local KNOWN_PEER_EXPIRE_SECONDS = 30 * 24 * 3600  -- 30 days
local INITIAL_CHUNK_TIMEOUT = 10
-- How long to leave a peer alone after they tell us they are busy. Nothing
-- else backs off for us: there is no queue holding a retry, so this is the
-- whole mechanism.
local BUSY_COOLDOWN = 30
local FORCED_HELLO_COOLDOWN = 10
-- How many records one session aims to carry, before rounding up to whole
-- bucket boundaries. At the post-#92 density of roughly one record per chunk
-- and the 1.0s inter-chunk gap floor, 300 is about five minutes on the wire.
-- That is short enough that both peers rejoin the gossip pool quickly and far
-- enough inside MAX_RECEIVE_DURATION (1800s) that a session ends because it
-- finished rather than because it ran out of time. Expect it to halve in
-- duration if the chunk budget rises to fill both wire fragments (#96).
local SESSION_RECORD_CAP = 300

-- How many records one tick of the sliced serve preparation walks (#115).
--
-- Measured rather than estimated, on rex-desktop against 12,000 synthetic
-- records shaped like real ones: 1.25 us for a bucket key, 4.00 us to hash an
-- id, 2.08 us to strip a record. The heaviest stage does a bucket key and a
-- hash for every record, so 5.25 us each, which puts a full tick at 7.9 ms and
-- a 12k cold start at 8 ticks. Two orders of magnitude under the watchdog, and
-- the whole preparation lands well inside the requester's 10s zero-chunk
-- resend budget with room for a client several times slower than this one.
--
-- Raising it trades frame smoothness for fewer ticks and buys nothing that
-- matters: the preparation is already far quicker than the send it feeds.
local SYNC_PREP_RECORDS_PER_TICK = 1500

-- A hung preparation would hold the send slot forever and block all serving
-- until a reload, which is worse than the crash this replaces. This repo has
-- form here: the op-88 hang is why SortExecutor grew a stall watchdog.
local SYNC_PREP_TIMEOUT = 30

-- How many times the first stage starts its bucket walk again after a hash
-- cache reset overtook it (#342). A walk at 20k records is 13 ticks, and what
-- resets mid-walk is a receive rewriting an id or a cleanup removing a record,
-- about once a chunk at most, so one restart is the usual cost. The bound is
-- for a client slow enough that every walk spans a chunk: past it the serve
-- goes ahead on the walk it has rather than run into the timeout above.
local SYNC_PREP_WALK_RESTARTS = 3

local LAYOUT_REQUEST_THROTTLE = 30  -- min seconds between bank-layout pull requests
local WHISPER_TRACK_EXPIRE = 30
local MAX_RECEIVE_DURATION = 1800  -- 30 minutes absolute maximum receive time

-- Expose constants for testing and UI
GBL.SYNC_PROTOCOL_VERSION = PROTOCOL_VERSION
GBL.MIN_SYNC_VERSION = MIN_SYNC_VERSION
GBL.SYNC_CHUNK_SIZE = MAX_RECORDS_PER_CHUNK
GBL.SYNC_CHUNK_TARGET_BYTES = CHUNK_TARGET_BYTES
GBL.SYNC_PREFIX = PREFIX
GBL.SYNC_MAX_RETRIES = MAX_RETRIES
GBL.SYNC_ACK_TIMEOUT = ACK_TIMEOUT
GBL.SYNC_MAX_NACK_RETRIES = MAX_NACK_RETRIES
GBL.SYNC_PEER_STALE_SECONDS = PEER_STALE_SECONDS
GBL.SYNC_HELLO_HEARTBEAT_INTERVAL = HELLO_HEARTBEAT_INTERVAL
GBL.SYNC_KNOWN_PEER_EXPIRE_SECONDS = KNOWN_PEER_EXPIRE_SECONDS
GBL.SYNC_INITIAL_CHUNK_TIMEOUT = INITIAL_CHUNK_TIMEOUT
GBL.SYNC_BUSY_COOLDOWN = BUSY_COOLDOWN
GBL.SYNC_MAX_RECEIVE_DURATION = MAX_RECEIVE_DURATION
GBL.SYNC_FORCED_HELLO_COOLDOWN = FORCED_HELLO_COOLDOWN
GBL.SYNC_SUPERSET_NUDGE_THROTTLE = SUPERSET_NUDGE_THROTTLE
GBL.SYNC_SMALLER_PEER_PULL_INTERVAL = SMALLER_PEER_PULL_INTERVAL
GBL.SYNC_SESSION_RECORD_CAP = SESSION_RECORD_CAP
GBL.SYNC_PREP_RECORDS_PER_TICK = SYNC_PREP_RECORDS_PER_TICK
GBL.SYNC_PREP_TIMEOUT = SYNC_PREP_TIMEOUT
GBL.SYNC_LAYOUT_REQUEST_THROTTLE = LAYOUT_REQUEST_THROTTLE
GBL.SYNC_COMBAT_COOLDOWN = COMBAT_COOLDOWN
GBL.SYNC_ZONE_COOLDOWN = ZONE_COOLDOWN
GBL.SYNC_INTER_CHUNK_GAP_FLOOR = INTER_CHUNK_GAP_FLOOR
GBL.SYNC_CTL_BACKOFF_DELAY = CTL_BACKOFF_DELAY

------------------------------------------------------------------------
-- Version compatibility (v0.37.0)
------------------------------------------------------------------------

--- True when a version string is a bare release number with no pre-release
-- suffix. A dev build carries "-dev.<id>".
local function isPlainSemver(v)
    return type(v) == "string" and v:match("^%d+%.%d+%.%d+$") ~= nil
end

--- Decide whether we may exchange records with a peer.
--
-- The dev-build check has to come before any CompareSemver call, because
-- CompareSemver deliberately strips "-dev.<id>" to compare release lines. A
-- range test that reached it would read a dev build and its base release as
-- compatible and undo the isolation DEV_BUILD exists to provide.
--
-- A peer that advertises no floor is running a pre-v0.37.0 build, and the old
-- exact-match rule is the right reading of it: nothing below the floor release
-- carries the guarantees the range rests on.
--
-- @param remoteVersion string|nil Peer's addon version
-- @param remoteMin string|nil Peer's advertised MIN_SYNC_VERSION
-- @return boolean ok
-- @return string reason One of exact|range|no-version|dev-isolated|
--                       pre-floor-peer|below-floor|local-below-their-floor
function GBL:IsVersionCompatible(remoteVersion, remoteMin)
    if remoteVersion == self.version then return true, "exact" end
    if not remoteVersion then return false, "no-version" end
    if not isPlainSemver(self.version) or not isPlainSemver(remoteVersion) then
        return false, "dev-isolated"
    end
    if not isPlainSemver(remoteMin) then return false, "pre-floor-peer" end
    if self:CompareSemver(remoteVersion, MIN_SYNC_VERSION) < 0 then
        return false, "below-floor"
    end
    if self:CompareSemver(self.version, remoteMin) < 0 then
        return false, "local-below-their-floor"
    end
    return true, "range"
end

--- Classify a peer's version for display: can we sync with them, and which
-- side is ahead.
--
-- Derived from the advertised version and floor, never from the session-only
-- `outdated` flag. That flag is written by live message intake, so a peer
-- seeded out of knownPeers at login does not have one, and a below-floor peer
-- who spends the session in an instance (where guild addon messages do not
-- reliably cross the boundary) would otherwise render as though sync worked.
-- Classifying from the versions is stale-proof by construction; persisting the
-- flag would only move the staleness somewhere harder to see.
--
-- @param info table|nil Peer info (reads .version and .minSyncVersion)
-- @param peerVersion string|nil Override for info.version
-- @return string One of incompatible_old, incompatible_new, dev_peer,
--   older_ok, newer_ok, same, unknown
function GBL:ClassifyPeerVersion(info, peerVersion)
    local version = peerVersion or (info and info.version)
    if not version or version == "?" then return "unknown" end

    local compatible, refusal =
        self:IsVersionCompatible(version, info and info.minSyncVersion)

    if not compatible then
        -- A dev build refuses everyone in both directions by design. Calling
        -- it "too old" would point the viewer at an update that does not
        -- exist and is not theirs to make.
        if refusal == "dev-isolated" then return "dev_peer" end
        -- Which side has to move. Their floor sitting above our version
        -- settles it directly; otherwise the versions do.
        local weAreBehind = (refusal == "local-below-their-floor")
            or self:CompareSemver(self.version, version) < 0
        return weAreBehind and "incompatible_new" or "incompatible_old"
    end

    local cmp = self:CompareSemver(self.version, version)
    if cmp == 0 then return "same" end
    return (cmp < 0) and "newer_ok" or "older_ok"
end

--- One line explaining a refusal, naming both versions so a log read months
-- later says which side needed to move. Used by all three gate sites.
-- @param who string Canonical peer key
-- @param reason string A reason code from IsVersionCompatible
-- @param remoteVersion string|nil
-- @param remoteMin string|nil
-- @return string
function GBL:DescribeVersionRefusal(who, reason, remoteVersion, remoteMin)
    local why
    if reason == "no-version" then
        why = "advertised no version"
    elseif reason == "dev-isolated" then
        why = "dev build isolation"
    elseif reason == "pre-floor-peer" then
        why = "predates the sync floor, so an exact match is required"
    elseif reason == "below-floor" then
        why = "below our v" .. MIN_SYNC_VERSION .. " sync floor"
    elseif reason == "local-below-their-floor" then
        why = "we are below their v" .. tostring(remoteMin) .. " sync floor"
    else
        why = "incompatible"
    end
    return string.format("%s on v%s refused: %s (this build is v%s)",
        tostring(who), tostring(remoteVersion or "?"), why, tostring(self.version))
end

-- Diagnostic: CTL deferral tracking (module-level, survives state resets)
local ctlDeferTotal = 0  -- monotonic count per sync session

-- CTL drain instrumentation (measurement only, no behavior change). Samples
-- the meter at every deferral, counts overlapping deferral timer chains
-- WITHOUT dedup'ing them, and times drain episodes. The capture campaign uses
-- these to attribute a Mode A stall to timer-chain multiplication (several of
-- SendNextChunk's callers can each start a self-rearming deferral chain) vs
-- external bandwidth contention, BEFORE any adaptive-backoff fix is built.
local ctlDrain = {
    samples = {},        -- chronological ring of { t, avail, threshold }
    sampleCap = 200,
    timersPending = 0,   -- CTL deferral timers currently scheduled
    overlapCount = 0,    -- schedules that saw >= 1 timer already pending (episode)
    overlapTotal = 0,    -- same, whole send session
    episodeStart = nil,  -- GetTime() of the open episode's first deferral
    episodeDefers = 0,
    minAvail = nil,      -- lowest observed CTL.avail this episode
    minAvailAt = nil,
    maxStall = 0,        -- longest completed episode this send session (s)
}
GBL._ctlDrain = ctlDrain  -- exposed for tests and /run inspection

------------------------------------------------------------------------
-- Compression (LibDeflate)
------------------------------------------------------------------------

--- Compress a serialized string for addon channel transmission.
-- @param serialized string AceSerializer output
-- @return string Compressed and encoded string
local function compressMessage(serialized)
    local LibDeflate = LibStub("LibDeflate")
    local compressed = LibDeflate:CompressDeflate(serialized)
    return LibDeflate:EncodeForWoWAddonChannel(compressed)
end

--- Decompress a received addon channel string.
-- @param encoded string Compressed+encoded message
-- @return string|nil Decompressed serialized string, or nil on failure
local function decompressMessage(encoded)
    local LibDeflate = LibStub("LibDeflate")
    local compressed = LibDeflate:DecodeForWoWAddonChannel(encoded)
    if not compressed then return nil end
    return LibDeflate:DecompressDeflate(compressed)
end

--- Calculate NACK timeout with progressive backoff.
-- 20s * 1.5^nackCount, capped at 45s.
-- @param nackCount number Number of NACKs already sent (0-based)
-- @return number Timeout in seconds
local function nackBackoff(nackCount)
    local delay = RECEIVE_CHUNK_TIMEOUT * (1.5 ^ nackCount)
    return math.min(delay, 45)
end

-- Expose for testing
GBL._compressMessage = compressMessage
GBL._decompressMessage = decompressMessage
GBL._nackBackoff = nackBackoff

------------------------------------------------------------------------
-- Message builders
------------------------------------------------------------------------
-- One builder per message type, so a field can only be added to a message
-- once. SYNC_DATA and BUSY were each assembled at two call sites, and the
-- wire format carries no schema: a receiver reads whichever fields it finds,
-- so two copies could drift by one field and nothing would fail. The key sets
-- matched at the time this was extracted, which is exactly what made the
-- duplication invisible.
--
-- These return the message table rather than a serialized string. Callers
-- serialize, because SendNextChunk needs the raw serialized length to report a
-- compression ratio and would otherwise have to serialize a second time.

--- Build a BUSY message, telling a peer to stop and try later.
--
-- The reason is required, not optional. A BUSY means completely different
-- things depending on why it was sent (a peer already serving someone else
-- will free up on its own schedule; one entering combat may be gone for the
-- length of a fight), and the receiver could not tell them apart. Three sends
-- killed by BUSY in the 2026-08-12 capture are still unexplained for that
-- reason. Shipped values are "combat", "loading" (#308), "sending:<peer>",
-- "preparing:<peer>", "disabled" and "not-sending" (#320). A later producer
-- adds a value without touching the wire contract (#97); the receiver acts on
-- one only if it is declared in BUSY_REFUSAL_WORDS below.
-- @param reason string Why we are busy
-- @return table BUSY message
function GBL:BuildBusyMessage(reason)
    return {
        type = "BUSY",
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
        reason = reason,
    }
end

-- The BUSY words that only ever answer a message of ours: "loading" from the
-- serve gate's zone term, "sending:<peer>" and "preparing:<peer>" from the
-- already-sending decline, all three to a SYNC_REQUEST, and "not-sending" to
-- a NACK (#320). One of them from the peer we are sending to refuses a
-- request of ours and says nothing about our send, which that peer may still
-- be receiving, so HandleBusy ends only the receive the request opened (#323).
-- Every other word, an absent one and any this build does not know end both
-- sessions, so a new producer gets that unless it is declared here. Keyed on
-- the part before the colon.
local BUSY_REFUSAL_WORDS = {
    loading = true, sending = true, preparing = true, ["not-sending"] = true,
}

--- Whether a BUSY reason only refuses a request of ours.
-- A peer can put anything in the field, and a number or a boolean has no
-- string methods, so those read as a word nobody declared.
-- @param reason any The BUSY's reason field
-- @return boolean
local function busyRefusesRequest(reason)
    return type(reason) == "string"
        and BUSY_REFUSAL_WORDS[reason:match("^([^:]*)")] == true
end

--- Whisper one BUSY to a peer. Every BUSY goes out through here (#317).
--
-- NORMAL priority, the same as the chunks and requests we send a peer: an
-- ALERT BUSY can leave ahead of one still queued at NORMAL, and the peer then
-- acts on the message that arrives second (#279). The caller writes its own
-- line, and writes it only when this returns true, so a log never claims a
-- BUSY the roster refused.
-- @param peer string The peer to tell
-- @param reason string Passed to BuildBusyMessage
-- @return boolean true if the whisper went out
local function sendBusy(self, peer, reason)
    local busy = compressMessage(self:Serialize(self:BuildBusyMessage(reason)))
    return self:SendSyncWhisper(PREFIX, busy, peer, "NORMAL")
end

--- Whisper one BUSY to each partner of a session that has just ended.
-- Called by DisableSync (#279) and OnCombatStart (#291).
--
-- One message when the same peer held both directions, since HandleBusy
-- tears down both on combat and disabled. The log line is written only for
-- a whisper that went out.
-- @param reason string Passed to BuildBusyMessage
-- @param sendTarget string|nil The peer we were sending to
-- @param receiveSource string|nil The peer we were receiving from
function GBL:_SendBusyToPartners(reason, sendTarget, receiveSource)
    -- No partner, no codec: an idle disable should not reach code that can raise.
    if not sendTarget and not receiveSource then return end
    if sendTarget and sendBusy(self, sendTarget, reason) then
        self:AddAuditEntry("Sent BUSY to send target: " .. sendTarget)
    end
    if receiveSource and receiveSource ~= sendTarget
        and sendBusy(self, receiveSource, reason) then
        self:AddAuditEntry("Sent BUSY to receive source: " .. receiveSource)
    end
end

--- Build a SYNC_RECEIPT: what a completed receive made of what it was served.
-- Every field is unconditional, `remaining` included. SYNC_DATA leaves its
-- optional fields off the wire to keep an uncapped session byte-identical to
-- one built before those fields existed; a message type introduced whole has
-- no predecessor to stay identical to, and an absolute key set is what the
-- wire-contract spec can hold it to.
--
-- `stored` and `duped` are NOT the sums of the four halves beside them.
-- CleanupWithEventCounts runs inside FinishReceiving and decrements the total
-- alone, so `stored` is what the receiver KEPT rather than what it took in,
-- and it is the figure the receiver's own Redundancy line reports. The two
-- logs are meant to be read against each other, which is the whole point.
-- `received` is absent and derived by the reader: two stored copies of one
-- number can disagree and nothing on the wire would say which was right. The
-- capped session's `remaining` bucket count is absent for the same reason and
-- is not an oversight: the SENDER authored that number and attached it to the
-- final SYNC_DATA, so echoing it back carries nothing it does not already
-- hold. `rejectFields` is the opposite case and is worth its bytes, because
-- the peer holding the records is the only side that can act on which field
-- failed, and it is the side that cannot see it.
-- @param fields table { stored, duped, itemStored, itemDuped, moneyStored,
--                       moneyDuped, rejected, rejectFields }
-- @return table SYNC_RECEIPT message
function GBL:BuildReceiptMessage(fields)
    return {
        type = "SYNC_RECEIPT",
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
        stored = fields.stored or 0,
        duped = fields.duped or 0,
        itemStored = fields.itemStored or 0,
        itemDuped = fields.itemDuped or 0,
        moneyStored = fields.moneyStored or 0,
        moneyDuped = fields.moneyDuped or 0,
        rejected = fields.rejected or 0,
        rejectFields = fields.rejectFields or "",
    }
end

--- Build a SYNC_DATA message carrying one chunk of a send.
-- eventCounts and remaining are both optional on the wire. Passing either as
-- nil leaves the key off the message entirely rather than sending an explicit
-- nil, which is what keeps an uncapped session byte-identical to one built
-- before those fields existed.
-- @param fields table { chunk, totalChunks, transactions, moneyTransactions,
--                       eventCounts (optional), remaining (optional) }
-- @return table SYNC_DATA message
function GBL:BuildSyncDataMessage(fields)
    return {
        type = "SYNC_DATA",
        chunk = fields.chunk,
        totalChunks = fields.totalChunks,
        transactions = fields.transactions,
        moneyTransactions = fields.moneyTransactions,
        eventCounts = fields.eventCounts,
        remaining = fields.remaining,
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
    }
end

-- Module state (session-only, not persisted)
local syncState = {
    sending = false,
    sendTarget = nil,
    sendChunks = {},
    sendChunkIndex = 0,
    sendTimer = nil,
    sendHardTimer = nil,
    sendRetryCount = 0,
    sendStartTime = 0,
    sendTotalRecords = 0,
    sendChunkSentAt = 0,

    receiving = false,
    receiveRequested = false,
    receiveSource = nil,
    receiveExpected = 0,
    -- Chunks taken, a count. The chunk the stream is on is receiveLastChunk,
    -- read from each chunk's own number; the two differ after a joined
    -- stream or a copy from further back (#290).
    receiveGot = 0,
    receiveLastChunk = 0,
    -- Copies of the chunk just taken, acknowledged and not walked (#290).
    receiveRepeats = 0,
    receiveStored = 0,
    receiveDuped = 0,
    receiveTimer = nil,
    receiveStartTime = 0,
    receiveNackCount = 0,
    -- What the outstanding request asked for, so a resend repeats it rather
    -- than silently widening or narrowing the window it asked about.
    receiveSinceTimestamp = 0,

    peers = {},
    auditTrail = {},
    lastHelloTime = 0,

    -- Zone change protection
    zonePaused = false,
    zoneCooldownTimer = nil,

    -- Combat protection
    combatPaused = false,
    combatCooldownTimer = nil,

    -- FPS-adaptive throttling
    currentDelay = INTER_CHUNK_DELAY_NORMAL,
    fpsFrame = nil,
    lastFpsCheck = 0,

    -- Peers who told us they are busy, and when we may approach them again.
    -- peerKey → GetServerTime() the cooldown expires. Entries expire by
    -- comparison rather than sweep; the table is bounded by peer count.
    peerBusyUntil = {},

    -- Set when a sync opportunity arrived during combat. Combat end
    -- re-advertises only if this is set, so a raid leaving combat together
    -- does not produce one broadcast per member.
    helloAfterCombat = false,

    -- What each peer got last session: targetKey -> { bucketKey -> local hash
    -- at send time }. Feeds the session cap's demotion set so a bucket we
    -- already sent, and have not changed since, waits behind everything else.
    capLastTranche = {},
    -- Buckets held back from the session now sending, announced to the
    -- receiver on the final chunk.
    sendRemainingBuckets = 0,

    -- HELLO traffic management (M4)
    lastForcedHelloTime = 0,
    lastHelloReplyHash = {},  -- name → hash we last communicated to this peer
    lastSupersetNudge = {},   -- peerKey → GetServerTime() of our last superset re-nudge
    lastSmallerPull = {},     -- peerKey → GetServerTime() of our last pull from a smaller peer (#345)
    incompatibleReplied = {}, -- peerKey → true once we have told them we refuse

    -- Bank layout advertise-and-pull (v0.32.11): timestamp of our last
    -- LAYOUT_REQUEST. Single in-flight guard so a newer-layout cursor seen on
    -- several peers' HELLOs does not fan out one request per peer.
    lastLayoutRequestAt = 0,

    -- Diagnostic counters (per-sync session)
    helloRepliesDuringSync = 0,
    nacksReceivedDuringSync = 0,

    -- CTL pacing: last known chunk compressed size (for dynamic threshold)
    lastChunkBytes = 0,

    -- Per-chunk instrumentation (v0.28.4)
    lastSendIssuedAt = 0,         -- GetTime() when the previous SendNextChunk issued a send
    sendChunkTransmittedAt = 0,   -- GetTime() when the AceComm callback fired sent==totalBytes
    nacksForCurrentChunk = 0,     -- NACKs received while retrying the current chunk
    chunkOutcomes = {},           -- [chunk] = { attempts, retryReasons, outcome, wireToAck, bytes, ratio, nackedPast }
}

--- Check if sync is paused due to zone change or combat.
-- @return boolean true if either pause flag is active
local function isSyncPaused()
    return syncState.zonePaused or syncState.combatPaused
end

--- Why a new session must not start now, or nil when it may.
-- Both combat terms, always: combatPaused is set only by an abort, so an idle
-- client in a raid never sets it, and the live API reads false through the
-- cooldown tail (#126). Every door that declines with BUSY reads this, so none
-- can carry one term alone. The zone term is the serve gate's: a loading
-- screen sends nobody a BUSY, so a chunk landing in its tail comes from a
-- guildmate still sending, and the bootstrap takes it (#289).
-- The second return is the BUSY reason the refused peer's log reads. A loading
-- screen has its own, so that log does not report a fight (#308).
-- @param withZone boolean Also refuse through a loading screen's pause and tail
-- @return string|nil "in combat", "zone cooldown" or "combat cooldown"
-- @return string|nil "combat" or "loading"
local function combatGateReason(withZone)
    if InCombatLockdown and InCombatLockdown() then return "in combat", "combat" end
    if withZone and syncState.zonePaused then return "zone cooldown", "loading" end
    if syncState.combatPaused then return "combat cooldown", "combat" end
    return nil
end

--- Whether a pull from a peer holding fewer records than we do could go out
-- right now (#345). Holding more says which side holds more, not that it holds
-- every record the other does, and the store holding the most went months
-- without asking anyone. Not from a peer advertising no records, which has
-- nothing to send, nor from the peer we are sending to, which would serve us
-- from a store we are still filling. A round where this is false stays the
-- round it was and does not spend the interval.
-- @param peerKey string The peer, canonicalised
-- @param remoteCount number The record count the peer advertised
-- @return boolean
local function smallerPeerPullAllowed(self, peerKey, remoteCount)
    if (remoteCount or 0) <= 0 then return false end
    if syncState.receiving then return false end
    if syncState.sending and syncState.sendTarget == peerKey then return false end
    if not self.db.profile.sync.autoSync then return false end
    if self:IsPeerBusy(peerKey) then return false end
    if combatGateReason(true) then return false end
    return true
end

--- Whether a peer heard from lately, on a version we sync with, holds more
-- records than we do. Only the store nobody is ahead of pulls at a HELLO:
-- everyone else is still catching up to it and gets the smaller peers' records
-- from it, and a receive slot spent on a smaller peer is one not spent on it.
-- @param localCount number Our record count
-- @return boolean
local function peerAheadOfUs(self, localCount)
    local now = GetServerTime()
    for _, info in pairs(syncState.peers) do
        if (info.txCount or 0) > localCount
            and now - (info.lastSeen or 0) <= PEER_STALE_SECONDS
            and self:IsVersionCompatible(info.version, info.minSyncVersion) then
            return true
        end
    end
    return false
end

--- Whether HandleHello pulls from a peer holding fewer records: the pull could
-- go out now, nobody is ahead of us, and SMALLER_PEER_PULL_INTERVAL has passed
-- since the last pull from that peer.
-- @param peerKey string The peer, canonicalised
-- @param remoteCount number The record count the peer advertised
-- @param localCount number Our record count
-- @return boolean
local function smallerPeerPullDue(self, peerKey, remoteCount, localCount)
    if not smallerPeerPullAllowed(self, peerKey, remoteCount) then return false end
    if peerAheadOfUs(self, localCount) then return false end
    local last = syncState.lastSmallerPull[peerKey]
    return last == nil or GetServerTime() - last >= SMALLER_PEER_PULL_INTERVAL
end

--- Refuse a peer for combat: whisper it a BUSY and log the refusal.
-- One shape for both doors that decline with BUSY. The line claims the BUSY
-- only for a whisper that went out.
-- @param peer string The sender, as AceComm gave it
-- @param what string The refusal, e.g. "Declined sync from X (in combat)"
-- @param word string The BUSY reason, combatGateReason's second return
local function refuseForCombat(self, peer, what, word)
    local sent = sendBusy(self, peer, word)
    self:SyncInfo("%s%s", what, sent and " - sent BUSY" or "")
end

-- Track names we're actively whispering via sync, so the system message
-- filter can distinguish addon-caused errors from user-caused errors.
-- Keyed by StripRealm output, NOT CanonicalPeerKey: a "no player named X"
-- system message arrives bare and we want the suppression window to cover
-- all qualifications of that name (same name on either realm both share
-- the suppression). Bare-name semantics is intentional here; for peer
-- identity use CanonicalPeerKey.
local recentWhisperTargets = {}  -- stripped_name -> GetServerTime()

-- Expose for testing
GBL._recentWhisperTargets = recentWhisperTargets

------------------------------------------------------------------------
-- Safe whisper wrapper
------------------------------------------------------------------------

--- Expire old entries from the whisper tracking set.
-- Entries older than WHISPER_TRACK_EXPIRE seconds are removed.
local function cleanWhisperTargets()
    local now = GetServerTime()
    for name, ts in pairs(recentWhisperTargets) do
        if now - ts > WHISPER_TRACK_EXPIRE then
            recentWhisperTargets[name] = nil
        end
    end
end

--- Send a sync whisper to target, with online pre-check and tracking.
-- Returns false if the target is confirmed offline (whisper not sent).
-- @param prefix string AceComm prefix
-- @param msg string Compressed message
-- @param target string Target player name
-- @param prio string|nil Priority ("NORMAL", "ALERT", etc.)
-- @param callbackFn function|nil AceComm progress callback
-- @param callbackArg any|nil Callback argument
-- @return boolean true if whisper was sent, false if target offline
function GBL:SendSyncWhisper(prefix, msg, target, prio, callbackFn, callbackArg)
    local online = self:IsGuildMemberOnline(target)
    if online == false then
        self:AddAuditEntry("Blocked whisper to offline player: " .. target)
        return false
    end
    recentWhisperTargets[self:StripRealm(target)] = GetServerTime()
    self:SendCommMessage(prefix, msg, "WHISPER", target, prio, callbackFn, callbackArg)
    return true
end

------------------------------------------------------------------------
-- Initialization
------------------------------------------------------------------------

--- Initialize sync system. Called from Core:OnEnable().
-- Registers AceComm prefix. Initial HELLO is deferred until
-- GUILD_ROSTER_UPDATE confirms guild data is available (see Core.lua).
function GBL:InitSync()
    if not self.db.profile.sync.enabled then return end
    self:RegisterComm(PREFIX, "OnSyncMessage")
    self:RegisterEvent("LOADING_SCREEN_ENABLED", "OnLoadingScreenStart")
    self:RegisterEvent("LOADING_SCREEN_DISABLED", "OnLoadingScreenEnd")
    self:RegisterEvent("PLAYER_REGEN_ENABLED", "OnCombatEnd")
    self:RegisterEvent("PLAYER_REGEN_DISABLED", "OnCombatStart")
    -- Suppress "No player named 'X' is currently playing." errors caused by
    -- sync whispers to players who went offline (roster lag race condition).
    -- Only suppresses errors for players the addon recently whispered.
    if ChatFrame_AddMessageEventFilter then
        ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_chatFrame, _event, msg)
            if not msg then return false end
            local pattern = ERR_CHAT_PLAYER_NOT_FOUND_S
                and ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("%%s", "(.+)")
            if not pattern then return false end
            local playerName = msg:match(pattern)
            if not playerName then return false end

            cleanWhisperTargets()
            local bare = GBL:StripRealm(playerName)
            if not recentWhisperTargets[bare] then return false end
            -- DO NOT remove tracking entry — AceComm CTL splits one message
            -- into multiple whispers, each generating a separate error. Keep
            -- suppressing for the full WHISPER_TRACK_EXPIRE window.

            -- Abort sending if stuck (callback never fires on failed whisper →
            -- sendHardTimer is the only safety net at 120s, which is too long)
            if syncState.sending and syncState.sendTarget
                and GBL:StripRealm(syncState.sendTarget) == bare then
                GBL:AddAuditEntry("Target " .. syncState.sendTarget
                    .. " confirmed offline (system error) - aborting send")
                -- The same cause as a refused whisper, so the same tag (#281).
                GBL:_TagInFlightChunk("sendFailed")
                GBL:FinishSending("peer offline")
            end
            return true  -- suppress the system message
        end)
    end
    -- Seed session peers from persisted knownPeers (cross-session discovery).
    -- Seeded peers keep their original lastSeen (stale), so they won't be
    -- targeted for sync. The roster fallback in GetSyncPeers shows them
    -- as "online (no HELLO)" if the guild roster confirms they're online.
    -- Each key is run through CanonicalPeerKey so stale bare entries from
    -- pre-v0.30.5 saved variables (or from the buggy schema-11 cold-roster
    -- premature-bump) consolidate into their qualified form once playerRealms
    -- is warm. knownPeers itself is rewritten in place to converge persistent
    -- state too.
    local guildData = self:GetGuildData()
    if guildData and guildData.knownPeers then
        local now = GetServerTime()
        local rawKeys = {}
        for k in pairs(guildData.knownPeers) do rawKeys[#rawKeys+1] = k end
        for _, name in ipairs(rawKeys) do
            local info = guildData.knownPeers[name]
            if info and now - (info.lastSeen or 0) < KNOWN_PEER_EXPIRE_SECONDS then
                local clean = self:CanonicalPeerKey(name)
                -- Recency-merge syncState.peers: when both legacy bare and
                -- canonical qualified forms canonicalize to the same clean key
                -- (the upgrade scenario the v0.30.5 bundle addresses), pairs()
                -- iteration order is undefined so an unconditional write would
                -- nondeterministically let an older snapshot overwrite a newer
                -- one. Mirrors the recency check used for knownPeers below.
                local existingPeer = syncState.peers[clean]
                if not existingPeer or (info.lastSeen or 0) > (existingPeer.lastSeen or 0) then
                    syncState.peers[clean] = {
                        version = info.version,
                        -- The floor rides along because RequestSync's gate
                        -- reads it off the seeded entry, and the peer list
                        -- classifies from it. Without it a seeded post-floor
                        -- peer looks pre-floor (exact match required) until
                        -- their first live HELLO.
                        minSyncVersion = info.minSyncVersion,
                        txCount = info.txCount or 0,
                        lastSeen = info.lastSeen or 0,
                    }
                end
                if clean ~= name then
                    local existing = guildData.knownPeers[clean]
                    if existing then
                        if (info.lastSeen or 0) > (existing.lastSeen or 0) then
                            guildData.knownPeers[clean] = info
                        end
                    else
                        guildData.knownPeers[clean] = info
                    end
                    guildData.knownPeers[name] = nil
                end
            else
                guildData.knownPeers[name] = nil
            end
        end
    end
    self:StartHelloHeartbeat()
end

--- Enable sync at runtime (from UI toggle).
function GBL:EnableSync()
    self.db.profile.sync.enabled = true
    self:RegisterComm(PREFIX, "OnSyncMessage")
    self:RegisterEvent("LOADING_SCREEN_ENABLED", "OnLoadingScreenStart")
    self:RegisterEvent("LOADING_SCREEN_DISABLED", "OnLoadingScreenEnd")
    self:RegisterEvent("PLAYER_REGEN_ENABLED", "OnCombatEnd")
    self:RegisterEvent("PLAYER_REGEN_DISABLED", "OnCombatStart")
    self:StartHelloHeartbeat()
    self:BroadcastHello()
end

--- Start the periodic HELLO heartbeat so peers don't expire while we're online.
-- Cancels any existing heartbeat first (guards against double-init).
function GBL:StartHelloHeartbeat()
    if syncState.helloHeartbeat then
        syncState.helloHeartbeat:Cancel()
    end
    syncState.helloHeartbeat = C_Timer.NewTicker(HELLO_HEARTBEAT_INTERVAL, function()
        if GBL.db.profile.sync.enabled then
            GBL:BroadcastHello()
        end
    end)
end

--- Disable sync at runtime (from UI toggle).
function GBL:DisableSync()
    self.db.profile.sync.enabled = false

    -- Read before the teardown clears them. Every teardown nils both, so no
    -- liveness test is needed beside them (#279).
    local sendTarget = syncState.sendTarget
    local receiveSource = syncState.receiveSource

    -- A preparation in flight has to be told to stop, or it finishes on its
    -- own timer and serves a peer the user has just switched sync off for. It
    -- is checked FIRST because it implies sending: the slot is claimed before
    -- the chain starts, so testing `sending` first would make this arm
    -- unreachable and every live-send case would still pass. Same ordering and
    -- same reason as OnCombatStart.
    --
    -- A live send goes through FinishSending rather than a hand-copied subset
    -- of it (#272, following #202 on the BUSY branch). Without it the whole
    -- retry histogram is discarded unrendered at the next accept, and this is
    -- the session most likely to have one worth reading: someone turning sync
    -- off is usually doing it because a sync is behaving badly. It stays on the
    -- other side of the prep arm because it reports on a send and a preparation
    -- has not made one; reached mid-prep it writes a full "Send complete 0/0
    -- chunks" block plus four statistics lines for a session that never put a
    -- byte on the wire.
    if syncState.prep then
        -- INFO, because _AbortSyncPrep logs at DEBUG and a capture would
        -- otherwise show the BUSY below with no cause in front of it.
        self:AddAuditEntry("Serve preparation for " .. tostring(sendTarget)
            .. " abandoned - sync disabled")
        self:_AbortSyncPrep("sync disabled")
    elseif syncState.sending then
        -- Tagged before FinishSending reads the table. Most of a chunk cycle
        -- has no chunk in flight, so the session's own verdict is passed in
        -- below rather than read back out of the tag.
        self:_TagInFlightChunk("disabledAbort")
        self:FinishSending("sync disabled")
    end

    -- One line for the receive half, taken before the clear because the clear
    -- drops the peer name. It cannot be FinishReceiving (see
    -- _ClearReceiveSession), but what that rules out is the rebuild rather than
    -- the reporting, and every other receive ending says something: without
    -- this a capture shows chunks arriving up to the disable and then nothing,
    -- which reads exactly like the client going quiet.
    if syncState.receiving then
        self:AddAuditEntry("Receive from "
            .. tostring(syncState.receiveSource or "?")
            .. " aborted - sync disabled at chunk " .. syncState.receiveLastChunk
            .. "/" .. syncState.receiveExpected)
    end
    self:_ClearReceiveSession()
    syncState.zonePaused = false
    if syncState.zoneCooldownTimer then
        syncState.zoneCooldownTimer:Cancel()
        syncState.zoneCooldownTimer = nil
    end
    syncState.combatPaused = false
    if syncState.combatCooldownTimer then
        syncState.combatCooldownTimer:Cancel()
        syncState.combatCooldownTimer = nil
    end
    if syncState.helloHeartbeat then
        syncState.helloHeartbeat:Cancel()
        syncState.helloHeartbeat = nil
    end
    self:StopFpsMonitor()
    syncState.peerBusyUntil = {}
    syncState.helloAfterCombat = false
    syncState.capLastTranche = {}
    syncState.lastForcedHelloTime = 0
    syncState.lastHelloReplyHash = {}
    syncState.lastSupersetNudge = {}
    syncState.lastSmallerPull = {}
    syncState.incompatibleReplied = {}

    -- Last, once both sessions are down: a disabled client reads nothing, so
    -- without this a peer serving us works its whole ACK ladder and a peer we
    -- were serving waits out its NACKs (#279).
    self:_SendBusyToPartners("disabled", sendTarget, receiveSource)
end

------------------------------------------------------------------------
-- HELLO broadcast
------------------------------------------------------------------------

--- Broadcast a HELLO message to the guild channel.
-- Includes addon version, protocol version, tx count, and last scan time.
-- Throttled by HELLO_COOLDOWN seconds between broadcasts.
function GBL:BroadcastHello(force)
    if not self.db.profile.sync.enabled then return end

    local now = GetServerTime()
    if not force and now - syncState.lastHelloTime < HELLO_COOLDOWN then return end

    -- During sync: suppress heartbeat broadcasts, but send a keepalive
    -- every ~280s to prevent peer staleness (PEER_STALE_SECONDS = 300).
    -- Forced HELLOs (post-sync, epidemic) bypass this guard.
    if not force and (syncState.sending or syncState.receiving) then
        if now - syncState.lastHelloTime < (PEER_STALE_SECONDS - 20) then return end
        -- Fall through to send keepalive HELLO
    end

    -- Rate-limit forced HELLOs to prevent storms during epidemic propagation
    if force then
        if now - syncState.lastForcedHelloTime < FORCED_HELLO_COOLDOWN then return end
        syncState.lastForcedHelloTime = now
    end

    local guildData = self:GetGuildData()
    if not guildData then return end

    syncState.lastHelloTime = now

    local txCount = #guildData.transactions + #guildData.moneyTransactions
    local dataHash = self:GetDataHash(guildData)

    local msg = self:Serialize({
        type = "HELLO",
        version = self.version,
        minSyncVersion = MIN_SYNC_VERSION,
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
        txCount = txCount,
        dataHash = dataHash,
        lastScanTime = self.lastScanTime or 0,
        accessControl = guildData.accessControl,
        -- Only ride sortAccess on the wire once a GM has configured it
        -- (updatedAt > 0); keeps HELLO lean for guilds with no policy.
        sortAccess = (guildData.sortAccess and (guildData.sortAccess.updatedAt or 0) > 0)
            and guildData.sortAccess or nil,
        -- Advertise only the layout cursor (one timestamp), never the template
        -- itself. A populated layout is several KB; putting it on every HELLO
        -- broadcast would regress sync reliability for the whole guild. Peers
        -- that can sort and see a newer cursor pull the full template via
        -- LAYOUT_REQUEST. Gated on version > 0 (a saved, validated layout).
        layoutUpdatedAt = (guildData.bankLayout and (guildData.bankLayout.version or 0) > 0)
            and guildData.bankLayout.updatedAt or nil,
    })
    msg = compressMessage(msg)

    self:SendCommMessage(PREFIX, msg, "GUILD")
    self:AddAuditEntry("Sent HELLO (tx: " .. txCount
        .. ", hash: " .. dataHash .. ")")

    -- Broadcast-mark: all peers receive this GUILD broadcast, so mark them
    -- as knowing our current hash. Suppresses redundant WHISPER replies.
    for name in pairs(syncState.lastHelloReplyHash) do
        syncState.lastHelloReplyHash[name] = dataHash
    end
end

------------------------------------------------------------------------
-- BUSY backoff
------------------------------------------------------------------------

--- True while a peer's BUSY cooldown is still running.
--
-- Checked at the sites that start a sync on their own initiative, not
-- inside RequestSync: a manual or forced pull is someone asking for it,
-- and refusing that silently would be its own bug.
--
-- This replaces the busyUntil field the pending-peer queue used to carry.
-- With no queue holding a retry, leaving a busy peer alone for a while is
-- the entire backoff, and recovery is their next HELLO.
-- @param name string Peer name in any form
-- @return boolean
function GBL:IsPeerBusy(name)
    local clean = self:CanonicalPeerKey(name)
    return (syncState.peerBusyUntil[clean] or 0) > GetServerTime()
end

------------------------------------------------------------------------
-- HELLO reply
------------------------------------------------------------------------

--- Send a targeted HELLO reply to a specific peer via WHISPER.
-- Used when we receive a broadcast HELLO so the sender discovers us.
-- NOT subject to HELLO_COOLDOWN — targeted replies cannot cascade.
--
-- Returns whether the whisper actually went out. Three paths give up quietly
-- (sync disabled, no guild data, target confirmed offline), and a caller that
-- reports "reply sent" without checking is making a claim it cannot back. The
-- HELLO round line reports reply=send-failed off this, because a round line
-- that lies about a whisper is worse than no round line at all.
-- @param target string Character name to reply to
-- @return boolean true if the whisper was handed to AceComm
function GBL:SendHelloReply(target)
    if not self.db.profile.sync.enabled then return false end

    local guildData = self:GetGuildData()
    if not guildData then return false end

    local txCount = #guildData.transactions + #guildData.moneyTransactions
    local dataHash = self:GetDataHash(guildData)

    local msg = self:Serialize({
        type = "HELLO",
        version = self.version,
        minSyncVersion = MIN_SYNC_VERSION,
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
        txCount = txCount,
        dataHash = dataHash,
        lastScanTime = self.lastScanTime or 0,
        isReply = true,
        accessControl = guildData.accessControl,
        sortAccess = (guildData.sortAccess and (guildData.sortAccess.updatedAt or 0) > 0)
            and guildData.sortAccess or nil,
        layoutUpdatedAt = (guildData.bankLayout and (guildData.bankLayout.version or 0) > 0)
            and guildData.bankLayout.updatedAt or nil,
    })
    msg = compressMessage(msg)

    if not self:SendSyncWhisper(PREFIX, msg, target) then return false end
    self:AddAuditEntry("Sent HELLO reply to " .. target
        .. " (tx: " .. txCount .. ", hash: " .. dataHash .. ")")
    return true
end

------------------------------------------------------------------------
-- Bank layout sync (advertise-and-pull, v0.32.11)
--
-- HELLO carries only layoutUpdatedAt (a cursor). A peer that HasSortAccess and
-- sees a newer cursor sends a LAYOUT_REQUEST; the holder replies with
-- LAYOUT_DATA carrying the full template + stock reserves. No ACK: each HELLO
-- re-advertises the cursor, so a dropped LAYOUT_DATA is re-pulled on the next
-- gossip tick until the receiver's cursor matches. Convergence, not per-message
-- proof (same philosophy as the sort executor).
------------------------------------------------------------------------

--- Send a LAYOUT_REQUEST to a peer, throttled to one in-flight request so a
-- newer cursor seen on several peers' HELLOs does not fan out N requests.
-- @param peer string raw sender name (canonicalized before use)
function GBL:MaybeRequestLayout(peer)
    local now = GetServerTime()
    if now - (syncState.lastLayoutRequestAt or 0) < LAYOUT_REQUEST_THROTTLE then
        return
    end
    local key = self:CanonicalPeerKey(peer)
    local msg = compressMessage(self:Serialize({
        type = "LAYOUT_REQUEST",
        guild = self:GetGuildName(),
    }))
    if self:SendSyncWhisper(PREFIX, msg, key) then
        syncState.lastLayoutRequestAt = now
        self:SyncDebug("Requested bank layout from %s", key)
    end
end

--- Serve our layout to a requester. Not access-gated (the layout is not
-- sensitive and epidemic spread needs any holder to serve), but only sent when
-- we actually have a configured layout to give.
function GBL:HandleLayoutRequest(sender, _data)
    local payload = self.BuildLayoutPayload and self:BuildLayoutPayload()
    if not payload then return end
    local key = self:CanonicalPeerKey(sender)
    local msg = compressMessage(self:Serialize({
        type = "LAYOUT_DATA",
        guild = self:GetGuildName(),
        nchunks = 1,   -- reserved for future chunking; always 1 for now
        chunk = 1,
        bankLayout = payload.bankLayout,
        stockReserves = payload.stockReserves,
    }))
    -- AceComm WHISPER drops payloads over ~WHISPER_SAFE_BYTES. Log the size so a
    -- real layout that exceeds the ceiling is visible (chunking is the fix).
    if #msg > WHISPER_SAFE_BYTES then
        self:SyncWarn("Layout payload for %s is %d B (> %d safe); transfer may drop, chunking needed",
            key, #msg, WHISPER_SAFE_BYTES)
    else
        -- INFO, not DEBUG: the serve size is the only signal for how close a
        -- real layout sits to the whisper ceiling, so it must land in the log
        -- without debug mode on.
        self:SyncInfo("Serving bank layout to %s (%d B)", key, #msg)
    end
    self:SendSyncWhisper(PREFIX, msg, key)
end

--- Adopt a layout payload from a peer (validated, last-writer-wins). Fires
-- GBL_LAYOUT_CHANGED on a real change so an open Sort/Layout tab refreshes.
function GBL:HandleLayoutData(sender, data)
    local key = self:CanonicalPeerKey(sender)
    if not self.AdoptRemoteBankLayout then return end
    local changed, err = self:AdoptRemoteBankLayout(data, key)
    if changed then
        local ts = data.bankLayout and data.bankLayout.updatedAt
        self:SyncInfo("Adopted bank layout from %s (updatedAt=%s)", key, tostring(ts))
        self:SendMessage("GBL_LAYOUT_CHANGED")
    elseif err then
        self:SyncWarn("Rejected bank layout from %s: %s", key, err)
    end
end

------------------------------------------------------------------------
-- Message dispatch
------------------------------------------------------------------------

--- AceComm callback — dispatches incoming sync messages by type.
-- @param prefix string AceComm prefix
-- @param message string Serialized message data
-- @param distribution string Channel type ("GUILD", "WHISPER", etc.)
-- @param sender string Sender character name
function GBL:OnSyncMessage(_prefix, message, distribution, sender)
    if not self.db.profile.sync.enabled then return end

    -- Ignore our own messages. AceComm passes sender as "Name-Realm" in retail
    -- when cross-realm, "Name" or "Name-Realm" inconsistently for same-realm.
    -- CanonicalPeerKey strips realm only when it matches the local realm
    -- (custom logic, not Ambiguate), so own broadcasts always reduce to the
    -- bare name returned by UnitName("player"). For peer-identity keying
    -- elsewhere in this file always use CanonicalPeerKey, never raw
    -- StripRealm: the latter would silently collapse cross-realm same-name
    -- peers in connected-realm guilds.
    local myName = UnitName("player")
    if self:CanonicalPeerKey(sender) == myName then return end

    -- Both of these used to be bare returns, which made a corrupt arrival
    -- indistinguishable from a peer that never spoke. That matters more than it
    -- sounds: AceComm reassembles a multipart message with no sequence numbers
    -- and no completeness check, so losing a middle fragment does not drop the
    -- message, it delivers a truncated one and it lands right here. The byte
    -- count is the diagnostic. How much of a message survived says whether a
    -- route is losing single fragments or whole bursts of them, which is the
    -- difference between two very different fixes.
    local rawBytes = type(message) == "string" and #message or 0

    local decompressed = decompressMessage(message)
    if not decompressed then
        self:SyncWarn("Could not decompress a %s message from %s (%d B); "
            .. "likely a lost or corrupt fragment",
            tostring(distribution), tostring(sender), rawBytes)
        return
    end

    local success, data = self:Deserialize(decompressed)
    if not success or type(data) ~= "table" then
        self:SyncWarn("Could not read a %s message from %s (%d B on the wire, "
            .. "%d B decompressed); likely a lost or corrupt fragment",
            tostring(distribution), tostring(sender), rawBytes, #decompressed)
        return
    end

    local msgType = data.type

    -- Only log non-chunk messages to avoid flooding the audit trail
    if msgType ~= "ACK" and msgType ~= "NACK" and msgType ~= "SYNC_DATA" then
        self:AddAuditEntry("RECV " .. tostring(distribution) .. " from "
            .. tostring(sender) .. " (" .. tostring(msgType) .. ")")
    end

    -- Protocol version gate (only on typed messages that carry the field)
    -- Track outdated peers in the peer list before rejecting their messages,
    -- so they appear in the Online Peers UI as "outdated (no sync)".
    if data.protocolVersion and data.protocolVersion ~= PROTOCOL_VERSION then
        if msgType == "HELLO" then
            local cleanSender = self:CanonicalPeerKey(sender)
            local peerVer = data.version or "?"
            local relation = "peer_behind"
            if peerVer ~= "?" and self:CompareSemver(self.version, peerVer) < 0 then
                relation = "local_behind"
            end
            syncState.peers[cleanSender] = {
                version = peerVer,
                txCount = data.txCount or 0,
                dataHash = data.dataHash,
                lastScanTime = data.lastScanTime or 0,
                lastSeen = GetServerTime(),
                outdated = true,
                versionRelation = relation,
            }
        end
        self:AddAuditEntry("Ignored message from " .. sender
            .. " (protocol v" .. tostring(data.protocolVersion) .. ")")
        return
    end

    -- Guild isolation — reject messages from a different guild
    if data.guild then
        local myGuild = self:GetGuildName()
        if myGuild and data.guild ~= myGuild then
            return
        end
    end

    -- Track peer liveness from ANY valid message, not just HELLO.
    -- Ensures peers appear in the online list even if their HELLO was missed.
    local cleanSender = self:CanonicalPeerKey(sender)
    if syncState.peers[cleanSender] then
        syncState.peers[cleanSender].lastSeen = GetServerTime()
    elseif msgType ~= "HELLO" then
        -- Minimal peer entry — HELLO handler will overwrite with full data
        syncState.peers[cleanSender] = {
            lastSeen = GetServerTime(),
            txCount = 0,
        }
    end

    if msgType == "HELLO" then
        self:HandleHello(sender, data)
    elseif msgType == "SYNC_REQUEST" then
        self:HandleSyncRequest(sender, data)
    elseif msgType == "SYNC_DATA" then
        self:HandleSyncData(sender, data)
    elseif msgType == "ACK" then
        self:HandleAck(sender, data)
    elseif msgType == "NACK" then
        self:HandleNack(sender, data)
    elseif msgType == "BUSY" then
        self:HandleBusy(sender, data)
    elseif msgType == "LAYOUT_REQUEST" then
        self:HandleLayoutRequest(sender, data)
    elseif msgType == "LAYOUT_DATA" then
        self:HandleLayoutData(sender, data)
    elseif msgType == "SYNC_RECEIPT" then
        self:HandleReceipt(sender, data)
    end
end

------------------------------------------------------------------------
-- HELLO handling
------------------------------------------------------------------------

--- Process an incoming HELLO from another guild member.
-- Updates peer list. If their hash differs and autoSync is on, initiates a
-- sync request: whenever they hold as many records or more, and once per
-- interval when they hold fewer (#345).
-- @param sender string Sender name
-- @param data table Deserialized HELLO payload
function GBL:HandleHello(sender, data)
    self:UpdatePeer(sender, data)

    -- One INFO line per processed HELLO, written at whichever exit the round
    -- takes, replacing the arrival line, the hash-compare line and the
    -- per-arm skip and trigger lines. It also carries the three decisions that
    -- used to be DEBUG, which a shared capture could never see at all: Logger
    -- drops DEBUG ahead of the capture tap and AuditCapture rejects it again
    -- unconditionally, so a guildmate's capture of a real stall showed HELLOs
    -- arriving and nothing else, which reads exactly like the whisper never
    -- landing. Folding rather than promoting is what makes this affordable:
    -- per-round cost goes from three entries to one, against a 1000-entry
    -- capture buffer that a single large send already eats 40 percent of.
    -- Issue #90.
    local roundPeer = self:CanonicalPeerKey(sender)
    local roundReply = data.isReply and "n/a" or "pending"
    local roundStats
    local function emitRound(verdict, extra)
        local line = "HELLO round " .. roundPeer
            .. ": verdict=" .. verdict
            .. " reply=" .. roundReply
            .. " peer=v" .. tostring(data.version or "?")
            .. " remote=" .. (data.txCount or 0) .. "tx"
        if roundStats then line = line .. " " .. roundStats end
        if extra then line = line .. " " .. extra end
        self:AddAuditEntry(line)
    end

    -- Accept access control settings if the remote copy is newer
    if data.accessControl and type(data.accessControl) == "table"
        and (data.accessControl.configuredAt or 0) > 0 then
        local gd = self:GetGuildData()
        if gd then
            local localAC = gd.accessControl or {}
            local localTS = localAC.configuredAt or 0
            local remoteTS = data.accessControl.configuredAt or 0
            if remoteTS > localTS then
                gd.accessControl = {
                    rankThreshold = data.accessControl.rankThreshold,
                    restrictedMode = data.accessControl.restrictedMode,
                    configuredBy = data.accessControl.configuredBy,
                    configuredAt = remoteTS,
                }
                self:AddAuditEntry("Updated access control from "
                    .. tostring(data.accessControl.configuredBy)
                    .. " (threshold=" .. tostring(data.accessControl.rankThreshold)
                    .. ", mode=" .. tostring(data.accessControl.restrictedMode) .. ")")
                self:SendMessage("GBL_ACCESS_CONTROL_CHANGED")
            end
        end
    end

    -- Accept the sort-access policy if the remote copy is newer (last-writer-
    -- wins on updatedAt, the timestamp SaveSortAccess stamps). Mirrors the
    -- accessControl merge above. sortAccess gates Sort/Layout tab visibility, so
    -- a GM's grant only takes effect on the granted member once it arrives here.
    if data.sortAccess and type(data.sortAccess) == "table"
        and (data.sortAccess.updatedAt or 0) > 0 then
        local gd = self:GetGuildData()
        if gd then
            local localTS = (gd.sortAccess and gd.sortAccess.updatedAt) or 0
            local remoteTS = data.sortAccess.updatedAt or 0
            if remoteTS > localTS then
                gd.sortAccess = data.sortAccess
                -- Normalize whatever arrived into the canonical two-tier shape
                -- (idempotent; also upgrades a legacy flat policy from an older
                -- peer). updatedAt/updatedBy survive the migration.
                self:MigrateSortAccessShape(gd)
                self:AddAuditEntry("Updated sort access from "
                    .. tostring(data.sortAccess.updatedBy)
                    .. " (updatedAt=" .. tostring(remoteTS) .. ")")
                self:SendMessage("GBL_ACCESS_CONTROL_CHANGED")
            end
        end
    end

    -- Bank layout advertise-and-pull. We only fetch the template if we can
    -- actually use it (HasSortAccess) AND the peer advertises a newer cursor.
    -- Members who cannot sort never request it, so the big payload stays off
    -- the wire for almost everyone. The GM and granted officers converge on
    -- the newest layout; the throttle keeps a single request in flight.
    if data.layoutUpdatedAt and self:HasSortAccess() then
        local gd = self:GetGuildData()
        local localTS = (gd and gd.bankLayout and gd.bankLayout.updatedAt) or 0
        if data.layoutUpdatedAt > localTS then
            self:MaybeRequestLayout(sender)
        end
    end

    -- Version gate (v0.37.0). Everything above this line runs for every peer on
    -- purpose: access control, the sort policy and the layout cursor are guild
    -- settings, and a GM's change has to reach members through a mixed-version
    -- window. Only record exchange is gated.
    --
    -- Placed above the reply block so an incompatible peer is answered once per
    -- session rather than on every heartbeat. They still need one reply to
    -- discover us and log their own refusal; after that the silence is the
    -- point.
    local compatible, refusal = self:IsVersionCompatible(data.version, data.minSyncVersion)
    if not compatible then
        local cleanSender = self:CanonicalPeerKey(sender)
        local explanation = self:DescribeVersionRefusal(
            cleanSender, refusal, data.version, data.minSyncVersion)
        if syncState.peers[cleanSender] then
            syncState.peers[cleanSender].outdated = true
            -- Which side needs to update. Their floor being above our version
            -- settles it directly; otherwise compare the two versions.
            local weAreBehind = (refusal == "local-below-their-floor")
                or (data.version ~= nil
                    and self:CompareSemver(self.version, data.version) < 0)
            syncState.peers[cleanSender].versionRelation =
                weAreBehind and "local_behind" or "peer_behind"
        end

        local told = syncState.incompatibleReplied[cleanSender]
        if not told then
            -- Marked before the send, not after: a whisper that fails is not
            -- worth retrying every heartbeat for the life of the mismatch.
            syncState.incompatibleReplied[cleanSender] = true
            self:SyncWarn(explanation)
            if not data.isReply then
                roundReply = self:SendHelloReply(sender) and "sent" or "send-failed"
            end
        elseif not data.isReply then
            -- The repeat refusal. It used to be DEBUG and so invisible to a
            -- capture, which is how a mixed-version guild looked silent rather
            -- than deliberately quiet. The full explanation stays on the WARN
            -- the first refusal already wrote; the round line carries the code.
            roundReply = "suppressed"
        end
        emitRound("refused-version", "refusal=" .. tostring(refusal))
        return
    end

    -- Reply to broadcast HELLOs so the sender discovers us.
    -- Hash-gated: only reply when our data changed since we last told this peer,
    -- or on first contact. Suppresses O(N²) reply traffic in large guilds.
    -- What the gate did rides out on the round line as reply=, which is what
    -- lets a capture correlate a suppressed reply with the superset skip below.
    if not data.isReply then
        local cleanSenderReply = self:CanonicalPeerKey(sender)
        local gd = self:GetGuildData()
        local currentHash = gd and self:GetDataHash(gd) or 0
        local lastHash = syncState.lastHelloReplyHash[cleanSenderReply]
        if lastHash == nil or currentHash ~= lastHash then
            if syncState.sending or syncState.receiving then
                syncState.helloRepliesDuringSync =
                    (syncState.helloRepliesDuringSync or 0) + 1
                roundReply = "sync-active"
            else
                roundReply = self:SendHelloReply(sender) and "sent" or "send-failed"
            end
            syncState.lastHelloReplyHash[cleanSenderReply] = currentHash
        else
            -- Our data has not changed since we last told this peer. If they
            -- are behind us, this is the silent deadlock: they get no fresh
            -- HELLO, never see we are ahead, and never request, while our
            -- superset check below skips. The nudge there reads this state.
            roundReply = "hash-suppressed"
        end
    end

    local guildData = self:GetGuildData()
    if not guildData then
        emitRound("no-guild-data")
        return
    end

    local localCount = #guildData.transactions + #guildData.moneyTransactions
    local remoteCount = data.txCount or 0

    local localDataHash = data.dataHash and self:GetDataHash(guildData) or nil

    roundStats = "local=" .. localCount .. "tx"
        .. " hash=" .. tostring(localDataHash or "none")
        .. "/" .. tostring(data.dataHash or "none")

    -- The bucket count rides along only when the map is already built. It is
    -- a diagnostic and nothing reads it to make a decision, but computing one
    -- walks every record, and an inbound HELLO is the worst place to pay that:
    -- during a receive the count moves with every stored chunk, so the cache
    -- misses every time and the walk lands on the busiest client in the guild.
    -- That is the same recompute-per-HELLO the #115 watchdog trail ran through.
    local warmBuckets = self:PeekBucketHashes(guildData)
    if warmBuckets then
        local bucketCount = 0
        for _ in pairs(warmBuckets) do bucketCount = bucketCount + 1 end
        roundStats = roundStats .. " buckets=" .. bucketCount
    end

    -- Fast path: skip when datasets are identical (hash + count match)
    if localDataHash and data.dataHash == localDataHash and localCount == remoteCount then
        emitRound("identical")
        return
    end

    -- Determine if sync is needed
    local shouldSync = false
    local syncReason
    if localDataHash and data.dataHash ~= localDataHash then
        if localCount > remoteCount then
            -- We have strictly more records, so the peer will request from
            -- us. That says which side holds more, not that we hold every
            -- record they do, and a store that never asks anyone smaller never
            -- gets a record only they hold (#345), so after the nudge below
            -- the store nobody is ahead of pulls from them too, once per
            -- interval. The correlation a stall diagnosis needs is on the
            -- round line: verdict
            -- superset-skip together with reply=hash-suppressed, and no
            -- SYNC_REQUEST following from this peer, is the silent hash-gate
            -- deadlock confirmed.
            --
            -- That pairing is also what the nudge reads. We are ahead, our
            -- data is stable, so the hash gate stopped telling this peer we
            -- are ahead and they never ask. Re-sending the reply (throttled
            -- per peer) drives their shouldSync path, so it is a real pull
            -- trigger rather than discovery. Only the hash-unchanged case
            -- qualifies: reply=sent already pinged them this round, and
            -- sync-active means we are mid-session anyway.
            local nudged = false
            if roundReply == "hash-suppressed" then
                local nudgeKey = roundPeer
                local nudgeNow = GetServerTime()
                if nudgeNow - (syncState.lastSupersetNudge[nudgeKey] or 0)
                        >= SUPERSET_NUDGE_THROTTLE then
                    -- Throttle stamps either way: a peer we could not reach is
                    -- not worth retrying every heartbeat. The verdict and the
                    -- audit line only claim a nudge that actually went out.
                    syncState.lastSupersetNudge[nudgeKey] = nudgeNow
                    if self:SendHelloReply(sender) then
                        nudged = true
                        self:AddAuditEntry("Nudged behind peer " .. nudgeKey
                            .. " to pull (superset, hash-gate bypass)")
                    end
                end
            end
            -- The pull keeps the nudge: the peer is behind us either way, and
            -- its own check after serving us never runs when the serve is
            -- empty, refused or lost. A round where the pull does not go stays
            -- the round it was and does not spend the interval.
            if smallerPeerPullDue(self, roundPeer, remoteCount, localCount) then
                -- Stamped whether or not the request leaves, as the nudge is.
                syncState.lastSmallerPull[roundPeer] = GetServerTime()
                emitRound("requested", "trigger=smaller-peer"
                    .. (nudged and " nudge=sent" or ""))
                self:RequestSync(sender, guildData.syncState.lastSyncTimestamp or 0)
                return
            end
            emitRound(nudged and "superset-nudge" or "superset-skip")
            return
        end
        -- Hashes differ and peer has equal or more records — request sync
        shouldSync = true
        -- Hyphenated because it ships inside a space-delimited key=value line.
        syncReason = "hash-mismatch"
    elseif not data.dataHash and remoteCount > localCount then
        -- No hash support (old version) — fall back to count comparison
        shouldSync = true
        syncReason = "count-no-hash"
    end

    if shouldSync and not syncState.receiving and self.db.profile.sync.autoSync then
        -- A peer who just told us they were busy is left alone until their
        -- cooldown runs out. Nothing holds a retry for us; their next HELLO
        -- brings the opportunity back.
        if self:IsPeerBusy(sender) then
            emitRound("busy-cooldown")
        elseif InCombatLockdown and InCombatLockdown() then
            -- Defer sync if in combat to avoid FPS impact. The opportunity
            -- is not stored; combat end re-advertises and the pairing comes
            -- back around through the usual HELLO exchange.
            syncState.helloAfterCombat = true
            emitRound("combat-deferred")
        elseif isSyncPaused() then
            -- Combat and zone pauses outlive their triggers by a cooldown, so
            -- this arm covers the window where the lockdown check above is
            -- already false. It sits after that check so a HELLO arriving in
            -- combat still takes the defer arm and sets helloAfterCombat.
            emitRound(syncState.zonePaused and "paused-zone" or "paused-combat")
        else
            -- Requested inline. The deferral this used to sit behind bought
            -- nothing BUSY does not already buy, and its callback re-checked
            -- five conditions that could each drop the request with nothing
            -- logged, which is invisible in a capture.
            emitRound("requested", "trigger=" .. syncReason)
            self:RequestSync(sender, guildData.syncState.lastSyncTimestamp or 0)
        end
    else
        local verdict
        if not shouldSync then
            verdict = "no-sync-needed"
        elseif syncState.receiving then
            -- Dropped rather than queued. They re-advertise on their own
            -- heartbeat, and we answer it once this session is done.
            verdict = "receiving"
        else
            verdict = "autosync-off"
        end
        emitRound(verdict, verdict == "receiving"
            and ("from=" .. (syncState.receiveSource or "?")) or nil)
    end
end

------------------------------------------------------------------------
-- Payload helpers
------------------------------------------------------------------------

-- For peer identity, all sites below call GBL:CanonicalPeerKey (Core.lua):
-- bare for same-realm, realm-qualified for cross-realm (custom local-realm-
-- only strip; deliberately not Ambiguate("guild") which would over-strip in
-- connected-realm guilds). GBL:StripRealm is reserved for genuine bare-name
-- use cases (recentWhisperTargets chat-suppression, UI filter inputs).

--- Re-canonicalize peer-state keys in place across syncState.peers and
-- guildData.knownPeers. Idempotent. Used to clean up stale entries written
-- by an earlier code path (or by InitSync's seed loop running before the
-- roster cache was warm), so that current-canonical state reflects the
-- current CanonicalPeerKey output. Called by Core.lua's GUILD_ROSTER_UPDATE
-- handler after BuildRosterCache, and from InitSync's seed loop via the
-- inline rewrite there.
function GBL:ConsolidatePeerKeys()
    local guildData = self:GetGuildData()
    if not guildData then return end

    local function reKey(t)
        if type(t) ~= "table" then return end
        local rawKeys = {}
        for k in pairs(t) do rawKeys[#rawKeys+1] = k end
        for _, name in ipairs(rawKeys) do
            local info = t[name]
            if info then
                local clean = self:CanonicalPeerKey(name)
                if clean ~= name then
                    local existing = t[clean]
                    if existing then
                        if (info.lastSeen or 0) > (existing.lastSeen or 0) then
                            t[clean] = info
                        end
                    else
                        t[clean] = info
                    end
                    t[name] = nil
                end
            end
        end
    end

    reKey(syncState.peers)
    reKey(guildData.knownPeers)
end

--- Strip reconstructable fields from a transaction record for sync.
-- Removes itemLink (large, reconstructable from itemID) to reduce payload.
-- Returns a shallow copy — does not mutate the original record.
-- @param record table Transaction record
-- @return table Stripped copy
local function stripForSync(record)
    local copy = {}
    for k, v in pairs(record) do
        copy[k] = v
    end
    -- Strip reconstructable/derivable fields to maximize records per chunk
    copy.itemLink = nil      -- large, reconstructable from itemID
    copy.category = nil      -- derivable from classID + subclassID
    copy.tabName = nil       -- derivable from tab number (backfilled on bank open)
    copy.destTabName = nil   -- derivable from destTab number
    copy.scanTime = nil      -- receiver sets receipt time
    copy.scannedBy = nil     -- receiver knows the sender
    copy._occurrence = nil   -- embedded in the id string already
    return copy
end

--- Estimate the serialized byte size of a single record.
-- Conservative upper bound matching AceSerializer output.
-- Does NOT call Serialize() — safe for tests and fast for large batches.
-- @param record table A stripped transaction record
-- @return number Estimated byte count
local function estimateRecordBytes(record)
    local bytes = 6  -- table wrapper overhead (^T ... ^t)
    for k, v in pairs(record) do
        bytes = bytes + #tostring(k) + 3     -- key + delimiters
        bytes = bytes + #tostring(v) + 3     -- value + delimiters
    end
    return bytes
end

--- Serialized length of a string once AceSerializer has escaped it.
-- Records cannot contain these characters, which is why estimateRecordBytes
-- gets away with a raw length. Guild names can: "Knights of the Round" costs
-- three extra bytes, and the envelope carries one on every chunk.
-- @param s string
-- @return number Length after escaping
local function escapedLength(s)
    s = tostring(s or "")
    local extra = 0
    for i = 1, #s do
        local b = s:byte(i)
        -- AceSerializer doubles space, control codes, ^ and ~
        if b == 32 or b < 32 or b == 94 or b == 126 then
            extra = extra + 1
        end
    end
    return #s + extra
end

--- Estimate the serialized byte size of one event count entry.
-- The same arithmetic as estimateRecordBytes, for a keyed nested table. The
-- eventCounts table's own wrapper belongs to the envelope, not to any entry, so
-- summing this over entries bounds the map without counting a wrapper per item.
-- @param baseHash string The entry key (a record id with its occurrence removed)
-- @param entry table { count=N, asOf=T }
-- @return number Estimated byte count
local function estimateEventCountBytes(baseHash, entry)
    local bytes = #tostring(baseHash) + 3    -- key + delimiters
    bytes = bytes + 6                        -- nested table wrapper
    for k, v in pairs(entry or {}) do
        bytes = bytes + #tostring(k) + 3
        bytes = bytes + #tostring(v) + 3
    end
    return bytes
end

--- Estimate the serialized byte size of a SYNC_DATA envelope carrying nothing.
-- Computed once per send and reserved from the chunk target, so what the packer
-- fills is the room a message actually has left. The field names are fixed and
-- so is the type string; the guild name is measured escaped.
--
-- chunk and totalChunks get a fixed five-digit allowance because the real
-- totalChunks is unknowable until packing has finished, and packing is what
-- this number governs. Five digits covers any sync this addon can produce.
-- @param guildName string
-- @return number Estimated byte count
local function estimateEnvelopeBytes(guildName)
    local bytes = 6  -- table wrapper overhead
    local function field(key, valueLength)
        bytes = bytes + #key + 3 + valueLength + 3
    end
    field("type", #"SYNC_DATA")
    field("chunk", 5)
    field("totalChunks", 5)
    field("protocolVersion", #tostring(PROTOCOL_VERSION))
    field("guild", escapedLength(guildName))
    -- The session cap's leftover count. It rides only the final chunk, but
    -- the allowance is permanent: the budget has to hold for every chunk,
    -- and the final one is not knowable while packing.
    field("remaining", 5)
    -- The three payload containers, each an empty table wrapper of its own.
    field("transactions", 6)
    field("moneyTransactions", 6)
    field("eventCounts", 6)
    return bytes
end

-- Every transaction type the addon records. A type outside this set is
-- transit damage, not a record from a newer version: adding a type would be a
-- compatibility break needing a floor raise, so it cannot arrive unannounced.
local VALID_RECORD_TYPES = {
    deposit = true, withdraw = true, move = true,
    repair = true, buyTab = true, depositSummary = true,
}

-- Fields whose type is known. Anything not named here passes through untouched:
-- that forward tolerance is what makes adding a field free, and a whitelist here
-- would turn every future field into a break. See #68.
local NUMERIC_RECORD_FIELDS = {
    "itemID", "count", "tab", "destTab", "classID", "subclassID",
    "amount", "timestamp",
}
local STRING_RECORD_FIELDS = { "type", "player", "id" }

--- Recompute an item record's classID and subclassID from its itemID.
--
-- 195 of the 223 corrupted records measured in DATA-MODEL.md section 8 lost
-- only subclassID, which is derivable from itemID through the same call
-- CreateTxRecord uses (src/Ledger.lua). Rejecting them would discard
-- recoverable data, so repair runs before validation rather than after.
--
-- @param record table Record being taken in, mutated in place
-- @return boolean true if anything was repaired
function GBL:RepairSyncRecordItemFields(record)
    if type(record.itemID) ~= "number" then return false end
    if type(record.classID) == "number" and type(record.subclassID) == "number" then
        return false
    end
    if not (C_Item and C_Item.GetItemInfoInstant) then return false end

    local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(record.itemID)
    record.classID = classID or 0
    record.subclassID = subclassID or 0
    -- The category was derived from the fields we just replaced.
    record.category = self:CategorizeItem(record.classID, record.subclassID)
    return true
end

--- Check an incoming record's shape before anything reads its fields.
--
-- Runs first, not last. Two of these checks are unreachable from the bottom of
-- reconstructSyncRecord: a non-number timestamp is silently replaced by receipt
-- time (IsValidTimestamp tests the type), which files the record in the wrong
-- bucket forever, and a non-string id crashes the id:match calls outright.
--
-- @param record table Record received via sync
-- @return boolean ok
-- @return string|nil field The field that failed, for the reject counter
local function validateSyncRecord(record)
    for _, field in ipairs(STRING_RECORD_FIELDS) do
        if record[field] ~= nil and type(record[field]) ~= "string" then
            return false, field
        end
    end
    for _, field in ipairs(NUMERIC_RECORD_FIELDS) do
        if record[field] ~= nil and type(record[field]) ~= "number" then
            return false, field
        end
    end

    if not record.type or record.type == "" then return false, "type" end
    if not VALID_RECORD_TYPES[record.type] then return false, "type" end
    if not record.player or record.player == "" then return false, "player" end

    -- Exactly one of itemID / amount, the discriminator buildPrefix already
    -- uses. A record with neither takes the money branch and collides with
    -- every other such record from the same player, type and hour; a record
    -- with both is not a shape this addon produces.
    local hasItem = record.itemID ~= nil
    local hasAmount = record.amount ~= nil
    if hasItem == hasAmount then return false, "itemID/amount" end

    return true
end

--- Restore fields stripped by stripForSync on received records.
-- Called on each record before StoreTx/StoreMoneyTx during sync receive.
-- Must be resilient to any combination of missing fields — the sender
-- may be running any past or future addon version.
-- Guarantees after return: record.id, record.timestamp, record.scanTime,
-- record.scannedBy are always non-nil.
-- @param record table Transaction record received via sync
-- @param sender string Name of the peer who sent this record
-- @return boolean accepted
-- @return string|nil field The field that failed validation, when rejected
-- The third return says the timestamp was replaced with the receipt time,
-- which is the only place that happens on the sync path: StoreTx runs the
-- same check downstream of here and so can never see an invalid one
-- (#215). GBL:_RestockOnRecordStored needs it, because it compares the
-- timestamp against a purchase time and a receipt time always passes.
local function reconstructSyncRecord(record, sender)
    -- 0. Repair, then validate, before anything below reads a field.
    GBL:RepairSyncRecordItemFields(record)
    local valid, badField = validateSyncRecord(record)
    if not valid then return false, badField end

    -- 1. Ensure timestamp exists (needed for id computation below)
    --    Priority: explicit timestamp → recover from id → fallback to now
    if not record.timestamp and record.id then
        local timeSlot = record.id:match("(%d+):?%d*$")
        if timeSlot then
            record.timestamp = tonumber(timeSlot) * 3600
        end
    end
    local timestampRewritten = false
    if not record.timestamp then
        record.timestamp = GetServerTime()
        timestampRewritten = true
    end
    -- Guard against epoch-0 from ID recovery (timeSlot 0 * 3600 = 0)
    if not GBL:IsValidTimestamp(record.timestamp) then
        record.timestamp = GetServerTime()
        timestampRewritten = true
    end

    -- 2. Ensure id exists (needed for dedup)
    --    Priority: explicit id → compute from fields
    if not record.id then
        record.id = GBL:ComputeTxHash(record) .. ":0"
    end

    -- 3. Restore _occurrence from id suffix (format: "baseHash:N")
    record._occurrence = tonumber(record.id:match(":(%d+)$")) or 0

    -- 4. Restore category from classID + subclassID (item records only)
    if record.itemID and record.classID then
        record.category = GBL:CategorizeItem(record.classID, record.subclassID or 0)
    end

    -- 5. Set scanTime to receipt time; mark sync origin
    record.scanTime = GetServerTime()
    record.scannedBy = "sync:" .. GBL:ResolvePlayerName(sender or "unknown")
    -- tabName/destTabName intentionally left nil — BackfillTabNames fills them

    -- 6. Ensure player name is realm-qualified
    record.player = GBL:ResolvePlayerName(record.player)
    return true, nil, timestampRewritten
end

------------------------------------------------------------------------
-- Wire-contract test seams
--
-- The record codec is two file-local functions, so nothing outside this file
-- could reach it and the wire format went untested for the project's whole
-- life (docs/DATA-MODEL.md section 9). These three wrappers exist so
-- spec/wire_contract_spec.lua can pin the format against the real
-- AceSerializer instead of the pass-through mock. No production caller.
------------------------------------------------------------------------

--- @see stripForSync
function GBL:_StripForSync(record)
    return stripForSync(record)
end

--- @see reconstructSyncRecord
function GBL:_ReconstructSyncRecord(record, sender)
    return reconstructSyncRecord(record, sender)
end

--- @see estimateRecordBytes
function GBL:_EstimateRecordBytes(record)
    return estimateRecordBytes(record)
end

--- @see estimateEventCountBytes
function GBL:_EstimateEventCountBytes(baseHash, entry)
    return estimateEventCountBytes(baseHash, entry)
end

--- @see estimateEnvelopeBytes
function GBL:_EstimateEnvelopeBytes(guildName)
    return estimateEnvelopeBytes(guildName)
end

------------------------------------------------------------------------
-- Sync request / response
------------------------------------------------------------------------

--- Build and whisper one SYNC_REQUEST.
-- Split out of RequestSync so the retry that fires when nothing comes back can
-- put the identical payload on the wire without re-entering the receive-state
-- setup, and so only one place knows the request's shape.
--
-- The manifest is what keeps this message small. It used to carry one entry per
-- 6-hour bucket over the guild's whole history, which crossed AceComm's whisper
-- reliability ceiling at around 230 buckets and then kept growing, so requests
-- from a peer with a long history simply stopped arriving.
-- @param target string Target player name
-- @param sinceTimestamp number Only request transactions after this time
-- @return boolean true when the whisper was handed to AceComm
function GBL:SendSyncRequestTo(target, sinceTimestamp)
    local guildData = self:GetGuildData()
    local bucketHashes = guildData and self:GetBucketHashes(guildData) or nil
    -- nil in, nil out: a request with no bucketHashes key at all is what puts
    -- the serving side onto its sinceTimestamp fallback.
    local detail, spans = self:BuildRequestManifest(bucketHashes)

    local msg = self:Serialize({
        type = "SYNC_REQUEST",
        sinceTimestamp = sinceTimestamp,
        bucketHashes = detail,
        spans = spans,
        -- The serving side gates on these: a request reaching HandleSyncRequest
        -- never passed through HandleHello, so this is the only version signal
        -- the holder gets before handing over records.
        version = self.version,
        minSyncVersion = MIN_SYNC_VERSION,
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
    })
    msg = compressMessage(msg)

    local msgBytes = #msg
    if msgBytes > WHISPER_SAFE_BYTES then
        -- The manifest is bounded, so this should never fire. If it does, the
        -- request is back to being dropped on lossy routes with nothing to say
        -- so, which is the failure this whole shape exists to end.
        self:SyncWarn("SYNC_REQUEST to %s is %d B (> %d safe); the manifest "
            .. "should have bounded this", target, msgBytes, WHISPER_SAFE_BYTES)
    end

    if not self:SendSyncWhisper(PREFIX, msg, target) then return false end

    local detailCount = 0
    if detail then
        for _ in pairs(detail) do detailCount = detailCount + 1 end
    end
    self:AddAuditEntry("Requesting sync from " .. target
        .. " (since " .. sinceTimestamp
        .. ", " .. detailCount .. " detail bucket(s), "
        .. (spans and #spans or 0) .. " span(s)"
        .. ", " .. msgBytes .. " bytes)")
    return true
end

--- Zero every per-session receive counter, and the flag saying we asked for
-- the session. The one writer, because there were four reset sites carrying
-- four different subsets of this list: RequestSync set all of it (three
-- fields twice), FinishReceiving's teardown set all of it, HandleBusy left
-- the six per-type and reject counters standing, and HandleSyncData's
-- auto-bootstrap reset two fields. So a session that ended through BUSY or a
-- missed abort handed its item, money and reject counts to the next one, and
-- the Redundancy line reported them as that session's. Harmless-looking while
-- the figure stayed in one client's log; since #237 it crosses the wire and
-- is read by the peer that served the records, so it had to be fixed before
-- the receipt could mean anything.
local function clearReceiveCounters()
    syncState.receiveExpected = 0
    syncState.receiveGot = 0
    syncState.receiveLastChunk = 0
    syncState.receiveRepeats = 0
    syncState.receiveStored = 0
    syncState.receiveDuped = 0
    syncState.receiveItemStored = 0
    syncState.receiveItemDuped = 0
    syncState.receiveMoneyStored = 0
    syncState.receiveMoneyDuped = 0
    syncState.receiveItemRejected = 0
    syncState.receiveMoneyRejected = 0
    syncState.receiveRejectFields = {}
    syncState.receiveRemaining = nil
    syncState.receiveNormalized = 0
    syncState.receiveRequested = false
end

--- Drop the receive session's state.
--
-- One writer, so no teardown can half-clear it, across FOUR call sites.
-- FinishReceiving's own teardown and HandleBusy's receive branch held
-- byte-identical copies; the sync disable cleared `receiving` alone and left
-- the counters, the source and the start time answering for a session that had
-- ended; and ResetSyncState held a divergent copy, clearing five counters and
-- leaving the six per-type and reject ones standing, which is #237's shape at
-- a site that fix did not reach. That is #122's receive half. Since #320
-- HandleBusy reaches it only for a receive no chunk has reached; one with
-- chunks ends through FinishReceiving, as the NACK ladder's abort does.
--
-- It deliberately is NOT FinishReceiving. That function reports on the session
-- and then calls RefreshUI, which for the Sync tab is a ReleaseChildren
-- rebuild, and DisableSync is reached from the Enable Sync checkbox callback,
-- which goes on to render a container it captured before the toggle. Routing
-- the disable through it would release the widgets the running callback still
-- holds. The cost of not doing so is that a user-aborted receive writes no
-- redundancy figures.
function GBL:_ClearReceiveSession()
    if syncState.receiveTimer then
        syncState.receiveTimer:Cancel()
        syncState.receiveTimer = nil
    end
    syncState.receiving = false
    syncState.receiveSource = nil
    clearReceiveCounters()
    syncState.receiveStartTime = 0
    syncState.receiveNackCount = 0
    syncState.receiveSinceTimestamp = 0
end

--- Send a SYNC_REQUEST to a specific peer.
-- @param target string Target player name
-- @param sinceTimestamp number Only request transactions after this time
function GBL:RequestSync(target, sinceTimestamp)
    if syncState.receiving then return end

    -- Not every caller has passed HELLO's gate: the bidirectional check
    -- after a send reaches here on its own, and so does a manual pull. This
    -- is one of the three doors the version floor is checked at, and the
    -- only one with no HELLO behind it.
    -- Only refuse on a peer we actually know: an entry with no version yet
    -- (created by non-HELLO traffic) is left to the HELLO path to resolve.
    local peerInfo = syncState.peers[self:CanonicalPeerKey(target)]
    if peerInfo and peerInfo.version then
        local compatible, reason =
            self:IsVersionCompatible(peerInfo.version, peerInfo.minSyncVersion)
        if not compatible then
            self:SyncWarn("Not requesting. " .. self:DescribeVersionRefusal(
                self:CanonicalPeerKey(target), reason,
                peerInfo.version, peerInfo.minSyncVersion))
            return
        end
    end

    syncState.receiving = true
    syncState.receiveSource = self:CanonicalPeerKey(target)
    clearReceiveCounters()
    -- We asked for this one, which is what earns it a receipt at the end.
    syncState.receiveRequested = true
    syncState.receiveStartTime = GetServerTime()

    sinceTimestamp = sinceTimestamp or 0
    syncState.receiveSinceTimestamp = sinceTimestamp

    if not self:SendSyncRequestTo(target, sinceTimestamp) then
        self:SyncError("Target offline, aborting sync request to " .. target)
        self:FinishReceiving(target)
        return
    end
    self:SendMessage("GBL_SYNC_STARTED", target)

    -- Request timeout — NACK with backoff, then abort after MAX_NACK_RETRIES
    syncState.receiveNackCount = 0
    self:ScheduleReceiveTimeout()
end

------------------------------------------------------------------------
-- Sliced serve preparation (#115)
------------------------------------------------------------------------

-- Answering a SYNC_REQUEST used to do everything between accepting it and the
-- first chunk in a single execution slice: bucket hashes over the whole
-- history, the manifest diff, a collect that copied every matching record, two
-- sorts over those copies, a walk across every eventCounts entry, then chunk
-- packing. On a client with a five-figure history that is enough work for WoW's
-- script watchdog to kill the call outright, and it dies before any chunk goes
-- out, so the requester's retry dies the same way. The client is not slow at
-- serving, it is permanently incapable of it, and silently.
--
-- The same work now runs across frames on a zero-delay timer chain with a
-- per-tick record budget. What reaches the wire is unchanged, including the
-- order records leave in, which is pinned by a characterization spec written
-- against the synchronous version before any of this moved.
--
-- Mutation tolerance: rescan and intake append at the array tail, so a walk
-- holding a cursor can miss a late arrival, and a receive running beside the
-- preparation can rewrite record ids underneath it. Neither can lose data or
-- diverge, because the receiver dedups by id: the worst case is a record
-- riding the next session instead of this one, or a redundant one the far side
-- drops. No locking, and none needed. What a rewrite must not do is reach the
-- shared cache, so each one resets it and the walk then declines to stamp its
-- map (#330). The same reset tells the first stage its walk is no longer
-- worth serving on, and tells the two later stages that read the map, the
-- demote decision and the tranche, to read the records instead (#342). A pass
-- that moves records has to reset for that reason, and the cleanup, which
-- used to move them while removing nothing, now leaves such an array alone.
--
-- The reset does not reach the collect. Stage 3 holds a cursor of its own and
-- its groups hold records by reference, so a pass that removes records
-- mid-collect can put one in a group twice, miss one, or leave a removed one
-- in the send. That is the tolerance above and nothing more: the receiver
-- drops a repeat, a missed record rides the next session, and a record removed
-- here is removed there by the same counts or the same twin check.

local prepStages = {}
local prepStep  -- forward declaration; the watchdog and the accept both call it

--- Cancel a preparation's watchdog and drop its state, leaving the send alone.
-- Used when the preparation succeeded and handed off to SendNextChunk, where
-- clearing `sending` would abort the very send that just started.
function GBL:_ClearSyncPrep()
    local prep = syncState.prep
    if not prep then return end
    if prep.watchdog and prep.watchdog.Cancel then
        prep.watchdog:Cancel(prep.watchdog)
    end
    syncState.prep = nil
end

--- Abandon a preparation in flight and release the send slot.
--
-- One helper behind all the teardown paths, so none of them can half-clear the
-- state the way five hand-copied field lists eventually would. Dropping the
-- prep is what makes any hop already scheduled from the dead chain a no-op
-- when it fires (prepStep returns on a missing prep before touching anything):
-- there are no timer handles to cancel, because C_Timer.After returns nothing
-- in the real client. The token bump is belt and braces on top of that.
--
-- It clears the whole send field set rather than just the slot, because leaving
-- a field behind here would be a difference nobody went looking for. Mid-prep
-- most of them are already zero; the send has not started. **It cannot become
-- FinishSending, which is the one thing to know about it**: that function reports
-- on a send, and a preparation has not made one, so calling it here would write
-- a full `Send complete 0/0 chunks` block plus four statistics lines for a
-- session that never put a byte on the wire. That is why this list stays a
-- separate list rather than being folded into the teardown #202 sent the BUSY
-- abort to, and why the eight fields here are eight and not fourteen: the other
-- six are per-chunk figures the first chunk has not written yet. Its original
-- justification named the hand-written clear in HandleBusy that #202 deleted, so
-- it now stands on the mid-prep boundary alone.
-- @param reason string Short description for the log line
function GBL:_AbortSyncPrep(reason)
    local prep = syncState.prep
    if not prep then return end
    syncState.prepToken = (syncState.prepToken or 0) + 1
    self:_ClearSyncPrep()
    syncState.sending = false
    syncState.sendTarget = nil
    syncState.sendChunks = {}
    syncState.sendChunkIndex = 0
    syncState.sendRetryCount = 0
    syncState.sendStartTime = 0
    syncState.sendTotalRecords = 0
    syncState.sendRemainingBuckets = 0
    self:StopFpsMonitor()
    self:SyncDebug("Serve prep for %s abandoned: %s",
        tostring(prep.target), tostring(reason))
end

-- Whether the records this preparation holds, rather than its bucket map, are
-- what describe a bucket (#342). True once a hash cache reset has landed since
-- the map was taken, and only on the bucket path. There the collect holds every
-- record of each differing bucket by reference, so their ids give the bucket's
-- hash as it stands now. On the time-filtered path a group is part of a bucket,
-- and the map, overtaken or not, is the only whole-bucket hash there is.
local function mapOvertaken(self, prep)
    return prep.diffDays ~= nil
        and prep.bucketsGeneration ~= self:_HashCacheGeneration()
end

-- 1. Bucket hashes. Free when the cache is already current, otherwise the same
--    walk ComputeBucketHashes does, a slice at a time, stamping the cache on
--    the way past so the work is not thrown away, unless a reset landed after
--    the walk began (#330).
--
--    A walk that reset overtook is dropped here and started again (#342): it
--    has read an id since rewritten, or an array since rewritten under its
--    cursor, and a diff made from it offers buckets the requester matches and
--    can miss ones it lacks. Nothing moves the generation inside a tick, so
--    the check sits where a tick picks the walk up. Bounded, and past the
--    bound the serve goes ahead on the walk it has, as it did before.
--
--    Whenever there is no walk, or the walk is overtaken, the cache is asked
--    first, on every tick and with restarts left or not: a map something has
--    warmed since the reset is current and costs one comparison.
--
--    `bucketsGeneration` is the generation the map belongs to, for the two
--    later stages that read the map (mapOvertaken).
prepStages[1] = function(self, prep, budget)
    if prep.localBuckets then return 0, true end

    local scan = prep.bucketScan
    if not scan or scan.generation ~= self:_HashCacheGeneration() then
        local fresh = self:_FreshBucketHashes(prep.guildData)
        if fresh then
            prep.localBuckets = fresh
            prep.bucketsGeneration = self:_HashCacheGeneration()
            prep.bucketScan = nil
            return 0, true
        end
        if not scan then
            prep.bucketScan = self:StartBucketHashScan(prep.guildData)
        elseif not prep.walkOvertaken then
            if prep.walkRestarts < SYNC_PREP_WALK_RESTARTS then
                prep.walkRestarts = prep.walkRestarts + 1
                prep.bucketScan = self:StartBucketHashScan(prep.guildData)
            else
                -- Said once; the walk then carries on as walked, and the
                -- cache is still asked on each tick it has left.
                prep.walkOvertaken = true
                self:AddAuditEntry(("Bucket walk for %s overtaken after %d restart(s),"
                    .. " serving on it as walked"):format(
                    tostring(prep.target), prep.walkRestarts))
            end
        end
    end

    local spent, done =
        self:StepBucketHashScan(prep.guildData, prep.bucketScan, budget)
    if done then
        prep.localBuckets = prep.bucketScan.buckets
        prep.bucketsGeneration = prep.bucketScan.generation
        prep.bucketScan = nil
    end
    return spent, done
end

-- 2. Manifest diff and span folds. Bounded by the manifest rather than by the
--    history: 50 detail buckets and 8 spans however far back the records go,
--    so this is one tick's work at any depth.
prepStages[2] = function(self, prep, _budget)
    local data = prep.data
    local localBuckets = prep.localBuckets

    if not data.bucketHashes then
        -- Fallback: old-style sinceTimestamp filtering (no bucket hashes from
        -- the requester). diffDays stays nil, which the collect reads as
        -- "filter by time instead".
        local sinceTimestamp = data.sinceTimestamp or 0
        local gd = prep.guildData
        local totalLocal = #gd.transactions + #gd.moneyTransactions
        self:AddAuditEntry("No bucket hashes in request - falling back to sinceTimestamp="
            .. sinceTimestamp .. " (local has " .. totalLocal .. " total tx)")
        return 1, true
    end

    -- Bucket-filtered sync: only send records from buckets that differ. Since
    -- the hierarchical manifest, a request describes its recent window bucket
    -- by bucket and everything older as a handful of coarse spans, so a bucket
    -- is judged by whichever of the two covers it.
    local diffDays = {}
    local totalLocalDays = 0
    local totalRemoteDays = 0
    local matchingDays = 0

    for _ in pairs(localBuckets) do totalLocalDays = totalLocalDays + 1 end
    for _ in pairs(data.bucketHashes) do totalRemoteDays = totalRemoteDays + 1 end

    -- Fold our own buckets over each declared span once, up front. A span that
    -- matches clears every bucket inside it in one comparison; a span that
    -- differs offers all of them, because the fold says something in the range
    -- moved but not what (drilling down would cost a round trip, and the
    -- session cap already bounds what one session hands over).
    local spans = {}
    local differingSpans = 0
    if type(data.spans) == "table" then
        for _, span in ipairs(data.spans) do
            if type(span) == "table" and type(span.s) == "number"
                and type(span.e) == "number" and type(span.h) == "number" then
                local differs =
                    self:FoldBucketRange(localBuckets, span.s, span.e) ~= span.h
                if differs then differingSpans = differingSpans + 1 end
                spans[#spans + 1] = { s = span.s, e = span.e, differs = differs }
            end
        end
    end

    for dayKey, localHash in pairs(localBuckets) do
        local covering
        for i = 1, #spans do
            if dayKey >= spans[i].s and dayKey <= spans[i].e then
                covering = spans[i]
                break
            end
        end

        if covering then
            if covering.differs then
                diffDays[dayKey] = true
            else
                matchingDays = matchingDays + 1
            end
        elseif localHash ~= (data.bucketHashes[dayKey] or 0) then
            -- Not covered by any span, so it is either in the requester's
            -- detail window or older than anything it declared. Both cases
            -- take the comparison this line has always made: a bucket the
            -- requester never mentioned reads as hash 0 and is offered.
            diffDays[dayKey] = true
        else
            matchingDays = matchingDays + 1
        end
    end

    prep.diffDays = diffDays

    -- Build human-readable date list for differing buckets
    local diffCount = 0
    local diffDateList = {}
    for dayKey in pairs(diffDays) do
        diffCount = diffCount + 1
        -- Bucket key = floor(timeSlot / 6), so timestamp = key * 6 * 3600
        local ts = dayKey * 6 * 3600
        diffDateList[#diffDateList + 1] = date("%Y-%m-%d %H:00", ts)
    end
    table.sort(diffDateList)

    local spanNote = ""
    if #spans > 0 then
        spanNote = ", " .. #spans .. " span(s) (" .. differingSpans .. " differing)"
    end
    self:AddAuditEntry("Bucket filter: " .. totalLocalDays .. " local bucket(s), "
        .. totalRemoteDays .. " remote detail bucket(s)" .. spanNote .. ", "
        .. matchingDays .. " matching, " .. diffCount .. " differing")
    if diffCount > 0 then
        self:AddAuditEntry("Differing dates: " .. table.concat(diffDateList, ", "))
    end

    return totalLocalDays, true
end

-- 3. Collect. The walk that used to copy every matching record now only groups
--    references by bucket. The copies happen in stage 5, over the few hundred
--    records this session will actually send, instead of over every record the
--    diff turned up.
--
--    The array lengths are captured on the first tick and never re-read, for
--    the same reason the bucket scan captures them: the cursor crosses from
--    items into money at a fixed boundary, and moving that boundary mid-walk
--    would change which record a cursor value means.
prepStages[3] = function(self, prep, budget)
    local gd = prep.guildData
    if not prep.groups then
        prep.groups = {}
        prep.counts = {}
        prep.collectCursor = 0
        prep.collectNTx = #gd.transactions
        prep.collectTotal = prep.collectNTx + #gd.moneyTransactions
    end

    local diffDays = prep.diffDays
    local since = prep.data.sinceTimestamp or 0
    local spent = 0

    while spent < budget and prep.collectCursor < prep.collectTotal do
        prep.collectCursor = prep.collectCursor + 1
        local isMoney = prep.collectCursor > prep.collectNTx
        local rec
        if isMoney then
            rec = gd.moneyTransactions[prep.collectCursor - prep.collectNTx]
        else
            rec = gd.transactions[prep.collectCursor]
        end

        if rec then
            local keep, key
            if diffDays then
                key = self:BucketKeyForRecord(rec)
                keep = diffDays[key] and true or false
            else
                local when = rec.scanTime or rec.timestamp or 0
                keep = when > since
                if keep then key = self:BucketKeyForRecord(rec) end
            end

            if keep then
                local group = prep.groups[key]
                if not group then
                    group = { tx = {}, money = {} }
                    prep.groups[key] = group
                    prep.counts[key] = 0
                end
                local list = isMoney and group.money or group.tx
                list[#list + 1] = rec
                prep.counts[key] = prep.counts[key] + 1
            end
        end
        spent = spent + 1
    end

    prep.examined = prep.collectCursor
    if prep.collectCursor < prep.collectTotal then return spent, false end

    local nTx, nMoney = 0, 0
    for _, group in pairs(prep.groups) do
        nTx = nTx + #group.tx
        nMoney = nMoney + #group.money
    end
    if diffDays then
        self:AddAuditEntry("Sending " .. nTx .. " item tx + "
            .. nMoney .. " money tx from differing days")
    else
        self:AddAuditEntry("sinceTimestamp filter: sending " .. nTx
            .. " item tx + " .. nMoney .. " money tx")
    end
    return spent, true
end

-- 4. Selection, then materialize the send lists in wire order.
--
--    Per-bucket counts come free from stage 3, so the cap decision costs
--    nothing extra. The lists are then built by walking selected buckets newest
--    first and sorting each bucket's records by id descending, which is the
--    same total order SortSendListNewestFirst produces over one flat list,
--    reached without sorting the whole history to get it.
prepStages[4] = function(self, prep, _budget)
    local sendTarget = prep.target

    -- Buckets already sent to this peer whose contents have not moved since
    -- sort last, so a receiver-superset diff cannot pin us to the same tranche
    -- forever (see _SelectSessionBuckets).
    local demoteSet
    local demoted, stillSelected = 0, 0
    local lastTranche = syncState.capLastTranche[sendTarget]

    -- "Not moved" is read off the bucket map, unless a reset has landed since
    -- the map was taken (#342). The collect runs between the walk and here,
    -- and a bucket rewritten during it still carries its old hash in the map,
    -- which would put the one bucket that just changed to the back as
    -- unchanged. The collected records are read instead.
    if lastTranche then
        demoteSet = {}
        -- A key with no group did not differ this time, so it is not a
        -- candidate whatever it reads. It keeps the map's reading, so the
        -- rotation line counts it the same way with or without a reset.
        local overtaken = mapOvertaken(self, prep)
        for key, hashWhenSent in pairs(lastTranche) do
            local hashNow = prep.localBuckets[key]
            local group = overtaken and prep.groups[key]
            if group then
                hashNow = self:BucketHashesOfRecords(group.tx, group.money)[key]
            end
            if hashNow == hashWhenSent then
                demoteSet[key] = true
                demoted = demoted + 1
            end
        end
    end

    local selected, deferred =
        self:_SelectBucketsByCount(prep.counts, SESSION_RECORD_CAP, demoteSet)
    prep.sentBuckets = selected
    prep.deferredBuckets = deferred

    -- Rotation is the one mechanism here that shipped on a structural argument
    -- and has never been seen working in a capture. This line is what would
    -- falsify it: if the demoted count is always zero across captures, the
    -- mechanism is dead weight and should go. Suppressed on a peer's first
    -- session, where there is no tranche memory and nothing to report. Note it
    -- is emitted at selection, so an abandoned prep can log a rotation that
    -- never sent; a capture reader must not count those.
    if lastTranche then
        for key in pairs(demoteSet or {}) do
            if selected[key] then stillSelected = stillSelected + 1 end
        end
        local inLast = 0
        for _ in pairs(lastTranche) do inLast = inLast + 1 end
        self:AddAuditEntry("Tranche rotation for " .. sendTarget .. ": "
            .. inLast .. " in last tranche, " .. demoted
            .. " unchanged (demoted), " .. stillSelected .. " still selected")
    end

    local keys = {}
    for key in pairs(selected) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return a > b end)

    local function byIdDesc(a, b) return (a.id or "") > (b.id or "") end
    local txSel, moneySel = {}, {}
    for _, key in ipairs(keys) do
        local group = prep.groups[key]
        if group then
            table.sort(group.tx, byIdDesc)
            table.sort(group.money, byIdDesc)
            for _, rec in ipairs(group.tx) do txSel[#txSel + 1] = rec end
            for _, rec in ipairs(group.money) do moneySel[#moneySel + 1] = rec end
        end
    end
    prep.txSelected = txSel
    prep.moneySelected = moneySel

    -- Send the most recent buckets first. A far-behind peer needs current
    -- activity, which lives in the newest buckets; routing those into the early
    -- chunks means an aborted sync (combat/zone/disconnect/ACK timeout) still
    -- delivers useful records instead of front-loading old history the peer
    -- already has. The receiver dedups by record id, so merge order never
    -- changes the stored result (see the order-independence spec).
    --
    -- Reported over everything the diff turned up rather than the capped slice,
    -- which is what this line has always meant.
    local function span(field)
        local hi, lo
        for key, group in pairs(prep.groups) do
            if #group[field] > 0 then
                if not hi or key > hi then hi = key end
                if not lo or key < lo then lo = key end
            end
        end
        return hi, lo
    end
    local newestKey, oldestKey = span("tx")
    if not newestKey then newestKey, oldestKey = span("money") end
    if newestKey then
        self:AddAuditEntry("Send order newest-first: "
            .. date("%Y-%m-%d %H:00", newestKey * 6 * 3600) .. " back to "
            .. date("%Y-%m-%d %H:00", oldestKey * 6 * 3600))
    end

    return #txSel + #moneySel, true
end

-- 5. Strip the selected records for the wire. This is the pass that used to run
--    over every record the diff matched, up to the whole history on a first
--    backfill; it now runs over one session's worth.
--
--    It also notes each record's base hash (#275), read off the stripped copy
--    so the set describes exactly what stage 7 packs, for stage 6 to look
--    boundary counts up in.
prepStages[5] = function(self, prep, budget)
    if not prep.txToSend then
        prep.txToSend = {}
        prep.moneyToSend = {}
        prep.sentBaseHashes = {}
        prep.stripCursor = 0
    end

    local nTx = #prep.txSelected
    local total = nTx + #prep.moneySelected
    local spent = 0

    while spent < budget and prep.stripCursor < total do
        prep.stripCursor = prep.stripCursor + 1
        local copy
        if prep.stripCursor <= nTx then
            copy = stripForSync(prep.txSelected[prep.stripCursor])
            prep.txToSend[#prep.txToSend + 1] = copy
        else
            copy = stripForSync(prep.moneySelected[prep.stripCursor - nTx])
            prep.moneyToSend[#prep.moneyToSend + 1] = copy
        end
        local baseHash = self:BaseHashForRecord(copy)
        if baseHash then prep.sentBaseHashes[baseHash] = true end
        spent = spent + 1
    end

    return spent, prep.stripCursor >= total
end

-- 6. Event counts for the buckets being sent. On the bucket path that is the
--    capped set: a count rides with its own bucket, or with a neighbouring one
--    when a record it can trim is going out there (#275), so counts ride only
--    with records they can be used on. On the fallback path there are no bucket
--    keys to filter by, so everything rides, which is what the carrier-chunk
--    path from #92 already expects.
prepStages[6] = function(self, prep, budget)
    local counts = prep.guildData.eventCounts
    if not counts then
        prep.sendEventCounts = {}
        return 0, true
    end

    -- Snapshot the keys before walking them. Resuming a pairs() traversal
    -- across a rehash is undefined in Lua 5.1, and intake can add entries while
    -- this chain is in flight. Charged to the budget and returned immediately,
    -- so a large table does not pay for the snapshot and a full tick of
    -- filtering in the same slice.
    if not prep.countKeys then
        local keys = {}
        for baseHash in pairs(counts) do keys[#keys + 1] = baseHash end
        prep.countKeys = keys
        prep.countCursor = 0
        prep.sendEventCounts = {}
        return #keys, #keys == 0
    end

    local filter = prep.diffDays and prep.sentBuckets or nil
    local total = #prep.countKeys
    local spent = 0

    while spent < budget and prep.countCursor < total do
        prep.countCursor = prep.countCursor + 1
        local baseHash = prep.countKeys[prep.countCursor]
        local entry = counts[baseHash]
        -- A key that vanished since the snapshot is simply skipped.
        if entry ~= nil and self:EventCountRidesWithBuckets(
                baseHash, filter, prep.sentBaseHashes) then
            prep.sendEventCounts[baseHash] = entry
        end
        spent = spent + 1
    end

    return spent, prep.countCursor >= total
end

-- 7. Commit: pack the chunks and hand off to the send, or answer an empty diff.
prepStages[7] = function(self, prep, _budget)
    -- The chain spans frames, which opens a window the synchronous handler
    -- never had: the player can leave or change guild while it runs, and the
    -- records collected belong to a guild we are no longer in.
    if self:GetGuildData() ~= prep.guildData then
        self:_AbortSyncPrep("guild data changed during prep")
        return 0, false
    end

    local txToSend = prep.txToSend or {}
    local moneyToSend = prep.moneyToSend or {}
    local chunks = self:PrepareChunks(txToSend, moneyToSend, prep.sendEventCounts)

    -- Stamped only now that the preparation has finished. It used to be
    -- stamped before the packing, so a serve that died partway still told the
    -- next session it had already handed these buckets over. Every path that
    -- gets here stamps, the empty one included, which is what keeps an empty
    -- diff clearing the demote memory the way it always has.
    --
    -- The hashes come from the bucket map, unless a reset has landed since the
    -- map was taken (#342). The walk is a third of a preparation, so most
    -- resets land after it, and the map then holds a hash for the rewritten
    -- bucket that no later walk will produce: the next serve reads that
    -- bucket as moved and sends it again. The records just stripped are what
    -- this peer is being sent, so their ids give the hash to remember. Only
    -- on the bucket path, where whole buckets go out (mapOvertaken), and only
    -- when there is a tranche to record.
    --
    -- They are the stripped copies, not the stored records stage 4 reads, on
    -- purpose. A rewrite after the strip leaves the copies on the old id,
    -- which is what the peer is sent, so the next serve reads that bucket as
    -- moved and sends it again. That resend is the one that carries the new
    -- id to the peer, so it is not the one this choice exists to prevent.
    local sentHashes = prep.localBuckets
    if mapOvertaken(self, prep) and next(prep.sentBuckets or {}) then
        sentHashes = self:BucketHashesOfRecords(txToSend, moneyToSend)
        self:AddAuditEntry("Tranche for " .. tostring(prep.target)
            .. " recorded from the records sent: the hash cache was reset"
            .. " during the preparation")
    end
    local tranche = {}
    for key in pairs(prep.sentBuckets or {}) do
        tranche[key] = sentHashes[key]
    end
    syncState.capLastTranche[prep.target] = tranche

    local sender = prep.sender
    local elapsed = GetTime() - (prep.startedAt or GetTime())
    -- Named only when there were any, so a clean preparation's line is unchanged.
    local restartText = prep.walkRestarts > 0
        and (", " .. prep.walkRestarts .. " walk restart(s)") or ""
    self:AddAuditEntry(string.format(
        "Prep complete for %s: %d examined, %d selected, %d tick(s), %.2fs%s",
        tostring(prep.target), prep.examined or 0,
        #txToSend + #moneyToSend, prep.ticks or 0, elapsed, restartText))

    local deferredBuckets = prep.deferredBuckets or 0
    self:_ClearSyncPrep()

    if #chunks == 0 then
        -- Nothing to send — send an empty chunk so receiver finishes cleanly.
        -- Reaching here means no records AND no event counts: anything with
        -- event counts to share gets a carrier chunk from PrepareChunks and
        -- goes out through SendNextChunk instead.
        local msg = compressMessage(self:Serialize(self:BuildSyncDataMessage({
            chunk = 1,
            totalChunks = 1,
            transactions = {},
            moneyTransactions = {},
        })))
        self:SendSyncWhisper(PREFIX, msg, sender)
        self:AddAuditEntry("Sent empty sync to " .. sender)
        syncState.sending = false
        syncState.sendTarget = nil
        return 0, true
    end

    syncState.sendChunks = chunks
    syncState.sendChunkIndex = 0
    syncState.sendStartTime = GetServerTime()
    syncState.sendTotalRecords = #txToSend + #moneyToSend
    syncState.sendRemainingBuckets = deferredBuckets
    self:StartFpsMonitor()

    local totalTx = #txToSend + #moneyToSend
    local capNote = ""
    if deferredBuckets > 0 then
        capNote = ", capped: " .. deferredBuckets .. " bucket(s) deferred"
    end
    self:AddAuditEntry("Sending " .. totalTx
        .. " tx to " .. sender .. " in " .. #chunks .. " chunk(s)" .. capNote)

    ctlDeferTotal = 0
    -- Per-session drain instrumentation reset. timersPending is deliberately
    -- NOT reset: it tracks real scheduled timers, and a stale timer from a
    -- prior session still decrements it in its callback. A stale chain that
    -- lives into this session counts toward overlaps on purpose: it IS a
    -- concurrent chain issuing sends here, whichever session spawned it.
    ctlDrain.overlapTotal = 0
    ctlDrain.maxStall = 0
    ctlDrain.episodeStart = nil
    ctlDrain.episodeDefers = 0
    ctlDrain.overlapCount = 0
    ctlDrain.minAvail = nil
    ctlDrain.minAvailAt = nil
    ctlDrain.episodePaused = nil
    -- Session boundary marker: the samples ring accumulates across sessions
    -- (only the test reset clears it), so /run inspection needs a separator.
    ctlDrain.samples[#ctlDrain.samples + 1] =
        { t = GetTime(), marker = "session", target = syncState.sendTarget }
    while #ctlDrain.samples > ctlDrain.sampleCap do
        table.remove(ctlDrain.samples, 1)
    end
    syncState.helloRepliesDuringSync = 0
    syncState.nacksReceivedDuringSync = 0
    syncState.lastSendIssuedAt = 0
    syncState.sendChunkTransmittedAt = 0
    syncState.nacksForCurrentChunk = 0
    syncState.chunkOutcomes = {}
    self:SendNextChunk()
    return 0, true
end

--- Advance the preparation by one tick's worth of work.
--
-- A stage that finishes with budget to spare hands the rest to the next one in
-- the same tick, so the bounded stages do not each cost a frame. That is also
-- what keeps a small dataset behaving exactly as it did before this change:
-- the whole preparation fits in the first budget and completes inside the
-- original call, with the first chunk still leaving synchronously.
-- @param self table The addon
-- @param token number The prep token this chain was started with
prepStep = function(self, token)
    local prep = syncState.prep
    if not prep or prep.token ~= token then return end

    prep.ticks = (prep.ticks or 0) + 1
    local budget = SYNC_PREP_RECORDS_PER_TICK

    while budget > 0 do
        local stage = prepStages[prep.stage]
        if not stage then break end

        local spent, done = stage(self, prep, budget)
        -- A stage can abandon the preparation (guild changed) or finish it and
        -- hand off to the send. Either way this chain is over.
        if syncState.prep ~= prep then return end

        budget = budget - (spent or 0)
        if done then
            prep.stage = prep.stage + 1
        elseif (spent or 0) <= 0 then
            -- No progress and not finished: yield rather than spin.
            break
        end
    end

    if syncState.prep ~= prep then return end
    C_Timer.After(0, function() prepStep(self, token) end)
end

--- Handle an incoming SYNC_REQUEST — gather and send matching transactions.
-- @param sender string Requester name
-- @param data table Deserialized request payload
function GBL:HandleSyncRequest(sender, data)
    -- The serving half of the version gate. A request can arrive without ever
    -- passing through HandleHello (RequestSync whispers directly), so refusing
    -- only there would let an incompatible peer help itself to our records.
    -- Silence rather than BUSY: BUSY means "try again shortly", which would
    -- keep them retrying for as long as they stay on the old version.
    local compatible, reason = self:IsVersionCompatible(data.version, data.minSyncVersion)
    if not compatible then
        self:SyncWarn("Ignoring SYNC_REQUEST. " .. self:DescribeVersionRefusal(
            self:CanonicalPeerKey(sender), reason, data.version, data.minSyncVersion))
        return
    end

    -- A peer whose request went missing resends it, and the resend can
    -- arrive while we are already answering the first one. Answering that
    -- with BUSY would make it abort the receive we are feeding right now
    -- (HandleBusy tears down the receive it names, and a peer older than #323
    -- its own send to us as well), so a duplicate from the peer we are already
    -- serving is simply ignored. Above the serve gate, because a loading screen pauses
    -- our send rather than ending it, and the gate's zone term would answer
    -- this peer for the whole pause and its tail (#308). INFO, because a DEBUG
    -- line never reaches a capture, where a swallowed repeat would then read
    -- as one lost on the wire.
    if syncState.sending
        and self:CanonicalPeerKey(sender) == self:CanonicalPeerKey(syncState.sendTarget) then
        self:SyncInfo("Ignoring repeat SYNC_REQUEST from %s, already sending to them",
            self:CanonicalPeerKey(sender))
        return
    end

    -- Combat is no time to spend the main thread on a backfill, and serving
    -- was a door in that policy with no check on it (the auto-bootstrap in
    -- HandleSyncData was another, #289). HandleHello defers
    -- requesting while the lockdown reads true, and a live session entering
    -- combat is aborted outright, but an idle client never sets combatPaused
    -- (OnCombatStart returns early when nothing is in flight), so a raider
    -- could be handed a full synchronous serve mid-pull. BUSY is honest here:
    -- it means "try again shortly", and the requester's BUSY cooldown paces
    -- the retry past the fight. The pause flags cover the transition tails,
    -- where the live API already reads false. Sits after the version gate so
    -- an incompatible peer keeps getting silence rather than a retry signal,
    -- after the same-peer ignore so it never answers the peer our paused send
    -- is feeding, and ahead of every piece of prep state so a refused request
    -- allocates nothing.
    local gateReason, busyWord = combatGateReason(true)
    if gateReason then
        -- The peer our paused receive is coming from can ask us too, most
        -- often as the resend of a request that crossed ours. A BUSY would
        -- make a peer older than #323 end its send to us as well as that
        -- request (#318), and would put an updated one on the 30s cooldown,
        -- after which it asks again at its next HELLO or when its send to us
        -- ends. So it gets nothing, and its own resend asks again after our
        -- tail, which is usually no later. The loading screen only: no
        -- receive is open while a combat term holds.
        -- receiveSource is nil with no receive open, so the compare needs no
        -- receiving term; it is re-canonicalised because a stored bare name
        -- can gain its realm once the roster is warm, as in HandleBusy.
        local senderKey = self:CanonicalPeerKey(sender)
        if busyWord == "loading"
            and senderKey == self:CanonicalPeerKey(syncState.receiveSource) then
            self:SyncInfo("Ignoring SYNC_REQUEST from %s (%s), receiving from them:"
                .. " a BUSY would end their send", senderKey, gateReason)
            return
        end
        refuseForCombat(self, sender, "Declined sync from " .. sender
            .. " (" .. gateReason .. ")", busyWord)
        return
    end

    if syncState.sending then
        -- Anyone but the peer we are serving, who was ignored above,
        -- genuinely does need to try later, so they get BUSY.
        self:AddAuditEntry("Declined sync from " .. sender
            .. " (already sending to " .. (syncState.sendTarget or "?") .. ")")
        -- Send BUSY so requester doesn't wait 60s for data that will never come.
        -- The reason distinguishes the two waits: a preparation is sub-second,
        -- a send is minutes, and a capture reader cannot otherwise tell which
        -- one a declined peer was queued behind.
        local why = syncState.prep and "preparing:" or "sending:"
        if sendBusy(self, sender, why .. (syncState.sendTarget or "?")) then
            self:SyncInfo("Sent BUSY to %s", sender)
        end
        return
    end

    local guildData = self:GetGuildData()
    if not guildData then return end

    -- Claim the send slot synchronously, before the chain yields. This is
    -- load-bearing: two peers requesting in the same frame must not both be
    -- accepted, and it keeps every caller that asks GetSyncStatus().sending
    -- straight after this call asking a real question.
    syncState.sending = true
    syncState.sendTarget = self:CanonicalPeerKey(sender)
    -- The teardown paths read these, and a teardown can now land while the
    -- preparation is still running. FinishSending in particular takes
    -- #syncState.sendChunks, which throws on nil.
    syncState.sendChunks = {}
    syncState.sendChunkIndex = 0
    syncState.sendStartTime = GetServerTime()
    syncState.sendTotalRecords = 0
    syncState.sendRemainingBuckets = 0
    syncState.chunkOutcomes = {}

    -- Also the send session's identity: SendNextChunk's completion callback
    -- compares it to the value it was issued under (#273). Only this accept
    -- moves it while a send is live.
    syncState.prepToken = (syncState.prepToken or 0) + 1
    local token = syncState.prepToken
    local prep = {
        token = token,
        sender = sender,
        target = syncState.sendTarget,
        guildData = guildData,
        data = data,
        stage = 1,
        ticks = 0,
        examined = 0,
        walkRestarts = 0,
        startedAt = GetTime(),
    }
    syncState.prep = prep

    -- A chain that dies silently would hold the send slot until a reload, and
    -- block every subsequent request with BUSY while doing it. The one-shot
    -- ticker is the repo's cancellable-timer idiom, and its positive delay
    -- keeps it out of the way of anything driving zero-delay timers.
    prep.watchdog = C_Timer.NewTicker(SYNC_PREP_TIMEOUT, function()
        local current = syncState.prep
        if current and current.token == token then
            self:SyncWarn("Serve prep for %s timed out after %ds",
                tostring(current.target), SYNC_PREP_TIMEOUT)
            self:_AbortSyncPrep("prep timeout")
        end
    end, 1)

    prepStep(self, token)
end

------------------------------------------------------------------------
-- Chunking
------------------------------------------------------------------------

--- Decide which buckets one session carries, from per-bucket counts alone.
--
-- Split out of _SelectSessionBuckets (#115) so the sliced serving pipeline can
-- ask the question without handing over the record lists again. By the time it
-- reaches this decision the collect stage already knows how many records sit in
-- each bucket, and the enclosing function's only way to be asked was to re-walk
-- every record to rebuild exactly that.
--
-- Newest bucket first, except that demoted buckets sort behind everything else.
-- A bucket larger than the whole cap still goes out whole: taken is zero on the
-- first pass, so the first bucket is selected before the cap can refuse
-- anything, and refusing it would mean never sending that bucket at all.
--
-- The key order is derived from the counts table and then sorted, so no caller
-- has to preserve a traversal order to get a stable answer. The comparator is a
-- strict total order over distinct numeric keys, which is what makes the result
-- independent of whatever order pairs() happens to hand them back.
-- @param counts table bucketKey -> how many records that bucket holds
-- @param cap number Target record count before bucket rounding
-- @param demoteSet table|nil bucketKey -> true, buckets to try last
-- @return table bucketKey -> true for the buckets this session carries
-- @return number how many buckets were held back
function GBL:_SelectBucketsByCount(counts, cap, demoteSet)
    local order = {}
    for key in pairs(counts) do order[#order + 1] = key end
    if #order == 0 then return {}, 0 end

    table.sort(order, function(a, b)
        local aDemoted = (demoteSet and demoteSet[a]) and 1 or 0
        local bDemoted = (demoteSet and demoteSet[b]) and 1 or 0
        if aDemoted ~= bDemoted then return aDemoted < bDemoted end
        return a > b
    end)

    local selected = {}
    local taken = 0
    local remaining = 0
    for _, key in ipairs(order) do
        if taken < cap then
            selected[key] = true
            taken = taken + counts[key]
        else
            remaining = remaining + 1
        end
    end
    return selected, remaining
end

--- Cut a send list down to one session's worth of whole buckets.
--
-- Whole buckets, never a partial one. A half-sent bucket hashes differently
-- from either side's copy, so it matches nobody and comes back entire on the
-- next request; a complete bucket converges and drops out of the diff for
-- good. That is the difference between a backfill that makes progress across
-- sessions and one that re-sends the same records forever.
--
-- Newest first, because a peer that is far behind needs current activity more
-- than old history, except for buckets in demoteSet, which sort behind
-- everything else. That set is the deadlock fix: when the buckets that differ
-- are ones the receiver already holds from a third peer, an unqualified
-- newest-first cap re-sends the same all-duplicate tranche every session and
-- older differing buckets starve. Buckets we already sent to this peer whose
-- contents have not changed since are exactly the ones to try last.
--
-- The selection itself lives in _SelectBucketsByCount; this counts the records
-- per bucket, asks it, and applies the answer. Note that the filter preserves
-- the caller's list order rather than the selection's bucket order: the demote
-- set decides which buckets go, never in what order their records leave.
-- @param txList table Item records, already newest-first
-- @param moneyList table Money records, already newest-first
-- @param cap number Target record count before bucket rounding
-- @param demoteSet table|nil bucketKey -> true, buckets to try last
-- @return table filtered item records
-- @return table filtered money records
-- @return table bucketKey -> true for the buckets this session carries
-- @return number how many buckets were held back
function GBL:_SelectSessionBuckets(txList, moneyList, cap, demoteSet)
    local counts = {}
    local function tally(list)
        for _, rec in ipairs(list) do
            local key = self:BucketKeyForRecord(rec)
            counts[key] = (counts[key] or 0) + 1
        end
    end
    tally(txList)
    tally(moneyList)

    local selected, remaining = self:_SelectBucketsByCount(counts, cap, demoteSet)

    local function filter(list)
        local out = {}
        for _, rec in ipairs(list) do
            if selected[self:BucketKeyForRecord(rec)] then out[#out + 1] = rec end
        end
        return out
    end

    return filter(txList), filter(moneyList), selected, remaining
end

--- Sort a sync send list so the most recent 6-hour buckets come first.
-- PrepareChunks packs records into chunks in list order, so a newest-first
-- list puts current activity in the early chunks. A peer that is far behind
-- needs those recent records first; if the sync aborts before the tail it has
-- still made progress instead of resending old history the peer already has.
-- Keyed on BucketKeyForRecord (the same basis the bucket filter uses), with
-- the record id as a deterministic tiebreaker so the order is total. Sorts in
-- place. Order is irrelevant to correctness: the receiver dedups by id, so this
-- only changes which records arrive first, never the merged result.
-- @param list table Array of stripped sync records
-- @return table The same list, sorted newest-bucket-first
function GBL:SortSendListNewestFirst(list)
    if not list or #list < 2 then return list end
    local bucketOf = {}
    for i = 1, #list do
        bucketOf[list[i]] = self:BucketKeyForRecord(list[i])
    end
    table.sort(list, function(a, b)
        local ka, kb = bucketOf[a], bucketOf[b]
        if ka ~= kb then return ka > kb end
        return (a.id or "") > (b.id or "")
    end)
    return list
end

--- Split records and event counts into chunks that fit one wire fragment.
-- The budget governs the whole serialized message, so the envelope is reserved
-- up front and records and event count entries are filled against what is left
-- (#92; before this, the budget weighed records only and the rider rode free).
-- MAX_RECORDS_PER_CHUNK remains a hard cap on top of the byte target.
--
-- Every chunk takes at least one item even when that item overshoots the budget
-- on its own, which a long cross-realm id can. Without that the packer would
-- seal empty chunks forever; with it the overshoot is visible instead, as a
-- chunk that exceeds one fragment in the FinishSending summary.
--
-- An event count is emitted when the walk reaches the FIRST record of any bucket
-- whose records could use it, so per bucket key
--
--     max(usable entry chunk) <= first-record chunk <= last-record chunk
--
-- and therefore any prefix of the returned list that completes a bucket's
-- records also carries every count those records can use (#114, widened by
-- #270). That holds by construction rather than by luck: emitBucketEntries runs
-- for EVERY record in both lists, so an entry reaches the leftover pass below
-- exactly when no record produced any of its ride buckets, and a leftover entry
-- therefore has no first-record chunk it could be late for.
--
-- "Usable" is the ride set rather than the entry's own bucket, and the
-- difference is the whole of #270. The receiver's CleanupWithEventCounts reaches
-- a count one hour either side of a record's slot, so a count on a bucket edge
-- is owed to the neighbouring bucket as well as its own. Filed under its own
-- bucket alone, such an entry had no first record to ride ahead of whenever the
-- send carried the neighbour and not the owner, and it fell to the leftover pass
-- and then into the trailing carriers this ordering exists to empty: 46 of
-- 16,644 entries on the measured store are in that state. Widening the selection
-- filter without widening this indexing would have put them back in the tail.
--
-- The invariant is over bucket KEYS, and the two sides reach a key by different
-- readings, which is the one limit worth knowing. A count key always yields its
-- trailing slot, while bucketKeyForRecord reads the slot out of the record id
-- and falls back to floor(timestamp / BUCKET_SECONDS) for an id it cannot
-- parse. Those agree for every record the current builders produce, and they
-- agree on the fallback too while the timestamp matches the slot, since a slot
-- is hours and the divisor is the same. They cannot agree when tx.timestamp is
-- absent, where the fallback keys off GetServerTime() at packing time. Where
-- they disagree the per-bucket promise above still holds, but what it buys does
-- not: that record's own count is filed under a different bucket and travels
-- with that one instead. On the bucket path it then rides only if that other
-- bucket is also in the send, which is a selection question in
-- EventCountRidesWithBuckets rather than a packing one, and no capture has
-- shown a record reaching here with an id the pattern cannot read. That is the whole
-- point of the ordering: counts contribute nothing to the fingerprint, so a
-- session that delivered a bucket's records and then aborted before its counts
-- left both sides' hashes for that bucket matching, the diff never selected it
-- again, no third peer offered it either, and the receiver cannot re-derive
-- counts it never got. An abort now strands only partly delivered buckets,
-- whose hashes still differ, so the next session re-sends records and counts
-- together. Sender-local: nothing on the wire changed, and the receiver's merge
-- is max-wins with no ordering or completeness assumption.
-- @param transactions table Array of stripped item transaction records
-- @param moneyTransactions table Array of stripped money transaction records
-- @param eventCounts table|nil { [baseHash] = { count=N, asOf=T } } to spread
-- @return table Array of chunks, each with .transactions, .moneyTransactions
--               and an optional .eventCounts. A chunk may carry entries and no
--               records, which is legal mid-stream and on the wire today.
function GBL:PrepareChunks(transactions, moneyTransactions, eventCounts)
    local budget = CHUNK_TARGET_BYTES - estimateEnvelopeBytes(self:GetGuildName())

    local chunks = {}
    local chunkBytes = {}    -- running estimate per sealed chunk, same indices
    local currentTx = {}
    local currentMoney = {}
    local currentCounts = nil
    local count = 0
    local estimatedBytes = 0

    -- Index the entries by the buckets whose records can use them, so a
    -- bucket's counts can be found at the moment its first record comes up.
    --
    -- Every bucket in the ride set, not just the entry's own (#270). A count on
    -- the edge of a bucket is reachable by the neighbouring bucket's records, so
    -- filing it under its own bucket alone stranded it whenever the send carried
    -- the neighbour and not the owner: its group had no first record to go out
    -- at, and it fell to the leftover pass and then into a trailing carrier,
    -- which is the tail an abort discards. One entry is therefore in one group
    -- or two, which is why the emission mark below is per entry rather than a
    -- clear of the group. A key with no readable slot reaches no group at all
    -- and is picked up by the leftover pass.
    local entriesByBucket, emitted
    if eventCounts then
        entriesByBucket, emitted = {}, {}
        for baseHash in pairs(eventCounts) do
            for _, bucket in ipairs(self:EventCountRideBuckets(baseHash) or {}) do
                local group = entriesByBucket[bucket]
                if not group then
                    group = {}
                    entriesByBucket[bucket] = group
                end
                group[#group + 1] = baseHash
            end
        end
    end

    -- Emptiness, not "has it got a record in it". An open chunk can now hold
    -- entries and no records, and the old record-only test would seal that away
    -- as empty and drop them. With eventCounts nil this is exactly the old
    -- condition, which is what keeps the record-only suite byte-identical.
    local function sealChunk()
        if count > 0 or currentCounts then
            chunks[#chunks + 1] = {
                transactions = currentTx,
                moneyTransactions = currentMoney,
                eventCounts = currentCounts,
            }
            chunkBytes[#chunks] = estimatedBytes
        end
        currentTx = {}
        currentMoney = {}
        currentCounts = nil
        count = 0
        estimatedBytes = 0
    end

    -- Both helpers read the open chunk's tables AFTER any seal, because
    -- sealChunk hands the old ones to the sealed chunk and installs fresh ones.
    local function addEntry(baseHash, entry)
        local entryBytes = estimateEventCountBytes(baseHash, entry)
        if (count > 0 or currentCounts) and estimatedBytes + entryBytes > budget then
            sealChunk()
        end
        currentCounts = currentCounts or {}
        currentCounts[baseHash] = entry
        estimatedBytes = estimatedBytes + entryBytes
    end

    local function addRecord(tx, isMoney)
        local recBytes = estimateRecordBytes(tx)
        if (count > 0 or currentCounts)
            and (estimatedBytes + recBytes > budget
                 or count >= MAX_RECORDS_PER_CHUNK) then
            sealChunk()
        end
        local target = isMoney and currentMoney or currentTx
        target[#target + 1] = tx
        count = count + 1
        estimatedBytes = estimatedBytes + recBytes
    end

    -- The mark is what keeps an entry to one appearance, and it has to be per
    -- entry: an entry indexed under two ride buckets sits in two groups, so
    -- clearing the group it was reached through leaves the other group holding
    -- it. The group clear stays as well, because once a bucket has been emitted
    -- its whole group is spent and there is no reason to walk it again.
    --
    -- Between them they also cover the case the group clear was written for: one
    -- bucket can own records in the item list and in the money list, and the
    -- counts go out at the first of them either way.
    --
    -- Correctness does not rest on the send list being bucket-contiguous the way
    -- SortSendListNewestFirst leaves it, nor on which ride bucket the walk
    -- reaches first. An entry goes out at the first record of whichever of its
    -- ride buckets comes up first, and that chunk is at or before the first
    -- record of every other bucket in the set, so the promise holds for all of
    -- them at once.
    local function emitBucketEntries(bucket)
        if not entriesByBucket then return end
        -- Unreachable today, because bucketKeyForRecord always returns a number:
        -- its timestamp fallback is what makes it total. Kept because the line
        -- below is a nil-KEY assignment if this is ever nil, and Lua 5.1 raises
        -- on that rather than no-opping, which would take the packer down for
        -- the whole session.
        if not bucket then return end
        local group = entriesByBucket[bucket]
        if not group then return end
        entriesByBucket[bucket] = nil
        for i = 1, #group do
            local baseHash = group[i]
            if not emitted[baseHash] then
                emitted[baseHash] = true
                addEntry(baseHash, eventCounts[baseHash])
            end
        end
    end

    for _, tx in ipairs(transactions) do
        emitBucketEntries(self:BucketKeyForRecord(tx))
        addRecord(tx, false)
    end

    for _, tx in ipairs(moneyTransactions) do
        emitBucketEntries(self:BucketKeyForRecord(tx))
        addRecord(tx, true)
    end

    sealChunk()

    -- What is left has no record in this send to ride ahead of: a bucket the
    -- session is not carrying at all, which is the norm on the fallback path
    -- because that one filters by time rather than by bucket, or a key whose
    -- slot could not be read. Both keep the #92 behaviour, topping up whatever
    -- room the packed chunks have left and then opening carriers. The cursor
    -- only moves forward, so this stays linear in the number of entries.
    --
    -- On a bucket-filtered session, which is every normal one, only one narrow
    -- window reaches here. Stage 6 admits an entry only when its slot reads,
    -- and only when its own bucket is in sentBuckets or a record of its prefix
    -- inside its window is in the send (#275). A bucket is in sentBuckets only
    -- because stage 3 grouped records into it, and a record in the window sits in
    -- a ride bucket by construction, so one of the entry's ride buckets normally
    -- has a record here and the walk above emits it. The exception: stage 3
    -- groups by the id a record had then, while this walk reads the id stage 5
    -- copied, and a sync chunk arriving between the two can rewrite a selected
    -- record's id across a bucket edge (NormalizeRecordId, sender wins). If that
    -- moves every record out of a count's own bucket, the count is admitted on
    -- its own bucket with nothing left to ride ahead of, and lands here, in a
    -- trailing carrier for that one session. That predates #275; the narrower
    -- neighbour route cannot produce it, since the index is read off the copies.
    -- Otherwise this pass is live only on the sinceTimestamp fallback, which
    -- needs GetGuildData() itself to be nil. It stays because it is what makes
    -- the packer total and because the fallback is still a real path, but do not
    -- read it as evidence that the serve path can hand over an unreadable key:
    -- #270 is that it cannot, and this pass being dead is how that was found.
    --
    -- Walked over the entries rather than over the leftover groups, which is
    -- load-bearing now that one entry can be in two of them: a group walk would
    -- hand a boundary entry to the cursor twice when neither of its buckets sent
    -- records, and put two copies of it on the wire. The unmarked set is exactly
    -- what the walk above did not emit, unreadable keys included, since those
    -- reach no group to be emitted from.
    local leftover = {}
    if eventCounts then
        for baseHash, entry in pairs(eventCounts) do
            if not emitted[baseHash] then
                leftover[#leftover + 1] = { baseHash, entry }
            end
        end
    end

    local idx = 1
    for _, held in ipairs(leftover) do
        local baseHash, entry = held[1], held[2]
        local entryBytes = estimateEventCountBytes(baseHash, entry)
        while true do
            if idx > #chunks then
                chunks[idx] = { transactions = {}, moneyTransactions = {} }
                chunkBytes[idx] = 0
            end
            -- A carrier chunk that is still completely empty takes the entry
            -- whatever it weighs. That is the minimum-progress guarantee: it
            -- is the only branch that can place an oversized entry, and it is
            -- why the cursor cannot advance forever.
            if chunkBytes[idx] + entryBytes <= budget or chunkBytes[idx] == 0 then
                local chunk = chunks[idx]
                chunk.eventCounts = chunk.eventCounts or {}
                chunk.eventCounts[baseHash] = entry
                chunkBytes[idx] = chunkBytes[idx] + entryBytes
                break
            end
            idx = idx + 1
        end
    end

    return chunks
end

--- Tag a chunk with how its session stopped, for the FinishSending
-- histogram. The one writer of every abort outcome (#281).
--
-- Only a pending chunk is tagged. HandleAck's "ok" is final, so no abort can
-- count a delivered chunk as lost, and a chunk a loading screen tagged turns
-- pending again when SendNextChunk puts it back on the wire. The chunk is the
-- caller's `idx`, or else the send index. Read at the index, an abort that
-- lands while the index sits below the chunk still owed tags nothing (#296);
-- the verdict clause still says how the session ended. `chunkOutcomes` is
-- always a table, since every writer assigns one, and with no send live it
-- is empty and the index 0, so a call is a no-op.
-- @param outcome string One of the abort outcomes FinishSending counts
-- @param idx number|nil The chunk to tag; the send index when nil
function GBL:_TagInFlightChunk(outcome, idx)
    local entry = syncState.chunkOutcomes[idx or syncState.sendChunkIndex]
    if entry and entry.outcome == "pending" then
        entry.outcome = outcome
    end
end

--- Send the next chunk in the queue. Aborts if no more chunks remain.
function GBL:SendNextChunk()
    if not syncState.sending then return end
    -- Nothing issues a chunk while a preparation runs: the accept installed an
    -- empty list, and stage 7 calls here itself once the real one is packed.
    -- A call now was scheduled by a session that has since ended (an ACK's
    -- inter-chunk delay, a NACK's resend, the gap floor, the CTL backoff), and
    -- answering the empty list with FinishSending frees the slot under the
    -- preparation (#273).
    if syncState.prep then return end

    -- Zone/combat protection — defer until safe
    if isSyncPaused() then
        -- An open drain episode spans this pause: its stall figure will
        -- include zone/combat dead time, not just CTL starvation. Flag it so
        -- the summary line says so and the capture reader can discount it.
        if ctlDrain.episodeStart then
            ctlDrain.episodePaused = true
        end
        self:AddAuditEntry("SendNextChunk deferred - zone/combat transition in progress")
        return
    end

    -- ChatThrottleLib awareness — defer if other addons are using bandwidth
    if not self:HasSyncBandwidth() then
        ctlDeferTotal = ctlDeferTotal + 1

        -- Drain instrumentation (measurement only; the deferral behavior
        -- below is unchanged).
        local CTL = _G.ChatThrottleLib
        local availNow = (CTL and CTL.avail) or -1
        local threshold = math.max(CTL_BANDWIDTH_MIN, syncState.lastChunkBytes or 0)
        local nowT = GetTime()
        local samples = ctlDrain.samples
        samples[#samples + 1] = { t = nowT, avail = availNow, threshold = threshold }
        while #samples > ctlDrain.sampleCap do
            table.remove(samples, 1)
        end
        if not ctlDrain.episodeStart then
            ctlDrain.episodeStart = nowT
            ctlDrain.episodeDefers = 0
            ctlDrain.overlapCount = 0
            ctlDrain.minAvail = nil
            ctlDrain.minAvailAt = nil
        end
        ctlDrain.episodeDefers = ctlDrain.episodeDefers + 1
        if availNow >= 0 and (not ctlDrain.minAvail or availNow < ctlDrain.minAvail) then
            ctlDrain.minAvail = availNow
            ctlDrain.minAvailAt = nowT
        end
        if ctlDrain.timersPending > 0 then
            ctlDrain.overlapCount = ctlDrain.overlapCount + 1
            ctlDrain.overlapTotal = ctlDrain.overlapTotal + 1
        end
        ctlDrain.timersPending = ctlDrain.timersPending + 1

        -- Rate limit: first 10 verbose, then every 20th
        if ctlDeferTotal <= 10 or ctlDeferTotal % 20 == 0 then
            local availStr = availNow >= 0 and string.format("%.0f", availNow) or "?"
            local suffix = ""
            if ctlDeferTotal > 10 then
                suffix = ", " .. ctlDeferTotal .. " total"
            end
            self:AddAuditEntry("CTL low (avail=" .. availStr
                .. ", need=" .. threshold
                .. ", #" .. ctlDeferTotal
                .. ", t=" .. string.format("%.3f", nowT)
                .. suffix
                .. ") - deferring " .. CTL_BACKOFF_DELAY .. "s")
        end
        C_Timer.After(CTL_BACKOFF_DELAY, function()
            ctlDrain.timersPending = math.max(0, ctlDrain.timersPending - 1)
            self:SendNextChunk()
        end)
        return
    end

    -- CTL drain episode ended: bandwidth is back. Summarize so a capture can
    -- attribute the stall (overlaps => timer-chain multiplication; pinned
    -- min-avail with slow recovery => external contention). An episode still
    -- open when the send session ends is not summarized; the next session's
    -- init resets it.
    if ctlDrain.episodeStart then
        local nowT = GetTime()
        local stall = nowT - ctlDrain.episodeStart
        local CTL = _G.ChatThrottleLib
        local availNow = (CTL and CTL.avail) or -1
        local rateStr = "?"
        if ctlDrain.minAvail and ctlDrain.minAvailAt and availNow >= 0 then
            local dt = nowT - ctlDrain.minAvailAt
            if dt > 0.001 then
                rateStr = string.format("%.0f", (availNow - ctlDrain.minAvail) / dt)
            end
        end
        self:SyncInfo("CTL recovered: %d deferrals, %d overlapped, stall %.1fs,"
                .. " min avail %s, recovery %s B/s%s",
            ctlDrain.episodeDefers, ctlDrain.overlapCount, stall,
            ctlDrain.minAvail and string.format("%.0f", ctlDrain.minAvail) or "?",
            rateStr,
            ctlDrain.episodePaused and " (zone/combat pause overlapped; stall includes dead time)" or "")
        if stall > ctlDrain.maxStall then
            ctlDrain.maxStall = stall
        end
        ctlDrain.episodeStart = nil
        ctlDrain.episodeDefers = 0
        ctlDrain.overlapCount = 0
        ctlDrain.minAvail = nil
        ctlDrain.minAvailAt = nil
        ctlDrain.episodePaused = nil
    end

    -- v0.28.5: inter-chunk gap floor. WoW's chat server applies a per-recipient
    -- addon-whisper throttle independent of CTL's client-side meter, and drops
    -- the 3rd+ rapid-succession message. Enforce a minimum gap between chunk
    -- issues. First chunk (lastSendIssuedAt == 0) is exempt via the > 0 guard.
    if syncState.lastSendIssuedAt and syncState.lastSendIssuedAt > 0 then
        local gap = GetTime() - syncState.lastSendIssuedAt
        if gap < INTER_CHUNK_GAP_FLOOR then
            C_Timer.After(INTER_CHUNK_GAP_FLOOR - gap, function()
                self:SendNextChunk()
            end)
            return
        end
    end

    -- A loading screen tagged the chunk at the index zoneAbort and cancelled
    -- its ACK timer, and nothing arms another while sync is paused (#284), so
    -- the ladder will not resend it. It goes out again before the send moves
    -- on, unless its ACK settled it during the pause or a NACK has since asked
    -- past it (#295). Decided here rather than by stepping the index back at
    -- the resume: this call can defer, and a stepped-back index would read a
    -- genuine ACK for the chunk as stale.
    local paused = syncState.chunkOutcomes[syncState.sendChunkIndex]
    local resend = paused ~= nil and paused.outcome == "zoneAbort"
        and not paused.nackedPast
    if not resend then
        syncState.sendChunkIndex = syncState.sendChunkIndex + 1
    end
    local idx = syncState.sendChunkIndex
    local chunk = syncState.sendChunks[idx]

    if not chunk then
        syncState.sendChunkIndex = syncState.sendChunkIndex - 1
        self:FinishSending()
        return
    end
    if resend then
        self:SyncInfo("Resending chunk %d to %s after the loading screen",
            idx, tostring(syncState.sendTarget))
        -- The anchor is left alone. The loading screen zeroed it, so a stamp
        -- here is one a transmission completing inside the pause wrote, and
        -- that is what an ACK landing before this resend's callback answers.
    end

    -- v0.28.4: record send attempt and inter-chunk gap for H2 diagnostics
    local nowTime = GetTime()
    local interChunkGap = (syncState.lastSendIssuedAt and syncState.lastSendIssuedAt > 0)
        and (nowTime - syncState.lastSendIssuedAt) or nil
    syncState.lastSendIssuedAt = nowTime
    syncState.chunkOutcomes = syncState.chunkOutcomes or {}
    if not syncState.chunkOutcomes[idx] then
        syncState.chunkOutcomes[idx] = {
            attempts = 0,
            retryReasons = {},
            outcome = "pending",
            wireToAck = nil,
            bytes = 0,
            ratio = 0,
        }
    elseif syncState.chunkOutcomes[idx].outcome ~= "ok" then
        -- Back on the wire, so pending again, whatever a loading screen tagged
        -- it (#281). An acked chunk stays acked: a NACK can name one (#290).
        syncState.chunkOutcomes[idx].outcome = "pending"
    end
    syncState.chunkOutcomes[idx].attempts = syncState.chunkOutcomes[idx].attempts + 1
    -- A NACK's mark covers one pass of the chunk (#295).
    syncState.chunkOutcomes[idx].nackedPast = nil

    -- Attached at serialize time rather than baked into the chunk so a NACK
    -- or timeout retransmit of the final chunk still carries it. Only on the
    -- final chunk, and only when something is actually left: an uncapped
    -- session puts nothing new on the wire, which is what keeps the builder
    -- key-parity check in the wire contract green.
    local remaining
    if idx == #syncState.sendChunks and (syncState.sendRemainingBuckets or 0) > 0 then
        remaining = syncState.sendRemainingBuckets
    end

    local serialized = self:Serialize(self:BuildSyncDataMessage({
        chunk = idx,
        totalChunks = #syncState.sendChunks,
        transactions = chunk.transactions,
        moneyTransactions = chunk.moneyTransactions,
        eventCounts = chunk.eventCounts,
        remaining = remaining,
    }))
    local msg = compressMessage(serialized)
    syncState.lastChunkBytes = #msg

    local rawLen = #serialized
    local msgLen = #msg
    -- v0.28.7: capture per-chunk compression for FinishSending summary
    if syncState.chunkOutcomes and syncState.chunkOutcomes[idx] then
        syncState.chunkOutcomes[idx].bytes = msgLen
        syncState.chunkOutcomes[idx].ratio = msgLen / math.max(rawLen, 1)
    end
    local chunkRecords = #chunk.transactions + #chunk.moneyTransactions
    local total = #syncState.sendChunks
    local ctlAvailAtSend = ""
    do
        local CTL = _G.ChatThrottleLib
        if CTL and CTL.avail then
            ctlAvailAtSend = ", CTL.avail=" .. string.format("%.0f", CTL.avail)
            -- v0.28.4: also capture priority-queue depths (ALERT/NORMAL/BULK)
            if CTL.Prio then
                local qA = (CTL.Prio.ALERT and CTL.Prio.ALERT.nSize) or 0
                local qN = (CTL.Prio.NORMAL and CTL.Prio.NORMAL.nSize) or 0
                local qB = (CTL.Prio.BULK and CTL.Prio.BULK.nSize) or 0
                ctlAvailAtSend = ctlAvailAtSend .. ", CTLq=" .. qA .. "/" .. qN .. "/" .. qB
            end
        end
    end
    local gapStr = interChunkGap and string.format(", gap=%.2fs", interChunkGap) or ""
    -- Percent OF RAW, matching chunkOutcomes.ratio and the FinishSending
    -- summary. This line used to print percent reduction, so the same chunk
    -- read as 31 here and 69 there; every byte budget in CLAUDE.md is derived
    -- from the of-raw form, so that is the one convention. Do not flip either
    -- site independently.
    local chunkMsg = "Sending chunk " .. idx .. "/" .. total
        .. " to " .. (syncState.sendTarget or "?")
        .. " (" .. chunkRecords .. " records, " .. rawLen .. "->" .. msgLen .. " bytes"
        .. ", " .. math.floor((msgLen / math.max(rawLen, 1)) * 100) .. "% of raw"
        .. ctlAvailAtSend .. gapStr .. ")"
    -- Chat: every chunk; audit trail: 1st, every 10th, and last
    self:AddAuditEntry(chunkMsg, true)
    if idx == 1 or idx == total or idx % 10 == 0 then
        self:AddAuditEntry(chunkMsg)
    end

    if msgLen > WHISPER_SAFE_BYTES then
        self:Print("|cffff0000Sync WARNING:|r chunk " .. idx .. " is " .. msgLen
            .. "b (>" .. WHISPER_SAFE_BYTES .. "), may be dropped!")
        self:SyncWarn("chunk " .. idx .. " is " .. msgLen
            .. " bytes (>" .. WHISPER_SAFE_BYTES
            .. "), may be silently dropped by AceComm WHISPER")
    end

    -- Hard timeout safety net — fires if AceComm callback never completes.
    -- Use C_Timer.NewTicker(n, cb, 1) for a cancellable one-shot timer;
    -- C_Timer.After returns nil in WoW so it can't be cancelled or tracked.
    if syncState.sendHardTimer then
        syncState.sendHardTimer:Cancel()
    end
    syncState.sendHardTimer = C_Timer.NewTicker(120, function()
        if syncState.sending then
            self:SyncError("Send hard timeout (120s), AceComm never finished, aborting")
            self:FinishSending("send stalled")
        end
    end, 1)

    -- Record send time for RTT measurement
    syncState.sendChunkSentAt = GetTime()

    -- The callback below cannot be cancelled, so a chunk still queued when its
    -- session ends completes after the teardown, possibly inside the next
    -- session (#273). It keeps the session it was issued under to check, and
    -- its own issue time.
    local session = syncState.prepToken
    local issuedTo = syncState.sendTarget
    local issuedAt = syncState.sendChunkSentAt

    -- ACK timer deferred until message fully transmitted via AceComm callback.
    -- AceComm calls callbackFn(callbackArg, bytesSent, totalLen) per CTL piece.
    if not self:SendSyncWhisper(PREFIX, msg, syncState.sendTarget, "NORMAL",
        function(_cbArg, sent, totalBytes)
            if sent < totalBytes then return end
            -- Torn down with nothing new started, or another session accepted
            -- since. Either way the fields and the ACK timer below belong to
            -- someone else now. Logged rather than dropped, because it is the
            -- only trace that a queued chunk outlived its session.
            if not syncState.sending or syncState.prepToken ~= session then
                self:SyncInfo("Chunk %d to %s transmitted after its session ended"
                        .. " (%.2fs queue-to-wire)",
                    idx, tostring(issuedTo), GetTime() - issuedAt)
                return
            end
            -- v0.28.4: record wire-completion time — anchor for wire-to-ACK latency
            syncState.sendChunkTransmittedAt = GetTime()
            -- No ACK timer while sync is paused (#284). The pause cancelled
            -- this chunk's timer and the resume resends it unless its ACK
            -- lands first (#295), so a timer armed now could only book a
            -- retry for the pause, or fire while the resume waits on
            -- ChatThrottleLib and step the index below this chunk. The anchor
            -- above is still stamped: the ACK can arrive inside the pause.
            local syncPaused = isSyncPaused()
            -- Diagnostic: log transmit completion timing. From this attempt's
            -- own issue: a resend queued behind it rewrites sendChunkSentAt.
            local queueDuration = string.format("%.2f", GetTime() - issuedAt)
            local postAvail = _G.ChatThrottleLib and _G.ChatThrottleLib.avail
                and string.format("%.0f", _G.ChatThrottleLib.avail) or "?"
            local pausedStr = syncPaused and ", paused, no ACK timer" or ""
            self:AddAuditEntry("Chunk " .. idx .. " transmitted ("
                .. queueDuration .. "s queue-to-wire, CTL.avail=" .. postAvail
                .. pausedStr .. ")")
            if syncPaused then return end
            -- Message fully transmitted — now start ACK timer
            if syncState.sendTimer then
                syncState.sendTimer:Cancel()
            end
            syncState.sendTimer = C_Timer.NewTicker(ACK_TIMEOUT, function()
                if not syncState.sending then return end
                if syncState.sendRetryCount < MAX_RETRIES then
                    syncState.sendRetryCount = syncState.sendRetryCount + 1
                    syncState.sendChunkIndex = syncState.sendChunkIndex - 1
                    local retryChunk = syncState.sendChunkIndex + 1
                    -- v0.28.4: enriched diagnostic context (H1/H2/H3 discriminators)
                    local fragments = math.ceil((syncState.lastChunkBytes or 0) / 255)
                    local wireAnchor = syncState.sendChunkTransmittedAt or 0
                    local gapSinceWire = (wireAnchor > 0)
                        and string.format("%.2fs", GetTime() - wireAnchor) or "?"
                    local liveness = self:IsGuildMemberOnline(syncState.sendTarget)
                    local livenessStr = (liveness == true) and "online"
                        or (liveness == false) and "offline" or "unknown"
                    self:SyncWarn("ACK timeout, retrying chunk " .. retryChunk
                        .. " (attempt " .. (syncState.sendRetryCount + 1) .. "/"
                        .. (MAX_RETRIES + 1) .. ")"
                        .. ", fragments~=" .. fragments
                        .. ", gapSinceWire=" .. gapSinceWire
                        .. ", nacksThisChunk=" .. (syncState.nacksForCurrentChunk or 0)
                        .. ", target=" .. livenessStr)
                    -- v0.28.7: tag retry cause for FinishSending histogram
                    if syncState.chunkOutcomes and syncState.chunkOutcomes[retryChunk] then
                        table.insert(syncState.chunkOutcomes[retryChunk].retryReasons, "ackTimeout")
                    end
                    self:SendNextChunk()
                else
                    -- v0.28.4: record abort outcome on this timer's own chunk,
                    -- the one that ran out of attempts. A NACK can move the
                    -- send index below it while its last attempt is still
                    -- queued (#281).
                    self:_TagInFlightChunk("aborted", idx)
                    self:SyncError("ACK timeout from "
                        .. (syncState.sendTarget or "unknown")
                        .. " after " .. (MAX_RETRIES + 1) .. " attempts, aborting")
                    self:FinishSending("ack timeout")
                end
            end, 1)
        end) then
        self:SyncError("Target " .. (syncState.sendTarget or "?")
            .. " went offline, aborting send")
        -- v0.28.7: tag outcome for histogram attribution. The index is still
        -- idx here: nothing between the issue and the refusal moves it.
        self:_TagInFlightChunk("sendFailed")
        self:FinishSending("peer offline")
        return
    end
end

--- Clean up sending state after sync completes or aborts.
--
-- `abortCause` names how the session ended, for the one question the per-chunk
-- histogram cannot answer (#202). `sendChunkIndex` advances at ISSUE time and
-- `HandleAck` marks the acked chunk "ok" without advancing it, so between an
-- ACK and the next issue (at least `INTER_CHUNK_GAP_FLOOR`, against a measured
-- 0.2 to 0.5s wire-to-ACK) the indexed chunk is already settled and no chunk is
-- on the wire at all. Abort paths tag through `_TagInFlightChunk`, which tags
-- only a pending chunk, so in that window they tag nothing, which is honest
-- about the wire and says nothing about the session. (The 120s send-stall
-- teardown tags nothing at all: #298.) Reading
-- the histogram as the session's verdict is what made a BUSY-killed send
-- indistinguishable from a clean one even after the block started being
-- written. The cause is therefore carried in, not inferred: the histogram stays
-- a count of chunks and the verdict clause is a statement about the session.
-- @param abortCause string|nil Why the send ended early; nil means it completed
function GBL:FinishSending(abortCause)
    local target = syncState.sendTarget or "?"
    local sent = syncState.sendChunkIndex
    local total = #syncState.sendChunks
    local elapsed = GetServerTime() - syncState.sendStartTime

    self:AddAuditEntry("Send complete to " .. target
        .. " - " .. sent .. "/" .. total .. " chunks"
        .. ", " .. syncState.sendTotalRecords .. " records, " .. elapsed .. "s")

    -- Close a drain episode that is still open, BEFORE the stats line reads
    -- maxStall. SendNextChunk's recovery block only fires when bandwidth
    -- returns, so a send that aborts mid-stall (in production the 120s
    -- sendHardTimer at ScheduleSendTimeout) leaves the episode open and its
    -- stall unrecorded. That episode is the longest of the session by
    -- definition, because it is the one that ended it, so dropping it made
    -- "longest stall" read 0.0s on exactly the sessions that stalled to death.
    -- Tagged distinctly from "CTL recovered" so a capture can tell a truncated
    -- episode (still starved, duration is a lower bound) from a recovered one.
    if ctlDrain.episodeStart then
        local openStall = GetTime() - ctlDrain.episodeStart
        if openStall > ctlDrain.maxStall then
            ctlDrain.maxStall = openStall
        end
        self:SyncInfo("CTL still starved at send end: %d deferrals, %d overlapped,"
                .. " stall %.1fs and counting, min avail %s%s",
            ctlDrain.episodeDefers, ctlDrain.overlapCount, openStall,
            ctlDrain.minAvail and string.format("%.0f", ctlDrain.minAvail) or "?",
            ctlDrain.episodePaused
                and " (zone/combat pause overlapped; stall includes dead time)" or "")
        ctlDrain.episodeStart = nil
        ctlDrain.episodeDefers = 0
        ctlDrain.overlapCount = 0
        ctlDrain.minAvail = nil
        ctlDrain.minAvailAt = nil
        ctlDrain.episodePaused = nil
    end

    -- Keep the "Sync stats: " and " CTL deferrals" tokens verbatim; captures
    -- and downstream parsing key on them.
    self:AddAuditEntry("Sync stats: " .. ctlDeferTotal .. " CTL deferrals"
        .. ", " .. ctlDrain.overlapTotal .. " overlapped timers"
        .. ", longest stall " .. string.format("%.1f", ctlDrain.maxStall) .. "s"
        .. ", " .. (syncState.helloRepliesDuringSync or 0) .. " HELLO replies suppressed"
        .. ", " .. (syncState.nacksReceivedDuringSync or 0) .. " NACKs received")

    -- v0.28.7: per-peer outcomes + cause attribution + compression summary
    -- Replaces v0.28.4's single `Sync outcomes:` line. Splits aborted causes
    -- (ackTimeout/combat/zone/busy/offline) so a noisy test session can be
    -- distinguished from a genuine reliability issue. Back-solves per-fragment
    -- loss using observed avg fragments rather than `lastChunkBytes` so that
    -- A/B data across versions is comparable even when chunk size differs.
    local on1, on2, on3plus = 0, 0, 0
    local outcomes = { ok = 0, aborted = 0, combatAbort = 0,
                       zoneAbort = 0, busyAbort = 0, sendFailed = 0,
                       disabledAbort = 0 }
    local causes = { ackTimeout = 0, nack = 0 }
    local chunksSeen, totalAttempts, wireLossRetries = 0, 0, 0
    local sumFrags = 0
    local ratios = {}
    local wireToAcks = {}
    local overSized = 0

    for _, o in pairs(syncState.chunkOutcomes or {}) do
        chunksSeen = chunksSeen + 1
        local attempts = o.attempts or 0
        totalAttempts = totalAttempts + attempts

        if o.outcome == "ok" then
            if attempts <= 1 then on1 = on1 + 1
            elseif attempts == 2 then on2 = on2 + 1
            else on3plus = on3plus + 1 end
        end

        if outcomes[o.outcome] ~= nil then
            outcomes[o.outcome] = outcomes[o.outcome] + 1
        end

        for _, reason in ipairs(o.retryReasons or {}) do
            if causes[reason] ~= nil then
                causes[reason] = causes[reason] + 1
                wireLossRetries = wireLossRetries + 1
            end
        end

        if o.bytes and o.bytes > 0 then
            sumFrags = sumFrags + math.ceil(o.bytes / 255)
            -- The one-fragment invariant, measured rather than assumed. #92
            -- sized the packer for the worst compression ratio ever recorded,
            -- but every one of those ratios was measured on a message three
            -- times this size, and LibDeflate does worse on smaller inputs. A
            -- non-zero count here is that assumption failing.
            if o.bytes > 255 then
                overSized = overSized + 1
            end
        end
        if o.ratio and o.ratio > 0 then
            table.insert(ratios, o.ratio)
        end
        if o.outcome == "ok" and o.wireToAck and o.wireToAck > 0 then
            table.insert(wireToAcks, o.wireToAck)
        end
    end

    local chunkFail, pFragStr = "n/a", "n/a"
    if chunksSeen >= 3 and totalAttempts > 0 then
        local cf = wireLossRetries / totalAttempts
        if cf > 0.5 then cf = 0.5 end
        chunkFail = string.format("%.1f%%", cf * 100)
        local avgFrags = (chunksSeen > 0) and (sumFrags / chunksSeen) or 1
        if avgFrags < 1 then avgFrags = 1 end
        local pf = 1 - (1 - cf) ^ (1 / avgFrags)
        pFragStr = string.format("%.1f%% (n=%.1f frags/chunk)", pf * 100, avgFrags)
    end

    local ratioSummary = "n/a"
    if #ratios > 0 then
        table.sort(ratios)
        local minR, maxR = ratios[1], ratios[#ratios]
        local medR = ratios[math.floor(#ratios / 2) + 1]
        ratioSummary = string.format("%.0f%% / %.0f%% / %.0f%% of raw (min/med/max)",
            minR * 100, medR * 100, maxR * 100)
    end

    -- The session verdict, outside the chunk histogram because it is not a
    -- count of chunks. Present on every session so a capture never has to read
    -- an absence, and greppable as "session ended by" for the aborts alone.
    local verdict = abortCause
        and (", session ended by " .. tostring(abortCause)
            .. " at chunk " .. sent .. "/" .. total)
        or ", session complete"
    self:AddAuditEntry("Sync outcomes for " .. target .. ": "
        .. on1 .. " on 1st, " .. on2 .. " on 2nd, " .. on3plus .. " on 3rd+, "
        .. "aborted: " .. outcomes.aborted .. " ackTimeout + "
        .. outcomes.combatAbort .. " combat + " .. outcomes.zoneAbort .. " zone + "
        .. outcomes.busyAbort .. " busy + " .. outcomes.sendFailed .. " offline + "
        .. outcomes.disabledAbort .. " disabled"
        .. verdict)
    self:AddAuditEntry("Retry causes for " .. target .. ": "
        .. "ackTimeout=" .. causes.ackTimeout .. ", nack=" .. causes.nack
        .. ", chunkFail=" .. chunkFail .. ", p_frag=" .. pFragStr)
    self:AddAuditEntry("Compression for " .. target .. ": " .. ratioSummary
        .. ", " .. overSized .. " chunk(s) over 1 fragment")

    -- Wire-to-ACK has been recorded per chunk since v0.28.7 and never
    -- aggregated. It is what says whether ACK_TIMEOUT has headroom: the
    -- timeout is only sane while its max sits well below it.
    local latencySummary = "n/a"
    if #wireToAcks > 0 then
        table.sort(wireToAcks)
        latencySummary = string.format("%.2fs / %.2fs / %.2fs (min/med/max)",
            wireToAcks[1], wireToAcks[math.floor(#wireToAcks / 2) + 1],
            wireToAcks[#wireToAcks])
    end
    self:AddAuditEntry("Wire-to-ACK for " .. target .. ": " .. latencySummary
        .. ", timeout " .. ACK_TIMEOUT .. "s")

    -- Read before the teardown zeroes it: the check below pulls from a
    -- smaller peer only after a session that ran to the end (#345).
    local wholeSession = abortCause == nil
        and (syncState.sendRemainingBuckets or 0) == 0

    syncState.sending = false
    syncState.sendTarget = nil
    syncState.sendChunks = {}
    syncState.sendChunkIndex = 0
    syncState.sendRetryCount = 0
    syncState.sendStartTime = 0
    syncState.sendTotalRecords = 0
    syncState.sendRemainingBuckets = 0
    syncState.sendChunkSentAt = 0
    syncState.lastChunkBytes = 0
    syncState.lastSendIssuedAt = 0
    syncState.sendChunkTransmittedAt = 0
    syncState.nacksForCurrentChunk = 0
    syncState.chunkOutcomes = {}
    if syncState.sendTimer then
        syncState.sendTimer:Cancel()
        syncState.sendTimer = nil
    end
    if syncState.sendHardTimer then
        syncState.sendHardTimer:Cancel()
        syncState.sendHardTimer = nil
    end
    self:StopFpsMonitor()

    -- Bidirectional check: after sending, do we need data from this peer?
    -- Brief delay to let the peer process our data (their FinishReceiving).
    local cleanTarget = self:CanonicalPeerKey(target)
    -- `enabled` is read here as well as inside the callback. The callback's own
    -- check is what makes the ordinary disable safe, but on that path this
    -- timer is dead weight by construction, and it is not merely wasteful: a
    -- player who unticks and re-ticks inside the 500ms passes the callback's
    -- check and runs the check for the session they just cancelled, which can
    -- stamp lastSupersetNudge and burn the 60s throttle on a peer nobody
    -- nudged. Both go away by not arming it.
    if self.db.profile.sync.autoSync and self.db.profile.sync.enabled then
        C_Timer.After(0.5, function()
            if syncState.receiving then return end
            if isSyncPaused() then return end
            if not self.db.profile.sync.enabled then return end
            if InCombatLockdown and InCombatLockdown() then return end

            local peerInfo = syncState.peers[cleanTarget]
            if not peerInfo or not peerInfo.dataHash then
                -- Nothing to compare against. We are free either way, and
                -- the next HELLO from anyone brings the next opportunity.
                return
            end

            local gd = self:GetGuildData()
            if not gd then return end
            local localHash = self:GetDataHash(gd)
            local localCount = #gd.transactions + #gd.moneyTransactions

            local remoteTxCount = peerInfo.txCount or 0
            if peerInfo.dataHash ~= localHash
                or remoteTxCount ~= localCount then
                if localCount > remoteTxCount
                    and wholeSession
                    and peerInfo.dataHash ~= localHash
                    and smallerPeerPullAllowed(self, cleanTarget, remoteTxCount) then
                    -- A pull from a smaller peer (#345), only after a session
                    -- that ran to the end with nothing held back. The peer now
                    -- holds every record we have in the buckets that differed,
                    -- so whatever still differs is theirs, and if nothing does
                    -- the answer is one empty chunk. That is evidence rather
                    -- than a guess, so it neither waits out the interval nor
                    -- needs us to be the store nobody is ahead of. It stamps,
                    -- so their next HELLO does not pull again straight after.
                    -- A count difference alone is not enough: with equal
                    -- hashes there is nothing to pull.
                    syncState.lastSmallerPull[cleanTarget] = GetServerTime()
                    self:AddAuditEntry("Bidirectional check: hashes still differ with "
                        .. cleanTarget .. " (local=" .. localCount .. " > remote="
                        .. remoteTxCount .. ") - pulling from the smaller peer")
                    self:RequestSync(cleanTarget, gd.syncState.lastSyncTimestamp or 0)
                elseif localCount > remoteTxCount then
                    self:AddAuditEntry("Bidirectional check: skipped - likely superset (local="
                        .. localCount .. " > remote=" .. remoteTxCount .. ")")
                    -- Symmetric with the HandleHello superset re-nudge (v0.32.12):
                    -- we are ahead and skipping, so a behind peer past the hash-gate
                    -- HELLO-reply suppression gets no further signal and can starve
                    -- (the pure-skip gap the v0.28.x amplifier note flagged at this
                    -- site). Re-send the HELLO reply, throttled per peer through the
                    -- same lastSupersetNudge map the HandleHello nudge uses so the two
                    -- sites cannot double-nudge within one window. SendHelloReply is
                    -- an isReply HELLO, which drives the peer's shouldSync path, so it
                    -- is a real pull trigger rather than mere discovery.
                    -- The cooldown gates the nudge as well as the pull (#202).
                    -- Until a BUSY abort reached this code the arm below could
                    -- not be the one a declining peer hit, because the branch
                    -- was only reached after a send that ran to the end. Now
                    -- it is the EXPECTED arm for a BUSY abort: we were serving
                    -- this peer because it was behind, so we still hold more
                    -- 0.5s later and the IsPeerBusy arm further down is never
                    -- reached. Nudging there is worse than wasted, because
                    -- SUPERSET_NUDGE_THROTTLE (60s) outlives BUSY_COOLDOWN
                    -- (30s): the peer becomes eligible again at 30s with the
                    -- HandleHello re-nudge suppressed for another 30, so a
                    -- peer past the hash-gate reply suppression starves longer
                    -- than if we had said nothing.
                    local nudgeNow = GetServerTime()
                    if self:IsPeerBusy(cleanTarget) then
                        self:AddAuditEntry("Held the superset nudge for "
                            .. cleanTarget .. " - busy cooldown")
                    elseif nudgeNow - (syncState.lastSupersetNudge[cleanTarget] or 0)
                            >= SUPERSET_NUDGE_THROTTLE then
                        self:SendHelloReply(cleanTarget)
                        syncState.lastSupersetNudge[cleanTarget] = nudgeNow
                        self:AddAuditEntry("Nudged behind peer " .. cleanTarget
                            .. " to pull (superset, bidirectional hash-gate bypass)")
                    end
                elseif self:IsPeerBusy(cleanTarget) then
                    self:AddAuditEntry("Bidirectional check: skipped "
                        .. cleanTarget .. " - busy cooldown")
                else
                    self:AddAuditEntry("Bidirectional check: hashes still differ with "
                        .. cleanTarget .. " - requesting sync")
                    local since = gd.syncState.lastSyncTimestamp or 0
                    self:RequestSync(cleanTarget, since)
                end
            else
                self:AddAuditEntry("Bidirectional check: hashes match with "
                    .. cleanTarget .. " - no sync needed")
            end
        end)
    end
end

------------------------------------------------------------------------
-- Receiving
------------------------------------------------------------------------

--- Normalize a local record's ID and timestamp to match an incoming record.
-- Always adopts the sender's ID and timestamp (sender-wins) so that the
-- receiver fully converges with the sender in a single sync cycle.
-- Also normalizes timestamp to ensure consistent bucket hash placement
-- (bucket hashes group by timestamp; divergent timestamps cause the same
-- record to land in different buckets, triggering perpetual re-syncs).
-- @param incomingRecord table Received record with its ID
-- @param matchedKey string The local seenTxHashes key that fuzzy-matched
-- @param guildData table Guild data from AceDB
-- @param idIndex table Pre-built lookup of record.id → record reference
-- @return boolean True if normalization happened
function GBL:NormalizeRecordId(incomingRecord, matchedKey, guildData, idIndex)
    local incomingId = incomingRecord.id
    if not incomingId or incomingId == matchedKey then return false end

    -- Sender-wins: always adopt the incoming ID so the receiver fully
    -- converges with the sender in one cycle. The sync protocol serializes
    -- direction (one side sends per cycle), preventing oscillation.
    local newTs = GBL:SafeRecordTimestamp(incomingRecord)

    -- Find local record via pre-built index
    local localRecord = idIndex and idIndex[matchedKey] or nil
    if localRecord then
        localRecord.id = incomingId
        localRecord._occurrence = incomingRecord._occurrence
        -- Normalize timestamp for consistent bucket hash placement
        localRecord.timestamp = newTs
        -- Both fingerprint caches key on the record count, which a rewrite in
        -- place does not move, so reset here at the rewrite rather than at
        -- one of the ways a receive ends. A stale hash on the next HELLO
        -- restarts an all-duplicate session every round until the count
        -- moves. Reset at session end only, a receive turned off mid-stream
        -- never reset at all (#330).
        self:ResetHashCache()
    end
    -- If the record itself is absent (removed by dedup cleanup):
    -- only seenTxHashes updated (harmless)

    -- Atomic seenTxHashes update: add new FIRST, then remove old
    guildData.seenTxHashes[incomingId] = newTs
    guildData.seenTxHashes[matchedKey] = nil

    return true
end

--- Whisper the ACK for one chunk to its sender.
-- @param sender string The peer the chunk came from
-- @param chunk number|nil The chunk's own number, echoed back
-- @param stored number Records this chunk stored
local function sendAck(self, sender, chunk, stored)
    local ackMsg = self:Serialize({
        type = "ACK",
        chunk = chunk,
        stored = stored,
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
    })
    ackMsg = compressMessage(ackMsg)
    self:SendSyncWhisper(PREFIX, ackMsg, sender, "ALERT")
end

--- Process an incoming SYNC_DATA chunk — dedup, normalize IDs, and store.
-- When a fuzzy duplicate is detected, adopts the sender's ID and timestamp
-- (sender-wins) so the receiver fully converges in a single sync cycle.
-- Sends an ACK back to the sender after processing. A chunk that would open
-- a receive in combat or its cooldown tail is refused with BUSY instead (#289).
-- @param sender string Sender name
-- @param data table Deserialized chunk payload
function GBL:HandleSyncData(sender, data)
    if not syncState.receiving then
        -- Unexpected but valid data: start receiving, unless combat says no.
        if not data.transactions and not data.moneyTransactions then return end
        -- A chunk the sender issued before our combat BUSY reached it still
        -- lands, and a receive opened on it held `receiving` through the fight
        -- and refused the pull after it (#289). Refused with BUSY so a sender
        -- that lost the first one hears it again, and flagged so the end of
        -- the fight re-advertises, as HandleHello's combat arm does.
        local gateReason, busyWord = combatGateReason(false)
        if gateReason then
            syncState.helloAfterCombat = true
            refuseForCombat(self, sender, "Declined chunk "
                .. tostring(data.chunk or "?") .. " from " .. sender
                .. " (" .. gateReason .. ")", busyWord)
            return
        end
        syncState.receiving = true
        syncState.receiveSource = self:CanonicalPeerKey(sender)
        clearReceiveCounters()
        -- Left false: we did not ask for this, so it earns no receipt. That is
        -- what stops a retransmitted FINAL chunk (the ACK was lost, the sender
        -- resends, we are no longer receiving) from bootstrapping a one-chunk
        -- session of pure duplicates and whispering a second receipt reading
        -- 100% duped for a session that already sent one. The receive timer
        -- reads it too: a quiet session we did not ask for closes rather
        -- than NACKing (#309).
        syncState.receiveRequested = false
        -- Stamped as RequestSync stamps, or the MAX_RECEIVE_DURATION
        -- watchdog never ends this session (#280).
        syncState.receiveStartTime = GetServerTime()
        if data.chunk and data.chunk > 1 then
            self:AddAuditEntry("Auto-bootstrap at chunk " .. data.chunk
                .. " from " .. sender
                .. " (no receive open: a missed abort, or a quiet stream we closed)")
        end
    elseif self:CanonicalPeerKey(sender) ~= self:CanonicalPeerKey(syncState.receiveSource) then
        -- Reject data from a different sender during active receive
        self:AddAuditEntry("Ignored SYNC_DATA from " .. sender
            .. " (receiving from " .. (syncState.receiveSource or "?") .. ")")
        return
    end

    local guildData = self:GetGuildData()
    if not guildData then return end

    -- A stream we asked for starts at chunk 1, because the sender waits for
    -- each chunk's ACK before sending the next. One whose first chunk is
    -- later was already running and ignored our request as a repeat, so it
    -- is not the session we asked for: no receipt for its tail, and a stall
    -- closes it rather than NACKing (#321). A straggler from a dead stream
    -- landing first costs the real session its receipt, and nothing else.
    if syncState.receiveRequested and syncState.receiveGot == 0
        and type(data.chunk) == "number" and data.chunk > 1 then
        syncState.receiveRequested = false
        self:SyncInfo("Receive from %s opened at chunk %d: joined a stream"
            .. " already running, not the one we asked for (no receipt)",
            tostring(sender), data.chunk)
    end

    -- A copy of the chunk just taken: its ACK was lost or late, or a loading
    -- screen resent it. The sender is waiting on that ACK, so it goes out
    -- again, but the records are already here, and walked again they count
    -- as duped, which the figures and the receipt read as the bucket filter
    -- sending them twice (#290). Only the chunk just taken: in stop-and-wait
    -- that is the only copy a sender makes, and "at or below the highest"
    -- would skip a new stream's first chunks after a straggler from a dead
    -- one. The total has to match as well, or it is another stream. And a
    -- chunk has to have been taken: both start at 0, which a malformed chunk
    -- numbered 0 with a total of 0 would match.
    if syncState.receiveGot > 0 and type(data.chunk) == "number"
        and data.chunk == syncState.receiveLastChunk
        and (data.totalChunks or 1) == syncState.receiveExpected then
        syncState.receiveRepeats = syncState.receiveRepeats + 1
        -- A copy shows the sender is alive, as any chunk does.
        syncState.receiveNackCount = 0
        self:ScheduleReceiveTimeout()
        sendAck(self, sender, data.chunk, 0)
        self:SyncInfo("Repeated chunk %d/%s from %s, already taken - ACKed, records skipped",
            data.chunk, tostring(data.totalChunks or "?"), tostring(sender))
        return
    end

    -- Build ID lookup table for O(1) record access during normalization
    local idIndex = {}
    for _, tx in ipairs(guildData.transactions) do
        if tx.id then idIndex[tx.id] = tx end
    end
    for _, tx in ipairs(guildData.moneyTransactions) do
        if tx.id then idIndex[tx.id] = tx end
    end

    local itemStored, itemDuped = 0, 0
    local moneyStored, moneyDuped = 0, 0
    local itemRejected, moneyRejected = 0, 0
    local normalized = 0
    local chunkTotal = #(data.transactions or {}) + #(data.moneyTransactions or {})

    -- Which field failed, counted per chunk so the summary can name the damage
    -- shape without a log line per record.
    syncState.receiveRejectFields = syncState.receiveRejectFields or {}
    local rejectFields = syncState.receiveRejectFields

    for _, tx in ipairs(data.transactions or {}) do
        local accepted, badField, tsRewritten = reconstructSyncRecord(tx, sender)
        if not accepted then
            -- Counted apart from duplicates on purpose. Folding rejects into
            -- the dupe count made total rejection look like perfect
            -- convergence: the redundancy line would read 100% duped, which the
            -- decision rule in CLAUDE.md reads as "the bucket filter is working".
            itemRejected = itemRejected + 1
            rejectFields[badField or "unknown"] =
                (rejectFields[badField or "unknown"] or 0) + 1
            self:SyncDebug("Rejected item record from %s: bad %s",
                tostring(sender), tostring(badField))
        else
            local isDup, matchedKey = self:IsDuplicate(tx, guildData)
            if isDup then
                if matchedKey and matchedKey ~= tx.id then
                    if self:NormalizeRecordId(tx, matchedKey, guildData, idIndex) then
                        normalized = normalized + 1
                        local rec = idIndex[matchedKey]
                        if rec then
                            idIndex[tx.id] = rec
                            idIndex[matchedKey] = nil
                        end
                    end
                end
                itemDuped = itemDuped + 1
            else
                if self:StoreTx(tx, guildData,
                        tsRewritten and { timestampRewritten = true } or nil) then
                    itemStored = itemStored + 1
                    idIndex[tx.id] = tx
                end
            end
        end
    end

    for _, tx in ipairs(data.moneyTransactions or {}) do
        local accepted, badField = reconstructSyncRecord(tx, sender)
        if not accepted then
            moneyRejected = moneyRejected + 1
            rejectFields[badField or "unknown"] =
                (rejectFields[badField or "unknown"] or 0) + 1
            self:SyncDebug("Rejected money record from %s: bad %s",
                tostring(sender), tostring(badField))
        else
            local isDup, matchedKey = self:IsDuplicate(tx, guildData)
            if isDup then
                if matchedKey and matchedKey ~= tx.id then
                    if self:NormalizeRecordId(tx, matchedKey, guildData, idIndex) then
                        normalized = normalized + 1
                        local rec = idIndex[matchedKey]
                        if rec then
                            idIndex[tx.id] = rec
                            idIndex[matchedKey] = nil
                        end
                    end
                end
                moneyDuped = moneyDuped + 1
            else
                if self:StoreMoneyTx(tx, guildData) then
                    moneyStored = moneyStored + 1
                    idIndex[tx.id] = tx
                end
            end
        end
    end

    -- Merge remote eventCounts (max wins, backwards-compat with old peers)
    if data.eventCounts then
        if not guildData.eventCounts then guildData.eventCounts = {} end
        for baseHash, remote in pairs(data.eventCounts) do
            if type(remote) == "table" and type(remote.count) == "number" then
                local localEntry = guildData.eventCounts[baseHash]
                if not localEntry or remote.count > localEntry.count then
                    guildData.eventCounts[baseHash] = {
                        count = remote.count,
                        asOf = remote.asOf or 0,
                    }
                end
            end
        end
    end

    syncState.receiveNormalized = (syncState.receiveNormalized or 0) + normalized
    syncState.receiveItemRejected =
        (syncState.receiveItemRejected or 0) + itemRejected
    syncState.receiveMoneyRejected =
        (syncState.receiveMoneyRejected or 0) + moneyRejected

    local stored = itemStored + moneyStored
    -- Invalidate rescan session caches so the next periodic rescan uses
    -- BuildStoredRecordIndex (ground truth) instead of stale batch counts.
    if stored > 0 then
        self._lastTabBatchCounts = nil
        self._lastMoneyBatchCounts = nil
    end
    local duped = itemDuped + moneyDuped
    -- Assigned unconditionally, so a chunk without the field clears whatever
    -- an earlier one set. Only the final chunk carries it, so anything else
    -- arriving means the session is still running.
    syncState.receiveRemaining = data.remaining
    syncState.receiveGot = syncState.receiveGot + 1
    -- The chunk the stream is on, from the chunk's own number (#290). A
    -- chunk with no number steps it on, which is how the count read it.
    if type(data.chunk) == "number" then
        syncState.receiveLastChunk = data.chunk
    else
        syncState.receiveLastChunk = syncState.receiveLastChunk + 1
    end
    syncState.receiveStored = syncState.receiveStored + stored
    syncState.receiveDuped = syncState.receiveDuped + duped
    syncState.receiveItemStored = (syncState.receiveItemStored or 0) + itemStored
    syncState.receiveItemDuped = (syncState.receiveItemDuped or 0) + itemDuped
    syncState.receiveMoneyStored = (syncState.receiveMoneyStored or 0) + moneyStored
    syncState.receiveMoneyDuped = (syncState.receiveMoneyDuped or 0) + moneyDuped
    syncState.receiveExpected = data.totalChunks or 1

    -- Reset receive timeout — NACK with backoff for missing chunk
    syncState.receiveNackCount = 0  -- reset on successful chunk receipt

    -- Only set timeout if more chunks expected
    if not (data.chunk and data.totalChunks and data.chunk >= data.totalChunks) then
        self:ScheduleReceiveTimeout()
    elseif syncState.receiveTimer then
        syncState.receiveTimer:Cancel()
        syncState.receiveTimer = nil
    end

    sendAck(self, sender, data.chunk, stored)

    local runningTotal = syncState.receiveStored + syncState.receiveDuped
    local dupPctSuffix = ""
    if runningTotal > 0 then
        local dupPct = math.floor(100 * syncState.receiveDuped / runningTotal + 0.5)
        dupPctSuffix = ", " .. dupPct .. "% dup"
    end
    self:AddAuditEntry("Received chunk " .. (data.chunk or "?") .. "/"
        .. (data.totalChunks or "?") .. " from " .. sender
        .. " (" .. chunkTotal .. " records: "
        .. itemStored .. " item new, " .. itemDuped .. " item duped, "
        .. moneyStored .. " money new, " .. moneyDuped .. " money duped"
        .. " - total so far: " .. syncState.receiveStored .. " new" .. dupPctSuffix .. ")")

    self:SendMessage("GBL_SYNC_PROGRESS", sender,
        data.chunk or 0, data.totalChunks or 0, stored)

    -- Complete if this was the last chunk
    if data.chunk and data.totalChunks and data.chunk >= data.totalChunks then
        self:FinishReceiving(sender, true)
    end
end

--- Process an incoming ACK from the receiver.
-- Cancels the timeout and schedules the next chunk.
-- @param sender string Sender name
-- @param data table Deserialized ACK payload
function GBL:HandleAck(sender, data)
    if not syncState.sending then return end
    if self:CanonicalPeerKey(sender) ~= self:CanonicalPeerKey(syncState.sendTarget) then return end

    local ackedChunk = data and data.chunk or syncState.sendChunkIndex
    -- Discard stale ACKs from retried chunks to prevent orphaning active timers
    if ackedChunk ~= syncState.sendChunkIndex then
        self:AddAuditEntry("Discarded stale ACK for chunk " .. ackedChunk
            .. " (expected " .. syncState.sendChunkIndex .. ")")
        return
    end

    if syncState.sendTimer then
        syncState.sendTimer:Cancel()
        syncState.sendTimer = nil
    end

    -- v0.28.4: record outcome + wire-to-ACK latency for this chunk (H4 diagnostic)
    local wireAnchor = syncState.sendChunkTransmittedAt or 0
    local wireToAck = (wireAnchor > 0) and (GetTime() - wireAnchor) or nil
    if syncState.chunkOutcomes and syncState.chunkOutcomes[ackedChunk] then
        syncState.chunkOutcomes[ackedChunk].outcome = "ok"
        syncState.chunkOutcomes[ackedChunk].wireToAck = wireToAck
    end

    local total = #syncState.sendChunks
    -- Only audit-log every 10th ACK and the last one
    if ackedChunk == 1 or ackedChunk == total or ackedChunk % 10 == 0 then
        local rtt = string.format(", %.1fs RTT", GetTime() - (syncState.sendChunkSentAt or GetTime()))
        local wireStr = wireToAck and string.format(", wire-to-ACK=%.2fs", wireToAck) or ""
        self:AddAuditEntry("ACK from " .. sender .. " for chunk " .. ackedChunk
            .. "/" .. total .. rtt .. wireStr)
    end

    syncState.sendRetryCount = 0
    syncState.nacksForCurrentChunk = 0  -- v0.28.4: advancing to next chunk

    -- Adaptive delay between chunks (slows down when FPS is low)
    C_Timer.After(self:GetSyncDelay(), function()
        self:SendNextChunk()
    end)
end

--- Render the reject-field histogram the intake keeps, sorted so two captures
-- of one session read identically. One writer, shared by the receiver's WARN
-- and by the receipt, so the sender is handed the same words the receiver
-- printed rather than a second wording of them.
-- @param map table|nil field name to count
-- @return string "itemID x7, timestamp x5", or "" when there were none
local function rejectFieldText(map)
    local fields = {}
    for field, count in pairs(map or {}) do
        fields[#fields + 1] = tostring(field) .. " x" .. tostring(count)
    end
    table.sort(fields)
    return table.concat(fields, ", ")
end

--- Is this a figure a receipt could honestly carry? A count, never negative,
-- never NaN or infinite. AceSerializer round-trips all three, and rendered
-- they read as measurements ("200% duped", "nan% duped") on the one message
-- type whose only job is to be a measurement, so they are refused rather than
-- printed.
local function isCount(n)
    return type(n) == "number" and n == n and n >= 0
        and n < math.huge and math.floor(n) == n
end

--- The redundancy prose both sides print, so the receiver's Redundancy line
-- and the sender's Receipt line cannot drift into describing one session two
-- ways. Returns nil when nothing was received, which is what suppresses both.
-- @return string|nil "N% duped (d/t received) - items: x% (a/b), money: ..."
local function redundancyText(stored, duped, itemStored, itemDuped,
                              moneyStored, moneyDuped)
    stored = tonumber(stored) or 0
    duped = tonumber(duped) or 0
    local total = stored + duped
    if total <= 0 then return nil end

    local segments = {}
    local function segment(label, segStored, segDuped)
        segStored = tonumber(segStored) or 0
        segDuped = tonumber(segDuped) or 0
        local segTotal = segStored + segDuped
        if segTotal <= 0 then return end
        local pct = math.floor(100 * segDuped / segTotal + 0.5)
        segments[#segments + 1] = label .. ": " .. pct
            .. "% (" .. segDuped .. "/" .. segTotal .. ")"
    end
    segment("items", itemStored, itemDuped)
    segment("money", moneyStored, moneyDuped)

    local line = math.floor(100 * duped / total + 0.5)
        .. "% duped (" .. duped .. "/" .. total .. " received)"
    if #segments > 0 then
        line = line .. " - " .. table.concat(segments, ", ")
    end
    return line
end

--- Read a peer's receipt for a session we served (#237).
-- Log-only by design: the tranche-rotation change waits for two receipts to
-- say the same thing. The figures are the receiver's, computed on its side
-- from what it did with our records, and unreachable from here any other way.
-- A receipt with nothing to report is dropped rather than logged as zeroes.
-- @param sender string Raw sender name
-- @param data table SYNC_RECEIPT payload
function GBL:HandleReceipt(sender, data)
    if type(data) ~= "table" then return end
    local key = tostring(self:CanonicalPeerKey(sender))

    -- Refused rather than rendered. This is the one message type whose only
    -- job is to be a measurement, so a figure that cannot be one is damage,
    -- and printed it would read as a reading.
    if not (isCount(data.stored) and isCount(data.duped)
        and isCount(data.rejected) and isCount(data.itemStored)
        and isCount(data.itemDuped) and isCount(data.moneyStored)
        and isCount(data.moneyDuped)) then
        self:SyncWarn("Unreadable receipt from %s, dropped", key)
        return
    end

    local body = redundancyText(data.stored, data.duped,
        data.itemStored, data.itemDuped, data.moneyStored, data.moneyDuped)
    -- A session in which every record was refused has no percentage and is
    -- exactly the session the sender most needs told about: it is holding
    -- records nobody can accept and will keep serving them. That reading is
    -- why #68 gave rejects a counter of their own.
    if not body and data.rejected <= 0 then return end

    local line = "Receipt from " .. key .. ": "
        .. (body or "nothing stored or duped")
    if data.rejected > 0 then
        line = line .. ", rejected " .. data.rejected
        if type(data.rejectFields) == "string" and data.rejectFields ~= "" then
            line = line .. " (" .. data.rejectFields .. ")"
        end
    end
    -- A receipt from a peer we never served is not evidence about anything,
    -- and this log is what the redundancy decision is read from. Named rather
    -- than dropped: dropping it silently would hide a real receipt whenever
    -- the served-peer record turns out narrower than the cases that produce
    -- one, and that cannot be checked before release.
    if not syncState.capLastTranche[key] then
        line = line .. " (unsolicited, no session served to this peer)"
    end
    self:SyncInfo("%s", line)
end

--- Clean up receiving state and persist sync metadata: the teardown for a
-- receive that finished AND for every one that was aborted.
-- @param sender string The peer that was serving us
-- @param completed boolean|nil true ONLY from the branch that runs when the
--   last chunk has arrived. Every abort path leaves it nil, and a receipt goes
--   out only when it is true: FinishReceiving is the single teardown for both
--   outcomes, a partial session's redundancy is a real percentage over an
--   unrepresentative sample, and the combat abort would put a fresh whisper on
--   the wire in the same frame as the BUSY it sends. Deriving it from
--   receiveGot >= receiveExpected instead would read true for the teardown of
--   a session whose last chunk arrived without a `chunk` field, which never
--   reaches the completion branch and is exactly the malformed peer a receipt
--   should not be sent for.
function GBL:FinishReceiving(sender, completed)
    local totalStored = syncState.receiveStored
    -- Read before the cleanup below, which decrements totalStored, and before
    -- the teardown that zeroes the counters.
    local remainingBuckets = syncState.receiveRemaining or 0
    local madeProgress = totalStored > 0 or (syncState.receiveNormalized or 0) > 0

    local guildData = self:GetGuildData()
    if guildData then
        -- Always checkpoint — bucket fingerprints handle the "still behind"
        -- case more precisely than timestamp rewind. This prevents re-sending
        -- everything on the next sync after a partial failure.
        guildData.syncState.lastSyncTimestamp = GetServerTime()

        guildData.syncState.peers[self:CanonicalPeerKey(sender)] = {
            lastSync = GetServerTime(),
            stored = totalStored,
        }
    end

    -- Post-sync cleanup: trim excess records using merged eventCounts
    if guildData then
        local cleanupRemoved = self:CleanupWithEventCounts(guildData)
        if cleanupRemoved > 0 then
            totalStored = math.max(0, totalStored - cleanupRemoved)
            self:AddAuditEntry("Post-sync cleanup: removed " .. cleanupRemoved
                .. " excess record(s)")
        end
    end

    -- The #332 twin check, after every receive as well as at the update: a
    -- copy kept for want of its twin goes once the twin arrives, and a copy
    -- handed back goes again. Under pcall, because it walks the history and a
    -- raise here would leave this teardown half done; the failure branch
    -- resets the hash cache in case it raised mid-compaction.
    if guildData then
        local ok, dropped = pcall(self.DropForeignRealmTwins, self, guildData,
            self:GetGuildName())
        if ok then
            self._twinCheckFailed = nil
            if dropped > 0 then totalStored = math.max(0, totalStored - dropped) end
        else
            self:ResetHashCache()
            if not self._twinCheckFailed then
                self._twinCheckFailed = true
                self:SystemError("Foreign-realm twin check failed after the receive from %s: %s",
                    tostring(sender), tostring(dropped))
            end
        end
    end

    local totalDuped = syncState.receiveDuped
    local totalNormalized = syncState.receiveNormalized or 0
    local elapsed = GetServerTime() - syncState.receiveStartTime
    local chunksGot = syncState.receiveGot
    -- Named only when there were any, so a clean session's line is unchanged.
    local repeatsText = (syncState.receiveRepeats or 0) > 0
        and (", " .. syncState.receiveRepeats .. " repeated") or ""

    -- No reset here: an id this session rewrote in place reset the hash cache
    -- when it was rewritten (NormalizeRecordId, #330), and the twin check
    -- above resets it whenever it drops a record (#332), so the hash below is
    -- already current.
    local totalTxAfter = guildData
        and (#guildData.transactions + #guildData.moneyTransactions) or 0
    local newHash = guildData and self:GetDataHash(guildData) or 0

    self:AddAuditEntry("Sync complete from " .. (sender or "unknown")
        .. " - " .. totalStored .. " new, " .. totalDuped .. " duped"
        .. ", " .. totalNormalized .. " normalized"
        .. ", " .. chunksGot .. " chunks" .. repeatsText .. ", " .. elapsed .. "s"
        .. " - total tx now: " .. totalTxAfter .. ", hash: " .. newHash)

    -- v0.28.8: redundancy metric — measures bucket-granularity inefficiency.
    -- Suppressed if zero records received (empty sync).
    local itemStored_s = syncState.receiveItemStored or 0
    local itemDuped_s = syncState.receiveItemDuped or 0
    local moneyStored_s = syncState.receiveMoneyStored or 0
    local moneyDuped_s = syncState.receiveMoneyDuped or 0
    local redundancy = redundancyText(totalStored, totalDuped,
        itemStored_s, itemDuped_s, moneyStored_s, moneyDuped_s)
    if redundancy then
        self:AddAuditEntry("Redundancy from " .. (sender or "unknown")
            .. ": " .. redundancy)
    end

    -- Rejects get their own line and their own vocabulary. Folded into the dupe
    -- count they were invisible, and worse than invisible: a peer sending
    -- nothing but corrupt records read as a peer we had fully converged with.
    local rejected = (syncState.receiveItemRejected or 0)
        + (syncState.receiveMoneyRejected or 0)
    local rejectedFields = rejectFieldText(syncState.receiveRejectFields)
    if rejected > 0 then
        self:SyncWarn("Rejected %d record(s) from %s: %s",
            rejected, tostring(sender or "unknown"), rejectedFields)
    end

    -- The figure the v0.28.8 decision rule asks for is computed here, and the
    -- side that decides what the next session carries is the sender, which
    -- holds capLastTranche. One whisper closes that gap (#237). Suppressed on
    -- an empty session for the same reason the Redundancy line above is, and
    -- on an abort for the reasons on this function's own doc comment.
    -- Built here, where the counters still stand, and SENT below once the
    -- receive state is down. compressMessage and SendSyncWhisper both reach
    -- code that can raise (a missing library, the roster walk, CTL), and
    -- unwinding from this point would leave `receiving` true with the timer
    -- armed, which blocks every future pull until the MAX_RECEIVE_DURATION
    -- watchdog. OnCombatStart already orders its own BUSY this way.
    --
    -- `syncState.receiveRequested` is the second condition and not a
    -- belt-and-braces one: without it a retransmitted final chunk arriving
    -- after this session was torn down bootstraps a one-chunk session of pure
    -- duplicates, reaches the completion branch again, and whispers a second
    -- receipt reading 100% duped for a session already reported.
    local receipt
    if completed and syncState.receiveRequested
        and (redundancy or rejected > 0) then
        receipt = self:BuildReceiptMessage({
            stored = totalStored,
            duped = totalDuped,
            itemStored = itemStored_s,
            itemDuped = itemDuped_s,
            moneyStored = moneyStored_s,
            moneyDuped = moneyDuped_s,
            rejected = rejected,
            rejectFields = rejectedFields,
        })
    end

    self:_ClearReceiveSession()

    if receipt then
        local receiptTo = self:CanonicalPeerKey(sender)
        local sent = self:SendSyncWhisper(PREFIX,
            compressMessage(self:Serialize(receipt)), receiptTo)
        -- The outcome, not the attempt (#90's rule for HELLO replies). A
        -- missing Receipt line on the serving side is otherwise unreadable:
        -- a blocked whisper, a peer on an older build and a message lost on
        -- the wire all look identical from over there.
        self:SyncInfo("Receipt to %s: %s", tostring(receiptTo),
            sent and "sent" or "not sent, peer offline")
    end

    self:SendMessage("GBL_SYNC_COMPLETE", sender, totalStored)

    -- Refresh UI if visible
    if self.mainFrame and self.mainFrame.frame
        and self.mainFrame.frame:IsShown() then
        self:RefreshUI()
    end

    -- A capped session leaves buckets behind. Nothing is scheduled to chase
    -- them: the post-sync HELLO below advertises what we now hold, the
    -- sender sees we are still behind and nudges, and the next slice starts
    -- through the ordinary pairing path. Recording it makes the seam between
    -- slices measurable in a capture, which is what decides whether a
    -- self-scheduled continuation is worth building.
    if remainingBuckets > 0 then
        self:AddAuditEntry("Partial session from " .. tostring(sender) .. ": "
            .. remainingBuckets .. " bucket(s) remaining"
            .. (madeProgress and "" or " (no progress)"))
    end

    -- We are free again the moment this returns. Nothing is scheduled to
    -- pick a next partner: the post-sync HELLO below tells the guild what
    -- we now hold, and whoever needs it asks.

    -- Post-sync HELLO: broadcast updated dataset so peers discover our new data
    -- and can request what we now have. Only if we actually stored new records.
    if totalStored > 0 then
        -- A peer that left us records we did not hold is worth asking again
        -- at its next HELLO, whatever its size (#345). Counted after the
        -- cleanup and the twin check: a pull those take straight back stored
        -- nothing, and lifting the stamp then would pull back to back for good.
        syncState.lastSmallerPull[self:CanonicalPeerKey(sender)] = nil
        C_Timer.After(0.5 + math.random() * 1.5, function()
            if not self.db.profile.sync.enabled then return end
            self:BroadcastHello(true)  -- force=true bypasses cooldown
            self:AddAuditEntry("Post-sync HELLO broadcast (received "
                .. totalStored .. " new records)")
        end)
    end
end

------------------------------------------------------------------------
-- Peer tracking
------------------------------------------------------------------------

--- Update the session peer list with data from a HELLO message.
-- @param sender string Peer name
-- @param data table HELLO payload
function GBL:UpdatePeer(sender, data)
    local clean = self:CanonicalPeerKey(sender)
    syncState.peers[clean] = {
        version = data.version,
        minSyncVersion = data.minSyncVersion,
        txCount = data.txCount or 0,
        dataHash = data.dataHash,
        lastScanTime = data.lastScanTime or 0,
        lastSeen = GetServerTime(),
    }
    -- Persist for cross-session discovery (survives relog). The floor rides
    -- along because InitSync seeds the session peer list from here and
    -- RequestSync's gate reads it off the seeded entry.
    local guildData = self:GetGuildData()
    if guildData then
        guildData.knownPeers[clean] = {
            version = data.version,
            minSyncVersion = data.minSyncVersion,
            txCount = data.txCount or 0,
            lastSeen = GetServerTime(),
        }
    end
end

------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------

--- Deprecated: route to Logger.lua. Preserved as a thin shim so test
-- fixtures and any external callers keep working through the transition.
-- New code calls GBL:SyncInfo / SyncWarn / SyncError / SyncDebug directly
-- (or the lower-level GBL:LogSync).
-- @param message string Human-readable log entry
-- @param chatOnly boolean|nil If true, treat as DEBUG-level (chat-only-by-default).
function GBL:AddAuditEntry(message, chatOnly)
    if chatOnly then
        self:SyncDebug(message)
    else
        self:SyncInfo(message)
    end
end

--- Check if a guild member is currently online via the guild roster.
-- Compares names via CanonicalPeerKey on both the parameter and each roster
-- fullName, so connected-realm same-name members stay distinct (a query for
-- "Alice-OtherRealm" does not match the local-realm "Alice").
-- @param name string Character name (bare or realm-qualified)
-- @return boolean|nil true if online, false if offline, nil if not found
function GBL:IsGuildMemberOnline(name)
    local target = self:CanonicalPeerKey(name)
    local numMembers = GetNumGuildMembers()
    if not numMembers or numMembers == 0 then return nil end
    for i = 1, numMembers do
        local fullName, _, _, _, _, _, _, _, isOnline = GetGuildRosterInfo(i)
        if fullName and self:CanonicalPeerKey(fullName) == target then
            return isOnline
        end
    end
    return nil  -- not found in roster
end

--- Scan a guild's records for entries that fall in the epoch-0 window
-- (BucketKeyForRecord == 0). This is the symptom of the long-standing epoch-0
-- leak: a record whose id encodes timeSlot 0 stays in bucket 0 even after its
-- timestamp is repaired, because BucketKeyForRecord reads the id's timeSlot,
-- not the timestamp, and reconstructSyncRecord (sync intake) repairs only the
-- timestamp and never rebuilds the id. Read-only. Classifies offenders by
-- record type, by the peer that supplied them (scannedBy), and by whether the
-- timestamp itself is still invalid, so an in-game capture can show whether the
-- bucket-0 population is local or sync-borne before we choose a remediation.
-- (Rebuilding ids at intake from a clock-derived timeSlot is unsafe: two peers
-- would mint different ids and move the churn into live buckets, so the fix
-- shape depends on what these records actually are.)
-- @param guildData table Guild data (transactions + moneyTransactions)
-- @return table { count, items, money, validTs, invalidTs, sources, byScannedBy, samples }
function GBL:CollectEpochZeroRecords(guildData)
    local out = {
        count = 0, items = 0, money = 0,
        validTs = 0, invalidTs = 0,
        sources = 0, byScannedBy = {}, samples = {},
    }
    if not guildData then return out end

    local function scan(records, isMoney)
        for _, rec in ipairs(records or {}) do
            if self:BucketKeyForRecord(rec) == 0 then
                out.count = out.count + 1
                if isMoney then
                    out.money = out.money + 1
                else
                    out.items = out.items + 1
                end
                if self:IsValidTimestamp(rec.timestamp) then
                    out.validTs = out.validTs + 1
                else
                    out.invalidTs = out.invalidTs + 1
                end
                local src = rec.scannedBy or "?"
                if (out.byScannedBy[src] or 0) == 0 then
                    out.sources = out.sources + 1
                end
                out.byScannedBy[src] = (out.byScannedBy[src] or 0) + 1
                if #out.samples < 10 then
                    table.insert(out.samples, {
                        id = rec.id, type = rec.type, player = rec.player,
                        timestamp = rec.timestamp, scannedBy = rec.scannedBy,
                    })
                end
            end
        end
    end

    scan(guildData.transactions, false)
    scan(guildData.moneyTransactions, true)
    return out
end

--- Print a bucket-0 (epoch-0) diagnostic to chat and record a one-line summary
-- to the sync log. Reached via /gbl epoch0. Investigation aid for the epoch-0
-- leak; see CollectEpochZeroRecords.
function GBL:DumpEpochZeroRecords()
    local guildData = self:GetGuildData()
    if not guildData then
        self:Print("Epoch-0 dump: no guild data available.")
        return
    end
    local r = self:CollectEpochZeroRecords(guildData)
    self:Print(string.format("Epoch-0 (bucket 0) records: %d (%d item, %d money)",
        r.count, r.items, r.money))
    if r.count == 0 then
        self:SyncInfo("Epoch-0 dump: clean (no bucket-0 records)")
        return
    end
    self:Print(string.format("  timestamps: %d valid, %d invalid (< 2004)",
        r.validTs, r.invalidTs))
    self:Print(string.format("  sources (scannedBy): %d", r.sources))
    for src, n in pairs(r.byScannedBy) do
        self:Print(string.format("    %s: %d", tostring(src), n))
    end
    self:Print("  samples:")
    for _, s in ipairs(r.samples) do
        self:Print(string.format("    id=%s ts=%s by=%s",
            tostring(s.id), tostring(s.timestamp), tostring(s.scannedBy)))
    end
    self:SyncInfo(
        "Epoch-0 dump: %d records (%d item / %d money; %d valid-ts / %d invalid-ts; %d sources)",
        r.count, r.items, r.money, r.validTs, r.invalidTs, r.sources)
end

------------------------------------------------------------------------
-- Public getters (for UI and tests)
------------------------------------------------------------------------

--- Return a snapshot of current sync status.
-- @return table Status fields
function GBL:GetSyncStatus()
    return {
        enabled = self.db.profile.sync.enabled,
        sending = syncState.sending,
        -- A send that has claimed the slot but is still working out what to
        -- put in it (#115). Always implies sending; additive, so nothing that
        -- only reads `sending` had to change.
        preparing = syncState.prep ~= nil,
        receiving = syncState.receiving,
        sendTarget = syncState.sendTarget,
        receiveSource = syncState.receiveSource,
        sendProgress = syncState.sendChunkIndex .. "/" .. #syncState.sendChunks,
        receiveProgress = syncState.receiveLastChunk .. "/" .. syncState.receiveExpected,
        zonePaused = syncState.zonePaused,
        combatPaused = syncState.combatPaused,
        receiveNackCount = syncState.receiveNackCount,
        receiveItemDuped = syncState.receiveItemDuped,
        receiveMoneyDuped = syncState.receiveMoneyDuped,
        receiveItemRejected = syncState.receiveItemRejected,
        receiveMoneyRejected = syncState.receiveMoneyRejected,
    }
end

--- Return active peers (seen within PEER_STALE_SECONDS, or online per guild roster).
-- Peers whose HELLO is stale but who are still online according to the guild roster
-- are included with rosterOnly=true so the UI can display them without sync attempting
-- to contact them (guild addon messages don't reliably cross instance boundaries).
-- @return table Map of name → { version, txCount, lastScanTime, lastSeen, rosterOnly? }
function GBL:GetSyncPeers()
    local now = GetServerTime()
    local active = {}
    for name, info in pairs(syncState.peers) do
        if now - (info.lastSeen or 0) <= PEER_STALE_SECONDS then
            -- Cross-check guild roster to catch peers who went offline
            -- since their last message (e.g., disconnect during sync)
            if self:IsGuildMemberOnline(name) ~= false then
                active[name] = info
            end
        else
            -- Stale HELLO — check guild roster as fallback
            local online = self:IsGuildMemberOnline(name)
            if online then
                local copy = {}
                for k, v in pairs(info) do copy[k] = v end
                copy.rosterOnly = true
                active[name] = copy
            end
        end
    end
    return active
end

--- Return the highest version string among active peers (or nil).
-- @return string|nil Highest peer version
function GBL:GetHighestPeerVersion()
    local peers = self:GetSyncPeers()
    local highest = nil
    for _, info in pairs(peers) do
        local pv = info.version
        if pv and pv ~= "?" then
            if not highest or self:CompareSemver(pv, highest) > 0 then
                highest = pv
            end
        end
    end
    return highest
end

--- Return all peers seen this session, including stale ones (for diagnostics).
-- @return table Map of name → { version, txCount, lastScanTime, lastSeen }
function GBL:GetAllPeers()
    return syncState.peers
end

--- Return the sync-channel session log (compat alias for GBL:GetLog("sync")).
-- Kept permanently because ~40 spec sites read this; retire only if those
-- assertions are rewritten. Note: entry shape changed from
-- { timestamp, message } to { ts, level, channel, message }; the legacy
-- `timestamp` and `message` keys are added inline so downstream string-search
-- assertions on entry.message keep working unchanged.
-- @return table Array of entries, newest first
function GBL:GetAuditTrail()
    local snap = self:GetLog("sync")
    -- Expose `timestamp` alongside `ts` for legacy callers (e.g. UI/SyncStatus
    -- previously rendered entry.timestamp; tests assert on entry.message).
    -- Mutating in-place is safe because every entry has a stable shape.
    for i = 1, #snap do
        if snap[i].timestamp == nil then
            snap[i].timestamp = snap[i].ts
        end
    end
    return snap
end

--- Return total transaction count for the current guild.
-- @return number Combined item + money transaction count
function GBL:GetTxCount()
    local guildData = self:GetGuildData()
    if not guildData then return 0 end
    return #guildData.transactions + #guildData.moneyTransactions
end

--- Check if sync is enabled in profile settings.
-- @return boolean
function GBL:IsSyncEnabled()
    return self.db.profile.sync.enabled
end

--- Check if a sync transfer is currently in progress.
-- @return boolean
function GBL:IsSyncing()
    return syncState.sending or syncState.receiving
end

--- Reset session sync state. Exposed for testing.
function GBL:ResetSyncState()
    -- First, so a preparation cannot outlive the reset and then write its
    -- results into the state this call just cleared.
    self:_AbortSyncPrep("state reset")
    syncState.sending = false
    syncState.sendTarget = nil
    syncState.sendChunks = {}
    syncState.sendChunkIndex = 0
    -- Cancelled rather than nilled, which is the same defect the receive timer
    -- had three lines down: nilling our handle leaves a live ticker running
    -- with nothing able to stop it.
    if syncState.sendTimer then
        syncState.sendTimer:Cancel()
        syncState.sendTimer = nil
    end
    if syncState.sendHardTimer then
        syncState.sendHardTimer:Cancel()
        syncState.sendHardTimer = nil
    end
    syncState.sendRetryCount = 0
    syncState.sendStartTime = 0
    syncState.sendTotalRecords = 0
    syncState.sendRemainingBuckets = 0
    syncState.sendChunkSentAt = 0
    -- The fourth copy of the receive teardown, and it was a divergent one: it
    -- cleared five counters and left the six per-type and reject ones standing,
    -- which is the #237 shape at a site that fix did not reach. It also nilled
    -- the receive timer without cancelling it, so a live ticker outlived the
    -- reset with nothing holding its handle.
    self:_ClearReceiveSession()
    syncState.peers = {}
    syncState.auditTrail = {}    -- legacy field, unused; kept zero for any direct readers
    self:ClearLog("sync")        -- clear the real sync buffer in Logger.lua
    syncState.lastHelloTime = 0
    if syncState.helloHeartbeat then
        syncState.helloHeartbeat:Cancel()
        syncState.helloHeartbeat = nil
    end
    syncState.zonePaused = false
    syncState.zoneCooldownTimer = nil
    syncState.combatPaused = false
    if syncState.combatCooldownTimer then
        syncState.combatCooldownTimer:Cancel()
    end
    syncState.combatCooldownTimer = nil
    syncState.currentDelay = INTER_CHUNK_DELAY_NORMAL
    syncState.fpsFrame = nil
    syncState.lastFpsCheck = 0
    syncState.peerBusyUntil = {}
    syncState.helloAfterCombat = false
    syncState.capLastTranche = {}
    syncState.lastForcedHelloTime = 0
    syncState.lastHelloReplyHash = {}
    syncState.lastSupersetNudge = {}
    syncState.lastSmallerPull = {}
    syncState.incompatibleReplied = {}
    syncState.helloRepliesDuringSync = 0
    syncState.nacksReceivedDuringSync = 0
    syncState.lastLayoutRequestAt = 0
    syncState.lastChunkBytes = 0
    syncState.lastSendIssuedAt = 0
    syncState.sendChunkTransmittedAt = 0
    syncState.nacksForCurrentChunk = 0
    syncState.chunkOutcomes = {}
    ctlDeferTotal = 0
    ctlDrain.samples = {}
    ctlDrain.timersPending = 0
    ctlDrain.overlapTotal = 0
    ctlDrain.maxStall = 0
    ctlDrain.episodeStart = nil
    ctlDrain.episodeDefers = 0
    ctlDrain.overlapCount = 0
    ctlDrain.minAvail = nil
    ctlDrain.minAvailAt = nil
    ctlDrain.episodePaused = nil
    for k in pairs(recentWhisperTargets) do
        recentWhisperTargets[k] = nil
    end
end

--- Get CTL deferral total. Exposed for testing only.
-- @return number Total CTL deferrals since last sync start
function GBL:GetCtlDeferTotal()
    return ctlDeferTotal
end

--- Set lastChunkBytes directly. Exposed for testing only.
-- @param n number Compressed chunk size in bytes
function GBL._syncState_setLastChunkBytes(n)
    syncState.lastChunkBytes = n
end

--- Return the module-local syncState table. Exposed for testing only.
function GBL:GetSyncStateForTests()
    return syncState
end

--- Set receiveStartTime directly. Exposed for testing only.
-- @param ts number Timestamp to set
function GBL:SetReceiveStartTime(ts)
    syncState.receiveStartTime = ts
end

------------------------------------------------------------------------
-- Receive timeout scheduling (NACK backoff)
------------------------------------------------------------------------

--- Schedule (or reschedule) the receive timeout with NACK backoff.
-- Cancels any existing receive timer first. Uses progressive delays:
-- 20s → 30s → 45s (capped). After MAX_NACK_RETRIES, aborts the sync.
-- A receive we did not ask for closes at its first timeout instead (#309).
function GBL:ScheduleReceiveTimeout()
    if syncState.receiveTimer then
        syncState.receiveTimer:Cancel()
    end
    local timeout = nackBackoff(syncState.receiveNackCount)
    syncState.receiveTimer = C_Timer.NewTicker(timeout, function()
        if not syncState.receiving then return end

        -- Safety net: abort if receiving has been stuck for too long
        if syncState.receiveStartTime > 0
            and (GetServerTime() - syncState.receiveStartTime) > MAX_RECEIVE_DURATION then
            self:SyncError("Receive timeout: stuck for >"
                .. MAX_RECEIVE_DURATION .. "s, aborting")
            self:FinishReceiving(syncState.receiveSource)
            return
        end

        -- Check if sender went offline (abort early instead of wasting NACKs)
        local online = self:IsGuildMemberOnline(syncState.receiveSource)
        if online == false then
            self:SyncError("Sender " .. (syncState.receiveSource or "?")
                .. " offline, aborting receive")
            self:FinishReceiving(syncState.receiveSource)
            return
        end

        if syncState.receiveNackCount >= MAX_NACK_RETRIES then
            self:SyncError("Retry limit reached waiting on chunk "
                .. (syncState.receiveLastChunk + 1) .. " from "
                .. (syncState.receiveSource or "unknown") .. ", aborting")
            self:FinishReceiving(syncState.receiveSource)
        elseif not syncState.receiveRequested then
            -- We did not ask for this stream, so there is no request to
            -- repeat (#293's receive reaches here with no chunk counted), and
            -- a NACK reaches a sender that has stopped, which a sender older
            -- than #320 discards for the whole ladder. That includes a stream
            -- our request joined part-way (#321). No BUSY: a live sender's
            -- next chunk opens a fresh receive (#309).
            self:SyncInfo("Unrequested receive from %s went quiet after %d chunk(s), closing",
                tostring(syncState.receiveSource or "?"), syncState.receiveGot)
            self:FinishReceiving(syncState.receiveSource)
        elseif syncState.receiveGot == 0 then
            -- Nothing has arrived at all, so what went missing is the request,
            -- not a chunk. A NACK here would ask the peer to retransmit chunk 1
            -- of a send it never started, and since #320 HandleNack answers
            -- that with BUSY, which would end this receive and hold the peer
            -- off for BUSY_COOLDOWN over a request that merely went missing.
            -- Repeating the request is the signal that can actually be acted on,
            -- and since the manifest bounded it to a couple of fragments a
            -- resend is likely to survive the route that ate the first one.
            local target = syncState.receiveSource
            syncState.receiveNackCount = syncState.receiveNackCount + 1
            self:SyncInfo("No reply from %s, resending the request (attempt %d of %d)",
                tostring(target or "unknown"),
                syncState.receiveNackCount, MAX_NACK_RETRIES)
            if not self:SendSyncRequestTo(target, syncState.receiveSinceTimestamp or 0) then
                self:SyncError("Target offline, aborting sync request to "
                    .. tostring(target or "unknown"))
                self:FinishReceiving(target)
                return
            end
            self:ScheduleReceiveTimeout()
        else
            -- The chunk after the last one taken, by its number. A count of
            -- chunks taken named one too high after a copy and too low after
            -- a joined stream, and the sender jumps or rewinds to it (#290).
            self:SendNack(syncState.receiveSource, syncState.receiveLastChunk + 1)
            -- Reschedule with increased backoff
            self:ScheduleReceiveTimeout()
        end
    end, 1)
end

------------------------------------------------------------------------
-- NACK retry
------------------------------------------------------------------------

--- Send a NACK to request re-transmission of a specific chunk.
-- @param target string Peer to request from
-- @param chunkIndex number The chunk number to request
function GBL:SendNack(target, chunkIndex)
    syncState.receiveNackCount = syncState.receiveNackCount + 1
    local msg = self:Serialize({
        type = "NACK",
        chunk = chunkIndex,
        protocolVersion = PROTOCOL_VERSION,
        guild = self:GetGuildName(),
    })
    msg = compressMessage(msg)
    if not self:SendSyncWhisper(PREFIX, msg, target, "ALERT") then return end
    self:AddAuditEntry("Sent NACK for chunk " .. chunkIndex
        .. " to " .. target .. " (attempt " .. syncState.receiveNackCount
        .. "/" .. MAX_NACK_RETRIES .. ")")
end

--- Handle an incoming NACK — re-transmit the requested chunk.
-- A NACK for a send we are not making is answered with BUSY (#320), whoever
-- it comes from (#334). One past any chunk we sent is ignored (#290).
-- @param sender string Sender name
-- @param data table Deserialized NACK payload
function GBL:HandleNack(sender, data)
    if not syncState.sending or self:CanonicalPeerKey(sender)
            ~= self:CanonicalPeerKey(syncState.sendTarget) then
        -- We are idle, or serving or preparing for someone else, so this peer
        -- is NACKing a send of ours that has stopped. Silence left it on its
        -- whole NACK ladder, 140s; a BUSY ends its receive at the first NACK
        -- that lands (#320). The peer sending to us gets one too (#334): it
        -- reads the word as a refusal and keeps its send, and the builds
        -- that read it as ending both sessions are below the v0.43.0 floor.
        local what = "NACK from " .. tostring(sender) .. " for chunk "
            .. tostring(data and data.chunk or "?") .. ", not sending to them"
        local sent = sendBusy(self, sender, "not-sending")
        self:SyncInfo("%s%s", what, sent and " - sent BUSY" or "")
        return
    end

    local requestedChunk = data and data.chunk
    if not requestedChunk or requestedChunk < 1
        or requestedChunk > #syncState.sendChunks then
        return
    end

    -- A NACK for chunk K says the receiver holds chunk K-1, so one whose K-1
    -- was never sent cannot be true. A receiver before #290 named the chunk
    -- by a count that a copy put ahead, and following it jumped the send
    -- past chunks it never sent. Ignored, so the ACK ladder carries on with
    -- the chunk in flight, and read from the outcome table rather than
    -- sendChunkIndex, which the ladder's step-back and a second send chain
    -- both move (#296, #306). A NACK below the chunk owed is #296's.
    if requestedChunk > 1
        and not syncState.chunkOutcomes[requestedChunk - 1] then
        self:SyncInfo("NACK from %s for chunk %d, but chunk %d was never sent - ignored",
            tostring(sender), requestedChunk, requestedChunk - 1)
        return
    end

    -- Cancel any pending ACK timer (the NACK replaces it)
    if syncState.sendTimer then
        syncState.sendTimer:Cancel()
        syncState.sendTimer = nil
    end

    local ctlState = ""
    do
        local CTL = _G.ChatThrottleLib
        if CTL and CTL.avail then
            ctlState = ", CTL.avail=" .. string.format("%.0f", CTL.avail)
        end
    end
    syncState.nacksReceivedDuringSync = (syncState.nacksReceivedDuringSync or 0) + 1
    syncState.nacksForCurrentChunk = (syncState.nacksForCurrentChunk or 0) + 1
    self:AddAuditEntry("NACK from " .. sender .. " for chunk " .. requestedChunk
        .. " - re-transmitting" .. ctlState)

    -- v0.28.7: tag retry cause on the chunk we're re-requesting
    if syncState.chunkOutcomes and syncState.chunkOutcomes[requestedChunk] then
        table.insert(syncState.chunkOutcomes[requestedChunk].retryReasons, "nack")
    end
    -- A NACK past the chunk in flight says the receiver has that chunk, so
    -- the retries it ran up are spent and do not pass to the next (#295).
    local current = syncState.chunkOutcomes[syncState.sendChunkIndex]
    if requestedChunk > syncState.sendChunkIndex and current
        and current.outcome ~= "ok" then
        syncState.sendRetryCount = 0
    end
    -- Rewind to the requested chunk and re-send after a brief delay
    syncState.sendChunkIndex = requestedChunk - 1
    -- The receiver has asked past the chunk below the one it wants, so a
    -- loading screen's tag on that chunk no longer means resend it (#295).
    local below = syncState.chunkOutcomes[requestedChunk - 1]
    if below then
        below.nackedPast = true
    end
    C_Timer.After(0.5, function()
        self:SendNextChunk()
    end)
end

------------------------------------------------------------------------
-- BUSY response
------------------------------------------------------------------------

--- Handle an incoming BUSY from a peer we are receiving from or sending to.
-- Ends the receive from that peer at once rather than waiting out its timeout,
-- through FinishReceiving once a chunk has arrived (#320). Ends our send to it
-- too, unless the reason is a refusal of a request of ours
-- (BUSY_REFUSAL_WORDS, #323). Either way the peer is left alone for
-- BUSY_COOLDOWN. No timer retries: once it has passed, the next HELLO or the
-- end of a session with that peer asks again.
-- @param sender string Peer who is busy
-- @param data table Deserialized BUSY payload
function GBL:HandleBusy(sender, data)
    local cleanSender = self:CanonicalPeerKey(sender)
    -- Why they are busy decides whether waiting for them is worth anything, and
    -- until #97 the capture could not say. A peer from before the field logs
    -- "unknown", which is honest: a blank would read as a reason we failed to
    -- print rather than one that was never sent.
    local reason = (data and data.reason) or "unknown"
    self:AddAuditEntry("Received BUSY from " .. cleanSender
        .. " (reason: " .. tostring(reason) .. ")")
    local refusal = busyRefusesRequest(reason)

    -- End our send if the BUSY came from our send target: the partner
    -- entered combat or turned sync off. A refusal is not that. It answers a
    -- request we sent, and the peer may still be receiving our send, which is
    -- the route #323 found: a peer serving us and served by us, whose request
    -- crossed ours, refused at our decline and ended its send to us.
    -- sendTarget was canonicalised when the slot was claimed, so comparing the
    -- locals is the same test at a third of the work.
    if syncState.sending and cleanSender == syncState.sendTarget then
        -- The slot is claimed before the preparation starts, so this branch is
        -- reached mid-prep too, and there the send it would tear down does not
        -- exist yet. Abandoning the chain is the whole job: nothing is in
        -- flight to tag, no timers are armed, and saying "aborting send" would
        -- put a send in the capture that never happened. The refusal line
        -- names the preparation for the same reason.
        if refusal then
            self:AddAuditEntry(cleanSender .. " busy - refused our request, our "
                .. (syncState.prep and "serve preparation continues"
                    or "send to them continues"))
        elseif syncState.prep then
            self:_AbortSyncPrep("BUSY from " .. cleanSender)
            self:AddAuditEntry(cleanSender .. " busy - abandoned serve preparation")
        else
            -- v0.28.7: tag the chunk that was in flight when BUSY arrived.
            -- Most of a chunk cycle has none, so the session's own verdict
            -- goes to FinishSending rather than being read back out of the tag.
            self:_TagInFlightChunk("busyAbort")

            -- The abort is named before the block that explains it, the way
            -- OnCombatStart orders "Combat started - aborting sync" ahead of
            -- its own, so a capture reads the numbers as the consequence of
            -- the abort rather than as an ordinary finish.
            self:AddAuditEntry(cleanSender .. " busy - aborting send")

            -- FinishSending is the teardown, not a hand-copied subset of it
            -- (#202); the history is in .claude/rules/sync.md. Three things must not move.
            -- The abort line goes out first, as above. The cause is passed in
            -- rather than inferred from the tag, for the reason above it. And
            -- the mid-prep arm stays on the other side of this call, because
            -- FinishSending reports on a send and a preparation has not made
            -- one.
            self:FinishSending("busy")
        end
    end

    -- Leave them alone for a while, regardless of whether we cleared state.
    -- Nothing schedules a retry: they will advertise again, and we answer
    -- once the cooldown has passed.
    syncState.peerBusyUntil[cleanSender] = GetServerTime() + BUSY_COOLDOWN

    -- End the receive if we're waiting for this peer (even with partial data).
    -- Already-stored records are safe; next sync uses bucket hashes to avoid re-sending.
    -- A refusal ends this too: the receive is the request it refused. Last,
    -- because FinishReceiving walks the history and can raise on a corrupt
    -- record, and the send teardown and the cooldown above must not wait on it.
    if syncState.receiving
        and cleanSender == self:CanonicalPeerKey(syncState.receiveSource) then
        if syncState.receiveGot > 0 then
            -- A session that took chunks ends the way the NACK ladder's abort
            -- ends it, which a not-sending BUSY now replaces at the first
            -- NACK (#320): the checkpoint, the event-count trim, the report
            -- and the post-sync HELLO. Named first, as OnCombatStart names
            -- its abort.
            self:AddAuditEntry(cleanSender .. " busy - ending receive after "
                .. syncState.receiveGot .. " chunk(s)")
            self:FinishReceiving(syncState.receiveSource)
        else
            -- Nothing arrived, so the BUSY refused the request itself and
            -- there is no session to report.
            self:_ClearReceiveSession()
            self:AddAuditEntry(cleanSender .. " busy - cleared receive state, will retry later")
        end
    end
end

------------------------------------------------------------------------
-- Combat protection
------------------------------------------------------------------------

--- Abort sync immediately when combat starts.
-- Sets combatPaused, aborts the in-progress sync, then BUSYs each partner.
-- No-op if not actively sending or receiving.
-- Called by PLAYER_REGEN_DISABLED event.
function GBL:OnCombatStart()
    if not syncState.sending and not syncState.receiving then return end

    syncState.combatPaused = true

    -- Cancel any pending combat cooldown from a prior rapid combat cycle
    if syncState.combatCooldownTimer then
        syncState.combatCooldownTimer:Cancel()
        syncState.combatCooldownTimer = nil
    end

    self:AddAuditEntry("Combat started - aborting sync")

    -- Capture partner names BEFORE calling Finish (which clears them)
    local sendTarget = syncState.sendTarget
    local receiveSource = syncState.receiveSource

    -- Cancel all sync timers to prevent false timeouts during combat
    if syncState.sendTimer then
        syncState.sendTimer:Cancel()
        syncState.sendTimer = nil
    end
    if syncState.sendHardTimer then
        syncState.sendHardTimer:Cancel()
        syncState.sendHardTimer = nil
    end
    if syncState.receiveTimer then
        syncState.receiveTimer:Cancel()
        syncState.receiveTimer = nil
    end

    -- v0.28.7: tag the in-flight chunk as combatAbort before FinishSending runs
    self:_TagInFlightChunk("combatAbort")
    -- Abort active sync. The preparation is checked first because it implies
    -- sending: the slot is claimed before the chain starts, so testing
    -- `sending` first would make this arm unreachable and every existing
    -- live-send test would still pass. FinishSending is deliberately skipped
    -- for a preparation, because it reports on a send: running it here writes
    -- a full "Send complete 0/0 chunks" statistics block into the capture for
    -- a session that never put a byte on the wire.
    if syncState.prep then
        self:_AbortSyncPrep("combat")
    elseif syncState.sending then
        self:FinishSending("combat")
    end
    if syncState.receiving then
        self:FinishReceiving(receiveSource or "?")
    end

    -- Last, once both sessions are down, so the partners abort too. Through
    -- the helper, so at NORMAL behind anything still queued to them (#291).
    self:_SendBusyToPartners("combat", sendTarget, receiveSource)
end

--- Resume sync after combat ends.
--
-- There is no queue of deferred peers to drain any more, so resuming means
-- re-advertising: a forced HELLO tells the guild what we hold, behind peers
-- request from us, and peers ahead of us reply (or nudge, when the hash gate
-- suppressed the reply), which drives our own pull. Both directions come
-- back without anyone having remembered a partner.
--
-- Gated on helloAfterCombat so only a client that actually deferred
-- something broadcasts. Twenty raid members leaving combat together would
-- otherwise send twenty broadcasts, and FORCED_HELLO_COOLDOWN alone would
-- not stop that: the throttle is per client, not guild-wide.
--
-- Called by PLAYER_REGEN_ENABLED event.
function GBL:OnCombatEnd()
    if syncState.combatPaused then
        -- Cancel any prior cooldown timer (rapid combat in/out)
        if syncState.combatCooldownTimer then
            syncState.combatCooldownTimer:Cancel()
        end
        syncState.combatCooldownTimer = C_Timer.NewTicker(COMBAT_COOLDOWN, function()
            syncState.combatPaused = false
            syncState.combatCooldownTimer = nil
            self:AddAuditEntry("Combat cooldown complete - sync resumed")
            -- Combat aborted a live session, so our peers were left mid-
            -- exchange. Re-advertise whatever we ended up holding.
            syncState.helloAfterCombat = false
            if not isSyncPaused() and self.db.profile.sync.enabled then
                self:BroadcastHello(true)
            end
        end, 1)
        return
    end

    if syncState.helloAfterCombat then
        syncState.helloAfterCombat = false
        C_Timer.After(2, function()
            if isSyncPaused() then return end
            if not self.db.profile.sync.enabled then return end
            self:BroadcastHello(true)
            self:AddAuditEntry("Combat ended - re-advertising to resume pairing")
        end)
    end
end

------------------------------------------------------------------------
-- Zone change protection
------------------------------------------------------------------------

--- Pause sync when a loading screen begins.
-- Cancels all active timers to prevent false timeouts during loading.
function GBL:OnLoadingScreenStart()
    if not syncState.sending and not syncState.receiving then return end
    syncState.zonePaused = true
    self:AddAuditEntry("Loading screen detected - sync paused")

    -- Pausing is worth it for a live send, where the cooldown resumes the same
    -- session and a 20s loading screen does not cost a minutes-long backfill.
    -- A preparation has nothing prepared to come back to, so it is abandoned
    -- instead, and the requester's own resend recovers the sub-second of work.
    -- (The resume used to reach SendNextChunk against the empty chunk list the
    -- accept installed and report a completed send of zero chunks; since #273
    -- SendNextChunk returns while a preparation is live.)
    if syncState.prep then
        self:_AbortSyncPrep("loading screen")
    end

    -- Tag the in-flight chunk: its ACK timer is cancelled below, so its fate
    -- is unknown. The tag is control state as well as a histogram word: it is
    -- what makes SendNextChunk put the chunk back on the wire after the
    -- cooldown, unless its ACK lands first or a NACK asks past it (#295). It
    -- stays a zone abort only when the chunk is never resent.
    self:_TagInFlightChunk("zoneAbort")

    -- Cancel pending cooldown from a prior zone change (double zone change)
    if syncState.zoneCooldownTimer then
        syncState.zoneCooldownTimer:Cancel()
        syncState.zoneCooldownTimer = nil
    end

    -- Cancel active timers to prevent false timeouts during loading. A send
    -- completing during the pause arms no new ACK timer either (#284).
    if syncState.sendTimer then
        syncState.sendTimer:Cancel()
        syncState.sendTimer = nil
    end
    if syncState.sendHardTimer then
        syncState.sendHardTimer:Cancel()
        syncState.sendHardTimer = nil
    end
    if syncState.receiveTimer then
        syncState.receiveTimer:Cancel()
        syncState.receiveTimer = nil
    end
    -- An ACK landing in the pause for a chunk already on the wire would be
    -- timed across the loading screen, which is not a wire-to-ACK time. A
    -- completion inside the pause stamps the anchor again (#284).
    syncState.sendChunkTransmittedAt = 0
end

--- Resume sync after loading screen ends, with a brief cooldown.
function GBL:OnLoadingScreenEnd()
    if not syncState.zonePaused then return end

    -- Cancel any pending cooldown timer (safety)
    if syncState.zoneCooldownTimer then
        syncState.zoneCooldownTimer:Cancel()
    end

    syncState.zoneCooldownTimer = C_Timer.NewTicker(ZONE_COOLDOWN, function()
        syncState.zonePaused = false
        syncState.zoneCooldownTimer = nil

        -- Don't resume if still in combat (zone change during combat scenario)
        if syncState.combatPaused then
            self:AddAuditEntry("Zone cooldown complete but still in combat - deferring")
            return
        end

        self:AddAuditEntry("Zone cooldown complete - sync resumed")

        -- Resume sending if we were the sender. SendNextChunk resends the
        -- chunk the pause left unanswered before moving on (#295).
        if syncState.sending then
            self:SendNextChunk()
        end

        -- Restart receive timeout if we were receiving (uses backoff)
        if syncState.receiving then
            self:ScheduleReceiveTimeout()
        end
    end, 1)
end

------------------------------------------------------------------------
-- FPS-adaptive throttling
------------------------------------------------------------------------

--- Return the current adaptive inter-chunk delay.
-- @return number Delay in seconds
function GBL:GetSyncDelay()
    return syncState.currentDelay or INTER_CHUNK_DELAY_NORMAL
end

--- Start monitoring FPS to adapt sync speed.
-- Creates an OnUpdate frame that samples FPS periodically.
function GBL:StartFpsMonitor()
    if syncState.fpsFrame then return end

    syncState.fpsFrame = CreateFrame("Frame")
    syncState.lastFpsCheck = GetTime()
    syncState.currentDelay = INTER_CHUNK_DELAY_NORMAL

    local self_ref = self
    syncState.fpsFrame:SetScript("OnUpdate", function(_, _elapsed)
        local now = GetTime()
        if now - syncState.lastFpsCheck < FPS_SAMPLE_INTERVAL then return end
        syncState.lastFpsCheck = now

        local fps = GetFramerate()
        if fps < FPS_THRESHOLD_LOW and syncState.currentDelay < INTER_CHUNK_DELAY_SLOW then
            syncState.currentDelay = INTER_CHUNK_DELAY_SLOW
            self_ref:AddAuditEntry("FPS low (" .. math.floor(fps)
                .. ") - sync delay increased to " .. INTER_CHUNK_DELAY_SLOW .. "s")
        elseif fps > FPS_THRESHOLD_RECOVER and syncState.currentDelay > INTER_CHUNK_DELAY_NORMAL then
            syncState.currentDelay = INTER_CHUNK_DELAY_NORMAL
            self_ref:AddAuditEntry("FPS recovered (" .. math.floor(fps)
                .. ") - sync delay restored to " .. INTER_CHUNK_DELAY_NORMAL .. "s")
        end
    end)
end

--- Stop FPS monitoring and reset delay to normal.
function GBL:StopFpsMonitor()
    if syncState.fpsFrame then
        syncState.fpsFrame:SetScript("OnUpdate", nil)
        syncState.fpsFrame:Hide()
        syncState.fpsFrame = nil
    end
    syncState.currentDelay = INTER_CHUNK_DELAY_NORMAL
end

------------------------------------------------------------------------
-- ChatThrottleLib awareness
------------------------------------------------------------------------

--- Check if enough bandwidth is available for sending a sync chunk.
-- Reads ChatThrottleLib.avail (a local table field — zero network cost).
-- @return boolean true if bandwidth is available or CTL is absent
function GBL:HasSyncBandwidth()
    local CTL = _G.ChatThrottleLib
    if not CTL then return true end
    if not CTL.avail then return true end
    -- Require enough headroom for a full chunk, not just a fixed minimum.
    -- This prevents burst-queuing multiple chunks when CTL is high.
    local threshold = math.max(CTL_BANDWIDTH_MIN, syncState.lastChunkBytes or 0)
    if CTL.avail < threshold then
        return false
    end
    return true
end
