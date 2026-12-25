-- The eyedropper never stores an item or a document reference.
local Model=require("CML_CanvasModel")
local Style=require("CML_Style")
local Json=require("CML_Json")
local Theme=require("CML_Theme")
local Presets=require("CML_CanvasPresets")
-- Room for 256 rows with full precision RGBA channels and font references.
local Styles={MAX_CHARS=128*1024}
local text={text=true,note=true}
local closed={rect=true,polygon=true,circle=true,ellipse=true,square=true,triangle=true,regular=true}
local paths={freehand=true,arrow=true,line=true,polyline=true}
local function fields(kind)
    if text[kind] then return "ink fontSize scale align stroke halo background backgroundBorder padding lineHeight wrapWidth fixedSize layout titleSize titleInk columnGap bracket fontId fontVersion lineSpacing letterSpacing paragraphSpacing opacity lineStyles shadow glow bold underline strike italic" end
    if kind=="icon" then return "ink scale fixedSize stroke halo shadow glow background backgroundBorder padding opacity tintMode flipX flipY" end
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
    elseif v.kind=="icon" then probe.kind,probe.x,probe.y,probe.symbolId="icon",0,0,"sample"
    else probe.kind,probe.cx,probe.cy,probe.r="circle",0,0,1 end
    local color=v.style[(text[v.kind] or v.kind=="icon") and "ink" or "color"]
    return type(color)=="table" and color.a~=nil and Model.validateItem(probe)
end
Styles.validSample=valid
function Styles.fromStyle(kind,style)
    if not fields(kind) then return nil end
    local s,out=style or {},{}
    for k in fields(kind):gmatch("%S+") do out[k]=Model.clone(s[k]) end
    local useInk=text[kind] or kind=="icon"
    local ink=(useInk and s.ink) or s.color or (not useInk and s.stroke)
    ink=type(ink)=="string" and Style.parseRGB(ink) or Model.clone(ink or {r=s.r or 1,g=s.g or 1,b=s.b or 1})
    if type(ink)~="table" then return nil end
    ink.a=ink.a or (type(s.color)=="table" and s.color.a) or s.a or s.alpha or 1
    out[useInk and "ink" or "color"]=ink
    if kind=="note" and not out.background then out.background={r=.1,g=.1,b=.1,a=.8} end
    local sample={kind=kind,style=out}
    if valid(sample) then return sample end
end
function Styles.sample(c)
    if c.gesture or c:selectionCount()~=1 then return nil end
    local v=c:selected()
    if v and Model.validateItem(v) then return Styles.fromStyle(v.kind,v.style) end
end
local function merge(v,kind,base)
    local out=Model.clone(base or {})
    local source=" "..fields(v.kind).." "
    if (kind=="icon")~=(v.kind=="icon") then source="" end
    for key in fields(kind):gmatch("%S+") do
        if source:find(" "..key.." ",1,true) then
            if not (kind=="icon" and (key=="scale" or key=="fixedSize") and v.style[key]==nil) then
                out[key]=Model.clone(v.style[key])
            end
        end
    end
    out.r,out.g,out.b,out.a,out.alpha,out.color=nil,nil,nil,nil,nil,nil
    if text[kind] or kind=="icon" then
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
function Styles.mergePreset(sample,kind,base,numbered)
    if not valid(sample) or not fields(kind) then return nil end
    local out=merge(sample,kind,base)
    if numbered then setLayout(out,"number") end
    return out
end
function Styles.creation(s,tool,defaultStyle)
    local kind=Styles.creationKind(tool)
    local out=defaultStyle
    if s.drawSample and fields(kind) then out=merge(s.drawSample,kind,defaultStyle) end
    if text[kind] then
        if out==defaultStyle then out=Model.clone(defaultStyle or {}) end
        out.lineColors=nil
        out.fontSize=out.fontSize or (defaultStyle and defaultStyle.fontSize)
        -- A text sample with no fontId explicitly asks for the game font.
        if not out.fontId and not (s.drawSample and text[s.drawSample.kind]) then
            out.fontId,out.fontVersion="@follow",1
        end
        if layouts[tool] or tool=="number" then setLayout(out,tool) end
    end
    return out
