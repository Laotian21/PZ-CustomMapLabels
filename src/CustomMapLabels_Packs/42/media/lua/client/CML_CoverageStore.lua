-- P3.7c. Store one document per local world, never inside packs/ or Saves/.
-- The file key only routes a request. Exact identity is checked in the DTO.
local Storage = require("CML_Storage")
local Json = require("CML_Json")
local Exporter = require("CML_PackExporter")
local Store = {}
local MAX_DIRS, MAX_SHAPES, MAX_VERTICES = 128, 512, 4096

local function validText(s)
    return type(s)=="string" and #s<=512 and s:find("%S") and not s:find("%c")
end

local function identity()
    -- getCurrentSaveName returns the full save directory in B42.23. Retain
    -- mode and world only. A character change is not a new map.
    local path=getCurrentSaveName()
    if type(path)~="string" then return nil end
    path=path:gsub("\\","/"):gsub("/+$","")
    local mode,world=path:match("([^/]+)/([^/]+)$")
    if not validText(mode) or not validText(world) then return nil end
    local scope={mode=mode,world=world}
    local mp=isClient()
    if type(mp)~="boolean" then return nil end
    if mp then
        local host,port=getServerIP(),getServerPort()
        if not validText(host) or type(port)~="string" or not port:match("^[0-9]+$") then return nil end
        if tonumber(port)<1 or tonumber(port)>65535 then return nil end
        scope.host,scope.port=host,port
    end
    local key=Json.encode(scope)
    if not key then return nil end
    local a,b=1,7
    for i=1,#key do
        local n=key:byte(i)
        a=(a*131+n)%1000000007
        b=(b*257+n)%1000000009
    end
    return {scope=scope,key=key,file=string.format("%d_%d",a,b)}
end

function Store.context()
    local ok,ctx=pcall(identity)
    if ok then return ctx end
end

local function coordinate(n)
    return type(n)=="number" and n>=-10000000 and n<=10000000
end

-- Reject unrecognized fields instead of dropping them on the next save.
local fields={
    doc={version=true,scope=true,maps=true},
    entry={dir=true,id=true,ops=true},
    ordered={dir=true,id=true,ops=true,priority=true},
    rect={kind=true,mode=true,x1=true,x2=true,y1=true,y2=true},
    poly={kind=true,mode=true,points=true},
    point={x=true,y=true}
}
local function object(data,allowed)
    if Json.getContainerType(data)~="object" then return false end
    for k in pairs(data) do if not allowed[k] then return false end end
    return true
end

-- Rebuild limits, geometry and bounds rather than trusting serialized AABBs.
local function decode(raw,ctx)
    local doc=Json.decode(raw,{maxDepth=12})
    if not object(doc,fields.doc) or (doc.version~=1 and doc.version~=2)
        or Json.encode(doc.scope)~=ctx.key or Json.getContainerType(doc.maps)~="array"
        or #doc.maps>MAX_DIRS then return nil end
    local entries,shapes,vertices={},0,0
    for _,entry in ipairs(doc.maps) do
        if not object(entry,doc.version==2 and fields.ordered or fields.entry)
            or (doc.version==2 and entry.priority~="keep" and entry.priority~="last")
            or not validText(entry.dir) or not validText(entry.id) or entries[entry.dir]
            or Json.getContainerType(entry.ops)~="array" or #entry.ops<1
            or #entry.ops>Exporter.MAX_OPS then return nil end
        shapes=shapes+#entry.ops
        if shapes>MAX_SHAPES then return nil end
        local ops={}
        for i,data in ipairs(entry.ops) do
            local op
            if object(data,fields.rect) and data.kind=="rect" then
                if not coordinate(data.x1) or not coordinate(data.x2) or not coordinate(data.y1)
                    or not coordinate(data.y2) or data.x1>=data.x2 or data.y1>=data.y2 then return nil end
                op=Exporter.makeRectOp(data.mode,data.x1,data.y1,data.x2,data.y2)
            elseif object(data,fields.poly) and data.kind=="poly" and Json.getContainerType(data.points)=="array" then
                vertices=vertices+#data.points
                if vertices>MAX_VERTICES or #data.points>Exporter.MAX_POLY_VERTICES then return nil end
                for _,pt in ipairs(data.points) do
                    if not object(pt,fields.point) or not coordinate(pt.x) or not coordinate(pt.y) then return nil end
                end
                op=Exporter.makePolyOp(data.mode,data.points)
                if op and #op.points~=#data.points then return nil end
            end
            if not op then return nil end
            ops[i]=op
        end
        entries[entry.dir]={dir=entry.dir,id=entry.id,ops=ops,priority=entry.priority or "keep"}
    end
    return entries
