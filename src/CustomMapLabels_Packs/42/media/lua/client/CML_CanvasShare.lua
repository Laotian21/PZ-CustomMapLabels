-- Versioned sharing. No storage, UI, or world writes. Import receipts are local
-- state and are never accepted from a share or added to the editable board.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Export=require("CML_CanvasExport")
local Schema=require("CML_PackSchema")
local Share={FORMAT="CML_COMBINED_SHARE_V1",MAX_CHARS=4*1024*1024}
local function keys(names)
    local set={}
    for k in names:gmatch("%S+") do set[k]=true end
    return set
end
local function only(v,set)
    if type(v)~="table" or v==Json.null or Json.getContainerType(v)=="array" then return false end
    for k in pairs(v) do if not set[k] then return false end end
    return true
end
-- Schema validates values and limits. Additionally reject extensions that the
-- runtime normalizer would ignore, since we distribute the original bytes.
local packKeys=keys("schemaVersion packId name author version defaultEnabled requiredIconMods regions")
local nameKeys=keys("en cn")
local modKeys=keys("modId workshopId name symbolIds")
local regionKeys=keys("id name defaultEnabled scope symbols")
local scopeKeys=keys("type modIds workshopId center")
local centerKeys=keys("x y")
local common="id kind x y scale rotation anchorX anchorY matchPerspective applyZoom minZoom maxZoom r g b a"
local symbolKeys={text=keys(common.." text layerID"),texture=keys(common.." symbolId")}
local function standardName(v) return type(v)=="string" or only(v,nameKeys) end
local function checkPack(raw)
    local limits=Schema.LIMITS
    if type(raw)~="string" or #raw>limits.MAX_FILE_CHARS then return nil,"invalid pack text" end
    local pack,err=Json.decode(raw,{maxLength=limits.MAX_FILE_CHARS,maxDepth=limits.MAX_JSON_DEPTH})
    if not pack then return nil,err or "invalid pack JSON" end
    local valid,why=Schema.validatePack(pack)
    if not valid then return nil,why end
    if not only(pack,packKeys) or not standardName(pack.name) then return nil,"nonstandard pack fields" end
    if pack.requiredIconMods and pack.requiredIconMods~=Json.null then
        for _,mod in ipairs(pack.requiredIconMods) do if not only(mod,modKeys) then return nil,"nonstandard icon mod fields" end end
    end
    for _,r in ipairs(pack.regions) do
        local center=r.scope.center
        if not only(r,regionKeys) or not standardName(r.name) or not only(r.scope,scopeKeys)
            or (center~=nil and center~=Json.null and not only(center,centerKeys)) then return nil,"nonstandard region fields" end
        for _,symbol in ipairs(r.symbols) do
            if not only(symbol,symbolKeys[symbol.kind]) then return nil,"nonstandard symbol fields" end
        end
    end
    return true
end
function Share.encode(doc,source,packJson)
    local raw,err=Export.encode(doc,source)
    if not raw or packJson==nil then return raw,err end
    local valid,why=checkPack(packJson)
    if not valid then return nil,why end
    local envelope=Json.decode(raw,{maxLength=Share.MAX_CHARS})
    envelope.format=Share.FORMAT
    envelope.packJson=packJson
    local data,e=Json.encode(envelope)
    if not data or #data>Share.MAX_CHARS then return nil,e or "combined share too large" end
    return data
end
local envelopeKeys=keys("format version canvas source packJson")
function Share.decode(raw)
    if type(raw)~="string" or #raw>Share.MAX_CHARS then return nil,"invalid share text" end
    local v,err=Json.decode(raw,{maxLength=Share.MAX_CHARS,maxDepth=16})
    if not only(v,envelopeKeys) or v.version~=1 then return nil,err or "invalid share envelope" end
    local packJson=v.packJson
    if v.format==Share.FORMAT then
        local valid,why=checkPack(packJson)
        if not valid then return nil,why end
        v.format=Export.FORMAT;v.packJson=nil
        raw=Json.encode(v)
    elseif v.format~=Export.FORMAT or packJson~=nil then return nil,"invalid share format" end
    local doc,source=Export.decode(raw)
    if not doc then return nil,source end
    return {doc=doc,source=source,packJson=packJson}
