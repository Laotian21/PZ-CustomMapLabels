-- Read-only aggregate layer for managed guide canvases.
-- The bootstrap owns when sync/render are called. This module only builds a
-- detached document and keeps its renderer state separate from the personal
-- canvas display list.
local Json=require("CML_Json")
local Locale=require("CML_Locale")
local Model=require("CML_CanvasModel")
local Renderer=require("CML_CanvasRenderer")
local PackManager=require("CML_PackManager")

local Layer={}
local states=setmetatable({}, {__mode="k"})
local serial=0

local function copy(v)
    return Model.clone(v)
end

local function textName(v)
    if type(v)=="string" then return v end
    if type(v)=="table" then return (Locale.isChinese() and v.cn) or v.en or v.cn or "" end
    return ""
end

-- Keep renderer IDs inside the CanvasModel limit while retaining a stable
-- content-derived suffix for unusually long pack or item identifiers.
local function digest(text)
    local h=2166136261
    for i=1,#text do
        h=(h*16777619+string.byte(text,i))%4294967291
    end
    return string.format("%.0f",h)
end

local function boundedId(prefix,text,limit)
    if #text<=limit then return text end
    return prefix..digest(text)
end

local function uniqueId(base,used,limit)
    local id=boundedId("guide:",base,limit)
    if not used[id] or used[id]==base then
        used[id]=base
        return id
    end
    local n=2
    while true do
        local candidate=boundedId("guide:",base.."_"..tostring(n),limit)
        if not used[candidate] then
            used[candidate]=base
            return candidate
        end
        n=n+1
    end
end

local function clear(s)
    s.doc=nil
    s.sources={}
    s.draw={}
    s.masterOn=false
    s.revision=(s.revision or 0)+1
end

local function stateFor(ui)
    if not ui then return nil end
    local s=states[ui]
    if not s then
        s={doc=nil,sources={},draw={},masterOn=false,revision=0}
        states[ui]=s
    end
    return s
end

local function addLayer(doc,layer,fullKey,layerIds,usedLayerIds)
    local existing=layerIds[fullKey]
    if existing then return existing end
    local source=type(layer)=="table" and layer or {id="default",visible=true}
    local id=uniqueId("guide-layer:"..fullKey,usedLayerIds,64)
    local out=copy(source)
    out.id=id
    doc.layers[#doc.layers+1]=out
    layerIds[fullKey]=id
    return id
end

local function build(activatedIndex)
    local doc={
        format=Model.FORMAT,version=1,boardId="guide_layer",
        revision=0,layers=Json.array({}),items=Json.array({})
    }
    local sources={}
    local usedItemIds,usedLayerIds={},{}
    local layerIds={}
    local seenPacks={}

    local function visit(item,layer,scopeIds,pid,rid,sourceMeta,info)
        if type(item)~="table" or type(pid)~="string" or type(rid)~="string" then return end
        if layer and layer.visible==false then return end
        if item.hidden or item.visible==false or (item.style and item.style.visible==false) then return end
        local sourceDoc=info or {}
        local identity=sourceMeta and sourceMeta.sourceId or item.id
        local prefix=tostring(#pid)..":"..pid..":"
        local fullKey=prefix..tostring(#rid)..":"..rid..":"..identity
        local stamp=Json.encode({
            packId=pid,regionId=rid,item=item,source=sourceMeta
        })
        if type(stamp)~="string" then return end
        if not seenPacks[pid] and sourceDoc and sourceDoc.layers then
            for _,sourceLayer in ipairs(sourceDoc.layers) do
                addLayer(doc,sourceLayer,prefix..(sourceLayer.id or "default"),layerIds,usedLayerIds)
            end
            seenPacks[pid]=true
        end
        local sourceLayerId=(layer and layer.id) or (item.layerId or "default")
        local layerKey=prefix..sourceLayerId
        local layerId=addLayer(doc,layer or (sourceDoc and sourceDoc.layers and sourceDoc.layers[1]),layerKey,layerIds,usedLayerIds)
        local out=copy(item)
        out.id=uniqueId(fullKey,usedItemIds,96)
        out.layerId=layerId
        doc.items[#doc.items+1]=out
        doc.revision=doc.revision+1

        local packTitle=textName(sourceDoc.name)
        local regionTitle=textName(sourceDoc.regions and sourceDoc.regions[rid])
        local title=packTitle
        if regionTitle~="" then
            title=(title~="" and title.." / " or "")..regionTitle
        end
        if title=="" then title=pid.." / "..rid end
        sources[#sources+1]={
            kind="guide",key=fullKey,stamp=stamp,item=out,doc=doc,
            packId=pid,regionId=rid,title=title,
            sourceId=identity,sourceMeta=sourceMeta and copy(sourceMeta) or nil,
            iconFallback=out.kind=="icon"
        }
    end

    local ok,err=pcall(function()
        PackManager.visitActiveGuideItems(activatedIndex,visit)
    end)
    if not ok then return nil,err end
    if #doc.items==0 then doc.layers=Json.array({}) end
    return doc,sources
end

function Layer.sync(ui,activatedIndex,masterOn)
    local s=stateFor(ui)
    if not s then return {} end
    if not masterOn or ui._cmlHidePackLayer then
        clear(s)
        return s.sources
    end
    local doc,sources=build(activatedIndex)
    if not doc then
        clear(s)
        return s.sources
    end
    serial=serial+1
    s.doc,s.sources=doc,sources
    s.masterOn=true
    s.revision=serial
    s.draw={}
    return s.sources
end

function Layer.render(ui,filter,revision)
    local s=stateFor(ui)
    if not s or not s.masterOn or ui._cmlHidePackLayer or not s.doc or #s.doc.items==0 then return 0 end
    return Renderer.drawLayer(ui,s.doc,s.draw,{
        filter=type(filter)=="function" and filter or nil,
        filterRevision=revision or s.revision
    })
end

function Layer.hits(ui,x,y)
    local s=states[ui]
    if not s or not s.masterOn or ui._cmlHidePackLayer then return {} end
    return Renderer.layerHits(ui,s.doc,s.draw,x,y)
end

function Layer.sources(ui)
    local s=stateFor(ui)
    return s and s.sources or {}
end

function Layer.reset(ui)
    if ui then
        local s=states[ui]
        if s then
            clear(s)
            states[ui]=nil
        end
        return
    end
    for key in pairs(states) do
        states[key]=nil
    end
end

return Layer
