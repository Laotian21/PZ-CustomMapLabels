-- Operations are prepared from immutable snapshots. Every write goes through
-- the regular preview, lock, budget and optimistic file checks.
local Manager = require("CML_PackManager")
local Storage = require("CML_Storage")
local Schema = require("CML_PackSchema")
local Exporter = require("CML_PackExporter")
local Json = require("CML_Json")
local Style = require("CML_Style")
local Tools = {}

local function snapshot(entry)
    return { packId=entry.packId, source=entry.source, sourceId=entry.sourceId,
        rawSnapshot=entry.rawText, generation=entry.generation }
end

function Tools.check(sources)
    local lock, err, status = Manager.getEditingLockStrict()
    if status == "corrupted" or status == "io_error" then return false, err or status end
    for _, src in ipairs(sources) do
        if lock and (lock.packId == src.packId or lock.targetPackId == src.packId) then
            return false, "UI_CML_ToolsLocked"
        end
        if not Manager.sourceIsCurrent(src) then return false, "UI_CML_Export_ErrBasePackStale" end
    end
    return true
end

local function parse(raw)
    return require("CML_Guide").readPack(raw)
end

local Changes=require("CML_PackChanges")
Tools.diff=Changes.diff

-- A preview carries the identity of every contributing pack, not just
-- the selected manager row. Never turn a split/merge into an overwrite.
local function prepare(raw, sources, target)
    local ok, why = Tools.check(sources)
    if not ok then return nil, why end
    local preview = Manager.previewJsonImport(raw)
    if not preview.ok then return nil, preview.err end
    if target then
        if preview.packId ~= target.packId or preview.conflictType ~= "overwrite_file"
            or preview.existingFilename ~= target.sourceId or preview.existingRawText ~= target.rawText then
            return nil, "UI_CML_Export_ErrBasePackStale"
        end
    elseif preview.conflictType ~= "none" then return nil, "UI_CML_ToolsConflict" end
    preview.sources, preview.raw = sources, raw
    return preview
end

function Tools.restore(entry, slot)
    if not entry or entry.source ~= "file" then return nil, "UI_CML_ToolsLocal" end
    local raw, err = Storage.readHistory(entry.sourceId,slot)
    if not raw then return nil, err or "UI_CML_ToolsNoHistory" end
    local old = parse(raw)
    if not old or old.packId ~= entry.packId then return nil, "UI_CML_ToolsConflict" end
    local preview, why = prepare(raw, {snapshot(entry)}, entry)
    if preview then preview.action = "restore"; preview.slot = slot end
    return preview, why
end

