-- A selection has two identities. The live board keeps author IDs for pairing.
-- Only the detached, portable selection is encoded. The same snapshot drives
-- the clipboard and the file preview, including their final revalidation.
local Json=require("CML_Json")
local Exporter=require("CML_PackExporter")
local Preview=require("CML_ExportPreview")
local Manager=require("CML_PackManager")
local Guide=require("CML_Guide")
local Engine=require("CML_Engine")
local MapText=require("CML_MapText")
local Links=require("CML_NoteLinks")
local Bridge=require("CML_NoteBridge")
local Sources=require("CML_MapSources")
local Mixed={}
local invalid="UI_CML_CanvasShareUI_PackChanged"
local empty="UI_CML_CanvasShareUI_Empty"
local function clean(v) return (v or ""):match("^%s*(.-)%s*$") end
local function decodedError(reason)
    if type(reason)=="string" and reason:sub(1,7)=="UI_CML_" then return reason end
    return "UI_CML_Mix_Invalid"
end
local function selectedDoc(doc,report)
    return {format=doc.format,version=doc.version,boardId=doc.boardId,revision=doc.revision,
        layers=doc.layers,items=report.selected}
end
local function records(ui,symbols,doc)
    local list,links={},{}
    local rev=Links.revision(ui)
    local lookup=false
    if rev and #symbols>0 then
        for _,item in ipairs(doc.items) do
            local link=Links.get(ui,item.id)
            if link and link.kind=="native" then lookup=true;break end
        end
    end
    local api=lookup and Engine._resolveMapSymbolsAPI(ui)
    for i,s in ipairs(symbols) do
        local rec={id="native_"..tostring(i),snapshot=s}
        if lookup then
            if not api or s.index==nil then return end
            rec.wrapper=api:getSymbolByIndex(s.index)
            if not rec.wrapper then return end
        end
        list[i]=rec
    end
    if lookup then
        if not Bridge.available(true) then return end
        links=Preview.confirmed(ui,list,doc,true)
        if not links then return end
    end
    return list,links
end
-- Only a currently verified, visible personal replacement of this exact pack
-- symbol is eligible. A new board copy or a nearby object is independent.
local function packSelection(ctx,w,mode)
    local base=ctx.region.symbols or {}
    local ix=Links.revision(w.map)
    if not ix then return base,0,{},0,0,0 end
    local st=MapText.get(w.map)
    local known,picked,seen,originals={},{},{},{}
    for _,item in ipairs(w.report.selected) do picked[item.id]=item end
    if st and st.verified and st.links==ix and st.api==Engine._resolveMapSymbolsAPI(w.map) then
        for _,src in ipairs(st.items) do
            local item=src.replaced
            if src.kind=="pack" and item and ix.byId[item.id]==item and st.live[item.id] then
                -- The render cache is only a candidate list. A stale tracker,
                -- a changed style or an unreadable symbol must keep both sides.
                local ok,current=pcall(Sources.candidate,w.map,src,st)
                if ok and current==item then known[src.key]=src end
            end
        end
    end
    local kept,merged,onlyOriginal,onlyArt,uncertain={},0,0,0,0
    for i,s in ipairs(base) do
        kept[i]=s
        local item=s.uid and ix.pack[s.uid]
        if item and (ctx.full or Exporter.containsPoint(ctx.ops,s.x,s.y)) then
            local src=known[s.uid]
            seen[item.id]=true
            if not picked[item.id] then onlyOriginal=onlyOriginal+1
            elseif not src or picked[item.id]~=item or src.replaced~=item or Json.encode(src.raw)~=Json.encode(s) then
                uncertain=uncertain+1
            elseif mode=="guide" or (mode=="simplify" and (item.kind=="text" or item.kind=="note" or item.kind=="icon")) then
                -- Keep source indexes stable for explicit conflict choices.
                kept[i]=false;merged=merged+1
                local original=Exporter.packSymbolToSnapshot(s,i)
                original.id=s.id
                originals[item.id]=original
            end
        end
    end
    for id in pairs(picked) do
        local link=Links.get(w.map,id)
        if link and link.kind=="pack" and not seen[id] then onlyArt=onlyArt+1 end
    end
    return kept,merged,originals,onlyOriginal,onlyArt,uncertain
end
-- Report only linked sides. Ordinary independent copies never count as a
-- missing counterpart. This is explanatory only and cannot authorize a merge.
function Mixed.onlyArt(w)
    local n=0
    for _,item in ipairs(w.report.selected) do
        local link=Links.get(w.map,item.id)
        if link and (link.kind=="native" or link.kind=="pack") then n=n+1 end
    end
    return n
