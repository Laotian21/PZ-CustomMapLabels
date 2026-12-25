-- CustomMapLabels P1a.1 -- Vector Label Pack Manager
-- Two-phase ownership-preserving candidate snapshots, strict source-bound authorization,
-- fail-safe state persistence, unified ModIndex matching, upfront symbol/file/byte budgets,
-- and defensive copies on public API responses.
-- Pure ASCII source code.

local Json = require("CML_Json")
local Guide = require("CML_Guide")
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
local states = {}            -- packId -> { enabled, source, sourceId, regions = { [regId]=bool }, hideHistoricalBySave = { [saveKey]=true } }
local statesLoadStatus = "unloaded" -- "unloaded" | "ok" | "missing" | "corrupted" | "io_error"
local stateDiagnostics = {}
local runtimeDiagnostics = {}
local editingLock = nil
local editingLockSummary = nil -- Lightweight read-only render summary (N1: avoids per-frame 2000-symbol deepCopy!)
local editingLockLoadStatus = "unloaded" -- "unloaded" | "ok" | "missing" | "corrupted" | "io_error"
local saveContextMatcher = nil -- Optional fn(lockSaveContext) -> bool injected by CML_PackEditor (B2)
local saveKeyProvider = nil    -- Optional fn() -> string injected by CML_PackEditor for per-save historical duplicate state
local stateRevision = 1      -- Monotonic counter incremented on any pack/state change for UI caching (I4)
local sessionHidden = setmetatable({}, { __mode = "k" })
local canvasOverrides = setmetatable({}, { __mode = "k" })
local lastSuccessfulScanSeq = 0 -- Monotonic counter incremented ONLY when reload() finishes a real directory scan (I3)
local guardStateWriteAllowed

function PackManager.setSaveKeyProvider(fn)
    if type(fn) == "function" or fn == nil then
        saveKeyProvider = fn
    end
end

local function resolveSaveKey(override)
    if type(override) == "string" and override ~= "" then
        return override
    end
    if type(saveKeyProvider) == "function" then
        local ok, key = pcall(saveKeyProvider)
        if ok and type(key) == "string" and key ~= "" then
            return key
        end
    end
    return "default"
end

local function cloneHistoryMap(src)
    local out = {}
    if type(src) == "table" then
        for k, v in pairs(src) do
            if type(k) == "string" and k ~= "" and v == true then
                out[k] = true
            end
        end
    end
    return out
end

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

local function budget(pack)
    return pack.symbolCount+(pack.canvasCount or 0)
end

local function currentTotalSymbols(excludeApiPackId)
    local total = 0
    for pid, entry in pairs(apiEntriesById) do
        if pid ~= excludeApiPackId then
            total = total + budget(entry.pack)
        end
    end
    for _, entry in pairs(fileEntriesByName) do
        total = total + budget(entry.pack)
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
            hideHistoricalBySave = cloneHistoryMap(entry.hideHistoricalBySave),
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
    editingLock = nil
    editingLockSummary = nil
    editingLockLoadStatus = "unloaded"
    lastSuccessfulScanSeq = 0
    sessionHidden = setmetatable({}, { __mode = "k" })
    bumpRevision()
end

function PackManager.setSessionHiddenRegion(mapUI, packId, regionId, token)
    if not mapUI or type(packId) ~= "string" or type(regionId) ~= "string" or token == nil then return false end
    sessionHidden[mapUI] = { packId = packId, regionId = regionId, token = token }
    bumpRevision(); notifyDirty(); return true
end
function PackManager.clearSessionHiddenRegion(mapUI, token)
    local item = mapUI and sessionHidden[mapUI]
    if item and (token == nil or item.token == token) then
        sessionHidden[mapUI] = nil
        bumpRevision(); notifyDirty(); return true
    end
    return false
end
function PackManager.getSessionHiddenRegion(mapUI)
    local item = mapUI and sessionHidden[mapUI]
    if not item then return nil end
    return { packId=item.packId, regionId=item.regionId, token=item.token }
end
function PackManager.setCanvasOverride(mapUI,packId,regionId,uid,enabled)
    if not mapUI or type(packId)~="string" or type(regionId)~="string" or uid==nil then return false end
    local byPack=canvasOverrides[mapUI] or {};canvasOverrides[mapUI]=byPack
    local key=packId.."/"..regionId
    byPack[key]=byPack[key] or {}
    if enabled==false then byPack[key][tostring(uid)]=nil else byPack[key][tostring(uid)]=true end
    bumpRevision();notifyDirty();return true
