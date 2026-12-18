-- Explicit author action. Never reset Lua or reload player files here.
local Registry=require("CML_Registry")
local Engine=require("CML_Engine")
local CML=CustomMapLabels
local Reload={}
local busy=false

local function check(test,what)
    if not test then error("Invalid build: "..tostring(what)) end
end
local function text(v) return type(v)=="string" and v~="" end
local function finite(v) return type(v)=="number" and v==v and v-v==0 end
local function size(t)
    check(type(t)=="table","table expected")
    local n=0
    for _ in pairs(t) do n=n+1 end
    return n
end
local function dense(t)
    local n=size(t)
    for i=1,n do check(t[i]~=nil,"sparse array") end
    return n
end

local function read()
    local revision,names
    local function load(name,array)
        local expected
        CML._readBuild=function(kind,stamp,count,translations)
            check(kind==name and not expected and text(stamp),name)
            check(not revision or stamp==revision,"mixed build: "..name)
            expected,revision=count,stamp
            if kind=="CML_ModLabelsData" then names=translations end
        end
        local data=reloadLuaFile("media/lua/client/generated/"..name..".lua")
        CML._readBuild=nil
        check(expected and (array and dense(data) or size(data))==expected,name)
        return data
    end
    local r=Registry.newBuild()
    local templates=load("CML_TemplatesData")
    local mods=load("CML_ModLabelsData",true)
    local groups=load("CML_VanillaData",true)
    local rewrites=load("CML_VanillaRewritesData",true)
    local sites=load("CML_VanillaSites")
    check(size(names)>0 and size(sites)>0,"names or sites")
    local function named(key)
        local pair=names[key]
        check(text(key) and type(pair)=="table" and text(pair.cn) and text(pair.en),key)
    end
    local function style(v)
        for _,k in ipairs({"scale","rotation","anchorX","anchorY","r","g","b","a","minZoom","maxZoom"}) do
            if v[k]~=nil then check(finite(v[k]),k) end
        end
        check(not v.scale or (v.scale>0 and v.scale<=50),"scale")
        for _,k in ipairs({"r","g","b","a","anchorX","anchorY"}) do
            check(not v[k] or (v[k]>=0 and v[k]<=1),k)
        end
        for _,k in ipairs({"matchPerspective","applyZoom"}) do
            check(v[k]==nil or type(v[k])=="boolean",k)
        end
        check(not v.rotation or math.abs(v.rotation)<=360,"rotation")
        check((v.minZoom or 0)>=0 and (v.maxZoom or 24)<=24,"zoom bounds")
        check(not v.minZoom or not v.maxZoom or v.minZoom<=v.maxZoom,"zoom")
        check(v.userDefined==nil or v.userDefined==false,"userDefined")
    end
    for k,v in pairs(templates) do check(r.registerTemplate(k,v),k) end
    for _,k in ipairs({"Town","POI","Building","Lake","River"}) do check(templates[k],k) end
    for key in pairs(templates) do
        local props=r.resolveTemplate(key)
        check(props and text(props.layerID) and text(props.category),key)
        style(props)
    end
    local function label(v)
        named(v.key)
        check(finite(v.x) and finite(v.y) and math.abs(v.x)<=100000 and math.abs(v.y)<=100000,v.key)
        check(r.resolveTemplate(v.type),v.key)
        style(r.buildLabelProps(v))
    end
    local function labels(t)
        dense(t)
        for _,v in ipairs(t) do label(v) end
    end
    for _,entry in ipairs(mods) do
        local id=entry.id
        check(text(id) and not r.modsById[id] and dense(entry.modIds)>0,id)
        for _,alias in ipairs(entry.modIds) do check(text(r.trimLeadingSlash(alias)),id) end
        labels(entry.labels)
        check(r.registerMod(entry),id)
    end
    for _,g in ipairs(groups) do
        labels(g.labels)
        check(not r.vanillaGroupsById[g.id] and r.registerVanillaGroup(g.id,g.labels,g.defaultEnabled),g.id)
    end
    for _,v in ipairs(rewrites) do
        named(v.key)
        for _,s in ipairs(v.sources) do check(text(s),v.key) end
        check(dense(v.sources)>0 and r.registerRewrite(v.sources,v.key),v.key)
    end
    for id,site in pairs(sites) do
        check(text(id) and text(site.layerID) and text(site.sourceKey),id)
        if site.override then label(site.override) end
    end
    Registry.applyExtensions(r)
    return {registry=r,sites=sites,names=names,drafts={},active={}}
end

local function sync(ui)
    if not Engine.sync(ui) or (Engine.getLastSyncStats().townFailures or 0)>0 then return false end
    for _,d in ipairs(Engine.getRenderDiagnostics()) do
        if d.code=="BUILTIN_RENDER_FAILED" or d.code=="VANILLA_REWRITE_FAILED"
            or d.code=="REWRITE_RESTORE_FAILED" then return false end
    end
    return true
end

function Reload.run(ui)
    if busy or not ui or ui._cmlAuthorStyle or type(reloadLuaFile)~="function"
        or CML._readBuild then return false,"LoadFailed" end
    busy=true
    local ok,build=pcall(read)
    CML._readBuild=nil
    if not ok then
        busy=false
        print("[CML] Build rejected: "..tostring(build))
        return false,"LoadFailed"
    end
    local previous=Engine.exchangeBuild(build)
    local ran,result=pcall(sync,ui)
    if ran and result then busy=false; return true end
    Engine.exchangeBuild(previous)
    local restored,clean=pcall(sync,ui)
    busy=false
    print("[CML] Build sync failed: "..tostring(result).."; restored: "..tostring(clean))
    if not restored or not clean then return false,"RetrySync" end
    return false,"LoadFailed"
end

return Reload
