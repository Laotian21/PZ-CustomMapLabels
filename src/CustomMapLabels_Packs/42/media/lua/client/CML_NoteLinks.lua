-- Local-only source associations. Never add these fields to an item, a wire
-- document or an import receipt. A decoded association is never write authority.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Layers=require("CML_CanvasLayers")
local Links={}
local kinds={native=true,native_icon=true,label=true,pack=true,guide=true}
local fields={kind=true,key=true,stamp=true,generation=true}
local function text(s,max) return type(s)=="string" and #s>0 and #s<=max end
local function valid(v)
    if type(v)~="table" or not kinds[v.kind] or not text(v.key,2048) or not text(v.stamp,Model.MAX_CHARS)
        or type(v.generation)~="number" or v.generation<1 or v.generation~=math.floor(v.generation) then return false end
    for k in pairs(v) do if not fields[k] then return false end end
    return true
end
function Links.accepts(source)
    return valid({kind=source.kind,key=source.key,stamp=source.stamp,generation=1})
end
-- Deleted items may still exist in an undo entry. Only save live generations.
function Links.seal(links,doc,loading)
    if type(links)~="table" or links==Json.null or Json.getContainerType(links)=="array" then return end
    local byId,seen,out={},{},{}
    for _,v in ipairs(doc.items) do byId[v.id]=v end
    for id,v in pairs(links) do
        if not valid(v) then return end
        if byId[id] and byId[id].generation==v.generation then
            local kind=v.kind
            if (kind=="native" or kind=="native_icon") and v.key~=v.stamp then return end
            seen[kind]=seen[kind] or {}
            if seen[kind][v.key] then return end
            seen[kind][v.key]=true
            out[id]=Model.clone(v)
        elseif loading then return end
    end
    return out
end
local function session(u)
    local state=u and u._cmlCanvasRuntime
    return state and state.session
end
local function index(s)
    local doc=s.doc
    local cache=s.linkIndex
    if cache and cache.revision==doc.revision and cache.links==s.links and cache.items==doc.items then return cache end
    cache={revision=doc.revision,links=s.links,items=doc.items,byId={},bySymbol={},native={},native_icon={},label={},pack={},guide={}}
    s.linkIndex=cache
    if not s.links then return cache end
    for _,item in ipairs(doc.items) do
        local v=s.links[item.id]
        if v and v.generation==item.generation then
            cache.hasLive=true
            cache.byId[item.id]=item
            cache[v.kind][v.key]=item
            local ref=s.nativeRefs and s.nativeRefs[v]
            if ref then cache.bySymbol[ref.sym]=item.id end
        end
    end
    return cache
end
function Links.revision(u)
    local s=session(u)
    if s and s.links then
        local ix=index(s)
        if ix.hasLive then return ix end
    end
end
function Links.get(u,id)
    local s=session(u)
    if s and s.links and s.links[id] and index(s).byId[id] then return s.links[id] end
end
function Links.find(u,kind,key)
    local s=session(u)
    if s and s.links and kinds[kind] then return index(s)[kind][key] end
end
local function visible(u,item)
    if not item or not Layers.isVisible(session(u).doc,item.layerId) then return end
    local st=item.style or {}
    if st.visible==false or st.alpha==0 or (st.ink and type(st.ink)=="table" and st.ink.a==0) then return end
    local z=u.mapAPI and u.mapAPI.getZoomF and u.mapAPI:getZoomF()
    if z and ((st.minZoom and z<st.minZoom) or (st.maxZoom and z>st.maxZoom)) then return end
    return item
end
function Links.replacement(u,kind,key,stamp)
    local item=Links.find(u,kind,key)
    if not item then return end
    if session(u).links[item.id].stamp~=stamp then return end
    return visible(u,item)
end
local function replace(s,id,v)
    local links={}
    for k,old in pairs(s.links or {}) do if index(s).byId[k] then links[k]=old end end
    links[id]=v;s.links=links
end
function Links.bind(state,item,source)
    local s=state.session
    local v={kind=source.kind,key=source.key,stamp=source.stamp,generation=item.generation}
    if not valid(v) then return false end
    local other=Links.find(state.ui,v.kind,v.key)
    if other and other~=item then return false end
    replace(s,item.id,v)
    if source.sym then
        s.nativeRefs=s.nativeRefs or {}
        s.nativeRefs[v]={sym=source.sym,api=source.api}
    end
    return true
end
function Links.unlink(state,item)
    if not Links.get(state.ui,item.id) then return false end
    replace(state.session,item.id,nil)
    return true
end
function Links.reference(u,id)
    local s=session(u)
    local v=Links.get(u,id)
    return v and s.nativeRefs and s.nativeRefs[v]
end
-- Keep the new native baseline in every history entry sharing this association.
-- Undoing a canvas edit must never change a native symbol or revert its baseline.
function Links.written(u,id,source)
    local v=Links.get(u,id)
    local other=Links.find(u,"native",source.key)
    if not v or not Links.accepts(source) or (other and other.id~=id) then
        if v and session(u).nativeRefs then session(u).nativeRefs[v]=nil end
        session(u).linkIndex=nil
        return false
    end
    v.key,v.stamp=source.key,source.stamp
    session(u).linkIndex=nil
    return true
end
function Links.nativeId(u,sym)
    local s=session(u)
    if not s or not s.links or not s.nativeRefs then return end
    local id=index(s).bySymbol[sym]
    if not id then return end
    local v=s.links[id]
    local ref=s.nativeRefs[v]
    if not ref then return end
    local bridge=require("CML_NoteBridge")
    local live=bridge.readNative(ref.api,sym)
    if not live or live.stamp~=v.stamp then return end
    local ok,count,present=pcall(function()
        local n=ref.api:getSymbolCount()
        for i=0,n-1 do
            if ref.api:getSymbolByIndex(i)==sym then return n,true end
        end
        return n,false
    end)
    if not ok or not present then return end
    if ref.count~=count then
        if not bridge.sameCohort(ref.cohort,bridge.cohort(u,live)) then return end
        ref.count=count
    end
    return id
end
function Links.nativeReplacement(u,sym)
    local id=Links.nativeId(u,sym)
    if id then return visible(u,index(session(u)).byId[id]) end
end
return Links