end
local function allocate(used,prefix,original,limit)
    local base=(prefix..original):sub(1,limit)
    local id,n=base,1
    while used[id] or id==original do
        n=n+1
        local suffix="_"..tostring(n)
        id=base:sub(1,limit-#suffix)..suffix
    end
    used[id]=true
    return id
end
local function indexLayers(doc)
    local layers={}
    for _,l in ipairs(doc.layers or {}) do layers[l.id]=l end
    return layers
end
local function selected(doc,region)
    if not region then return {} end
    local report,err=Export.inspect(doc,region,{includeHidden=true})
    if not report then return nil,err end
    local ids={}
    for _,item in ipairs(report.included) do ids[item.id]=true end
    return ids
end
local function checkReceipt(receipt,dest,source)
    if type(receipt)~="table" or not source or receipt.boardId~=source.boardId or receipt.destination~=dest.boardId
        or type(receipt.items)~="table" or type(receipt.layers)~="table" or type(receipt.revision)~="number"
        or type(receipt.localRevision)~="number" or not (dest.revision>=receipt.localRevision) or not (source.revision>=receipt.revision) then return nil,"missing, unrelated or stale source" end
    local seen={}
    for id,v in pairs(receipt.items) do
        if type(id)~="string" or type(v)~="table" or type(v.localId)~="string" or seen[v.localId]
            or type(v.revision)~="number" or type(v.baseline)~="string" then return nil,"invalid import receipt" end
        seen[v.localId]=true
    end
    for id,v in pairs(receipt.layers) do
        if type(id)~="string" or type(v)~="string" then return nil,"invalid layer mapping" end
    end
    return true
end
-- Never infer a deletion from absence. A partial share may omit other layers,
-- crossing objects or hidden content. Compare exact local snapshots as edits
-- can also occur through tools which advance only the board revision.
local function apply(dest,decoded,receipt,region,receipts)
    local valid,err=Model.validate(dest)
    if not valid then return nil,err end
    if type(decoded)~="table" then return nil,"invalid decoded share" end
    local raw,why=Share.encode(decoded.doc,decoded.source,decoded.packJson)
    if not raw then return nil,why end
    local incoming,source=decoded.doc,decoded.source
    if receipt~=nil then
        local ok,e=checkReceipt(receipt,dest,source)
        if not ok then return nil,e end
    end
    local inScope,e=selected(incoming,region)
    if not inScope then return nil,e end
    local localScope,scopeError=selected(dest,region)
    if not localScope then return nil,scopeError end
    local out=Model.clone(dest)
    if not out.layers then out.layers=Model.new(out.boardId).layers end
    local layers=indexLayers(out)
    local created={}
    local sourceLayers=indexLayers(incoming)
    local used,positions={},{}
    for i,v in ipairs(out.items) do used[v.id]=true;positions[v.id]=i end
    -- Deleted local objects retain their IDs in the receipt. Never assign a
    -- later addition to a missing mapping, including after a seed change.
    local layerIds={}
    for id in pairs(layers) do layerIds[id]=true end
    local function reserve(r)
        for _,v in pairs(r.items) do used[v.localId]=true end
        for _,id in pairs(r.layers) do layerIds[id]=true end
    end
    if receipt then reserve(receipt) end
    for _,r in pairs(receipts or {}) do reserve(r) end
    local nextReceipt=receipt and Model.clone(receipt) or {destination=dest.boardId,items={},layers={}}
    if source then nextReceipt.boardId=source.boardId;nextReceipt.revision=source.revision end
    local report={added=0,updated=0,unchanged=0,conflicts=0,outside=0,details={},hasPack=decoded.packJson~=nil}
    local function record(action,id,reason)
        report[action]=report[action]+1
        report.details[#report.details+1]={action=action,sourceId=id,reason=reason}
    end
    local function importItem(i,item)
        local meta=source and source.items[i]
        local id=meta and meta.sourceId or item.id
        local old=nextReceipt.items[id]
        local pos=old and positions[old.localId]
        local current=pos and out.items[pos]
        if region and (not inScope[item.id] or (current and not localScope[current.id])) then
            return record("outside",id,"outside or crossing")
        end
        if old then
            if not current then return record("conflicts",id,"locally removed") end
            local currentLayer=layers[current.layerId or "default"]
            if Json.encode(current)~=old.baseline then return record("conflicts",id,"local edits") end
            if meta.revision<=old.revision then return record("unchanged",id,"no newer revision") end
            if currentLayer.locked or currentLayer.visible==false then return record("conflicts",id,"protected layer") end
        end
        local layerId=item.layerId or "default"
        local mapped=nextReceipt.layers[layerId]
        if mapped then
            if not layers[mapped] or layers[mapped].locked or (layers[mapped].visible==false and not created[mapped]) then
                return record("conflicts",id,"missing or protected layer")
            end
        else
            mapped=allocate(layerIds,"import_",layerId,64)
            local layer=Model.clone(sourceLayers[layerId] or {visible=true})
            layer.id=mapped;layer.locked=false
            created[mapped]=true;layers[mapped]=layer
            nextReceipt.layers[layerId]=mapped
        end
        local copy=Model.clone(item)
        copy.id=old and old.localId or allocate(used,"import_",item.id,96)
        copy.layerId=mapped
        out.revision=out.revision+1;copy.revision=out.revision
        out.items[pos or (#out.items+1)]=copy
        if meta then nextReceipt.items[id]={localId=copy.id,revision=meta.revision,baseline=Json.encode(copy)} end
        record(old and "updated" or "added",id)
    end
    for i,v in ipairs(incoming.items) do importItem(i,v) end
    -- Item insertion order is independent of z-order. Preserve existing
    -- local layers and append only populated new layers in source order.
    for _,l in ipairs(incoming.layers or {{id="default"}}) do
        local mapped=nextReceipt.layers[l.id]
        if mapped and created[mapped] then out.layers[#out.layers+1]=layers[mapped] end
    end
    local encoded,reason=Model.encode(out)
    if not encoded then return nil,reason end
    nextReceipt.localRevision=out.revision
    return out,source and nextReceipt or nil,report
end
-- Success: detached document, local receipt (nil for legacy shares), preview.
-- Failure: nil, reason. The caller owns committing both document and pack.
function Share.copyInto(dest,decoded) return apply(dest,decoded,nil,nil) end
function Share.mergeInto(dest,decoded,receipt,region)
    if receipt==nil then return nil,"missing import receipt" end
    return apply(dest,decoded,receipt,region)
end
-- Session imports also reserve IDs owned by other sources, including
-- mappings whose local items or layers were deleted.
function Share.planImport(dest,decoded,receipts,mode,region)
    if mode=="copy" then return apply(dest,decoded,nil,region,receipts) end
    if mode~="merge" then return nil,"invalid import mode" end
    local source=decoded.source
    if type(source)~="table" or type(source.boardId)~="string" then return nil,"missing source" end
    local receipt=receipts[source.boardId]
    if not receipt then return nil,"missing import receipt" end
    return apply(dest,decoded,receipt,region,receipts)
end
function Share.preview(dest,decoded,receipt,region)
    local out,info,report=apply(dest,decoded,receipt,region)
    if not out then return nil,info end
    return report
end
return Share
