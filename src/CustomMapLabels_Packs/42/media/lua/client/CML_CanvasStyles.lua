-- The eyedropper never stores an item or a document reference.
local Model=require("CML_CanvasModel")
local Style=require("CML_Style")
local Json=require("CML_Json")
local Theme=require("CML_Theme")
-- Room for 256 rows with full precision RGBA channels and font references.
local Styles={MAX_CHARS=128*1024}
local text={text=true,note=true}
local closed={rect=true,polygon=true,circle=true,ellipse=true,square=true,triangle=true,regular=true}
local paths={freehand=true,arrow=true,line=true,polyline=true}
local function fields(kind)
    if text[kind] then return "ink fontSize scale align stroke halo background backgroundBorder padding lineHeight wrapWidth fixedSize layout titleSize titleInk columnGap bracket fontId fontVersion lineStyles shadow glow" end
    local list="color width dash dashPhase"
    if closed[kind] then return list.." fill fillAlpha" end
    if kind=="arrow" or kind=="line" or kind=="polyline" then return list.." arrow" end
    if kind=="freehand" then return list.." smoothing" end
    if paths[kind] then return list end
end
local function valid(v)
    if type(v)~="table" or type(v.style)~="table" or not fields(v.kind) then return false end
    for k in pairs(v) do if k~="kind" and k~="style" then return false end end
    -- Legacy slots may contain authored row colors. Validate before discarding them.
    local allow={lineColors=text[v.kind]}
    for k in fields(v.kind):gmatch("%S+") do allow[k]=true end
    for k in pairs(v.style) do if not allow[k] then return false end end
    local probe={id="sample",style=v.style}
    if text[v.kind] then probe.kind,probe.x,probe.y,probe.text="text",0,0,"x"
    else probe.kind,probe.cx,probe.cy,probe.r="circle",0,0,1 end
    local color=v.style[text[v.kind] and "ink" or "color"]
    return type(color)=="table" and color.a~=nil and Model.validateItem(probe)
end
function Styles.sample(c)
    if c.gesture or c:selectionCount()~=1 then return nil end
    local v=c:selected()
    if not v or not Model.validateItem(v) then return nil end
    local s,out=v.style or {},{}
    for k in fields(v.kind):gmatch("%S+") do out[k]=Model.clone(s[k]) end
    local ink=(text[v.kind] and s.ink) or s.color or (not text[v.kind] and s.stroke)
    ink=type(ink)=="string" and Style.parseRGB(ink) or Model.clone(ink or {r=s.r or 1,g=s.g or 1,b=s.b or 1})
    ink.a=ink.a or (type(s.color)=="table" and s.color.a) or s.a or s.alpha or 1
    out[text[v.kind] and "ink" or "color"]=ink
    if v.kind=="note" and not out.background then out.background={r=.1,g=.1,b=.1,a=.8} end
    return {kind=v.kind,style=out}
end
local function merge(v,kind,base)
    local out=Model.clone(base or {})
    local source=" "..fields(v.kind).." "
    for key in fields(kind):gmatch("%S+") do
        if source:find(" "..key.." ",1,true) then out[key]=Model.clone(v.style[key]) end
    end
    out.r,out.g,out.b,out.a,out.alpha,out.color=nil,nil,nil,nil,nil,nil
    if text[kind] then
        out.ink=Model.clone(v.style.ink or v.style.color)
        if kind=="note" and v.kind=="text" and not out.background then out.background={r=0,g=0,b=0,a=0} end
    else
        out.stroke=nil;out.color=Model.clone(v.style.ink or v.style.color)
    end
    return out
end
local kinds={number="note",callout="note",guideList="note",bracketNote="note",verticalShop="text"}
local layouts={guideList="list",bracketNote="columns",verticalShop="vertical"}
function Styles.creationKind(tool) return kinds[tool] or tool end
local function setLayout(style,tool)
    style.layout=layouts[tool]
    style.bracket=tool=="bracketNote" and "both" or nil
    if style.layout~="list" then style.titleSize,style.titleInk=nil,nil end
    if style.layout~="columns" and style.layout~="vertical" then style.columnGap=nil end
