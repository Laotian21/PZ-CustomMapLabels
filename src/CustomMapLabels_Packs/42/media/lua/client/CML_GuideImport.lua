-- Common clipboard boundary. Hold the exact bytes and the displayed target
-- snapshot until confirmation. No installation or personal import on paste.
local Guide=require("CML_Guide")
local Manager=require("CML_PackManager")
local Changes=require("CML_PackChanges")
local ModIndex=require("CML_ModIndex")
local Json=require("CML_Json")
local Import={}
local function key(why,fallback)
    if type(why)=="string" and why:sub(1,7)=="UI_CML_" then return why end
    return fallback
end
function Import.preview(raw)
    if type(raw)~="string" or raw=="" then return nil,"UI_CML_Guide_Invalid" end
    if Json.IS_UTF16_STRING then
        if string.byte(raw,1)==0xFEFF then raw=raw:sub(2) end
    elseif raw:sub(1,3)=="\239\187\191" then raw=raw:sub(4) end
    local input,why=Guide.identify(raw)
    if not input then return nil,key(why,"UI_CML_Guide_Invalid") end
    input.original=raw
    if not input.raw then return input end
    local p=Manager.previewJsonImport(input.raw)
    if not p.ok then input.error=key(p.err,"UI_CML_Guide_Unavailable");return input end
    p.diff=Changes.diff(p.previousPack,p.pack)
    if not p.diff then input.error="UI_CML_Guide_Invalid";return input end
    p.previousPack=nil
    local index=ModIndex.buildFromGame()
    p.inactive=0
    for _,region in ipairs(p.pack.regions) do
        if region.scope.type=="mod" and not ModIndex.isAnyActivated(region.scope.modIds,index) then p.inactive=p.inactive+1 end
    end
    local lock,_,status=Manager.getEditingLockStrict()
    if status=="corrupted" or status=="io_error" or (lock and (lock.packId==p.packId or lock.targetPackId==p.packId)) then
        p.blocked="UI_CML_ToolsLocked"
    elseif p.overBudget then p.blocked="UI_CML_Import_OverBudget"
    elseif p.conflictType=="api_conflict" then p.blocked="UI_CML_Import_ApiConflict" end
    p.inputRaw=input.raw
    p.pasteKind=input.kind
    p.personalText=input.decoded and raw or nil
    input.preview=p
    return input
end
function Import.install(raw,p)
    if not p or not p.ok or p.blocked then return false,p and p.blocked or "UI_CML_Guide_Invalid" end
    if p.pasteKind and p.inputRaw~=raw then return false,"UI_CML_Guide_Recheck" end
    local overwrite=p.conflictType=="overwrite_file"
    local ok,err,_,filename=Manager.importFromJson(raw,{
        allowOverwrite=overwrite,expectedFilename=overwrite and p.existingFilename or nil,
        expectedOriginalRaw=overwrite and p.existingRawText or nil,
    })
    if not ok and p.pasteKind then
        err=key(err,"UI_CML_Guide_InstallFailed")
    end
    return ok,err,filename
end
-- Scope a personal copy to this region. Preserve provenance and only groups
-- whose complete membership travelled with the selection.
function Import.personalRegion(entry,rid)
    if not entry or not Manager.sourceIsCurrent({packId=entry.packId,source=entry.source,sourceId=entry.sourceId,
        generation=entry.generation,rawSnapshot=entry.rawText}) then return nil,"UI_CML_Guide_Recheck" end
    local g=entry.pack and entry.pack.guide
    if not g then return nil,"UI_CML_Guide_Invalid" end
    local Model=require("CML_CanvasModel")
    local doc=Model.clone(g.doc)
    doc.items=Json.array()
    local src=g.source and {boardId=g.source.boardId,revision=g.source.revision,items=Json.array()}
    local selected={}
    for i,v in ipairs(g.doc.items) do
        if g.regionByItem[v.id]==rid then
            selected[v.id]=true
            doc.items[#doc.items+1]=v
            if src then src.items[#src.items+1]=g.source.items[i] end
        end
    end
    if #doc.items==0 then return nil,"UI_CML_Guide_ReadOnly" end
    for _,group in ipairs(g.groups or {}) do
        local complete=true
        for _,id in ipairs(group.members) do if not selected[id] then complete=false;break end end
        if complete and src then
            src.groups=src.groups or Json.array()
            src.groups[#src.groups+1]={id="g"..tostring(#src.groups+1),members=group.members}
        end
    end
    local raw=require("CML_CanvasExport").encode(doc,src)
    if not raw then return nil,"UI_CML_Guide_Invalid" end
    return raw
end
return Import
