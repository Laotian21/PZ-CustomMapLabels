-- The map owns the input surface. No native symbols are created or modified.
local Store=require("CML_CanvasStore")
local Controller=require("CML_CanvasController")
local Import=require("CML_CanvasImport")
local Renderer=require("CML_CanvasRenderer")
local Gestures=require("CML_CanvasGestures")
local Geo=require("CML_CanvasGeometry")
local Regions=require("CML_CanvasRegions")
local Toolbar=require("CML_CanvasToolbar")
local Props=require("CML_CanvasProperties")
local ShareUI=require("CML_CanvasShareUI")
local Pan=require("CML_MapPan")
local Visibility=require("CML_MapVisibility")
local Runtime={}
local State={};State.__index=State
local maps=setmetatable({},{__mode="k"})
local recovery={}
local unavailable="UI_CML_Canvas_Unavailable"
local errors={ ["unfinished"]="Unfinished",["layer unavailable"]="Layer",["point budget"]="Limit",["stale gesture"]="Cancelled",
    ["projection changed"]="Cancelled",["projection unavailable"]="Cancelled" }
local function modal(u)
    return Props.isOpen(u) or ShareUI.isOpen(u) or (u._cmlCanvasToolbar and u._cmlCanvasToolbar.popup~=nil) or false
end
function Runtime.isEditing(u) return u~=nil and (u._cmlCanvasToolbar~=nil or modal(u)) end
local function paused(u)
    return Visibility.paused(u) or Visibility.hidden(u._cmlCanvasToolbar) or Visibility.hidden(u)
end
local function capture(s,on)
    if s.captured==on then return end
    if not on and not s.captured then return end
    s.captured=on
    if s.ui.setCapture then s.ui:setCapture(on) end
end
local function cancel(s)
    capture(s,false);s.middlePan=nil
    return Gestures.cancel(s)
end
local function axis(a,b,x,w,t0,t1)
    if b==a then if a>=x and a<=x+w then return t0,t1 end;return nil end
    local l,h=(x-a)/(b-a),(x+w-a)/(b-a)
    return math.max(t0,math.min(l,h)),math.min(t1,math.max(l,h))
end
local function crosses(w,x,y,a,b)
    if not w or not w.x or not w.y or not w.width or not w.height or w.width<=0 or w.height<=0 or Visibility.hidden(w) then return false end
    local l,h=axis(x,a,w.x,w.width,0,1)
    if not l or l>h then return false end
    l,h=axis(y,b,w.y,w.height,l,h)
    return l and l<=h
end
local panels={"_cmlCanvasToolbar","buttonPanel","symbolsUI","keyUI","_cmlPacksBtn"}
function State:segmentBlocked(x,y,a,b)
    for _,key in ipairs(panels) do if crosses(self.ui[key],x,y,a,b) then return true end end
    return false
end
local function blocked(s,x,y)
    return type(x)~="number" or type(y)~="number" or s:segmentBlocked(x,y,x,y)
end
function State:changed()
    self.dirty,self.statusKey=true,nil
    Renderer.invalidate(self.ui)
end
function State:fail(reason)
    self.statusKey="UI_CML_Canvas_"..(errors[reason] or "Invalid")
    return false,self.statusKey
end
function State:save()
    local ok=not self.controller.gesture and Store.isCurrent(self.session) and (not self.dirty or Store.saveCurrent(self.session))
    self.statusKey=ok and "UI_CML_Canvas_Saved" or "UI_CML_Canvas_SaveFailed"
    if ok then self.dirty=false;recovery[self.session.route.key]=nil end
    return ok,self.statusKey
end
function State:previewShare(decoded,mode,region) return Import.preview(self.controller,decoded,mode,region) end
function State:importShare(decoded,mode,region)
    local n=self.session.generation
    local ok,report=Import.apply(self.controller,decoded,mode,region)
    if ok and n~=self.session.generation then
        self.dirty=false;recovery[self.session.route.key]=nil;Renderer.invalidate(self.ui)
        self.statusKey="UI_CML_Canvas_Saved"
    end
    return ok,report