end
local function sides(w,list,links)
    local picked,hasOriginal={},{}
    local nativeOnly,artOnly,unverified=0,0,0
    for _,item in ipairs(w.report.selected) do picked[item.id]=true end
    local ix=Links.revision(w.map)
    if not ix then return 0,0,0 end
    for _,record in ipairs(list) do
        local id=record.wrapper and ix.bySymbol[record.wrapper]
        if id then
            hasOriginal[id]=true
            if not links[id] then unverified=unverified+1
            elseif not picked[id] then nativeOnly=nativeOnly+1 end
        end
    end
    for _,item in ipairs(w.report.selected) do
        local link=Links.get(w.map,item.id)
        if link and link.kind=="native" and not hasOriginal[item.id] then
            if w.native and not Links.reference(w.map,item.id) then unverified=unverified+1
            else artOnly=artOnly+1 end
        elseif link and link.kind=="pack" and not w.regionPack then artOnly=artOnly+1 end
    end
    return nativeOnly,artOnly,unverified
end
local function dependencies(items,art)
    local all={}
    for _,v in ipairs(items) do all[#all+1]=v end
    for _,v in ipairs(art or {}) do
        if v.kind=="icon" then all[#all+1]={kind="texture",symbolId=v.symbolId} end
    end
    return all
end
local function build(ctx,w,mode,save)
    if not ctx or not w.report or not w.output or not w.doc or not ctx.valid(w) then return nil,invalid end
    local updating=save and ctx.update
    if updating and (not w.regionPack or not ctx.entry or ctx.entry.source~="file") then return nil,"UI_CML_Mix_UpdateNeedsBase" end
    if w.regionPack and (not ctx.region or not Manager.sourceIsCurrent(ctx.entry)) then return nil,invalid end
    local symbols={}
    if w.native then
        local fresh=ctx.scan()
        if not fresh then return nil,invalid end
        symbols=fresh.items
    end
    local records,links=records(w.map,symbols,w.doc)
    if not records then return nil,invalid end
    local nativeOnly,artOnly,unverified=sides(w,records,links)
    local base,count,originals
    if w.regionPack then
        local orig,art,uncertain
        base,count,originals,orig,art,uncertain=packSelection(ctx,w,mode)
        nativeOnly,artOnly,unverified=nativeOnly+orig,artOnly+art,unverified+uncertain
    end
    local doc=selectedDoc(w.doc,w.report)
    local result,why=Preview.make({mode=mode,symbols=records,transient=true,
        canvas={ui=w.map,doc=doc,linksById=links,packOriginals=originals}})
    if not result then
        if why=="text_too_long" then return nil,"UI_CML_Mix_Long" end
        return nil,decodedError(why)
    end
    local items=result.standardItems
    if mode=="standard" then
        result.merged=0
        result.skipped=#doc.items
    end
    if w.regionPack then
        local decisions={}
        for i,original in ipairs(result.originalIndices) do
            if original then decisions[i]=ctx.decisions and ctx.decisions[original] end
        end
        local merge=Exporter.mergeSymbols(base,items,{allowTruncate=false,clipBase=not updating and not ctx.full,
            ops=ctx.ops,decisionsByPlayer=decisions})
        if merge.overLimit or merge.truncated then return nil,"UI_CML_Export_ErrIncrementalOverLimit" end
        if not updating and merge.baseCount==0 and count==0 then return nil,empty end
        result.merged=result.merged+count
        result.skipped=result.skipped+(merge.skippedCount or 0)
        items=merge.items
    end
    local art=mode=="guide" and #w.output.items>0 and w.output.items or nil
    local baseGuide=updating and ctx.entry.pack.guide
    if #items==0 and not art and not baseGuide then return nil,empty end
    -- Existing guides keep every other region and all portable layer data.
    local iconItems=dependencies(items,art)
    local meta=ctx.meta(iconItems,w.regionPack,updating)
    if not meta or meta._extraIconWidErr then return nil,"UI_CML_Export_ErrExtraIconWid" end
    local rid=clean(meta.regionId)
    if not updating then
        meta.basePack,meta.targetRegionId=nil,nil
        if ctx.shareId then meta.packId=ctx.shareId end
        if w.regionPack and clean(meta.packId):lower()==ctx.entry.packId:lower() then return nil,"UI_CML_Export_SameSource" end
    elseif clean(meta.packId)~=ctx.entry.packId or rid~=ctx.region.id then
        return nil,"UI_CML_Mix_UpdateNeedsBase"
    end
    meta.multiRegions=nil
    if ctx.grouped and not w.regionPack then
        if art then return nil,"UI_CML_Mix_ChooseRegion" end
        meta.multiRegions=ctx.group(items)
    end
    if not updating and #items>0 then meta.center=Exporter.computeSelectionCenter(ctx.ops,items) end
    if art or baseGuide then
        meta.guideItems={}
        for _,v in ipairs(art or {}) do meta.guideItems[#meta.guideItems+1]=v end
        if baseGuide then
            for _,v in ipairs(baseGuide.doc.items) do meta.guideItems[#meta.guideItems+1]=v end
        end
    end
    for _,diff in ipairs(result.differences) do
        local v=diff.new
        v.x,v.y,v.minZoom,v.maxZoom=Exporter.standardBounds(v,meta.applyRecommendedMinZoom==true,meta.recommendedMinZoom)
    end
    local text,err,dto=Exporter.exportToJson(items,meta)
    if not text then return nil,decodedError(err) end
    local raw=text
    if updating and (art or baseGuide) then
        raw,err=Guide.updateRegion(ctx.entry.rawSnapshot,text,rid,art and w.output or nil,art and w.report.source or nil)
    elseif art then raw,err=Guide.encode(w.output,w.report.source,text,rid) end
    if not raw then return nil,decodedError(err) end
    local count=0
    for _,r in ipairs(dto.regions) do count=count+#r.symbols end
    local out={raw=raw,standard=text,packId=dto.packId,regionId=rid,mode=mode,save=save==true,
        update=updating==true,merged=result.merged,skipped=result.skipped,differences=result.differences,
        skippedItems=result.skippedItems or {},
        nativeCount=#symbols,artCount=art and #art or 0,boardCount=#doc.items,symbolCount=count,
        nativeOnly=nativeOnly,artOnly=artOnly,unverified=unverified,
        otherRegions=updating and (#dto.regions-1) or 0,keptGuide=baseGuide and not art or false}
    if save then
        local lock,_,status=Manager.getEditingLockStrict()
        if status=="corrupted" or status=="io_error" then return nil,"UI_CML_Mix_LockUnknown" end
        if lock and (lock.packId==dto.packId or lock.targetPackId==dto.packId) then return nil,"UI_CML_ToolsLocked" end
        local p=Manager.previewJsonImport(raw)
        if not p.ok then return nil,decodedError(p.err) end
        if p.overBudget then return nil,"UI_CML_Import_OverBudget" end
        if p.conflictType=="api_conflict" then return nil,"UI_CML_Import_ApiConflict" end
        if updating and (p.existingRawText~=ctx.entry.rawSnapshot or p.existingFilename~=ctx.entry.sourceId) then return nil,invalid end
        out.overwrite=p.conflictType=="overwrite_file"
        out.filename,out.previous=p.existingFilename,p.existingRawText
        out.previousArt,out.totalArt=p.previousCanvasCount or 0,p.canvasCount or 0
        out.previousRegions=p.previousPack and #p.previousPack.regions or 0
        out.previousSymbols=p.previousPack and p.previousPack.symbolCount or 0
    end
    return out
end
function Mixed.preview(ctx,w,mode,save)
    if mode~="guide" and mode~="standard" and mode~="simplify" then return nil,invalid end
    local ok,out,why=pcall(build,ctx,w,mode,save)
    if ok then return out,why end
    return nil,invalid
end
function Mixed.confirm(ctx,w,frozen)
    if not frozen then return nil,invalid end
    local current,why=Mixed.preview(ctx,w,frozen.mode,frozen.save)
    if not current then return nil,why end
    if current.raw~=frozen.raw or current.previous~=frozen.previous or current.filename~=frozen.filename
        or current.overwrite~=frozen.overwrite or current.merged~=frozen.merged or current.skipped~=frozen.skipped
        or current.nativeOnly~=frozen.nativeOnly or current.artOnly~=frozen.artOnly or current.unverified~=frozen.unverified
        or current.update~=frozen.update
        or Json.encode(current.differences)~=Json.encode(frozen.differences)
        or Json.encode(current.skippedItems or {})~=Json.encode(frozen.skippedItems or {}) then return nil,invalid end
    if not frozen.save then return frozen.raw end
    local ok,err=Manager.importFromJson(frozen.raw,{allowOverwrite=frozen.overwrite,
        expectedFilename=frozen.filename,expectedOriginalRaw=frozen.previous})
    if not ok then return nil,decodedError(err) end
    return true
end
-- Standard-only clicks retain an existing guide when updating a region.
function Mixed.standard(items,meta,entry)
    local keep=entry and meta.basePack and entry.pack.guide
    if keep and (clean(meta.packId)~=entry.packId or clean(meta.regionId)~=meta.targetRegionId) then
        return nil,"UI_CML_Mix_UpdateNeedsBase"
    end
    if keep then meta.guideItems=entry.pack.guide.doc.items end
    local raw,why=Exporter.exportToJson(items,meta)
    if not raw or not keep then return raw,why end
    if not Manager.sourceIsCurrent(entry) then return nil,"UI_CML_Export_ErrBasePackStale" end
    return Guide.updateRegion(entry.rawSnapshot,raw,clean(meta.regionId))
end
return Mixed
