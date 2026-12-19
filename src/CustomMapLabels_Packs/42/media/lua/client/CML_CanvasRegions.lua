-- Geometry copies only. Converting a frame never changes selection or coverage.
local Pack=require("CML_PackExporter")
local Model=require("CML_CanvasModel")
local Regions={}
local function fields(v,allowed)
    if type(v)~="table" then return false end
    for k in pairs(v) do if not allowed[k] then return false end end
    return true
end
local function dense(v,limit)
    if type(v)~="table" or #v>limit then return false end
    local n=0
    for k in pairs(v) do
        if type(k)~="number" or k<1 or k>#v or k~=math.floor(k) then return false end
        n=n+1
    end
    return n==#v
end
local function polygon(points)
    if not dense(points,Pack.MAX_POLY_VERTICES) then return nil,"invalid or oversized selection polygon" end
    for _,p in ipairs(points) do
        if not fields(p,{x=true,y=true}) then return nil,"invalid selection vertex" end
    end
    local op,err=Pack.makePolyOp("add",points)
    if not op then return nil,err end
    -- The exporter drops near-duplicates. That would silently move a boundary.
    if #op.points~=#points then return nil,"selection would drop vertices" end
    return op
end
local function validate(item)
    -- Controller drafts have no identity until create. Check them against the
    -- same geometry and style constraints as persisted canvas objects.
    if item.id~=nil then return Model.validateItem(item) end
    local v={id="frame"}
    for k,x in pairs(item) do v[k]=x end
    return Model.validateItem(v)
end
function Regions.fromItem(item)
    if type(item)~="table" then return nil,"invalid canvas frame" end
    if item.kind=="circle" or item.kind=="ellipse" then
        -- A finite polygon or bounding box cannot preserve an analytic oval.
        return nil,"curved frames cannot be represented by selection operations"
    end
    if item.kind~="rect" and item.kind~="polygon" then return nil,"expected a closed canvas frame" end
    local valid,err=validate(item)
    if not valid then return nil,err end
    local op
    if item.kind=="rect" then op,err=Pack.makeRectOp("add",item.x1,item.y1,item.x2,item.y2)
    else op,err=polygon(item.points) end
    if not op then return nil,err end
    return {ops={op}}
end
local wrapper={ops=true,fullMap=true}
local nested={kind=true,mode=true,rect=true,aabb=true}
local flat={kind=true,mode=true,x1=true,y1=true,x2=true,y2=true,aabb=true}
local coords={x1=true,y1=true,x2=true,y2=true}
local poly={kind=true,mode=true,points=true,aabb=true}
local bounds={minX=true,minY=true,maxX=true,maxY=true}
local function single(region)
    if type(region)~="table" then return nil,"invalid selection" end
    if region.fullMap==true or region.kind=="full" then return nil,"full map has no finite frame" end
    if region.kind~=nil then return region end
    local ops=region
    if region.ops~=nil then
        if not fields(region,wrapper) or (region.fullMap~=nil and region.fullMap~=false) then return nil,"invalid selection snapshot" end
        ops=region.ops
    end
    if not dense(ops,1) or #ops~=1 then return nil,"expected one additive selection without holes" end
    if type(ops[1])~="table" or ops[1].mode~="add" then return nil,"expected an additive selection" end
    return ops[1]
end
function Regions.toItem(region)
    local v,err=single(region)
    if not v then return nil,err end
    if v.mode~=nil and v.mode~="add" then return nil,"subtraction has no standalone frame" end
    local op,draft
    if v.kind=="rect" then
        local r=v
        if v.rect~=nil then
            if not fields(v,nested) or not fields(v.rect,coords) then return nil,"invalid selection rectangle" end
            r=v.rect
        elseif not fields(v,flat) then return nil,"invalid selection rectangle" end
        op,err=Pack.makeRectOp("add",r.x1,r.y1,r.x2,r.y2)
        if not op then return nil,err end
        draft=op.rect;draft.kind="rect"
    elseif v.kind=="poly" or v.kind=="polygon" then
        if not fields(v,poly) then return nil,"invalid selection polygon" end
        op,err=polygon(v.points)
        if not op then return nil,err end
        draft={kind="polygon",points=op.points}
    else return nil,"unsupported selection shape" end
    if v.aabb~=nil then
        if not fields(v.aabb,bounds) then return nil,"invalid selection bounds" end
        for k,n in pairs(op.aabb) do if v.aabb[k]~=n then return nil,"inconsistent selection bounds" end end
    end
    local valid,why=validate(draft)
    if not valid then return nil,why end
    return draft
end
return Regions