end
function Styles.creation(s,tool,defaultStyle)
    local kind=Styles.creationKind(tool)
    local out=defaultStyle
    if s.drawSample and fields(kind) then out=merge(s.drawSample,kind,defaultStyle) end
    if text[kind] then
        if out==defaultStyle then out=Model.clone(defaultStyle or {}) end
        if layouts[tool] or tool=="number" or s.drawSample then out.lineColors=nil end
        out.fontSize=out.fontSize or (defaultStyle and defaultStyle.fontSize)
        -- A text sample with no fontId explicitly asks for the game font.
        -- Snapshot only the committed default for newly authored text.
        if not out.fontId and not (s.drawSample and text[s.drawSample.kind]) then
            local face=Theme.getCanvasFont()
            if face~="native" then out.fontId,out.fontVersion=face,1 end
        end
        if layouts[tool] or tool=="number" then setLayout(out,tool) end
    end
    return out
end
-- A manual size overrides a picked stroke until the next preset is chosen.
function Styles.pencilWidth(s)
    return s.pencilWidth or (s.drawSample and s.drawSample.style.width) or (s.style and s.style.width) or 2
end
local function same(a,b)
    if a==b then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    for k,v in pairs(a) do if not same(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
function Styles.apply(c,v)
    if c.gesture or not valid(v) or c:selectionCount()==0 then return false end
    local doc,n,changed=c.doc,0,0
    local candidate={}
    for k,x in pairs(doc) do candidate[k]=x end
    candidate.items=Json.array({});candidate.revision=doc.revision+1
    for i,item in ipairs(doc.items) do
        local nextItem=item
        if c:isSelected(item.id) then
            if not c:canEditItem(item) then return false end
            n=n+1
            local nextStyle=merge(v,item.kind,item.style)
            if item.numbered then setLayout(nextStyle,"number") end
            if not same(nextStyle,item.style) then
                nextItem={}
                for k,x in pairs(item) do nextItem[k]=x end
                nextItem.style=nextStyle
                nextItem.revision=candidate.revision;changed=changed+1
            end
        end
        candidate.items[i]=nextItem
    end
    if n~=c:selectionCount() then return false end
    if changed==0 then return true,0 end
    if not Model.checkEdit(candidate) then return false end
    local before=c:snapshot()
    doc.items,doc.revision=candidate.items,candidate.revision
    c:recordSnapshot(before)
    return true,changed
end

-- Each local slot alternates files. A short write cannot erase its last good value.
local function path(i,j) return "canvas/styles_v1_"..i.."_"..j..".json" end
local function read(store,name)
    local exists=store:exists(name)
    if exists==false then return false end
    if exists~=true then error("inspect") end
    local r=store:reader(name)
    local ok,line,tail=pcall(function() return r:readLine(),r:readLine() end)
    if r:close()==false or not ok then error("read") end
    if tail or type(line)~="string" or #line>Styles.MAX_CHARS then return "" end
    return line
end
local function inspect(i)
    if i~=1 and i~=2 and i~=3 then error("slot") end
    local store=getModStorage()
    local best={generation=0,side=2}
    local present=false
    for j=1,2 do
        local raw=read(store,path(i,j))
        if raw then
            present=true
            local t=Json.decode(raw,{maxDepth=8,maxLength=Styles.MAX_CHARS})
            if type(t)=="table" then
                if not Model.formatFor(t.version) then error("unsupported slot") end
                for k in pairs(t) do
                    if k~="version" and k~="generation" and k~="sample" then error("unsupported slot field") end
                end
            end
            if type(t)=="table" and type(t.generation)=="number" and t.generation>=1 and
                t.generation<=Model.MAX_REVISION and t.generation==math.floor(t.generation) and valid(t.sample)
                and t.version==Model.itemVersion(t.sample) then
                if t.generation==best.generation then error("ambiguous") end
                if t.generation>best.generation then best={generation=t.generation,side=j,sample=t.sample,raw=raw} end
            elseif type(t)=="table" then error("invalid slot") end
        end
    end
    if present and not best.sample then error("invalid") end
    if best.sample then best.sample.style.lineColors=nil end
    return best,store
end
function Styles.load(i)
    local ok,slot=pcall(inspect,i)
    if ok then return slot end
end
local function save(i,v,expected)
    if not valid(v) then return false end
    if v.style.lineColors then v=Model.clone(v);v.style.lineColors=nil end
    local slot,store=inspect(i)
    if slot.raw~=expected or slot.generation>=Model.MAX_REVISION then return false end
    local raw=Json.encode({version=Model.itemVersion(v),generation=slot.generation+1,sample=v})
    if not raw or #raw>Styles.MAX_CHARS then return false end
    local name=path(i,3-slot.side)
    local w=store:writer(name)
    local wrote,res=pcall(w.write,w,raw)
    local closed,result=pcall(w.close,w)
    local checked,actual=pcall(read,store,name)
    if not wrote or res==false or not closed or result==false or not checked or actual~=raw then
        if store.delete and (not checked or actual==raw or actual==raw:sub(1,#(actual or ""))) then pcall(store.delete,store,name) end
        return false
    end
    return true
end
function Styles.save(i,v,expected)
    local ok,result=pcall(save,i,v,expected)
    return ok and result==true
end
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local uiText=require("CML_GlyphFallback").translate
local function tr(k) return uiText("UI_CML_CanvasStyles_"..k) end
local function describe(v)
    if not v then return tr("Empty") end
    return uiText("UI_CML_BoardBar_"..v.kind).."   "..Style.hex(v.style.ink or v.style.color)
end
local function close(p)
    if p.bar.popup~=p then return end
    Layout.dismissButtonHints(p.buttons);p:releasePopup()
    p.bar.popup=nil;p:setVisible(false);p.bar.map:removeChild(p)
end
local function refresh(p)
    local s,b=p.bar.state,p.buttons
    local n=s.controller:selectionCount()
    local active=s.styleSample~=nil
    b.Sample:setEnable(n==1);b.Apply:setEnable(active and n>0)
    b.Draw:setEnable(active);b.Reset:setEnable(s.drawSample~=nil)
    for i=1,3 do
        local slot=p.slots[i]
        b["Load"..i]:setEnable(slot~=nil and slot.sample~=nil)
        b["Save"..i]:setEnable(active and slot~=nil)
    end
    b.Confirm:setEnable(p.pending~=nil)
end
local function action(p,b)
    local bar,key=p.bar,b.key
    local s=bar.state
    if bar.popup~=p or bar.map._cmlCanvasToolbar~=bar or p.buttons[key]~=b or p.dragging or s.modal or
        s.controller~=p.controller or s.controller.gesture or b.enable==false or b.enabled==false or
        (s.validateContext and not s:validateContext()) or bar.popup~=p then return end
    local pending=p.pending
    p.pending,p.message=nil,nil
    if key=="Done" then close(p);return
    elseif key=="Sample" then
        local sample=Styles.sample(s.controller)
        if sample then s.styleSample=sample;p.message=tr("Sampled") else p.message=tr("Unavailable") end
    elseif key=="Apply" then
        local ok,n=Styles.apply(s.controller,s.styleSample)
        if ok then close(p);if n>0 then s:changed() end;return end
        p.message=tr("Unavailable")
    elseif key=="Draw" and s.styleSample then
        s.drawSample=Model.clone(s.styleSample)
        if s.drawSample.style.width then s.pencilWidth=nil end
        close(p);return
    elseif key=="Reset" then s.drawSample=nil;s.pencilWidth=nil
    else
        local i=tonumber(key:sub(-1))
        if key=="Confirm" then i=pending end
        local slot=p.slots[i]
        if slot and key=="Load"..i and slot.sample then s.styleSample=Model.clone(slot.sample)
        elseif slot and s.styleSample then
            if slot.sample and key~="Confirm" then p.pending=i;p.message=tr("Replace").." "..i.."?"
            else
                local ok=Styles.save(i,s.styleSample,slot.raw)
                p.slots[i]=Styles.load(i)
                p.message=tr(ok and "Saved" or "Failed")
            end
        end
    end
    refresh(p)
end
local function layout(p)
    Layout.dismissButtonHints(p.buttons)
    for _,b in pairs(p.buttons) do p:removeChild(b) end
    p.buttons={}
    local fh=Layout.getFontHeight(UIFont.Small)
    local width=math.min(670,(Layout.canvasPanelRoom(p.bar.map,fh)))
    local step=math.min(math.max(36,fh+16,Theme.density().controlHeight+4),math.floor((p.bar.map.height-44-4*fh)/6))
    if width<320 or step<fh+6 then close(p);return end
    local top=3*fh+22
    p:popupBounds(width,top+6*step+fh+16)
    p.step,p.top,p.fh=step,top,fh
    local function button(key,x,y,w,title,role)
        local full=tr(title or key)
        local shown=Layout.truncateText(UIFont.Small,full,w-14)
        local b=ISButton:new(x,y,w,step-4,shown,p,action)
        b.key=key;b:initialise();Layout.captionHint(b,shown,full);Controls.paint(b,role or "flat")
        p:addChild(b);p.buttons[key]=b
    end
    local half=math.floor((width-28)/2)
    button("Sample",12,top,half);button("Apply",16+half,top,half,nil,"primary")
    button("Draw",12,top+step,half);button("Reset",16+half,top+step,half)
    local w=math.floor((width-28)/4)
    for i=1,3 do
        local y=top+step*(1+i)
        button("Load"..i,width-16-2*w,y,w,"Load");button("Save"..i,width-12-w,y,w,"Save")
    end
    local bottom=top+step*5+fh+6
    button("Confirm",12,bottom,half,nil,"primary");button("Done",16+half,bottom,half)
    refresh(p)
end
local function render(p)
    local s=p.bar.state
    if s.controller~=p.controller then close(p);return end
    local c=Theme.current().colors
    p:drawGrip()
    local function line(y,label,v,width)
        local x=12
        if v then
            local col=v.style.ink or v.style.color
            p:drawRect(x,y+2,12,p.fh-3,1,col.r,col.g,col.b);x=x+18
        end
        local str=Layout.truncateText(UIFont.Small,label,(width or p.width)-x-12)
        p:drawText(str,x,y,c.fgPrimary.r,c.fgPrimary.g,c.fgPrimary.b,1,UIFont.Small)
    end
    line(p.fh+12,tr("Current").."  "..describe(s.styleSample),s.styleSample)
    line(2*p.fh+16,tr("Drawing").."  "..(s.drawSample and describe(s.drawSample) or tr("Default")),s.drawSample)
    for i=1,3 do
        local slot=p.slots[i]
        line(p.top+(i+1)*p.step+math.floor((p.step-p.fh-4)/2),i.."   "..(slot and describe(slot.sample) or tr("Failed")),slot and slot.sample,p.width/2)
    end
    line(p.top+5*p.step,p.message or tr("Hint"))
end
local function swallow() return true end
function Styles.open(bar)
    if not bar or bar.popup or bar.map._cmlCanvasToolbar~=bar or bar.state.controller.gesture or bar.state.modal then return false end
    local p=ISPanel:new(0,0,1,1);p:initialise()
    p.bar,p.controller,p.buttons,p.slots=bar,bar.state.controller,{},{}
    for i=1,3 do p.slots[i]=Styles.load(i) end
    p.layout,p.render=layout,render
    p.onMouseDown,p.onMouseUp,p.onRightMouseDown,p.onRightMouseUp,p.onMouseWheel=swallow,swallow,swallow,swallow,swallow
    Controls.window(p);bar.makeMovable(p,"styles")
    bar.popup=p;bar.map:addChild(p);layout(p)
    if bar.popup~=p then return false end
    if p.bringToTop then p:bringToTop() end
    return true,p
end
return Styles