end
function PackManager.isCanvasOverridden(mapUI,packId,regionId,uid)
    local byPack=mapUI and canvasOverrides[mapUI];local group=byPack and byPack[packId.."/"..regionId]
    return group and group[tostring(uid)]==true or false
end

local function buildLockSummary(lockObj)
    if not lockObj then
        return nil
    end
    local eb = lockObj.editBounds or {}
    local sc = lockObj.saveContext or {}
    return {
        sessionId = lockObj.sessionId,
        phase = lockObj.phase,
        needsRecovery = (type(sc.serverKey)=="string" and sc.serverKey:sub(1,3)=="mp:")
            or (lockObj.phase == "SAVE_CLEANUP_PENDING" and not lockObj.pendingSaveMeta)
            or (lockObj.phase == "SAVING" and lockObj.pendingSaveMeta and lockObj.pendingSaveMeta.expectedFilename == ""),
        packId = lockObj.packId,
        targetPackId = lockObj.targetPackId or lockObj.packId,
        regionId = lockObj.regionId,
        source = lockObj.source,
        sourceId = lockObj.sourceId,
        packName = deepCopy(lockObj.packName),
        regionName = deepCopy(lockObj.regionName),
        regionScope = deepCopy(lockObj.regionScope),
        editBounds = { x1 = eb.x1, y1 = eb.y1, x2 = eb.x2, y2 = eb.y2 },
        saveContext = { saveName = sc.saveName, serverKey = sc.serverKey, characterKey = sc.characterKey },
    }
end

function PackManager.setSaveContextMatcher(fn)
    saveContextMatcher = (type(fn) == "function") and fn or nil
end

local function isEditingLockForCurrentSave(lockObj,strict)
    if not lockObj then
        return false
    end
    if type(saveContextMatcher) == "function" then
        local ok, matched = pcall(saveContextMatcher, lockObj.saveContext,strict)
        return ok and matched == true
    end
    return not strict
end

local function reloadEditingLockFromDisk()
    local loaded, err, kind = Storage.loadEditingLock()
    kind = kind or (err and "corrupted" or (loaded and "ok" or "missing"))
    if kind == "ok" then
        editingLock = loaded
        editingLockSummary = buildLockSummary(loaded)
        editingLockLoadStatus = "ok"
    elseif kind == "missing" then
        editingLock = nil
        editingLockSummary = nil
        editingLockLoadStatus = "missing"
    elseif kind == "io_error" then
        editingLockLoadStatus = "io_error"
        addDiagnostic(runtimeDiagnostics, "warning", "EDITING_LOCK_IO_ERROR", "editing_lock.json", "", err or "I/O error reading editing_lock.json")
    else
        editingLock = nil
        editingLockSummary = nil
        editingLockLoadStatus = "corrupted"
        addDiagnostic(runtimeDiagnostics, "warning", "EDITING_LOCK_CORRUPTED", "editing_lock.json", "", err or "corrupted editing_lock.json")
    end
    return editingLock, err, editingLockLoadStatus
end

local function ensureEditingLockLoaded(forceDiskReload)
    if forceDiskReload then
        reloadEditingLockFromDisk()
        return
    end
    if editingLockLoadStatus == "ok" or editingLockLoadStatus == "missing" then
        return
    end
    if editingLockLoadStatus == "corrupted" or editingLockLoadStatus == "io_error" then
        return
    end
    reloadEditingLockFromDisk()
end

-- B1: Strict disk-fresh lock read that NEVER returns a stale cached object on io_error or corrupted!
-- Returns (lockCopyOrNil, errOrNil, statusKind)
function PackManager.getEditingLockStrict()
    local loaded, err, status = reloadEditingLockFromDisk()
    if status ~= "ok" or not loaded then
        return nil, err, status
    end
    return deepCopy(loaded), nil, "ok"
end

function PackManager.getEditingLock(forceDiskReload)
    if forceDiskReload == true then
        local loaded = PackManager.getEditingLockStrict()
        return loaded
    end
    ensureEditingLockLoaded(false)
    if editingLockLoadStatus ~= "ok" or not editingLock then
        return nil
    end
    return deepCopy(editingLock)
end

