-- Local coverage drafts share geometry with the exporter, never its player
-- symbol scan. Only the explicit Apply action publishes a new predicate.
local Map = require("CML_MapIndex")
local Engine = require("CML_Engine")
local Exporter = require("CML_PackExporter")
local Packs = require("CML_PackManager")
local Store = require("CML_CoverageStore")
local Areas = {}
local snapshot,epoch

local function cloneOps(ops)
    local copy = {}
    if #ops > Exporter.MAX_OPS then return nil end
    for i,op in ipairs(ops) do
        local rect = op.rect
        if op.kind=="rect" and rect and rect.x1<rect.x2 and rect.y1<rect.y2 then
            copy[i] = Exporter.makeRectOp(op.mode,rect.x1,rect.y1,rect.x2,rect.y2)
        elseif op.kind=="poly" then
            copy[i] = Exporter.makePolyOp(op.mode,op.points)
        end
        if not copy[i] then return nil end
    end
    return copy
end

local function policy(target,ops)
    -- Reject far-away anchors once, even for many overlapping polygons.
    local x1,y1,x2,y2=1e30,1e30,-1e30,-1e30
    for _,op in ipairs(ops) do
        local box=op.aabb
        x1,y1=math.min(x1,box.minX),math.min(y1,box.minY)
        x2,y2=math.max(x2,box.maxX),math.max(y2,box.maxY)
    end
    local eps=Exporter.BOUNDARY_EPS
    local function sample(x,y)
        if x<x1-eps or x>x2+eps or y<y1-eps or y>y2+eps then return nil end
        local action
        for _,op in ipairs(ops) do
            if Exporter.opContainsPoint(op,x,y) then
                if op.mode=="add" then return "keep" end
                action="hide"
            end
        end
        return action
    end
    return {dir=target.dir,id=target.id,sample=sample,copy=function() return cloneOps(ops) end}
end

-- Called on sync/open, never while rendering or testing individual points.
function Areas.sync(force)
    local ctx=Store.context()
    local key=ctx and ctx.key
    local old=snapshot and snapshot.ctx and snapshot.ctx.key
    if snapshot and epoch==Map.areaEpoch() then
        if key~=old then
            Map.invalidate(true)
        elseif not force then
            return
        end
    end
    epoch=Map.areaEpoch()
    snapshot=Store.load(ctx)
    local rules={}
    for dir,entry in pairs(snapshot.entries) do
        rules[dir]=policy(entry,entry.ops)
    end
    Map.replaceSavedAreas(rules,snapshot.error)
end

function Areas.begin(x,y)
    Areas.sync(false)
    local target = Map.areaTarget(x,y)
    if not target or target.blocked then return nil end
    local existing=snapshot.entries[target.dir]
    local canSave=not snapshot.error and (not existing or existing.id==target.id)
    return {target=target, initial=Map.copyAreas(target), brush="add", resets={},
        snapshot=snapshot, canSave=canSave}
end

-- Undo restores the complete draft before a reset, including its order.
function Areas.reset(s)
    if #s.ops==0 then return end
    local resets = s.area.resets
    if #resets>=Exporter.MAX_OPS then table.remove(resets,1) end
    resets[#resets+1] = s.ops
    s.ops = {}
end

function Areas.undo(s)
    if #s.ops>0 then s.ops[#s.ops]=nil; return true end
    local resets = s.area.resets
    if #resets==0 then return false end
    s.ops=table.remove(resets)
    return true
end

function Areas.refresh(s)
    local area=s.area
    area.preview=nil
    area.confirmReset=nil
    if not Map.isAreaCurrent(area.target) then
        area.error="UI_CML_Area_Stale"
        return
    end
    local rule=policy(area.target,s.ops)
    local result={show=0,hide=0,points={}}
    local ok,warning=pcall(Engine.visitCoverageLabels,function(x,y,ids,name,source,native)
        if native then return end
        local before=Map.hidden(x,y,ids)
        local after=Map.decision(x,y,ids,rule)
        if before==after then return end
        if after then result.hide=result.hide+1 else result.show=result.show+1 end
        result.points[#result.points+1]={x=x,y=y,hide=after}
    end)
    if not ok or warning then
        area.error="UI_CML_Area_Unavailable"
        return
    end
    result.revision=Packs.getStateRevision()
    area.preview=result
    area.error=nil
end

function Areas.apply(s,persist)
    local area=s.area
    if area.snapshot~=snapshot then return false end
    local ctx=Store.context()
    if (ctx and ctx.key)~=(snapshot.ctx and snapshot.ctx.key) then return false end
    if not area.preview or #s.penVertices>0 or s.dragOwner then return false end
    if not Map.isAreaCurrent(area.target) or area.preview.revision~=Packs.getStateRevision() then return false end
    local copy=cloneOps(s.ops)
    if not copy then return false end
    local rule
    if #copy>0 then rule=policy(area.target,copy) end
    if persist then
        if not area.canSave then return false,"NoSave" end
        local updated,err=Store.save(snapshot,area.target,copy)
        if not updated then return false,err end
        snapshot=updated
    end
    return Map.applyAreas(area.target,rule,persist)
end

function Areas.render(ui,api,s)
    local preview=s.area.preview
    if not preview or not ui.drawRect then return end
    for _,pt in ipairs(preview.points) do
        local x,y=api:worldToUIX(pt.x,pt.y),api:worldToUIY(pt.x,pt.y)
        if x>=6 and x<ui.width-6 and y>=6 and y<ui.height-6 then
            local r,g=0.28,1
            if pt.hide then r,g=1,0.4 end
            ui:drawRect(x-6,y-6,13,13,0.84,0.05,0.08,0.12)
            ui:drawRect(x-5,y-1,11,3,1,r,g,0.44)
            if not pt.hide then ui:drawRect(x-1,y-5,3,11,1,r,g,0.44) end
        end
    end
end

return Areas
