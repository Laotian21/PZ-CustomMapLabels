-- User-created labels live only on this device. Bind to the actual loaded
-- directory and Mod ID, never to a localized name or a shared Workshop ID.
local Json=require("CML_JsonCodec")
local Personal=require("CML_PersonalLabels")
local Templates=require("CML_AuthorTemplates")
local Registry=require("CML_Registry")
local Names=require("CML_MapNames")
local Map=require("CML_MapIndex")
local Mine={}
local state,readFailed
local vanilla="Muldraugh, KY"
local types={}
for _,id in ipairs(Templates.order) do types[id]=true end

local function valid(rec,id,seq)
    local n=tonumber(id:match("^p([1-9]%d*)$"))
    if not n or n>seq or not types[rec.kind] or type(rec.dir)~="string" or #rec.dir>300 or rec.dir==""
        or type(rec.modId)~="string" or #rec.modId>300 or (rec.dir==vanilla)~=(rec.modId=="")
        or Json.getContainerType(rec.props)~="object" then return false end
    local p=rec.props
    return p.x and p.y and (p.cn or p.en) and Personal.valid(p)
end
local slots=require("CML_LocalSnapshots")("my_labels_",valid)

function Mine.reset() state,readFailed=nil,nil end
function Mine.readFailed() return readFailed==true end
function Mine.reload()
    local ok,s=pcall(function() return slots.load(getModStorage()) end)
    readFailed=not ok
    if ok then state=s elseif not state then state={entries={}} end
    return ok
end
function Mine.snapshot()
    if not state then Mine.reload() end
    return state.raw
end
function Mine.matchesSnapshot(raw)
    local ok,current=pcall(function() return slots.load(getModStorage()) end)
    return ok and current.raw==raw
end

local function liveMaps()
    local j=Map.ensure()
    local map={}
    for _,e in ipairs(j and j.maps or {}) do
        if e.dir==vanilla then map[vanilla]=""
        elseif e.modId and not e.issue and not e.ambiguous and e.lots then map[e.dir]=e.modId end
    end
    return map,j
end

function Mine.at(x,y)
    local map,j=liveMaps()
    if not j or j.unresolved or not x or not y then return end
    local owner=Map.at(x,y)
    if owner and map[owner.dir]==owner.modId then return owner.dir,owner.modId end
    if not owner and map[vanilla] then return vanilla,"" end
end

local function caption(dir,id)
    return Names.caption(Names.directory(dir,id),dir)
end

function Mine.choices()
    local list={}
    local map=liveMaps()
    for dir,id in pairs(map) do
        list[#list+1]={dir=dir,modId=id,title=caption(dir,id)}
    end
    table.sort(list,function(a,b)
        if a.title~=b.title then return a.title<b.title end
        return a.dir<b.dir
    end)
    return list
end

local function makeLabel(id,rec)
    local label={type=rec.kind,key="CML_Local_"..id}
    local props=Registry.buildLabelProps(label)
    local p=rec.props
    Personal.apply(props,p,rec.kind)
    props.explicitInk=p.r~=nil or p.g~=nil or p.b~=nil or p.a~=nil
    props.text={cn=p.cn,en=p.en}
    return props
end

function Mine.rows()
    Mine.snapshot()
    local map=liveMaps()
    local rows={}
    for id,rec in pairs(state.entries) do
        local full=makeLabel(id,rec)
        rows[#rows+1]={scope="mine",id=id,key=full.key,type=rec.kind,rawLabel=full,
            x=full.x,y=full.y,scale=full.scale,minZoom=full.minZoom,maxZoom=full.maxZoom,
            groundOverride=rec.props.groundOverride,
            textCn=rec.props.cn or "",textEn=rec.props.en or "",source=caption(rec.dir,rec.modId),
            dir=rec.dir,modId=rec.modId,paused=map[rec.dir]~=rec.modId}
    end
    table.sort(rows,function(a,b) return tonumber(a.id:sub(2))>tonumber(b.id:sub(2)) end)
    return rows
end

function Mine.visit(visit)
    Mine.snapshot()
    if not state.seq or state.seq==0 then return end
    local map=liveMaps()
    local ids={}
    for id,rec in pairs(state.entries) do
        if map[rec.dir]==rec.modId then ids[#ids+1]=id end
    end
    table.sort(ids)
    for _,id in ipairs(ids) do
        local rec=state.entries[id]
        local full=makeLabel(id,rec)
        visit(full,rec.modId~="" and {rec.modId} or nil,id)
    end
end

local function save(id,rec,expected)
    local store=getModStorage()
    local prev=slots.load(store)
    if prev.raw~=expected or prev.seq>=999999999 or (id and not prev.entries[id]) then return end
    if rec then
        local old=id and prev.entries[id]
        local map=liveMaps()
        if map[rec.dir]~=rec.modId and not (old and old.dir==rec.dir and old.modId==rec.modId) then return end
        id=id or ("p"..(prev.seq+1))
        rec.props=Json.object(rec.props)
        if not valid(rec,id,prev.seq+1) then return end
        local base=Registry.resolveTemplate(rec.kind)
        if not Templates.valid(rec.kind,rec.props.minZoom or base.minZoom,rec.props.maxZoom or base.maxZoom) then return end
    elseif not id then return end
    prev.entries[id]=rec
    local check=slots.commit(store,prev)
    if not check then return end
    state,readFailed=check,false
    return id
end

function Mine.save(id,rec,expected)
    local ok,result=pcall(save,id,rec,expected)
    if ok then return result end
end
return Mine
