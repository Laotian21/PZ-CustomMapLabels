-- CustomMapLabels P1a.1 -- Vector Label Pack Manager
-- Two-phase ownership-preserving candidate snapshots, strict source-bound authorization,
-- fail-safe state persistence, unified ModIndex matching, upfront symbol/file/byte budgets,
-- and defensive copies on public API responses.
-- Pure ASCII source code.

local Json = require("CML_Json")
local Schema = require("CML_PackSchema")
local Storage = require("CML_Storage")
local ModIndex = require("CML_ModIndex")

CustomMapLabels = CustomMapLabels or {}
local CML = CustomMapLabels

local PackManager = {}

local fileEntriesByName = {} -- filename -> { pack, source = "file", sourceId = filename, rawText = normalized }
local apiEntriesById = {}    -- packId -> { pack, source = "api", sourceId = tag }
local mergedById = {}        -- packId -> entry
local orderedPackIds = {}    -- sorted list of packId
local states = {}            -- packId -> { enabled, source, sourceId, regions = { [regId]=bool } }
local statesLoadStatus = "unloaded" -- "unloaded" | "ok" | "missing" | "corrupted" | "io_error"
local stateDiagnostics = {}
local runtimeDiagnostics = {}
local stateRevision = 1      -- Monotonic counter incremented on any pack/state change for UI caching (I4)
local lastSuccessfulScanSeq = 0 -- Monotonic counter incremented ONLY when reload() finishes a real directory scan (I3)

local function bumpRevision()
    stateRevision = stateRevision + 1
end

function PackManager.getStateRevision()
    return stateRevision
end

local function notifyDirty()
    if CML.markDirty then
        CML.markDirty(false)
    end
end

local function deepCopy(val)
    if type(val) ~= "table" then
        return val
    end
    local out = {}
    for k, v in pairs(val) do
        out[k] = deepCopy(v)
    end
    return out
end

local function addDiagnostic(bucket, level, code, source, packId, message)
    table.insert(bucket, {
        level = level,
        code = code,
        source = source or "",
        packId = packId or "",
        message = message or "",
    })
end

local function ensureStatesLoaded(allowRetry)
    if statesLoadStatus == "ok" or statesLoadStatus == "missing" then
        return
    end
    if statesLoadStatus == "corrupted" and not allowRetry then
        return
    end
    if statesLoadStatus == "io_error" and not allowRetry then
        return
    end

    local loaded, err, kind = Storage.loadStates()
    kind = kind or (err and "corrupted" or "ok")

    if kind == "ok" or kind == "missing" then
        states = loaded or {}
        statesLoadStatus = kind
        stateDiagnostics = {}
    elseif kind == "io_error" then
        -- Do NOT overwrite memory with permanent loaded=true; allow retry on next reload()
        statesLoadStatus = "io_error"
        stateDiagnostics = {}
        addDiagnostic(stateDiagnostics, "error", "STATES_IO_ERROR", "pack_states.json", "", err or "I/O error reading states")
    else
        states = {}
        statesLoadStatus = "corrupted"
        stateDiagnostics = {}
        addDiagnostic(stateDiagnostics, "warning", "STATES_LOAD_ERROR", "pack_states.json", "", err or "corrupted states file")
    end
end

local function currentTotalSymbols(excludeApiPackId)
    local total = 0
    for pid, entry in pairs(apiEntriesById) do
        if pid ~= excludeApiPackId then
            total = total + entry.pack.symbolCount
        end
    end
    for _, entry in pairs(fileEntriesByName) do
        total = total + entry.pack.symbolCount
    end
    return total
end

local function rebuildMergedIndex()
    mergedById = {}
    orderedPackIds = {}

    for pid, entry in pairs(apiEntriesById) do
        mergedById[pid] = entry
        table.insert(orderedPackIds, pid)
    end

    for _, entry in pairs(fileEntriesByName) do
        local pid = entry.pack.packId
        if not mergedById[pid] then
            mergedById[pid] = entry
            table.insert(orderedPackIds, pid)
        end
    end

    table.sort(orderedPackIds)
end

local function cloneStates(src)
    local out = {}
    for pid, entry in pairs(src) do
        local regs = {}
        if type(entry.regions) == "table" then
            for rid, flag in pairs(entry.regions) do
                regs[rid] = flag
            end
        end
        out[pid] = {
            enabled = entry.enabled == true,
            source = entry.source,
            sourceId = entry.sourceId,
            regions = regs,
        }
    end
    return out
end

-- Strict source-bound authorization (I1):
-- BOTH source and sourceId MUST be present and match exactly.
-- Legacy state entries missing source/sourceId never match and migrate safely to default-off.
local function stateMatchesEntrySource(st, entry)
    if not st or not entry then
        return false
    end
    if type(st.source) ~= "string" or st.source == "" or st.source ~= entry.source then
        return false
    end
    if type(st.sourceId) ~= "string" or st.sourceId == "" or st.sourceId ~= entry.sourceId then
        return false
    end
    return true
end

function PackManager.reset()
    fileEntriesByName = {}
    apiEntriesById = {}
    mergedById = {}
    orderedPackIds = {}
    states = {}
    statesLoadStatus = "unloaded"
    stateDiagnostics = {}
    runtimeDiagnostics = {}
    lastSuccessfulScanSeq = 0
    bumpRevision()
end

function PackManager.getStatesLoadStatus()
    ensureStatesLoaded(false)
    return statesLoadStatus
end

function PackManager.hasCorruptedStates()
    ensureStatesLoaded(false)
    return statesLoadStatus == "corrupted"
end

