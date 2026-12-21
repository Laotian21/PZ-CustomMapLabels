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
    self.inks=inks
end
local function copy(v)
    if type(v)~="table" then return v end
    local t={}
    for k,x in pairs(v) do t[k]=copy(x) end
    return t
end
function CanvasText.parse(text,style)
    style=style or {}
    local font=style.font or (UIFont and UIFont.Small)
    local width=number(style.wrapWidth,0)/math.max(.01,number(style.scale,1))
    local s=tostring(text or ""):gsub("<%s*[Bb][Rr]%s*/?%s*>","\n"):gsub("<%s*[Ll][Ii][Nn][Ee]%s*>","\n")
    s=s:gsub("\\r\\n","\n"):gsub("\\[rn]","\n"):gsub("\r\n","\n"):gsub("\r","\n")
    local lines,source={},{}
    local function push(line,index)
        lines[#lines+1]=line
        source[#lines]=index
    end
    local first,index=1,1
    while first<=#s+1 do
        local stop=s:find("\n",first,true) or #s+1
        local line=Glyph.display(s:sub(first,stop-1),font)
        if width>0 and Text.measureTextWidth(font,line)>width then
            local part=""
            for _,ch in ipairs(Text.splitChars(line)) do
                local candidate=part..ch
                if part~="" and Text.measureTextWidth(font,candidate)>width then
                    push(part,index)
                    part=ch
                else part=candidate end
            end
            line=part
        end
        push(line,index)
        first,index=stop+1,index+1
    end
    return lines,source
end
function CanvasText.new(opts)
    opts=opts or {}
    local o=setmetatable({},CanvasText)
    o.x,o.y=number(opts.x,0),number(opts.y,0)
    o.text=tostring(opts.text or "")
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
        if k~="text" and k~="x" and k~="y" then n[k]=copy(v) end
    end
    n.font=n.font or (UIFont and UIFont.Small)
    n.scale=math.max(.01,number(n.scale,1))
    if patch and patch.lineHeight~=nil then self.fixedHeight=number(patch.lineHeight,nil) end
    local fontHeight=Text.getFontHeight(n.font)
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
    fontHeight=fontHeight or Text.getFontHeight(s.font)
    local manager
    if type(getTextManager)=="function" then
        local ok,tm=pcall(getTextManager)
        if ok then manager=tm end
    end
    if not self.fixedHeight then s.lineHeight=fontHeight+2 end
    if not self.lines or self.input~=self.text or self.font~=s.font or self.scale~=s.scale
        or self.wrapWidth~=s.wrapWidth or self.fontHeight~=fontHeight or self.manager~=manager or not manager then
        self.input,self.font,self.scale,self.wrapWidth=self.text,s.font,s.scale,s.wrapWidth
        self.fontHeight,self.manager=fontHeight,manager
        self.lines,self.sourceLines=CanvasText.parse(self.text,s)
        self.width,self.widths=0,{}
        for i,line in ipairs(self.lines) do
            self.widths[i]=Text.measureTextWidth(s.font,line)*s.scale
            self.width=math.max(self.width,self.widths[i])
        end
    end
    prepareColors(self)
    self.height=#self.lines*s.lineHeight*s.scale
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
    local scale=s.scale*ratio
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
        local left=self.x
        if s.align=="center" then left=left+(width-self.widths[i]*ratio)/2
        elseif s.align=="right" then left=left+width-self.widths[i]*ratio end
        local top=self.y+(i-1)*s.lineHeight*scale
        local ink=inks and inks[self.sourceLines[i]] or s.ink
        if zoomed then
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
