-- A directory must be present in the loaded lots AND belong to an active
-- mod. Workshop IDs are display metadata, never keys for matching maps.
local Map=require("CML_MapIndex")
local Engine=require("CML_Engine")
local Index=require("CML_ModIndex")
local Registry=require("CML_Registry")
local Maps={filters={"All","Todo","Auto","Named","Check"}}
local order={Todo=1,Auto=2,Named=3,Check=4}

local function catalog()
    local exact,normalized={},{}
    for _,mod in ipairs(Registry.mods) do
        for _,alias in ipairs(mod.modIds) do
            exact[Index.trimLeadingSlash(alias)]=true
            local norm=Index.normalizeModId(alias)
            if norm~="" then normalized[norm]=true end
        end
    end
    return exact,normalized
end

function Maps.inspect(ui)
    local index=Map.ensure()
    if not index then return {},"Pending" end
    local ok,mods=pcall(function() return getActivatedMods() end)
    if not ok or not mods then return {},"Incomplete" end
    local active=Index.build(mods)
    if not active.complete then return {},"Incomplete" end
    local exact,normalized=catalog()
    local facts=Engine.authorTownFacts(ui,index)
    local rows={}
    for _,entry in ipairs(index.maps) do
        local id=entry.modId
        local norm=Index.normalizeModId(id)
        local collision=(active.normalizedCount[norm] or 0)>1
        local known=exact[id] or (normalized[norm] and not collision)
        if id and active.trimmed[id] and entry.lots and not entry.issue and not known then
            local x,y,scale=Map.nameCenter(entry)
            local observed=facts and facts.byDir[entry.dir]
            local state,reason="Check",nil
            if collision or norm=="" then reason="Ambiguous"
            elseif index.unresolved then reason="Incomplete"
            elseif not facts then reason="Scan"
            elseif observed then state=observed.state
            elseif x then state="Todo"
            else reason="NoCenter" end
            -- A proven existing town is a better point than a geometric
            -- center. A fallback disk lot is only safe for navigation.
            if observed then x,y=observed.x,observed.y end
            rows[#rows+1]={
                state=state,reason=reason,modId=id,dir=entry.dir,title=entry.title or entry.dir,
                workshopId=entry.workshopId or "",rank=entry.rank,revision=Map.revision(),
                x=x or entry.lotAnchor.x,y=y or entry.lotAnchor.y,scale=scale or 3.5,
                name=observed and observed.name or nil,
            }
        end
    end
    table.sort(rows,function(a,b)
        if a.state~=b.state then return order[a.state]<order[b.state] end
        return a.rank<b.rank
    end)
    local warning
    if index.unresolved or #index.maps==0 then warning="Incomplete"
    elseif not facts and #rows>0 then warning="Scan" end
    return rows,warning
end

function Maps.current(ui,old)
    if not old or old.revision~=Map.revision() then return false end
    for _,v in ipairs(Maps.inspect(ui)) do
        if v.dir==old.dir and v.modId==old.modId then
            return v.state==old.state and v.x==old.x and v.y==old.y and v.reason==old.reason
                and v.workshopId==old.workshopId and v.name==old.name and v.title==old.title and v.scale==old.scale
        end
    end
    return false
end

-- Avoid silently merging a new map into a different logical ID. The
-- candidate dropdown can predate a hot reload, so verify its exact ID.
function Maps.prepare(win,row)
    if not Maps.current(win.mapUI,row) then return nil,"Stale" end
    if row.reason then return nil,row.reason end
    local idx
    for i,c in ipairs(win.candidates) do
        if c.modId==row.modId and not c.isCataloged then idx=i; break end
    end
    if not idx then return nil,"Stale" end
    local candidate=win.candidates[idx]
    local root=candidate.logicalId
    local id,n=root,1
    while Registry.modsById[id] do
        n=n+1
        id=root.."_"..n
    end
    local text=row.title
    if row.state=="Named" and row.name and not row.name:find("^MapLabel_") then text=row.name end
    text=Registry.singleLine(text)
    return {index=idx,id=id,text=text,workshopId=row.workshopId~="" and row.workshopId or candidate.workshopId}
end

return Maps
