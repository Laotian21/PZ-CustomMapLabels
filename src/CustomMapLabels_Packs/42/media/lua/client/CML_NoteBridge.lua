-- Explicit source picking and reversible local associations. The source APIs
-- are read-only here. This module never changes visibility or a native symbol.
local Engine=require("CML_Engine")
local Exporter=require("CML_PackExporter")
local Packs=require("CML_PackManager")
local Model=require("CML_CanvasModel")
local Json=require("CML_Json")
local Links=require("CML_NoteLinks")
local Bridge={}
local function available(refresh)
    local status=Packs.getEditingLockStatus(refresh)
    return status=="missing" or (status=="ok" and not Packs.getCurrentEditingLockSummary())
end
function Bridge.available(refresh)
    local ok,ready=pcall(available,refresh)
    return ok and ready==true
end
local function read(api,sym)
    if not sym then return end
    local isText=type(sym.isText)=="function" and sym:isText()==true
    local isTexture=type(sym.isTexture)=="function" and sym:isTexture()==true
    if not isText and not isTexture then return end
    local key=isText and sym:getUntranslatedText() or nil
    if isText and key~=nil and key~="" then return end
    local snap=Exporter.extractSymbolSnapshot(api,sym,0,{keepRawColor=true,includeShared=false})
    if not snap or (snap.kind=="text" and not snap.text:find("%S")) then return end
    -- The exporter rounds to standard-pack precision. Compare the actual
    -- native values before granting a local replacement or a write.
    snap.index=nil
    snap.x,snap.y=sym:getWorldX(),sym:getWorldY()
    snap.scale,snap.rotation=sym:getScale(),sym:getRotation()
    snap.anchorX,snap.anchorY=sym:getAnchorX(),sym:getAnchorY()
    snap.minZoom,snap.maxZoom=sym:getMinZoom(),sym:getMaxZoom()
    if isText then snap.layerID=sym:getLayerID() end
    local stamp=Json.encode(snap)
    if not stamp then return end
    return {kind=isTexture and "native_icon" or "native",api=api,sym=sym,key=stamp,stamp=stamp,snapshot=snap,title=snap.text or snap.symbolId}
end
function Bridge.readNative(api,sym)
    local ok,record=pcall(read,api,sym)
    if ok then return record end
end
-- A changed cohort of co-located notes invalidates the player's last pick,
-- even when the old symbol wrapper and its text are still present.
local function cohort(u,source)
    local api=Engine._resolveMapSymbolsAPI(u)
    if not api or source.api~=api then return end
    local snap=source.snapshot
    local n=api:getSymbolCount()
    local list,found={},false
    for i=0,n-1 do
        local sym=api:getSymbolByIndex(i)
        if sym:isUserDefined() and (sym:isText() or sym:isTexture()) and sym:getWorldX()==snap.x and sym:getWorldY()==snap.y and sym:isShared()==false then
            local record=read(api,sym)
            if not record then return end
            if record.stamp==source.stamp then
                if found or sym~=source.sym then return end
                found=true
            end
            list[#list+1]={sym=sym,stamp=record.stamp}
        end
    end
    if found and n==api:getSymbolCount() then return list end
end
function Bridge.cohort(u,source)
    local ok,list=pcall(cohort,u,source)
    if ok then return list end
end
function Bridge.sameCohort(a,b)
    if not a or not b or #a~=#b then return false end
    for i,r in ipairs(a) do if b[i].sym~=r.sym or b[i].stamp~=r.stamp then return false end end
    return true
end
local function collect(u,filter,x,y,wanted)
    local sources=require("CML_MapSources")
    local rows=sources.collect(u,x,y,wanted)
    local api=Engine._resolveMapSymbolsAPI(u)
    local out={}
    for _,r in ipairs(rows or {}) do
        if filter(r) then
            local src=r
            if r.kind=="native" or r.kind=="native_icon" then
                src=Bridge.readNative(api,r.sym)
                if src then
                    local snap=Model.clone(src.snapshot);snap.sym=r.sym
                    src.item=sources.toItem(u,snap)
                    src.cohort=Bridge.cohort(u,src)
                end
            end
            if src and src.item and src.key and src.stamp then out[#out+1]=src end
        end
    end
    return out
end
function Bridge.hits(u,x,y)
    if not Bridge.available(true) then return nil,"Editing" end
    local ok,list=pcall(collect,u,function(r)
        return r.x1 and r.x2 and r.y1 and r.y2 and x>=r.x1-3 and x<=r.x2+3 and y>=r.y1-3 and y<=r.y2+3
    end,x,y)
    if not ok or #list==0 then return nil,"Miss" end
    return list
end
local function refresh(u,chosen,copy)
    local ok,rows=pcall(collect,u,function(r)
        if chosen.kind=="native" or chosen.kind=="native_icon" then return r.kind==chosen.kind and r.sym==chosen.sym end
        return r.kind==chosen.kind and r.key==chosen.key
    end,nil,nil,chosen)
    if not ok or not rows[1] or (#rows~=1 and not copy) then return end
    for _,r in ipairs(rows) do
        if r.stamp==chosen.stamp and r.key==chosen.key and ((r.kind~="native" and r.kind~="native_icon") or
            (r.api==chosen.api and (copy or Bridge.sameCohort(chosen.cohort,r.cohort)))) then return r end
    end
end
local function ready(state)
    return state:validateContext() and not state.controller.gesture and not state.conflict
end
local function finish(state)
    state.pick,state.notePick,state.multi,state.tool=nil,nil,false,"select"
    state:changed();Engine.markDirty(false)
    return true
end
function Bridge.unlink(state)
    local c=state.controller
    local item=c:selected()
    if not ready(state) or c:selectionCount()~=1 or not c:canEditItem(item) or not Links.get(state.ui,item.id) then return false,"Changed" end
    if not c:updateSelected({}) then return false,"Layer" end
    Links.unlink(state,item)
    return finish(state)
end
function Bridge.take(state,chosen,action,expected)
    if not chosen or not ready(state) then return false,"Changed" end
    if not Bridge.available(true) then return false,"Editing" end
    local c,u=state.controller,state.ui
    local copy=action=="copy"
    local r=refresh(u,chosen,copy)
    if not r then return false,"Changed" end
    if not copy and not Links.accepts(r) then return false,"Changed" end
    local old=Links.find(u,r.kind,r.key)
    if not copy and old and old~=expected then return false,"Taken" end
    if action=="relink" then
        local item=c:selected()
        local v=item and Links.get(u,item.id)
        if not expected or expected~=item or c:selectionCount()~=1 or not v or v.kind~=r.kind
            or (v.kind~="native" and v.key~=r.key) or (v.kind=="native" and item.kind~="text" and item.kind~="note") then
            return false,"Changed"
        end
        if not c:updateSelected({}) then return false,"Layer" end
    elseif action=="replace" or copy then
        local draft=Model.clone(r.item)
        draft.id,draft.layerId,draft.generation,draft.groupId,draft.locked,draft.revision=nil,nil,nil,nil,nil,nil
        if not c:create(draft) then return false,"Layer" end
    else return false,"Changed" end
    if not copy then
        if not Links.bind(state,c:selected(),r) then c:undoOnce();return false,"Changed" end
        if r.kind=="native" or r.kind=="native_icon" then
            local ref=Links.reference(u,c.selectedId)
            ref.cohort=r.cohort
        end
    end
    return finish(state)
end
return Bridge
