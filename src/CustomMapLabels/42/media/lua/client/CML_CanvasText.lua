-- Pure layout. Keep the source line number when a soft wrap splits one color run.
local Text=require("CML_TextLayout")
local CanvasText={}
CanvasText.__index=CanvasText
local offsets={{-1,-1},{-1,1},{1,-1},{1,1},{-1,0},{1,0},{0,-1},{0,1}}
local function number(v,d)
    return type(v)=="number" and v==v and math.abs(v)<math.huge and v or d
end
local function color(v,d)
    if type(v)~="table" then return d end
    return {r=number(v.r,d.r),g=number(v.g,d.g),b=number(v.b,d.b),a=number(v.a,d.a)}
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
        local line=s:sub(first,stop-1)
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
    return self
end
function CanvasText:setStyle(patch)
    local n=self.style
    for k,v in pairs(patch or {}) do
        if k~="text" and k~="x" and k~="y" then n[k]=copy(v) end
    end
    n.font=n.font or (UIFont and UIFont.Small)
    n.scale=math.max(.01,number(n.scale,1))
    n.lineHeight=math.max(1,number(n.lineHeight,Text.getFontHeight(n.font)+2))
    n.align=(n.align=="center" or n.align=="right") and n.align or "left"
    n.minZoom=math.max(0,number(n.minZoom,0))
    n.maxZoom=number(n.maxZoom,24)
    if n.maxZoom<n.minZoom then n.minZoom,n.maxZoom=n.maxZoom,n.minZoom end
    n.ink=color(n.ink,{r=1,g=1,b=1,a=1})
    n.halo=color(n.halo,{r=0,g=0,b=0,a=0})
    n.stroke=math.max(0,number(n.stroke,0))
    n.background=n.background and color(n.background,{r=0,g=0,b=0,a=.35}) or nil
    n.padding=math.max(0,number(n.padding,4))
    return self:_rebuild()
end
function CanvasText:update(p)
    p=p or {}
    if p.text~=nil then self.text=tostring(p.text) end
    self.x,self.y=number(p.x,self.x),number(p.y,self.y)
    return self:setStyle(p)
end
function CanvasText:_rebuild()
    local s=self.style
    self.lines,self.sourceLines=CanvasText.parse(self.text,s)
    self.width,self.widths=0,{}
    for i,line in ipairs(self.lines) do
        self.widths[i]=Text.measureTextWidth(s.font,line)*s.scale
        self.width=math.max(self.width,self.widths[i])
    end
    self.height=#self.lines*s.lineHeight*s.scale
    return self:setPosition(self.x,self.y)
end
function CanvasText:setPosition(x,y)
    self.x,self.y=x,y
    self.bounds={left=x,right=x+self.width,top=y,bottom=y+self.height}
    return self
end
function CanvasText:visibleAt(z)
    z=number(z,0)
    return self.style.visible~=false and z>=self.style.minZoom and z<=self.style.maxZoom
end
function CanvasText:draw(ui,z)
    if not ui or not self:visibleAt(z) then return 0 end
    local s,drawn=self.style,0
    local width,pad=self.width,s.padding
    if s.background and ui.drawRect then
        local bg=s.background
        ui:drawRect(self.x-pad,self.y-pad,width+pad*2,self.height+pad*2,bg.a,bg.r,bg.g,bg.b)
        if s.backgroundBorder and ui.drawRectBorder then
            local b=color(s.backgroundBorder,bg)
            ui:drawRectBorder(self.x-pad,self.y-pad,width+pad*2,self.height+pad*2,b.a,b.r,b.g,b.b)
        end
    end
    for i,line in ipairs(self.lines) do
        local left=self.x
        if s.align=="center" then left=left+(width-self.widths[i])/2
        elseif s.align=="right" then left=left+width-self.widths[i] end
        local top=self.y+(i-1)*s.lineHeight*s.scale
        local index=self.sourceLines[i]
        local colors=s.lineColors
        local ink=color(colors and (colors[index] or colors[tostring(index)]),s.ink)
        if ui.drawTextZoomed then
            if s.stroke>0 and s.halo.a>0 then
                for _,d in ipairs(offsets) do
                    ui:drawTextZoomed(line,left+d[1]*s.stroke,top+d[2]*s.stroke,s.scale,s.halo.r,s.halo.g,s.halo.b,s.halo.a,s.font)
                    drawn=drawn+1
                end
            end
            ui:drawTextZoomed(line,left,top,s.scale,ink.r,ink.g,ink.b,ink.a,s.font)
            drawn=drawn+1
        elseif ui.drawText then
            ui:drawText(line,left,top,ink.r,ink.g,ink.b,ink.a,s.font)
            drawn=drawn+1
        end
    end
    return drawn
end
return CanvasText