-- N1: Lightweight cached summary for per-frame UI/overlay rendering (zero baselineSymbols deep copy!).
function PackManager.getEditingLockSummary()
    ensureEditingLockLoaded(false)
    if not editingLockSummary then
        return nil
    end
    return editingLockSummary
end

function PackManager.getEditingLockStatus(forceDiskReload)
    ensureEditingLockLoaded(forceDiskReload == true)
    return editingLockLoadStatus
end

-- Keep file ownership global, but only show tools and badges in the owning save.
function PackManager.getCurrentEditingLockSummary()
    local summary = PackManager.getEditingLockSummary()
    if summary and isEditingLockForCurrentSave(summary) then return summary end
    return nil
end

function PackManager.isRegionEditing(packId, regionId)
    for mapUI, mask in pairs(sessionHidden) do
        if mapUI and mask.packId == packId and mask.regionId == regionId then return true end
    end
    ensureEditingLockLoaded(false)
    return editingLock ~= nil
        and editingLock.packId == packId
        and editingLock.regionId == regionId and isEditingLockForCurrentSave(editingLock)
end

function PackManager.isPackEditing(packId)
    for _, mask in pairs(sessionHidden) do
        if mask.packId == packId then return true end
    end
    ensureEditingLockLoaded(false)
    return editingLock ~= nil and (editingLock.packId == packId or editingLock.targetPackId == packId)
end

-- B3: Acquire a brand-new editing lock ONLY after re-reading disk and confirming no active/corrupted/unreadable lock exists!
function PackManager.acquireEditingLock(lockObj)
    if type(lockObj) ~= "table" or type(lockObj.sessionId) ~= "string" or lockObj.sessionId == "" then
        return false, "editingLock must be a table with non-empty sessionId"
    end
    local curLock, curErr, status = reloadEditingLockFromDisk()
    if status == "io_error" then
        return false, "cannot acquire editing lock while editing_lock.json read failed (io_error): " .. tostring(curErr)
    end
    if status == "corrupted" then
        return false, "cannot acquire editing lock while editing_lock.json is corrupted; resolve or reset corrupted lock first"
    end
    if status == "ok" and curLock ~= nil then
        return false, "another editing lock is already active on disk (" .. tostring(curLock.packId) .. "/" .. tostring(curLock.regionId) .. ")"
    end
    local copy = deepCopy(lockObj)
    local ok, err = Storage.saveEditingLock(copy)
    if not ok then
        return false, err
    end
    editingLock = copy
    editingLockSummary = buildLockSummary(copy)
    editingLockLoadStatus = "ok"
    bumpRevision()
    notifyDirty()
    return true, nil
end

-- B3: Update an existing lock ONLY if disk still holds the exact same sessionId!
function PackManager.updateEditingLock(expectedSessionId, updatedLockObj)
    if type(expectedSessionId) ~= "string" or expectedSessionId == "" then
        return false, "expectedSessionId is required to update editing lock"
    end
    if type(updatedLockObj) ~= "table" or updatedLockObj.sessionId ~= expectedSessionId then
        return false, "updated editingLock sessionId mismatch"
    end
    local curLock, curErr, status = reloadEditingLockFromDisk()
    if status ~= "ok" or not curLock then
        return false, "cannot update editing lock (disk status=" .. tostring(status) .. "): " .. tostring(curErr)
    end
    if curLock.sessionId ~= expectedSessionId then
        return false, "editing lock ownership changed on disk; update rejected"
    end
    local copy = deepCopy(updatedLockObj)
    local ok, err = Storage.saveEditingLock(copy)
    if not ok then
        return false, err
    end
    editingLock = copy
    editingLockSummary = buildLockSummary(copy)
    editingLockLoadStatus = "ok"
    bumpRevision()
    notifyDirty()
    return true, nil
end

-- Backward-compatible alias routed strictly through acquire/update ownership checks.
function PackManager.setEditingLock(lockObj)
    return PackManager.acquireEditingLock(lockObj)
end