end
function State:openText(draft)
    self.middlePan=nil
    local ok,err=Props.open(self.ui,self.controller,function(changed)
        self.modal=false
        if changed then self:changed() end
    end,draft)
    self.modal=ok
    if not ok then self.statusKey=err end
    return ok,err
end
function State:editSelectedText() return self:openText() end
function State:beforeLayers()
    if Gestures.pending(self) then return self:fail("unfinished") end
    cancel(self);return true
end
local tools={select=true,text=true,note=true,line=true,arrow=true,polyline=true,polygon=true,rect=true,
    square=true,circle=true,ellipse=true,triangle=true,regular=true,freehand=true,eraser=true}
function State:action(key,arg)
    local c,u=self.controller,self.ui
    if key=="changed" then self:changed();return true end
    if u._cmlCanvasRuntime~=self or modal(u) or Gestures.active(self) or paused(u) then return false end
    if key=="finish" then return Gestures.finish(self) end
    if key=="back" then return Gestures.back(self) end
    if self.pen then return self:fail("unfinished") end
    if key=="close" then return Runtime.close(u) end
    cancel(self);self.statusKey=nil
    if tools[key] then self.tool=key
    elseif key=="properties" then return self:openText()
    elseif key=="save" then return self:save()
    elseif key=="undo" or key=="redo" then
        local ok
        if key=="undo" then ok=c:undoOnce() else ok=c:redoOnce() end
        if ok then self:changed() end
        return ok
    elseif key=="share" or key=="import" then return Runtime.openShare(u,{import=key=="import"})
    elseif key=="region" then
        local region=Regions.fromItem(c:selected())
        if not region then self.statusKey="UI_CML_Canvas_Frame";return false,self.statusKey end
        if not Runtime.close(u) then return false,self.statusKey end
        local selection=require("CML_SelectionTool")
        local ok,err=selection.startWithRegion(u,region)
        if not ok then Runtime.open(u);self.statusKey=err end
        return ok,err
    elseif key=="whole" then self.whole=not self.whole
    elseif key=="selectedOnly" then self.selectedOnly=not self.selectedOnly
    elseif key=="radius" then self.radius=math.max(1,math.min(128,self.radius+arg))
    elseif key=="sides" then self.sides=math.max(3,math.min(128,self.sides+arg))
    elseif key=="locate" then
        for _,v in ipairs(c.doc.items) do
            if v.id==arg and c:layerVisible(v.layerId) then
                local x,y,a,b=Geo.bounds(v)
                if x and u.mapAPI.centerOn then u.mapAPI:centerOn((x+a)/2,(y+b)/2) end
                c.activeLayerId=v.layerId or "default";c.selectedId=v.id;self.tool="select";return true
            end
        end
        return false
    else return false end
    return true
end
local function detach(u)
    local s=u._cmlCanvasRuntime
    if s then
        cancel(s)
        if s.dirty then recovery[s.session.route.key]=s end
        s.ui=nil
    end
    u._cmlCanvasRuntime,u._cmlCanvasReadFailed=nil,nil
    Renderer.invalidate(u);maps[u]=nil
end
local function ensure(u,retry)
    if not u or not u.mapAPI then return nil,unavailable end
    local s=u._cmlCanvasRuntime
    if s then
        if not retry or Store.isCurrent(s.session) then return s end
        Runtime.close(u,true)
    end
    if u._cmlCanvasReadFailed and not retry then return nil,unavailable end
    maps[u]=true
    for key,draft in pairs(recovery) do
        if Store.isCurrent(draft.session) then
            recovery[key]=nil;draft.ui=u;u._cmlCanvasRuntime=draft;u._cmlCanvasReadFailed=nil;return draft
        end
    end
    local session=Store.openCurrent()
    local c=session and Controller.new(session.doc)
    if not c or not Import.bind(c) then u._cmlCanvasReadFailed=true;return nil,unavailable end
    s=setmetatable({ui=u,session=session,controller=c,tool="select",radius=8,sides=6,whole=false,selectedOnly=false,dirty=false},State)
    u._cmlCanvasReadFailed=nil;u._cmlCanvasRuntime=s
    return s
end
function Runtime.open(u)
    if not u or paused(u) or modal(u) then return false,unavailable end
    local s,err=ensure(u,true);if not s then return false,err end
    if not u._cmlCanvasToolbar then Toolbar.open(u,s) end
    return true