local function uniqueId(id, used)
    local result, n = id, 1
    while used[result] do
        n = n+1
        local suffix = "_" .. n
        result = id:sub(1,Schema.LIMITS.MAX_ID_LENGTH-#suffix) .. suffix
    end
    used[result] = true
    return result
end

-- Keep each selected region independent. For a duplicate region ID assign
-- a deterministic suffix and report it instead of discarding either one.
function Tools.compose(rows, id, name)
    if #rows == 0 then return nil,"UI_CML_ToolsEmpty" end
    if #rows > Schema.LIMITS.MAX_REGIONS_PER_PACK then return nil,"UI_CML_Import_OverBudget" end
    local regions, deps, used, sources, packs = Json.array(), {}, {}, {}, {}
    local count, conflicts, workshops = 0, 0, {}
    for _, row in ipairs(rows) do
        local entry = row.entry
        if entry.pack.guide then return nil,"UI_CML_Guide_ReadOnly" end
        local reg = entry.pack.regionsById[row.regionId]
        if not reg or entry.packId:lower() == id:lower() then return nil, "UI_CML_ToolsConflict" end
        count = count + #reg.symbols
        if count > Schema.LIMITS.MAX_SYMBOLS_PER_PACK then return nil, "UI_CML_Import_OverBudget" end
        for _, mod in ipairs(Exporter.dependenciesFor({reg},entry.pack.requiredIconMods)) do
            local wid = mod.workshopId
            if wid and wid ~= "" then
                if workshops[mod.modId] and workshops[mod.modId] ~= wid then
                    return nil, "UI_CML_ToolsIconConflict"
                end
                workshops[mod.modId] = wid
            end
            deps[#deps+1] = mod
        end
        if not packs[entry.packId] then
            packs[entry.packId] = entry
            sources[#sources+1] = snapshot(entry)
        elseif packs[entry.packId] ~= entry then return nil,"UI_CML_Export_ErrBasePackStale" end
        local copy = Exporter.cloneRegion(reg)
        copy.id = uniqueId(copy.id, used)
        if copy.id ~= reg.id then conflicts = conflicts+1 end
        regions[#regions+1] = copy
    end
    local raw, err = Json.encode(Json.object({
        schemaVersion=1, packId=id, name=Json.object({en=name,cn=name}),
        version="1.0.0", defaultEnabled=false, regions=regions,
        requiredIconMods=Exporter.dependenciesFor(regions, deps)
    }))
    if not raw then return nil, err end
    local preview, why = prepare(raw,sources)
    if preview then preview.renamed = conflicts; preview.action = "compose" end
    return preview, why
end

-- For local edits operate on the raw file, preserving untouched metadata,
-- original precision and extension fields unfamiliar to this version.
function Tools.editRegion(row, name, chinese)
    if not row then return nil,"UI_CML_ToolsSingle" end
    local entry = row.entry
    if entry.pack.guide then return nil,"UI_CML_Guide_ReadOnly" end
    if entry.source ~= "file" then return nil,"UI_CML_ToolsLocal" end
    local dto = Json.decode(entry.rawText, {maxLength=Schema.LIMITS.MAX_FILE_CHARS,maxDepth=Schema.LIMITS.MAX_JSON_DEPTH})
    if not dto or not dto.regions then return nil,"UI_CML_Export_ErrBasePackStale" end
    local updated
    for i, reg in ipairs(dto.regions) do
        if reg.id == row.regionId then
            if name then
                local old = reg.name
                local lang = chinese and "cn" or "en"
                if type(old) ~= "table" then reg.name=Json.object({cn=old,en=old}) end
                reg.name[lang]=name
            else
                if #dto.regions < 2 then return nil,"UI_CML_ToolsLast" end
                table.remove(dto.regions,i)
                dto.requiredIconMods = Exporter.dependenciesFor(dto.regions,entry.pack.requiredIconMods)
            end
            updated = true
            break
        end
    end
    if not updated then return nil,"UI_CML_Export_ErrBasePackStale" end
    dto.version = Exporter.bumpPatchVersion(entry.pack.version)
    local raw, err = Json.encode(dto)
    if not raw then return nil,err end
    local preview, why = prepare(raw,{snapshot(entry)},entry)
    if preview then
        preview.action = name and "rename" or "remove"
        preview.regionId, preview.newName = row.regionId, name
    end
    return preview, why
end

-- Apply only the numeric differences to the original JSON. An entry in
-- the runtime registry may include defaults and computed IDs absent on disk.
function Tools.styleSession(row)
    if not row or row.entry.source~="file" then return nil,"UI_CML_ToolsLocal" end
    if row.entry.pack.guide then return nil,"UI_CML_Guide_ReadOnly" end
    local ok,err=Tools.check({snapshot(row.entry)})
    if not ok then return nil,err end
    local region=row.entry.pack.regionsById[row.regionId]
    local session=region and Style.new(region.symbols)
    if not session then return nil,"UI_CML_ToolsEmpty" end
    session.row=row
    return session
end

function Tools.stylePreview(session)
    if session.pending or not Style.any(session.changes) then return nil,"UI_CML_Style_NoChange" end
    local row=session.row
    local entry=row.entry
    if entry.source~="file" then return nil,"UI_CML_ToolsLocal" end
    local dto=Json.decode(entry.rawText,{maxLength=Schema.LIMITS.MAX_FILE_CHARS,maxDepth=Schema.LIMITS.MAX_JSON_DEPTH})
    local target
    for _,reg in ipairs(dto and dto.regions or {}) do
        if reg.id==row.regionId then target=reg.symbols end
    end
    for i,fields in pairs(session.changes) do
        local dst=target and target[i]
        if not dst or dst.id~=session.base[i].id then return nil,"UI_CML_Export_ErrBasePackStale" end
        for k,v in pairs(fields) do dst[k]=v end
    end
    dto.version=Exporter.bumpPatchVersion(entry.pack.version)
    local raw,err=Json.encode(dto)
    if not raw then return nil,err end
    local preview,why=prepare(raw,{snapshot(entry)},entry)
    if preview then preview.action="style"; preview.regionId=row.regionId end
    return preview,why
end

function Tools.maintain(entry,cmd)
    if not entry or entry.source~="file" then return nil,"UI_CML_ToolsLocal" end
    if entry.pack.guide then return nil,"UI_CML_Guide_ReadOnly" end
    if cmd.session and (cmd.session.pending or Style.any(cmd.session.changes)) then
        return nil,"UI_CML_Manage_SaveFirst"
    end
    local raw,err,info=Changes.build(entry,cmd,uniqueId)
    if not raw then return nil,err end
    local preview,why=prepare(raw,{snapshot(entry)},entry)
    if preview then
        preview.action=cmd.kind
        preview.iconCheck=info.iconCheck
        preview.renamed=info.renamed
        preview.affected=info.count
    end
    return preview,why
end

return Tools
