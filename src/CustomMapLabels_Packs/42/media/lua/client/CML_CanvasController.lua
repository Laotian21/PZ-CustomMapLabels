-- A committed edit replaces objects. History shares immutable paths, while a
-- gesture edits only its private copy and leaves the last saved state intact.
local Model=require("CML_CanvasModel")
local Geometry=require("CML_CanvasGeometry")
local Arrange=require("CML_CanvasArrange")
local Stroke=require("CML_CanvasStroke")
local Renderer=require("CML_CanvasRenderer")
local Layers=require("CML_CanvasLayers")
local Rows=require("CML_CanvasRows")
local Style=require("CML_Style")
local Controller={}
Controller.__index=Controller
local clone=Model.clone
local targets
-- Selection sets are immutable once installed. History can safely share them.
local function install(self,id,set,count)
    self.selectedId,self.selectionPrimary=id,id
    self.selectionLookup=set or (id and {[id]=true} or {})
    self.selectionSize=count or (id and 1 or 0)
end
function Controller:selectionSet()
    if not self.selectionLookup or self.selectionPrimary~=self.selectedId then install(self,self.selectedId) end
    return self.selectionLookup
end
function Controller:selectionCount()
    self:selectionSet()
    return self.selectionSize
end
function Controller:isSelected(id) return self:selectionSet()[id]==true end
function Controller:selectionIds()
    local ids,selected={},self:selectionSet()
    for _,v in ipairs(self.doc.items) do if selected[v.id] then ids[#ids+1]=v.id end end
    return ids
end
function Controller:clearSelection()
    if self.gesture then return false,"gesture active" end
    install(self,nil);return true,0
end
local function editableLayers(self)
    local allowed={}
    for _,l in ipairs(self.doc.layers) do allowed[l.id]=not l.locked and l.visible~=false end
    return allowed
end
local function requested(ids)
    if type(ids)~="table" or #ids>Model.MAX_ITEMS then return nil,"selection unavailable" end
    local set,n,total={},0,0
    for k,id in pairs(ids) do
        if type(k)~="number" or k<1 or k>#ids or k~=math.floor(k) or type(id)~="string" then return false,"invalid selection" end
        total=total+1
        if not set[id] then set[id]=true;n=n+1 end
    end
    if total~=#ids then return nil,"invalid selection" end
    return set,n
end
local function selectItems(self,ids,primary,expand,zoom)
    if self.gesture then return false,"gesture active" end
    local set,n=requested(ids)
    if not set then return false,n end
    if primary~=nil and not set[primary] then return false,"invalid selection" end
    if n==0 then return self:clearSelection() end
    primary=primary or ids[#ids]
    if expand then
        local groups={}
        for _,v in ipairs(self.doc.items) do if set[v.id] and v.groupId then groups[v.groupId]=true end end
        for _,v in ipairs(self.doc.items) do
            if groups[v.groupId] and not set[v.id] then
                if not Geometry.isMapVisible(v,zoom) then return false,"hidden group member" end
                set[v.id]=true;n=n+1
            end
        end
    end
    local allowed,found,active=editableLayers(self),0,nil
    for _,v in ipairs(self.doc.items) do
        if set[v.id] then
            local layer=v.layerId or "default"
            -- Locating one read-only object in the list remains possible.
            if n>1 and (not allowed[layer] or v.locked) then return false,"layer unavailable" end
            if v.id==primary then active=layer end
            found=found+1
        end
    end
    if found~=n then return false,"selection unavailable" end
    install(self,primary,set,n);self.activeLayerId=active
    return true,n
end
-- The object list may explicitly isolate one member. Map picks expand groups.
function Controller:setSelection(ids,primary) return selectItems(self,ids,primary,false) end
function Controller:selectObjects(ids,primary,zoom) return selectItems(self,ids,primary,true,zoom) end
function Controller:toggleSelection(id,zoom)
    if self.gesture or type(id)~="string" then return false,"selection unavailable" end
    local ids=self:selectionIds()
    if #ids~=self:selectionCount() then return false,"stale selection" end
    if self:isSelected(id) then
        local group,keep,primary=nil,{},nil
        for _,v in ipairs(self.doc.items) do if v.id==id then group=v.groupId;break end end
        for _,v in ipairs(self.doc.items) do
            if self:isSelected(v.id) and v.id~=id and (not group or v.groupId~=group) then
                keep[#keep+1]=v.id
                if self.selectedId==v.id then primary=v.id end
            end
        end
        return self:setSelection(keep,primary)
    end
    ids[#ids+1]=id;return self:selectObjects(ids,id,zoom)
end
targets=function(self)
    if self.gesture or not self.selectedId then return nil,"selection unavailable" end
    local out,allowed,set={},editableLayers(self),self:selectionSet()
    for i,v in ipairs(self.doc.items) do
        if set[v.id] then
            if v.locked or not allowed[v.layerId or "default"] then return nil,"layer unavailable" end
            out[#out+1]={index=i,original=v}
        end
    end
    if #out~=self:selectionCount() then return nil,"stale selection" end
    return out
end
local function snapshot(self)
    local doc=self.doc
    local s={layers=clone(doc.layers),items={},revision=doc.revision,selected=self.selectedId,active=self.activeLayerId,cost=0}
    s.lookup,s.size=self:selectionSet(),self.selectionSize
    if self.noteSession then s.links=self.noteSession.links end
    -- Explicit snapshots taken during a drag must not share its mutable buffers.
    local g=self.gesture
    local transient
    if g and g.previewItem then
        transient={}
        for _,e in ipairs(g.entries) do transient[e.preview]=true end
    end
    for i,item in ipairs(doc.items) do
        s.items[i]=transient and transient[item] and clone(item) or item
        s.cost=s.cost+Model.pointCount(item)
    end
    return s
end
local function restore(self,s,history)
    local doc=self.doc
    doc.items,doc.layers=s.items,s.layers
    if self.noteSession then self.noteSession.links=s.links end
    self.activeLayerId=s.active;install(self,s.selected,s.lookup,s.size)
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
    local valid,err=Model.checkEdit(self.doc)
    if not valid then restore(self,s);return false,err end
    self:recordSnapshot(s)
    return true
end
function Controller.new(doc)
    local ok,err=Model.checkEdit(doc);if not ok then return nil,err end
    local first=Layers.find(doc,"default") or doc.layers[1]
    return setmetatable({doc=doc,activeLayerId=first.id,undo={},redo={},maxHistory=100,maxHistoryPoints=120000},Controller)
end
function Controller:editable(id)
    local l=Layers.find(self.doc,id)
    return l~=nil and l.visible~=false and not l.locked
end
function Controller:canEditItem(item)
    return item~=nil and not item.locked and self:editable(item.layerId)
end
function Controller:setActiveLayer(id)
    if self.gesture or not Layers.find(self.doc,id) then return false,"layer unavailable" end
    self.activeLayerId=id;install(self,nil);return true
end
function Controller:layerVisible(id) return Layers.isVisible(self.doc,id) end
function Controller:layerLocked(id) return Layers.isLocked(self.doc,id) end
function Controller:selected()
    if not self.selectedId then return nil end
    for i,v in ipairs(self.doc.items) do if v.id==self.selectedId then return v,i end end
end
function Controller:selectAt(x,y,margin,layerId)
    if self.gesture then return nil end
    install(self,nil)
    for i=#self.doc.layers,1,-1 do
        local id=self.doc.layers[i].id
        if (not layerId or id==layerId) and self:editable(id) then
            local v=Geometry.hitTest(self.doc.items,x,y,margin,id)
            if v then
                if self:selectObjects({v.id},v.id) then return v end
                return nil
            end
        end
    end
end
local function change(self,fn,...)
    if self.gesture then return false,"gesture active" end
    local s=snapshot(self)
    -- Model.add stages the candidate in the document before validating.
    -- Roll that stage back even if validation raises during path completion.
    local ok,result
    if fn==Model.add then
        local called
        called,ok,result=pcall(fn,self.doc,...)
        if not called then restore(self,s);return false,"invalid object" end
    else ok,result=fn(self.doc,...) end
    if not ok then restore(self,s);return false,result end
    if fn~=Model.add and fn~=Model.update then
        local valid,err=Model.checkEdit(self.doc)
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
    if ok and not self:editable(id) then
        for _,item in ipairs(self.doc.items) do
            if (item.layerId or "default")==id and self:isSelected(item.id) then install(self,nil);break end
        end
    end
    return ok,v
end
function Controller:removeLayer(id)
    local ok,err=change(self,Layers.remove,id)
    if ok and self.activeLayerId==id then self:setActiveLayer((Layers.find(self.doc,"default") or self.doc.layers[1]).id) end
    return ok,err
end
function Controller:moveLayer(id,index) return change(self,Layers.move,id,index) end
function Controller:assignSelectedToLayer(id)
    if self:selectionCount()>1 then return self:batchEdit({layerId=id}) end
    local item,index=self:selected()
    if self.gesture or not self:canEditItem(item) or not self:editable(id) then return false,"layer unavailable" end
    local s=snapshot(self);local copy=clone(item);copy.layerId=id;copy.revision=self.doc.revision+1
    self.doc.items[index]=copy;self.doc.revision=copy.revision;self.activeLayerId=id
    return finishEdit(self,s)
end
function Controller:create(v)
    if type(v)~="table" or v.locked~=nil or v.groupId~=nil then return false,"invalid object" end
    local item=clone(v);item.layerId=item.layerId or self.activeLayerId
    if not self:editable(item.layerId) then return false,"layer unavailable" end
    local ok,id=change(self,Model.add,item)
    if ok then install(self,id);self.activeLayerId=item.layerId end
    return ok,id
end
function Controller:updateSelected(patch,clearRoute)
    if self:selectionCount()>1 then return false,"multiple objects" end
    local item=self:selected();if not self:canEditItem(item) then return false,"selection unavailable" end
    return change(self,Model.update,item.id,patch,clearRoute)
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
local function finite(n) return type(n)=="number" and math.abs(n)<math.huge end
local function center(entries)
    local left,top,right,bottom=math.huge,math.huge,-math.huge,-math.huge
    for _,e in ipairs(entries) do
        local v=e.original
        local x,y,x2,y2=Geometry.bounds(v)
        local pad=v.style and v.style.width or 0
        left,top=math.min(left,x+pad),math.min(top,y+pad)
        right,bottom=math.max(right,x2-pad),math.max(bottom,y2-pad)
    end
    return {x=(left+right)/2,y=(top+bottom)/2}
end
local function completeBatch(self,before,count)
    self.doc.revision=before.revision+1
    local ok,err=finishEdit(self,before)
    if not ok then return false,err end
    return true,count
end
local function groupAllocator(doc)
    local used={}
    for _,v in ipairs(doc.items) do if v.groupId then used[v.groupId]=true end end
    local index=1
    return function()
        while used["group_"..index] do index=index+1 end
        local id="group_"..index;index=index+1
        return id
    end
end
local function wholeUnits(self)
    local entries,err=targets(self);if not entries then return nil,err end
    local groups,units={},0
    for _,e in ipairs(entries) do
        local id=e.original.groupId
        if not id or not groups[id] then units=units+1 end
        if id then groups[id]=true end
    end
    -- Never dissolve or replace a group via an isolated member.
    for _,v in ipairs(self.doc.items) do
        if groups[v.groupId] and not self:isSelected(v.id) then return nil,"incomplete group" end
    end
    return entries,units
end
function Controller:arrangementUnitCount()
    local entries,units=wholeUnits(self)
    return entries and units or 0
end
function Controller:arrangeSelection(mode)
    local entries,units=wholeUnits(self)
    if not entries then return false,units end
    local list={}
    for i,e in ipairs(entries) do list[i]=e.original end
    local offsets,err=Arrange.plan(list,mode)
    if not offsets then return false,err end
    local before,count=snapshot(self),0
    for _,e in ipairs(entries) do
        local delta=offsets[e.original.id]
        if delta.dx~=0 or delta.dy~=0 then
            local v=clone(e.original)
            Geometry.translate(v,delta.dx,delta.dy)
            v.revision=before.revision+1;self.doc.items[e.index]=v;count=count+1
        end
    end
    if count==0 then return true,0 end
    return completeBatch(self,before,count)
end
local function regroup(self,group)
    local entries,units=wholeUnits(self);if not entries then return false,units end
    if group and #entries<2 then return false,"too few objects" end
    if group and units==1 then return true,0 end
    local before,count=snapshot(self),0
    local groupId
    if group then groupId=groupAllocator(self.doc)() end
    for _,e in ipairs(entries) do
        if e.original.groupId~=groupId then
            local v=clone(e.original);v.groupId=groupId;v.revision=before.revision+1
            self.doc.items[e.index]=v;count=count+1
        end
    end
    if count==0 then return true,0 end
    return completeBatch(self,before,count)
end
function Controller:groupSelected() return regroup(self,true) end
function Controller:ungroupSelected() return regroup(self,false) end
function Controller:setItemsLocked(ids,locked)
    if self.gesture or type(locked)~="boolean" then return false,"invalid lock" end
    local set,n=requested(ids)
    if not set or n==0 then return false,"invalid selection" end
    local found,changes,allowed=0,{},editableLayers(self)
    for i,v in ipairs(self.doc.items) do
        if set[v.id] then
            if not allowed[v.layerId or "default"] then return false,"layer unavailable" end
            found=found+1
            if (v.locked==true)~=locked then changes[#changes+1]=i end
        end
    end
    if found~=n then return false,"stale selection" end
    if #changes==0 then return true,0 end
    local before=snapshot(self)
    for _,i in ipairs(changes) do
        local v=clone(before.items[i]);v.locked=locked or nil;v.revision=before.revision+1
        self.doc.items[i]=v
        if locked and self:isSelected(v.id) then install(self,nil) end
    end
    return completeBatch(self,before,#changes)
end
local function setColor(s,kind,value)
    if type(s)~="table" or type(value)~="table" and type(value)~="string" then return false end
    local text=kind=="text" or kind=="note" or kind=="icon"
    local key=text and "ink" or (kind=="freehand" and "color" or "stroke")
    local old=(text and s.ink) or s.color or s.stroke
    local color=clone(value)
    if type(old)=="table" and old.a~=nil then
        if type(color)=="string" then
            local r,g,b=tonumber(color:sub(2,3),16),tonumber(color:sub(4,5),16),tonumber(color:sub(6,7),16)
            if not r or not g or not b then return false end
            color={r=r/255,g=g/255,b=b/255}
        end
        if color.a==nil then color.a=old.a end
    end
    if old==color or (type(old)=="table" and type(color)=="table"
        and old.r==color.r and old.g==color.g and old.b==color.b and old.a==color.a) then return false end
    if not text and key=="stroke" then s.color=nil end
    s[key]=color
    return true
end
local function validBatchColor(value)
    if type(value)=="string" then return value:match("^#%x%x%x%x%x%x$")~=nil end
    if type(value)~="table" then return false end
    for _,key in ipairs({"r","g","b","a"}) do
        if value[key]~=nil and (not finite(value[key]) or value[key]<0 or value[key]>1) then return false end
    end
    return value.r~=nil and value.g~=nil and value.b~=nil
end
-- Return the fields that are meaningful for the current selection.  The
-- summary is deliberately additive: mixed selections keep a field when at
-- least one selected object can consume it, and batchEdit routes the value
-- per object.  The UI uses this instead of guessing from the primary item.
function Controller:batchCapabilities()
    local entries,err=targets(self)
    if not entries then return nil,err end
    local caps={move=true,scale=true,color=false,width=false,zoom=true,count=#entries,
        perspective=false,rotation=false,fixedSize=false,textStyle=false,font=false,
        decorations=false,halo=false,dash=false,fill=false,typography=false,opacity=false,iconEffects=false}
    for _,e in ipairs(entries) do
        local k=e.original.kind
        if k=="text" or k=="note" or k=="icon" or k=="line" or k=="polyline"
            or k=="arrow" or k=="freehand" or k=="rect" or k=="polygon"
            or k=="circle" or k=="ellipse" then caps.color=true end
        if k~="text" and k~="note" and k~="icon" then caps.width=true end
        if k=="text" or k=="note" or k=="icon" then
            caps.perspective,caps.rotation,caps.fixedSize=true,true,true
        end
        if k=="text" or k=="note" then
            caps.textStyle,caps.font,caps.decorations,caps.halo=true,true,true,true
            caps.typography,caps.opacity=true,true
        end
        if k=="icon" then caps.iconEffects,caps.halo,caps.opacity=true,true,true end
        if k~="text" and k~="note" and k~="icon" then caps.opacity=true end
        if k=="line" or k=="polyline" or k=="arrow" or k=="freehand"
            or k=="rect" or k=="polygon" or k=="circle" or k=="ellipse" then caps.dash=true end
        if k=="rect" or k=="polygon" or k=="circle" or k=="ellipse" then caps.fill=true end
    end
    return caps
end
-- A style preview shares immutable geometry and follows the exact
-- commit rules, including freehand ink, per-line overrides and opacity.
function Controller:previewColor(original,value,fields)
    local item,style={},{}
    for k,v in pairs(original) do item[k]=v end
    for k,v in pairs(original.style or {}) do style[k]=v end
    item.style=style
    if value then setColor(style,item.kind,value) end
    if fields then
        if item.kind~="text" and item.kind~="note" and item.kind~="icon" and fields.width then style.width=fields.width end
        local low,high=fields.minZoom or style.minZoom,fields.maxZoom or style.maxZoom
        if (low or 0)<=(high or 24) then style.minZoom,style.maxZoom=low,high end
        for _,key in ipairs({"opacity","letterSpacing","lineSpacing","paragraphSpacing","rotation","matchPerspective","fixedSize","fontSize","fontId","bold","italic","underline","strike","stroke","halo","shadow","glow","background","backgroundBorder","padding","tintMode","flipX","flipY"}) do
            if fields[key]~=nil then style[key]=clone(fields[key]) end
        end
    end
    return item
end
local editFields={dx=true,dy=true,scale=true,style=true,layerId=true,anchor=true}
local styleFields={color=true,width=true,minZoom=true,maxZoom=true,visible=true,
    matchPerspective=true,rotation=true,fixedSize=true,fontSize=true,fontId=true,
    bold=true,italic=true,underline=true,strike=true,stroke=true,halo=true,
    dash=true,fillState=true,fill=true,fillOpacity=true,letterSpacing=true,lineSpacing=true,
    paragraphSpacing=true,opacity=true,shadow=true,glow=true,background=true,backgroundBorder=true,
    padding=true,tintMode=true,flipX=true,flipY=true}
function Controller:batchEdit(patch)
    if type(patch)~="table" then return false,"invalid batch" end
    for k in pairs(patch) do if not editFields[k] then return false,"invalid batch" end end
    local dx,dy,scale,anchor=patch.dx,patch.dy,patch.scale,patch.anchor
    if (dx~=nil and not finite(dx)) or (dy~=nil and not finite(dy))
        or (scale~=nil and (not finite(scale) or scale<=0))
        or (anchor~=nil and (type(anchor)~="table" or not finite(anchor.x) or not finite(anchor.y)))
        or (patch.layerId~=nil and (type(patch.layerId)~="string" or not self:editable(patch.layerId)))
        or (patch.style~=nil and type(patch.style)~="table") then return false,"invalid batch" end
    local style=patch.style or {}
    for k in pairs(style) do if not styleFields[k] then return false,"invalid style" end end
    for k,value in pairs(style) do
        if (k=="color" or k=="fill" or k=="halo") and not validBatchColor(value) then return false,"invalid style" end
        if k=="fillOpacity" and (not finite(tonumber(value)) or tonumber(value)<0 or tonumber(value)>1) then return false,"invalid style" end
        if k=="letterSpacing" and (not finite(tonumber(value)) or tonumber(value)<-10 or tonumber(value)>64) then return false,"invalid style" end
        if k=="lineSpacing" and (not finite(tonumber(value)) or tonumber(value)<-32 or tonumber(value)>128) then return false,"invalid style" end
        if k=="paragraphSpacing" and (not finite(tonumber(value)) or tonumber(value)<0 or tonumber(value)>128) then return false,"invalid style" end
        if k=="opacity" and (not finite(tonumber(value)) or tonumber(value)<0 or tonumber(value)>1) then return false,"invalid style" end
        if k=="tintMode" and value~="auto" and value~="none" and value~="tint" then return false,"invalid style" end
        if (k=="flipX" or k=="flipY") and type(value)~="boolean" then return false,"invalid style" end
        if (k=="shadow" or k=="glow") and (type(value)~="table" or not validBatchColor(value.color or {r=0,g=0,b=0,a=1})
            or not finite(tonumber(value.strength)) or tonumber(value.strength)<0 or tonumber(value.strength)>1) then return false,"invalid style" end
    end
    -- Validate once before applying caller-supplied style values to every copy.
    local entries,err=targets(self);if not entries then return false,err end
    local before=snapshot(self)
    if scale and scale~=1 then anchor=anchor or center(entries) end
    local count,changes=0,{}
    for _,e in ipairs(entries) do
        local v=clone(e.original)
        local changed=false
        if scale and scale~=1 then Geometry.scale(v,anchor,scale,scale);changed=true end
        if (dx or 0)~=0 or (dy or 0)~=0 then Geometry.translate(v,dx or 0,dy or 0);changed=true end
        if patch.layerId and (v.layerId or "default")~=patch.layerId then v.layerId=patch.layerId;changed=true end
        for k,value in pairs(style) do
            local text=v.kind=="text" or v.kind=="note"
            local icon=v.kind=="icon"
            local path=not text and not icon
            local applies=(k=="color" or k=="minZoom" or k=="maxZoom" or k=="visible" or k=="opacity")
                or ((k=="width" or k=="dash") and path)
                or ((k=="matchPerspective" or k=="rotation" or k=="fixedSize") and (text or icon))
                or ((k=="fontSize" or k=="fontId" or k=="bold" or k=="italic" or k=="underline" or k=="strike") and text)
                or ((k=="stroke" or k=="halo") and (text or icon))
                or ((k=="flipX" or k=="flipY") and icon)
                or ((k=="letterSpacing" or k=="lineSpacing" or k=="paragraphSpacing") and text)
                or ((k=="shadow" or k=="glow" or k=="background" or k=="backgroundBorder" or k=="padding" or k=="tintMode") and (text or icon))
            if applies then
                v.style=v.style or {}
                if k=="color" then changed=setColor(v.style,v.kind,value) or changed
                elseif k=="fontId" then
                    if v.style.fontId~=value or v.style.fontVersion~=1 then
                        v.style.fontId=value;v.style.fontVersion=1;changed=true
                    end
                elseif v.style[k]~=value then v.style[k]=value;changed=true end
            end
        end
        local closed=v.kind=="rect" or v.kind=="polygon" or v.kind=="circle" or v.kind=="ellipse"
        if closed and (style.fill~=nil or style.fillOpacity~=nil or style.fillState~=nil) then
            v.style=v.style or {}
            if style.fill~=nil then
                local f=clone(style.fill)
                if type(f)=="string" then f=Style.parseRGB(f) end
                if type(f)=="table" then
                    if f.a==nil then f.a=v.style.fillAlpha or (type(v.style.fill)=="table" and v.style.fill.a) or .25 end
                    v.style.fill=f;v.style.fillAlpha=f.a;changed=true
                end
            end
            if style.fillOpacity~=nil then
                local n=tonumber(style.fillOpacity)
                if n then
                    v.style.fillAlpha=n
                    if type(v.style.fill)=="table" then
                        v.style.fill=clone(v.style.fill);v.style.fill.a=n
                    elseif type(v.style.fill)=="string" then
                        local f=Style.parseRGB(v.style.fill)
                        if f then f.a=n;v.style.fill=f end
                    end
                    changed=true
                end
            end
            if style.fillState~=nil then
                local on=(style.fillState=="on" or style.fillState==true)
                if on then
                    local f=v.style.fill or v.style.ink or v.style.stroke or {r=1,g=1,b=1,a=.25}
                    if type(f)=="string" then f=Style.parseRGB(f) or {r=1,g=1,b=1,a=.25} else f=clone(f) end
                    local alpha=(type(style.fillOpacity)=="number" and style.fillOpacity) or v.style.fillAlpha or (f.a and f.a>0 and f.a) or .25
                    f.a=alpha;v.style.fill=f;v.style.fillAlpha=alpha;changed=true
                elseif v.style.fill~=nil then
                    if type(v.style.fill)=="table" and (v.style.fill.a or 0)>0 then v.style.fillAlpha=v.style.fill.a end
                    v.style.fill=nil;changed=true
                end
            end
        end
        if changed then
            v.revision=before.revision+1
            if not Model.validateItem(v) then return false,"invalid style" end
            changes[#changes+1]={index=e.index,item=v};count=count+1
        end
    end
    if count==0 then return true,0 end
    local candidate={format=self.doc.format,version=self.doc.version,boardId=self.doc.boardId,
        layers=clone(before.layers),items={},revision=before.revision+1}
    for i,item in ipairs(before.items) do candidate.items[i]=item end
    for _,change in ipairs(changes) do candidate.items[change.index]=change.item end
    local valid=Model.checkEdit(candidate)
    if not valid then return false,"invalid style" end
    self.doc.items,self.doc.revision=candidate.items,candidate.revision
    if patch.layerId then self.activeLayerId=patch.layerId end
    return completeBatch(self,before,count)
end
function Controller:batchTranslate(dx,dy) return self:batchEdit({dx=dx,dy=dy}) end
function Controller:batchStyle(style) return self:batchEdit({style=style}) end
-- Only personal, editable text participates. Count once when opening the
-- confirmation, then check again before creating a single history entry.
local function followTargets(self)
    local allowed,indices=editableLayers(self),{}
    for i,v in ipairs(self.doc.items) do
        if (v.kind=="text" or v.kind=="note") and not v.locked and allowed[v.layerId or "default"]
            and (not v.style or v.style.fontId~="@follow") then indices[#indices+1]=i end
    end
    return indices
end
function Controller:fontResetCount() return #followTargets(self) end
function Controller:resetTextFontsToFollow(expected)
    if self.gesture then return false,"gesture active" end
    local indices=followTargets(self)
    if expected and expected~=#indices then return false,"stale selection" end
    if #indices==0 then return true,0 end
    local before=snapshot(self)
    for _,i in ipairs(indices) do
        local item=clone(before.items[i])
        item.style=item.style or {}
        if item.style.lineColors then Rows.migrate(item.style,item.text) end
        item.style.fontId,item.style.fontVersion="@follow",1
        item.revision=before.revision+1
        self.doc.items[i]=item
    end
    return completeBatch(self,before,#indices)
end
function Controller:batchDuplicate(dx,dy)
    local entries,err=targets(self);if not entries then return false,err end
    if (dx~=nil and not finite(dx)) or (dy~=nil and not finite(dy))
        or #self.doc.items+#entries>Model.MAX_ITEMS then return false,"invalid duplicate" end
    local before,allocate=snapshot(self),Model.idAllocator(self.doc,"copy")
    local set,primary={}
    local groups,allocateGroup={},groupAllocator(self.doc)
    for _,e in ipairs(entries) do
        local v=clone(e.original);v.id=allocate();set[v.id]=true
        if v.groupId then
            groups[v.groupId]=groups[v.groupId] or allocateGroup()
            v.groupId=groups[v.groupId]
        end
        if e.original.id==self.selectedId then primary=v.id end
        v.generation,v.revision=before.revision+1,before.revision+1
        Geometry.translate(v,dx or 0,dy or 0)
        self.doc.items[#self.doc.items+1]=v
    end
    install(self,primary,set,#entries)
    return completeBatch(self,before,#entries)
end
function Controller:batchDelete()
    local entries,err=targets(self);if not entries then return false,err end
    local before,items,set=snapshot(self),{},self:selectionSet()
    for _,v in ipairs(before.items) do if not set[v.id] then items[#items+1]=v end end
    self.doc.items=items;install(self,nil)
    return completeBatch(self,before,#entries)
end
function Controller:batchReorder(front)
    local entries,err=targets(self);if not entries then return false,err end
    local before,groups,set=snapshot(self),{},self:selectionSet()
    -- Stable partition within each layer's slots. Other layers do not move.
    for _,e in ipairs(entries) do groups[e.original.layerId or "default"]={slots={},first={},last={}} end
    for i,v in ipairs(before.items) do
        local group=groups[v.layerId or "default"]
        if group then
            local part=(set[v.id]==true)==front and group.last or group.first
            part[#part+1]=v;group.slots[#group.slots+1]=i
        end
    end
    local moved=0
    for _,group in pairs(groups) do
        for j,i in ipairs(group.slots) do
            local v=group.first[j] or group.last[j-#group.first]
            if before.items[i]~=v and set[v.id] then
                v=clone(v);v.revision=before.revision+1;moved=moved+1
            end
            self.doc.items[i]=v
        end
    end
    if moved==0 then return true,0 end
    return completeBatch(self,before,moved)
end
function Controller:duplicate(dx,dy)
    if self:selectionCount()>1 then return self:batchDuplicate(dx,dy) end
    local v=self:selected();if not self:canEditItem(v) then return false end
    local copy=clone(v);copy.id=nil;copy.groupId=nil;copy.locked=nil;Geometry.translate(copy,dx or 0,dy or 0)
    return self:create(copy)
end
function Controller:reorder(front)
    if self:selectionCount()>1 then return self:batchReorder(front) end
    local v,index=self:selected();if self.gesture or not self:canEditItem(v) then return false end
    local s=snapshot(self);table.remove(self.doc.items,index)
    local copy=clone(v);copy.revision=self.doc.revision+1
    table.insert(self.doc.items,front and #self.doc.items+1 or 1,copy)
    self.doc.revision=copy.revision;return finishEdit(self,s)
end
function Controller:deleteSelected()
    if self:selectionCount()>1 then return self:batchDelete() end
    local v=self:selected();if not self:canEditItem(v) then return false end
    local ok=change(self,Model.remove,v.id);if ok then install(self,nil) end;return ok
end
local function begin(self,kind,x,y,anchor)
    local entries,err=targets(self);if not entries then return false,err end
    if kind=="vertex" and #entries>1 then return false,"multiple objects" end
    local v,i=self:selected()
    self.gesture={kind=kind,x=x,y=y,before=snapshot(self),itemId=v.id,index=i,anchor=clone(anchor),original=v,entries=entries}
    return true
end
function Controller:beginMove(x,y) return begin(self,"move",x,y) end
function Controller:beginTransform(x,y,anchor) return begin(self,"scale",x,y,anchor or {x=x,y=y}) end
function Controller:beginRotate(x,y) return begin(self,"rotate",x,y) end
function Controller:beginVertex(index)
    local item=self:selected()
    if not item or not item.points or not item.points[index] or item.kind=="freehand" then return false end
    if not begin(self,"vertex") then return false end
    self.gesture.vertex=index;return true
end
function Controller:beginNotePart(part)
    local item=self:selected()
    if not item or not item.leader or self:selectionCount()~=1 or (part~="tip" and part~="body") then return false end
    if not begin(self,"notePart") then return false end
    self.gesture.part=part
    return true
end
local function preview(self,kind,x,y)
    local g=self.gesture
    if not g or kind~=g.kind or self.selectedId~=g.itemId or self.doc.revision~=g.before.revision
        or not finite(x) or not finite(y) then return false end
    local dx,dy
    if kind=="move" then dx,dy=x-g.x,y-g.y;g.changed=dx~=0 or dy~=0
    elseif kind=="vertex" then
        local p=g.original.points[g.vertex];g.changed=p.x~=x or p.y~=y
    elseif kind=="notePart" then
        local p=g.part=="tip" and g.original.leader or g.original
        g.changed=p.x~=x or p.y~=y
    elseif kind=="rotate" then
        g.changed=((g.original.style and g.original.style.rotation) or 0)~=x
    else g.changed=x~=1 or y~=1 end
    for _,e in ipairs(g.entries) do
        -- Allocate one private copy per drag. Every update uses the initial
        -- geometry, never accumulated pointer deltas or a prior font size.
        local src=e.original
        local v=e.preview or clone(src)
        if kind=="rotate" then
            if src.kind=="icon" or src.kind=="text" or src.kind=="note" then
                v.style=v.style or {}
                v.style.rotation=math.max(-360,math.min(360,x))
            end
        elseif kind=="vertex" then
            local p=v.points[g.vertex];p.x,p.y=x,y
        elseif kind=="notePart" then
            local p=g.part=="tip" and v.leader or v
            p.x,p.y=x,y
        elseif src.points then
            local points=v.points
            if kind=="move" then
                for i,p in ipairs(src.points) do
                    local q=points[i];q.x,q.y=p.x+dx,p.y+dy
                end
            else
                local ax,ay=g.anchor.x,g.anchor.y
                for i,p in ipairs(src.points) do
                    local q=points[i];q.x,q.y=ax+(p.x-ax)*x,ay+(p.y-ay)*y
                end
            end
        else
            if src.kind=="rect" then v.x1,v.y1,v.x2,v.y2=src.x1,src.y1,src.x2,src.y2
            elseif src.cx then
                v.cx,v.cy=src.cx,src.cy
                if src.r then v.r=src.r else v.rx,v.ry=src.rx,src.ry end
            else
                v.x,v.y=src.x,src.y
                if src.leader then v.leader.x,v.leader.y=src.leader.x,src.leader.y end
                if kind=="scale" and v.style then
                    local original=src.style or {}
                    v.style.scale=original.scale
                    v.style.fontSize,v.style.titleSize,v.style.wrapWidth=original.fontSize,original.titleSize,original.wrapWidth
                    for i,row in ipairs(original.lineStyles or {}) do v.style.lineStyles[i].fontSize=row.fontSize end
                end
            end
            if kind=="move" then Geometry.translate(v,dx,dy) else Geometry.scale(v,g.anchor,x,y) end
            if kind=="scale" and src.leader and #g.entries==1 then
                -- The corner grip changes type size, never the target building.
                v.leader.x,v.leader.y=src.leader.x,src.leader.y
            end
        end
        self.doc.items[e.index]=v;e.preview=v
        if e.index==g.index then g.previewItem=v end
    end
    return true
end
local function discardPreview(self,g)
    if not g.previewItem then return end
    local originals={}
    for _,e in ipairs(g.entries) do originals[e.preview]=e.original end
    -- External edits may have removed, reordered or replaced any preview.
    for i,item in ipairs(self.doc.items) do
        if originals[item] then self.doc.items[i]=originals[item] end
    end
end
function Controller:moveTo(x,y) return preview(self,"move",x,y) end
function Controller:vertexTo(x,y) return preview(self,"vertex",x,y) end
function Controller:notePartTo(x,y) return preview(self,"notePart",x,y) end
function Controller:transformTo(sx,sy) return preview(self,"scale",sx,sy or sx) end
function Controller:rotateTo(angle) return preview(self,"rotate",angle,0) end
function Controller:commit()
    local g=self.gesture;if not g then return false end
    self.gesture=nil
    if self.doc.revision~=g.before.revision then discardPreview(self,g);return false,"stale gesture" end
    if not g.changed then restore(self,g.before);return false,"unchanged" end
    self.doc.revision=g.before.revision+1
    if g.index then for _,e in ipairs(g.entries) do e.preview.revision=self.doc.revision end end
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
    local valid,err=Model.checkEdit(self.doc)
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
        self.doc.items[#self.doc.items+1]={kind="freehand",layerId=g.layerId,id=id,revision=self.doc.revision+1,generation=self.doc.revision+1,
            points=tx.points,style=clone(g.style or {width=tx.width,color=tx.color,alpha=tx.alpha})}
        install(self,id)
    end
    self.doc.revision=self.doc.revision+1
    local valid,err=finishEdit(self,g.before)
    if not valid then return false,err end
    return true,self:selected(),tx
end
-- Index the current editable layer once per view, in screen pixels. Large
-- strokes use a separate list rather than filling arbitrarily many grid cells.
local function buckets(x1,y1,x2,y2,fn)
    local a,b,c,d=math.floor(x1/128),math.floor(y1/128),math.floor(x2/128),math.floor(y2/128)
    if math.abs(a)>Model.MAX_REVISION or math.abs(b)>Model.MAX_REVISION
        or math.abs(c)>Model.MAX_REVISION or math.abs(d)>Model.MAX_REVISION
        or (c-a+1)*(d-b+1)>256 then return false end
    for x=a,c do for y=b,d do fn(tostring(x)..":"..tostring(y)) end end
    return true
end
-- Offline callers can supply a single projection callback or use world units.
local function eraserUI(opts)
    if opts.ui then return opts.ui end
    local api={}
    function api:worldToUIX(x,y)
        if not opts.project then return x end
        local px,py=opts.project(x,y);self.py=py;return px
    end
    function api:worldToUIY(x,y)
        if not opts.project then return y end
        return self.py
    end
    return {mapAPI=api}
end
local function painted(r)
    local t=r.text
    if not t then return r.ink.a>0 end
    local s=t.style
    if (s.background and s.background.a>0) or (t.border and t.border.a>0) or (s.stroke>0 and s.halo.a>0) then return true end
    for i,line in ipairs(t.lines) do
        local ink=t.inks and t.inks[t.sourceLines[i]] or s.ink
        if ink.a>0 and line:find("%S") then return true end
    end
    return false
end
local function indexRecord(g,v,i,r)
    local pad=g.radius
    local entry={index=i,x1=r.x1-pad,y1=r.y1-pad,x2=r.x2+pad,y2=r.y2+pad}
    if (v.kind=="line" or v.kind=="polyline" or v.kind=="freehand") and not r.wings then
        entry.points=r.world
    else entry.record=r end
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
            if not checked[i] and not g.blocked[g.before.items[i].groupId] and x1<=r.x2 and y1<=r.y2 and x2>=r.x1 and y2>=r.y1 then
                checked[i]=true;g.candidates=g.candidates+1
                local src=g.before.items[i]
                local previous=g.fragments[i]
                if not previous or #previous>0 then
                    local parts
                    if r.record then
                        if Stroke.hitsRecord(r.record,a,b,g.radius) then parts={} end
                    else
                        if not previous then
                            local v=src
                            if r.points~=src.points then v=clone(src);v.points=r.points;v.style.smoothing=0 end
                            previous={v}
                        end
                        local result,tx=Stroke.erase(previous,{a,b},g.radius,{project=g.project,whole=g.whole,worldScale=g.worldScale})
                        if not result or #result>Model.MAX_ITEMS then g.overflow=true;return end
                        if tx.count>0 then parts=g.whole and {} or result end
                    end
                    if parts then
                        local old=g.fragments[i] or {src}
                        g.totalItems=g.totalItems+#parts-#old
                        for _,v in ipairs(old) do g.totalPoints=g.totalPoints-Model.pointCount(v) end
                        for _,v in ipairs(parts) do g.totalPoints=g.totalPoints+#v.points end
                        g.fragments[i]=parts;g.changed=true;g.preview=nil
                    end
                end
            end
        end
    end
    if not buckets(x1,y1,x2,y2,function(k) inspect(g.grid[k]) end) then inspect(g.entries) end
    inspect(g.large)
end
local function buildEraserIndex(g,before,layer,selectedOnly,opts)
    local ui,blocked=eraserUI(opts),{}
    for _,v in ipairs(before.items) do
        if v.groupId and (v.locked or (v.layerId or "default")~=layer or not Geometry.isMapVisible(v,opts.zoom)
            or (selectedOnly and not before.lookup[v.id])) then blocked[v.groupId]=true end
    end
    g.blocked=blocked
    for i,v in ipairs(before.items) do
        if not blocked[v.groupId] and not v.locked and (v.layerId or "default")==layer and Geometry.isMapVisible(v,opts.zoom)
            and (not selectedOnly or before.lookup[v.id]) then
            local r=Renderer.eraseRecord(ui,v,g.worldScale)
            if not r then return false,"projection unavailable" end
            if painted(r) then indexRecord(g,v,i,r)
            elseif v.groupId then blocked[v.groupId]=true end
        end
    end
    return true
end
-- Publish a complete screen index together. Fragments and history stay in
-- world coordinates, keyed by the immutable source order from mouse-down.
local function refreshEraser(g,opts,radius)
    local index={grid={},large={},entries={},radius=radius,worldScale=opts.worldScale}
    local ok,built=pcall(buildEraserIndex,index,g.before,g.layerId,g.selectedOnly,opts)
    if not ok or not built then return false,"projection unavailable" end
    g.grid,g.large,g.entries,g.blocked=index.grid,index.large,index.entries,index.blocked
    g.project,g.radius,g.worldScale=opts.project,radius,opts.worldScale
    if opts.whole~=nil then g.whole=opts.whole==true end
    g.projectionInvalid=nil
    return true
end
function Controller:reprojectEraser(opts)
    local g=self.gesture
    if not g or g.kind~="eraser" then return false,"invalid eraser" end
    g.last=nil;g.projectionInvalid=true
    opts=opts or {}
    local radius=tonumber(opts.radius or g.radius)
    if g.overflow or g.before.revision~=self.doc.revision or g.layerId~=self.activeLayerId
        or (opts.layerId and opts.layerId~=g.layerId) or not self:editable(g.layerId)
        or not radius or not (radius>=0 and radius<=512) then return false,"invalid eraser" end
    return refreshEraser(g,opts,radius)
end
function Controller:beginEraser(x,y,opts)
    opts=opts or {};local radius=tonumber(opts.radius) or 0
    local layer=opts.layerId or self.activeLayerId
    if self.gesture or layer~=self.activeLayerId or not self:editable(layer) or not (radius>=0 and radius<=512) then return false,"invalid eraser" end
    local g={kind="eraser",layerId=layer,whole=false,
        minDistance=math.max(0,opts.minDistance or 1.5),before=snapshot(self),candidates=0,
        selectedOnly=opts.selectedOnly==true,fragments={},count=0}
    g.totalItems,g.totalPoints=#self.doc.items,g.before.cost
    local ok,err=refreshEraser(g,opts,radius)
    if not ok then return false,err end
    self.gesture=g
    if not self:addEraserPoint(x,y,true) then self.gesture=nil;return false,"invalid eraser" end
    return true
end
function Controller:breakEraser()
    local g=self.gesture;if g and g.kind=="eraser" then g.last=nil end
end
function Controller:addEraserPoint(x,y,force,whole)
    local g=self.gesture;if not g or g.kind~="eraser" or g.overflow or g.projectionInvalid then return false end
    if type(x)~="number" or type(y)~="number" or not (math.abs(x)<math.huge and math.abs(y)<math.huge) then
        g.overflow=true;return false
    end
    if whole~=nil and whole~=g.whole then g.whole=whole;force=true end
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
    if g.projectionInvalid then return false,"projection unavailable" end
    if x and y then self:addEraserPoint(x,y,true) end
    if g.overflow or g.before.revision~=self.doc.revision or not self:editable(g.layerId) then
        self:cancel();return false,"invalid gesture"
    end
    if not g.changed then self.gesture=nil;return false,"eraser missed" end
    local allocate,items=Model.idAllocator(self.doc,"freehand"),{}
    -- Rebuild from the pre-gesture identity of each source. A split and a
    -- deletion can cancel out numerically while still changing membership.
    local selected,count,last={},0,nil
    local function append(piece,source)
        items[#items+1]=piece
        if g.before.lookup[source.id] then
            selected[piece.id]=true;count=count+1;last=piece
        end
    end
    for i,v in ipairs(self.doc.items) do
        local parts=g.fragments[i]
        if parts then
            for j,p in ipairs(parts) do
                if j>1 then p.id=allocate();p.generation=self.doc.revision+1 end
                p.revision=self.doc.revision+1;append(p,v)
            end
        else append(v,v) end
    end
    self.doc.items=items
    local primary=g.before.selected
    if not selected[primary] and last then
        primary=last.id;self.activeLayerId=last.layerId or "default"
    end
    install(self,count>0 and primary or nil,selected,count)
    return self:commit()
end
return Controller