end
function Runtime.openShare(u,opts)
    if not u or paused(u) or modal(u) then return false,unavailable end
    local s,err=ensure(u,true);if not s then return false,err end
    if Gestures.pending(s) then return false,unavailable end
    cancel(s)
    local frozen={};for k,v in pairs(opts or {}) do frozen[k]=v end
    local onClose=frozen.onClose
    frozen.onClose=function() s.modal=false;if onClose then onClose() end end
    local ok,w=ShareUI.open(u,s,frozen);s.modal=ok
    if not ok then s.statusKey=w end
    return ok,w
end
function Runtime.copySelection(u,region)
    local draft=Regions.toItem(region)
    if not draft then return false,"UI_CML_Canvas_Frame" end
    if Runtime.isEditing(u) then return false,unavailable end
    local ok,err=Runtime.open(u);if not ok then return false,err end
    local s=u._cmlCanvasRuntime
    if not s.controller:create(draft) then Toolbar.close(u);return false,"UI_CML_Canvas_Layer" end
    s:changed();s.tool="select";return true
end
function Runtime.close(u,force)
    if not u then return false end
    local s=u._cmlCanvasRuntime
    ShareUI.close(u);Props.close(u)
    if not s then Toolbar.close(u);u._cmlCanvasReadFailed=nil;return true end
    cancel(s)
    local ok=not s.dirty or s:save()
    if not ok and not force then return false,s.statusKey end
    Toolbar.close(u);s.modal=false;s.middleHeld=false
    if force then detach(u) end
    return ok,s.statusKey
end
function Runtime.reset()
    local pending={};for u in pairs(maps) do pending[#pending+1]=u end
    for _,u in ipairs(pending) do Runtime.close(u,true) end
end
local function input(u)
    if not Runtime.isEditing(u) then return nil end
    local s=u._cmlCanvasRuntime
    if not s then return nil end
    if paused(u) then cancel(s);return nil end
    return s
end
function Runtime.down(u,x,y,outside)
    local s=input(u);if not s then return false end
    if modal(u) or s.middlePan or (isMouseButtonDown and isMouseButtonDown(2)) then return true end
    if not Store.isCurrent(s.session) then Runtime.close(u,true);return true end
    if Gestures.down(s,x,y,outside or blocked(s,x,y)) then capture(s,true) end
    return true
end
function Runtime.move(u,x,y,outside)
    local s=input(u);if not s then return false end
    if not modal(u) and not s.middlePan then Gestures.move(s,x,y,outside or blocked(s,x,y)) end
    if not Gestures.active(s) then capture(s,false) end
    return true
end
function Runtime.up(u,x,y,outside)
    local s=input(u);if not s then return false end
    capture(s,false)
    if not modal(u) then Gestures.up(s,x,y,outside or blocked(s,x,y)) end
    return true
end
function Runtime.wheel(u)
    local s=input(u)
    return s~=nil and (modal(u) or Gestures.pending(s) or s.middlePan~=nil or
        (u.getMouseX and u.getMouseY and blocked(s,u:getMouseX(),u:getMouseY())) or false)
end
function Runtime.right(u) return input(u)~=nil end
function Runtime.consumesKey(u,key) return input(u)~=nil end
function Runtime.key(u,key,release)
    local s=input(u);if not s then return false end
    if ShareUI.key(u,key,release) or Props.key(u,key,release) or Toolbar.key(u,key,release) then return true end
    if not release and key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then
        if not cancel(s) then Runtime.close(u) end
    end
    return true
end
function Runtime.render(u)
    local s=ensure(u,false);if not s then return false end
    if not u._cmlCanvasToolbar then
        if #s.controller.doc.items>0 then Renderer.draw(u,s.controller.doc,{}) end
        return true
    end
    if paused(u) then cancel(s);return false end
    if Gestures.active(s) and isMouseButtonDown and not isMouseButtonDown(0) then cancel(s) end
    Pan.update(u,s,modal(u) or Gestures.pending(s),blocked)
    Gestures.draw(s)
    if not Gestures.active(s) then capture(s,false) end
    return true
end
return Runtime
