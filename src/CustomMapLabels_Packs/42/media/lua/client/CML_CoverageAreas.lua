-- Local coverage drafts share geometry with the exporter, never its player
-- symbol scan. Only the explicit Apply action publishes a new predicate.
local Map = require("CML_MapIndex")
local Names = require("CML_MapNames")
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

local function policy(target,ops,priority)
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
        if priority=="last" then
            for i=#ops,1,-1 do
                local op=ops[i]
                if Exporter.opContainsPoint(op,x,y) then
                    return op.mode=="add" and "keep" or "hide"
                end
            end
            return nil
        end
        local action
        for _,op in ipairs(ops) do
            if Exporter.opContainsPoint(op,x,y) then
                if op.mode=="add" then return "keep" end
                action="hide"
            end
        end
        return action
    end
    return {dir=target.dir,id=target.id,priority=priority,sample=sample,copy=function() return cloneOps(ops) end}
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
        rules[dir]=policy(entry,entry.ops,entry.priority)
    end
    Map.replaceSavedAreas(rules,snapshot.error)
end

function Areas.begin(x,y)
    Areas.sync(false)
    local target = Map.areaTarget(x,y)
    if not target or target.blocked then return nil end
    local existing=snapshot.entries[target.dir]
    local canSave=not snapshot.error and (not existing or existing.id==target.id)
    local initial,priority=Map.copyAreas(target)
    return {target=target, name=Names.directory(target.dir,target.id,target.ambiguous),
        initial=initial, priority=priority, brush="add", history={},
        snapshot=snapshot, canSave=canSave}
end

-- Keep only non-shape boundaries. A normal undo pops the most recent
-- shape until it reaches a priority change or a reset.
local function remember(s,reset)
    local history=s.area.history
    if #history>=Exporter.MAX_OPS then table.remove(history,1) end
    history[#history+1]={count=reset and 0 or #s.ops,priority=s.area.priority,ops=reset and s.ops or nil}
end

function Areas.togglePriority(s)
    if s.dragOwner or s.middlePan or #s.penVertices>0 then return false end
    remember(s,false)
    s.area.priority=s.area.priority=="last" and "keep" or "last"
    Areas.refresh(s)
    return true
end

function Areas.reset(s)
    if #s.ops==0 and s.area.priority=="keep" then return end
    remember(s,true)
    s.area.priority="keep"
    s.ops={}
end

function Areas.undo(s)
    local history=s.area.history
    local last=history[#history]
    if last and #s.ops==last.count then
        s.area.priority=last.priority
        if last.ops then s.ops=last.ops end
        table.remove(history)
        return true
    end
    if #s.ops==0 then return false end
    s.ops[#s.ops]=nil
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
    local rule=policy(area.target,s.ops,area.priority)
    local result={show=0,hide=0,points={},rule=rule}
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
    if not area.preview or #s.penVertices>0 or s.dragOwner or s.middlePan
        or area.preview.rule.priority~=area.priority then return false end
    if not Map.isAreaCurrent(area.target) or area.preview.revision~=Packs.getStateRevision() then return false end
    local copy=cloneOps(s.ops)
    if not copy then return false end
    local rule
    if #copy>0 then rule=policy(area.target,copy,area.priority) end
    if persist then
        if not area.canSave then return false,"NoSave" end
        local updated,err=Store.save(snapshot,area.target,copy,area.priority)
        if not updated then return false,err end
        snapshot=updated
    end
    return Map.applyAreas(area.target,rule,persist)
end

-- Screen-space samples show the winning brush, including places without
-- labels. Cache only pure screen coordinates, and pause during map motion.
local function shade(ui,api,s,preview)
    preview.cursor=nil
    if #s.ops==0 or not api.uiToWorldX or not api.uiToWorldY then return end
    local w,h=ui.width,ui.height
    if not w or not h or w<1 or h<1 then return end
    local rule=preview.rule
    local function probe(x,y)
        return Map.areaSample(rule,api:uiToWorldX(x,y),api:uiToWorldY(x,y))
    end
    if ui.getMouseX and ui.getMouseY then
        local mx,my=ui:getMouseX(),ui:getMouseY()
        local bar=s.toolbar
        if mx>=0 and my>=0 and mx<w and my<h and not (bar and mx>=bar.x and mx<bar.x+bar.width
            and my>=bar.y and my<bar.y+bar.height) then
            preview.cursor=probe(mx,my) or "auto"
        end
    end
    local x0,y0=api:uiToWorldX(0,0),api:uiToWorldY(0,0)
    local x1,y1=api:uiToWorldX(w,0),api:uiToWorldY(w,0)
    local x2,y2=api:uiToWorldX(0,h),api:uiToWorldY(0,h)
    local g=preview.grid
    if not g or g.w~=w or g.h~=h or g.x0~=x0 or g.y0~=y0 or g.x1~=x1 or g.y1~=y1
        or g.x2~=x2 or g.y2~=y2 then
        local step=math.max(18,math.ceil(math.sqrt(w*h/1400)))
        local cost=0
        for _,op in ipairs(s.ops) do cost=cost+(op.points and #op.points or 1) end
        preview.grid={w=w,h=h,x0=x0,y0=y0,x1=x1,y1=y1,x2=x2,y2=y2,step=step,
            start=math.floor(step/2),dots={},cursor=0,columns=math.ceil(w/step),
            budget=math.max(2,math.min(120,math.floor(8192/cost)))}
        return
    end
    for i=1,g.budget do
        local x=g.start+(g.cursor%g.columns)*g.step
        local y=g.start+math.floor(g.cursor/g.columns)*g.step
        if y>=h then break end
        g.cursor=g.cursor+1
        if x<w then
            local action=probe(x,y)
            if action then g.dots[#g.dots+1]={x=x,y=y,keep=action=="keep"} end
        end
    end
    for _,dot in ipairs(g.dots) do
        if dot.keep then ui:drawRect(dot.x-2,dot.y-2,5,5,0.72,0.12,1,0.7)
        else ui:drawRect(dot.x-2,dot.y-2,5,5,0.72,1,0.25,0.24) end
    end
end

function Areas.render(ui,api,s)
    local preview=s.area.preview
    if not preview or not ui.drawRect then return end
    if preview.revision~=Packs.getStateRevision() or not Map.isAreaCurrent(s.area.target) then
        s.area.preview=nil
        s.area.error="UI_CML_Area_Stale"
        if s.toolbar then s.toolbar:syncButtons() end
        return
    end
    shade(ui,api,s,preview)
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
