-- Coordinates at the input boundary and all handle hit radii are map-local pixels.
local R=require("CML_CanvasRenderer")
local M=require("CML_CanvasModel")
local Geo=require("CML_CanvasGeometry")
local Shapes=require("CML_CanvasShapes")
local Layout=require("CML_TextLayout")
local Scale=require("CML_CanvasScale")
local Arrange=require("CML_CanvasArrange")
local Assist=require("CML_CanvasAssist")
local Annotations=require("CML_CanvasAnnotations")
local Styles=require("CML_CanvasStyles")
local IconCatalog=require("CML_IconCatalog")
local Theme=require("CML_Theme")
local Assets=require("CML_ThemeAssets")
local Pan=require("CML_MapPan")
local G={}
local closed={rect=true,square=true,circle=true,ellipse=true,triangle=true,regular=true,polygon=true}
-- Snapshot committed defaults at the start of creation. Controller:create also
-- handles duplicates, so applying defaults there would recolor old objects.
function G.creationStyle(tool,style,referenceScale)
    local out=M.clone(style)
    local text=tool=="text" or tool=="note" or tool=="callout" or tool=="guideList"
        or tool=="bracketNote" or tool=="verticalShop" or tool=="number"
    if (text or tool=="icon") and out.matchPerspective==nil then out.matchPerspective=true end
    if referenceScale then
        out=out or {}
        out.referenceScale=referenceScale
        if text and not out.fontSize then
            out.fontSize=math.max(4,math.min(256,Layout.getFontHeight(UIFont and UIFont.Small)))
        end
    end
    local palette=Theme.getCanvasPalette and Theme.getCanvasPalette()
    if not palette then return out end
    out=out or {}
    -- Text stroke is a numeric outline width. For paths it is an RGB color.
    local primary=(tool=="note" and palette.noteInk) or (not text and palette.stroke) or palette.ink
    if primary and not (out.color or out.r or out.g or out.b or (text and out.ink) or (not text and out.stroke)) then
        local ink=M.clone(primary)
        ink.a=out.a or out.alpha or ink.a
        if text then out.ink=ink else out.color=ink end
    end
    if closed[tool] and palette.fill and not out.fill then
        out.fill=M.clone(palette.fill)
        out.fill.a=out.fillAlpha or out.fill.a
    elseif tool=="note" and not out.background then
        out.background=M.clone(palette.background or palette.fill)
    end
    return out
end
local function pt(x,y) return {x=x,y=y} end
local function finite(x) return type(x)=="number" and math.abs(x)<math.huge end
local function timestamp()
    if not getTimestampMs then return nil end
    local ok,t=pcall(getTimestampMs)
    if ok and finite(t) then return t end
end
local function sameCamera(a,b)
    if not a or not b then return false end
    for i,v in ipairs(a) do if v~=b[i] then return false end end
    return true
end
local function inside(s,x,y,blocked)
    local u,b=s.ui,s.editBounds
    return not blocked and finite(x) and finite(y) and x>=0 and y>=0 and x<u.width and y<u.height
        and (not b or (x>=b.x and y>=b.y and x<b.x+b.w and y<b.y+b.h))
end
local function inverse(a,x,y) return a:uiToWorldX(x,y),a:uiToWorldY(x,y) end
local function world(s,x,y)
    local ok,a,b=pcall(inverse,s.ui.mapAPI,x,y)
    if ok and finite(a) and finite(b) and math.abs(a)<=10000000 and math.abs(b)<=10000000 then return pt(a,b) end
end
local function shifted()
    return isShiftKeyDown and isShiftKeyDown() or false
