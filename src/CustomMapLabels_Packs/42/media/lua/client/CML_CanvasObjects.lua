-- A toolbar popup. Only the current page is measured or drawn. Check marks
-- are local to the list until Select, Lock or Unlock is explicitly pressed.
local uiText=require("CML_GlyphFallback").translate
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local Geometry=require("CML_CanvasGeometry")
local Annotations=require("CML_CanvasAnnotations")
local Objects={}
local function tr(k) return uiText("UI_CML_CanvasObjects_"..k) end
local function tool(k) return uiText("UI_CML_BoardBar_"..k) end
local function clean(s) return (s or ""):gsub("%c"," ") end
local function currentZoom(p)
    local api=p.bar.map.mapAPI
    if not api or not api.getZoomF then return nil end
    local ok,z=pcall(function() return api:getZoomF() end)
    if ok and type(z)=="number" and math.abs(z)<math.huge then return z end
end
local function query(p)
    local e=p.entry
    return (e.getInternalText and e:getInternalText() or e:getText() or ""):lower()
end
local function close(p)
    if p.bar.popup~=p then return end
    p:closePanel()
end
local function index(p)
    local doc=p.controller.doc
    p.revision,p.doc,p.rows=doc.revision,doc,{}
    local layers,kinds={},{}
    for _,l in ipairs(doc.layers) do
        local name=l.name or (l.nameKey=="UI_CML_Canvas_LayerDefault" and uiText(l.nameKey)) or l.id
        layers[l.id]={name=clean(name),hidden=l.visible==false,locked=l.locked==true}
    end
    for i=#doc.items,1,-1 do
        local v=doc.items[i]
        local lid=v.layerId or "default"
        local l=layers[lid]
        if l then
            local kind=Annotations.tool(v)
            kinds[kind]=kinds[kind] or tool(kind)
            local name=clean(v.text)
            local meta=kinds[kind].."  /  "..l.name
            if v.groupId then meta=meta.."  /  "..tr("Group").." "..v.groupId end
            local flags=""
            if v.locked or l.locked then flags=flags..tr("Locked").."  " end
            p.rows[#p.rows+1]={id=v.id,item=v,visible=not l.hidden,editable=not l.hidden and not l.locked,
                locked=v.locked==true,first=flags..(name~="" and name or kinds[kind]),
                second=v.id.."  /  "..meta,search=(v.id.." "..name.." "..v.kind.." "..kind.." "..lid.." "..meta):lower()}
        end
    end
