-- Read-only comparison of two normalized PackSchema DTOs. No map, file,
-- clipboard or registry access. Result rows never alias either input.
local limits=require("CML_PackSchema").LIMITS
local Maintenance={}

local function copy(v)
    if type(v)~="table" then return v end
    local out={}
    for k,item in pairs(v) do out[k]=copy(item) end
    return out
end

local function same(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end

-- Match activation IDs as a set. Changing a navigation center or supplying
-- a previously unknown Workshop ID does not change the logical map.
local function sameSource(a,b)
    if a.type~=b.type then return false end
    if a.workshopId~="" and b.workshopId~="" and a.workshopId~=b.workshopId then return false end
    local ids={}
    for _,id in ipairs(a.modIds) do ids[id]=true end
    for _,id in ipairs(b.modIds) do
        if ids[id]==nil then return false end
        ids[id]=false
    end
    for _,missing in pairs(ids) do if missing then return false end end
    return true
end

-- Manager.deepCopy duplicates regionsById independently. Rebuild the
-- lookup from the ordered array. Schema.validatePack is the raw boundary.
local function index(pack)
    if type(pack)~="table" or type(pack.regionsById)~="table" or
        type(pack.regions)~="table" or #pack.regions>limits.MAX_REGIONS_PER_PACK then return nil end
    local byId,total={},0
    for _,r in ipairs(pack.regions) do
        if not r.id or byId[r.id] then return nil end
        total=total+#r.symbols
        if total>limits.MAX_SYMBOLS_PER_PACK then return nil end
        local symbols={}
        byId[r.id]={region=r,symbols=symbols}
        for _,s in ipairs(r.symbols) do
            if not s.id or s.userDefined or s.isShared or symbols[s.id] or
                s.uid~=pack.packId.."/"..r.id.."/"..s.id then return nil end
            symbols[s.id]=s
        end
    end
    if total~=pack.symbolCount then return nil end
    return byId
end

-- before may be nil for a first import. vanillaIconIds is an optional
-- static set. Without it we make no guesses about undeclared icon IDs.
function Maintenance.diff(before,after,vanillaIconIds)
    local old={}
    if before then old=index(before) end
    local new=index(after)
    if not old or not new or (before and before.packId~=after.packId) then
        return nil,"UI_CML_Manage_Invalid"
    end
    local d={previous=before and before.version or "-",current=after.version,
        versionChanged=before~=nil and before.version~=after.version,
        added=0,changed=0,removed=0,unchanged=0,marks={},meta={},
        moved=0,uncertain=0,moves={},conflicts=0,unattributed=0,conflictRegions={}}
    local declared={}
    for _,mod in ipairs(after.requiredIconMods) do
        for _,id in ipairs(mod.symbolIds) do declared[id]=true end
    end
    local function field(id,k,a,b)
        if not same(a,b) then
            d.meta[#d.meta+1]={id=id,field=k,before=copy(a),after=copy(b)}
        end
    end
    local function mark(kind,r,s,prior,source)
        local moved=prior~=nil and (prior.x~=s.x or prior.y~=s.y)
        -- Legacy exports number symbols by their order. A different caption
        -- at a different point is not reliable evidence of a move.
        local uncertain=moved and (s.id:match("^txt_%d+$") or s.id:match("^ico_%d+$"))
            and (s.kind~=prior.kind or (s.text or s.symbolId)~=(prior.text or prior.symbolId))
        if uncertain then moved=false;d.uncertain=d.uncertain+1 end
        local unattributed=kind~="removed" and (r.id=="misc_region" or r.scope.type=="global"
            or (s.kind=="texture" and vanillaIconIds~=nil and not vanillaIconIds[s.symbolId]
                and not declared[s.symbolId]))
        local row={kind=kind,s=copy(s),prior=copy(prior),regionId=r.id,source=source,
            moved=moved,uncertain=uncertain==true,conflict=d.conflictRegions[r.id]==true,unattributed=unattributed}
        d[kind]=d[kind]+1
        d.marks[#d.marks+1]=row
        if moved then
            d.moved=d.moved+1
            d.moves[d.moved]=row
        end
        if unattributed then d.unattributed=d.unattributed+1 end
    end
    for _,k in ipairs({"name","author","version","defaultEnabled","requiredIconMods"}) do
        local v
        if before then v=before[k] end
        field(after.packId,k,v,after[k])
    end
    for _,r in ipairs(after.regions) do
        local prior=old[r.id] and old[r.id].region
        local source=copy(r.scope)
        if prior then
            for _,k in ipairs({"name","scope","defaultEnabled"}) do field(r.id,k,prior[k],r[k]) end
            if not sameSource(prior.scope,r.scope) then
                d.conflictRegions[r.id]=true
                d.conflicts=d.conflicts+1
            end
        else
            field(r.id,"region",nil,r.name)
            field(r.id,"scope",nil,r.scope)
        end
        local lookup=old[r.id] and old[r.id].symbols
        if d.conflictRegions[r.id] then lookup=nil end
        for _,s in ipairs(r.symbols) do
            local prev=lookup and lookup[s.id]
            if not prev then mark("added",r,s,nil,source)
            elseif same(prev,s) then mark("unchanged",r,s,nil,source)
            else mark("changed",r,s,prev,source) end
            if lookup then lookup[s.id]=nil end
        end
    end
    for _,r in ipairs(before and before.regions or {}) do
        if not new[r.id] then field(r.id,"region",r.name,nil) end
        local source=copy(r.scope)
        for _,s in ipairs(r.symbols) do
            if old[r.id].symbols[s.id] then mark("removed",r,s,nil,source) end
        end
    end
    return d
end

return Maintenance
