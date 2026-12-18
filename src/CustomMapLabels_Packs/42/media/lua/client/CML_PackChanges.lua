-- File pack maintenance. Work only on a fresh decode of the entry snapshot.
local Json=require("CML_Json")
local Schema=require("CML_PackSchema")
local Exporter=require("CML_PackExporter")
local Changes={}
local stale="UI_CML_Export_ErrBasePackStale"
local invalid="UI_CML_Manage_Invalid"

local function same(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end

-- Compare normalized data by stable UID, independent of region/symbol order.
function Changes.diff(before,after)
    local old={}
    local d={previous=before and before.version or "-",added=0,changed=0,removed=0,unchanged=0,marks={},meta={}}
    local function mark(kind,s,prior)
        d[kind]=d[kind]+1
        d.marks[#d.marks+1]={kind=kind,s=s,prior=prior}
    end
    local function field(id,k,a,b)
        if not same(a,b) then
            d.meta[#d.meta+1]={id=id,field=k,before=a,after=b}
        end
    end
    for _,k in ipairs({"name","author","version","defaultEnabled","requiredIconMods"}) do
        local v
        if before then v=before[k] end
        field(after.packId,k,v,after[k])
    end
    for _,r in ipairs(before and before.regions or {}) do
        for _,s in ipairs(r.symbols) do old[s.uid]=s end
    end
    for _,r in ipairs(after.regions) do
        local prior=before and before.regionsById[r.id]
        if not prior then field(r.id,"region",nil,r.name) end
        for _,k in ipairs({"name","scope","defaultEnabled"}) do
            if prior then field(r.id,k,prior[k],r[k])
            elseif k=="scope" then field(r.id,k,nil,r[k]) end
        end
        for _,s in ipairs(r.symbols) do
            local prev=old[s.uid]
            if not prev then mark("added",s)
            elseif same(prev,s) then mark("unchanged",s)
            else mark("changed",s,prev) end
            old[s.uid]=nil
        end
    end
    for _,r in ipairs(before and before.regions or {}) do
        if not after.regionsById[r.id] then field(r.id,"region",r.name,nil) end
        for _,s in ipairs(r.symbols) do if old[s.uid] then mark("removed",s) end end
    end
    return d
end

local function match(a,b)
    return a and b and a.uid~=b.uid and a.kind==b.kind and (a.text or a.symbolId)==(b.text or b.symbolId)
        and a.minZoom<=b.maxZoom and b.minZoom<=a.maxZoom and (a.x-b.x)^2+(a.y-b.y)^2<=1.25^2
end

-- One prior partner per mark bounds a stack of N identical points to N-1
-- suggestions. Recompute after each confirmed removal. Never auto-delete.
function Changes.duplicates(pack)
    local rows,buckets={},{}
    for _,r in ipairs(pack.regions) do
        for _,s in ipairs(r.symbols) do
            local prefix=s.kind.."/"..(s.text or s.symbolId).."/"
            local x,y=math.floor(s.x/1.25),math.floor(s.y/1.25)
            local partner
            for dx=-1,1 do
                for dy=-1,1 do
                    local near=buckets[prefix..(x+dx).."/"..(y+dy)]
                    if near then
                        for i=#near,1,-1 do
                            if match(near[i],s) then partner=near[i]; break end
                        end
                    end
                    if partner then break end
                end
                if partner then break end
            end
            if partner then rows[#rows+1]={a=partner,b=s} end
            local k=prefix..x.."/"..y
            local list=buckets[k] or {}
            buckets[k]=list
            list[#list+1]=s
        end
    end
    return rows
end

function Changes.iconIds()
    local ok,ids=pcall(function()
        local db=MapSymbolDefinitions.getInstance()
        local result={}
        for i=0,db:getSymbolCount()-1 do
            local id=db:getSymbolByIndex(i):getId()
            if type(id)=="string" and id~="" and #id<=Schema.LIMITS.MAX_NAME_LENGTH then
                result[#result+1]=id
            end
        end
        table.sort(result)
        return result
    end)
    return ok and ids or {}
end

local function iconExists(id)
    local ok,def=pcall(function() return MapSymbolDefinitions.getInstance():getSymbolById(id) end)
    if ok then return def~=nil end
    return nil
end

-- A broken registry must not turn every selected icon into a missing one.
function Changes.checkIcons(check)
    if not check then return true end
    if iconExists(check.target)~=true then return false,"UI_CML_Manage_BadIcon" end
    if not Exporter.VANILLA_SYMBOL_IDS[check.target] then
        local now=Exporter.analyzeCustomIcons({{kind="texture",symbolId=check.target}})
        if not same(check.origin,now.requiredIconMods[1]) then return false,"UI_CML_Manage_IconChanged" end
    end
    for id in pairs(check.missing) do
        if iconExists(id)~=false then return false,"UI_CML_Manage_IconChanged" end
    end
    return true
end

local function prune(dto,removed)
    for _,region in ipairs(dto.regions) do
        for _,s in ipairs(region.symbols) do
            if s.kind=="texture" then removed[s.symbolId]=nil end
        end
    end
    local deps=dto.requiredIconMods
    if not deps or deps==Json.null then return end
    for i=#deps,1,-1 do
        local ids=deps[i].symbolIds
        if ids and ids~=Json.null and #ids>0 then
            for n=#ids,1,-1 do if removed[ids[n]] then table.remove(ids,n) end end
            if #ids==0 then table.remove(deps,i) end
        end
    end
end

local function dependency(dto,id,check)
    if Exporter.VANILLA_SYMBOL_IDS[id] then return true end
    local deps=dto.requiredIconMods
    if not deps or deps==Json.null then deps=Json.array(); dto.requiredIconMods=deps end
    local analysis=Exporter.analyzeCustomIcons({{kind="texture",symbolId=id}})
    local extra=analysis.requiredIconMods[1]
    check.origin=extra
    local dest
    for _,mod in ipairs(deps) do
        local modId=mod.modId:gsub("^\\+","")
        if extra and modId==extra.modId then
            dest=mod
            if mod.workshopId and mod.workshopId~=Json.null and mod.workshopId~="" and
                extra.workshopId and extra.workshopId~="" and extra.workshopId~=mod.workshopId then
                return false,"UI_CML_ToolsIconConflict"
            end
        end
        if mod.symbolIds and mod.symbolIds~=Json.null then
            for _,sid in ipairs(mod.symbolIds) do
                if sid==id then
                    if extra and modId~=extra.modId then return false,"UI_CML_ToolsIconConflict" end
                    return true
                end
            end
        end
    end
    if not extra then return false,"UI_CML_Manage_Unattributed" end
    if not dest then
        dest=Json.object({modId=extra.modId,name=extra.name})
        deps[#deps+1]=dest
    end
    if not dest.workshopId or dest.workshopId==Json.null or dest.workshopId=="" then dest.workshopId=extra.workshopId end
    if not dest.symbolIds or dest.symbolIds==Json.null then dest.symbolIds=Json.array() end
    dest.symbolIds[#dest.symbolIds+1]=id
    return true
end

local function batch(dto,regions,session,cmd,info,uniqueId)
    local src=regions[session.row.regionId]
    if not src or #session.selection==0 then return false,stale end
    local selected={}
    for _,i in ipairs(session.selection) do
        local s=src.symbols[i]
        if not s or not session.base[i] or s.id~=session.base[i].id or selected[i] then return false,stale end
        selected[i]=true
    end
    if cmd.kind=="replace" then
        local check={target=cmd.target,missing={}}
        if not cmd.target or iconExists(cmd.target)~=true then return false,"UI_CML_Manage_BadIcon" end
        local removed={}
        for i,s in ipairs(src.symbols) do
            if selected[i] and s.kind=="texture" then
                local exists=iconExists(s.symbolId)
                if exists==nil then return false,"UI_CML_Manage_IconChanged" end
                if not exists then
                    removed[s.symbolId]=true
                    check.missing[s.symbolId]=true
                    s.symbolId=cmd.target
                    info.count=info.count+1
                end
            end
        end
        if info.count==0 then return false,"UI_CML_Manage_NoMissing" end
        info.iconCheck=check
        prune(dto,removed)
        return dependency(dto,cmd.target,check)
    end
    local dst=regions[cmd.target]
    if not dst or dst==src then return false,"UI_CML_Manage_Other" end
    if cmd.kind~="move" and cmd.kind~="copy" then return false,invalid end
    if cmd.kind=="copy" then
        local count=#session.selection
        for _,r in ipairs(dto.regions) do count=count+#r.symbols end
        if count>Schema.LIMITS.MAX_SYMBOLS_PER_PACK then return false,"UI_CML_Import_OverBudget" end
    end
    local used,keep={},Json.array()
    for _,s in ipairs(dst.symbols) do used[s.id]=true end
    -- Reserve non-colliding IDs before allocating suffixes.
    local collision={}
    for i,s in ipairs(src.symbols) do
        if selected[i] then collision[i]=used[s.id]; used[s.id]=true end
    end
    for i,s in ipairs(src.symbols) do
        if selected[i] then
            local item={}
            for k,v in pairs(s) do item[k]=v end
            if collision[i] then
                item.id=uniqueId(s.id,used)
                info.renamed=info.renamed+1
            end
            dst.symbols[#dst.symbols+1]=Json.object(item)
            info.count=info.count+1
        end
        if not selected[i] or cmd.kind=="copy" then keep[#keep+1]=s end
    end
    src.symbols=keep
    return true
end

local function rename(target,cmd)
    if not cmd.cn and not cmd.en then return end
    if type(target.name)~="table" then target.name=Json.object({cn=target.name,en=target.name}) end
    if cmd.cn then target.name.cn=cmd.cn end
    if cmd.en then target.name.en=cmd.en end
end

local function update(dto,regions,entry,cmd,info,uniqueId)
    if cmd.kind=="pack" then
        rename(dto,cmd)
        if cmd.version~=nil then dto.version=cmd.version end
        if cmd.author~=nil then dto.author=cmd.author end
    elseif cmd.kind=="region" or cmd.kind=="new" then
        local reg=regions[cmd.id]
        if cmd.kind=="new" then
            if reg then return false,"UI_CML_ToolsConflict" end
            reg=Json.object({id=cmd.id,scope=Json.object({type="vanilla"}),symbols=Json.array()})
            dto.regions[#dto.regions+1]=reg
        elseif not reg then return false,stale end
        rename(reg,cmd)
        if cmd.ids~=nil or cmd.wid~=nil then
            local scope=reg.scope
            if cmd.ids~=nil then
                local ids=Json.array()
                local text=cmd.ids:match("^%s*(.-)%s*$")
                if text~="" then
                    if text:sub(1,1)=="[" then
                        ids=Json.decode(text)
                        if Json.getContainerType(ids)~="array" or #ids==0 then return false,invalid end
                    else ids[1]=text end
                end
                scope.modIds=#ids>0 and ids or nil
                scope.type=#ids>0 and "mod" or (scope.type=="global" and "global" or "vanilla")
                scope.workshopId=nil
            end
            if cmd.wid and cmd.wid~="" then
                if scope.type~="mod" then return false,invalid end
                scope.workshopId=cmd.wid
            else scope.workshopId=nil end
        end
    elseif cmd.kind=="dedupe" then
        local keep,drop
        for _,reg in ipairs(entry.pack.regions) do
            for _,s in ipairs(reg.symbols) do
                if s.uid==cmd.keep then keep=s end
                if s.uid==cmd.drop then drop=s end
            end
        end
        if not match(keep,drop) then return false,stale end
        for _,reg in ipairs(dto.regions) do
            for i,s in ipairs(reg.symbols) do
                if dto.packId.."/"..reg.id.."/"..s.id==drop.uid then
                    table.remove(reg.symbols,i)
                    if s.kind=="texture" then prune(dto,{[s.symbolId]=true}) end
                    return true
                end
            end
        end
        return false,stale
    elseif cmd.session and cmd.session.row.entry==entry then
        return batch(dto,regions,cmd.session,cmd,info,uniqueId)
    else return false,invalid end
    return true
end

function Changes.build(entry,cmd,uniqueId)
    if not entry or entry.source~="file" then return nil,"UI_CML_ToolsLocal" end
    local dto=Json.decode(entry.rawText,{maxLength=Schema.LIMITS.MAX_FILE_CHARS,maxDepth=Schema.LIMITS.MAX_JSON_DEPTH})
    if not dto or not dto.regions or dto.packId~=entry.packId then return nil,stale end
    local regions={}
    for _,reg in ipairs(dto.regions) do regions[reg.id]=reg end
    local info={count=0,renamed=0}
    local ok,why=update(dto,regions,entry,cmd,info,uniqueId)
    if not ok then return nil,why end
    if cmd.kind~="pack" or cmd.version==nil then dto.version=Exporter.bumpPatchVersion(entry.pack.version) end
    local text,err=Json.encode(dto)
    return text,err,info
end

return Changes
