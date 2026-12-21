local Glyph=require("CML_GlyphFallback")
-- Pure layout. Keep the source line number when a soft wrap splits one color run.
local Text=require("CML_TextLayout")
local CanvasText={}
CanvasText.__index=CanvasText
local offsets={{-1,-1},{-1,1},{1,-1},{1,1},{-1,0},{1,0},{0,-1},{0,1}}
local white={r=1,g=1,b=1,a=1}
local clear={r=0,g=0,b=0,a=0}
local shade={r=0,g=0,b=0,a=.35}
local function number(v,d)
    return type(v)=="number" and v==v and math.abs(v)<math.huge and v or d
end
local function color(v,d)
    if type(v)~="table" then v=d end
    return {r=number(v.r,d.r),g=number(v.g,d.g),b=number(v.b,d.b),a=number(v.a,d.a)}
end
-- Resolve sparse JSON string keys and partial RGBA overrides once per source
-- line. All soft-wrapped fragments of that line share the same resolved ink.
local function prepareColors(self)
    local s=self.style
    self.border=s.background and s.backgroundBorder and color(s.backgroundBorder,s.background) or nil
    local colors=s.lineColors
    local inks
    if type(colors)=="table" then
        for k in pairs(colors) do
            local i=tonumber(k)
            if i and i>=1 and i<=self.sourceLines[#self.sourceLines] and i==math.floor(i) then
                local v=colors[i] or colors[tostring(i)]
                if v then
                    inks=inks or {}
                    inks[i]=color(v,s.ink)
                end
            end
        end
    end
    if s.layout=="list" and s.titleInk then
        inks=inks or {}
        inks[1]=color(s.titleInk,inks[1] or s.ink)
    end
    self.inks=inks
end
local function copy(v)
    if type(v)~="table" then return v end
    local t={}
    for k,x in pairs(v) do t[k]=copy(x) end
    return t
end
-- Adapters are runtime resources. Never clone them into authored styles.
local function heightOf(font,adapter)
    if adapter and adapter.height then
        local h=number(adapter:height(font),0)
        if h>0 then return h end
    end
    return Text.getFontHeight(font)
end
local function markers(text)
    local result=text:gsub("<%s*[Bb][Rr]%s*/?%s*>","\n"):gsub("<%s*[Ll][Ii][Nn][Ee]%s*>","\n")
    return result
end
local function cells(line,push)
    local chars=Text.splitChars(line)
    local i=1
    if #chars==0 then push("") end
    while i<=#chars do
        local first=i
        if chars[i]:find("^[A-Za-z0-9]$") or ((chars[i]=="-" or chars[i]=="+")
            and chars[i+1] and chars[i+1]:find("^[0-9]$")) then
            i=i+1
            while i<=#chars do
                local ch=chars[i]
                if ch:find("^[A-Za-z0-9]$") or (ch=="." and chars[i+1] and chars[i+1]:find("^[0-9]$")) then
                    i=i+1
                else break end
            end
        else i=i+1 end
        push(table.concat(chars,"",first,i-1))
    end
end
local function parse(text,style,adapter,fontHeight,measureRows)
    local font=style.font or (UIFont and UIFont.Small)
    local scale=math.max(.01,number(style.scale,1))
    local mode=style.layout
    local titleScale=scale
    if mode=="list" then
        local size=math.max(.01,number(style.fontSize,fontHeight))
        titleScale=scale*math.max(.01,number(style.titleSize,size*1.25))/size
    end
    local s=tostring(text or "")
    s=s:gsub("\\r\\n","\n"):gsub("\\[rn]","\n"):gsub("\r\n","\n"):gsub("\r","\n")
    if mode~="columns" then s=markers(s) end
    local lines,source,columns,widths,scales={},{},{},{},{}
    local measured={}
    local function width(line,temporary)
        local w=measured[line]
        if w==nil then
            if adapter and adapter.measure then w=number(adapter:measure(font,line),nil) end
            if not w or w<0 then w=Text.measureTextWidth(font,line) end
            -- Do not hold every intermediate prefix of a long wrapped line.
            if not temporary then measured[line]=w end
        end
        return w
    end
    local index,column,lineScale=1,1,scale
    local function push(line)
        local i=#lines+1
        lines[i],source[i]=line,index
        if measureRows then
            columns[i],widths[i],scales[i]=column,width(line)*lineScale,lineScale
        end
    end
    local function row(raw)
        local line=adapter and adapter.display and adapter:display(font,raw) or Glyph.display(raw,font)
        lineScale=index==1 and titleScale or scale
        local limit=number(style.wrapWidth,0)/lineScale
        if mode=="vertical" then cells(line,push)
        elseif limit>0 and width(line)>limit then
            local part=""
            for _,ch in ipairs(Text.splitChars(line)) do
                local candidate=part..ch
                if part~="" and width(candidate,true)>limit then
                    push(part)
                    part=ch
                else part=candidate end
            end
            push(part)
        else push(line) end
        index=index+1
    end
    -- Pasted newlines separate columns. Inline breaks stay in their column.
    local first=1
    while first<=#s+1 do
        local stop=s:find("\n",first,true) or #s+1
        local line=s:sub(first,stop-1)
        if mode=="columns" then
            line=markers(line)
            local start=1
            while start<=#line+1 do
                local last=line:find("\n",start,true) or #line+1
                row(line:sub(start,last-1))
                start=last+1
            end
        else row(line) end
        if mode=="vertical" or mode=="columns" then column=column+1 end
        first=stop+1
    end
    return lines,source,columns,widths,scales
end
function CanvasText.parse(text,style,adapter)
    style=style or {}
    local lines,source=parse(text,style,adapter,style.layout=="list" and heightOf(style.font,adapter) or nil)
    return lines,source
end
function CanvasText.new(opts)
    opts=opts or {}
    local o=setmetatable({},CanvasText)
    o.x,o.y=number(opts.x,0),number(opts.y,0)
    o.text=tostring(opts.text or "")
    o.adapter=opts.adapter
    o.style={}
    return o:setStyle(opts.style or opts)
end
function CanvasText:setText(text)
    self.text=tostring(text or "")
    return self:_rebuild()
end
function CanvasText:setLineColor(i,v)
    self.style.lineColors=self.style.lineColors or {}
    self.style.lineColors[i]=copy(v)
    prepareColors(self)
    return self
end
function CanvasText:setStyle(patch)
    local n=self.style
    for k,v in pairs(patch or {}) do
        if k~="text" and k~="x" and k~="y" and k~="adapter" then n[k]=k=="font" and v or copy(v) end
    end
    n.font=n.font or (UIFont and UIFont.Small)
    n.scale=math.max(.01,number(n.scale,1))
    if patch and patch.lineHeight~=nil then self.fixedHeight=number(patch.lineHeight,nil) end
    local fontHeight=heightOf(n.font,self.adapter)
    n.lineHeight=math.max(1,self.fixedHeight or fontHeight+2)
    n.align=(n.align=="center" or n.align=="right") and n.align or "left"
    n.minZoom=math.max(0,number(n.minZoom,0))
    n.maxZoom=number(n.maxZoom,24)
    if n.maxZoom<n.minZoom then n.minZoom,n.maxZoom=n.maxZoom,n.minZoom end
    n.ink=color(n.ink,white)
    n.halo=color(n.halo,clear)
    n.stroke=math.max(0,number(n.stroke,0))
    n.background=n.background and color(n.background,shade) or nil
    n.padding=math.max(0,number(n.padding,4))
    return self:_rebuild(fontHeight)
end
function CanvasText:update(p)
    p=p or {}
    if p.text~=nil then self.text=tostring(p.text) end
    self.x,self.y=number(p.x,self.x),number(p.y,self.y)
    return self:setStyle(p)
end
function CanvasText:_rebuild(fontHeight)
    local s=self.style
    fontHeight=fontHeight or heightOf(s.font,self.adapter)
    local manager
    if type(getTextManager)=="function" then
        local ok,tm=pcall(getTextManager)
        if ok then manager=tm end
    end
    if not self.fixedHeight then s.lineHeight=fontHeight+2 end
    local revision=self.adapter and self.adapter.revision
    if not self.lines or self.input~=self.text or self.font~=s.font or self.scale~=s.scale
        or self.wrapWidth~=s.wrapWidth or self.fontHeight~=fontHeight or self.manager~=manager
        or self.layout~=s.layout or self.titleSize~=s.titleSize or self.fontSize~=s.fontSize
        or self.measuredAdapter~=self.adapter or self.revision~=revision or (not manager and not self.adapter) then
        self.input,self.font,self.scale,self.wrapWidth=self.text,s.font,s.scale,s.wrapWidth
        self.fontHeight,self.manager=fontHeight,manager
        self.layout,self.titleSize,self.fontSize=s.layout,s.titleSize,s.fontSize
        self.measuredAdapter,self.revision=self.adapter,revision
        self.lines,self.sourceLines,self.columns,self.widths,self.scales=parse(self.text,s,self.adapter,fontHeight,true)
    end
    prepareColors(self)
    local gap=math.max(0,number(s.columnGap,fontHeight))*s.scale
    local widths,lefts={},{}
    local x,y,height=0,0,0
    local column=0
    local xs,ys={},{}
    for i=1,#self.lines do
        local c=self.columns[i]
        if c~=column then
            if column>0 then x=x+widths[column]+gap end
            column,y=c,0
            lefts[c],widths[c]=x,0
        end
        widths[c]=math.max(widths[c],self.widths[i])
        ys[i]=y
        if s.layout then height=math.max(height,y+fontHeight*self.scales[i]) end
        y=y+s.lineHeight*self.scales[i]
        height=math.max(height,y)
    end
    local align=s.align=="center" and .5 or (s.align=="right" and 1 or 0)
    for i=1,#self.lines do
        local c=self.columns[i]
        xs[i]=lefts[c]+(widths[c]-self.widths[i])*align
    end
    self.xs,self.ys=xs,ys
    self.width,self.height=x+widths[column],height
    return self:setPosition(self.x,self.y,self.ratio)
end
-- Layout is measured at the authored size. Camera changes only adjust the
-- output transform, never the wrap points, source colors or stored font.
function CanvasText:setPosition(x,y,ratio)
    ratio=ratio or 1
    self.x,self.y,self.ratio=x,y,ratio
    local bounds=self.bounds or {}
    bounds.left,bounds.right,bounds.top,bounds.bottom=x,x+self.width*ratio,y,y+self.height*ratio
    self.bounds=bounds
    return self
end
function CanvasText:visibleAt(z)
    z=number(z,0)
    return self.style.visible~=false and z>=self.style.minZoom and z<=self.style.maxZoom
end
function CanvasText:draw(ui,z)
    if not ui or not self:visibleAt(z) then return 0 end
    local s,drawn=self.style,0
    local ratio=self.ratio
    local width,pad=self.width*ratio,s.padding*ratio
    if s.background and ui.drawRect then
        local bg=s.background
        local x,y,w,h=self.x-pad,self.y-pad,width+pad*2,self.height*ratio+pad*2
        ui:drawRect(x,y,w,h,bg.a,bg.r,bg.g,bg.b)
        if s.backgroundBorder then
            local b=self.border
            if ratio==1 and ui.drawRectBorder then ui:drawRectBorder(x,y,w,h,b.a,b.r,b.g,b.b)
            else
                local t=math.min(ratio,w*.5,h*.5)
                ui:drawRect(x,y,w,t,b.a,b.r,b.g,b.b)
                ui:drawRect(x,y+h-t,w,t,b.a,b.r,b.g,b.b)
                ui:drawRect(x,y+t,t,h-2*t,b.a,b.r,b.g,b.b)
                ui:drawRect(x+w-t,y+t,t,h-2*t,b.a,b.r,b.g,b.b)
            end
        end
    end
    local lines,inks=self.lines,self.inks
    local zoomed,plain=ui.drawTextZoomed,ui.drawText
    local halo,stroke=s.halo,s.stroke*ratio
    local outlined=stroke>0 and halo.a>0
    for i=1,#lines do
        local line=lines[i]
        local left,top=self.x+self.xs[i]*ratio,self.y+self.ys[i]*ratio
        local scale=self.scales[i]*ratio
        local ink=inks and inks[self.sourceLines[i]] or s.ink
        if self.adapter and self.adapter.draw then
            if outlined then
                for j=1,#offsets do
                    local d=offsets[j]
                    self.adapter:draw(ui,s.font,line,left+d[1]*stroke,top+d[2]*stroke,scale,halo)
                end
                drawn=drawn+#offsets
            end
            self.adapter:draw(ui,s.font,line,left,top,scale,ink)
            drawn=drawn+1
        elseif zoomed then
            if outlined then
                for j=1,#offsets do
                    local d=offsets[j]
                    zoomed(ui,line,left+d[1]*stroke,top+d[2]*stroke,scale,halo.r,halo.g,halo.b,halo.a,s.font)
                end
                drawn=drawn+#offsets
            end
            zoomed(ui,line,left,top,scale,ink.r,ink.g,ink.b,ink.a,s.font)
            drawn=drawn+1
        elseif plain then
            plain(ui,line,left,top,ink.r,ink.g,ink.b,ink.a,s.font)
            drawn=drawn+1
        end
    end
    return drawn
end
return CanvasText
