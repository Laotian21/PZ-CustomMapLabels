-- Map-local, no-fade copies. Never modify a stock or third-party style.
local Layers={}

function Layers.create(style,source,id,refs)
    local existing=style:getLayerByName(id)
    local ref=refs[id]
    if existing then
        if ref and ref.ready and existing==ref.layer then return id end
        return nil
    end
    local orig=style:getLayerByName(source)
    if not orig or not style.removeLayerById or orig:getFillStops()<1 then return nil end
    local layer=style:newTextLayer(id)
    if not layer then return nil end
    refs[id]={style=style,layer=layer}
    layer:setFont(orig:getFont())
    layer:setLineHeight(orig:getLineHeight())
    local stop=0
    for i=1,orig:getFillStops()-1 do
        if orig:getFillAlpha(i)>orig:getFillAlpha(stop) then stop=i end
    end
    layer:addFill(0,orig:getFillRed(stop),orig:getFillGreen(stop),orig:getFillBlue(stop),255)
    refs[id].ready=true
    return id
end

function Layers.prune(refs,used)
    for id,ref in pairs(refs or {}) do
        if not used or not used[id] then
            local ok=pcall(function()
                if ref.style:getLayerByName(id)==ref.layer then ref.style:removeLayerById(id) end
            end)
            if ok then refs[id]=nil end
        end
    end
end

-- One copy per distinct source layer, irrespective of the label count.
function Layers.resolve(map,source,used,warn)
    local id="cml-always-"..source
    if used[id]~=nil then return used[id] and id or nil end
    map._cmlConstantLayers=map._cmlConstantLayers or {}
    local ok,result=pcall(function()
        return Layers.create(map.mapAPI:getStyleAPI(),source,id,map._cmlConstantLayers)
    end)
    used[id]=ok and result==id
    if used[id] then return id end
    warn("warning","ALWAYS_VISIBLE_UNAVAILABLE","",source,"Using original zoom range")
end

return Layers