function PackManager.getDiagnostics()
    ensureStatesLoaded()
    local copy = {}
    for i = 1, #stateDiagnostics do
        copy[#copy + 1] = deepCopy(stateDiagnostics[i])
    end
    for i = 1, #runtimeDiagnostics do
        copy[#copy + 1] = deepCopy(runtimeDiagnostics[i])
    end
    return copy
end

function PackManager.clearDiagnostics()
    stateDiagnostics = {}
    runtimeDiagnostics = {}
end

function PackManager.registerPack(rawPack, sourceTag)
    ensureStatesLoaded()
    local src = (type(sourceTag) == "string" and sourceTag ~= "") and sourceTag or "api"

    local normalized, err = Schema.validatePack(rawPack)
    if not normalized then
        addDiagnostic(runtimeDiagnostics, "error", "SCHEMA_INVALID", src, "", err)
        return false, err
    end

    local pid = normalized.packId

    -- Reject cross-source conflict with an already loaded file pack
    for fname, fEntry in pairs(fileEntriesByName) do
        if fEntry.pack.packId == pid then
            local msg = "packId '" .. pid .. "' already owned by file '" .. fname .. "'"
            addDiagnostic(runtimeDiagnostics, "error", "PACK_ID_CONFLICT", src, pid, msg)
            return false, msg
        end
    end

    -- Reject duplicate API registration from a different source tag
    local existingApi = apiEntriesById[pid]
    if existingApi and existingApi.sourceId ~= src then
        local msg = "packId '" .. pid .. "' already registered by '" .. existingApi.sourceId .. "'"
        addDiagnostic(runtimeDiagnostics, "error", "PACK_ID_CONFLICT", src, pid, msg)
        return false, msg
    end

    -- Enforce global symbol budget UPFRONT before accepting registration
    local projected = currentTotalSymbols(pid) + normalized.symbolCount
    if projected > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
        local msg = "total symbol budget exceeded (" .. tostring(projected) .. " > " .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")"
        addDiagnostic(runtimeDiagnostics, "error", "TOTAL_BUDGET_EXCEEDED", src, pid, msg)
        return false, msg
    end

    apiEntriesById[pid] = {
        pack = normalized,
        source = "api",
        sourceId = src,
    }

    rebuildMergedIndex()
    bumpRevision()
    notifyDirty()
    return true, nil
end

function PackManager.unregisterApiPack(packId)
    if type(packId) ~= "string" or not apiEntriesById[packId] then
        return false
    end
    apiEntriesById[packId] = nil
    rebuildMergedIndex()
    bumpRevision()
    notifyDirty()
    return true
end

-- Two-phase ownership-preserving candidate snapshot reload:
--   Phase 1: Scan + read (with file-count and total-input budgets) + parse + validate all candidates.
--   Phase 2a: Reserve API-owned packIds and symbol budget.
--   Phase 2b: Preserve existing file owners that are still present (same packId update, or fallback to last-good on error).
--   Phase 2c: Admit non-conflicting newcomers within total symbol budget; quarantine colliding newcomers (no alphabetical hijack!).
function PackManager.reload()
    runtimeDiagnostics = {}
    -- Retry reading pack_states.json if a previous load hit a transient I/O error (I2)
    ensureStatesLoaded(true)

    local filenames, listErr = Storage.listPacks()
    if not filenames then
        addDiagnostic(runtimeDiagnostics, "error", "SCAN_FAILED", "storage", "", listErr or "directory scan failed")
        rebuildMergedIndex()
        return false, listErr
    end

    local nextScanSeq = lastSuccessfulScanSeq + 1
    local hadError = false
    local presentSet = {}
    local filesToProcess = filenames
    if #filenames > Schema.LIMITS.MAX_PACK_FILES then
        hadError = true
        addDiagnostic(
            runtimeDiagnostics,
            "error",
            "FILE_COUNT_LIMIT_EXCEEDED",
            "storage",
            "",
            "pack file count exceeds limit (" .. tostring(#filenames) .. " > " .. tostring(Schema.LIMITS.MAX_PACK_FILES) .. ")"
        )
        -- Still keep existing known files prioritized inside the bounded scan window
        local prioritized = {}
        local seen = {}
        for _, fname in ipairs(filenames) do
            if fileEntriesByName[fname] and #prioritized < Schema.LIMITS.MAX_PACK_FILES then
                prioritized[#prioritized + 1] = fname
                seen[fname] = true
            end
        end
        for _, fname in ipairs(filenames) do
            if not seen[fname] and #prioritized < Schema.LIMITS.MAX_PACK_FILES then
                prioritized[#prioritized + 1] = fname
                seen[fname] = true
            end
        end
        filesToProcess = prioritized
    end

    for _, fname in ipairs(filesToProcess) do
        presentSet[fname] = true
    end

    -- Phase 1: Parse & validate all present files (with cumulative input budget)
    local parsedByName = {}
    local totalInputChars = 0

    for _, fname in ipairs(filesToProcess) do
        local rawText, readErr = Storage.readPack(fname)
        if not rawText then
            parsedByName[fname] = { ok = false, code = "READ_FAILED", reason = readErr }
        elseif totalInputChars + #rawText > Schema.LIMITS.MAX_TOTAL_INPUT_CHARS then
            parsedByName[fname] = {
                ok = false,
                code = "TOTAL_INPUT_BUDGET_EXCEEDED",
                reason = "cumulative pack input exceeds limit (" .. tostring(Schema.LIMITS.MAX_TOTAL_INPUT_CHARS) .. " chars)",
            }
        else
            totalInputChars = totalInputChars + #rawText
            local decoded, decErr = Json.decode(rawText, {
                maxDepth = Schema.LIMITS.MAX_JSON_DEPTH,
                maxLength = Schema.LIMITS.MAX_FILE_CHARS,
            })
            if not decoded then
                parsedByName[fname] = { ok = false, code = "JSON_INVALID", reason = decErr }
            else
                local normalized, valErr = Schema.validatePack(decoded)
                if not normalized then
                    parsedByName[fname] = { ok = false, code = "SCHEMA_INVALID", reason = valErr }
                else
                    parsedByName[fname] = {
                        ok = true,
                        pack = normalized,
                        rawText = Storage.normalizeNewlines(rawText),
                    }
                end
            end
        end
    end

    -- Phase 2a: Reserve API-owned packIds and symbol budget
    local candidateFiles = {}
    local claimedOwners = {} -- packId -> sourceId
    local usedSymbols = 0

    for pid, aEntry in pairs(apiEntriesById) do
        claimedOwners[pid] = aEntry.sourceId
        usedSymbols = usedSymbols + aEntry.pack.symbolCount
    end

    -- Phase 2b: Pre-reserve symbol budget for ALL still-present existing file owners first (I3),
    -- so an oversized update to one existing file can NEVER evict a valid sibling existing pack!
    local existingNames = {}
    for fname, _ in pairs(fileEntriesByName) do
        if presentSet[fname] then
            existingNames[#existingNames + 1] = fname
        end
    end
    table.sort(existingNames)

    local reservedExistingBudget = {} -- fname -> pre-reserved symbol count
    for _, fname in ipairs(existingNames) do
        local prev = fileEntriesByName[fname]
        local prevPid = prev.pack.packId
        if not claimedOwners[prevPid] then
            reservedExistingBudget[fname] = prev.pack.symbolCount
            usedSymbols = usedSymbols + prev.pack.symbolCount
        end
    end

    local deferredNewcomers = {} -- filenames that are new OR switched to a different packId

    for _, fname in ipairs(existingNames) do
        local prev = fileEntriesByName[fname]
        local prevPid = prev.pack.packId
        local reserved = reservedExistingBudget[fname] or 0
        local res = parsedByName[fname]

        if res and res.ok then
            local newPid = res.pack.packId
            if newPid == prevPid then
                if claimedOwners[prevPid] then
                    hadError = true
                    usedSymbols = usedSymbols - reserved
                    addDiagnostic(
                        runtimeDiagnostics,
                        "error",
                        "PACK_ID_CONFLICT",
                        fname,
                        prevPid,
                        "packId '" .. prevPid .. "' conflicts with '" .. tostring(claimedOwners[prevPid]) .. "'"
                    )
                else
                    local delta = res.pack.symbolCount - reserved
                    if usedSymbols + delta > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                        -- Oversized update rejected: keep prev within its already-reserved budget!
                        hadError = true
                        addDiagnostic(
                            runtimeDiagnostics,
                            "error",
                            "TOTAL_BUDGET_EXCEEDED",
                            fname,
                            prevPid,
                            "updated pack exceeds total symbol budget; preserving last-good snapshot"
                        )
                        claimedOwners[prevPid] = fname
                        candidateFiles[fname] = prev
                    else
                        claimedOwners[prevPid] = fname
                        candidateFiles[fname] = {
                            pack = res.pack,
                            source = "file",
                            sourceId = fname,
                            rawText = res.rawText,
                            loadedScanSeq = nextScanSeq,
                        }
                        usedSymbols = usedSymbols + delta
                    end
                end
            else
                -- Existing file changed packId: release its old reservation and evaluate in newcomer phase
                usedSymbols = usedSymbols - reserved
                deferredNewcomers[#deferredNewcomers + 1] = fname
            end
        else
            -- Parse/validation failed for existing file: keep last-good snapshot within reserved budget!
            hadError = true
            addDiagnostic(
                runtimeDiagnostics,
                "error",
                (res and res.code) or "LOAD_FAILED",
                fname,
                prevPid,
                (res and res.reason) or "failed to reload pack file"
            )
            if not claimedOwners[prevPid] then
                claimedOwners[prevPid] = fname
                candidateFiles[fname] = prev
            else
                usedSymbols = usedSymbols - reserved
            end
        end
    end

    -- Collect brand-new filenames into deferredNewcomers
    for _, fname in ipairs(filesToProcess) do
        if not fileEntriesByName[fname] then
            deferredNewcomers[#deferredNewcomers + 1] = fname
        end
    end
    table.sort(deferredNewcomers)

    -- Phase 2c: Count unclaimed newcomer collisions first (quarantine ALL colliding newcomers!)
    local newcomerPidCounts = {}
    for _, fname in ipairs(deferredNewcomers) do
        local res = parsedByName[fname]
        if res and res.ok then
            local pid = res.pack.packId
            if not claimedOwners[pid] then
                newcomerPidCounts[pid] = (newcomerPidCounts[pid] or 0) + 1
            end
        end
    end

    for _, fname in ipairs(deferredNewcomers) do
        local res = parsedByName[fname]
        if not res or not res.ok then
            hadError = true
            addDiagnostic(
                runtimeDiagnostics,
                "error",
                (res and res.code) or "LOAD_FAILED",
                fname,
                "",
                (res and res.reason) or "failed to load pack file"
            )
        else
            local pid = res.pack.packId
            if claimedOwners[pid] then
                hadError = true
                addDiagnostic(
                    runtimeDiagnostics,
                    "error",
                    "PACK_ID_CONFLICT",
                    fname,
                    pid,
                    "packId '" .. pid .. "' already owned by '" .. tostring(claimedOwners[pid]) .. "' (hijack rejected)"
                )
            elseif (newcomerPidCounts[pid] or 0) > 1 then
                hadError = true
                addDiagnostic(
                    runtimeDiagnostics,
                    "error",
                    "PACK_ID_CONFLICT",
                    fname,
                    pid,
                    "ambiguous duplicate packId '" .. pid .. "' across multiple new files (all quarantined)"
                )
            elseif usedSymbols + res.pack.symbolCount > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                hadError = true
                addDiagnostic(
                    runtimeDiagnostics,
                    "error",
                    "TOTAL_BUDGET_EXCEEDED",
                    fname,
                    pid,
                    "total symbol budget exceeded (" .. tostring(usedSymbols + res.pack.symbolCount) .. " > " .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")"
                )
            else
                claimedOwners[pid] = fname
                candidateFiles[fname] = {
                    pack = res.pack,
                    source = "file",
                    sourceId = fname,
                    rawText = res.rawText,
                    loadedScanSeq = nextScanSeq,
                }
                usedSymbols = usedSymbols + res.pack.symbolCount
            end
        end
    end

    -- Atomic commit
    fileEntriesByName = candidateFiles
    lastSuccessfulScanSeq = nextScanSeq
    rebuildMergedIndex()
    bumpRevision()
    notifyDirty()
    return not hadError, hadError and "one or more pack files failed validation or conflicted" or nil
end

function PackManager.getPacks()
    ensureStatesLoaded()
    local list = {}
    for i = 1, #orderedPackIds do
        local pid = orderedPackIds[i]
        local entry = mergedById[pid]
        if entry then
            list[#list + 1] = {
                packId = pid,
                source = entry.source,
                sourceId = entry.sourceId,
                enabled = PackManager.isPackEnabled(pid),
                pack = deepCopy(entry.pack),
                rawText = entry.rawText,
            }
        end
    end
    return list
end

function PackManager.getPack(packId)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return nil
    end
    return deepCopy(entry.pack), entry.source, entry.sourceId
end

function PackManager.isPackEnabled(packId)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return false
    end
    local st = states[packId]
    if st ~= nil and stateMatchesEntrySource(st, entry) and type(st.enabled) == "boolean" then
        return st.enabled
    end
    -- External file packs MUST default to disabled on first import or source change
    if entry.source == "file" then
        return false
    end
    return entry.pack.defaultEnabled == true
end

function PackManager.isRegionEnabled(packId, regionId)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    if not entry then
        return false
    end
    local reg = entry.pack.regionsById[regionId]
    if not reg then
        return false
    end
    local st = states[packId]
    if st ~= nil and stateMatchesEntrySource(st, entry)
        and type(st.regions) == "table" and type(st.regions[regionId]) == "boolean"
    then
        return st.regions[regionId]
    end
    if entry.source == "file" then
        return false
    end
    return reg.defaultEnabled == true
end

local function guardStateWriteAllowed(opts)
    ensureStatesLoaded(true)
    if statesLoadStatus == "io_error" then
        return false, "refusing to overwrite pack_states.json while previous state load failed (io_error)"
    end
    if statesLoadStatus == "corrupted" and not (opts and opts.forceOverwrite == true) then
        return false, "refusing to silently overwrite corrupted pack_states.json (pass forceOverwrite=true to reset)"
    end
    return true, nil
end

function PackManager.setPackEnabled(packId, enabled, opts)
    local canWrite, guardErr = guardStateWriteAllowed(opts)
    if not canWrite then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_WRITE_BLOCKED", "pack_states.json", tostring(packId), guardErr)
        return false, guardErr
    end

    local entry = mergedById[packId]
    if type(packId) ~= "string" or not entry then
        return false, "unknown packId: " .. tostring(packId)
    end

    local candidate = cloneStates(states)
    local flag = enabled == true
    local existing = candidate[packId]
    local prevRegions = (existing and stateMatchesEntrySource(existing, entry) and existing.regions) or {}
    candidate[packId] = {
        enabled = flag,
        source = entry.source,
        sourceId = entry.sourceId,
        regions = prevRegions,
    }

    local ok, err = Storage.saveStates(candidate)
    if not ok then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_SAVE_ERROR", "pack_states.json", packId, err)
        return false, err
    end

    states = candidate
    statesLoadStatus = "ok"
    stateDiagnostics = {}
    bumpRevision()
    notifyDirty()
    return true, nil
end

function PackManager.setRegionEnabled(packId, regionId, enabled, opts)
    local canWrite, guardErr = guardStateWriteAllowed(opts)
    if not canWrite then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_WRITE_BLOCKED", "pack_states.json", tostring(packId), guardErr)
        return false, guardErr
    end

    local entry = mergedById[packId]
    if not entry then
        return false, "unknown packId: " .. tostring(packId)
    end
    if not entry.pack.regionsById[regionId] then
        return false, "unknown regionId '" .. tostring(regionId) .. "' in pack '" .. packId .. "'"
    end

    local candidate = cloneStates(states)
    local flag = enabled == true
    local existing = candidate[packId]
    local keepExisting = existing ~= nil and stateMatchesEntrySource(existing, entry)
    local currentPackEnabled = keepExisting and (existing.enabled == true) or PackManager.isPackEnabled(packId)
    local regs = (keepExisting and existing.regions) or {}
    regs[regionId] = flag
    candidate[packId] = {
        enabled = currentPackEnabled,
        source = entry.source,
        sourceId = entry.sourceId,
        regions = regs,
    }

    local ok, err = Storage.saveStates(candidate)
    if not ok then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_SAVE_ERROR", "pack_states.json", packId, err)
        return false, err
    end

    states = candidate
    statesLoadStatus = "ok"
    stateDiagnostics = {}
    bumpRevision()
    notifyDirty()
    return true, nil
end

-- Atomic combined state update (I2): updates BOTH pack and region in a single candidate snapshot
-- and a single Storage.saveStates() write so a failure never leaves half-committed state!
function PackManager.setPackAndRegionEnabled(packId, packEnabled, regionId, regionEnabled, opts)
    local canWrite, guardErr = guardStateWriteAllowed(opts)
    if not canWrite then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_WRITE_BLOCKED", "pack_states.json", tostring(packId), guardErr)
        return false, guardErr
    end

    local entry = mergedById[packId]
    if not entry then
        return false, "unknown packId: " .. tostring(packId)
    end
    if not entry.pack.regionsById[regionId] then
        return false, "unknown regionId '" .. tostring(regionId) .. "' in pack '" .. packId .. "'"
    end

    local candidate = cloneStates(states)
    local existing = candidate[packId]
    local keepExisting = existing ~= nil and stateMatchesEntrySource(existing, entry)
    local regs = (keepExisting and existing.regions) or {}
    regs[regionId] = (regionEnabled == true)
    candidate[packId] = {
        enabled = (packEnabled == true),
        source = entry.source,
        sourceId = entry.sourceId,
        regions = regs,
    }

    local ok, err = Storage.saveStates(candidate)
    if not ok then
        addDiagnostic(runtimeDiagnostics, "warning", "STATES_SAVE_ERROR", "pack_states.json", packId, err)
        return false, err
    end

    states = candidate
    statesLoadStatus = "ok"
    stateDiagnostics = {}
    bumpRevision()
    notifyDirty()
    return true, nil
end

local function isScopeActive(scope, index)
    if scope.type == "vanilla" then
        return true
    end
    if scope.type ~= "mod" then
        return false
    end
    return ModIndex.isAnyActivated(scope.modIds, index)
end

-- Internal zero-copy read-only collector for CML_Engine (P1b).
function PackManager._collectActiveSymbolsInternal(activatedInput)
    ensureStatesLoaded()
    local index = ModIndex.ensureIndex(activatedInput)
    local active = {}

    for i = 1, #orderedPackIds do
        local pid = orderedPackIds[i]
        if PackManager.isPackEnabled(pid) then
            local entry = mergedById[pid]
            if entry then
                for _, region in ipairs(entry.pack.regions) do
                    if PackManager.isRegionEnabled(pid, region.id) and isScopeActive(region.scope, index) then
                        for _, sym in ipairs(region.symbols) do
                            active[#active + 1] = {
                                packId = pid,
                                regionId = region.id,
                                uid = sym.uid,
                                symbol = sym,
                            }
                        end
                    end
                end
            end
        end
    end

    return active
end

-- Public collector returns defensive copies so third-party callers cannot mutate validated packs.
function PackManager.collectActiveSymbols(activatedInput)
    local raw = PackManager._collectActiveSymbolsInternal(activatedInput)
    local out = {}
    for i = 1, #raw do
        local item = raw[i]
        out[i] = {
            packId = item.packId,
            regionId = item.regionId,
            uid = item.uid,
            symbol = deepCopy(item.symbol),
        }
    end
    return out
end

-- =========================================================================
-- P2: Missing Icon Mod Attribution, Pure Import Preview, Import, Delete & Quick Toggles
-- =========================================================================

local WORKSHOP_URL_PREFIX = "https://steamcommunity.com/sharedfiles/filedetails/?id="

local function stripLeadingBom(text)
    if type(text) ~= "string" then
        return text
    end
    if Json.IS_UTF16_STRING then
        if #text >= 1 and string.byte(text, 1) == 0xFEFF then
            return string.sub(text, 2)
        end
    else
        if #text >= 3
            and string.byte(text, 1) == 0xEF
            and string.byte(text, 2) == 0xBB
            and string.byte(text, 3) == 0xBF
        then
            return string.sub(text, 4)
        end
    end
    return text
end

function PackManager.resolveMissingIconMods(pack, missingIcons)
    local out = {}
    if type(pack) ~= "table" or type(missingIcons) ~= "table" or #missingIcons == 0 then
        return out
    end

    local missingSet = {}
    for _, sid in ipairs(missingIcons) do
        missingSet[sid] = true
    end

    local attributed = {}
    local reqMods = pack.requiredIconMods or {}
    for _, req in ipairs(reqMods) do
        local matched = {}
        for _, sid in ipairs(req.symbolIds or {}) do
            if missingSet[sid] then
                matched[#matched + 1] = sid
                attributed[sid] = true
            end
        end
        if #matched > 0 then
            table.sort(matched)
            local wid = req.workshopId or ""
            out[#out + 1] = {
                modId = req.modId,
                name = req.name or req.modId,
                workshopId = wid,
                url = (wid ~= "") and (WORKSHOP_URL_PREFIX .. wid) or "",
                symbolIds = matched,
            }
        end
    end

    local unattributed = {}
    for _, sid in ipairs(missingIcons) do
        if not attributed[sid] then
            unattributed[#unattributed + 1] = sid
        end
    end
    if #unattributed > 0 then
        table.sort(unattributed)
        out[#out + 1] = {
            modId = "",
            name = "",
            workshopId = "",
            url = "",
            symbolIds = unattributed,
        }
    end
    return out
end

local function defaultIsIconDefined(symbolId)
    if CML.Engine and type(CML.Engine.isTextureSymbolDefined) == "function" then
        return CML.Engine.isTextureSymbolDefined(symbolId)
    end
    if not MapSymbolDefinitions then
        return true -- Outside game without mock: do not falsely flag every icon
    end
    local ok, def = pcall(function()
        local inst = MapSymbolDefinitions.getInstance()
        return inst and inst:getSymbolById(symbolId) or nil
    end)
    return ok and def ~= nil
end

-- Pure read-only preview for clipboard / JSON import (mutates nothing on disk or in memory).
function PackManager.previewJsonImport(rawJsonText, isIconDefinedFn)
    ensureStatesLoaded(false)
    if type(rawJsonText) ~= "string" or rawJsonText:gsub("^%s+", ""):gsub("%s+$", "") == "" then
        return { ok = false, err = "clipboard or JSON input is empty" }
    end

    local cleanText = stripLeadingBom(rawJsonText)
    local decoded, decErr = Json.decode(cleanText, {
        maxDepth = Schema.LIMITS.MAX_JSON_DEPTH,
        maxLength = Schema.LIMITS.MAX_FILE_CHARS,
    })
    if not decoded then
        return { ok = false, err = "JSON parse error: " .. tostring(decErr) }
    end

    local pack, valErr = Schema.validatePack(decoded)
    if not pack then
        return { ok = false, err = "Schema validation error: " .. tostring(valErr) }
    end

    local checkIcon = type(isIconDefinedFn) == "function" and isIconDefinedFn or defaultIsIconDefined
    local textCount = 0
    local textureCount = 0
    local missingSet = {}
    local missingIcons = {}

    for _, reg in ipairs(pack.regions) do
        for _, sym in ipairs(reg.symbols) do
            if sym.kind == "text" then
                textCount = textCount + 1
            elseif sym.kind == "texture" then
                textureCount = textureCount + 1
                if not checkIcon(sym.symbolId) and not missingSet[sym.symbolId] then
                    missingSet[sym.symbolId] = true
                    missingIcons[#missingIcons + 1] = sym.symbolId
                end
            end
        end
    end
    table.sort(missingIcons)

    local conflictType = "none"
    local existingFilename = nil
    local existingRawText = nil
    local existingCount = 0

    local existing = mergedById[pack.packId]
    if existing then
        if existing.source == "api" then
            conflictType = "api_conflict"
        else
            conflictType = "overwrite_file"
            existingFilename = existing.sourceId
            existingRawText = existing.rawText
            existingCount = existing.pack.symbolCount
        end
    end

    -- Check ALL 3 budgets upfront in preview: symbols, file count, and cumulative input chars (B4, I2)
    local normalizedClean = Storage.normalizeNewlines(cleanText)
    local projectedTotal = currentTotalSymbols(nil) - existingCount + pack.symbolCount
    local overSymbolBudget = projectedTotal > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET

    local diskFiles, diskListErr = Storage.listPacks()
    if not diskFiles then
        return { ok = false, err = "cannot scan packs directory: " .. tostring(diskListErr) }
    end
    local diskFileCount = #diskFiles
    local projectedFiles = diskFileCount + ((conflictType == "none") and 1 or 0)
    local overFileBudget = projectedFiles > Schema.LIMITS.MAX_PACK_FILES

    -- I2 (P2.2 + P2.3): Sum ALL readable disk files (including corrupted/quarantined) to match reload(),
    -- but skip reading completely when file count is already over limit and stop early once input budget is exceeded!
    local existingLower = existingFilename and existingFilename:lower() or nil
    local currentInputChars = 0
    if not overFileBudget then
        for _, fname in ipairs(diskFiles) do
            if not (conflictType == "overwrite_file" and existingLower and fname:lower() == existingLower) then
                local rawDisk = Storage.readPack(fname)
                if type(rawDisk) == "string" then
                    currentInputChars = currentInputChars + #rawDisk
                    if currentInputChars + #normalizedClean > Schema.LIMITS.MAX_TOTAL_INPUT_CHARS then
                        break
                    end
                end
            end
        end
    end
    local projectedInputChars = currentInputChars + #normalizedClean
    local overInputBudget = projectedInputChars > Schema.LIMITS.MAX_TOTAL_INPUT_CHARS

    local overBudget = overSymbolBudget or overFileBudget or overInputBudget

    return {
        ok = true,
        err = nil,
        pack = deepCopy(pack),
        packId = pack.packId,
        name = deepCopy(pack.name),
        author = pack.author,
        version = pack.version,
        regionCount = #pack.regions,
        symbolCount = pack.symbolCount,
        textCount = textCount,
        textureCount = textureCount,
        missingIcons = missingIcons,
        missingIconMods = PackManager.resolveMissingIconMods(pack, missingIcons),
        conflictType = conflictType,
        existingFilename = existingFilename,
        existingRawText = existingRawText,
        overBudget = overBudget,
        overSymbolBudget = overSymbolBudget,
        overFileBudget = overFileBudget,
        overInputBudget = overInputBudget,
        projectedTotal = projectedTotal,
        projectedFiles = projectedFiles,
        projectedInputChars = projectedInputChars,
    }
end

-- Allocate an unused filename checking ALL files on disk (including corrupted/quarantined)
-- with case-insensitive matching for Windows + ModStorage:exists() verification (B1).
local function chooseImportFilename(packId)
    local diskFiles, listErr = Storage.listPacks()
    if not diskFiles then
        return nil, "cannot enumerate packs directory before import: " .. tostring(listErr)
    end

    local occupiedLower = {}
    for _, f in ipairs(diskFiles) do
        occupiedLower[f:lower()] = true
    end
    for f, _ in pairs(fileEntriesByName) do
        occupiedLower[f:lower()] = true
    end

    local function isAvailable(cand)
        if not cand or occupiedLower[cand:lower()] then
            return false
        end
        local ex, exErr = Storage.packExists(cand)
        if exErr or ex == true then
            return false
        end
        return true
    end

    local baseName, err = Storage.sanitizePackFilename(packId)
    if not baseName then
        return nil, err
    end
    if isAvailable(baseName) then
        return baseName, nil
    end
    for i = 2, 99 do
        local cand = Storage.sanitizePackFilename(packId, "_" .. tostring(i))
        if isAvailable(cand) then
            return cand, nil
        end
    end
    return nil, "could not allocate unused filename for packId '" .. tostring(packId) .. "'"
end

local function clearStateBindingIfPresent(packId)
    -- B2: Retry state load FIRST before checking states[packId] == nil so io_error/corrupted can never bypass!
    ensureStatesLoaded(true)
    if statesLoadStatus == "io_error" or statesLoadStatus == "corrupted" then
        return false, "cannot clear old pack state while pack_states.json is unavailable (" .. tostring(statesLoadStatus) .. ")"
    end
    if states[packId] == nil then
        return true, nil
    end
    local candidate = cloneStates(states)
    candidate[packId] = nil
    local ok, err = Storage.saveStates(candidate)
    if not ok then
        return false, "failed to clear saved state for pack '" .. tostring(packId) .. "': " .. tostring(err)
    end
    states = candidate
    statesLoadStatus = "ok"
    bumpRevision()
    return true, nil
end

-- Persist validated JSON to ModStorage/packs/ and reload atomically.
-- Newly imported external packs remain default-off per security contract (B1, B2, I2, I3).
function PackManager.importFromJson(rawJsonText, opts)
    opts = opts or {}
    local preview = PackManager.previewJsonImport(rawJsonText, opts.isIconDefinedFn)
    if not preview.ok then
        return false, preview.err, preview
    end
    if preview.conflictType == "api_conflict" then
        return false, "packId '" .. preview.packId .. "' is owned by a Mod API pack and cannot be overwritten", preview
    end
    if preview.conflictType == "overwrite_file" and not opts.allowOverwrite then
        return false, "packId '" .. preview.packId .. "' already exists (pass allowOverwrite=true to update)", preview
    end
    if preview.overFileBudget then
        return false, "importing pack exceeds max file count limit (" .. tostring(preview.projectedFiles) .. " > " .. tostring(Schema.LIMITS.MAX_PACK_FILES) .. ")", preview
    end
    if preview.overInputBudget then
        return false, "importing pack exceeds cumulative input size limit (" .. tostring(preview.projectedInputChars) .. " > " .. tostring(Schema.LIMITS.MAX_TOTAL_INPUT_CHARS) .. ")", preview
    end
    if preview.overSymbolBudget then
        return false, "importing pack would exceed total symbol budget (" .. tostring(preview.projectedTotal) .. " > " .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")", preview
    end

    local isOverwrite = (preview.conflictType == "overwrite_file")
    local targetFilename = preview.existingFilename

    if opts.expectedFilename and (not isOverwrite or opts.expectedFilename ~= targetFilename) then
        PackManager.reload()
        return false, "target file '" .. tostring(opts.expectedFilename) .. "' changed on disk; overwrite cancelled and list refreshed", preview
    end

    local expectedOrigRaw = nil
    if isOverwrite then
        -- B1: Re-read target file from disk right before overwriting to ensure no external replacement occurred!
        expectedOrigRaw = opts.expectedOriginalRaw or preview.existingRawText
        local curRaw, readErr = Storage.readPack(targetFilename)
        if readErr or not curRaw then
            PackManager.reload()
            return false, "target file '" .. targetFilename .. "' missing or unreadable; overwrite cancelled and list refreshed", preview
        end
        local curNorm = Storage.normalizeNewlines(stripLeadingBom(curRaw))
        local decoded = Json.decode(curNorm, {
            maxDepth = Schema.LIMITS.MAX_JSON_DEPTH,
            maxLength = Schema.LIMITS.MAX_FILE_CHARS,
        })
        local validated = decoded and Schema.validatePack(decoded) or nil
        local expectedNorm = expectedOrigRaw and Storage.normalizeNewlines(stripLeadingBom(expectedOrigRaw)) or nil
        if not validated or validated.packId ~= preview.packId or (expectedNorm and curNorm ~= expectedNorm) then
            PackManager.reload()
            return false, "target file '" .. targetFilename .. "' changed on disk; overwrite cancelled and list refreshed", preview
        end
    else
        -- B2: For brand-new imports, clear any stale prior state BEFORE touching disk (fail closed on io_error/save failure)
        local clrOk, clrErr = clearStateBindingIfPresent(preview.packId)
        if not clrOk then
            return false, clrErr, preview
        end
        local chosen, fErr = chooseImportFilename(preview.packId)
        if not chosen then
            return false, fErr, preview
        end
        targetFilename = chosen
    end

    local normalizedText = Storage.normalizeNewlines(stripLeadingBom(rawJsonText))
    local wOk, wErr = Storage.writePack(targetFilename, normalizedText, {
        allowOverwrite = isOverwrite,
        expectedOriginalRaw = isOverwrite and expectedOrigRaw or nil,
    })
    if not wOk then
        if isOverwrite then
            PackManager.reload()
        end
        return false, wErr, preview
    end

    -- I3 (P2.2) & I1 (P2.3): Require a fresh successful directory scan AND that this target file itself
    -- was freshly parsed/committed in this exact reload scan (not preserved as a stale READ_FAILED fallback!)
    local beforeScanSeq = lastSuccessfulScanSeq
    local reloadOk, reloadErr = PackManager.reload()
    local scanSucceeded = (lastSuccessfulScanSeq > beforeScanSeq)
    local activeEntry = mergedById[preview.packId]
    local verified = scanSucceeded
        and activeEntry ~= nil
        and activeEntry.source == "file"
        and activeEntry.sourceId == targetFilename
        and activeEntry.loadedScanSeq == lastSuccessfulScanSeq
        and activeEntry.rawText == normalizedText

    if not verified then
        return false, "pack written to disk (" .. targetFilename .. ") but failed to activate on reload: " .. tostring(reloadErr or "verification mismatch"), preview
    end
    if not reloadOk then
        -- Target pack itself activated cleanly on a fresh scan, though another unrelated file may have diagnostics
    end

    return true, nil, preview, targetFilename
end

-- Safe file pack deletion with pre-delete disk verification, post-delete reload verification,
-- and mandatory state binding cleanup (B2, B3, B4, I3).
function PackManager.deleteFilePack(packId)
    ensureStatesLoaded(false)
    local entry = mergedById[packId]
    if not entry then
        return false, "unknown packId: " .. tostring(packId)
    end
    if entry.source ~= "file" then
        return false, "cannot delete non-file pack '" .. tostring(packId) .. "'"
    end

    local targetFilename = entry.sourceId

    -- B3: Re-read target file from disk right before deleting to ensure it was NOT externally replaced!
    local curRaw, readErr = Storage.readPack(targetFilename)
    if readErr or not curRaw then
        PackManager.reload()
        return false, "target file '" .. targetFilename .. "' missing or unreadable; deletion cancelled and list refreshed"
    end
    local curNorm = Storage.normalizeNewlines(stripLeadingBom(curRaw))
    local decoded = Json.decode(curNorm, {
        maxDepth = Schema.LIMITS.MAX_JSON_DEPTH,
        maxLength = Schema.LIMITS.MAX_FILE_CHARS,
    })
    local validated = decoded and Schema.validatePack(decoded) or nil
    local expectedNorm = entry.rawText and Storage.normalizeNewlines(stripLeadingBom(entry.rawText)) or nil
    if not validated or validated.packId ~= packId or (expectedNorm and curNorm ~= expectedNorm) then
        PackManager.reload()
        return false, "target file '" .. targetFilename .. "' changed on disk; deletion cancelled and list refreshed"
    end

    local delOk, delErr = Storage.deletePack(targetFilename)
    if not delOk then
        return false, delErr
    end

    -- B2: Clear saved enablement state for deleted pack and check result (never silently ignore failure!)
    local clrOk, clrErr = clearStateBindingIfPresent(packId)

    -- B4 & I3: Require a fresh successful directory scan AND removal from runtime index!
    local beforeScanSeq = lastSuccessfulScanSeq
    local reloadOk, reloadErr = PackManager.reload()
    local scanSucceeded = (lastSuccessfulScanSeq > beforeScanSeq)
    if not scanSucceeded then
        return false, "file deleted on disk (" .. targetFilename .. ") but directory scan failed on reload: " .. tostring(reloadErr)
    end
    if mergedById[packId] ~= nil then
        return false, "file deleted on disk (" .. targetFilename .. ") but runtime reload failed: " .. tostring(reloadErr or "pack still present")
    end
    if not clrOk then
        return false, "file deleted on disk (" .. targetFilename .. ") but failed to clear saved state: " .. tostring(clrErr)
    end
    if not reloadOk then
        -- Deleted pack is gone on a fresh scan; unrelated files may carry diagnostics
    end

    return true, nil
end

-- Returns regions that have a world center point and match active mods (for on-map quick-toggle pins).
function PackManager.getQuickToggleRegions(activatedInput)
    ensureStatesLoaded(false)
    local index = ModIndex.ensureIndex(activatedInput)
    local out = {}

    for i = 1, #orderedPackIds do
        local pid = orderedPackIds[i]
        local entry = mergedById[pid]
        if entry then
            local pEnabled = PackManager.isPackEnabled(pid)
            for _, reg in ipairs(entry.pack.regions) do
                if reg.scope and reg.scope.center and isScopeActive(reg.scope, index) then
                    local rEnabled = PackManager.isRegionEnabled(pid, reg.id)
                    out[#out + 1] = {
                        packId = pid,
                        regionId = reg.id,
                        packName = deepCopy(entry.pack.name),
                        regionName = deepCopy(reg.name),
                        center = { x = reg.scope.center.x, y = reg.scope.center.y },
                        packEnabled = pEnabled,
                        regionEnabled = rEnabled,
                        active = pEnabled and rEnabled,
                        symbolCount = reg.symbolCount,
                    }
                end
            end
        end
    end
    return out
end

-- One-click atomic toggle for on-map quick pins (I2: single Storage.saveStates() write!).
function PackManager.toggleRegionQuick(packId, regionId)
    ensureStatesLoaded(false)
    local entry = mergedById[packId]
    if not entry or not entry.pack.regionsById[regionId] then
        return false, false, "unknown pack or region"
    end
    local curActive = PackManager.isPackEnabled(packId) and PackManager.isRegionEnabled(packId, regionId)
    if curActive then
        local ok, err = PackManager.setRegionEnabled(packId, regionId, false)
        return ok, false, err
    end
    local ok, err = PackManager.setPackAndRegionEnabled(packId, true, regionId, true)
    return ok, ok == true, err
end

-- Public API facade
CML.PackManager = PackManager
CML.registerPack = PackManager.registerPack
CML.reloadPacks = PackManager.reload
CML.previewJsonImport = PackManager.previewJsonImport
CML.importFromJson = PackManager.importFromJson

return PackManager
