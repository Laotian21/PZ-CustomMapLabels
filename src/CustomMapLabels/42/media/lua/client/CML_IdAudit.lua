-- Read-only author diagnostics. Never use workshop membership for activation.
local Index=require("CML_ModIndex")
local Registry=require("CML_Registry")
local Audit={}

local function keys(set)
    local list={}
    for k in pairs(set) do list[#list+1]=k end
    table.sort(list)
    return list
end

local function group(groups,key)
    if not groups[key] then groups[key]={} end
    return groups[key]
end

local function readWorkshop(raw)
    local info=getModInfoByID(raw)
    if not info or type(info.getWorkshopID)~="function" then return end
    return info:getWorkshopID()
end

local function workshop(id,variants)
    if type(getModInfoByID)~="function" then return end
    local candidates={id,"\\"..id}
    for raw in pairs(variants or {}) do
        if raw~=id and raw~=candidates[2] then candidates[#candidates+1]=raw end
    end
    for _,raw in ipairs(candidates) do
        local ok,w=pcall(readWorkshop,raw)
        if ok and type(w)=="string" and w:match("^[0-9]+$") then return w end
    end
end

function Audit.inspect()
    local ok,list=pcall(function() return getActivatedMods() end)
    local active=Index.build(ok and list or nil)
    local complete=ok and list~=nil and active.complete
    local rows,aliases,normalized,projects,live={},{},{},{},{}
    local warnings=0
    local function add(kind,name,detail,info)
        if not info then warnings=warnings+1 end
        rows[#rows+1]={kind=kind,name=name,detail=detail,info=info==true}
    end
    if not complete then add("Incomplete","Mod ID","getActivatedMods") end
    for id in pairs(active.trimmed) do
        local norm=Index.normalizeModId(id)
        if norm~="" then group(live,norm)[id]=true end
    end
    local visited,variants={},{}
    for raw in pairs(active.exact) do
        local id=Index.trimLeadingSlash(raw)
        if raw~=id then group(variants,id)[raw]=true end
    end
    for _,m in ipairs(Registry.mods) do
        local w=tostring(m.workshopId or "")
        if w:match("^[0-9]+$") then group(projects,w)[m.id]=true
        else add("NoWid",m.id,table.concat(m.modIds,", ")) end
        for _,raw in ipairs(m.modIds) do
            local id=Index.trimLeadingSlash(raw)
            local norm=Index.normalizeModId(id)
            local owners=group(aliases,id)
            if owners[m.id] then add("Repeat",m.id,id) end
            owners[m.id]=true
            if norm~="" then group(normalized,norm)[id]=true end
            if active.trimmed[id] and not visited[id] then
                visited[id]=workshop(id,variants[id]) or ""
            end
            local found=visited[id]
            if found then
                if found=="" then add("Unavailable",m.id,id.." / "..w,true)
                elseif w~=found then add("Mismatch",m.id,id.." / "..w.." -> "..found) end
            end
        end
    end
    for id,owners in pairs(aliases) do
        local names=keys(owners)
        if #names>1 then add("Conflict",id,table.concat(names,", ")) end
    end
    for norm,ids in pairs(normalized) do
        local variants=keys(ids)
        local matches=keys(live[norm] or {})
        local entries={}
        for _,id in ipairs(variants) do
            entries[#entries+1]=id.." ("..table.concat(keys(aliases[id]),", ")..")"
        end
        if #variants>1 or #matches>1 then
            add("Ambiguous",table.concat(entries," / "),norm.." / "..table.concat(matches,", "))
        elseif complete and matches[1] and not ids[matches[1]] then
            add("Fallback",entries[1],matches[1])
        end
    end
    for wid,owners in pairs(projects) do
        local names=keys(owners)
        if #names>1 then add("Shared",wid,table.concat(names,", "),true) end
    end
    table.sort(rows,function(a,b)
        if a.info~=b.info then return not a.info end
        if a.kind~=b.kind then return a.kind<b.kind end
        if a.name~=b.name then return a.name<b.name end
        return a.detail<b.detail
    end)
    return rows,warnings,#Registry.mods
end

function Audit.show(win,width,font,tr,fit)
    local rows,warnings,total=Audit.inspect()
    local title=tr("UI_CML_Audit_Total",total,warnings,#rows-warnings)
    local lines={title}
    win.title=title
    local list=win.labelList
    for _,row in ipairs(rows) do
        local caption="["..tr("UI_CML_Audit_"..row.kind).."] "..Registry.singleLine(row.name)
        local detail=Registry.singleLine(row.detail)
        lines[#lines+1]=caption.."  "..detail
        list:addItem(fit(font,caption,width),{detail=fit(font,detail,width)},caption.." <LINE> "..detail)
    end
    if #rows==0 then list:addItem(tr("UI_CML_Audit_Clean"),{}) end
    win.auditText=table.concat(lines,"\n")
    list.selected=1
end

return Audit
