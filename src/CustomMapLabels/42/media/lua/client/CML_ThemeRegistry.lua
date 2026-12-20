-- P5.1 prototype. No discovery, texture requests or storage writes on require.
local Data=require("CML_ThemeData")
local Json=require("CML_JsonCodec")
local Registry={}
local direct,discovered,revision={},{},0
local manifest="media/cml/themes.json"
local maxLength,maxPresets,maxProvider,maxPixels=32768,128,16,2097152
local slots={ninePatchFrame=129,bgTexture=512,panelBackdropSprite=1024,emblemBadge=256,watermark=512}
local fields={id=true,version=true,basePreset=true,nameKey=true,assets=true,colors=true,
    density=true,panelOpacity=true,sourceProfiles=true}
local function object(t,allowed)
    if type(t)~="table" or Json.isNull(t) then return false end
    local mt=getmetatable(t)
    if mt~=nil and mt~=getmetatable(Json.object()) then return false end
    for k in pairs(t) do if not allowed[k] then return false end end
    return true
end
local function copy(v)
    if type(v)~="table" then return v end
    local out={}
    for k,item in pairs(v) do out[k]=copy(item) end
    return out
end
local function integer(n,max)
    return type(n)=="number" and n>=1 and n<=max and n==math.floor(n)
end
local function namespace(id)
    if type(id)~="string" or #id>80 then return nil end
    local owner,key=id:match("^([a-z0-9][a-z0-9_%-]*)%.([a-z0-9][a-z0-9_%-]*)$")
    if not owner or #owner>48 or #key>40 or owner=="cml" or owner=="custommaplabels"
        or owner=="custommaplabels_packs" or Data.presets[owner] then return nil end
    return owner
end
-- Reference validation is independent of installation and asset availability.
function Registry.validateReference(ref)
    return object(ref,{id=true,version=true}) and namespace(ref.id)~=nil and integer(ref.version,999999)
end
local function official(id)
    return type(id)=="string" and id~="classic_vanilla" and Data.presets[id]~=nil
