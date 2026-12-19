-- Local snapshots only. Neither the routing key nor the generation is part of
-- the shareable model. A named legacy canvas has no implicit world ownership.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Coverage=require("CML_CoverageStore")
local Store={}
local MAX=Model.MAX_CHARS or 1048576
local LIMIT=5*MAX+32768 -- escaped payload, local scope and import baselines
local sessions=setmetatable({},{__mode="k"})
local function safe(id)
    return type(id)=="string" and #id>0 and #id<=80 and id:match("^[A-Za-z0-9_.:%-]+$")~=nil
end
local function backend()
    if type(getModStorage)~="function" then return nil,"ModStorage unavailable" end
    local ok,s=pcall(getModStorage)
    if not ok or not s or not s.reader or not s.exists then return nil,"ModStorage unavailable" end
    return s
end
local function named(id)
    if not safe(id) then return nil,"invalid board id" end
    return {base="canvas/"..id..".json",key="named:"..id,legacy=true}
end
local function current()
    local ctx=Coverage.context()
    if not ctx or not safe(ctx.file) or type(ctx.key)~="string" then return nil,"canvas context unavailable" end
    return {base="canvas/world_"..ctx.file..".scope",key=ctx.key}
end
local function path(route,i)
    if i==3 then return route.base end
    return route.base..(i==1 and ".a" or ".b")
