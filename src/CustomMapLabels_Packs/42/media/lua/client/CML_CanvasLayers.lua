-- P4 canvas layer operations. Data only and safe for old documents without layers.
local Model=require("CML_CanvasModel")
local Layers={}
local function clone(v,seen)
    if type(v)~="table" then return v end
    seen=seen or {};if seen[v] then return seen[v] end
    local out={};seen[v]=out
    for k,x in pairs(v) do out[clone(k,seen)]=clone(x,seen) end
    return out
end
local function idOk(v) return type(v)=="string" and #v>0 and #v<=64 and v:match("^[A-Za-z0-9_.:%-]+$")~=nil end
local function ensure(doc)
    if type(doc.layers)~="table" then
        doc.layers={{id="default",nameKey="UI_CML_Canvas_LayerDefault",visible=true,locked=false}}
    end
    return doc.layers
end
function Layers.list(doc)
    return clone(ensure(doc))
end
function Layers.find(doc,id)
    id=id or "default"
    for i,layer in ipairs(ensure(doc)) do if layer.id==id then return layer,i end end
end
function Layers.isVisible(doc,id)
    local layer=Layers.find(doc,id)
    return not layer or layer.visible~=false
end
function Layers.isLocked(doc,id)
    local layer=Layers.find(doc,id)
    return layer and layer.locked==true or false
end
function Layers.add(doc,id,nameKey,index)
    if #ensure(doc)>=256 or not idOk(id) or Layers.find(doc,id) then return false,"invalid or duplicate layer" end
    local layers=ensure(doc)
    local layer={id=id,name=type(nameKey)=="string" and nameKey or id,visible=true,locked=false}
    index=math.max(1,math.min(#layers+1,math.floor(tonumber(index) or (#layers+1))))
    table.insert(layers,index,layer)
    doc.revision=(doc.revision or 0)+1
    return true,layer
end
function Layers.update(doc,id,patch)
    local layer=Layers.find(doc,id)
    if not layer or type(patch)~="table" then return false,"layer not found" end
    if patch.name~=nil and (type(patch.name)~="string" or #patch.name>128 or not patch.name:find("%S")) then return false,"invalid name" end
    if patch.nameKey~=nil and type(patch.nameKey)~="string" then return false,"invalid layer name" end
    if patch.visible~=nil and type(patch.visible)~="boolean" then return false,"invalid layer visibility" end
    if patch.locked~=nil and type(patch.locked)~="boolean" then return false,"invalid layer lock" end
    for k,v in pairs(patch) do if k=="name" or k=="nameKey" or k=="visible" or k=="locked" then layer[k]=v end end
    doc.revision=(doc.revision or 0)+1
    return true,layer
end
function Layers.remove(doc,id)
    if id=="default" then return false,"default layer cannot be removed" end
    local layers=ensure(doc)
    local _,index=Layers.find(doc,id)
    if not index then return false,"layer not found" end
    if Layers.isLocked(doc,id) then return false,"layer locked" end
    for _,item in ipairs(doc.items or {}) do if item.layerId==id then return false,"layer not empty" end end
    table.remove(layers,index)
    doc.revision=(doc.revision or 0)+1
    return true
end
function Layers.move(doc,id,newIndex)
    local layers=ensure(doc)
    local layer,index=Layers.find(doc,id)
    if not layer then return false,"layer not found" end
    newIndex=math.max(1,math.min(#layers,math.floor(tonumber(newIndex) or index)))
    if index==newIndex then return true end
    table.remove(layers,index);table.insert(layers,newIndex,layer)
    doc.revision=(doc.revision or 0)+1
    return true
end
function Layers.assign(doc,itemId,layerId)
    local target=Layers.find(doc,layerId)
    if not target then return false,"layer not found" end
    if target.locked or target.visible==false then return false,"layer locked" end
    for i,item in ipairs(doc.items or {}) do
        if item.id==itemId then
            if item.locked then return false,"item locked" end
            if not Layers.isVisible(doc,item.layerId) or Layers.isLocked(doc,item.layerId) then return false,"source layer locked" end
            local revision=doc.revision or 0
            local copy=Model.clone(item);copy.layerId=layerId;copy.revision=revision+1
            doc.items[i]=copy;doc.revision=copy.revision
            local ok,err=Model.encode(doc)
            if not ok then doc.items[i]=item;doc.revision=revision;return false,err end
            return true
        end
    end
    return false,"canvas item not found"
end
function Layers.validate(doc)
    return Model.validate(doc)
end
return Layers
