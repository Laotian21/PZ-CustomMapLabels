-- A committed edit replaces objects. History shares immutable paths, while a
-- gesture edits only its private copy and leaves the last saved state intact.
local Model=require("CML_CanvasModel")
local Geometry=require("CML_CanvasGeometry")
local Stroke=require("CML_CanvasStroke")
local Layers=require("CML_CanvasLayers")
local Controller={}
Controller.__index=Controller
local clone=Model.clone
local function snapshot(self)
    local doc=self.doc
    local s={layers=clone(doc.layers),items={},revision=doc.revision,selected=self.selectedId,active=self.activeLayerId,cost=0}
    for i,item in ipairs(doc.items) do
        s.items[i]=item;s.cost=s.cost+(item.points and #item.points or 1)
    end
    return s
end
local function restore(self,s,history)
    local doc=self.doc
    doc.items,doc.layers=s.items,s.layers
    self.activeLayerId,self.selectedId=s.active,s.selected
    doc.revision=history and doc.revision+1 or s.revision
end
local function push(self,stack,s)
    stack[#stack+1]=s
    local cost=0
    for i=#stack,1,-1 do
        cost=cost+stack[i].cost
        if cost>self.maxHistoryPoints or #stack-i>=self.maxHistory then
            for j=1,i do table.remove(stack,1) end
            break
        end
    end
end
function Controller:snapshot() return snapshot(self) end
function Controller:recordSnapshot(s)
    push(self,self.undo,s);self.redo={}
end
local function finishEdit(self,s)
    local valid,err=Model.encode(self.doc)
    if not valid then restore(self,s);return false,err end
    self:recordSnapshot(s)
    return true
end
function Controller.new(doc)
    local ok,err=Model.encode(doc);if not ok then return nil,err end
    local first=Layers.find(doc,"default") or doc.layers[1]
    return setmetatable({doc=doc,activeLayerId=first.id,undo={},redo={},maxHistory=100,maxHistoryPoints=120000},Controller)
end
function Controller:editable(id)
    local l=Layers.find(self.doc,id)
    return l~=nil and l.visible~=false and not l.locked
end
function Controller:setActiveLayer(id)
    if self.gesture or not Layers.find(self.doc,id) then return false,"layer unavailable" end
    self.activeLayerId=id;self.selectedId=nil;return true
end
function Controller:layerVisible(id) return Layers.isVisible(self.doc,id) end
function Controller:layerLocked(id) return Layers.isLocked(self.doc,id) end
function Controller:selected()
    if not self.selectedId then return nil end
    for i,v in ipairs(self.doc.items) do if v.id==self.selectedId then return v,i end end
end
function Controller:selectAt(x,y,margin,layerId)
    if self.gesture then return nil end
    self.selectedId=nil
    for i=#self.doc.layers,1,-1 do
        local id=self.doc.layers[i].id
        if (not layerId or id==layerId) and self:editable(id) then
            local v=Geometry.hitTest(self.doc.items,x,y,margin,id)
            if v then self.selectedId=v.id;self.activeLayerId=id;return v end
        end
    end
end
local function change(self,fn,...)
    if self.gesture then return false,"gesture active" end
    local s=snapshot(self)
    local ok,result=fn(self.doc,...)
    if not ok then restore(self,s);return false,result end
    if fn~=Model.add and fn~=Model.update then
        local valid,err=Model.encode(self.doc)
        if not valid then restore(self,s);return false,err end
    end
    if self.doc.revision~=s.revision then push(self,self.undo,s);self.redo={} end
    return true,result
end
function Controller:addLayer(id,name,index)
    local ok,v=change(self,Layers.add,id,name,index)
    if ok then self:setActiveLayer(id) end
    return ok,v
end
function Controller:updateLayer(id,patch)
    local ok,v=change(self,Layers.update,id,patch)
    local item=self:selected()
    if ok and not self:editable(id) and item and (item.layerId or "default")==id then self.selectedId=nil end
    return ok,v
end
function Controller:removeLayer(id)
    local ok,err=change(self,Layers.remove,id)
    if ok and self.activeLayerId==id then self:setActiveLayer((Layers.find(self.doc,"default") or self.doc.layers[1]).id) end
    return ok,err
end
function Controller:moveLayer(id,index) return change(self,Layers.move,id,index) end
function Controller:assignSelectedToLayer(id)
    local item,index=self:selected()
    if not item or self.gesture or not self:editable(item.layerId) or not self:editable(id) then return false,"layer unavailable" end
    local s=snapshot(self);local copy=clone(item);copy.layerId=id;copy.revision=self.doc.revision+1
    self.doc.items[index]=copy;self.doc.revision=copy.revision;self.activeLayerId=id
    return finishEdit(self,s)
end
function Controller:create(v)
    if type(v)~="table" then return false,"missing object" end
    local item=clone(v);item.layerId=item.layerId or self.activeLayerId
    if not self:editable(item.layerId) then return false,"layer unavailable" end
    local ok,id=change(self,Model.add,item)
    if ok then self.selectedId=id;self.activeLayerId=item.layerId end
    return ok,id
end
function Controller:updateSelected(patch)
    local item=self:selected();if not item or not self:editable(item.layerId) then return false,"selection unavailable" end
    return change(self,Model.update,item.id,patch)
end
function Controller:vertex(index,p,op)
    local v=self:selected()
    if not v or not v.points or v.kind=="freehand" or not v.points[index] then return false,"invalid vertex" end
    if op and (v.kind=="line" or v.kind=="arrow") then return false,"fixed endpoints" end
    local ps=clone(v.points)
    if op=="insert" then table.insert(ps,index+1,p)
    elseif op=="remove" then table.remove(ps,index)
    elseif p then ps[index]=p else return false,"invalid vertex" end
    return self:updateSelected({points=ps})
end
function Controller:duplicate(dx,dy)
    local v=self:selected();if not v or not self:editable(v.layerId) then return false end
    local copy=clone(v);copy.id=nil;Geometry.translate(copy,dx or 0,dy or 0)
    return self:create(copy)
end
function Controller:reorder(front)
    local v,index=self:selected();if not v or self.gesture or not self:editable(v.layerId) then return false end
    local s=snapshot(self);table.remove(self.doc.items,index)
    local copy=clone(v);copy.revision=self.doc.revision+1
    table.insert(self.doc.items,front and #self.doc.items+1 or 1,copy)
    self.doc.revision=copy.revision;return finishEdit(self,s)
end
function Controller:deleteSelected()
    local v=self:selected();if not v or not self:editable(v.layerId) then return false end
    local ok=change(self,Model.remove,v.id);if ok then self.selectedId=nil end;return ok
end
local function begin(self,kind,x,y,anchor)
    local v,i=self:selected()
    if self.gesture or not v or not self:editable(v.layerId) then return false,"selection unavailable" end
    self.gesture={kind=kind,x=x,y=y,before=snapshot(self),itemId=v.id,index=i,anchor=clone(anchor),original=v}
    return true
end
function Controller:beginMove(x,y) return begin(self,"move",x,y) end
function Controller:beginTransform(x,y,anchor) return begin(self,"scale",x,y,anchor or {x=x,y=y}) end
function Controller:beginVertex(index)
    local item=self:selected()
    if not item or not item.points or not item.points[index] or item.kind=="freehand" then return false end
    if not begin(self,"vertex") then return false end
    self.gesture.vertex=index;return true
end
local function preview(self,kind,x,y)
    local g=self.gesture
    if not g or kind~=g.kind or self.selectedId~=g.itemId or self.doc.revision~=g.before.revision then return false end
    local v=clone(g.original)
    if kind=="move" then Geometry.translate(v,x-g.x,y-g.y);g.changed=x~=g.x or y~=g.y
    elseif kind=="vertex" then
        local p=v.points[g.vertex];g.changed=p.x~=x or p.y~=y;p.x,p.y=x,y
    else Geometry.scale(v,g.anchor,x,y);g.changed=x~=1 or y~=1 end
    self.doc.items[g.index]=v;g.previewItem=v;return true
end
local function discardPreview(self,g)
    if not g.previewItem then return end
    -- An external edit may have reordered, removed or replaced the item.
    for i,item in ipairs(self.doc.items) do
        if item==g.previewItem then self.doc.items[i]=g.original;return end
    end
end
function Controller:moveTo(x,y) return preview(self,"move",x,y) end
function Controller:vertexTo(x,y) return preview(self,"vertex",x,y) end
function Controller:transformTo(sx,sy) return preview(self,"scale",sx,sy or sx) end
function Controller:commit()
    local g=self.gesture;if not g then return false end
    self.gesture=nil
    if self.doc.revision~=g.before.revision then discardPreview(self,g);return false,"stale gesture" end
    if not g.changed then restore(self,g.before);return false,"unchanged" end
    self.doc.revision=g.before.revision+1
    if g.index then self.doc.items[g.index].revision=self.doc.revision end
    return finishEdit(self,g.before)
end
function Controller:cancel()
    local g=self.gesture;if not g then return false end
    if g.before.revision==self.doc.revision then restore(self,g.before) else discardPreview(self,g) end
    self.gesture=nil;return true
end
local function history(self,src,dest)
    if self.gesture then return self:cancel() end
    local entry=src[#src];if not entry then return false end
    local current=snapshot(self);restore(self,entry,true)
    self.doc.items={}
    local byId={};for _,v in ipairs(current.items) do byId[v.id]=v end
    for i,v in ipairs(entry.items) do
        if byId[v.id]~=v then
            v=clone(v);v.revision=self.doc.revision
        end
        self.doc.items[i]=v
    end
    local valid,err=Model.encode(self.doc)
    if not valid then restore(self,current);return false,err end
    table.remove(src);push(self,dest,current)
    if self.onHistory then self:onHistory(entry,current) end
    return true
end
function Controller:undoOnce() return history(self,self.undo,self.redo) end
function Controller:redoOnce() return history(self,self.redo,self.undo) end
function Controller:beginFreehand(opts)
    if self.gesture then return false,"gesture active" end
    opts=opts or {};local id=opts.layerId or self.activeLayerId
    if not self:editable(id) then return false,"layer unavailable" end
    self.gesture={kind="freehand",runs={},count=0,stroke=Stroke.begin(opts),layerId=id,before=snapshot(self),style=clone(opts.style)}
    return true
end
function Controller:addFreehandPoint(x,y)
    local g=self.gesture;if not g or g.kind~="freehand" then return false end
    if g.overflow or type(x)~="number" or type(y)~="number" or not (math.abs(x)<math.huge and math.abs(y)<math.huge) then
        g.overflow=true;return false
    end
    if not g.stroke:addPoint(x,y) then return false end
    if g.count>=Model.MAX_POINTS then g.overflow=true;return false end
    g.count=g.count+1;return true
end
function Controller:breakFreehand()
    local g=self.gesture;if not g or g.kind~="freehand" then return false end
    if #g.stroke.points>0 then
        g.runs[#g.runs+1]=g.stroke.points;g.stroke.points={}
    end
    return true
end
function Controller:finishFreehand()
    local g=self.gesture;if not g or g.kind~="freehand" then return false end
    self.gesture=nil
    if g.overflow or self.doc.revision~=g.before.revision then return false,"invalid gesture" end
    if #g.stroke.points>0 then g.runs[#g.runs+1]=g.stroke.points end
    if #g.runs==0 or #self.doc.items+#g.runs>Model.MAX_ITEMS or not self:editable(g.layerId) then return false,"invalid gesture" end
    -- Keep gaps under UI, but treat every run as part of one undoable drag.
    local allocate=Model.idAllocator(self.doc,"freehand")
    local tx
    for _,points in ipairs(g.runs) do
        g.stroke.points=points;tx=g.stroke:finish()
        local id=allocate()
        self.doc.items[#self.doc.items+1]={kind="freehand",layerId=g.layerId,id=id,revision=self.doc.revision+1,
            points=tx.points,style=clone(g.style or {width=tx.width,color=tx.color,alpha=tx.alpha})}
        self.selectedId=id
    end
    self.doc.revision=self.doc.revision+1
    local valid,err=finishEdit(self,g.before)
    if not valid then return false,err end
    return true,self:selected(),tx
end
-- Index the current editable layer once per gesture, in screen pixels. Large
-- strokes use a separate list rather than filling arbitrarily many grid cells.
local function buckets(x1,y1,x2,y2,fn)
    local a,b,c,d=math.floor(x1/128),math.floor(y1/128),math.floor(x2/128),math.floor(y2/128)
    if math.abs(a)>Model.MAX_REVISION or math.abs(b)>Model.MAX_REVISION
        or math.abs(c)>Model.MAX_REVISION or math.abs(d)>Model.MAX_REVISION
        or (c-a+1)*(d-b+1)>256 then return false end
    for x=a,c do for y=b,d do fn(tostring(x)..":"..tostring(y)) end end
    return true
end
local function project(g,p)
    if g.project then return g.project(p.x,p.y) end
    return p.x,p.y
end
local function indexStroke(g,v,i)
    local ps=Geometry.smoothedPoints(v)
    local x1,y1,x2,y2=math.huge,math.huge,-math.huge,-math.huge
    for _,p in ipairs(ps) do
        local x,y=project(g,p)
        if not x or not y or not (math.abs(x)<math.huge and math.abs(y)<math.huge) then return false end
        x1,y1,x2,y2=math.min(x1,x),math.min(y1,y),math.max(x2,x),math.max(y2,y)
    end
    local pad=g.radius+Stroke.screenWidth((v.style or {}).width)/2
    local entry={index=i,x1=x1-pad,y1=y1-pad,x2=x2+pad,y2=y2+pad,points=ps}
    g.entries[i]=entry
    if not buckets(entry.x1,entry.y1,entry.x2,entry.y2,function(k)
        g.grid[k]=g.grid[k] or {};g.grid[k][i]=entry
    end) then g.large[i]=entry end
    return true
end
local function sweep(self,g,a,b)
    local x1,y1,x2,y2=math.min(a.x,b.x),math.min(a.y,b.y),math.max(a.x,b.x),math.max(a.y,b.y)
    local checked={}
    local function inspect(set)
        for i,r in pairs(set or {}) do
            if g.overflow then return end
            if not checked[i] and x1<=r.x2 and y1<=r.y2 and x2>=r.x1 and y2>=r.y1 then
                checked[i]=true;g.candidates=g.candidates+1
                local src=g.before.items[i]
                local previous=g.fragments[i]
                if not previous then
                    local v=clone(src);v.points=r.points;v.style=v.style or {};v.style.width=v.style.width or 2
                    previous={v}
                end
                if #previous>0 then
                    local parts,tx=Stroke.erase(previous,{a,b},g.radius,{project=g.project,whole=g.whole})
                    if not parts or #parts>Model.MAX_ITEMS then g.overflow=true;return end
                    if tx.count>0 then
                        g.totalItems=g.totalItems+#parts-#previous
                        if g.fragments[i] then
                            for _,v in ipairs(previous) do g.totalPoints=g.totalPoints-#v.points end
                        else g.totalPoints=g.totalPoints-#src.points end
                        for _,v in ipairs(parts) do g.totalPoints=g.totalPoints+#v.points end
                        g.fragments[i]=parts;g.changed=true;g.preview=nil
                        -- The surviving geometry is already smoothed. Reapplying the
                        -- filter to the cut ends would distort the visible gap.
                        if r.points~=src.points then for _,v in ipairs(parts) do v.style.smoothing=0 end end
                    end
                end
            end
        end
    end
    if not buckets(x1,y1,x2,y2,function(k) inspect(g.grid[k]) end) then inspect(g.entries) end
    inspect(g.large)
end
function Controller:beginEraser(x,y,opts)
    opts=opts or {};local radius=tonumber(opts.radius) or 0
    local layer=opts.layerId or self.activeLayerId
    if self.gesture or not self:editable(layer) or not (radius>=0 and radius<=512) then return false,"invalid eraser" end
    local g={kind="eraser",layerId=layer,whole=opts.whole==true,project=opts.project,radius=radius,
        minDistance=math.max(0,opts.minDistance or 1.5),before=snapshot(self),candidates=0,
        grid={},large={},entries={},fragments={},count=0}
    g.totalItems,g.totalPoints=#self.doc.items,g.before.cost
    for i,v in ipairs(self.doc.items) do
        local s=v.style or {}
        if v.kind=="freehand" and (v.layerId or "default")==layer and s.visible~=false
            and (not opts.selectedOnly or v.id==self.selectedId)
            and (not opts.zoom or (opts.zoom>=(s.minZoom or 0) and opts.zoom<=(s.maxZoom or 24))) then
            if not indexStroke(g,v,i) then return false,"projection unavailable" end
        end
    end
    self.gesture=g
    if not self:addEraserPoint(x,y,true) then self.gesture=nil;return false,"invalid eraser" end
    return true
end
function Controller:breakEraser()
    local g=self.gesture;if g and g.kind=="eraser" then g.last=nil end
end
function Controller:addEraserPoint(x,y,force)
    local g=self.gesture;if not g or g.kind~="eraser" or g.overflow then return false end
    if type(x)~="number" or type(y)~="number" or not (math.abs(x)<math.huge and math.abs(y)<math.huge) then
        g.overflow=true;return false
    end
    if g.last and not force and Geometry.distance2(g.last.x,g.last.y,x,y)<g.minDistance^2 then return false end
    g.count=g.count+1;if g.count>Model.MAX_POINTS then g.overflow=true;return false end
    local p={x=x,y=y};sweep(self,g,g.last or p,p);g.last=p
    if g.totalItems>Model.MAX_ITEMS or g.totalPoints>Model.MAX_POINTS then g.overflow=true end
    return not g.overflow
end
function Controller:erasePreview()
    local g=self.gesture;if not g or g.kind~="eraser" or g.overflow or not g.changed then return self.doc end
    if g.preview then return g.preview end
    local out={items={},layers=self.doc.layers,revision=self.doc.revision,previewSource=self.doc}
    for i,v in ipairs(self.doc.items) do
        if g.fragments[i] then for _,piece in ipairs(g.fragments[i]) do out.items[#out.items+1]=piece end
        else out.items[#out.items+1]=v end
    end
    g.preview=out;return out
end
function Controller:finishEraser(x,y)
    local g=self.gesture;if not g or g.kind~="eraser" then return false end
    if x and y then self:addEraserPoint(x,y,true) end
    if g.overflow or g.before.revision~=self.doc.revision or not self:editable(g.layerId) then
        self:cancel();return false,"invalid gesture"
    end
    if not g.changed then self.gesture=nil;return false,"eraser missed" end
    local allocate,items=Model.idAllocator(self.doc,"freehand"),{}
    for i,v in ipairs(self.doc.items) do
        local parts=g.fragments[i]
        if parts then
            for j,p in ipairs(parts) do
                if j>1 then p.id=allocate() end
                p.revision=self.doc.revision+1;items[#items+1]=p
            end
            if #parts==0 and self.selectedId==v.id then self.selectedId=nil end
        else items[#items+1]=v end
    end
    self.doc.items=items
    return self:commit()
end
return Controller
