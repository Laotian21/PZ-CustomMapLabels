-- P3.25 isolated pack-draft policy and edit handoff.
-- This module owns no files and never mutates a loaded pack.  It gives UI code
-- a single safe decision point before handing a region to CML_PackEditor.
local PackManager = require("CML_PackManager")
local PackEditor = require("CML_PackEditor")

local Draft = {}
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

local function filenameFor(packId)
    local id = tostring(packId or "pack")
    id = id:gsub("[^A-Za-z0-9_.-]", "_")
    if id == "" then id = "pack" end
    return id .. "_draft.json"
end

-- Returns a read-only policy record.  API packs are never overwritten. Guide
-- packs are immutable and can only be copied into a new standard draft.
function Draft.policy(packId)
    local pack, source, sourceId = PackManager.getPack(packId)
    if not pack then return nil, "UI_CML_PackDraft_UnknownPack" end
    local guide = pack.guide == true or pack.kind == "guide"
    local api = source == "api"
    return {
        packId = tostring(packId), source = source or "", sourceId = sourceId or "",
        guide = guide, readOnly = guide, api = api,
        canEdit = not guide, canSaveInPlace = (not guide and not api),
        canDerive = true, draftFilename = filenameFor(packId),
        mode = guide and "guide_read_only" or (api and "standard_derived" or "standard_draft"),
    }, nil
end

function Draft.preview(packId, regionId)
    local p, err = Draft.policy(packId)
    if not p then return nil, err end
    local pack = PackManager.getPack(packId)
    local reg = pack and pack.regionsById and pack.regionsById[regionId]
    if not reg then return nil, "UI_CML_PackDraft_UnknownRegion" end
    return {
        policy = p, packId = p.packId, regionId = tostring(regionId),
        name = copy(reg.name), symbolCount = #(reg.symbols or {}),
        requiresNewFile = p.api or p.guide, readOnly = p.readOnly,
    }, nil
end

-- Begin always delegates to the existing lock/WAL implementation.  The guide
-- guard is repeated here so a new UI cannot accidentally bypass read-only.
function Draft.begin(mapUI, packId, regionId, opts)
    local p, err = Draft.policy(packId)
    if not p then return false, err end
    if p.readOnly then return false, "UI_CML_Guide_ReadOnly" end
    opts = copy(opts or {})
    opts.draftPolicy = p.mode
    opts.expectedSource = p.source
    opts.expectedSourceId = p.sourceId
    return PackEditor.unlockRegion(mapUI, packId, regionId, opts)
end

function Draft.diff(mapUI, opts)
    opts = copy(opts or {})
    opts.strictDisk = true
    return PackEditor.computeEditDiff(mapUI, opts)
end

-- Save requires the existing editor's source-bound compare and conflict guard.
-- The result includes a small review record suitable for a confirmation pane.
function Draft.save(mapUI, opts)
    opts = copy(opts or {})
    local result = { requested = true, review = true }
    local ok, err, payload, diff = PackEditor.saveAndRelock(mapUI, opts)
    result.ok, result.error, result.payload, result.diff = ok == true, err, payload, diff
    if type(payload) == "table" then
        result.filename = payload.filename or payload.targetPackId
        result.derived = payload.targetPackId and payload.targetPackId ~= payload.filename
    end
    return ok, err, result
end

function Draft.discard(mapUI, opts)
    return PackEditor.discardAndRelock(mapUI, copy(opts or {}))
end

function Draft.bannerCapabilities()
    return { canvasEditing = true, nonBlocking = true, draftPolicy = true,
        sourceReview = true, safeDerivedGuide = true }
end

CustomMapLabels = CustomMapLabels or {}
CustomMapLabels.PackDraft = Draft
return Draft
