-- Portable guide. The standard pack and the board retain their own independent
-- schema versions and limits. Item IDs refer to the exported board, never to
-- local receipts, a save ID, or a guessed nearest region.
local Json=require("CML_Json")
local Schema=require("CML_PackSchema")
local Guide={FORMAT="CML_GUIDE_V1",MAX_CHARS=Schema.LIMITS.MAX_GUIDE_CHARS}
local limits=Schema.LIMITS
local function standard(text)
    local dto,why=Json.decode(text,{maxLength=limits.MAX_FILE_CHARS,maxDepth=limits.MAX_JSON_DEPTH})
    if not dto then return nil,why end
    return Schema.validatePack(dto)
end
local function mapping(doc,pack,input)
    local result,seen=Json.object(),{}
    if type(input)~="string" and (type(input)~="table" or input==Json.null or Json.getContainerType(input)=="array") then
        return nil,"UI_CML_Guide_Region"
    end
    for _,item in ipairs(doc.items) do
        local id=type(input)=="string" and input or input[item.id]
        if type(id)~="string" or not pack.regionsById[id] then return nil,"UI_CML_Guide_Region" end
        result[item.id]=id;seen[item.id]=true
    end
    if type(input)=="table" then
        for id in pairs(input) do if not seen[id] then return nil,"UI_CML_Guide_Region" end end
    elseif not pack.regionsById[input] then return nil,"UI_CML_Guide_Region" end
    return result
end
function Guide.encode(doc,source,packJson,regionByItem)
    local Share=require("CML_CanvasShare")
    local valid,why=Share.checkPack(packJson)
    if not valid then return nil,why end
    local canvas,board=require("CML_CanvasExport").serialize(doc,source)
    if not canvas then return nil,board end
    local pack=standard(packJson)
    local regions,err=mapping(board.canvas,pack,regionByItem)
    if not regions then return nil,err end
    local raw,e=Json.encode({format=Guide.FORMAT,version=1,packJson=packJson,board=board,regionByItem=regions})
    if not raw or #raw>Guide.MAX_CHARS then return nil,e or "UI_CML_Import_OverBudget" end
    return raw
end
local fields={format=true,version=true,packJson=true,board=true,regionByItem=true}
local function unpackGuide(v)
    if type(v)~="table" or v.format~=Guide.FORMAT or v.version~=1 or type(v.board)~="table"
        or Json.getContainerType(v.regionByItem)~="object" then return nil,"UI_CML_Guide_Invalid" end
    for key in pairs(v) do if not fields[key] then return nil,"UI_CML_Guide_Invalid" end end
    local valid,why=require("CML_CanvasShare").checkPack(v.packJson)
    if not valid then return nil,why end
    local Export=require("CML_CanvasExport")
    local doc,source=Export.validateEnvelope(v.board,Json.encode(v.board))
    if not doc then return nil,source end
    -- Older standalone readers tolerate extension fields. A managed guide
    -- persists the external bytes, so accept only portable source metadata.
    if source then
        for k in pairs(v.board.source) do
            if k~="boardId" and k~="revision" and k~="items" then return nil,"UI_CML_Guide_Invalid" end
        end
        for k,m in pairs(v.board.source.items) do
            if type(k)~="number" or type(m)~="table" then return nil,"UI_CML_Guide_Invalid" end
            for key in pairs(m) do
                if key~="id" and key~="sourceId" and key~="revision" and key~="generation" then return nil,"UI_CML_Guide_Invalid" end
            end
        end
    end
    for _,item in ipairs(v.board.canvas.items) do
        if item.groupId~=nil or item.locked~=nil then return nil,"UI_CML_Guide_Invalid" end
    end
    local pack=standard(v.packJson)
    local regions,err=mapping(doc,pack,v.regionByItem)
    if not regions then return nil,err end
    local guide={doc=doc,source=source,groups=source and source.groups,packJson=v.packJson,regionByItem=regions}
    pack.guide=guide
    pack.canvasCount=#doc.items
    for _,region in ipairs(pack.regions) do region.canvasCount=0 end
    for _,id in pairs(regions) do
        local region=pack.regionsById[id]
        region.canvasCount=region.canvasCount+1
    end
    return guide,nil,pack
end
local function parse(raw)
    if type(raw)~="string" or #raw>Guide.MAX_CHARS then return nil,"UI_CML_Import_OverBudget" end
    return Json.decode(raw,{maxLength=Guide.MAX_CHARS,maxDepth=limits.MAX_JSON_DEPTH})
end
function Guide.decode(raw)
    local v,err=parse(raw)
    if not v then return nil,err end
    return unpackGuide(v)
