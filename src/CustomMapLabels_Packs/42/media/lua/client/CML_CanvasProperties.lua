local uiText=require("CML_GlyphFallback").translate
-- Modal property editor. All widgets edit a private draft, committed once.
local Model=require("CML_CanvasModel")
local Geometry=require("CML_CanvasGeometry")
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
local Layout=require("CML_Packs_UIUtil")
local CanvasText=require("CML_CanvasText")
local Style=require("CML_Style")
local Picker=require("CML_CanvasColor")
local Props={}
local function tr(k) return uiText("UI_CML_CanvasProps_"..k) end
local function hex(c,alpha)
    if not c then return "" end
    local rgb=type(c)=="string" and c or Style.hex(c)
    local a=type(c)=="table" and c.a or alpha
    if a then return rgb..string.format("%02X",math.floor(a*255+.5)) end
    return rgb
end
local function primary(s,isText)
    local color=(isText and s.ink) or s.color or (not isText and s.stroke) or {r=s.r or 1,g=s.g or 1,b=s.b or 1}
    local alpha=(type(color)=="table" and color.a) or (type(s.color)=="table" and s.color.a) or s.a or s.alpha
    return color,alpha
end
-- Hex fields only display eight bits per channel. Keep the original values
-- for unchanged channels, including an alpha omitted during an RGB edit.
local function parseColor(value,old,alpha,inherited,restore)
    local rgb,a=value:match("^%s*(#?%x%x%x%x%x%x)(%x%x)%s*$")
    local c=Style.parseRGB(rgb or value)
    if not c then return nil end
    if type(old)=="table" then
        for _,k in ipairs({"r","g","b"}) do
            if c[k]==math.floor(old[k]*255+.5)/255 then c[k]=old[k] end
        end
        alpha=old.a or alpha
    end
    c.a=alpha
    -- Clearing a note background or outline stores transparent black.
    -- A subsequent RGB edit enables it again. Explicit AA always wins.
    if restore and not a and alpha==0 and type(old)=="table" and old.r==0 and old.g==0 and old.b==0 then
        c.a=inherited
    end
    local shown=alpha or inherited
    if a and (not shown or tonumber(a,16)~=math.floor(shown*255+.5)) then c.a=tonumber(a,16)/255 end
    return c
end
local function raw(box)
    if box.getInternalText then return box:getInternalText() end
    return box:getText()
end
local function finish(w,changed)
    local ui=w.map
    if ui._cmlCanvasProps~=w then return end
    Picker.close(w)
    w.preview=nil
    w:releasePopup()
    Layout.dismissButtonHints(w.buttons)
    ui._cmlCanvasProps=nil
    for _,box in pairs(w.boxes) do box:unfocus() end
    w:setVisible(false)
    ui:removeChild(w)
    if w.onClose then w.onClose(changed) end
end
function Props.close(ui)
    if ui and ui._cmlCanvasProps then finish(ui._cmlCanvasProps,false) end
end
function Props.isOpen(ui) return ui~=nil and ui._cmlCanvasProps~=nil end
function Props.key(ui,key,release)
    if not Props.isOpen(ui) then return false end
    if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) and not release then
        if ui._cmlCanvasProps.picker then Picker.close(ui._cmlCanvasProps) else Props.close(ui) end
    end
    return true
end
local function bounds(b,x,y,width,height)
    b:setX(x);b:setY(y);b:setWidth(width);b:setHeight(height)
end
local function button(w,parent,key,label,x,y,width,role,action)
    local full=tr(label)
    local shown=Layout.truncateText(UIFont.Small,full,width-14)
    if w.buttons[key] then
        local b=w.buttons[key]
        bounds(b,x,y,width,w.rh-4)
        b:setTitle(shown)
        Layout.captionHint(b,shown,full)
        return b
    end
    local b=ISButton:new(x,y,width,w.rh-4,shown,w,action)
    b:initialise()
    Layout.captionHint(b,shown,full)
    Controls.paint(b,role or "flat")
    parent:addChild(b)
    w.buttons[key]=b
    return b