end

local function encode(ctx,entries)
    -- Keep the original file format whenever every map uses the legacy policy.
    local version=1
    for _,entry in pairs(entries) do
        if entry.priority=="last" then version=2 end
    end
    local maps=Json.array({})
    for _,entry in pairs(entries) do
        local ops=Json.array({})
        for i,op in ipairs(entry.ops) do
            local r=op.rect
            if op.kind=="rect" then
                ops[i]={kind="rect",mode=op.mode,x1=r.x1,x2=r.x2,y1=r.y1,y2=r.y2}
            else
                ops[i]={kind="poly",mode=op.mode,points=op.points}
            end
        end
        local item={dir=entry.dir,id=entry.id,ops=ops}
        if version==2 then item.priority=entry.priority end
        maps[#maps+1]=item
    end
    table.sort(maps,function(a,b) return a.dir<b.dir end)
    return Json.encode({version=version,scope=ctx.scope,maps=maps})
end

function Store.load(ctx)
    local snapshot={ctx=ctx,entries={}}
    if not ctx then snapshot.error="AreaNoSave"; return snapshot end
    local raw,err=Storage.coverageFile(ctx.file,false)
    if err then snapshot.error="AreaRead"; return snapshot end
    if raw then
        local ok,entries=pcall(decode,raw,ctx)
        if not ok or not entries then snapshot.error="AreaInvalid"; return snapshot end
        snapshot.entries=entries
        snapshot.raw=raw
    end
    return snapshot
end

local function unchanged(snapshot)
    local live,err=Storage.coverageFile(snapshot.ctx.file,false)
    return not err and live==snapshot.raw
end

local function writeVerified(ctx,backup,text)
    local ok=Storage.coverageFile(ctx.file,backup,text)
    if not ok then return false end
    local raw,err=Storage.coverageFile(ctx.file,backup)
    return not err and raw==text
end

-- No change to the active predicate until the new document verifies.
function Store.save(snapshot,target,ops,priority)
    if priority~=nil and priority~="keep" and priority~="last" then return nil,"Stale" end
    local ctx=Store.context()
    if snapshot.error or not ctx or ctx.key~=snapshot.ctx.key then return nil,"Stale" end
    local existing=snapshot.entries[target.dir]
    if existing and existing.id~=target.id then return nil,"Stale" end
    local entries={}
    for dir,entry in pairs(snapshot.entries) do
        if dir~=target.dir then entries[dir]=entry end
    end
    if #ops>0 then
        entries[target.dir]={dir=target.dir,id=target.id,ops=ops,
            priority=priority or (existing and existing.priority) or "keep"}
    end
    local text=encode(ctx,entries)
    if not text or #text>Json.DEFAULT_MAX_LENGTH then return nil,"Limit" end
    local ok,verified=pcall(decode,text,ctx)
    if not ok or not verified then return nil,"Limit" end
    if not unchanged(snapshot) then return nil,"DiskChanged" end
    if snapshot.raw==text then return snapshot end
    if snapshot.raw then
        if not writeVerified(ctx,true,snapshot.raw) then return nil,"WriteFailed" end
        if not unchanged(snapshot) then return nil,"DiskChanged" end
    end
    if not writeVerified(ctx,false,text) then
        -- Recover only our own write (including a truncated prefix).
        -- Never replace an unrelated edit or overwrite an unreadable file.
        local live,err=Storage.coverageFile(ctx.file,false)
        if not err and live==snapshot.raw then return nil,"WriteFailed" end
        if not err and live and text:sub(1,#live)==live then
            local previous=snapshot.raw or encode(ctx,{})
            if not writeVerified(ctx,false,previous) then return nil,"Recovery" end
        else
            return nil,"Recovery"
        end
        return nil,"WriteFailed"
    end
    return {ctx=ctx,raw=text,entries=verified}
end

return Store