end
-- Only installed formats are accepted by the manager's storage boundary.
function Guide.readPack(raw)
    local v,err=parse(raw)
    if not v then return nil,err,"JSON_INVALID" end
    if type(v)=="table" and v.format==Guide.FORMAT then
        local _,why,pack=unpackGuide(v)
        return pack,why
    end
    if #raw>limits.MAX_FILE_CHARS then return nil,"UI_CML_Import_OverBudget" end
    return Schema.validatePack(v)
end
-- Both paste surfaces preserve a separate personal-board path. Ambiguous
-- legacy bundles stay split until a region is explicitly supplied.
function Guide.identify(raw,regionId)
    local v,err=parse(raw)
    if type(v)~="table" then return nil,err or "UI_CML_Guide_Invalid" end
    if v.format==Guide.FORMAT then
        local d,why=unpackGuide(v)
        if not d then return nil,why end
        return {kind="guide",raw=raw,decoded=d}
    end
    if v.schemaVersion then
        if #raw>limits.MAX_FILE_CHARS then return nil,"UI_CML_Import_OverBudget" end
        local pack,why=Schema.validatePack(v)
        if not pack then return nil,why end
        return {kind="standard",raw=raw}
    end
    local d,why=require("CML_CanvasShare").decode(raw)
    if not d then return nil,why end
    if not d.packJson then return {kind="canvas",decoded=d} end
    local pack=standard(d.packJson)
    local id=regionId or (#pack.regions==1 and pack.regions[1].id)
    if not id then return {kind="split",raw=d.packJson,decoded=d,regions=pack.regions} end
    local text,e=Guide.encode(d.doc,d.source,d.packJson,id)
    if not text then return nil,e end
    return {kind="combined",raw=text,decoded=d,regionId=id}
end
-- Author-side increments never infer identity from position, layer or text.
-- Keep the existing portable item IDs so region bindings and group references
-- survive partial selections. A board can only carry one provenance namespace.
function Guide.updateRegion(existingRaw,packJson,regionId,doc,source)
    local base,why=Guide.readPack(existingRaw)
    if not base then return nil,why end
    local target,err=standard(packJson)
    if not target or target.packId~=base.packId or not target.regionsById[regionId] then
        return nil,err or "UI_CML_Guide_Region"
    end
    local g=base.guide
    if not g then
        if not doc or #doc.items==0 then return packJson end
        return Guide.encode(doc,source,packJson,regionId)
    end
    if not doc or #doc.items==0 then return Guide.encode(g.doc,g.source,packJson,g.regionByItem) end
    if not g.source or not source or g.source.boardId~=source.boardId then return nil,"UI_CML_Guide_Source" end
    local Export=require("CML_CanvasExport")
    local ok,envelope=Export.serialize(doc,source)
    if not ok then return nil,envelope end
    local Model=require("CML_CanvasModel")
    local out,meta=g.doc,g.source
    local index,layers,added={},{},{}
    for i,m in ipairs(meta.items) do index[m.sourceId]=i end
    out.layers=out.layers or Json.array({{id="default",visible=true}})
    for _,l in ipairs(out.layers) do layers[l.id]=true end
    for _,l in ipairs(doc.layers or {{id="default",visible=true}}) do
        if not layers[l.id] then out.layers[#out.layers+1]=l;layers[l.id]=true end
    end
    local allocate=Model.idAllocator(out,"guide")
    for i,m in ipairs(envelope.source.items) do
        local pos=index[m.sourceId]
        local copy=Model.clone(envelope.canvas.items[i])
        if pos then
            local prior=meta.items[pos]
            if not m.generation or m.generation~=prior.generation or m.revision<prior.revision
                or g.regionByItem[prior.id]~=regionId then return nil,"UI_CML_Guide_Source" end
            copy.id=prior.id
            if m.revision==prior.revision then
                copy.revision=out.items[pos].revision
                if Json.encode(copy)~=Json.encode(out.items[pos]) then return nil,"UI_CML_Guide_Source" end
            end
        else
            pos=#out.items+1
            copy.id=allocate()
            added[m.id]=copy.id
        end
        m.id=copy.id
        out.items[pos],meta.items[pos],g.regionByItem[copy.id]=copy,m,regionId
    end
    -- Preserve prior groups. Only wholly new groups can be reconstructed.
    for _,group in ipairs(source.groups or {}) do
        local members=Json.array()
        for _,id in ipairs(group.members) do if added[id] then members[#members+1]=added[id] end end
        if #members==#group.members then
            meta.groups=meta.groups or Json.array()
            meta.groups[#meta.groups+1]={id="g"..tostring(#meta.groups+1),members=members}
        end
    end
    meta.revision=math.max(meta.revision,source.revision)
    out.revision=math.max(out.revision,doc.revision,#out.items)
    return Guide.encode(out,meta,packJson,g.regionByItem)
end
return Guide