end
local function safePath(owner,path)
    local prefix="media/ui/"..owner.."/"
    if type(path)~="string" or #path>160 or path:sub(1,#prefix)~=prefix then return false end
    local tail=path:sub(#prefix+1)
    if tail:sub(1,1)=="/" or tail:find("//",1,true) or tail:sub(-4)~=".png" then return false end
    local stem=tail:sub(1,-5)
    return stem:match("^[a-z0-9_%-/]+$")~=nil and stem:sub(-1)~="/"
end
local profileKeys={followMapColor=true,textColor=true,haloColor=true}
local function profiles(value)
    -- Check the container before reading nested keys, including for direct
    -- Lua registrations. Do not accept bare arrays or inherited defaults.
    if not object(value,Data.defaultProfiles) then return false end
    for key in pairs(Data.defaultProfiles) do
        if not object(value[key],profileKeys) then return false end
    end
    return Data.validProfiles(value)
end
-- Declared dimensions are budgets only. The asset pipeline must independently
-- verify PNG dimensions, alpha, nine-patch rulers and origin before delivery.
local function validate(d,provider)
    if not object(d,fields) then return false,"fields" end
    local owner=namespace(d.id)
    if not owner or (provider and provider~=owner) then return false,"namespace" end
    if not integer(d.version,999999) or not official(d.basePreset) then return false,"base/version" end
    if type(d.nameKey)~="string" or #d.nameKey>100 or not d.nameKey:match("^UI_CML_Theme_[A-Za-z0-9_]+$") then return false,"nameKey" end
    if d.density~=nil and (type(d.density)~="string" or not Data.densities[d.density]) then return false,"density" end
    if d.sourceProfiles~=nil and not profiles(d.sourceProfiles) then return false,"sourceProfiles" end
    if d.panelOpacity~=nil and not (type(d.panelOpacity)=="number" and d.panelOpacity>=0 and d.panelOpacity<=1) then return false,"opacity" end
    if d.colors~=nil then
        if not object(d.colors,Data.presets[d.basePreset].colors) then return false,"colors" end
        for _,v in pairs(d.colors) do
            if type(v)~="string" or #v~=7 or not v:match("^#[0-9A-Fa-f]+$") then return false,"rgb" end
        end
    end
    if d.assets~=nil then
        if not object(d.assets,slots) then return false,"slots" end
        for k,a in pairs(d.assets) do
            if not object(a,{path=true,width=true,height=true}) or not safePath(owner,a.path)
                or not integer(a.width,slots[k]) or not integer(a.height,slots[k]) then return false,"asset" end
            if k=="ninePatchFrame" and (a.width~=129 or a.height~=129 or not a.path:match("_b42_9patch%.png$")) then return false,"frame" end
        end
    end
    return true,owner
end
-- Charge each reference, including a texture shared by two presets. A
-- provider cannot reset these limits by mixing direct and file registration.
local function reserve(budget,d)
    budget.count=budget.count+1
    if budget.count>maxProvider then return "provider capacity" end
    for _,a in pairs(d.assets or {}) do
        budget.pixels=budget.pixels+a.width*a.height
        if budget.pixels>maxPixels then return "pixel budget" end
        local prev=budget.paths[a.path]
        if prev and (prev.width~=a.width or prev.height~=a.height) then return "asset dimensions" end
        budget.paths[a.path]=a
    end
end
local function usage(owner,includeDiscovered)
    local budget={count=0,pixels=0,paths={}}
    local function add(set)
        for id,d in pairs(set) do if namespace(id)==owner then reserve(budget,d) end end
    end
    add(direct)
    if includeDiscovered then add(discovered) end
    return budget
end
local function count(t)
    local n=0
    for _ in pairs(t) do n=n+1 end
    return n
end
function Registry.registerPreset(def)
    local ok,owner=validate(def)
    if not ok then return false,owner end
    if direct[def.id] or discovered[def.id] then return false,"duplicate" end
    if count(direct)+count(discovered)>=maxPresets then return false,"capacity" end
    local why=reserve(usage(owner,true),def)
    if why then return false,why end
    direct[def.id]=copy(def)
    revision=revision+1
    return true
end
function Registry.listPresets()
    local ids,out={},{}
    for _,set in ipairs({direct,discovered}) do
        for id in pairs(set) do ids[#ids+1]=id end
    end
    table.sort(ids)
    for _,id in ipairs(ids) do out[#out+1]=copy(direct[id] or discovered[id]) end
    return out
end
function Registry.resolve(ref,base)
    local p=copy(Data.presets[official(base) and base or Data.defaultModernTheme])
    if not official(base) then return p,"invalid" end
    if ref==nil then return p,"official" end
    if not Registry.validateReference(ref) then return p,"invalid" end
    local d=direct[ref.id] or discovered[ref.id]
    if not d then return p,"missing" end
    if d.version~=ref.version then return p,"version" end
    if d.basePreset~=base then return p,"base" end
    p.id,p.nameKey,p.version,p.basePreset=d.id,d.nameKey,d.version,base
    p.panelOpacity=d.panelOpacity or p.panelOpacity
    p.density=d.density
    -- Preset suggestions only. Saving or applying them is the caller's choice.
    p.sourceProfiles=copy(d.sourceProfiles)
    for k,v in pairs(d.colors or {}) do p.colors[k]=Data.color(v,p.colors[k].a) end
    if d.colors and d.colors.accent and not d.colors.accentFg then p.colors.accentFg=Data.accentForeground(p.colors.accent) end
    for k,a in pairs(d.assets or {}) do p.assets[k]=a.path end
    p.assetMeta=copy(d.assets or {})
    return p,"ok"
end
function Registry.revision() return revision end
local function readManifest(rawId)
    local opened,r=pcall(getModFileReader,rawId,manifest)
    -- Some B42 APIs expose a leading slash on activated IDs but expect the
    -- bare spelling for lookups. Never retry a successfully opened stream.
    local bare=rawId:gsub("^\\+","")
    if (not opened or not r) and bare~=rawId then
        local retry,value=pcall(getModFileReader,bare,manifest)
        if not opened and not value then return nil,"open" end
        opened,r=retry,value
    end
    if not opened then return nil,"open" end
    if not r then return nil end
    local ok,raw=pcall(function()
        local lines,n={},0
        while true do
            local line=r:readLine()
            if line==nil then break end
            if type(line)~="string" then return nil end
            n=n+#line+(#lines>0 and 1 or 0)
            if n>maxLength or #lines>=2048 then return nil end
            lines[#lines+1]=line
        end
        return table.concat(lines,"\n")
    end)
    local closed,result=pcall(function() return r:close() end)
    if not ok or not raw or not closed or result==false then return nil,"read" end
    local parsed,doc=pcall(Json.decode,raw,{maxLength=maxLength,maxDepth=6})
    if not parsed or not object(doc,{format=true,presets=true}) or doc.format~="CML_THEMES_V1"
        or Json.getContainerType(doc.presets)~="array" or #doc.presets<1 or #doc.presets>maxProvider then return nil,"manifest" end
    return doc.presets
end
local function activated()
    local list=getActivatedMods()
    if type(list)~="table" and type(list)~="userdata" then return nil end
    local java=list.size and list.get
    local n=java and list:size() or #list
    if n~=0 and not integer(n,4096) then return nil end
    local ids,seen={},{}
    for i=1,n do
        local id
        if java then id=list:get(i-1) else id=list[i] end
        if type(id)~="string" then return nil end
        local key=id:gsub("^\\+","")
        if #key<=48 and key:match("^[A-Za-z0-9][A-Za-z0-9_%-]*$") and not seen[id] then
            ids[#ids+1]=id
            seen[id]=true
        end
    end
    table.sort(ids)
    return ids
end
-- Refresh replaces discovered records only. Failed enumeration preserves the
-- previous generation. A bad manifest is quarantined as a whole.
function Registry.refresh()
    local ok,ids=pcall(activated)
    if not ok or not ids or type(getModFileReader)~="function" then return false,{"unavailable"} end
    local nextSet,issues,providers={},{},{}
    for _,raw in ipairs(ids) do
        local owner=raw:gsub("^\\+",""):lower()
        providers[owner]=(providers[owner] or 0)+1
    end
    local total=count(direct)
    for _,raw in ipairs(ids) do
        local owner=raw:gsub("^\\+",""):lower()
        local defs,problem=readManifest(raw)
        if defs then
            local batch,budget={},usage(owner,false)
            if providers[owner]>1 then problem="ambiguous provider"
            elseif total+#defs>maxPresets then problem="capacity" end
            for _,d in ipairs(defs) do
                if problem then break end
                local valid,value=validate(d,owner)
                if not valid then problem=value
                elseif batch[d.id] or direct[d.id] or nextSet[d.id] then problem="duplicate"
                else
                    problem=reserve(budget,d)
                    batch[d.id]=d
                end
            end
            if not problem then
                for id,d in pairs(batch) do nextSet[id]=copy(d) end
                total=total+#defs
            end
        end
        if problem then issues[#issues+1]=raw.." / "..problem end
    end
    discovered=nextSet
    revision=revision+1
    return true,issues
end
return Registry
