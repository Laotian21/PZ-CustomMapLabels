-- The inspector owns a separate preview. No controller transaction exists
-- during pointer capture, so a stale release cannot roll back another edit.
local Model=require("CML_CanvasModel")
local Geometry=require("CML_CanvasGeometry")
local Renderer=require("CML_CanvasRenderer")
local Projection=require("CML_CanvasProjection")
local Scale=require("CML_CanvasScale")
local Stroke=require("CML_CanvasStroke")
local Inspector={}
local function finite(n) return type(n)=="number" and math.abs(n)<math.huge end
local function inverse(api,x,y)
    return api:uiToWorldX(x,y),api:uiToWorldY(x,y),api.getZoomF and api:getZoomF() or 0
end
local function pointer(ui,x,y,blocked)
    if blocked or not finite(x) or not finite(y) or x<0 or y<0 or x>=ui.width or y>=ui.height then return end
    local ok,a,b,z=pcall(inverse,ui.mapAPI,x,y)
    if ok and finite(a) and finite(b) and finite(z) and math.abs(a)<=10000000 and math.abs(b)<=10000000 then
        return a,b,z
    end
end
function Inspector.mapBlocked(ui)
    local w=ui and ui._cmlCanvasProps
    return w~=nil and (w.ids~=nil or w.presetDialog~=nil or w.picker~=nil or w.sliding~=nil or w.dragging==true)
end
function Inspector.mapActive(ui)
    local w=ui and ui._cmlCanvasProps
    return w~=nil and w.mapDrag~=nil
end
function Inspector.mapCancel(ui)
    local w=ui and ui._cmlCanvasProps
    local d=w and w.mapDrag
    if not d then return false end
    w.mapDrag,w.preview=nil,d.previous
    return true
end
local function current(w)
    local c=w.controller
    return (not w.validate or w.validate()) and w.map._cmlCanvasProps==w
        and c.doc==w.sourceDoc and c.doc.revision==w.revision and not c.gesture
        and not Renderer.isOverview(w.map,c.doc) and not Inspector.mapBlocked(w.map)
        and (w.draft or (w.live and c:selectionCount()==1 and c:selected()==w.source and c:canEditItem(w.source)))
end
local function editable(w,v,z)
    local filter=w.map._cmlCanvasFilter
    return v and not v.groupId and not v.locked and w.controller:editable(v.layerId or "default")
        and Geometry.isMapVisible(v,z) and (not filter or filter(v,w.controller.doc)~=false)
end
-- Reopen the appropriate form for an explicit hit on a different object.
-- The runtime close callback belongs to the entire inspection session.
local function bind(w,v,z)
    local ui,c=w.map,w.controller
    if not c:selectObjects({v.id},v.id,z) then return end
    local close=w.onClose
    w.onClose=nil
    Inspector.close(ui)
    local ok,nextForm=Inspector.open(ui,c,close)
    if not ok then if close then close(w.changed==true) end;return end
    nextForm.onChange,nextForm.validate,nextForm.changed=w.onChange,w.validate,w.changed
    nextForm:setX(w.x);nextForm:setY(w.y)
    nextForm.moved=w.moved
    if w.mini then nextForm:setMini(true) end
    return nextForm
end
local function draftHit(ui,item,x,y)
    if not item then return false end
    local a,b=Renderer.project(ui,item.x,item.y)
    if not a then return false end
    if Geometry.distance2(a,b,x,y)<=100 then return true end
    local r=Renderer.eraseRecord(ui,item,Scale.current(ui))
    if not r then return false end
    if r.projection then return Projection.hit(r,x,y,4) end
    local p={x=x,y=y}
    return Stroke.hitsRecord(r,p,p,4)
end
function Inspector.mapDown(ui,x,y,blocked)
    local w=ui and ui._cmlCanvasProps
    if not w or w.mapDrag or Inspector.mapBlocked(ui) then return false end
    local a,b,z=pointer(ui,x,y,blocked)
    if not a or not current(w) then return false end
    local c,v=w.controller
    if w.draft then
        if not w.boxes.x or not w.boxes.y then return false end
        w:previewColors({})
        v=w.preview and w.preview.item
        if not editable(w,v,z) then return false end
        local ok,hit=pcall(draftHit,ui,v,x,y)
        if not ok or not hit then return false end
    else
        if not w:flushFields() then return false end
        local ok,hit,grip=pcall(Renderer.hitTest,ui,c.doc,x,y,4,nil,c:selectionSet(),c:selectionCount())
        if not ok then return false end
        v=hit or grip
        if not editable(w,v,z) or not current(w) then return false end
        if v~=w.source then
            w=bind(w,v,z)
            if not w or not current(w) then return false end
        end
    end
    local field=w:focusedField()
    if field then w.boxes[field]:unfocus() end
    if not current(w) then return false end
    w.mapDrag={a=a,b=b,x=x,y=y,base=v,source=w.source,revision=w.revision,
        previous=w.preview,layer=c.activeLayerId,selection=c:selectionSet()}
    return true
end
function Inspector.mapMove(ui,x,y,blocked)
    local w=ui and ui._cmlCanvasProps
    local d=w and w.mapDrag
    if not d then return false end
    local a,b,z=pointer(ui,x,y,blocked)
    local c=w.controller
    if not a or not current(w) or w.mapDrag~=d or d.source~=w.source or d.revision~=w.revision
        or d.layer~=c.activeLayerId or d.selection~=c:selectionSet() or not editable(w,d.base,z) then
        Inspector.mapCancel(ui)
        return false
    end
    if not d.moved and Geometry.distance2(d.x,d.y,x,y)<9 then return true end
    d.moved=true
    local item=Geometry.translate(Model.clone(d.base),a-d.a,b-d.b)
    if not Model.validateItem(item) then Inspector.mapCancel(ui);return false end
    d.a2,d.b2=a,b
    w.preview={item=item,source=d.source,draft=w.draft}
    return true
end
function Inspector.mapUp(ui,x,y,blocked)
    if not Inspector.mapMove(ui,x,y,blocked) then return false end
    local w=ui._cmlCanvasProps
    local d,c=w.mapDrag,w.controller
    local item=w.preview and w.preview.item
    w.mapDrag,w.preview=nil,d.previous
    if not d.moved or (d.a==d.a2 and d.b==d.b2) then return true end
    if w.draft then
        w.boxes.x:setText(tostring(item.x));w.boxes.y:setText(tostring(item.y))
        if item.leader then
            w.boxes.leaderX:setText(tostring(item.leader.x));w.boxes.leaderY:setText(tostring(item.leader.y))
        end
        w:previewColors({})
        return true
    end
    if not c:beginMove(d.a,d.b) then return false end
    if not c:moveTo(d.a2,d.b2) then c:cancel();return false end
    if not c:commit() then return false end
    w:refresh(true,true)
    return true
end
return Inspector