end
local function snapCreation(s,p,k,start)
    if k=="freehand" or k=="eraser" or k=="marquee" or k=="select" then return p end
    local ps=s.pen and s.pen.points
    if ps and (k=="polyline" or k=="polygon") then start=ps[#ps] end
    return Assist.point(s,p,start,k,start and "draw" or "start")
end
-- Keep the resolved endpoint shared between preview and release. Re-evaluate
-- on modifier changes even when the mouse itself has not moved.
local function endpoint(s,d,p)
    d.raw,d.shift=p,shifted()
    d.b=snapCreation(s,p,d.tool,d.a)
    d.closing=s.assist and s.assist.closing
end
local function camera(u)
    local a=u.mapAPI
    local x,y=R.project(u,0,0)
    local p,q=R.project(u,16384,0)
    local r,t=R.project(u,0,16384)
    local z=a.getZoomF and a:getZoomF() or 0
    if x and p and r and finite(z) and (p-x)*(t-y)~=(q-y)*(r-x) then
        return {z,x,y,p,q,r,t,u.width,u.height,Scale.current(u) or false}
    end
end
local function frame(s)
    local ok,f=pcall(camera,s.ui)
    if ok then return f end
end
function G.active(s) return s.drag~=nil end
function G.pending(s) return s.drag~=nil or s.pen~=nil or s.deferred~=nil end
-- Interrupt only the live input. Earlier clicks are already in world space.
function G.interrupt(s)
    local had=G.pending(s)
    if s.drag and s.controller.gesture then s.controller:cancel();R.invalidate(s.ui) end
    s.drag,s.cursor,s.vertex,s.textClick,s.deferred=nil,nil,nil,nil,nil
    Assist.clear(s)
    if s.pen then s.pen.paused=true;s.pen.lastClick=nil end
    return had
end
function G.cancel(s)
    local had=G.interrupt(s)
    s.pen=nil
    return had
end
local function abort(s,reason)
    if reason=="projection changed" or reason=="projection unavailable" or reason=="dense overview" then
        G.interrupt(s)
    else G.cancel(s) end
    s:fail(reason);return false
end
local function allowEdit(s)
    if R.isOverview and R.isOverview(s.ui,s.controller.doc) then return abort(s,"dense overview") end
    return true
end
-- Navigation moves the camera, never the object under a stationary pointer.
-- Keep the original controller transaction and discard only screen-space state.
local function detach(s,d)
    if not d.detached then
        if d.tool=="freehand" then s.controller:breakFreehand();d.last=nil end
        if d.tool=="eraser" then s.controller:breakEraser();d.reindex=true end
    end
    d.detached=true
    d.priorClick,d.pick,d.lastClick,d.closing=nil,nil,nil,nil
    d.editTarget,d.repeatEdit=nil,nil
    s.textClick,s.pick,s.vertex=nil,nil,nil
    if s.pen then s.pen.lastClick=nil;s.pen.hoverCursor=nil end
    Assist.clear(s)
end
local function suspend(s,d)
    detach(s,d)
    d.suspended=true
    if s.pen then s.pen.paused=true end
    return false
end
function G.navigate(s,x,y)
    local d=s.drag
    if not d or not finite(x) or not finite(y) then return end
    d.previous=pt(x,y)
    if not d.moved then d.x,d.y=x,y end
    s.cursor=d.previous
    suspend(s,d)
end
local function rebase(s,d,f)
    detach(s,d)
    if s.drag then
        local p=d.previous
        local at=world(s,p.x,p.y)
        if not at then return suspend(s,d) end
        if d.tool=="select" then
            d.base,d.priorX,d.priorY=at,d.dx or 0,d.dy or 0
            if d.handle and d.handle.fontSize then
                d.fontOrigin=d.fontSize or d.handle.fontSize
                d.fontX,d.fontY=p.x,p.y
                if not (d.gesture.original.style or {}).fixedSize and f[10] and d.frame[10] then
                    local ratio=f[10]/d.frame[10]
                    d.handle.w,d.handle.h=d.handle.w*ratio,d.handle.h*ratio
                end
            elseif d.handle and (d.handle.iconScale or d.handle.rotate) then
                local orig=d.gesture and d.gesture.original
                if orig and orig.x and orig.y then
                    local nx,ny=R.project(s.ui,orig.x,orig.y)
                    if nx and ny then
                        d.handle.cx,d.handle.cy=nx,ny
                        if d.handle.iconScale and not (orig.style or {}).fixedSize and f[10] and d.frame[10] then
                            d.handle.r0=math.max(8,d.handle.r0*(f[10]/d.frame[10]))
                        end
                    end
                end
            end
        elseif d.tool=="marquee" then
            local x,y=R.project(s.ui,d.a.x,d.a.y)
            if not x then return suspend(s,d) end
            d.boxX,d.boxY=x,y
        end
    end
    d.frame,d.suspended=f,nil
    if s.pen then s.pen.frame=f end
    return true
end
function G.validate(s,keepPen)
    local d,c=s.drag or s.pen,s.controller
    if not d then return true end
    local f=frame(s)
    if d.doc~=c.doc or d.revision~=c.doc.revision or d.tool~=s.tool or d.layer~=c.activeLayerId
        or (not d.empty and not c:editable(d.layer)) or d.gesture~=c.gesture or d.selected~=c.selectedId or d.lookup~=c:selectionSet() then
        if not s.drag and (keepPen or d.keepDraft) then
            d.keepDraft=true
            G.interrupt(s)
            return s:fail("stale gesture")
        end
        return abort(s,"stale gesture")
    end
    if not f then return suspend(s,d) end
    if d.leftPan then d.frame,d.suspended=f,nil;return true end
    if d.suspended or not sameCamera(f,d.frame) then return rebase(s,d,f) end
    return true
end
local function result(s,ok,err)
    if ok then R.invalidate(s.ui);s:changed()
    elseif err~="unchanged" and err~="eraser missed" then s:fail(err or "invalid gesture") end
    return ok
end
local function shape(d,b)
    local a,k=d.a,d.tool
    local dx,dy=b.x-a.x,b.y-a.y
    local r=math.sqrt(dx*dx+dy*dy)
    if r==0 then return nil end
    local v
    if k=="line" or k=="arrow" then v={kind=k,points={a,b}}
    elseif k=="rect" or k=="square" then
        if k=="square" then
            local l=math.max(math.abs(dx),math.abs(dy))
            b=pt(a.x+(dx<0 and -l or l),a.y+(dy<0 and -l or l))
        end
        if a.x==b.x or a.y==b.y then return nil end
        v={kind="rect",x1=math.min(a.x,b.x),y1=math.min(a.y,b.y),x2=math.max(a.x,b.x),y2=math.max(a.y,b.y)}
    elseif k=="circle" then v={kind=k,cx=a.x,cy=a.y,r=r}
    elseif k=="ellipse" and dx~=0 and dy~=0 then v={kind=k,cx=a.x,cy=a.y,rx=math.abs(dx),ry=math.abs(dy)}
    elseif k=="triangle" or k=="regular" then
        local ring=Shapes.regular(a.x,a.y,r,k=="triangle" and 3 or d.sides)
        if ring then v={kind="polygon",points=ring.points} end
    end
    if v then v.layerId=d.layer;v.style=d.style end
    return v
end
local function handles(s)
    local c,u=s.controller,s.ui
    local v=c:selected();local out={}
    if s.multi or c:selectionCount()>1 or not v or v.locked or not c:editable(v.layerId) then return out end
    local style=v.style or {};local z=u.mapAPI.getZoomF and u.mapAPI:getZoomF() or 0
    if not Geo.isMapVisible(v,z) then return out end
    local function add(p,anchor,index,insert,part)
        local x,y=R.project(u,p.x,p.y)
        if x and inside(s,x,y) then out[#out+1]={x=x,y=y,p=p,anchor=anchor,index=index,insert=insert,part=part} end
    end
    if v.kind=="text" or v.kind=="note" then
        -- Use the painted bounds, including soft wrapping, note padding and halo.
        local cache=u._cmlCanvasCache
        local r=cache and cache.doc==c.doc and cache.revision==c.doc.revision and cache.objects[v]
        if v.leader then
            add(v.leader,nil,nil,nil,"tip")
            add(pt(v.x,v.y),nil,nil,nil,"body")
        end
        if r and r.projected and r.text then
            local box=r.textBox or r
            local x,y=(r.gripRight or box.x2)+3+(cache.shiftX or 0),box.y2+3+(cache.shiftY or 0)
            if inside(s,x,y) then
                local t=r.text
                out[#out+1]={x=x,y=y,anchor=pt(v.x,v.y),w=t.bounds.right-t.bounds.left,h=t.bounds.bottom-t.bounds.top,
                    fontSize=style.fontSize or t.style.fontSize or Layout.getFontHeight(t.style.font)}
            end
        end
    elseif v.kind=="icon" then
        local cache=u._cmlCanvasCache
        local r=cache and cache.doc==c.doc and cache.revision==c.doc.revision and cache.objects[v]
        local sx,sy=(cache and cache.shiftX or 0),(cache and cache.shiftY or 0)
        if not (r and r.projected) then
            r=R.eraseRecord(u,v,Scale.current(u))
            sx,sy=0,0
        end
        if r and r.shape and #r.shape==4 then
            local q=r.shape
            local cx=(q[1].x+q[2].x+q[3].x+q[4].x)*.25+sx
            local cy=(q[1].y+q[2].y+q[3].y+q[4].y)*.25+sy
            local baseScale=style.scale or 1
            for i=1,4 do
                local hx,hy=q[i].x+sx,q[i].y+sy
                if inside(s,hx,hy) then
                    local r0=math.max(8,math.sqrt((hx-cx)^2+(hy-cy)^2))
                    out[#out+1]={x=hx,y=hy,anchor=pt(v.x,v.y),cx=cx,cy=cy,r0=r0,iconScale=baseScale}
                end
            end
            local mx,my=(q[1].x+q[2].x)*.5+sx,(q[1].y+q[2].y)*.5+sy
            local vx,vy=mx-cx,my-cy
            local vlen=math.sqrt(vx*vx+vy*vy)
            local ux,uy=vlen>1e-4 and vx/vlen or 0,vlen>1e-4 and vy/vlen or -1
            local padPx=((style.background or style.backgroundBorder) and (tonumber(style.padding) or 0) or 0)*(r.ratio or 1)
            local stemX,stemY=mx+ux*padPx,my+uy*padPx
            local rx,ry=stemX+ux*18,stemY+uy*18
            if inside(s,rx,ry) then
                out[#out+1]={x=rx,y=ry,cx=cx,cy=cy,mx=stemX,my=stemY,rotate=true,
                    startRotation=style.rotation or 0,startAngle=math.atan2(ry-cy,rx-cx)}
            end
        end
    elseif v.points and v.kind~="freehand" then
        for i,p in ipairs(v.points) do add(p,nil,i) end
        if v.kind=="polyline" or v.kind=="polygon" then
            for i,p in ipairs(v.points) do
                local b=v.points[i+1] or (v.kind=="polygon" and v.points[1])
                if b then add(pt((p.x+b.x)*.5,(p.y+b.y)*.5),nil,i,true) end
            end
        end
    elseif v.cx then
        local a=pt(v.cx,v.cy)
        add(pt(v.cx+(v.r or v.rx),v.cy),a);add(pt(v.cx,v.cy+(v.r or v.ry)),a)
    elseif v.kind=="rect" or v.kind=="freehand" then
        local x,y,p,q=v.x1,v.y1,v.x2,v.y2
        if v.points then x,y,p,q=Geo.bounds({points=v.points}) end
        if x~=p or y~=q then
            add(pt(x,y),pt(p,q));add(pt(p,q),pt(x,y));add(pt(x,q),pt(p,y));add(pt(p,y),pt(x,q))
        end
    end
    return out
end
-- Only enumerate the stack when the front hit belongs to an unavailable
-- group. A locked or hidden member may be far away from the pointer.
local function blockedGroups(c,z)
    local blocked,allowed={},{}
    for _,l in ipairs(c.doc.layers) do allowed[l.id]=not l.locked and l.visible~=false end
    for _,v in ipairs(c.doc.items) do
        if v.groupId and (v.locked or not allowed[v.layerId or "default"] or not Geo.isMapVisible(v,z)) then
            blocked[v.groupId]=true
        end
    end
    return blocked
end
local function canDragSelection(c,z)
    local selected=c:selectionSet()
    for _,item in ipairs(c.doc.items) do
        if selected[item.id] and not Geo.isMapVisible(item,z) then return false end
    end
    return true
end
local function selectDown(s,d,x,y)
    local c=s.controller;local best=37
    -- Refresh projected text bounds even if input arrives before the next draw.
    local v,grip=R.hitTest(s.ui,c.doc,x,y,4,nil,c:selectionSet(),c:selectionCount())
    s.pick=nil
    if v and v.groupId and not c:isSelected(v.id) then
        local skip=blockedGroups(c,d.frame[1])
        if skip[v.groupId] then
            local stack={}
            R.hitTest(s.ui,c.doc,x,y,4,stack)
            for _,item in ipairs(stack) do
                if not skip[item.groupId] then v=item;break end
            end
        end
    end
    if v then d.pick={doc=c.doc,revision=c.doc.revision,frame=d.frame,x=x,y=y,id=v.id} end
    if d.additive then
        -- Toggle on release only, so a lost or interrupted click is harmless.
        d.toggleId,d.empty=v and v.id or nil,true
        return true
    end
    for _,h in ipairs(handles(s)) do
        local dist=Geo.distance2(x,y,h.x,h.y)
        local limit=h.rotate and 169 or 37
        if dist<limit and (not d.handle or dist<best) then d.handle=h;best=dist end
    end
    local h=d.handle
    if h then
        if h.insert then return true end
        if h.rotate then return c:beginRotate(d.a.x,d.a.y) end
        if h.part then return c:beginNotePart(h.part) end
        if h.index then return c:beginVertex(h.index) end
        return c:beginTransform(d.a.x,d.a.y,h.anchor)
    end
    -- A box is only a move target. It never seeds cycling or double-click.
    v=v or grip
    if not v then
        d.empty=true
        d.clearOnClick=not d.additive
        d.canLeftPan=not d.additive
        return true
    end
    if not c:isSelected(v.id) then
        local ok,err=c:selectObjects({v.id},v.id,d.frame[1])
        if not ok then return false,err end
    elseif not canDragSelection(c,d.frame[1]) then
        return false,"hidden selection"
    elseif v.groupId then
        -- Listing a member can isolate it for property edits. A map body
        -- drag must still move complete groups, never just that one member.
        local ok,err=c:selectObjects(c:selectionIds(),v.id,d.frame[1])
        if not ok then return false,err end
    end
    c.activeLayerId=v.layerId or "default"
    local p=v.points and v.points[1]
    d.origin=pt(v.x or v.cx or v.x1 or p.x,v.y or v.cy or v.y1 or p.y)
    d.copy=isAltKeyDown and isAltKeyDown() or false
    return c:beginMove(d.a.x,d.a.y)
end
local function updateSelection(s,d,p)
    local c,h=s.controller,d.handle
    if d.empty then return true end
    local base=d.base or d.a
    local dx,dy=p.x-base.x+(d.priorX or 0),p.y-base.y+(d.priorY or 0)
    local anchor=h and h.p or d.origin
    if anchor and (s.snap or s.smartSnap or s.guides or s.measure) then
        local target=Assist.point(s,pt(anchor.x+dx,anchor.y+dy),anchor,"select",h and "vertex" or "move")
        dx,dy=target.x-anchor.x,target.y-anchor.y
    end
    d.dx,d.dy=dx,dy
    if h and h.insert then d.newPoint=pt(h.p.x+dx,h.p.y+dy);return true end
    R.invalidate(s.ui)
    if not h then
        if d.copy then d.copyDx,d.copyDy=dx,dy end
        return c:moveTo(d.a.x+dx,d.a.y+dy)
    end
    if h.part then return c:notePartTo(h.p.x+dx,h.p.y+dy) end
    if h.index then return c:vertexTo(h.p.x+dx,h.p.y+dy) end
    if h.rotate then
        local angle=math.atan2(s.cursor.y-h.cy,s.cursor.x-h.cx)
        local deg=h.startRotation-(angle-h.startAngle)*180/math.pi
        while deg>180 do deg=deg-360 end
        while deg<=-180 do deg=deg+360 end
        if shifted() then deg=math.floor(deg/15+.5)*15 else deg=math.floor(deg+.5) end
        d.rotateDeg=deg
        return c:rotateTo(deg)
    end
    if h.iconScale then
        local dist=math.sqrt((s.cursor.x-h.cx)^2+(s.cursor.y-h.cy)^2)
        local target=math.max(.05,math.min(16,h.iconScale*dist/math.max(8,h.r0)))
        if shifted() then target=math.max(.05,math.min(16,math.floor(target*4+.5)/4)) end
        local ok=c:transformTo(target/h.iconScale)
        if ok and c.gesture and c.gesture.previewItem and c.gesture.previewItem.style then
            c.gesture.previewItem.style.scale=target
        end
        return ok
    end
    if h.fontSize then
        -- Text stays screen-aligned even on an isometric map. Project the
        -- pointer delta onto the initial diagonal, independent of reflow.
        local delta=(s.cursor.x-(d.fontX or d.x))*h.w+(s.cursor.y-(d.fontY or d.y))*h.h
        local size=math.max(4,math.min(256,(d.fontOrigin or h.fontSize)+h.fontSize*delta/math.max(1e-12,h.w*h.w+h.h*h.h)))
        d.fontSize=size
        local ok=c:transformTo(size/h.fontSize)
        if ok then
            -- Preserve exact limits and the native font height used by unsized text.
            c.gesture.previewItem.style.fontSize=size
        end
        return ok
    end
    local x,y=h.p.x-h.anchor.x,h.p.y-h.anchor.y
    if c.gesture.original.kind=="circle" then
        return c:transformTo(math.sqrt(((x+dx)^2+(y+dy)^2)/(x*x+y*y)))
    end
    return c:transformTo(x~=0 and 1+dx/x or 1,y~=0 and 1+dy/y or 1)
end
function G.eraserWhole(s)
    return s.standardOnly==true or s.whole==true or (isShiftKeyDown and isShiftKeyDown()) or false
end
local function eraserOptions(s,d)
    return {ui=s.ui,radius=s.radius or 8,whole=G.eraserWhole(s),selectedOnly=s.selectedOnly,
        layerId=s.controller.activeLayerId,zoom=d.frame[1],worldScale=d.frame[10],
        project=function(wx,wy) return R.project(s.ui,wx,wy) end}
end
-- Only idle, editable single bodies can defer creation. Handles, groups,
-- active paths and the eraser keep their own press semantics.
local function editableHit(s,x,y,z)
    local c=s.controller
    local v=R.hitTest(s.ui,c.doc,x,y,4)
    if v and not v.groupId and c:canEditItem(v) and Geo.isMapVisible(v,z) then return v end
end
local function inspect(s,v,z)
    local c=s.controller
    if not v or not s.editSelectedText or c.gesture or not c:canEditItem(v)
        or not c:selectObjects({v.id},v.id,z) or c:selectionCount()~=1 or c:selected()~=v then return false end
    s.vertex,s.pick,s.textClick,s.cursor=nil,nil,nil,nil
    Assist.clear(s)
    s:editSelectedText()
    return true
end
local function clickCurrent(s,d)
    local c=s.controller
    return d.doc==c.doc and d.revision==c.doc.revision and d.tool==s.tool and d.layer==c.activeLayerId
        and not c.gesture and d.lookup==c:selectionSet() and c:editable(d.layer)
        and c:canEditItem(d.editTarget) and not s.modal and not s.pen
end
local function clickIntent(s,x,y,f)
    local c,k=s.controller,s.tool
    local ctrl=isCtrlKeyDown and isCtrlKeyDown()
    if k=="eraser" and ctrl then
        -- Consume Ctrl even on blank space or an unavailable target.
        if not s.pen and not c.gesture then inspect(s,editableHit(s,x,y,f[1]),f[1]) end
        return false
    end
    local now=timestamp()
    local target
    if now and s.editSelectedText and not s.pen and not s.multi and not shifted() and not ctrl
        and k~="eraser" and k~="select" and not (isAltKeyDown and isAltKeyDown())
        and #c.doc.items>0 then target=editableHit(s,x,y,f[1]) end
    local first=s.deferred
    if first then
        if target and first.editTarget==target and clickCurrent(s,first) and now>=first.clickTime
            and now-first.clickTime<=350 and Geo.distance2(x,y,first.x,first.y)<=25
            and not first.navigated and sameCamera(f,first.frame) then
            s.deferred=nil
            return true,target,true
        end
        G.flushClick(s,true)
        if not s.ui or s.modal or s.drag or c.gesture or s.controller~=c then return false end
        -- A first path vertex or a newly created item owns the next press.
        if s.pen or c.doc.revision~=first.revision then target=nil end
    end
    return true,target,false
end
function G.down(s,x,y,blocked)
    if s.drag then return false end
    if not inside(s,x,y,blocked) then
        if s.pen then s.pen.paused=true end
        s.textClick,s.cursor=nil,nil
        return false
    end
    if not G.validate(s) or not allowEdit(s) then return false end
    local c,k=s.controller,s.tool
    local f,a=frame(s),world(s,x,y)
    if not f or not a then return abort(s,"projection unavailable") end
    local start,target,repeatEdit=clickIntent(s,x,y,f)
    if not start then return false end
    if k~="select" and k~="marquee" and not c:editable(c.activeLayerId) then return abort(s,"layer unavailable") end
    local raw=a
    a=snapCreation(s,raw,k)
    local d={tool=k,a=a,b=a,frame=f,doc=c.doc,revision=c.doc.revision,sides=s.sides or 6,raw=raw,shift=shifted(),
        closing=s.assist and s.assist.closing,editTarget=target,repeatEdit=repeatEdit}
    if k~="select" and k~="marquee" and k~="eraser" then
        local kind=Styles.creationKind(k)
        d.style=s.pen and s.pen.style or Styles.creation(s,k,G.creationStyle(kind,s.style or {width=2},f[10]))
        if not s.pen then Styles.override(s,k,d.style) end
        if k=="freehand" then
            d.style.width=Styles.pencilWidth(s)
            if s.pencilColor then d.style.color=M.clone(s.pencilColor) end
        end
        if k=="icon" then
            d.symbolId=s.iconSymbolId or "Apple"
            local icon=IconCatalog.get(d.symbolId)
            if not icon then d.symbolId="Apple";icon=IconCatalog.get(d.symbolId) end
            d.style.scale=s.iconScale or 1
            d.style.matchPerspective=s.iconPerspective==true
            if icon and icon.defaultAnchor then
                d.style.anchorX=icon.defaultAnchor[1] or .5;d.style.anchorY=icon.defaultAnchor[2] or .5
            end
            if s.iconColor then d.style.ink=M.clone(s.iconColor) end
        end
    end
    d.x,d.y,d.previous,d.priorClick=x,y,pt(x,y),s.textClick
    s.textClick=nil
    if s.pen then s.pen.paused=false end
    local ok,err=true,nil
    s.drag=d;s.cursor=pt(x,y);s.vertex=nil
    d.additive=s.multi or shifted()
    if k=="marquee" then d.empty=true
    elseif k=="select" then ok,err=selectDown(s,d,x,y)
    elseif k=="freehand" then
        ok,err=c:beginFreehand({layerId=c.activeLayerId,minDistance=0,style=d.style})
        if ok then ok=c:addFreehandPoint(a.x,a.y);d.last=pt(x,y) end
    elseif k=="eraser" then
        ok,err=c:beginEraser(x,y,eraserOptions(s,d))
    end
    if not ok then return abort(s,err or "invalid gesture") end
    d.layer,d.gesture,d.selected,d.lookup=c.activeLayerId,c.gesture,c.selectedId,c:selectionSet()
    return true
end
local function sample(s,x,y,blocked,force)
    local valid=inside(s,x,y,blocked)
    local previous=s.cursor
    s.cursor=valid and pt(x,y) or nil
    local d,c=s.drag,s.controller
    if not G.validate(s) then
        if d and d.suspended and valid then d.previous=pt(x,y) end
        return false
    end
    if d and not allowEdit(s) then return false end
    if not valid then
        if d then d.editTarget,d.repeatEdit=nil,nil end
        s.textClick=nil
        s.assist=nil
        if s.pen then s.pen.paused=true;s.pen.lastClick=nil end
    end
    if not d then
        if s.pen and valid and previous and s.segmentBlocked and s:segmentBlocked(previous.x,previous.y,x,y) then
            s.pen.paused=true
        end
        return false
    end
    local k=d.tool
    -- A single low-FPS event can jump completely over a floating panel.
    local prev=d.previous
    if k=="freehand" then prev=d.last elseif k=="eraser" then prev=c.gesture.last end
    local crossed=valid and prev and s.segmentBlocked and s:segmentBlocked(prev.x,prev.y,x,y)
    if not valid or crossed then
        d.editTarget,d.repeatEdit=nil,nil
        if k=="freehand" then if d.last then c:breakFreehand();d.last=nil end
        elseif k=="eraser" then c:breakEraser()
        else
            if c.gesture then c:cancel();R.invalidate(s.ui) end
            if s.pen then s.pen.paused=true end
            Assist.clear(s)
            s.drag=nil
        end
        if not valid or not s.drag then return true end
    end
    if d.detached and x==d.previous.x and y==d.previous.y then return true end
    d.previous=pt(x,y)
    -- Click jitter is measured in pixels, independent of zoom or perspective.
    -- Pencil and eraser keep their own sampling thresholds and final sample.
    if not d.moved and Geo.distance2(d.x,d.y,x,y)>=9 then d.moved=true end
    if d.tool=="select" and d.empty and d.canLeftPan then
        if not d.moved then return true end
        local api=s.ui and s.ui.mapAPI
        if not d.leftPan and api then d.leftPan=Pan.begin(api,d.x,d.y) end
        if d.leftPan and api then
            if not Pan.move(api,d.leftPan,x,y) then d.leftPan=nil end
        end
        return true
    end
    if not d.moved and k~="freehand" and k~="eraser" then
        if (k=="polyline" or k=="polygon") and d.shift~=shifted() then endpoint(s,d,d.raw) end
        return true
    end
    local p=world(s,x,y)
    if not p then return suspend(s,d) end
    if d.reindex then
        -- Rebuild lazily after a genuine mouse move. Smooth zoom can span many frames.
        local ok,why=c:reprojectEraser(eraserOptions(s,d))
        if not ok then
            if why=="projection unavailable" then return suspend(s,d) end
            return abort(s,why or "stale gesture")
        end
        d.reindex=nil
    end
    d.detached=nil
    endpoint(s,d,p)
    if k=="freehand" then
        local dist=d.last and Geo.distance2(x,y,d.last.x,d.last.y)
        if not dist or dist>=2.25 or (force and dist>0) then
            if not c:addFreehandPoint(p.x,p.y) then return abort(s,"point budget") end
            d.last=pt(x,y)
        end
    elseif k=="eraser" then
        local last=c.gesture.last
        local whole=G.eraserWhole(s)
        if not last or last.x~=x or last.y~=y or whole~=c.gesture.whole then c:addEraserPoint(x,y,force,whole) end
        if c.gesture.overflow then return abort(s,"point budget") end
    elseif k=="select" and not updateSelection(s,d,p) then return abort(s,"stale gesture") end
    return true
end
function G.move(s,x,y,blocked) return sample(s,x,y,blocked,false) end
local function textClick(s,d,v)
    if not s.editSelectedText or d.moved or not v or not d.pick or d.pick.id~=v.id
        or not s.controller:canEditItem(v) or s.controller:selectionCount()~=1 then return end
    local now=timestamp()
    if not now then return end
    local last=d.priorClick
    if last and last.item==v and last.doc==d.doc and last.revision==d.revision
        and now>=last.time and now-last.time<=350 and Geo.distance2(last.x,last.y,d.x,d.y)<=25
        and sameCamera(last.frame,d.frame) then
        s:editSelectedText()
    else
        s.textClick={item=v,doc=d.doc,revision=d.revision,time=now,x=d.x,y=d.y,frame=d.frame}
    end
end
local function penClick(s,d,x,y)
    if not s.pen then
        s.pen=d
        d.points=d.moved and {d.a} or {}
    end
    local ps=s.pen.points
    local last,now,prior=ps[#ps],timestamp(),s.pen.lastClick
    s.pen.lastClick=nil
    if d.closing and d.tool=="polygon" and #ps>=3 then
        G.finish(s)
        return
    end
    if not d.moved and prior and now and now>=prior.time and now-prior.time<=350
        and Geo.distance2(prior.x,prior.y,x,y)<=25 and #ps>=(d.tool=="polygon" and 3 or 2) then
        G.finish(s)
        return
    end
    if #ps>=(d.tool=="polygon" and 256 or M.MAX_POINTS) then s:fail("point budget");return end
    if not last or last.x~=d.b.x or last.y~=d.b.y then ps[#ps+1]=d.b end
    if now and not d.moved then s.pen.lastClick={x=x,y=y,time=now} end
    s.assist=nil
end
local function textDraft(d)
    if (d.tool=="guideList" or d.tool=="bracketNote") and d.moved and (d.a.x~=d.b.x or d.a.y~=d.b.y) then
        local note=Annotations.callout(d.a,d.b,d.layer,d.style)
        note.leaderRoute="hv"
        return note
    end
    return {kind=Styles.creationKind(d.tool),x=d.a.x,y=d.a.y,text="",layerId=d.layer,style=d.style}
end
local function createAt(s,d,x,y)
    local k,c=d.tool,s.controller
    if k=="icon" then
        result(s,c:create({kind="icon",x=d.a.x,y=d.a.y,symbolId=d.symbolId or "Apple",layerId=d.layer,style=d.style}))
    elseif k=="text" or k=="note" or k=="guideList" or k=="bracketNote" or k=="verticalShop" then
        s:openText(textDraft(d))
    elseif k=="number" then
        local note,err=Annotations.number(c.doc,d.a,d.layer,d.style)
        if not note then return abort(s,err) end
        result(s,c:create(note))
    elseif k=="callout" then
        local target=d.b
        if not d.moved or (target.x==d.a.x and target.y==d.a.y) then
            local u=s.ui
            local ax,ay=R.project(u,d.a.x,d.a.y)
            target=ax and world(s,ax+(ax+144<u.width and 60 or -92),ay+(ay>80 and -35 or 35))
        end
        if not target then return abort(s,"projection unavailable") end
        s:openText(Annotations.callout(d.a,target,d.layer,d.style))
    elseif k=="polyline" or k=="polygon" then
        penClick(s,d,x,y)
    elseif k=="freehand" then
        if not c:beginFreehand({layerId=d.layer,minDistance=0,style=d.style}) or not c:addFreehandPoint(d.a.x,d.a.y) then
            return abort(s,"point budget")
        end
        result(s,c:finishFreehand())
    else
        local v=shape(d,d.b)
        if v then result(s,c:create(v)) end
    end
    return true
end
function G.newDraft(s)
    local k,c=s.tool,s.controller
    if (k~="text" and k~="note" and k~="callout" and k~="guideList" and k~="bracketNote" and k~="verticalShop")
        or G.pending(s) or c.gesture or not c:editable(c.activeLayerId) or not allowEdit(s) then return false end
    local u=s.ui
    local x,y=u.width*.5,u.height*.5
    local p,f=world(s,x,y),frame(s)
    if not p or not f then return abort(s,"projection unavailable") end
    local style=Styles.creation(s,k,G.creationStyle(Styles.creationKind(k),s.style or {width=2},f[10]))
    return createAt(s,{tool=k,a=p,b=p,layer=c.activeLayerId,style=Styles.override(s,k,style)},x,y)
end
function G.flushClick(s,force)
    local d=s.deferred
    if not d then return false end
    local now,f=timestamp(),frame(s)
    if not sameCamera(f,d.frame) then d.navigated=true end
    if not force and now and now>=d.clickTime and now-d.clickTime<=350 then return false end
    s.deferred=nil
    if not clickCurrent(s,d) or not allowEdit(s) or (s.validateContext and not s:validateContext()) then return false end
    if not f then return s:fail("projection unavailable") end
    -- Use the recorded world point and tool style, never replay a screen click.
    d.editTarget,d.gesture,d.clickTime=nil,nil,nil
    local ok=createAt(s,d,d.x,d.y)
    if s.pen==d and d.navigated then d.lastClick=nil end
    return ok
end
function G.up(s,x,y,blocked)
    if not s.drag then return false end
    sample(s,x,y,blocked,true)
    local d,c=s.drag,s.controller
    if not d then return true end
    if d.suspended or (inside(s,x,y,blocked) and not world(s,x,y))
        or (c.gesture and c.gesture.projectionInvalid) then return abort(s,"projection unavailable") end
    s.drag=nil
    local k=d.tool
    if k~="polygon" and k~="polyline" then Assist.clear(s) end
    if d.editTarget and not d.moved and not blocked and not shifted() then
        local now=timestamp()
        if now and editableHit(s,x,y,d.frame[1])==d.editTarget then
            if k=="freehand" and c.gesture then c:cancel();R.invalidate(s.ui) end
            if d.repeatEdit then
                inspect(s,d.editTarget,d.frame[1])
            else
                d.clickTime,d.gesture=now,nil
                s.deferred=d
            end
            return true
        end
    end
    if k=="marquee" then
        if not d.moved then return true end
        local ids=R.containedIds(s.ui,c.doc,d.boxX or d.x,d.boxY or d.y,x,y)
        if not ids then return abort(s,"projection unavailable") end
        if d.additive then
            local prior=c:selectionIds()
            for _,id in ipairs(ids) do
                if not c:isSelected(id) then prior[#prior+1]=id end
            end
            ids=prior
        end
        local ok,err=c:selectObjects(ids,ids[#ids],d.frame[1])
        if not ok then return abort(s,err or "layer unavailable") end
        s.tool="select"
    elseif k=="freehand" then result(s,c:finishFreehand())
    elseif k=="eraser" then result(s,c:finishEraser())
    elseif k=="select" then
        if d.pick and not d.moved then s.pick=d.pick end
        if d.additive then
            if d.toggleId and not d.moved then
                local ok,err=c:toggleSelection(d.toggleId,d.frame[1])
                if not ok then return abort(s,err or "layer unavailable") end
            end
        elseif d.copy then
            -- The move preview holds private copies. Restore the originals
            -- first so the one committed edit is an atomic duplication.
            c:cancel();R.invalidate(s.ui)
            if d.moved and d.copyDx and (d.copyDx~=0 or d.copyDy~=0) then
                result(s,c:batchDuplicate(d.copyDx,d.copyDy))
            end
        elseif d.newPoint then result(s,c:vertex(d.handle.index,d.newPoint,"insert"))
        elseif d.handle and d.handle.insert then textClick(s,d,c:selected())
        elseif d.empty then
            if d.clearOnClick and not d.moved and not d.leftPan then c:clearSelection() end
        elseif not d.empty and d.gesture then
            local ok,err=c:commit()
            result(s,ok,err)
            local v=c:selected()
            if err=="unchanged" then textClick(s,d,v) end
            if d.handle and d.handle.index and v and (v.kind=="polygon" or v.kind=="polyline") then
                s.vertex={item=v,index=d.handle.index}
            end
        end
    else return createAt(s,d,x,y) end
    return true
end
function G.cycle(s)
    local p,c=s.pick,s.controller
    if not p or G.pending(s) or p.doc~=c.doc or p.revision~=c.doc.revision or not sameCamera(p.frame,frame(s))
        or R.isOverview(s.ui,c.doc) then return s:fail("no overlap") end
    local stack={}
    R.hitTest(s.ui,c.doc,p.x,p.y,4,stack)
    local start
    for i,v in ipairs(stack) do if v.id==p.id then start=i;break end end
    if start then
        local group,skip=stack[start].groupId,blockedGroups(c,p.frame[1])
        for offset=1,#stack-1 do
            local v=stack[(start+offset-1)%#stack+1]
            if not skip[v.groupId] and (not group or group~=v.groupId) and c:selectObjects({v.id},v.id,p.frame[1]) then
                p.id=v.id;s.tool="select";s.multi=false;s.vertex=nil;s.textClick=nil
                return true
            end
        end
    end
    return s:fail("no overlap")
end
function G.rightDown(s,x,y,blocked)
    if not s.pen or (s.tool~="polygon" and s.tool~="polyline") or not inside(s,x,y,blocked) then return end
    if s.drag then return s:fail("unfinished") end
    -- Never pass the right-click coordinates through endpoint() or penClick().
    s.pen.lastClick=nil
    return G.finish(s)
end
function G.finish(s,closePath,switching)
    if s.drag or not s.pen or not G.validate(s,switching) or not allowEdit(s) then return false end
    local d=s.pen
    local kind=closePath==true and "polygon" or d.tool
    local ps=d.points
    if kind=="polygon" and #ps>1 then
        local a,b=ps[1],ps[#ps]
        if math.abs(a.x-b.x)<1e-7 and math.abs(a.y-b.y)<1e-7 then
            -- The model closes rings implicitly. Keep the original draft on failure.
            ps={}
            for i=1,#d.points-1 do ps[i]=d.points[i] end
        end
    end
    local style=d.style
    if switching then
        if #ps<2 then return G.cancel(s) end
        if kind=="polygon" and #ps==2 then
            kind="line"
            style=M.clone(style or {})
            style.fill,style.fillAlpha=nil,nil
        end
    end
    if #ps<(kind=="polygon" and 3 or 2) then return s:fail("short path") end
    local called,ok,err=pcall(s.controller.create,s.controller,{kind=kind,points=ps,layerId=d.layer,style=style})
    if not called then return s:fail("invalid path") end
    if ok then s.pen=nil;Assist.clear(s) end
    if not ok and err~="point budget" and err~="layer unavailable" then err="invalid path" end
    return result(s,ok,err)
end
function G.back(s)
    if s.drag or not G.validate(s) then return false end
    if not s.pen then
        if not allowEdit(s) then return false end
        local h,c=s.vertex,s.controller
        if s.tool~="select" or not h or h.item~=c:selected() then return false end
        s.vertex=nil
        return result(s,c:vertex(h.index,nil,"remove"))
    end
    table.remove(s.pen.points)
    s.pen.lastClick=nil;Assist.clear(s)
    if #s.pen.points==0 then s.pen=nil end
    return true
end
local function marker(u,x,y,small)
    local r=small and 2 or 3
    if u.drawRect and x and x>=r and y>=r and x+r<=u.width and y+r<=u.height then
        u:drawRect(x-r,y-r,2*r,2*r,1,small and 1 or .15,.85,small and .25 or 1)
    end
end
local circle={}
for i=1,47 do
    local t=i*math.pi/24
    circle[i]=pt(math.cos(t),math.sin(t))
end
circle[48]=pt(1,0)
local function ring(u,p,r,whole)
    if not p or not (u.drawPolygon or u.drawLine) then return end
    local half=whole and 1 or .5
    local green,blue=whole and .25 or 1,whole and .15 or 1
    local outer,inner=r+half,math.max(0,r-half)
    local a,b=p.x+r,p.y
    local ox,oy,ix,iy=p.x+outer,p.y,p.x+inner,p.y
    for i=1,48 do
        local v=circle[i]
        if u.drawPolygon then
            -- B42 truncates drawLine coordinates. Adjacent quads share both
            -- radial endpoints, including the seam at the positive X axis.
            local x,y=p.x+outer*v.x,p.y+outer*v.y
            local tx,ty=p.x+inner*v.x,p.y+inner*v.y
            if math.min(ox,x)>=0 and math.min(oy,y)>=0 and math.max(ox,x)<=u.width and math.max(oy,y)<=u.height then
                u:drawPolygon(nil,ix,iy,tx,ty,x,y,ox,oy,1,green,blue,1)
            end
            ox,oy,ix,iy=x,y,tx,ty
        else
            local x,y=p.x+r*v.x,p.y+r*v.y
            if math.min(x,a)>=0 and math.min(y,b)>=0 and math.max(x,a)<=u.width and math.max(y,b)<=u.height then
                u:drawLine(nil,a,b,x,y,half*2,1,1,green,blue)
            end
            a,b=x,y
        end
    end
end
function G.draw(s)
    if s.deferred then G.flushClick(s,false) end
    G.validate(s)
    local c,u,d=s.controller,s.ui,s.drag
    local f=frame(s)
    if not f then return 0 end
    local g,doc=c.gesture,c.doc
    if d and d.shift~=shifted() and (d.moved or d.tool=="polyline" or d.tool=="polygon")
        and d.tool~="select" and d.tool~="marquee" and d.tool~="freehand" and d.tool~="eraser" then
        endpoint(s,d,d.raw)
    end
    if g and g.kind=="eraser" then doc=c:erasePreview() end
    -- A live drag must keep its projection. Between clicks the pen can wait for a sliced rebuild.
    local set=c:selectionCount()>1 and c:selectionSet() or nil
    if s.grid then pcall(Arrange.drawGrid,u,s.gridStep) end
    local count=R.draw(u,doc,{selectedId=c.selectedId,selectedIds=set,synchronous=G.active(s),onFailure=u._cmlSourceFailure})
    if R.isOverview and R.isOverview(u,doc) then
        if s.drag or (s.pen and not s.pen.paused) then abort(s,"dense overview")
        else s.cursor,s.vertex,s.textClick=nil,nil,nil end
        return count
    end
    local preview={}
    if not d and s.tool=="icon" and s.cursor then
        local p=world(s,s.cursor.x,s.cursor.y)
        if p then
            local style=Styles.creation(s,"icon",G.creationStyle("icon",s.style or {width=2},f[10]))
            Styles.override(s,"icon",style)
            local sid=s.iconSymbolId or "Apple"
            if not IconCatalog.get(sid) then sid="Apple" end
        local icon=IconCatalog.get(sid)
            -- Keep the placement ghost visibly translucent without changing
            -- the committed style that the next click will save.
            style=M.clone(style or {})
            style.scale=s.iconScale or style.scale or 1
            style.matchPerspective=s.iconPerspective==true
            if icon and icon.defaultAnchor then style.anchorX=icon.defaultAnchor[1] or .5;style.anchorY=icon.defaultAnchor[2] or .5 end
            style.ink=M.clone(s.iconColor or style.ink or Styles.quick(s,"iconColor") or {r=1,g=1,b=1,a=1})
            style.ink.a=math.min(style.ink.a or 1,.72)
            style.opacity=math.min(style.opacity==nil and 1 or style.opacity,.72)
            preview[1]={kind="icon",x=p.x,y=p.y,symbolId=sid,style=style,layerId=c.activeLayerId}
        end
    end
    if g and g.kind=="freehand" then
        local function run(ps)
            if #ps>0 then preview[#preview+1]={kind="freehand",points=ps,layerId=g.layerId,style=g.style} end
        end
        for _,ps in ipairs(g.runs) do run(ps) end
        run(g.stroke.points)
    elseif d and d.copy and d.moved and g and (d.copyDx~=0 or d.copyDy~=0) then
        for _,e in ipairs(g.entries) do preview[#preview+1]=e.original end
    elseif s.pen then
        local ps={}
        for i,p in ipairs(s.pen.points) do ps[i]=p end
        if s.cursor and not s.pen.paused then
            local target=d and d.b
            if not d then
                local pen=s.pen
                if not s.assist or pen.hoverCursor~=s.cursor or pen.hoverShift~=shifted() then
                    pen.hoverCursor,pen.hoverShift=s.cursor,shifted()
                    pen.hover=snapCreation(s,world(s,s.cursor.x,s.cursor.y),s.tool)
                end
                target=pen.hover
            end
            local last=ps[#ps]
            if target and (last.x~=target.x or last.y~=target.y)
                and not (s.assist and s.assist.closing and s.tool=="polygon") then ps[#ps+1]=target end
        end
        preview[1]={kind=(#ps>=3 and s.tool=="polygon") and "polygon" or "polyline",points=ps,style=s.pen.style}
    elseif d and d.moved and (d.tool=="polyline" or d.tool=="polygon") then
        preview[1]={kind="polyline",points={d.a,d.b},style=d.style}
    elseif d and d.moved and (d.tool=="guideList" or d.tool=="bracketNote") then
        preview[1]=textDraft(d)
    elseif d and d.tool=="callout" and d.moved then
        preview[1]={kind="arrow",points={d.b,d.a},style={color=d.style.ink or d.style.color,width=d.style.width or 2,
            referenceScale=d.style.referenceScale}}
    elseif d and d.tool=="marquee" and d.moved and s.cursor then
        local ox,oy=d.boxX or d.x,d.boxY or d.y
        local x,y=math.min(ox,s.cursor.x),math.min(oy,s.cursor.y)
        local w,h=math.abs(ox-s.cursor.x),math.abs(oy-s.cursor.y)
        if u.drawRect then u:drawRect(x,y,w,h,.14,.2,.85,1) end
        if u.drawRectBorder then u:drawRectBorder(x,y,w,h,1,.2,.85,1) end
    elseif d and d.newPoint then
        local v=c:selected();local ps={}
        for i,p in ipairs(v.points) do ps[i]=p end
        table.insert(ps,d.handle.index+1,d.newPoint)
        preview[1]={kind=v.kind,points=ps,style={color="#20DDFF",width=2,referenceScale=d.frame[10] or nil}}
    elseif d then preview[1]=shape(d,d.b) end
    if #preview>0 then
        R.draw(u,{items=preview,layers=doc.layers},{noCache=true,outlineOnly=s.pen~=nil})
    end
    if s.tool=="select" then
        local chosen=s.vertex and s.vertex.item==c:selected() and s.vertex.index
        local rotDrag=d and d.handle and d.handle.rotate and d.handle or nil
        if rotDrag and s.cursor then
            if u.drawLine then
                u:drawLine(nil,rotDrag.cx,rotDrag.cy,s.cursor.x,s.cursor.y,1.5,.75,1,.78,.28)
            end
            if u.drawRect and (u.drawTextZoomed or u.drawText) and UIFont then
                local deg=d.rotateDeg~=nil and d.rotateDeg or (rotDrag.startRotation or 0)
                local degMark=string.char(176)
                local text=tostring(deg)..degMark..(shifted() and ("  15"..degMark) or "")
                local font=UIFont.Small
                local tw=Layout.measureTextWidth(font,text)
                local th=Layout.getFontHeight(font)
                local bx=math.max(6,math.min(u.width-tw-16,math.floor(s.cursor.x+14)))
                local by=math.max(6,math.min(u.height-th-10,math.floor(s.cursor.y-th-8)))
                u:drawRect(bx,by,tw+12,th+6,.92,.08,.1,.14)
                if u.drawRectBorder then u:drawRectBorder(bx,by,tw+12,th+6,.9,1,.75,.2) end
                if u.drawTextZoomed then u:drawTextZoomed(text,bx+6,by+3,1,1,.92,.62,1,font)
                else u:drawText(text,bx+6,by+3,1,.92,.62,1,font) end
            end
        end
        for _,h in ipairs(handles(s)) do
            if h.rotate then
                if h.mx and h.my and u.drawLine then
                    u:drawLine(nil,h.mx,h.my,h.x,h.y,1.5,.95,1,.75,.2)
                end
                local r=11
                if u.drawRect and h.x>=r and h.y>=r and h.x+r<=u.width and h.y+r<=u.height then
                    local active=rotDrag~=nil
                    u:drawRect(h.x-r,h.y-r,r*2,r*2,.94,.08,.1,.14)
                    if u.drawRectBorder then
                        u:drawRectBorder(h.x-r,h.y-r,r*2,r*2,1,1,active and .88 or .75,active and .4 or .2)
                    end
                    local drew=Assets.drawIcon(u,"rotate",math.floor(h.x-8),math.floor(h.y-8),16,{r=1,g=.85,b=.36,a=1})
                    if not drew then
                        u:drawRect(h.x-4,h.y-4,8,8,1,1,.75,.2)
                    end
                end
            else
                marker(u,h.x,h.y,h.insert)
            end
            if chosen and h.index==chosen and not h.insert then ring(u,h,6,false) end
        end
    elseif s.pen then
        for _,p in ipairs(s.pen.points) do marker(u,R.project(u,p.x,p.y)) end
    elseif s.tool=="eraser" then
        local whole=G.eraserWhole(s)
        ring(u,s.cursor,g and g.radius or s.radius or 8,whole)
    elseif s.tool=="freehand" then
        local width=g and g.style and g.style.width or Styles.pencilWidth(s)
        if width>=6 then ring(u,s.cursor,width*.5,false) end
    end
    if s.cursor and (d or (s.pen and not s.pen.paused)) then Assist.draw(s) end
    return count
end
return G
