-- Reversible native-symbol migration journal.
-- The transaction intentionally has only pending, cleaned and partial states.
local Json = require("CML_Json")
local Storage = require("CML_Storage")
local Migration = { _backend = nil }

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
    local s = type(getModStorage) == "function" and getModStorage() or nil
    if not s then return nil end
    return {
        read=function(p)
            if s.reader then
                local r=s:reader(p); if not r then return nil end
                local out={}; while true do local line=r:readLine(); if line==nil then break end; out[#out+1]=line end
                if r.close then pcall(r.close,r) end
                return table.concat(out,"\n")
            end
        end,
        write=function(p,raw)
            if not s.writer then return false end
            local w=s:writer(p); if not w then return false end
            local ok=pcall(w.write,w,raw); if w.close then ok=ok and pcall(w.close,w) end
            return ok
        end,
        delete=function(p) return s.delete and s:delete(p) ~= false end,
    }
end
function Migration.setBackend(b) Migration._backend=b end
local function writeJournal(j)
    local b=backend(); if not b then return false,"storage unavailable" end
    local raw=Json.encode(j); if not raw then return false,"journal encode failed" end
    if not b.write(j.path,raw) then return false,"journal write failed" end
    local verify=b.read(j.path); local decoded=verify and Json.decode(verify)
    if not decoded or #decoded.items~=#j.items then return false,"journal readback failed" end
    for i,item in ipairs(j.items) do
        if tostring(decoded.items[i].id or "")~=tostring(item.id or "") then return false,"journal identity mismatch" end
    end
    return true
end
function Migration.begin(items, opts)
    opts=opts or {}; if type(items)~="table" or #items==0 then return false,"no migration items" end
    local batch=safePart(opts.batchId or tostring(getTimestampMs and getTimestampMs() or os and os.time and os.time() or 0))
    local j={version=1,status="pending",saveHash=safePart(opts.saveHash or saveHash()),batchId=batch,path=path(opts.saveHash or saveHash(),batch),items={}}
    for i,item in ipairs(items) do
        if type(item)~="table" or item.id==nil then return false,"invalid migration item" end
        j.items[i]={id=item.id,kind=item.kind,symbolId=item.symbolId,text=item.text,x=item.x,y=item.y,snapshot=item.snapshot}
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
    j.status="cleaned"; j.removed=removed; writeJournal(j)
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
return Migration
