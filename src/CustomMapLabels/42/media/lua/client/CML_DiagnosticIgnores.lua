-- A review decision is local to a world. It never changes a map symbol.
local Json=require("CML_JsonCodec")
local Store={LIMIT=1000}
local sessions=setmetatable({},{__mode="k"})
local function digest(value)
    local a,b=7,31
    for i=1,#value do
        local n=value:byte(i)
        a=(a*131+n)%1000000007
        b=(b*257+n)%1000000009
    end
    return string.format("%d_%d",a,b)
end
local function scope()
    -- Never let a host, account or unknown world borrow an offline decision.
    if not isClient or isClient()~=false or not getCurrentSaveName then return end
    local raw=getCurrentSaveName()
    if type(raw)~="string" or raw:find("%c") then return end
    local path=raw:gsub("\\","/"):gsub("/+$","")
    local mode,name=path:match("([^/]+)/([^/]+)$")
    if mode and #mode<=512 and #name<=512 and mode:find("%S") and name:find("%S") then return mode.."/"..name end
end
local function context()
    local ok,key=pcall(scope)
    if ok then return key end
end
local function route(key,i)
    return "diagnostics/ignored_pairs_v1_"..digest(key).."_"..i..".json"
end
local function read(store,key,i)
    local path=route(key,i)
    local exists=store:exists(path)
    if exists==false then return false end
    assert(exists==true)
    local r=assert(store:reader(path))
    local ok,raw,extra=pcall(function() return r:readLine(),r:readLine() end)
    assert(r:close()~=false and ok and not extra)
    if raw==nil then return "" end
    assert(type(raw)=="string" and #raw<=Json.DEFAULT_MAX_LENGTH)
    return raw
end
local function validate(doc,key)
    assert(Json.getContainerType(doc)=="object" and doc.schema==1 and doc.world==key)
    assert(type(doc.seq)=="number" and doc.seq>=1 and doc.seq<=999999999 and doc.seq==math.floor(doc.seq))
    assert(Json.getContainerType(doc.entries)=="object")
    for k in pairs(doc) do assert(k=="schema" or k=="world" or k=="seq" or k=="entries") end
    local n=0
    for k,v in pairs(doc.entries) do
        n=n+1
        assert(n<=Store.LIMIT and v==true and #k<=900 and k:match("^1|[ev]|[%w_%.%-%:/|]+$"))
    end
    return n
end
local function inspect(key)
    local store=assert(getModStorage())
    local raw={read(store,key,1),read(store,key,2)}
    local best={seq=0,slot=2,count=0,entries=Json.object(),raw=raw}
    for i=1,2 do
        if raw[i] then
            local d=Json.decode(raw[i],{maxDepth=4})
            if d~=nil then
                local n=validate(d,key)
                assert(d.seq~=best.seq)
                if d.seq>best.seq then best={seq=d.seq,slot=i,count=n,entries=d.entries,raw=raw} end
            end
        end
    end
    -- Ignore a torn inactive write, but never replace a completely unreadable pair.
    assert(best.seq>0 or (not raw[1] and not raw[2]))
    return best,store
end
function Store.open(map,view)
    local key=context()
    local m=sessions[map]
    if not m or m.key~=key or m.api~=view.api or m.tracker~=view.tracker or m.generation~=view.generation then
        m={key=key,api=view.api,tracker=view.tracker,generation=view.generation,
            objects=setmetatable({},{__mode="k"}),serial=0,keys={},count=0}
        sessions[map]=m
    end
    local t={key=key,session=m}
    if key then
        local ok,d=pcall(inspect,key)
        if ok then t.disk=d end
    end
    return t
end
function Store.current(t)
    return t.key==context()
end
-- Full verified IDs and content revisions travel in the decision key. No
-- text, Java wrapper, clipping rectangle or native array index goes to disk.
function Store.endpoint(t,r,s,fp,version)
    local m=t.session
    if not m.objects[s] then m.serial=m.serial+1;m.objects[s]=m.serial end
    local stamp=digest(table.concat({r.text,r.layer,tostring(r.x),tostring(r.y),tostring(r.rotation),
        tostring(r.scale),tostring(r.minZoom),tostring(r.maxZoom),fp or "",tostring(version or "")},"\31"))
    local v={session="s:"..m.objects[s]..":"..stamp}
    local id=r.uid
    if type(fp)~="string" or not id or #id>370 or not id:match("^[%w_%-%./:]+$") then return v end
    local source
    if r.providerId=="vector_packs" and id:match("^[^/]+/[^/]+/[^/]+$") then source="pack"
    elseif r.providerId=="cml_catalog" and id:match("^__builtin__/[^/]+$") then source="catalog" end
    if source then
        v.kind,v.uid=source,source..":"..id
        v.save=v.uid..":"..stamp
    end
    return v
end
function Store.key(t,p,q,exact,view)
    local save=t.disk and p.save and q.save and p.save~=q.save
    local a,b=save and p.save or p.session,save and q.save or q.session
    if b<a then a,b=b,a end
    local rule=exact and "e|" or ("v|"..math.floor(view.zoom).."|"..(view.iso and "i" or "p").."|")
    local id="1|"..rule..a.."|"..b
    return id,save and "save" or "session"
end
function Store.ignored(t,id,kind)
    if kind=="save" then return t.disk and t.disk.entries[id]==true end
    return t.session.keys[id]==true
end
local function write(t,id,value)
    if not Store.current(t) then return false,"Stale" end
    local d,store=inspect(t.key)
    if not t.disk or d.raw[1]~=t.disk.raw[1] or d.raw[2]~=t.disk.raw[2] then return false,"Stale" end
    if not id then d.entries=Json.object()
    elseif value then
        if d.count>=Store.LIMIT then return false,"Full" end
        d.entries[id]=true
    else d.entries[id]=nil end
    local nextDoc=Json.object({schema=1,world=t.key,seq=d.seq+1,entries=d.entries})
    validate(nextDoc,t.key)
    local raw=assert(Json.encode(nextDoc))
    assert(#raw<=Json.DEFAULT_MAX_LENGTH)
    local i=3-d.slot
    local w=assert(store:writer(route(t.key,i)))
    local ok,result=pcall(w.write,w,raw)
    local closed,done=pcall(w.close,w)
    if not ok or not closed or result==false or done==false then
        local actual=read(store,t.key,i)
        if actual and actual==raw and store.delete and read(store,t.key,i)==actual then store:delete(route(t.key,i)) end
        return false,"Failed"
    end
    local saved=inspect(t.key)
    assert(saved.slot==i and saved.raw[i]==raw and saved.raw[d.slot]==d.raw[d.slot])
    t.disk=saved
    return true
end
local function commit(...)
    local ok,result,why=pcall(write,...)
    if ok then return result,why end
    return false,"Failed"
end
function Store.set(t,id,kind,value)
    if not Store.current(t) then return false,"Stale" end
    if kind=="save" then return commit(t,id,value) end
    local m=t.session
    if value and m.count>=Store.LIMIT then return false,"Full" end
    if (m.keys[id]==true)~=value then
        m.keys[id]=value or nil
        m.count=m.count+(value and 1 or -1)
    end
    return true
end
function Store.clear(t)
    if not Store.current(t) then return false,"Stale" end
    if t.disk and t.disk.count>0 then
        local ok,why=commit(t,nil,nil)
        if not ok then return false,why end
    end
    t.session.keys,t.session.count={},0
    return true
end
return Store
