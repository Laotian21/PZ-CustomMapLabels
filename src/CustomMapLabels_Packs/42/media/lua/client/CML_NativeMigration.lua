-- Reversible native-symbol migration journal.
-- The transaction intentionally has only pending, cleaned and partial states.
local Json = require("CML_Json")
local Storage = require("CML_Storage")
local Migration = { _backend = nil, _known = {} }

local function saveHash()
    local ok, c = pcall(function()
        local Coverage = require("CML_CoverageStore")
        return Coverage.context and Coverage.context() or nil
    end)
    if ok and type(c) == "table" and type(c.file) == "string" and c.file ~= "" then return c.file end
    return "default"
end
local function safePart(v)
    return tostring(v or ""):gsub("[^A-Za-z0-9_%-]", "_"):sub(1,96)
end
local function path(save,batch) return "migrations/"..safePart(save).."/"..safePart(batch)..".json" end
local function backend()
    if Migration._backend then return Migration._backend end
    return {
        read=function(p) return Storage.migrationFile(p) end,
        write=function(p,raw) local ok=Storage.migrationFile(p,raw); return ok ~= nil and ok ~= false end,
        delete=function(p)
            local s=type(getModStorage) == "function" and getModStorage() or nil
            if s and s.delete then return s:delete(p) ~= false end
            if Migration._backend and Migration._backend.migrations then
                Migration._backend.migrations[p]=nil
                return true
            end
            return false
        end,
        listMigrations=function(save)
            local files=Storage.listMigrationFiles(save); local out={}
            for _,p in ipairs(files or {}) do
                local raw=Storage.migrationFile(p); local j=raw and Json.decode(raw)
                if j then out[#out+1]=j end
            end
            return out
        end,
    }
end
function Migration.setBackend(b) Migration._backend=b;Migration._known={} end
local function writeJournal(j)
    local b=backend(); if not b then return false,"storage unavailable" end
    local raw=Json.encode(j); if not raw then return false,"journal encode failed" end
    if not b.write(j.path,raw) then return false,"journal write failed" end
    local verify=b.read(j.path); local decoded=verify and Json.decode(verify)
    if not decoded or #decoded.items~=#j.items then return false,"journal readback failed" end
    for i,item in ipairs(j.items) do
        if tostring(decoded.items[i].id or "")~=tostring(item.id or "") then return false,"journal identity mismatch" end
    end
    Migration._known[j.path]=j
    return true
end
function Migration.begin(items, opts)
    opts=opts or {}; if type(items)~="table" or #items==0 then return false,"no migration items" end
    local batch=safePart(opts.batchId or tostring(getTimestampMs and getTimestampMs() or os and os.time and os.time() or 0))
    local j={version=1,status="pending",saveHash=safePart(opts.saveHash or saveHash()),batchId=batch,
        createdAt=opts.createdAt or (getTimestampMs and getTimestampMs() or 0),targetKind=opts.targetKind,targetId=opts.targetId,
        path=path(opts.saveHash or saveHash(),batch),items={}}
    for i,item in ipairs(items) do
        if type(item)~="table" or item.id==nil then return false,"invalid migration item" end
        j.items[i]={id=item.id,kind=item.kind,symbolId=item.symbolId,text=item.text,x=item.x,y=item.y,
            r=item.r,g=item.g,b=item.b,a=item.a,scale=item.scale,rotation=item.rotation,anchorX=item.anchorX,anchorY=item.anchorY,
            matchPerspective=item.matchPerspective,applyZoom=item.applyZoom,minZoom=item.minZoom,maxZoom=item.maxZoom,layerID=item.layerID,
            snapshot=item.snapshot}
    end
    local ok,err=writeJournal(j); if not ok then return false,err end
    local removed={}
    for i=#items,1,-1 do
        local item=items[i]; local fn=opts.remove or item.remove
        local callOk, result = false, false
        if type(fn)=="function" then callOk, result = pcall(fn,item) end
        local good = callOk and result ~= false
        if not good then
            j.status="partial"; j.removed=removed; writeJournal(j)
            return false,"native removal incomplete",j
        end
        removed[#removed+1]=item.id
    end
    j.status="cleaned"; j.removed=removed
    local finalized,finalErr=writeJournal(j)
    if not finalized then return false,finalErr or "journal finalize failed",j end
    return true,j
end
function Migration.read(save,batch)
    local b=backend(); if not b then return nil end
    local p=path(save or saveHash(),batch); local raw=b.read(p); return raw and Json.decode(raw) or nil
end
function Migration.restore(journal, restore)
    if type(journal)~="table" or type(journal.items)~="table" or type(restore)~="function" then return false,"invalid migration journal" end
    for i=#journal.items,1,-1 do
        local item=journal.items[i]; local ok=pcall(restore,item)
        if not ok then return false,"restore incomplete" end
    end
    journal.status="restored"; local b=backend(); if b and journal.path then b.write(journal.path,Json.encode(journal)) end
    return true
end

-- B42 bridge. This keeps the old begin/restore contract while adding the
-- explicit archive transaction used by export and takeover UI.
local function cloneValue(v)
    if type(v)~="table" then return v end
    local out={}
    if Json.getContainerType and Json.getContainerType(v)=="array" then Json.array(out) end
    for k,x in pairs(v) do out[k]=cloneValue(x) end
    return out
end
local function nativePrivate(sym)
    local function call(name,default)
        local fn=sym and sym[name]; if type(fn)~="function" then return default end
        local ok,v=pcall(fn,sym); if ok then return v end; return default
    end
    return call("isUserDefined",false)==true and call("isShared",true)==false
end
local function nativeSnapshot(api,sym,index)
    local ok,Exporter=pcall(require,"CML_PackExporter")
    if ok and Exporter and Exporter.extractSymbolSnapshot then
        local good,v=pcall(Exporter.extractSymbolSnapshot,api,sym,index or 0,{keepRawColor=true,includeShared=true})
        if good and type(v)=="table" then return cloneValue(v) end
    end
end

local function setNative(api, sym, name, value, ...)
    if value == nil then return true end
    local fn=sym and sym["set"..name]
    if type(fn)=="function" then
        local ok=pcall(fn,sym,value,...)
        if ok then return true end
    end
    if api and type(api["set"..name])=="function" then
        local ok=pcall(api["set"..name],api,sym,value,...)
        if ok then return true end
    end
    return false
end
local function applyNativeSnapshot(api, sym, item)
    if not sym then return false end
    if type(sym.setUserDefined)=="function" then pcall(sym.setUserDefined,sym,true) end
    local okEng,Engine=pcall(require,"CML_Engine")
    if okEng and Engine and type(Engine.applySymbolProps)=="function" then
        local ok=pcall(Engine.applySymbolProps,sym,{
            x=item.x,y=item.y,
            r=item.r or 0,g=item.g or 0,b=item.b or 0,a=item.a==nil and 1 or item.a,
            scale=item.scale or 1,rotation=item.rotation or 0,
            anchorX=item.anchorX==nil and .5 or item.anchorX,
            anchorY=item.anchorY==nil and .5 or item.anchorY,
            matchPerspective=item.matchPerspective==true,
            applyZoom=item.applyZoom~=false,
            minZoom=item.minZoom or 0,maxZoom=item.maxZoom==nil and 24 or item.maxZoom,
            userDefined=true,
        })
        if ok then return true end
    end
    setNative(api,sym,"X",item.x); setNative(api,sym,"Y",item.y)
    if item.r~=nil then
        if not setNative(api,sym,"RGBA",item.r,item.g or 0,item.b or 0,item.a==nil and 1 or item.a)
            and not setNative(api,sym,"Color",item.r,item.g or 0,item.b or 0,item.a==nil and 1 or item.a) then
            setNative(api,sym,"Color",{r=item.r,g=item.g or 0,b=item.b or 0,a=item.a==nil and 1 or item.a})
        end
    end
    setNative(api,sym,"Scale",item.scale); setNative(api,sym,"Rotation",item.rotation)
    setNative(api,sym,"AnchorX",item.anchorX); setNative(api,sym,"AnchorY",item.anchorY)
    setNative(api,sym,"MatchPerspective",item.matchPerspective)
    setNative(api,sym,"ApplyZoom",item.applyZoom); setNative(api,sym,"MinZoom",item.minZoom); setNative(api,sym,"MaxZoom",item.maxZoom)
    setNative(api,sym,"LayerID",item.layerID)
    return true
end
local function resolveLiveIndex(symAPI, ref)
    if not symAPI or type(symAPI.getSymbolCount)~="function" or type(symAPI.getSymbolByIndex)~="function" then
        return ref.index
    end
    local idx=ref.index
    if type(idx)=="number" and idx>=0 and idx<symAPI:getSymbolCount() then
        local ok,at=pcall(symAPI.getSymbolByIndex,symAPI,idx)
        if ok and (not ref.sym or at==ref.sym) then return idx end
    end
    if ref.sym then
        for i=symAPI:getSymbolCount()-1,0,-1 do
            local ok,at=pcall(symAPI.getSymbolByIndex,symAPI,i)
            if ok and at==ref.sym then return i end
        end
    end
    return nil
end
function Migration.archiveAndClean(mapUI,symAPI,matchedRefs,meta)
    if type(matchedRefs)~="table" or #matchedRefs==0 then return false,"no migration items" end
    meta=meta or {}; local items={}
    local seenSyms={}
    for n,ref in ipairs(matchedRefs) do
        local idx=ref.index; local sym=ref.sym or ref.symbol
        if not sym and type(idx)=="number" and symAPI and symAPI.getSymbolByIndex then sym=symAPI:getSymbolByIndex(idx) end
        if not sym or not nativePrivate(sym) then return false,"shared or non-user symbol" end
        if not seenSyms[sym] then
            seenSyms[sym]=true
            local liveIdx=resolveLiveIndex(symAPI,{index=idx,sym=sym})
            local snap=ref.snapshot or nativeSnapshot(symAPI,sym,liveIdx or idx)
            if not snap then return false,"native snapshot unavailable" end
            items[#items+1]={id=ref.id or ("native_"..tostring(liveIdx or idx or n)),index=liveIdx or idx,sym=sym,snapshot=snap,
                remove=ref.remove,
                kind=snap.kind,text=snap.text,symbolId=snap.symbolId,x=snap.x,y=snap.y,r=snap.r,g=snap.g,b=snap.b,a=snap.a,
                scale=snap.scale,rotation=snap.rotation,anchorX=snap.anchorX,anchorY=snap.anchorY,
                matchPerspective=snap.matchPerspective,applyZoom=snap.applyZoom,minZoom=snap.minZoom,maxZoom=snap.maxZoom,layerID=snap.layerID}
        end
    end
    -- Sort ascending by symbol index so Migration.begin's reverse loop removes
    -- strictly highest-index-first without shifting remaining targets.
    table.sort(items,function(a,b) return (tonumber(a.index) or -1) < (tonumber(b.index) or -1) end)
    -- A prior duplicate-suppression lease must not block the native removal.
    -- Releasing it restores visibility before the transaction writes its journal.
    if mapUI then
        local okText,MapText=pcall(require,"CML_MapText")
        if okText and MapText and type(MapText.release)=="function" then pcall(MapText.release) end
    end
    local function remove(ref)
        if type(ref.remove)=="function" then return ref.remove(ref) end
        if symAPI and type(symAPI.removeSymbolByIndex)=="function" then
            local liveIdx=resolveLiveIndex(symAPI,ref)
            if type(liveIdx)=="number" then
                local ok,result=pcall(symAPI.removeSymbolByIndex,symAPI,liveIdx)
                return ok and result~=false
            end
        end
        return false
    end
    local ok,j=Migration.begin(items,{saveHash=meta.saveHash,batchId=meta.batchId,targetKind=meta.targetKind,targetId=meta.targetId,remove=remove})
    if ok then
        if mapUI and mapUI.syncItemFields then pcall(mapUI.syncItemFields,mapUI) end
        local good,Engine=pcall(require,"CML_Engine");if good and Engine.markDirty then Engine.markDirty(false) end
    end
    return ok,j
end
function Migration.listBackups(save,filter)
    local b=Migration._backend or backend(); if not b then return {} end
    filter=filter or {}; local out={}
    local wantedSave=save or filter.saveHash
    for p,j in pairs(Migration._known) do
        if (not wantedSave or j.saveHash==safePart(wantedSave))
            and (not filter.targetKind or j.targetKind==filter.targetKind)
            and (not filter.targetId or j.targetId==filter.targetId) then
            out[#out+1]=j
        end
    end
    if type(b.migrations)=="table" then
        for _,raw in pairs(b.migrations) do
            local j=type(raw)=="string" and Json.decode(raw) or raw
            if j and (not wantedSave or j.saveHash==safePart(wantedSave))
                and (not filter.targetKind or j.targetKind==filter.targetKind)
                and (not filter.targetId or j.targetId==filter.targetId) then out[#out+1]=j end
        end
    elseif type(b.listMigrations)=="function" then
        local ok,list=pcall(b.listMigrations,wantedSave);if ok then
            for _,j in ipairs(list or {}) do
                if (not wantedSave or j.saveHash==safePart(wantedSave))
                    and (not filter.targetKind or j.targetKind==filter.targetKind)
                    and (not filter.targetId or j.targetId==filter.targetId) then out[#out+1]=j end
            end
        end
    end
    local unique,seen={},{}
    for _,j in ipairs(out) do
        local key=tostring(j.path or j.batchId)
        if not seen[key] then seen[key]=true;unique[#unique+1]=j end
    end
    table.sort(unique,function(a,c) return tostring(a.createdAt or a.batchId)<tostring(c.createdAt or c.batchId) end)
    return unique
end
local function sameNative(api,item)
    if not api or type(api.getSymbolCount)~="function" then return false end
    for i=0,api:getSymbolCount()-1 do
        local sym=api:getSymbolByIndex(i);local snap=sym and nativeSnapshot(api,sym,i)
        if snap and snap.kind==item.kind
            and type(snap.x)=="number" and type(item.x)=="number" and math.abs(snap.x-item.x)<=0.01
            and type(snap.y)=="number" and type(item.y)=="number" and math.abs(snap.y-item.y)<=0.01
            and (snap.text or "")==(item.text or "") and (snap.symbolId or "")==(item.symbolId or "") then return true end
    end
    return false
end
local function createNative(api,item)
    if not api then return nil end
    if item.kind=="text" then
        if type(api.addTranslatedText)=="function" then
            local layer=item.layerID or "text-note"
            local ok,sym=pcall(api.addTranslatedText,api,item.text or "",layer,item.x,item.y)
            if ok and sym then return sym end
        end
        if type(api.addTextSymbol)=="function" then
            local ok,sym=pcall(api.addTextSymbol,api,item.text or "",item.x,item.y)
            if ok and sym then return sym end
        end
    else
        if type(api.addTexture)=="function" then
            local ok,sym=pcall(api.addTexture,api,item.symbolId,item.x,item.y)
            if ok and sym then return sym end
        end
        if type(api.addTextureSymbol)=="function" then
            local ok,sym=pcall(api.addTextureSymbol,api,item.symbolId,item.x,item.y)
            if ok and sym then return sym end
        end
    end
end
function Migration.restoreBackup(mapUI,symAPI,batchId,opts)
    opts=opts or {}; local journal=batchId
    if type(batchId)~="table" then
        local b=Migration._backend or backend()
        local p=path(opts.saveHash or saveHash(),batchId)
        local raw=b and b.read and b.read(p)
        journal=raw and Json.decode(raw)
    end
    if not journal or type(journal.items)~="table" then return false,"backup not found" end
    local restored=0
    for _,item in ipairs(journal.items) do
        if not sameNative(symAPI,item) then
            local ok
            if type(opts.restore)=="function" then
                local callOk,result=pcall(opts.restore,item);ok=callOk and result~=false
            else
                local sym=createNative(symAPI,item)
                ok=sym~=nil and applyNativeSnapshot(symAPI,sym,item)
            end
            if not ok then return false,"restore incomplete" end
            restored=restored+1
        end
    end
    journal.status="restored";journal.restoredCount=restored
    local b=Migration._backend or backend()
    if b and type(b.write)=="function" and journal.path then
        if not b.write(journal.path,Json.encode(journal)) then return false,"backup status write failed" end
    end
    local good,Engine=pcall(require,"CML_Engine");if good and Engine.markDirty then Engine.markDirty(false) end
    return true,journal
end

-- Import already validated native bridge records into the active personal
-- canvas.  This helper is deliberately UI-neutral so the selection toolbar
-- and the canvas "more" menu share the same transaction.
function Migration.importToCanvas(state, refs, mode, opts)
    if type(state)~="table" or not state.controller or type(refs)~="table" or #refs==0 then
        return false,"no native markers"
    end
    mode=mode or "move"; opts=opts or {}
    if mode~="move" and mode~="keep" then return false,"invalid import mode" end
    local Links
    if mode=="keep" then Links=require("CML_NoteLinks") end
    local created={}
    for _,ref in ipairs(refs) do
        local snap=ref.snapshot or (ref.item and ref.item.snapshot)
        local draft=ref.item and cloneValue(ref.item) or nil
        if not draft and snap then
            local ink={r=snap.r or 0,g=snap.g or 0,b=snap.b or 0,a=snap.a==nil and 1 or snap.a}
            draft={kind=snap.kind=="texture" and "icon" or "text",x=snap.x,y=snap.y,
                style={ink=ink,scale=snap.scale or 1,rotation=snap.rotation or 0,
                    anchorX=snap.anchorX==nil and .5 or snap.anchorX,anchorY=snap.anchorY==nil and .5 or snap.anchorY,
                    matchPerspective=snap.matchPerspective==true,fixedSize=snap.applyZoom==false,
                    minZoom=snap.minZoom or 0,maxZoom=snap.maxZoom or 24},
                layerId=opts.layerId or "default"}
            if draft.kind=="icon" then draft.symbolId=snap.symbolId else draft.text=snap.text or "" end
        end
        if type(draft)~="table" then return false,"native marker has no canvas representation" end
        draft.id=nil;draft.generation=nil;draft.locked=nil;draft.groupId=nil
        local ok,id=state.controller:create(draft)
        if not ok then return false,"canvas import failed" end
        local item=state.controller.doc.items[#state.controller.doc.items]
        for _,candidate in ipairs(state.controller.doc.items) do if candidate.id==id then item=candidate;break end end
        created[#created+1]={ref=ref,item=item}
        if mode=="keep" and ref.kind and ref.key and ref.stamp and Links then
            if not Links.bind(state,item,ref) then state.controller:undoOnce();return false,"native link already exists" end
        end
    end
    state:changed()
    if type(opts.save) == "function" then
        local ok=opts.save(state,created); if ok==false then return false,"canvas save failed" end
    end
    if mode=="move" then
        local matched={}
        for _,entry in ipairs(created) do
            local ref=entry.ref
            if ref.sym or ref.index then matched[#matched+1]=ref end
        end
        if #matched>0 then
            local ok,err=Migration.archiveAndClean(state.ui,opts.symAPI,matched,opts)
            if not ok then return false,err end
        end
    end
    return true,{created=#created,mode=mode}
end
return Migration
