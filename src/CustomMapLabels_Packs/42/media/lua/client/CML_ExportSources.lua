-- Per-selection choices. This is a view of the frozen scope, never an
-- authorization to include an unchecked source or expand a selection.
local Export=require("CML_CanvasExport")
local Exporter=require("CML_PackExporter")
local Manager=require("CML_PackManager")
local Json=require("CML_Json")
local Migration=require("CML_NativeMigration")
local Sources={}
function Sources.get(session)
    if not session.exportSources then
        session.exportSources={native=true,canvas=true,pack=false,postStrategy="handoff",counts={native=0,canvas=0,pack=0}}
    end
    return session.exportSources
end
function Sources.setPostStrategy(session, strategy)
    if strategy~="handoff" and strategy~="hide" and strategy~="copy" then return false end
    Sources.get(session).postStrategy=strategy
    return true
end
function Sources.postExport(session, items, opts)
    local s=Sources.get(session); opts=opts or {}
    if opts.copyOnly==true or s.postStrategy=="copy" or type(items)~="table" or #items==0 then return true,"copy" end
    if s.postStrategy=="hide" then
        if opts.hide then return opts.hide(items),"hide" end
        if opts.packId and type(Manager.setHistoricalDuplicateHidden)=="function" then
            local ok,err=Manager.setHistoricalDuplicateHidden(opts.packId,true,{saveKey=opts.saveHash})
            return ok,"hide",err
        end
        return false,"hide callback unavailable"
    end
    if opts.verified~=true and opts.packSaved~=true then return false,"handoff requires verified pack save" end
    if opts.packId and type(Manager.isPackEnabled)=="function" and Manager.isPackEnabled(opts.packId)~=true then
        return false,"handoff requires enabled target pack"
    end
    if opts.mapUI and opts.symAPI then
        return Migration.archiveAndClean(opts.mapUI,opts.symAPI,items,{saveHash=opts.saveHash,batchId=opts.batchId,targetKind=opts.targetKind or "pack",targetId=opts.targetId}),"handoff"
    end
    return Migration.begin(items,opts),"handoff"
end
function Sources.strategyLabels()
    return {handoff="UI_CML_Export_Post_Handoff",hide="UI_CML_Export_Post_Hide",copy="UI_CML_Export_Post_Copy"}
end
function Sources.region(s,entries)
    local first,region=1,1
    for i,e in ipairs(entries) do if e.packId==s.packId then first=i;break end end
    local entry=entries[first]
    local regions=entry and entry.pack and entry.pack.regions or {}
    for i,r in ipairs(regions) do if r.id==s.regionId then region=i;break end end
    return entry,regions[region],first,region
end
function Sources.count(region,ops)
    local n=0
    for _,v in ipairs(region and region.symbols or {}) do
        if not ops or Exporter.containsPoint(ops,v.x,v.y) then n=n+1 end
    end
    return n
end
function Sources.sync(s,entry,region,ops)
    s.packId,s.regionId=entry and entry.packId,region and region.id
    s.counts.pack=Sources.count(region,ops)
    s.label=region and (s.packId.." / "..s.regionId) or nil
end
function Sources.update(map,session,force)
    local s=Sources.get(session)
    if session.exportModal or session.sharing then return s end
    local runtime=map._cmlCanvasRuntime
    local doc=runtime and runtime.controller and runtime.controller.doc
    local scan=session.cachedScan
    s.counts.native=scan and (scan.exportedCount or #(scan.items or {})) or 0
    s.pending=scan and scan.pending
    if force or session.revision~=s.revision or s.doc~=doc or (doc and s.docRevision~=doc.revision) then
        s.doc,s.docRevision,s.revision=doc,doc and doc.revision,session.revision
        local ops=session.ops or {}
        local has=#ops>0
        local r=has and doc and Export.inspect(doc,{ops=ops})
        s.canvasSelected=r and r.selected or {}
        s.counts.canvas=#s.canvasSelected
        s.crossed=r and #r.crossed or 0
        local e,region=Sources.region(s,Manager.getPacks() or {})
        Sources.sync(s,e,region,ops)
        if not has then s.counts.pack=0 end
    end
    return s
end
function Sources.total(s)
    return (s.native and s.counts.native or 0)+(s.canvas and s.counts.canvas or 0)+(s.pack and s.counts.pack or 0)
end
function Sources.included(s)
    local out={}
    if s.native then out.native=true end
    if s.canvas then out.canvas=true end
    if s.pack then out.pack=true end
    return out
end
function Sources.mode(s,canvasCount,force,asGuide)
    local board=s.canvas and canvasCount>0
    local other=s.native and s.counts.native>0 or s.pack and s.counts.pack>0
    if not board then return other and "standard" or "empty" end
    if force then return "simplify" end
    return (other or asGuide) and "guide" or "board"
end
function Sources.signature(s)
    return Json.encode({native=s.native,canvas=s.canvas,pack=s.pack,packId=s.packId,regionId=s.regionId})
end
-- Include dormant, hidden and pending edge objects in the validation token.
-- Their membership can change without altering the old selected array.
function Sources.snapshot(w)
    return Json.encode({items=w.doc.items,layers=w.doc.layers,layersOn=w.layers,
        crossing=w.crossing,groups=w.completeGroups,origin=w.origin,selected=w.selectedOnly,full=w.full})
end
return Sources