end
-- false denotes a confirmed absent file. Never mistake a failed read for
-- absence or corruption: the unreadable slot might be the newest snapshot.
local function readFile(s,p)
    local ok,exists=pcall(s.exists,s,p)
    if not ok or type(exists)~="boolean" then return nil,"canvas inspect failed" end
    if not exists then return false end
    local opened,r=pcall(s.reader,s,p)
    if not opened or not r then return nil,"canvas read failed" end
    local read,raw=pcall(r.readLine,r)
    local tailOk,tail=pcall(r.readLine,r)
    local closed,res=pcall(r.close,r)
    if not read or not tailOk or not closed or res==false or (raw~=nil and type(raw)~="string") then
        return nil,"canvas read failed"
    end
    if tail~=nil or (raw and #raw>LIMIT) then return nil,"invalid canvas file length" end
    return raw or ""
end
local function inspect(s,route)
    local files={}
    for i=1,route.legacy and 3 or 2 do
        local raw,err=readFile(s,path(route,i))
        if raw==nil then return nil,err end
        files[i]=raw
    end
    return files
end
local function same(a,b)
    return a and b and a[1]==b[1] and a[2]==b[2] and a[3]==b[3]
end
local function map(v)
    return type(v)=="table" and v~=Json.null and Json.getContainerType(v)~="array"
end
local function id(v)
    return type(v)=="string" and #v<=96 and v:match("^[A-Za-z0-9_.:%-]+$")~=nil
end
local function revision(v,max)
    return type(v)=="number" and v>=0 and v<=max and v==math.floor(v)
end
local function validReceipts(receipts,doc)
    if not map(receipts) then return false end
    for source,r in pairs(receipts) do
        if not id(source) or not map(r) or r.boardId~=source or r.destination~=doc.boardId
            or not revision(r.revision,9007199254740990) or not revision(r.localRevision,doc.revision)
            or not map(r.items) or not map(r.layers) then return false end
        local layers,items={},{}
        for k,v in pairs(r.layers) do
            if not id(k) or not id(v) or layers[v] then return false end
            layers[v]=true
        end
        for k,v in pairs(r.items) do
            if not id(k) or not map(v) or not id(v.localId) or items[v.localId]
                or not revision(v.revision,9007199254740990) or type(v.baseline)~="string" then return false end
            local item=Json.decode(v.baseline,{maxDepth=8,maxLength=MAX})
            if not Model.validateItem(item) or item.id~=v.localId or not layers[item.layerId]
                or not revision(item.revision,doc.revision) then return false end
            items[v.localId]=true
        end
    end
    return true
end
local function unpackSlot(raw,route)
    local rec=Json.decode(raw,{maxDepth=6,maxLength=LIMIT})
    if type(rec)~="table" then return nil end
    if (rec.version~=nil and rec.version~=1) or (rec.scope~=nil and rec.scope~=route.key) then
        return nil,"foreign or unsupported canvas snapshot"
    end
    if rec.version==nil or rec.scope==nil then return nil end
    for k in pairs(rec) do
        if k~="version" and k~="scope" and k~="generation" and k~="payload" and k~="receipts" then
            return nil,"unsupported canvas snapshot fields"
        end
    end
    local n=rec.generation
    if type(n)~="number" or n<1 or n>9007199254740991 or n~=math.floor(n)
        or type(rec.payload)~="string" or #rec.payload>MAX then return nil end
    local doc=Model.decode(rec.payload)
    if doc and (rec.receipts==nil or validReceipts(rec.receipts,doc)) then
        return {doc=doc,generation=n,receipts=rec.receipts or {}}
    end
end
local function load(route)
    local s,err=backend(); if not s then return nil,err end
    local files,why=inspect(s,route); if not files then return nil,why end
    local best={route=route,files=files,generation=0,receipts={}}
    for i=1,2 do
        if files[i] then
            local rec,issue=unpackSlot(files[i],route)
            if issue then return nil,issue end
            if rec then
                if best.doc and (best.doc.boardId~=rec.doc.boardId or
                    (best.generation==rec.generation and files[best.active]~=files[i])) then
                    return nil,"conflicting canvas snapshots"
                end
                if rec.generation>best.generation then
                    best.doc,best.generation,best.active=rec.doc,rec.generation,i
                    best.receipts=rec.receipts
                end
            end
        end
    end
    if not best.doc and files[3] then best.doc=Model.decode(files[3]) end
    if not best.doc and (files[1] or files[2] or files[3]) then return nil,"no valid canvas snapshot" end
    if best.doc then best.boardId=best.doc.boardId end
    return best
end
function Store.isCurrent(session)
    if type(session)~="table" or type(session.route)~="table" or session.route.legacy then return false end
    local route=current()
    return route~=nil and session.route.key==route.key and session.route.base==route.base
end
-- Only roll back bytes from our own write. A concurrent replacement must
-- survive even if the other slot failed verification.
local function rollback(s,session,target,raw)
    local p=path(session.route,target)
    local actual=readFile(s,p)
    if not actual or #actual>#raw or raw:sub(1,#actual)~=actual then return end
    local previous=session.files[target]
    if previous and #actual==#raw then
        local opened,w=pcall(s.writer,s,p)
        if opened and w then pcall(w.write,w,previous);pcall(w.close,w) end
    elseif not previous and s.delete then pcall(s.delete,s,p) end
end
local function commit(session,doc,importReceipts)
    if session.boardId and (type(doc)~="table" or session.boardId~=doc.boardId) then return false,"canvas identity changed" end
    local payload,err=Model.encode(doc); if not payload then return false,err end
    if #payload>MAX or session.generation>=9007199254740991 then return false,"canvas limit" end
    local route=session.route
    local n=session.generation+1
    local rec={version=1,scope=route.key,generation=n,payload=payload}
    local receipts=importReceipts or session.receipts
    if receipts then for _ in pairs(receipts) do rec.receipts=receipts;break end end
    local raw=Json.encode(rec)
    if not raw or #raw>LIMIT or not unpackSlot(raw,route) then return false,"invalid canvas snapshot" end
    local s,issue=backend(); if not s then return false,issue end
    local before,why=inspect(s,route)
    if not same(before,session.files) then return false,why or "canvas changed on disk" end
    if not route.legacy and not Store.isCurrent(session) then return false,"canvas context changed" end
    local target=session.active==1 and 2 or 1
    local opened,w=pcall(s.writer,s,path(route,target))
    if not opened or not w then return false,"canvas writer failed" end
    local wrote,res=pcall(w.write,w,raw)
    local closed,closeRes=pcall(w.close,w)
    local after,problem=inspect(s,route)
    if not after then
        rollback(s,session,target,raw)
        return false,problem
    end
    before[target]=raw
    if not same(before,after) or not wrote or res==false or not closed or closeRes==false then
        if importReceipts or after[target]==raw or not session.active then
            rollback(s,session,target,raw)
            after=inspect(s,route)
            if not after then return false,"canvas recovery failed" end
        end
        -- A truncated write to our inactive slot can be retried from the same
        -- draft. Never adopt unrelated changes to either file as a baseline.
        local partial=after[target]
        if partial and #partial<#raw and raw:sub(1,#partial)==partial then
            before[target]=partial
            if same(before,after) then session.files=after end
        end
        return false,"canvas write or readback failed"
    end
    if not route.legacy and not Store.isCurrent(session) then
        rollback(s,session,target,raw)
        return false,"canvas context changed"
    end
    session.files,session.generation,session.active,session.boardId=after,n,target,doc.boardId
    return true
end
local serial=0
local function newId()
    serial=serial+1
    local stamp=getTimestampMs and getTimestampMs()
    if type(stamp)=="number" then return "board_"..string.format("%.0f",stamp).."_"..tostring(serial) end
    if ZombRand then return "board_"..tostring(ZombRand(1000000000)).."_"..tostring(serial) end
    if math.random then return "board_"..tostring(math.floor(math.random()*1000000000)).."_"..tostring(serial) end
end
function Store.openCurrent()
    local route,why=current(); if not route then return nil,why end
    local session,err=load(route); if not session then return nil,err end
    if not Store.isCurrent(session) then return nil,"canvas context changed" end
    if not session.doc then
        local id=newId(); if not id then return nil,"canvas id unavailable" end
        session.doc,err=Model.new(id); if not session.doc then return nil,err end
        session.boardId=id
    end
    sessions[session.doc]=session
    return session
end
function Store.forDocument(doc) return sessions[doc] end
function Store.commitImport(session,doc,receipts)
    if not Store.isCurrent(session) or sessions[session.doc]~=session or not map(receipts) then
        return false,"invalid canvas session"
    end
    local ok,err=commit(session,doc,receipts)
    if not ok then return false,err end
    local dest=session.doc
    dest.items,dest.layers,dest.revision=doc.items,doc.layers,doc.revision
    session.receipts=receipts
    return true
end
function Store.saveCurrent(session)
    if not Store.isCurrent(session) or not session.files then return false,"canvas context changed" end
    return commit(session,session.doc)
end
-- The legacy API accepts documents directly. Keep baselines outside the DTO.
local baselines=setmetatable({},{__mode="k"})
local function remember(doc,state)
    state.doc=nil
    baselines[doc]=state
    return doc
end
function Store.read(id)
    local route,why=named(id); if not route then return nil,why end
    local state,err=load(route); if not state then return nil,err end
    if not state.doc then return nil,"canvas not found" end
    return remember(state.doc,state)
end
function Store.write(id,doc)
    local route,why=named(id); if not route then return false,why end
    local state=baselines[doc]
    if not state or state.route.key~=route.key then
        local err
        state,err=load(route); if not state then return false,err end
        if state.doc then return false,"canvas exists; read before overwriting" end
    end
    local saved,err=commit(state,doc)
    if saved or (type(doc)=="table" and not state.doc and not baselines[doc]) then remember(doc,state) end
    return saved,err
end
function Store.delete(id)
    local route,why=named(id); if not route then return false,why end
    local s,err=backend(); if not s or not s.delete then return false,err or "canvas delete unavailable" end
    local files,issue=inspect(s,route); if not files then return false,issue end
    for i=3,1,-1 do
        if files[i] then
            local ok,res=pcall(s.delete,s,path(route,i))
            if not ok or res==false then return false,"canvas delete failed" end
        end
    end
    return true
end
function Store.create(id)
    local doc,err=Model.new(id); if not doc then return nil,err end
    local ok,why=Store.write(id,doc); if not ok then return nil,why end
    return doc
end
return Store
