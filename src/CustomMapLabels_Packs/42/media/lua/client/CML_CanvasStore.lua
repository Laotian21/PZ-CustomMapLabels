-- Local snapshots only. Neither the routing key nor the generation is part of
-- the shareable model. A named legacy canvas has no implicit world ownership.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Coverage=require("CML_CoverageStore")
local Links=require("CML_NoteLinks")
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
    local base="canvas/world_"..ctx.file..".scope"
    if not ctx.scope.host then return {base=base,key=ctx.key,scope=ctx.scope} end
    local ok,name,steam=pcall(Coverage.localAccount)
    if not ok or not name then return nil,"canvas context unavailable" end
    local key=Json.encode({world=ctx.key,account=name,steam=steam})
    if not key then return nil,"canvas context unavailable" end
    return {base="canvas/account_"..Coverage.scopeFile(key)..".scope",key=key,
        scope=ctx.scope,account=name,steam=steam,previousBase=base}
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
-- A failed readback may outlive the editor that attempted the write. Keep
-- the unverified bytes quarantined until this Lua instance can read again.
local pending={}
local function stableFiles(s,route)
    local files,err=inspect(s,route)
    if not files then return nil,err end
    local job=pending[route.base]
    if not job then return files end
    if job.key~=route.key then return nil,"canvas recovery scope mismatch" end
    local i=job.target
    local actual=files[i]
    local previous=job.previous
    if actual~=previous and actual and (job.raw:sub(1,#actual)==actual
        or (job.restoring and previous and previous:sub(1,#actual)==actual)) then
        local p=path(route,i)
        if previous then
            local opened,w=pcall(s.writer,s,p)
            if opened and w then
                job.restoring=true
                pcall(w.write,w,previous);pcall(w.close,w)
            end
        elseif s.delete then pcall(s.delete,s,p) end
        files,err=inspect(s,route)
        if not files then return nil,err end
        if files[i]~=previous then return nil,"canvas recovery failed" end
    end
    -- Unrelated replacement bytes belong to another writer. Leave them in
    -- place and let the caller's normal baseline comparison reject stale saves.
    pending[route.base]=nil
    return files
end
local function map(v)
    return type(v)=="table" and v~=Json.null and Json.getContainerType(v)~="array"
end
local function id(v)
    return type(v)=="string" and #v<=96 and v:match("^[A-Za-z0-9_.:%-]+$")~=nil
end
local function collectFollow(doc)
    local out=Json.array()
    for _,item in ipairs(doc.items or {}) do
        local style=item.style
        if (item.kind=="text" or item.kind=="note") and style
            and style.fontId=="@follow" and style.fontVersion==1 then
            out[#out+1]=item.id
        end
    end
    return #out>0 and out or nil
end
local function restoreFollow(doc,follow)
    if type(follow)~="table" or Json.getContainerType(follow)~="array"
        or #follow==0 or #follow>Model.MAX_ITEMS then return false end
    local items={}
    for _,item in ipairs(doc.items or {}) do items[item.id]=item end
    for _,itemId in ipairs(follow) do
        local item=items[itemId]
        if not item or (item.kind~="text" and item.kind~="note") or type(item.style)~="table" then return false end
        items[itemId]=nil -- also rejects duplicates
        item.style.fontId="@follow"
        item.style.fontVersion=1
    end
    return Model.checkEdit(doc) and true or false
end
local function revision(v,max)
    return type(v)=="number" and v>=0 and v<=max and v==math.floor(v)
end
local receiptFields={boardId=true,destination=true,revision=true,localRevision=true,items=true,layers=true}
local mappingFields={localId=true,revision=true,baseline=true,order=true,generation=true}
local function validMappingKey(k,v,items)
    if v.generation~=nil and (not revision(v.generation,v.revision) or v.generation<1) then return false end
    if id(k) then return true end
    if type(k)~="string" then return false end
    local base,suffix=k:match("^([^~]+)~(%d+)$")
    return id(base) and map(items[base]) and items[base].generation~=v.generation
        and suffix==string.format("%.0f",v.generation or 0)
end
-- The reference is a private, validated receipt tree with bounded depth.
-- It contains only string-keyed maps and scalar values. Compare both key
-- sets, including IDs deleted from a live table without a revision bump.
local function sameReceipts(currentValue,reference)
    if type(reference)~="table" then return currentValue==reference end
    if not map(currentValue) then return false end
    local count=0
    for k,v in pairs(reference) do
        if not sameReceipts(rawget(currentValue,k),v) then return false end
        count=count+1
    end
    for _ in pairs(currentValue) do count=count-1 end
    return count==0
end
local function validReceipts(receipts,doc,prior)
    local version=1
    if not map(receipts) then return false end
    -- A destination ID belongs to one sender, including after a local delete.
    -- Sharing it across receipts could redirect a later incremental edit.
    local claimedLayers,claimedItems={},{}
    for source,r in pairs(receipts) do
        if not id(source) or not map(r) or r.boardId~=source or r.destination~=doc.boardId
            or not revision(r.revision,9007199254740990) or not revision(r.localRevision,doc.revision)
            or not map(r.items) or not map(r.layers) then return false end
        for k in pairs(r) do if not receiptFields[k] then return false end end
        for k,v in pairs(r.layers) do
            if not id(k) or not id(v) or #k>64 or #v>64 or claimedLayers[v] then return false end
            claimedLayers[v]=source
        end
        -- Undo can refresh just one import baseline. Only reuse a
        -- baseline when the owning layer map is still identical.
        local old=prior and prior[source]
        local known=old and sameReceipts(r.layers,old.layers) and old.items
        for k,v in pairs(r.items) do
            if not map(v) or not id(v.localId) or claimedItems[v.localId]
                or not revision(v.revision,r.revision) or not validMappingKey(k,v,r.items) or type(v.baseline)~="string" then return false end
            for field in pairs(v) do if not mappingFields[field] then return false end end
            if v.order~=nil and (not revision(v.order,Model.MAX_ITEMS) or v.order<1) then return false end
            local previous=known and known[k]
            if not previous or previous.localId~=v.localId or previous.baseline~=v.baseline then
                local item=Json.decode(v.baseline,{maxDepth=8,maxLength=MAX})
                if not Model.validateItem(item) or item.id~=v.localId or claimedLayers[item.layerId]~=source
                    or not revision(item.revision,doc.revision) then return false end
                version=math.max(version,Model.itemVersion(item))
            end
            claimedItems[v.localId]=true
        end
    end
    return true,version
end
-- The strict codec reports most truncated tokens one past the last unit.
-- A few errors point to the start of the incomplete token instead.
local function cutOff(raw,err)
    local pos,reason=err:match("^at pos (%d+): (.*)$")
    pos=tonumber(pos)
    if not pos then return false end
    if pos==#raw+1 then return true end
    if reason=="invalid literal" then
        local tail=raw:sub(pos,pos+4)
        return ("true"):sub(1,#tail)==tail or ("false"):sub(1,#tail)==tail or ("null"):sub(1,#tail)==tail
    end
    if reason=="invalid unicode escape sequence" then
        return #raw-pos<4 and raw:sub(pos):match("^u%x*$")~=nil
    end
    if reason=="unpaired raw high surrogate in string" then return pos==#raw end
    return reason=="incomplete fractional number" or reason=="incomplete exponent in number"
        or (reason=="invalid number" and pos==#raw and raw:sub(pos)=="-")
end
local function backupVersion(key)
    if type(key)~="string" or #key>35 then return nil end
    if key:match("^v3_%d+_%d+_%d+$") then return 3 end
    if key:match("^v4_%d+_%d+_%d+$") then return 4 end
    if key:match("^v5_%d+_%d+_%d+$") then return 5 end
    if key:match("^v2_%d+_%d+_%d+$") then return 2 end
    if #key<=32 and key:match("^%d+_%d+_%d+$") then return 1 end
end
local function unpackSlot(raw,route)
    local rec,err=Json.decode(raw,{maxDepth=6,maxLength=LIMIT})
    -- A truncated write can fall back to the other slot. A complete but
    -- unreadable document may belong to a newer client. Never recycle it.
    if not map(rec) then
        -- Only the decoder knows whether a final brace closed the root, a
        -- nested receipt, or was just text inside the escaped payload.
        if rec==nil then
            if cutOff(raw,err) then return nil end
            -- Preserve recovery from empty files and non-JSON debris.
            if raw=="" or (err:find("unexpected token",1,true) and not raw:match("^%s*[%[{]")
                and not raw:match("[}%]]%s*$")) then return nil end
        end
        return nil,"unreadable canvas snapshot"
    end
    if (rec.version~=nil and rec.version~=1 and rec.version~=2 and rec.version~=3 and rec.version~=4 and rec.version~=5) or (rec.scope~=nil and rec.scope~=route.key) then
    return nil,"foreign or unsupported canvas snapshot"
    end
    local empty=true
    for k in pairs(rec) do
        empty=false
        if k~="version" and k~="scope" and k~="generation" and k~="payload" and k~="receipts" and k~="links" and k~="follow"
            and not ((rec.version==2 or rec.version==3 or rec.version==4 or rec.version==5) and k=="backup") then
            return nil,"unsupported canvas snapshot fields"
        end
    end
    if empty then return nil end
    local n=rec.generation
    if rec.version==nil or rec.scope==nil or type(n)~="number" or n<1 or n>9007199254740991 or n~=math.floor(n)
        or type(rec.payload)~="string" or #rec.payload>MAX then return nil,"invalid canvas envelope" end
    local doc=Model.decode(rec.payload)
    if doc then
        local ok,rv=true,1
        if rec.receipts~=nil then
            ok,rv=validReceipts(rec.receipts,doc)
            -- Invalid receipts are rejected below. Keep the version
            -- calculation numeric so Kahlua does not compare Java null.
            rv=rv or 1
        end
        if ok and rec.follow~=nil and route.legacy then ok=false end
        if ok and rec.follow~=nil and not restoreFollow(doc,rec.follow) then ok=false end
        local links=rec.links~=nil and Links.seal(rec.links,doc,true) or nil
        if rec.links~=nil and (route.legacy or not links) then return nil,"invalid canvas associations" end
        local old=backupVersion(rec.backup)
        local required=math.max(Model.requiredVersion(doc),rv,(old or 0)+1,
            links and 4 or 1,rec.follow and 4 or 1)
        if rec.version>=5 then required=5 end
        if ok and (rec.backup==nil or old) and rec.version==required then
            return {doc=doc,generation=n,links=links,receipts=rec.receipts or {},receiptVersion=rv,
                follow=rec.follow,version=rec.version,backup=rec.backup}
        end
    end
    return nil,"unsupported canvas data or import receipts"
end
-- Keep only the winning decoded slot. Never expose its tables to an editor.
local cached,backupProof
function Store.clearReopenCache() cached,backupProof=nil,nil end
local function matches(route,files)
    return cached and cached.key==route.key and cached.base==route.base and same(cached.files,files)
end
local function cacheSlot(route,files,active,slot)
    cached={key=route.key,base=route.base,files={files[1],files[2]},active=active,slot=slot}
end
local function load(route)
    local s,err=backend(); if not s then return nil,err end
    if not route.legacy and pending[route.base] then cached=nil end
    local files,why=stableFiles(s,route); if not files then return nil,why end
    if not route.legacy then
        if matches(route,files) then
            local slot=cached.slot
            return {route=route,files=files,active=cached.active,generation=slot.generation,
                version=slot.version,backup=slot.backup,boardId=slot.doc.boardId,doc=Model.clone(slot.doc),
                links=Model.clone(slot.links),receipts=Model.clone(slot.receipts),follow=Model.clone(slot.follow)}
        end
        cached=nil
    end
    local best={route=route,files=files,generation=0,receipts={}}
    local complete=true
    for i=1,2 do
        if files[i] then
            local rec,issue=unpackSlot(files[i],route)
            if issue then return nil,issue end
            if not rec then complete=false
            else
                if best.doc and (best.doc.boardId~=rec.doc.boardId or
                    (best.generation==rec.generation and files[best.active]~=files[i])) then
                    return nil,"conflicting canvas snapshots"
                end
                if rec.backup and (not best.backup or rec.generation>best.generation) then best.backup=rec.backup end
                if rec.generation>best.generation then
                    best.version,best.receiptVersion=rec.version,rec.receiptVersion
                    best.doc,best.generation,best.active=rec.doc,rec.generation,i
                    best.receipts,best.links,best.follow=rec.receipts,rec.links,rec.follow
                end
            end
        end
    end
    if not best.doc and files[3] then best.doc=Model.decode(files[3]) end
    if not best.doc and (files[1] or files[2] or files[3]) then return nil,"no valid canvas snapshot" end
    if best.doc then best.boardId=best.doc.boardId end
    if not route.legacy and complete and best.active then
        cacheSlot(route,files,best.active,{generation=best.generation,version=best.version,
            backup=best.backup,receiptVersion=best.receiptVersion,
            doc=Model.clone(best.doc),links=Model.clone(best.links),receipts=Model.clone(best.receipts),
            follow=Model.clone(best.follow)})
    end
    return best
end
function Store.isViewing(session)
    local route=session and session.route
    if not route or not Coverage.matchesContext(route.scope) then return false end
    if not route.scope.host then return true end
    local ok,name,steam=pcall(Coverage.localAccount)
    return ok and name~=nil and name==route.account and steam==route.steam
end
function Store.isCurrent(session)
    if type(session)~="table" or type(session.route)~="table" or session.route.legacy then return false end
    local route=current()
    return route~=nil and session.route.key==route.key and session.route.base==route.base
end
-- Only roll back bytes from our own write. A concurrent replacement must
-- survive even if the other slot failed verification.
local function rollback(s,session,target,raw)
    local route=session.route
    pending[route.base]={key=route.key,target=target,raw=raw,previous=session.files[target]}
    return stableFiles(s,route)
end

-- Only reuse a receipt that was validated for this very board, scope and
-- disk baseline. Its revision bounds remain valid for a newer document.
local function sealReceipts(session,doc,receipts)
    local route=session.route
    local prior=not route.legacy and not pending[route.base] and matches(route,session.files) and cached.slot
    if prior and (prior.doc.boardId~=doc.boardId or prior.doc.revision>doc.revision) then prior=nil end
    if prior and sameReceipts(receipts,prior.receipts) then
        return prior.receiptJson or Json.encode(prior.receipts,{maxDepth=5}),prior.receipts,prior.receiptVersion
    end
    local encoded=Json.encode(receipts,{maxDepth=5})
    local parsed=encoded and Json.decode(encoded,{maxDepth=5,maxLength=LIMIT})
    if parsed then
        local ok,rv=validReceipts(parsed,doc,prior and prior.receiptVersion==1 and prior.receipts)
        if ok then return encoded,parsed,rv end
    end
end
-- Keep the v1 envelope identical to Json.encode, with its keys in canonical
-- order. Encode every dynamic value with the strict codec. Validate the
-- two independent subdocuments before writing, then compare the complete
-- file on disk byte for byte. External files always use unpackSlot.
local function packSlot(session,n,payload,receipts,follow)
    if not revision(n,9007199254740991) or n<1 or type(session.route.key)~="string" then return nil end
    -- Model.encode has already enforced the canonical size. Decode an
    -- independent snapshot and check its shape without encoding it again.
    local doc=Json.decode(payload,{maxDepth=12,maxLength=MAX})
    if not doc or not Model.validateWire(doc) then return nil end
    local slot={generation=n,doc=doc,receipts={},receiptVersion=1}
    local extra=""
    if receipts~=nil then
        if not map(receipts) then return nil end
        for _ in pairs(receipts) do
            slot.receiptJson,slot.receipts,slot.receiptVersion=sealReceipts(session,doc,receipts)
            if not slot.receiptJson then return nil end
            extra=',"receipts":'..slot.receiptJson
            break
        end
    end
    local followJson
    if follow~=nil then
        if session.route.legacy or not restoreFollow(doc,follow) then return nil end
        followJson=Json.encode(follow,{maxDepth=2})
        if not followJson then return nil end
        slot.follow=follow
    end
    local associations=""
    if session.links and not session.route.legacy then
        slot.links=Links.seal(session.links,doc,false)
        if not slot.links then return nil end
        for _ in pairs(slot.links) do
            local value=Json.encode(slot.links,{maxDepth=3})
            if not value then return nil end
            associations=',"links":'..value
            break
        end
    end
    local seq,body,scope=Json.encode(n),Json.encode(payload),Json.encode(session.route.key)
    if not seq or not body or not scope then return nil end
    -- A reference requires a newer reader. Keep it across both
    -- slot rotations even when the payload and all receipts return to v1.
    -- The envelope is part of the V5 store contract. Backup generations are
    -- tracked by their key and never inflate the public wire version.
    slot.version=5
    local followPart=followJson and ',"follow":'..followJson or ""
    local raw='{"generation":'..seq..associations..followPart..',"payload":'..body..extra..',"scope":'..scope..',"version":'..tostring(slot.version)..'}'
    if #raw<=LIMIT then return raw,slot end
end
-- A backup is the complete original winning slot, including the private receipt
-- tree. Never truncate a prior file, even one left by an interrupted write.
local function writeClosed(s,p,raw)
    local opened,w=pcall(s.writer,s,p)
    if not opened or not w then return false end
    local wrote,res=pcall(w.write,w,raw)
    local closed,closeRes=pcall(w.close,w)
    return wrote and res~=false and closed and closeRes~=false
end
local function backupPath(route,key)
    return route.base..(backupVersion(key)~=1 and "." or ".v1_")..key
end
local function protectSlot(s,route,raw,version)
    local fingerprint=(version>=2 and ("v"..tostring(version).."_") or "")..Coverage.scopeFile(raw).."_"
    for i=1,64 do
        local key=fingerprint..string.format("%d",i)
        local p=backupPath(route,key)
        local previous=readFile(s,p)
        if previous==nil then return nil end
        if previous==raw then return key end
        if not previous then
            if writeClosed(s,p,raw) and readFile(s,p)==raw then return key end
            return nil
        end
    end
end
local function readBackup(s,route,key,boardId,generation)
    local version=backupVersion(key)
    if not version then return nil end
    local raw=readFile(s,backupPath(route,key))
    if not raw then return nil end
    -- Read disk on every save. Reuse validation only for the identical string,
    -- scope, board and backup reference, keeping at most one proof in memory.
    local proof=backupProof
    if proof and proof.raw==raw and proof.scope==route.key and proof.key==key
        and proof.boardId==boardId and proof.generation<generation then return raw end
    if Coverage.scopeFile(raw)~=key:match("(%d+_%d+)_%d+$") then return nil end
    local old=unpackSlot(raw,route)
    if old and old.version==version and old.doc.boardId==boardId and old.generation<generation then
        backupProof={raw=raw,key=key,scope=route.key,boardId=boardId,generation=old.generation}
        return raw
    end
end
local function commit(session,doc,importReceipts)
    if session.boardId and (type(doc)~="table" or session.boardId~=doc.boardId) then return false,"canvas identity changed" end
    local payload,err=Model.encode(doc); if not payload then return false,err end
    local follow=not session.route.legacy and collectFollow(doc) or nil
    if #payload>MAX or session.generation>=9007199254740991 then return false,"canvas limit" end
    local route=session.route
    local n=session.generation+1
    local raw,verified=packSlot(session,n,payload,importReceipts or session.receipts,follow)
    if not verified then return false,"invalid canvas snapshot" end
    local s,issue=backend(); if not s then return false,issue end
    local before,why=stableFiles(s,route)
    if not same(before,session.files) then return false,why or "canvas changed on disk" end
    if not route.legacy and not Store.isCurrent(session) then return false,"canvas context changed" end
    if verified.version>=2 and session.active then
        if not before[session.active] or (matches(route,before) and cached.active~=session.active) then
            return false,"canvas changed on disk"
        end
        local prior=matches(route,before) and cached.slot or unpackSlot(before[session.active],route)
        if not prior or prior.generation~=session.generation or prior.doc.boardId~=doc.boardId then
            return false,"canvas changed on disk"
        end
        -- Older builds could leave a v1 winner with the only reference in
        -- its v2 sibling. Verify that reference before replacing the sibling.
        local key=prior.backup
        if not key and session.backup and before[3-session.active] then
            local sibling=unpackSlot(before[3-session.active],route)
            if sibling and sibling.doc.boardId==doc.boardId and sibling.generation<prior.generation then
                key=sibling.backup
            end
        end
        if session.backup and session.backup~=key then return false,"canvas backup unavailable" end
        if key then
            verified.backup=key
            if not readBackup(s,route,key,doc.boardId,n) then return false,"canvas backup unavailable" end
        end
        -- Keep the previous snapshot, including the rest of its backup chain.
        -- Upgrading from v3 therefore preserves the earlier v2 and v1 links.
        -- Keep a recoverable snapshot when a follow-font association is
        -- explicitly removed, even though both documents already use V5.
        -- This is an internal safety backup, not a V4 export path.
        local contentChanged=Model.encode(prior.doc)~=payload
        if contentChanged and (prior.version<verified.version or (prior.follow and not verified.follow)
            or (session.receipts~=nil and not key))
            and (not key or prior.version>backupVersion(key)) then
            verified.backup=protectSlot(s,route,before[session.active],prior.version)
            if not verified.backup then return false,"canvas backup failed" end
            backupProof={raw=before[session.active],key=verified.backup,scope=route.key,
                boardId=doc.boardId,generation=prior.generation}
        end
        if verified.backup then
            raw='{"backup":'..Json.encode(verified.backup)..','..raw:sub(2)
            if #raw>LIMIT then return false,"canvas limit" end
            if not same(inspect(s,route),before) then return false,"canvas changed on disk" end
            if not route.legacy and not Store.isCurrent(session) then return false,"canvas context changed" end
        end
    end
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
        if verified.version>=2 or importReceipts or after[target]==raw or not session.active then
            after=rollback(s,session,target,raw)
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
    -- The untouched slot must also be trusted. Session fields are mutable.
    if not route.legacy then
        if not after[3-target] or (matches(route,session.files) and cached.active==3-target
            and cached.slot.generation<n and cached.slot.doc.boardId==verified.doc.boardId) then
            cacheSlot(route,after,target,verified)
        else cached=nil end
    end
    session.version,session.backup,session.follow=verified.version,verified.backup,Model.clone(verified.follow)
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
        -- Old world slots have no verifiable owner. Never open, restore or
        -- rewrite them, even when the new account has no saved board yet.
        if route.previousBase then
            local storage,issue=backend(); if not storage then return nil,issue end
            for _,suffix in ipairs({".a",".b"}) do
                local ok,exists=pcall(storage.exists,storage,route.previousBase..suffix)
                if not ok or type(exists)~="boolean" then return nil,"canvas inspect failed" end
                if exists then session.previousBoard=true end
            end
            if not Store.isCurrent(session) then return nil,"canvas context changed" end
        end
        local id=newId(); if not id then return nil,"canvas id unavailable" end
        session.doc,err=Model.new(id); if not session.doc then return nil,err end
        session.boardId=id
    end
    sessions[session.doc]=session
    return session
end
function Store.forDocument(doc) return sessions[doc] end
-- B42 uses a LinkedHashMap for a Lua table. Do not rely on __mode to
-- release closed documents, their slot contents and import receipts.
function Store.releaseCurrent(session)
    if session and sessions[session.doc]==session then sessions[session.doc]=nil end
end
function Store.hasBackup(session)
    return type(session)=="table" and session.backup~=nil and sessions[session.doc]==session
end
function Store.restoreBackup(session,confirmed)
    if confirmed~=true then return false,"canvas restore confirmation required" end
    if not Store.hasBackup(session) or not Store.isCurrent(session) then return false,"canvas backup unavailable" end
    local route=session.route
    local s,err=backend();if not s then return false,err end
    local currentSlot,why=load(route)
    if not currentSlot or not same(currentSlot.files,session.files) or currentSlot.backup~=session.backup then
        return false,why or "canvas changed on disk"
    end
    local raw=readBackup(s,route,currentSlot.backup,currentSlot.boardId,currentSlot.generation)
    if not raw then return false,"canvas backup unavailable" end
    -- Stage the old generation first. The active snapshot stays authoritative
    -- until the second write. An interrupted second write leaves the staged snapshot readable.
    local expected=currentSlot.files
    cached=nil
    for _,i in ipairs({3-currentSlot.active,currentSlot.active}) do
        if not same(inspect(s,route),expected) then return false,"canvas changed on disk" end
        if not Store.isCurrent(session) then return false,"canvas context changed" end
        if expected[i]~=raw then
            local ok=writeClosed(s,path(route,i),raw)
            expected[i]=raw
            if not ok or not same(inspect(s,route),expected) then
                -- Roll back only our own full or partial bytes. Restore the
                -- first slot only if the original active snapshot is intact.
                local after=rollback(s,session,i,raw)
                local active=currentSlot.active
                if after and i==active and after[active]==session.files[active]
                    and after[3-active]==raw and session.files[3-active]~=raw then
                    rollback(s,session,3-active,raw)
                end
                return false,"canvas restore failed"
            end
        end
    end
    Store.releaseCurrent(session)
    return true
end
-- Keep the existing toolbar and integrations compatible.
Store.hasV1Backup=Store.hasBackup
Store.restoreV1=Store.restoreBackup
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
    if not Store.isCurrent(session) or not session.files or sessions[session.doc]~=session then
        return false,"canvas context changed"
    end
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
    local files,issue=stableFiles(s,route); if not files then return false,issue end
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
