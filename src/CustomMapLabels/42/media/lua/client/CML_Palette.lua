-- Shared RGB swatches. Opacity belongs to each edited field, never to a chip.
local Style=require("CML_Style")
local Drag=require("CML_StyleControls")
local Text=require("CML_TextLayout")
local Theme=require("CML_Theme")
local Json=require("CML_JsonCodec")
local translate=require("CML_GlyphFallback").translate
local P={}
local common={"#F59E0B","#EF4444","#38BDF8","#34D399","#A78BFA","#F472B6","#FACC15","#FFFFFF","#94A3B8","#111827"}
local recent,storage,active,generation
local colors={}
local files={"palette_recent.json.a","palette_recent.json.b"}
local function tr(k) return translate("UI_CML_Palette_"..k) end
local function read(ms,path)
    local exists=ms:exists(path)
    if exists==false then return nil end
    assert(exists==true)
    local r=assert(ms:reader(path))
    local ok,text,tail=pcall(function() return r:readLine(),r:readLine() end)
    assert(r:close()~=false and ok)
    if type(text)~="string" or #text>512 or tail then return false end
    return text
end
local function decode(text)
    local d=text and Json.decode(text,{maxDepth=3,maxLength=512})
    if Json.getContainerType(d)~="object" or d.format~="CML_RGB_1" or type(d.generation)~="number"
        or d.generation<1 or d.generation>999999999 or d.generation~=math.floor(d.generation)
        or Json.getContainerType(d.colors)~="array" or #d.colors>8 then return end
    local seen={}
    for _,hex in ipairs(d.colors) do
        if type(hex)~="string" or not hex:match("^#%x%x%x%x%x%x$") or seen[hex:upper()] then return end
        seen[hex:upper()]=true
    end
    return d
end
local function load()
    if recent then return end
    recent=Json.array()
    if not getModStorage then return end
    pcall(function()
        local ms=assert(getModStorage())
        local damaged=false
        for i,path in ipairs(files) do
            local text=read(ms,path)
            local doc=decode(text)
            if doc and (not active or doc.generation>generation) then
                active,generation=i,doc.generation
                recent=doc.colors
                for n,v in ipairs(recent) do recent[n]=v:upper() end
            elseif text~=nil and (not doc or doc.generation==generation) then damaged=true end
        end
        -- Damaged or inaccessible slots are left intact for recovery.
        if not damaged then storage=ms end
    end)
end
local function save()
    if not storage or (generation or 0)>=999999999 then return end
    local index=active==1 and 2 or 1
    local nextId=(generation or 0)+1
    local text=assert(Json.encode({format="CML_RGB_1",generation=nextId,colors=recent}))
    local w=assert(storage:writer(files[index]))
    local ok,result=pcall(function() return w:write(text) end)
    assert(w:close()~=false and ok and result~=false and read(storage,files[index])==text)
    active,generation=index,nextId
end
function P.remember(color)
    load()
    local hex=Style.hex(color)
    if recent[1]==hex then return end
    for i=#recent,1,-1 do if recent[i]==hex then table.remove(recent,i) end end
    table.insert(recent,1,hex)
    if #recent>8 then table.remove(recent) end
    colors={}
    if not pcall(save) then storage=nil end