end
local function refreshButtons(p)
    local any=p.count>0
    p.buttons.locate:setEnable(p.count==1 and p.single.visible)
    p.buttons.select:setEnable(any and p.readOnly==0 and p.locked==0)
    p.buttons.lock:setEnable(any and p.readOnly==0 and p.locked<p.count)
    p.buttons.unlock:setEnable(any and p.readOnly==0 and p.locked>0)
    p.buttons.all:setEnable(#p.matches>p.count)
    p.buttons.clear:setEnable(any)
    p.buttons.prev:setEnable(p.page>1)
    p.buttons.next:setEnable(p.page<p.pages)
end
local function page(p,n)
    p.pages=math.max(1,math.ceil(#p.matches/p.pageSize))
    p.page=math.max(1,math.min(n,p.pages))
    p.shown={}
    local offset=(p.page-1)*p.pageSize
    for i=1,p.pageSize do
        local r=p.matches[offset+i]
        if not r then break end
        local space=p.width-42
        p.shown[i]={row=r,second=Layout.truncateText(UIFont.Small,r.second,space)}
    end
    refreshButtons(p)
end
local function reset(p)
    p.checked,p.count,p.locked,p.readOnly,p.single,p.message={},0,0,0,nil,nil
end
local function check(p,r,on)
    if (p.checked[r.id]~=nil)==on then return end
    local d=on and 1 or -1
    p.checked[r.id]=on and r or nil
    p.count=p.count+d
    if r.locked then p.locked=p.locked+d end
    if not r.editable then p.readOnly=p.readOnly+d end
    if p.count==1 then
        for _,v in pairs(p.checked) do p.single=v;break end
    else p.single=nil end
end
local function filter(p,q)
    reset(p)
    p.query,p.matches=q,{}
    local terms={}
    for word in q:gmatch("%S+") do terms[#terms+1]=word end
    for _,r in ipairs(p.rows) do
        local match=true
        for _,word in ipairs(terms) do
            if not r.search:find(word,1,true) then match=false;break end
        end
        if match then p.matches[#p.matches+1]=r end
    end
    page(p,1)
end
local function sync(p)
    local s=p.bar.state
    if p.bar.popup~=p or p.bar.map._cmlCanvasToolbar~=p.bar then return false end
    if s.controller~=p.controller then close(p);return false end
    local q=query(p)
    if p.doc~=p.controller.doc or p.revision~=p.doc.revision then
        index(p);filter(p,q);p.message=tr("Changed");return false
    end
    if q~=p.query then filter(p,q);return false end
    return true
end
local function valid(p)
    local s=p.bar.state
    return not p.dragging and sync(p) and not p.controller.gesture and not s.modal and
        (not s.validateContext or s:validateContext()) and p.bar.popup==p
end
local function action(p,b)
    if p.buttons[b.key]~=b or not valid(p) or b.enable==false or b.enabled==false then return end
    local key,c,s=b.key,p.controller,p.bar.state
    p.message=nil
    if key=="done" then close(p);return end
    if key=="prev" or key=="next" then page(p,p.page+(key=="next" and 1 or -1));return end
    if key=="clear" or key=="all" then
        reset(p)
        if key=="all" then for _,r in ipairs(p.matches) do check(p,r,true) end end
        refreshButtons(p);return
    end
    if key=="locate" then
        if p.count==1 and p.single.visible then close(p);s:action("locate",p.single.id) end
        return
    end
    if p.count==0 or p.readOnly>0 then return end
    local ids={}
    for _,r in ipairs(p.matches) do if p.checked[r.id] then ids[#ids+1]=r.id end end
    if key=="select" then
        if p.locked>0 then return end
        local zoom=currentZoom(p)
        if not zoom then p.message=tool("unavailable");return end
        local ok,reason=c:selectObjects(ids,ids[1],zoom)
        if ok then close(p);s:action("select");return end
        if reason=="hidden group member" then p.message=uiText("UI_CML_Canvas_HiddenGroup");return end
    elseif key=="lock" or key=="unlock" then
        if c:setItemsLocked(ids,key=="lock") then
            if p.doc.revision~=p.revision then s:changed() end
            local oldPage=p.page
            index(p);filter(p,p.query);page(p,oldPage)
            return
        end
    end
    p.message=tool("unavailable")
end
local function bounds(w,x,y,width,height)
    w:setX(x);w:setY(y);w:setWidth(width);w:setHeight(height)
end
local icons={lock="lock",unlock="unlock",locate="search",select="check",clear="clearSelection"}
local function toolbarBottom(p)
    local rect=p.bar.avoidRect and p.bar:avoidRect()
    return rect and rect.y+rect.h+6 or 0
end
local function layout(p)
    Layout.dismissButtonHints(p.buttons)
    for _,b in pairs(p.buttons) do p:removeChild(b) end
    p.buttons={}
    local map=p.bar.map
    local fh=Layout.getFontHeight(UIFont.Small)
    local h=math.max(32,fh+12,Theme.density().controlHeight)
    local maxW,preferred=Layout.canvasPanelRoom(map,fh)
    local width,height=math.min(980,maxW),math.min(820,map.height-16)
    local step,inner=h+4,width-24
    local row=fh*2+10
    local top=12+fh+6+step
    local actions={{"lock",tool("lock")},{"unlock",tool("unlock")},{"locate",tool("locate")},
        {"done",tool("done")},{"select",tr("Select"),"primary"}}
    local needed=-4
    for _,d in ipairs(actions) do
        d.width=Layout.calcButtonWidth(d[2],h,18)
        needed=needed+d.width+4
    end
    -- Keep more than one result on a short screen when all actions fit.
    local compact=needed<=inner and preferred<top+3*step+fh+22+3*row
    local rows=compact and 2 or 3
    local fixed=top+rows*step+fh+22
    local _,bounded=Layout.mapPanelBounds(map,fh,height,fixed+row)
    p.toolbarBottom=toolbarBottom(p)
    local free=map.height-p.toolbarBottom-4
    if free>=fixed+row then bounded=math.min(bounded,free) end
    local room=bounded-fixed
    if room<row or inner<240 then close(p);return end
    p.fh,p.row,p.top,p.pageSize=fh,row,top,math.floor(room/row)
    -- Only reclaim unused space below the last complete result row.
    height=bounded-math.min(room%row,math.max(0,bounded-preferred))
    p:popupBounds(width,height)
    bounds(p.entry,12,top-step,inner,h)
    local function cells(y,defs,left,space,extra)
        local x=left or 0
        local span=((space or inner)+4)/#defs
        for i,d in ipairs(defs) do
            local w
            if extra then
                w=d.width+math.floor(i*extra/#defs)-math.floor((i-1)*extra/#defs)
            else
                w=math.floor(i*span)-math.floor((i-1)*span)-4
            end
            local shown=Layout.truncateText(UIFont.Small,d[2],w-14)
            local b=ISButton:new(12+x,y,w,h,shown,p,action)
            b.key=d[1];b:initialise()
            Layout.captionHint(b,shown,d[2])
            Controls.paint(b,d[3] or "flat",icons[d[1]] and {icon=icons[d[1]]} or nil)
            p:addChild(b);p.buttons[d[1]]=b
            x=x+w+4
        end
    end
    local y=height-rows*step-8
    p.statusY=y-fh-6
    local arrows=2*math.min(math.floor((inner-12)/4),Layout.calcButtonWidth(">",h,16))+4
    cells(y,{{"prev","<"},{"next",">"}},0,arrows)
    cells(y,{{"all",tr("All")},{"clear",tr("Clear")}},arrows+4,inner-arrows-4)
    if compact then cells(y+step,actions,0,inner,inner-needed)
    else
        cells(y+step,{actions[1],actions[2],actions[3]})
        cells(y+step*2,{actions[4],actions[5]})
    end
    page(p,p.page or 1)
end
local function draw(p,text,x,y,color)
    p:drawText(text,x,y,color.r,color.g,color.b,1,UIFont.Small)
end
local function render(p)
    if p.bar.popup~=p then return end
    if not p.dragging and toolbarBottom(p)~=p.toolbarBottom then
        layout(p)
        if p.bar.popup~=p then return end
    end
    sync(p)
    if p.bar.popup~=p then return end
    local c=Theme.current().colors
    p:drawGrip("  /  "..tr("Search"))
    if #p.matches==0 then draw(p,Layout.truncateText(UIFont.Small,tr("Empty"),p.width-24),12,p.top,c.fgSecondary) end
    local zoom=currentZoom(p)
    for i,v in ipairs(p.shown) do
        -- The world can still be easing between zoom levels. Only remeasure
        -- rows whose visible flag changed, preserving the filter and checks.
        local hidden=not v.row.visible or not zoom or not Geometry.isMapVisible(v.row.item,zoom)
        if hidden~=v.hidden then
            v.hidden=hidden
            local title=(hidden and tr("Hidden").."  " or "")..v.row.first
            v.first=Layout.truncateText(UIFont.Small,title,p.width-42)
        end
        local y=p.top+(i-1)*p.row
        local active=p.checked[v.row.id]
        local bg=active and c.accent or c.content3
        p:drawRect(12,y,p.width-24,p.row-2,active and .19 or .5,bg.r,bg.g,bg.b)
        if active then p:drawRect(12,y,5,p.row-2,1,bg.r,bg.g,bg.b) end
        draw(p,v.first,22,y+3,c.fgPrimary)
        draw(p,v.second,22,y+6+p.fh,c.fgSecondary)
    end
    local status=p.message or (p.page.."/"..p.pages.."    "..tool("selectedCount").." "..p.count.."/"..#p.matches)
    draw(p,Layout.truncateText(UIFont.Small,status,p.width-24),12,p.statusY,p.message and c.danger or c.fgPrimary)
end
local function swallow() return true end
function Objects.open(bar)
    if not bar or bar.popup or bar.map._cmlCanvasToolbar~=bar or bar.state.controller.gesture then return false end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local p=ISPanel:new(0,0,1,1)
    p:initialise()
    p.bar,p.controller,p.buttons,p.matches=bar,bar.state.controller,{},{}
    p.layout,p.render=layout,render
    p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp=swallow,swallow,swallow
    function p:onMouseDown(x,y)
        if not valid(self) or x<12 or x>=self.width-12 or y<self.top then return true end
        local v=self.shown[math.floor((y-self.top)/self.row)+1]
        if v then
            self.entry:unfocus()
            self.message=nil
            check(self,v.row,not self.checked[v.row.id])
            refreshButtons(self)
        end
        return true
    end
    function p:onMouseWheel(d)
        if valid(self) and d~=0 then page(self,self.page+(d>0 and 1 or -1)) end
        return true
    end
    Controls.window(p)
    bar.makeMovable(p,"objects")
    bar.popup=p;bar.map:addChild(p)
    local entry=ISTextEntryBox:new("",12,12,120,32)
    entry:initialise();entry:instantiate();p:addChild(entry);p.entry=entry
    if entry.setMaxTextLength then entry:setMaxTextLength(128) end
    entry.onOtherKey=function(_,k)
        if k==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then close(p) end
    end
    reset(p);index(p);layout(p)
    if bar.popup~=p then return false end
    filter(p,query(p))
    if p.bringToTop then p:bringToTop() end
    return true,p
end
return Objects