end
local function label(w,value,y,maxWidth)
    w.labels[#w.labels+1]={text=Layout.truncateText(UIFont.Small,value,maxWidth),y=y}
end
-- Reuse the native entries when toggling a section. Hidden controls keep
-- their initial value and their edited text, but cannot receive focus.
local function fieldVisible(w,control)
    if not control or not w.section then return end
    local open=w.sections[w.section]==true
    if not open then
        if control.unfocus then control:unfocus() end
        -- B42 may still include hidden children in content measurements.
        if control.setY then control:setY(0) end
    end
    if control.setVisible then control:setVisible(open) end
end
local function entry(w,key,title,value,rows)
    local y,x=w.nextY,w.split
    local stacked=Layout.measureTextWidth(UIFont.Small,title)>x-6
    if rows or stacked then
        label(w,title,y,w.inner)
        x,y=0,y+w.fh+5
    else label(w,title,y+4,x-6) end
    local h=(rows or 1)*w.rh-5
    local color=key=="color" or key=="lineColors" or key=="halo" or key=="background" or key=="fill"
    local width=w.inner-x-(color and w.rh+6 or 0)
    if w.boxes[key] then
        bounds(w.boxes[key],x,y,width,h)
        if color then bounds(w.buttons["pick_"..key],w.inner-w.rh,y,w.rh,w.rh-4) end
        w.nextY=y+h+6
        fieldVisible(w,w.boxes[key])
        if color then fieldVisible(w,w.buttons["pick_"..key]) end
        return w.boxes[key]
    end
    local shown=tostring(value or "")
    -- The untouched model is authoritative. Compact the formatted display
    -- without quantizing a size when editing another field or its color.
    if type(value)=="number" and (key=="fontSize" or key=="scale" or key=="width") then
        shown=string.format("%.2f",value):gsub("0+$",""):gsub("%.$","")
    end
    local box=ISTextEntryBox:new(shown,x,y,width,h)
    box:initialise()
    box:instantiate()
    if rows then
        box:setMultipleLine(true)
        box:setMaxLines(key=="points" and 256 or 4096)
        box:setMaxTextLength(key=="points" and 32768 or 4096)
        box:setText(value or "")
    end
    -- Vanilla consumes the wheel even when the entry cannot scroll.
    local wheel=box.onMouseWheel
    function box:onMouseWheel(d)
        if w.picker or w.map._cmlCanvasProps~=w then return true end
        if rows and wheel and self.getYScroll then
            local before=self:getYScroll()
            wheel(self,d)
            if self:getYScroll()~=before then return true end
        end
        return w.body:onMouseWheel(d)
    end
    box.onOtherKey=function(_,keyCode)
        if w.map._cmlCanvasProps~=w then return end
        -- Core consumes the release after dispatching a text-entry ESC.
        Props.key(w.map,keyCode,false)
    end
    w.body:addChild(box)
    w.nextY=y+h+6
    w.boxes[key]=box
    box.initial=raw(box)
    if color then Picker.swatch(w,key,title,w.inner-w.rh,y,button,raw,parseColor,tr) end
    fieldVisible(w,box)
    if color then fieldVisible(w,w.buttons["pick_"..key]) end
    return box
end
local function cycle(w,key,title,initial,values)
    label(w,tr(title),w.nextY+4,w.split-6)
    local i=1
    for j,v in ipairs(values) do if v==initial then i=j end end
    if not w.buttons[key] then w.choices[key],w.initial[key]=initial,initial end
    button(w,w.body,key,w.choices[key],w.split,w.nextY,w.inner-w.split,"flat",function(_,b)
        i=i%#values+1
        w.choices[key]=values[i]
        local full=tr(values[i])
        local shown=Layout.truncateText(UIFont.Small,full,w.inner-w.split-14)
        b:setTitle(shown)
        Layout.captionHint(b,shown,full)
    end)
    fieldVisible(w,w.buttons[key])
    w.nextY=w.nextY+w.rh+1
end
local function readPoints(input)
    local ps={}
    for line in input:gmatch("[^\r\n]+") do
        local x,y=line:match("^%s*([^,]+),([^,]+)%s*$")
        if not tonumber(x) or not tonumber(y) then return nil end
        ps[#ps+1]={x=tonumber(x),y=tonumber(y)}
    end
    return ps
end
-- Match hard lines only, taking duplicate lines in their original order.
-- Pair remaining edits in sequence so renaming a line retains its color.
local function alignColors(before,after,style)
    local old=CanvasText.parse(before)
    local new=CanvasText.parse(after)
    local queues,used,source={},{},{}
    for i,line in ipairs(old) do
        local q=queues[line] or {next=1}
        queues[line]=q
        q[#q+1]=i
    end
    for i,line in ipairs(new) do
        local q=queues[line]
        if q and q[q.next] then
            source[i]=q[q.next]
            used[source[i]]=true
            q.next=q.next+1
        end
    end
    local result,nextOld,last={},1,0
    local ink=primary(style,true)
    for i=1,#new do
        if not source[i] then
            while used[nextOld] do nextOld=nextOld+1 end
            if nextOld<=#old then source[i]=nextOld;nextOld=nextOld+1 end
        end
        local c=source[i] and style.lineColors[source[i]]
        if c then
            if i>256 then return false end
            -- The model requires a dense list. New gaps use the current ink.
            for j=last+1,i-1 do result[j]=Model.clone(ink) end
            result[i],last=c,i
        end
    end
    style.lineColors=last>0 and result or nil
    return true
end
local function readChanges(w,preview)
    local item={}
    for k,v in pairs(w.original) do item[k]=v end
    item.style=Model.clone(item.style)
    local style=item.style or {}
    local changed=false
    local coord={x=true,y=true,x1=true,y1=true,x2=true,y2=true,cx=true,cy=true,r=true,rx=true,ry=true}
    local anchor={}
    for k,box in pairs(w.boxes) do
        local v=preview and preview[k] or raw(box)
        if v~=box.initial then
            changed=true
            if k=="text" then item.text=v
            elseif k=="points" then
                item.points=readPoints(v)
                if not item.points then return nil end
            elseif k=="lineColors" then
                local list={}
                for token in v:gmatch("%S+") do
                    local c=parseColor(token,style.lineColors and style.lineColors[#list+1])
                    if not c then return nil end
                    list[#list+1]=c
                end
                style.lineColors=#list>0 and list or nil
            elseif k=="color" or k=="fill" or k=="halo" or k=="background" then
                local old,alpha,inherited=style[k],nil,nil
                if k=="color" then old,alpha=primary(style,w.isText)
                elseif k=="fill" and old then
                    local _,inkAlpha=primary(w.original.style,false)
                    inherited=style.fillAlpha or (inkAlpha or 1)*.25
                elseif k=="halo" then inherited=.9
                elseif k=="background" then inherited=.8 end
                local c=parseColor(v,old,alpha,inherited,k=="halo" or k=="background")
                if not c and (k=="color" or v:find("%S")) then return nil end
                if k=="color" then
                    style.r,style.g,style.b,style.a,style.alpha,style.color=nil,nil,nil,nil,nil,nil
                    if w.isText then style.ink=c else style.stroke=c end
                elseif not c and ((k=="background" and item.kind=="note") or k=="halo") then
                    style[k]={r=0,g=0,b=0,a=0}
                else style[k]=c end
            elseif k=="wrapWidth" and not v:find("%S") then style[k]=nil
            else
                local n=tonumber(v)
                if not n or n~=n or math.abs(n)==math.huge then return nil end
                if k=="anchorX" or k=="anchorY" then anchor[k]=n
                elseif coord[k] then item[k]=n
                else style[k]=n end
            end
        end
    end
    if w.isText and style.lineColors and item.text~=w.original.text
        and not (preview and preview.lineColors) and raw(w.boxes.lineColors)==w.boxes.lineColors.initial then
        if not alignColors(w.original.text,item.text,style) then return nil end
    end
    if anchor.anchorX or anchor.anchorY then
        item.points=Model.clone(item.points)
        local p=item.points[1]
        if not p then return nil end
        Geometry.translate(item,(anchor.anchorX or p.x)-p.x,(anchor.anchorY or p.y)-p.y)
    end
    for k,v in pairs(w.choices) do
        if v~=w.initial[k] then
            changed=true
            if k=="visible" then style.visible=v=="shown"
            elseif k=="sizeMode" then style.fixedSize=v=="screenSize" or nil
            else style[k]=v end
        end
    end
    if changed then item.style=style end
    return item,changed
end
local function sameSelection(c,ids)
    local current=c:selectionIds()
    if #current~=#ids then return false end
    for i,id in ipairs(ids) do if current[i]~=id then return false end end
    return true
end
local function submitBatch(w,action)
    local c=w.controller
    local previous=w.confirm
    w.confirm=nil
    if not sameSelection(c,w.ids) then w.status=tr("Unavailable");return end
    local patch,values,changed={style={}},{},false
    for key,box in pairs(w.boxes) do
        local v=raw(box)
        values[key]=v
        if v:find("%S") then
            changed=true
            if action~="Apply" then w.status=tr("Pending");return end
            if key=="color" then
                patch.style.color=parseColor(v)
                if not patch.style.color then w.status=tr("Invalid");return end
            else
                local n=tonumber(v)
                if not n or n~=n or math.abs(n)==math.huge or (key=="scale" and n<=0) then
                    w.status=tr("Invalid");return
                end
                if key=="dx" or key=="dy" or key=="scale" then patch[key]=n
                else patch.style[key]=n end
            end
        end
    end
    if action=="Apply" and not changed then finish(w,false);return end
    if action=="Apply" or action=="Delete" then
        local confirmed=previous and previous.action==action
        for key,v in pairs(values) do if confirmed and previous.values[key]~=v then confirmed=false end end
        if not confirmed then
            w.confirm={action=action,values=values}
            w.status=tr(action=="Apply" and "BatchApplyConfirm" or "BatchDeleteConfirm")
            return
        end
    end
    local ok
    if action=="Apply" then ok=c:batchEdit(patch)
    elseif action=="Delete" then ok=c:batchDelete()
    elseif action=="Duplicate" then ok=c:batchDuplicate(2,2)
    elseif action=="Front" or action=="Back" then ok=c:batchReorder(action=="Front") end
    if ok then finish(w,c.doc.revision~=w.revision) else w.status=tr("Invalid") end
end
local function submit(w,action)
    if w.picker or w.map._cmlCanvasProps~=w or (w.validate and not w.validate()) then return end
    local c=w.controller
    if c.doc~=w.sourceDoc or c.doc.revision~=w.revision or
        (not w.draft and (c.selectedId~=w.original.id or (not w.ids and c:selectionCount()~=1))) then
        w.confirm=nil
        w.status=tr("Unavailable")
        return
    end
    if w.ids then submitBatch(w,action);return end
    local item,changed=readChanges(w)
    if not item then w.status=tr("Invalid") return end
    local ok
    if action=="Apply" then
        if w.draft then ok=c:create(item)
        elseif changed then
            item.id,item.kind,item.layerId,item.revision=nil,nil,nil,nil
            item.locked,item.groupId=nil,nil
            ok=c:updateSelected(item)
        else finish(w,false) return end
    elseif changed then w.status=tr("Pending") return
    elseif action=="Duplicate" then ok=c:duplicate(2,2)
    elseif action=="Delete" then ok=c:deleteSelected()
    elseif action=="Front" or action=="Back" then ok=c:reorder(action=="Front") end
    if ok then finish(w,true) else w.status=tr("Invalid") end
end
local function startSection(w,key)
    local open=w.sections[key]==true
    local b=button(w,w.body,"fold"..key,(open and "Less" or "More")..key,
        0,w.nextY,w.inner,"flat",function() w:toggleSection(key) end)
    Controls.paint(b,open and "selected" or "flat")
    w.nextY=w.nextY+w.rh+1
    w.section,w.sectionY,w.sectionLabels=key,w.nextY,#w.labels
end
local function endSection(w)
    if not w.sections[w.section] then
        w.nextY=w.sectionY
        for i=#w.labels,w.sectionLabels+1,-1 do w.labels[i]=nil end
    end
    w.section=nil
end
local function buildSingle(w)
    local item=w.original
    local s=item.style or {}
    local function field(key,title,v,rows) entry(w,key,tr(title),v,rows) end
    if w.isText then field("text","Text",item.text,3) end
    local ink,alpha=primary(s,w.isText)
    field("color",w.isText and "WholeText" or "Color",hex(ink,alpha))
    if w.isText then
        cycle(w,"sizeMode","SizeMode",s.fixedSize and "screenSize" or "mapSize",{"mapSize","screenSize"})
        local list={}
        for i,c in ipairs(s.lineColors or {}) do list[i]=hex(c) end
        field("fontSize","FontSize",s.fontSize or w.fh)
        field("scale","Scale",s.scale or 1)
        field("lineColors","LineColors",table.concat(list," "),2)
        startSection(w,"TextStyle")
        cycle(w,"align","Align",s.align or "left",{"left","center","right"})
        field("wrapWidth","Wrap",s.wrapWidth)
        field("stroke","Stroke",s.stroke or 0)
        field("halo","Halo",hex(s.halo or "#000000",.9))
        field("background","Background",hex(s.background or (item.kind=="note" and "#1A1A1A"),.8))
        field("padding","Padding",s.padding or 4)
        endSection(w)
    else
        field("width","Width",s.width or 2)
        local d=type(s.dash)=="table" and "custom" or s.dash or "solid"
        local options={"solid","dashed","dotted"}
        if d=="custom" then options[4]=d end
        cycle(w,"dash","Dash",d,options)
        field("dashPhase","Phase",s.dashPhase or 0)
        if item.kind=="arrow" then cycle(w,"arrow","Arrow",s.arrow or "end",{"end","both","start"}) end
        if item.kind=="freehand" then field("smoothing","Smoothing",s.smoothing or 0) end
        if item.kind=="rect" or item.kind=="polygon" or item.kind=="circle" or item.kind=="ellipse" then
            field("fill","Fill",hex(s.fill,s.fillAlpha or (alpha or 1)*.25))
        end
    end
    startSection(w,"Range")
    cycle(w,"visible","Visibility",s.visible==false and "hidden" or "shown",{"shown","hidden"})
    field("minZoom","MinZoom",s.minZoom or 0)
    field("maxZoom","MaxZoom",s.maxZoom or 24)
    endSection(w)
    startSection(w,"Position")
    if item.points then
        if item.kind=="freehand" or #item.points>256 then
            entry(w,"anchorX",tr("X"),item.points[1].x)
            entry(w,"anchorY",tr("Y"),item.points[1].y)
        else
            local list={}
            for i,p in ipairs(item.points) do list[i]=tostring(p.x)..","..tostring(p.y) end
            field("points","Points",table.concat(list,"\n"),4)
        end
    elseif item.cx then
        field("cx","CenterX",item.cx)
        field("cy","CenterY",item.cy)
        if item.r then field("r","Radius",item.r)
        else field("rx","RadiusX",item.rx) field("ry","RadiusY",item.ry) end
    else
        for _,k in ipairs({"x","y","x1","y1","x2","y2"}) do
            if item[k] then field(k,string.upper(k),item[k]) end
        end
    end
    endSection(w)
end
local function buildForm(w)
    if w.ids then
        entry(w,"dx",tr("BatchMoveX"))
        entry(w,"dy",tr("BatchMoveY"))
        entry(w,"scale",tr("BatchScale"))
        entry(w,"color",tr("Color"))
        if w.hasShape then entry(w,"width",tr("Width")) end
        entry(w,"minZoom",tr("MinZoom"))
        entry(w,"maxZoom",tr("MaxZoom"))
    else buildSingle(w) end
    if not w.draft then
        local half=math.floor((w.inner-6)/2)
        for i,action in ipairs({"Duplicate","Delete","Front","Back"}) do
            local name=action
            button(w,w.body,name,name,(i-1)%2*(half+6),w.nextY,half,name=="Delete" and "danger" or "flat",function() submit(w,name) end)
            if i%2==0 then w.nextY=w.nextY+w.rh end
        end
    end
    w.body:contentHeight(w.nextY+4)
end
-- Keep a centered mark clear of the form where there is space. Never pan
-- the map on the player's behalf, or chase a mark while it is being edited.
local function panelX(ui,item,width)
    local center=math.floor((ui.width-width)/2)
    if not ui.mapAPI or not ui.mapAPI.worldToUIX then return center end
    local a,b,x,y=Geometry.bounds(item)
    if not a then return center end
    local ok,px=pcall(function() return ui.mapAPI:worldToUIX((a+x)*.5,(b+y)*.5) end)
    if not ok or type(px)~="number" or px<0 or px>ui.width then return center end
    local gap=12
    if px>=ui.width*.5 and width+gap*2<=px then return gap end
    if ui.width-width-gap*2>=px then return ui.width-width-gap end
    return center
end
function Props.open(ui,c,onClose,draft)
    if not ui or not c or Props.isOpen(ui) or c.gesture then return false,"UI_CML_CanvasProps_Unavailable" end
    local item=draft or c:selected()
    if not item or item.locked or not c:editable(item.layerId or c.activeLayerId) then return false,"UI_CML_CanvasProps_Unavailable" end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local fh=Layout.getFontHeight(UIFont.Small)
    local rh=math.max(fh+13,Theme.density().controlHeight+4)
    local function dimensions()
        local maxW,preferred=Layout.canvasPanelRoom(ui,fh)
        local width=math.min(maxW,math.max(440,fh*25))
        if ui.width>=1000 then width=math.min(width,math.floor(ui.width*.5)-24) end
        local height=math.min(ui.height-16,rh*16)
        local _,h=Layout.mapPanelBounds(ui,fh,height,rh*6)
        h=math.min(h,math.max(8*rh,preferred))
        return width,h,Layout.canvasPanelY(ui,fh,h)
    end
    local width,height,y0=dimensions()
    if width<300 or height<rh*6 then return false,"UI_CML_CanvasProps_Unavailable" end
    local w=ISPanel:new(panelX(ui,item,width),y0,width,height)
    w.map,w.controller,w.onClose=ui,c,onClose
    local batch=not draft and c:selectionCount()>1
    w.original,w.draft,w.revision=batch and {id=item.id} or Model.clone(item),draft~=nil,c.doc.revision
    w.source,w.sourceDoc=item,c.doc
    function w:previewColors(values)
        if ui._cmlCanvasProps~=self or self.sourceDoc~=c.doc or self.revision~=c.doc.revision then
            self.preview=nil
            return
        end
        if self.ids then
            local color=parseColor(values.color or raw(self.boxes.color))
            self.preview=color and {color=color,selection=self.selection} or nil
            return
        end
        local candidate,changed=readChanges(self,values)
        if not candidate or (not changed and not self.draft) then self.preview=nil;return end
        if self.draft then candidate.id="draft";candidate.layerId=candidate.layerId or c.activeLayerId end
        self.preview=Model.validateItem(candidate) and {item=candidate,source=self.source,draft=self.draft} or nil
    end
    if batch then
        w.ids,w.selection=c:selectionIds(),c:selectionSet()
        local checked={}
        for _,other in ipairs(c.doc.items) do
            if c:isSelected(other.id) then
                local layer=other.layerId or "default"
                if other.locked or (not checked[layer] and not c:editable(layer)) then return false,"UI_CML_CanvasProps_Unavailable" end
                checked[layer]=true
                if other.kind~="text" and other.kind~="note" then w.hasShape=true end
            end
        end
    end
    w.isText=item.kind=="text" or item.kind=="note"
    w.rh,w.fh,w.inner,w.split,w.nextY=rh,fh,width-46,math.floor((width-46)*.4),2
    w.boxes,w.labels,w.buttons,w.choices,w.initial={},{},{},{},{}
    w:initialise()
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    Controls.window(w)
    ui:addChild(w)
    ui._cmlCanvasProps=w
    Layout.dragMapPanel(w,ui,function() return rh end,
        function() return ui._cmlCanvasProps==w and not (w.picker and w.picker.gesture) end)
    local footerRows=batch and 2 or 1
    local body=Controls.viewport(w,14,rh+4,width-28,height-rh*(2+footerRows)-14)
    w.body=body
    w.sections={}
    function w:toggleSection(key)
        if self.picker or ui._cmlCanvasProps~=self then return end
        Layout.dismissButtonHints(self.buttons)
        local scroll=body.getYScroll and body:getYScroll() or 0
        self.sections[key]=not self.sections[key]
        self.labels,self.nextY={},2
        buildForm(self)
        if body.setYScroll then body:setYScroll(math.min(0,math.max(scroll,body.height-self.nextY-4))) end
    end
    function body:paintContent()
        local fg=Theme.current().colors.fgSecondary
        for _,l in ipairs(w.labels) do self:drawText(l.text,0,l.y,fg.r,fg.g,fg.b,1,UIFont.Small) end
    end
    local function form()
        buildForm(w)
        local half=math.floor((width-34)/2)
        button(w,w,"Cancel","Cancel",14,height-rh-5,half,"flat",function() finish(w,false) end)
        button(w,w,"Apply","Done",20+half,height-rh-5,half,"primary",function() submit(w,"Apply") end)
    end
    local mapW,mapH,paused,theme=ui.width,ui.height,Layout.pauseVisible(),Theme.revision()
    local function resize()
        -- Keep each native text box, its caret, and the uncommitted draft.
        mapW,mapH,paused,theme=ui.width,ui.height,Layout.pauseVisible(),Theme.revision()
        fh=Layout.getFontHeight(UIFont.Small)
        rh=math.max(fh+13,Theme.density().controlHeight+4)
        width,height,y0=dimensions()
        width,height=math.max(300,width),math.max(6*rh,height)
        w:releasePopup()
        Layout.dismissButtonHints(w.buttons)
        w:setWidth(width);w:setHeight(height)
        Layout.placeMapPanel(w,ui,fh,w.moved and w.x or panelX(ui,item,width),w.moved and w.y or y0)
        w.rh,w.fh,w.inner,w.split,w.nextY=rh,fh,width-46,math.floor((width-46)*.4),2
        w.labels={}
        local scroll=body.getYScroll and body:getYScroll() or 0
        bounds(body,14,rh+4,width-28,height-rh*(2+footerRows)-14)
        form()
        if body.setYScroll then
            for _,box in pairs(w.boxes) do
                if box.isFocused and box:isFocused() then
                    scroll=math.max(-box.y,math.min(scroll,body.height-box.height-box.y))
                    break
                end
            end
            body:setYScroll(scroll)
        end
        if w.picker then w.picker:resize() end
    end
    local drawWindow=w.prerender
    function w:prerender()
        if mapW~=ui.width or mapH~=ui.height or paused~=Layout.pauseVisible()
            or theme~=Theme.revision() or fh~=Layout.getFontHeight(UIFont.Small) then resize() end
        drawWindow(self)
    end
    function w:render()
        self:checkDrag()
        if self.picker then return end
        if self.confirm then
            for k,v in pairs(self.confirm.values) do
                if raw(self.boxes[k])~=v then self.confirm=nil;self.status=nil;break end
            end
        end
        local palette=Theme.current().colors
        local fg=palette.fgPrimary
        local title=self.ids and (tr("BatchTitle").." "..#self.ids) or tr("Title")
        title=title.."  /  "..uiText("UI_CML_BoardBar_drag")
        self:drawText(Layout.truncateText(UIFont.Small,title,width-28),14,math.floor((rh-fh)/2),fg.r,fg.g,fg.b,1,UIFont.Small)
        local col=self.status and palette.danger or palette.fgSecondary
        Layout.footer(self,self.status or tr(self.ids and "BatchHint" or "Hint"),14,height-rh*(1+footerRows),
            width-28,rh*footerRows-5,footerRows,col.r,col.g,col.b)
    end
    function w:onMouseWheel(d) return self.picker~=nil or self.body:onMouseWheel(d) end
    form()
    if w.bringToTop then w:bringToTop() end
    if w.boxes.text then w.boxes.text:focus() end
    return true,w
end
return Props