end
-- Import the optional editor's pre-existing history only when no core
-- history exists. Its independent favourites file is never modified here.
function P.seed(list)
    load()
    if #recent>0 or #list==0 then return end
    local seen={}
    for _,hex in ipairs(list) do
        if #recent==8 then break end
        local c=Style.parseRGB(hex)
        if c and not seen[Style.hex(c)] then
            recent[#recent+1]=Style.hex(c)
            seen[Style.hex(c)]=true
        end
    end
    if #recent>0 and not pcall(save) then storage=nil end
end
function P.list(kind)
    load()
    local result={}
    for i,v in ipairs(kind=="recent" and recent or common) do result[i]=v end
    return result
end
function P.parse(text)
    if type(text)~="string" then return end
    local rgb,alpha=text:match("^%s*#?(%x%x%x%x%x%x)(%x%x)%s*$")
    if not rgb then return Style.parseRGB(text) end
    local c=Style.parseRGB(rgb)
    c.a=tonumber(alpha,16)/255
    return c
end
local function token(c)
    return Style.hex(c)..(c.a<1 and string.format("%02X",math.floor(c.a*255+.5)) or "")
end
local function label(w,str,x,y,width,h,ink)
    local fh=Text.getFontHeight(UIFont.Small)
    w:drawText(Text.truncateText(UIFont.Small,str,math.max(0,width)),x,y+math.floor((h-fh)/2),ink.r,ink.g,ink.b,1,UIFont.Small)
end
function P.row(w,x,y,width,h,kind,current,compact)
    load()
    local isRecent=kind=="recent"
    local list=isRecent and recent or common
    local fg=Theme.current().colors.fgPrimary
    local n=isRecent and 8 or 10
    local name=tr(isRecent and "Recent" or "Common")
    local left=compact and 0 or math.min(math.floor(width*.27),math.max(0,width-18*n),Text.measureTextWidth(UIFont.Small,name)+10)
    if left>8 then label(w,name,x,y,left-6,h,fg) end
    local step=(width-left)/n
    local selected=current and Style.hex(current)
    for i=1,n do
        local hex=list[i]
        local px=x+left+(i-1)*step+2
        if hex then
            local c=colors[hex] or Style.parseRGB(hex)
            colors[hex]=c
            w:drawRect(px,y+3,step-4,h-6,1,c.r,c.g,c.b)
            if selected==hex then
                w:drawRectBorder(px-1,y+2,step-2,h-4,1,1,1,1)
                w:drawRectBorder(px,y+3,step-4,h-6,1,0,0,0)
            else w:drawRectBorder(px,y+3,step-4,h-6,.45,fg.r,fg.g,fg.b) end
            Drag.zone(w,px,y+3,step-4,h-6,"Palette",hex)
        else w:drawRectBorder(px,y+3,step-4,h-6,.22,fg.r,fg.g,fg.b) end
    end
end
local function place(w,x,y,width,h)
    w:setX(x);w:setY(y);w:setWidth(width);w:setHeight(h)
end
function P.open(map,opts)
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISButton then require("ISUI/ISButton") end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    local p=ISPanel:new(0,0,300,300)
    p:initialise()
    p.palette=true
    p.background=false
    if p.setWantMouseEvents then p:setWantMouseEvents(true) end
    Drag.init(p)
    local v=opts.color or {r=1,g=1,b=1}
    p.color={r=v.r,g=v.g,b=v.b,a=v.a or 1}
    p.hue,p.sat,p.bright=Style.hsb(p.color)
    p.model={}
    local box=ISTextEntryBox:new("",0,0,180,26)
    box:initialise();box:instantiate();p:addChild(box)
    p.hexBox=box
    local function sync()
        p.initial=token(p.color)
        box:setText(p.initial)
        p.invalid=nil
    end
    sync()
    function p.model:stage(change)
        for k,value in pairs(change) do p.color[k]=value end
        return true
    end
    function p.model:commit() end
    function p:changed() sync() end
    function p:flush()
        box:unfocus()
        local raw=box.getInternalText and box:getInternalText() or box:getText()
        if raw==self.initial then self.invalid=nil;return true end
        local c=P.parse(raw)
        if not c or (opts.alpha==false and c.a~=nil) then self.invalid=true;return false end
        for _,k in ipairs({"r","g","b","a"}) do
            if c[k] and math.floor(self.color[k]*255+.5)==math.floor(c[k]*255+.5) then c[k]=self.color[k] end
        end
        c.a=c.a or self.color.a
        self.color=c
        self.hue,self.sat,self.bright=Style.hsb(c)
        sync()
        return true
    end
    function p:action(action,key)
        if action~="Palette" or not self:flush() then return end
        self.model:stage(Style.parseRGB(key))
        self.hue,self.sat,self.bright=Style.hsb(self.color)
        sync()
    end
    function p:closePanel()
        if self.closed then return end
        self.closed,self.gesture=true,nil
        box:unfocus()
        if self.setCapture then self:setCapture(false) end
        self:setVisible(false)
        map:removeChild(self)
        if opts.onClose then opts.onClose(self) end
    end
    function p:key(key)
        if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then self:closePanel();return true end
        return false
    end
    function p:apply()
        if self.closed or self.gesture or not self:flush() then return false end
        local c=self.color
        if opts.onApply and opts.onApply({r=c.r,g=c.g,b=c.b,a=c.a})==false then return false end
        if not opts.deferRecent then P.remember(c) end
        self:closePanel()
        return true
    end
    box.onCommandEntered=function() p:flush() end
    box.onOtherKey=function(_,key) p:key(key) end
    local function button(key,fn)
        local b=ISButton:new(0,0,120,26,"",p,fn)
        b:initialise();Drag.paint(b,key=="Apply" and "primary" or "flat")
        p:addChild(b);p[key]=b
    end
    button("Apply",function() p:apply() end)
    button("Cancel",function() p:closePanel() end)
    if opts.onInherit then button("Inherit",function()
        if not p.closed and opts.onInherit()~=false then p:closePanel() end
    end) end
    function p:layout()
        local fh=Text.getFontHeight(UIFont.Small)
        local row=math.max(27,fh+11)
        local width=math.min(map.width-16,math.max(366,fh*15))
        local count=opts.alpha==false and 6 or 7
        local desired=math.min(map.height-16,count*row+177)
        local top,height=Text.mapPanelBounds(map,fh,desired,count*row+78)
        local left=math.floor((map.width-width)/2)
        if self.rh==row and self.width==width and self.height==height and self.x==left and self.y==top then return end
        Drag.release(self)
        self.rh,self.svH,self.zones=row,height-count*row-24,{}
        place(self,left,top,width,height)
        local y=height-2*row-6
        place(box,12,y,width-row-32,row-4)
        local keys=opts.onInherit and {"Cancel","Inherit","Apply"} or {"Cancel","Apply"}
        local bw=math.floor((width-18)/#keys)-6
        for i,key in ipairs(keys) do
            local b=self[key]
            place(b,12+(i-1)*(bw+6),y+row,bw,row-4)
            b:setTitle(Text.truncateText(UIFont.Small,tr(key),bw-10))
        end
    end
    function p:prerender()
        if self.gesture and isMouseButtonDown and not isMouseButtonDown(0) then Drag.release(self) end
        self:layout()
        self.zones={}
        local theme=Theme.current().colors
        local fg=theme.fgPrimary
        local bg=theme.content2
        self:drawRect(0,0,self.width,self.height,1,bg.r,bg.g,bg.b)
        self:drawRectBorder(0,0,self.width,self.height,1,fg.r,fg.g,fg.b)
        local row,w=self.rh,self.width-24
        label(self,self.invalid and tr("Invalid") or opts.title or tr("Color"),12,3,w,row,self.invalid and theme.danger or fg)
        local y=row+9
        Drag.palette(self,12,y,w,self.svH)
        y=y+self.svH+7
        Drag.slider(self,12,y,w,row,"hue",self.hue);y=y+row
        if opts.alpha~=false then
            label(self,math.floor(self.color.a*100+.5).."%",12,y,w*.25,row,fg)
            Drag.slider(self,12+w*.25,y,w*.75,row,"a",self.color.a);y=y+row
        end
        P.row(self,12,y,w,row,"common",self.color)
        P.row(self,12,y+row,w,row,"recent",self.color)
        local x=self.width-12-row
        y=box.y
        self:drawRect(x,y,row,row-4,1,1,1,1)
        self:drawRect(x,y,row/2,row-4,1,0,0,0)
        self:drawRect(x,y,row,row-4,self.color.a,self.color.r,self.color.g,self.color.b)
        self:drawRectBorder(x,y,row,row-4,.8,fg.r,fg.g,fg.b)
    end
    function p:onMouseDown(x,y) return Drag.down(self,x,y) end
    function p:onMouseMove()
        if self.gesture then Drag.move(self,self:getMouseX(),self:getMouseY()) end
        return true
    end
    p.onMouseMoveOutside=p.onMouseMove
    function p:onMouseUp()
        self:onMouseMove();Drag.release(self);return true
    end
    p.onMouseUpOutside=p.onMouseUp
    function p:onMouseWheel() return true end
    p.onRightMouseDown,p.onRightMouseUp=p.onMouseWheel,p.onMouseWheel
    p:layout()
    map:addChild(p)
    return p
end
return P