end
-- A manual size overrides a picked stroke until the next preset is chosen.
function Styles.pencilWidth(s)
    return s.pencilWidth or (s.drawSample and s.drawSample.style.width) or (s.style and s.style.width) or 2
end
-- The quick bar and new items must agree even after sampling a style.
local function swatch(v,a,fallback)
    local c=type(v)=="string" and Style.parseRGB(v) or v
    c=Model.clone(c or fallback or {r=1,g=1,b=1})
    c.a=c.a or a or 1
    return c
end
function Styles.quick(s,key)
    if s[key]~=nil then return Model.clone(s[key]) end
    local theme=Theme.getCanvasPalette and Theme.getCanvasPalette() or {}
    local sample=s.drawSample and s.drawSample.style
    local base=s.style or {}
    local kind=Styles.creationKind(s.tool)
    local shape=sample and closed[s.drawSample.kind]
    if key=="shapeFill" then
        if s.shapeFillColor then return s.shapeFillColor.a~=0 end
        if shape then return sample.fill~=nil and not (type(sample.fill)=="table" and sample.fill.a==0) end
        return (base.fill or theme.fill)~=nil
    end
    if key=="shapeWidth" then return (sample and sample.width) or base.width or 2 end
    if key=="nextTextSize" then
        return (sample and sample.fontSize) or base.fontSize or math.max(4,math.min(256,require("CML_TextLayout").getFontHeight(UIFont and UIFont.Small)))
    end
    if key=="shapeFillColor" then
        local style=shape and sample or base
        return swatch(style.fill,style.fillAlpha,theme.fill or {r=.96,g=.62,b=.04,a=.38})
    end
    local ink=sample and (sample.ink or sample.color)
    if key=="nextTextColor" then
        return swatch(ink or base.ink or base.color,base.a or base.alpha,kind=="note" and theme.noteInk or theme.ink)
    end
    if key=="iconColor" or key=="shapeStrokeColor" or key=="pencilColor" then
        return swatch(ink or base.color or (type(base.stroke)~="number" and base.stroke),base.a or base.alpha,theme.stroke)
    end
end
function Styles.clearQuick(s)
    s.namedPreset,s.namedPresetName,s.nextTextSize,s.nextTextColor=nil,nil,nil,nil
    s.shapeWidth,s.shapeFill,s.shapeFillColor,s.shapeStrokeColor=nil,nil,nil,nil
    s.pencilColor,s.pencilWidth,s.iconColor=nil,nil,nil
end
function Styles.applyDrawSample(s,sample,presetId,presetName)
    if not s or not valid(sample) then return false end
    local width=s.pencilWidth
    Styles.clearQuick(s)
    s.namedPreset,s.namedPresetName=presetId,presetName
    s.drawSample=Model.clone(sample)
    if not s.drawSample.style.width then s.pencilWidth=width end
    if sample.kind=="icon" and type(sample.style.scale)=="number" then
        s.iconScale=sample.style.scale
    end
    return true