-- B3: Clear editing lock ONLY after verifying disk ownership (or explicit forceResetCorrupted recovery).
function PackManager.clearEditingLock(expectedSessionId, opts)
    opts = opts or {}
    local curLock, curErr, status = reloadEditingLockFromDisk()
    if status == "io_error" then
        return false, "cannot clear editing lock while editing_lock.json read failed (io_error): " .. tostring(curErr)
    end
    if status == "corrupted" then
        if opts.forceResetCorrupted ~= true then
            return false, "refusing to silently clear corrupted editing_lock.json (pass forceResetCorrupted=true for recovery)"
        end
    elseif status == "ok" and curLock ~= nil then
        if type(expectedSessionId) ~= "string" or expectedSessionId == "" or curLock.sessionId ~= expectedSessionId then
            return false, "cannot clear editing lock owned by another session"
        end
    end
    local ok, err = Storage.saveEditingLock(nil)
    if not ok then
        return false, err
    end
    editingLock = nil
    editingLockSummary = nil
    editingLockLoadStatus = "missing"
    bumpRevision()
    notifyDirty()
    return true, nil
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

local apiGeneration = 0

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

    apiGeneration = apiGeneration + 1
    apiEntriesById[pid] = {
        generation = apiGeneration,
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
    -- Retry reading pack_states.json and editing_lock.json if a previous load hit a transient I/O error (I2)
    ensureStatesLoaded(true)
    ensureEditingLockLoaded(true)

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
            local normalized,why,code=Guide.readPack(rawText)
            if not normalized then
                parsedByName[fname]={ok=false,code=code or "SCHEMA_INVALID",reason=why}
            else
                parsedByName[fname]={ok=true,pack=normalized,rawText=Storage.normalizeNewlines(rawText)}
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
            reservedExistingBudget[fname] = budget(prev.pack)
            usedSymbols = usedSymbols + budget(prev.pack)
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
                    local delta = budget(res.pack) - reserved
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
            elseif usedSymbols + budget(res.pack) > Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET then
                hadError = true
                addDiagnostic(
                    runtimeDiagnostics,
                    "error",
                    "TOTAL_BUDGET_EXCEEDED",
                    fname,
                    pid,
                    "total symbol budget exceeded (" .. tostring(usedSymbols + budget(res.pack)) .. " > " .. tostring(Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET) .. ")"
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
                usedSymbols = usedSymbols + budget(res.pack)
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

-- Preview counts must not deep-copy every installed pack.
function PackManager.countOtherRegionSymbols(packId, regionId)
    local entry = mergedById[packId]
    if not entry then return 0 end
    local region = entry.pack.regionsById[regionId]
    return entry.pack.symbolCount - (region and region.symbolCount or 0)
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
                generation = entry.generation,
                rawText = entry.rawText,
            }
        end
    end
    return list
end

-- A source snapshot is read-only. Check both the active registration and
-- the actual file before writing, including on the second confirmation.
function PackManager.sourceIsCurrent(snapshot)
    local entry = snapshot and mergedById[snapshot.packId]
    if not entry or entry.source ~= snapshot.source or entry.sourceId ~= snapshot.sourceId then return false end
    if entry.source == "api" then
        return entry.generation ~= nil and entry.generation == snapshot.generation
    end
    -- getPacks() exposes the immutable file text as rawText, while editing
    -- locks and export snapshots call the same value rawSnapshot.  Treat both
    -- names identically so read-only guide preview actions do not reject a
    -- fresh entry before either derive or copy-to-board is pressed.
    local expectedRaw = snapshot.rawSnapshot or snapshot.rawText
    if type(expectedRaw) ~= "string" or entry.rawText ~= expectedRaw then return false end
    local ok, raw = pcall(Storage.readPack, entry.sourceId)
    return ok and type(raw) == "string" and Storage.normalizeNewlines(raw) == expectedRaw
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

function PackManager.isHistoricalDuplicateHidden(packId, saveKey)
    ensureStatesLoaded()
    local entry = mergedById[packId]
    local st = states[packId]
    if entry == nil or st == nil or not stateMatchesEntrySource(st, entry) then
        return false
    end
    local key = resolveSaveKey(saveKey)
    return type(st.hideHistoricalBySave) == "table" and st.hideHistoricalBySave[key] == true
end

function PackManager.setHistoricalDuplicateHidden(packId, hidden, opts)
    local canWrite, guardErr = guardStateWriteAllowed(opts)
    if not canWrite then return false, guardErr end
    local entry = mergedById[packId]
    if type(packId) ~= "string" or not entry then return false, "unknown packId: " .. tostring(packId) end
    local candidate = cloneStates(states)
    local existing = candidate[packId]
    local keep = existing ~= nil and stateMatchesEntrySource(existing, entry)
    local hist = keep and cloneHistoryMap(existing.hideHistoricalBySave) or {}
    local key = resolveSaveKey(type(opts) == "table" and opts.saveKey or nil)
    if hidden == true then
        hist[key] = true
    else
        hist[key] = nil
    end
    candidate[packId] = {
        enabled = keep and existing.enabled == true or PackManager.isPackEnabled(packId),
        source = entry.source,
        sourceId = entry.sourceId,
        regions = keep and existing.regions or {},
        hideHistoricalBySave = hist,
    }
    local ok, err = Storage.saveStates(candidate)
    if not ok then return false, err end
    states,statesLoadStatus,stateDiagnostics = candidate,"ok",{}
    bumpRevision();notifyDirty()
    return true
end

function PackManager.collectPackDefinedSymbols(packId)
    local out = {}
    local entry = mergedById[packId]
    if not entry or not entry.pack or entry.pack.guide then return out end
    for _, reg in ipairs(entry.pack.regions or {}) do
        for _, sym in ipairs(reg.symbols or {}) do
            out[#out + 1] = {
                packId = packId,
                regionId = reg.id,
                symbol = sym,
                uid = packId .. "/" .. reg.id .. "/" .. tostring(sym.id or ""),
            }
        end
    end
    return out
end

function PackManager.collectHistoricalHidePackIds(saveKey)
    ensureStatesLoaded()
    local out = {}
    local key = resolveSaveKey(saveKey)
    for _, pid in ipairs(orderedPackIds) do
        local entry = mergedById[pid]
        local st = states[pid]
        if entry and not (entry.pack and entry.pack.guide)
            and st and stateMatchesEntrySource(st, entry)
            and type(st.hideHistoricalBySave) == "table"
            and st.hideHistoricalBySave[key] == true then
            out[#out + 1] = pid
        end
    end
    return out
end

guardStateWriteAllowed=function(opts)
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
        hideHistoricalBySave = existing and stateMatchesEntrySource(existing, entry) and cloneHistoryMap(existing.hideHistoricalBySave) or {},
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
        hideHistoricalBySave = keepExisting and cloneHistoryMap(existing.hideHistoricalBySave) or {},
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
        hideHistoricalBySave = keepExisting and cloneHistoryMap(existing.hideHistoricalBySave) or {},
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
    if scope.type == "vanilla" or scope.type == "global" then
        return true
    end
    if scope.type ~= "mod" then
        return false
    end
    return ModIndex.isAnyActivated(scope.modIds, index)
end

-- Both layers must agree on region, map scope and the current save's lock.
local function activeRegion(pid,region,index)
    for mapUI, mask in pairs(sessionHidden) do
        if (not ISWorldMap_instance or mapUI == ISWorldMap_instance)
            and mask.packId == pid and mask.regionId == region.id then return false end
    end
    if editingLock and editingLock.packId==pid and editingLock.regionId==region.id
        and isEditingLockForCurrentSave(editingLock) then return false end
    if not PackManager.isRegionEnabled(pid,region.id) or not isScopeActive(region.scope,index) then return false end
    local ids=region.scope.type=="mod" and region.scope.modIds or nil
    if region.scope.type=="global" and CML.MapIndex then ids=CML.MapIndex.GLOBAL_SCOPE end
    return true,ids
end
local function visitActiveSymbols(activatedInput,visit)
    ensureStatesLoaded()
    ensureEditingLockLoaded(false)
    local index=ModIndex.ensureIndex(activatedInput)
    for _,pid in ipairs(orderedPackIds) do
        if PackManager.isPackEnabled(pid) then
            for _,region in ipairs(mergedById[pid].pack.regions) do
                local active,ids=activeRegion(pid,region,index)
                if active then
                    for _,sym in ipairs(region.symbols) do visit(sym,ids,pid,region.id) end
                end
            end
        end
    end
end

-- Called when rebuilding the read-only draw cache. Walk each board once in
-- source order (not region order), including regions with no standard marks.
function PackManager.visitActiveGuideItems(activatedInput,visit)
    ensureStatesLoaded()
    ensureEditingLockLoaded(false)
    local index=ModIndex.ensureIndex(activatedInput)
    for _,pid in ipairs(orderedPackIds) do
        local pack=mergedById[pid].pack
        local g=pack.guide
        if g and PackManager.isPackEnabled(pid) then
            local scopes,layers={},{}
            local info={name=deepCopy(pack.name),layers=deepCopy(g.doc.layers),regions={}}
            for _,region in ipairs(pack.regions) do
                info.regions[region.id]=deepCopy(region.name)
                local active,ids=activeRegion(pid,region,index)
                if active then scopes[region.id]={ids=ids} end
            end
            for _,layer in ipairs(g.doc.layers or {{id="default"}}) do
                if layer.visible~=false then layers[layer.id]=layer end
            end
            for i,item in ipairs(g.doc.items) do
                local rid=g.regionByItem[item.id]
                local scope,layer=scopes[rid],layers[item.layerId or "default"]
                if scope and layer then
                    local hidden=false
                    if CML.MapIndex then
                        local x,y=item.x,item.y
                        if not x then
                            local a,b,c,d=require("CML_CanvasGeometry").bounds(item)
                            if a then x,y=(a+c)/2,(b+d)/2 end
                        end
                        hidden=not x or CML.MapIndex.hidden(x,y,scope.ids)
                    end
                    if not hidden then
                        local meta=g.source and deepCopy(g.source.items[i])
                        if meta then meta.boardId=g.source.boardId end
                        local ids=scope.ids
                        if ids and (not CML.MapIndex or ids~=CML.MapIndex.GLOBAL_SCOPE) then ids=deepCopy(ids) end
                        visit(deepCopy(item),deepCopy(layer),ids,pid,rid,meta,info)
                    end
                end
            end
        end
    end
end

function PackManager.importStatus(pack)
    if not PackManager.isPackEnabled(pack.packId) then return "UI_CML_Guide_Off" end
    local index=ModIndex.buildFromGame()
    for _,region in ipairs(pack.regions) do
        if activeRegion(pack.packId,region,index) then return "UI_CML_Guide_Active" end
    end
    return "UI_CML_Guide_Inactive"
end

function PackManager.visitCoverage(activatedInput, visit)
    visitActiveSymbols(activatedInput,function(sym,ids,pid,rid)
        visit(sym.x,sym.y,ids,sym.text or sym.symbolId,sym.uid,nil,nil,
            sym.kind,pid,rid,sym.minZoom,sym.maxZoom)
    end)
end

function PackManager._collectActiveSymbolsInternal(activatedInput,mapUI)
    local active, covered = {}, {}
    visitActiveSymbols(activatedInput,function(sym,ids,pid,rid)
        if mapUI and PackManager.isCanvasOverridden(mapUI,pid,rid,sym.uid) then return end
        if not CML.MapIndex or not CML.MapIndex.hidden(sym.x, sym.y, ids) then
            active[#active + 1] = {packId=pid,regionId=rid,uid=sym.uid,symbol=sym}
        else
            covered[#covered + 1] = {packId=pid,regionId=rid,uid=sym.uid,symbol=sym}
        end
    end)
    return active, covered
end

-- Public collector returns defensive copies so third-party callers cannot mutate validated packs.
function PackManager.collectActiveSymbols(activatedInput, mapUI)
    local raw = PackManager._collectActiveSymbolsInternal(activatedInput, mapUI)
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

-- Only expose matching dependency metadata, never the cached pack or raw JSON.
function PackManager.coverageIconSources(pid,missing)
    local entry=mergedById[pid]
    return PackManager.resolveMissingIconMods(entry and entry.pack,missing)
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
    if type(rawJsonText)=="string" and #rawJsonText>Guide.MAX_CHARS then return {ok=false,err="UI_CML_Import_OverBudget"} end
    if type(rawJsonText) ~= "string" or rawJsonText:gsub("^%s+", ""):gsub("%s+$", "") == "" then
        return { ok = false, err = "clipboard or JSON input is empty" }
    end

    local cleanText = stripLeadingBom(rawJsonText)
    local pack,valErr,code=Guide.readPack(cleanText)
    if not pack then
        return {ok=false,err=(code=="JSON_INVALID" and "JSON parse error: " or "Schema validation error: ")..tostring(valErr)}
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
    if pack.guide then
        for _,item in ipairs(pack.guide.doc.items) do
            if item.kind=="icon" and not checkIcon(item.symbolId) and not missingSet[item.symbolId] then
                missingSet[item.symbolId]=true
                missingIcons[#missingIcons+1]=item.symbolId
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
            existingCount = budget(existing.pack)
        end
    end

    -- Check ALL 3 budgets upfront in preview: symbols, file count, and cumulative input chars (B4, I2)
    local normalizedClean = Storage.normalizeNewlines(cleanText)
    local projectedTotal = currentTotalSymbols(nil) - existingCount + budget(pack)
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
        canvasCount = pack.canvasCount or 0,
        previousCanvasCount = existing and existing.pack.canvasCount or 0,
        textCount = textCount,
        textureCount = textureCount,
        missingIcons = missingIcons,
        missingIconMods = PackManager.resolveMissingIconMods(pack, missingIcons),
        conflictType = conflictType,
        existingFilename = existingFilename,
        existingRawText = existingRawText,
        previousPack = (conflictType == "overwrite_file") and deepCopy(existing.pack) or nil,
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
function PackManager.chooseImportFilename(packId)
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

-- Recovery must observe the exact file AND a fresh successful activation.
-- A failed scan may retain an older mergedById entry, even after reload().
function PackManager.verifySavedFile(packId, filename, expected)
    local before = lastSuccessfulScanSeq
    PackManager.reload()
    local entry = mergedById[packId]
    return lastSuccessfulScanSeq > before and entry ~= nil and entry.source == "file"
        and entry.sourceId == filename and entry.loadedScanSeq == lastSuccessfulScanSeq
        and entry.rawText == expected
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
    -- B1 + B3: Re-read disk editing lock right before import/overwrite.
    -- 1) If caller passes opts.editingSessionId, REQUIRE the matching lock to exist on disk (status=="ok")!
    -- 2) If a lock exists for preview.packId, block all external imports without the matching editingSessionId!
    local diskLock, lockErr, lockStatus = reloadEditingLockFromDisk()
    if opts.editingSessionId ~= nil then
        if lockStatus ~= "ok" or not diskLock then
            return false, "editing lock missing or unreadable (" .. tostring(lockStatus) .. ": " .. tostring(lockErr) .. "); save cancelled", preview
        end
        local wal=diskLock.pendingSaveMeta
        if diskLock.sessionId ~= opts.editingSessionId or diskLock.phase~="SAVING"
            or not isEditingLockForCurrentSave(diskLock,true)
            or not wal or diskLock.targetPackId~=preview.packId or wal.targetPackId~=preview.packId
            or wal.expectedJson~=rawJsonText or wal.expectedFilename==""
            or (diskLock.source=="file" and (opts.expectedFilename~=wal.expectedFilename
                or opts.expectedOriginalRaw~=diskLock.rawSnapshot or not opts.allowOverwrite))
            or (diskLock.source=="api" and (opts.expectedNewFilename~=wal.expectedFilename or opts.allowOverwrite))
        then
            return false, "editing lock ownership mismatch on disk; save cancelled", preview
        end
    else
        -- A damaged lock can reserve an as-yet absent API fork name.
        if lockStatus == "corrupted" or lockStatus == "io_error" then
            return false, "cannot import pack while editing_lock.json is " .. tostring(lockStatus), preview
        end
        if diskLock ~= nil and (diskLock.packId == preview.packId or diskLock.targetPackId == preview.packId) then
            return false, "pack '" .. tostring(preview.packId) .. "' is currently locked for in-place editing; save or discard the edit session first", preview
        end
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

    if opts.expectedNewFilename and isOverwrite then
        return false, "reserved edit filename already exists", preview
    end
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
        local validated = Guide.readPack(curNorm)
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
        local chosen, fErr = PackManager.chooseImportFilename(preview.packId)
        if not chosen then
            return false, fErr, preview
        end
        if opts.expectedNewFilename and chosen ~= opts.expectedNewFilename then
            return false, "reserved edit filename is no longer available", preview
        end
        targetFilename = chosen
    end

    local normalizedText = Storage.normalizeNewlines(stripLeadingBom(rawJsonText))
    local function checkCommit()
        local lock,_,status=reloadEditingLockFromDisk()
        if status=="corrupted" or status=="io_error" or (lock and
            (lock.packId==preview.packId or lock.targetPackId==preview.packId)) then
            return false,"UI_CML_ToolsLocked"
        end
        return true
    end
    local wOk, wErr, finishGuide = Storage.writePack(targetFilename, normalizedText, {
        guide = preview.pack.guide~=nil,
        previousGuide = preview.previousPack and preview.previousPack.guide~=nil,
        checkCommit = checkCommit,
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

    if finishGuide then
        local finished=finishGuide(verified)
        if not verified then
            PackManager.reload()
            return false,finished and "UI_CML_Guide_Rollback" or "UI_CML_Guide_Recheck",preview
        end
    end
    if not verified then
        return false, "pack written to disk (" .. targetFilename .. ") but failed to activate on reload: " .. tostring(reloadErr or "verification mismatch"), preview
    end
    if not reloadOk then
        -- Target pack itself activated cleanly on a fresh scan, though another unrelated file may have diagnostics
    end

    return true, nil, preview, targetFilename
end

local function deleteUnlocked(packId,filename)
    local lock,_,status=reloadEditingLockFromDisk()
    if status=="missing" then return true end
    if status~="ok" or not lock then return false end
    local function matches(name) return type(name)=="string" and name:lower()==filename:lower() end
    return lock.packId~=packId and lock.targetPackId~=packId
        and not (lock.source=="file" and matches(lock.sourceId))
        and not (lock.pendingSaveMeta and matches(lock.pendingSaveMeta.expectedFilename))
end

-- A successful OS delete can reveal a legacy file. Never preserve the
-- deleted snapshot on parse/scan failure or let that file reuse its switches.
-- The third return indicates that the map must sync even on a warning.
function PackManager.deleteFilePack(packId, displayed)
    local entry = mergedById[packId]
    if not entry or entry.source~="file" then return false,"UI_CML_DeleteFailed" end
    if displayed and (displayed.packId~=packId or displayed.sourceId~=entry.sourceId
        or not displayed.rawText or displayed.rawText~=entry.rawText) then
        return false, "UI_CML_DeleteChanged"
    end
    local filename=entry.sourceId
    if not deleteUnlocked(packId,filename) then return false,"UI_CML_DeleteFailed" end
    local files=Storage.listPacks()
    if not files then return false,"UI_CML_DeleteCheck" end
    -- Never clear a distinct case-sensitive sibling's bindings.
    local listed=false
    for _,name in ipairs(files) do
        if name~=filename and name:lower()==filename:lower() then return false,"UI_CML_DeleteCheck" end
        if name==filename then listed=true end
    end
    local function sameFile()
        local raw,err=Storage.readPack(filename)
        -- entry.rawText belongs to the validated pack in this exact scan.
        return not err and raw and Storage.normalizeNewlines(raw)==entry.rawText
    end
    local function refresh()
        -- reload() normally trusts an already loaded state file.
        states,statesLoadStatus={},"unloaded"
        local seq=lastSuccessfulScanSeq
        PackManager.reload()
        if seq==lastSuccessfulScanSeq then bumpRevision();notifyDirty();return false end
        return statesLoadStatus=="ok" or statesLoadStatus=="missing"
    end
    if not listed or not sameFile() then refresh();return false,"UI_CML_DeleteChanged",true end
    local plan=Storage.prepareDeleteBindings(filename)
    local function cancel(reason)
        if plan and sameFile() and not plan.restore() then reason="UI_CML_DeleteCheck" end
        refresh()
        return false,reason,true
    end
    if not plan or not plan.clear() then return cancel("UI_CML_DeleteState") end
    if not deleteUnlocked(packId,filename) then return cancel("UI_CML_DeleteFailed") end
    if not sameFile() then return cancel("UI_CML_DeleteChanged") end
    if not plan.current() then return cancel("UI_CML_DeleteState") end
    if not Storage.deletePack(filename) then return cancel("UI_CML_DeleteCheck") end
    fileEntriesByName[filename]=nil
    if not refresh() then
        return false,"UI_CML_DeleteUnverified",true
    end
    local visible=Storage.packExists(filename)
    if visible or fileEntriesByName[filename] then return false,"UI_CML_DeleteFallback",true end
    if visible==nil or mergedById[packId] then return false,"UI_CML_DeleteUnverified",true end
    return true,nil,true
end

-- Returns regions that have a world center point and match active mods (for on-map quick-toggle pins).
function PackManager.getQuickToggleRegions(activatedInput)
    ensureStatesLoaded(false)
    ensureEditingLockLoaded(false)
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
                    local isEditingThis = PackManager.isRegionEditing(pid, reg.id)
                    out[#out + 1] = {
                        packId = pid,
                        regionId = reg.id,
                        packName = deepCopy(entry.pack.name),
                        regionName = deepCopy(reg.name),
                        center = { x = reg.scope.center.x, y = reg.scope.center.y },
                        packEnabled = pEnabled,
                        regionEnabled = rEnabled,
                        active = pEnabled and rEnabled,
                        editing = isEditingThis,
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