end
function Styles.namedList(kind)
    local t=Presets.load()
    local names={}
    local wantIcon=kind=="icon"
    if wantIcon then
        for _,v in ipairs(Presets.builtins("icon")) do
            names[#names+1]={id=v.id,name=v.name,builtin=true}
        end
    end
    if t then
        for _,v in ipairs(t.items) do
            if (wantIcon and v.sample.kind=="icon") or (not wantIcon and text[v.sample.kind]) then
                names[#names+1]={id=v.id,name=v.name}
            end
        end
    end
    return names
end
function Styles.useNamed(s,id)
    if not s or s.pen or s.drag or (s.controller and s.controller.gesture) then return false end
    if s.namedPreset==id then
        s.drawSample=nil;Styles.clearQuick(s)
        return true
    end
    local v=Presets.findAny(Presets.load(),id)
    if not v then return false end
    if text[v.sample.kind] and layouts[s.tool] then s.tool=v.sample.kind end
    local namedLabel=(text[v.sample.kind] or v.sample.kind=="icon") and v.name or nil
    return Styles.applyDrawSample(s,v.sample,v.id,namedLabel)
end
function Styles.clearTemplate(s)
    if not s or s.pen or s.drag or (s.controller and s.controller.gesture) then return false end
    s.drawSample=nil
    Styles.clearQuick(s)
    return true
end
function Styles.saveFromInspector(w,kind,style,focus)
    if (not text[kind] and kind~="icon") or not w or w.presetDialog or w.picker or w.mapDrag or w.map._cmlCanvasProps~=w then return false end
    local sample=Styles.fromStyle(kind,style)
    if not sample then return false,"UI_CML_CanvasStyles_Unavailable" end
    return require("CML_CanvasPresetUI").open(w,sample,true,focus)
end
function Styles.currentText(s)
    local kind=Styles.creationKind(s.tool)
    if not text[kind] then return nil end
    local style=Styles.creation(s,s.tool,s.style)
    style.fontSize=Styles.quick(s,"nextTextSize")
    style.ink=Styles.quick(s,"nextTextColor")
    return Styles.fromStyle(kind,style)
end
function Styles.currentIcon(s)
    if not s or s.tool~="icon" then return nil end
    local style=Styles.creation(s,"icon",s.style)
    style=Model.clone(style or {})
    style.scale=s.iconScale or style.scale or 1
    style.ink=Styles.quick(s,"iconColor")
    return Styles.fromStyle("icon",style)
end
function Styles.saveTemplate(bar)
    local s=bar and bar.state
    local sample=s and (s.tool=="icon" and Styles.currentIcon(s) or Styles.currentText(s))
    if not sample or bar.popup then return false,"UI_CML_CanvasStyles_Unavailable" end
    return require("CML_CanvasPresetUI").open(bar,sample,false,true)
end
function Styles.override(s,tool,out)
    local kind=Styles.creationKind(tool)
    if text[kind] then
        if s.nextTextSize then out.fontSize=s.nextTextSize end
        if s.nextTextColor then out.ink=Model.clone(s.nextTextColor) end
    elseif closed[kind] then
        if s.shapeWidth then out.width=s.shapeWidth end
        if s.shapeStrokeColor then out.color=Model.clone(s.shapeStrokeColor) end
        if s.shapeFill==false then out.fill,out.fillAlpha=nil,nil
        elseif s.shapeFillColor or (s.shapeFill==true and not out.fill) then
            out.fill,out.fillAlpha=Styles.quick(s,"shapeFillColor"),nil
        end
    end
    return out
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
local buttonIcons={Sample="select",Apply="check",Draw="pencil",Reset="refresh",Load="copy",Save="save",
    Named="tag",MapPick="eyedropper",Confirm="check",Done="close"}
function Styles.summaryEffects(v)
    if not v or type(v.style)~="table" then return "" end
    local s,parts=v.style,{}
    if type(s.stroke)=="number" and s.stroke>0 then parts[#parts+1]=tr("FxStroke")..tostring(math.floor(s.stroke*10+.5)/10) end
    if type(s.shadow)=="table" and (s.shadow.strength or 0)>0 then parts[#parts+1]=tr("FxShadow") end
    if type(s.glow)=="table" and (s.glow.strength or 0)>0 then parts[#parts+1]=tr("FxGlow") end
    if s.background or s.backgroundBorder then parts[#parts+1]=tr("FxCard") end
    if s.flipX or s.flipY then parts[#parts+1]=tr("FxFlip") end
    if #parts==0 then return "" end
    return "  /  "..table.concat(parts," + ")
end
local function describe(v)
    if not v then return tr("Empty") end
    return uiText("UI_CML_BoardBar_"..v.kind).."   "..Style.hex(v.style.ink or v.style.color)..Styles.summaryEffects(v)
end
local function close(p)
    if p.bar.popup~=p then return end
    Layout.dismissButtonHints(p.buttons);p:releasePopup()
    p.bar.popup=nil;p:setVisible(false);p.bar.map:removeChild(p)
end
function Styles.startMapPick(bar,reopen)
    if not bar or not bar.state or bar.map._cmlCanvasToolbar~=bar then return false end
    if bar.state.controller.gesture or bar.state.modal or bar.state.pen then return false end
    if bar.popup and (bar.popup.kind=="styles" or bar.popup.namedLibrary) then bar.popup:closePanel() end
    if bar.state.stylePick and not reopen then
        bar.state.stylePick,bar.state.stylePickHover,bar.state.stylePickBox=nil,nil,nil
        bar.state.statusKey="UI_CML_CanvasStyles_PickCancelled"
        return true
    end
    bar.state.stylePick={reopen=reopen==true and "styles" or reopen}
    bar.state.stylePickHover,bar.state.stylePickBox=nil,nil
    bar.state.statusKey="UI_CML_CanvasStyles_PickHint"
    return true
end
local function refresh(p)
    local s,b=p.bar.state,p.buttons
    local n=s.controller:selectionCount()
    local active=s.styleSample~=nil
    b.Sample:setEnable(n==1);b.Apply:setEnable(active and n>0)
    b.Draw:setEnable(active);b.Reset:setEnable(s.drawSample~=nil)
    if b.MapPick then b.MapPick:setEnable(true) end
    for i=1,3 do
        local slot=p.slots[i]
        b["Load"..i]:setEnable(slot~=nil and slot.sample~=nil)
        b["Save"..i]:setEnable(active and slot~=nil)
    end
    if b.Confirm then b.Confirm:setEnable(p.pending~=nil) end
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
    elseif key=="MapPick" then
        close(p)
        return Styles.startMapPick(bar,true)
    elseif key=="Named" then
        local current=s.tool=="icon" and Styles.currentIcon(s) or Styles.currentText(s)
        local source=s.styleSample or Styles.sample(s.controller) or current or s.drawSample
        require("CML_CanvasPresetUI").open(p,source,false)
        return
    elseif key=="Sample" then
        local sample=Styles.sample(s.controller)
        if sample then s.styleSample=sample;p.message=tr("Sampled") else p.message=tr("Unavailable") end
    elseif key=="Apply" then
        local ok,n=Styles.apply(s.controller,s.styleSample)
        if ok then close(p);if n>0 then s:changed() end;return end
        p.message=tr("Unavailable")
    elseif key=="Draw" and s.styleSample then
        Styles.applyDrawSample(s,s.styleSample)
        close(p);return
    elseif key=="Reset" then s.drawSample=nil;Styles.clearQuick(s)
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
        local icon=buttonIcons[title or key] or buttonIcons[key]
        local full=tr(title or key)
        local shown=Layout.truncateText(UIFont.Small,full,w-(icon and 32 or 14))
        local b=ISButton:new(x,y,w,step-4,shown,p,action)
        b.key=key;b:initialise();Layout.captionHint(b,shown,full);Controls.paint(b,role or "flat",icon and {icon=icon} or nil)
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
    local quarter=math.floor((width-40)/4)
    button("Named",12,bottom,quarter,nil,"selected")
    button("MapPick",16+quarter,bottom,quarter,nil,"flat")
    button("Confirm",20+2*quarter,bottom,quarter,nil,"primary")
    button("Done",24+3*quarter,bottom,quarter)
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
            if v.style.background and p.drawRect then
                local bg=v.style.background
                p:drawRect(x-1,y+1,14,p.fh-1,math.max(.4,bg.a or .8),bg.r or .1,bg.g or .1,bg.b or .1)
            end
            p:drawRect(x,y+2,12,p.fh-3,1,col.r,col.g,col.b)
            if type(v.style.stroke)=="number" and v.style.stroke>0 and type(v.style.halo)=="table" and p.drawRectBorder then
                local h=v.style.halo
                p:drawRectBorder(x-1,y+1,14,p.fh-1,1,h.r or 1,h.g or 1,h.b or 1)
            end
            x=x+18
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
