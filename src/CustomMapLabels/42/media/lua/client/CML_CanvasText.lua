local Glyph=require("CML_GlyphFallback")
-- Pure layout. Keep the source line number when a soft wrap splits one color run.
local Text=require("CML_TextLayout")
local Fonts=require("CML_CanvasFonts")
local Project=require("CML_ProjectedFonts")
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
    if type(v)=="string" and v:match("^#%x%x%x%x%x%x$") then
        return {r=tonumber(v:sub(2,3),16)/255,g=tonumber(v:sub(4,5),16)/255,
            b=tonumber(v:sub(6,7),16)/255,a=d.a}
    end
    if type(v)~="table" then v=d end
    return {r=number(v.r or v[1],d.r),g=number(v.g or v[2],d.g),
        b=number(v.b or v[3],d.b),a=number(v.a or v[4],d.a)}
end
local function clamp(v,a,b,d)
    v=number(v,d)
    return math.max(a,math.min(b,v))
end
local function applyOpacity(c,opacity)
    if not c then return end
    c.a=math.max(0,math.min(1,number(c.a,0)*opacity))
    return c
end
local function effect(v,factor)
    if type(v)~="table" or number(v.strength,0)<=0 then return end
    local c=color(v.color,white)
    c.a=c.a*math.min(1,v.strength)*factor
    if c.a>0 then return c end
end
-- Resolve sparse JSON string keys and partial RGBA overrides once per source
-- line. All soft-wrapped fragments of that line share the same resolved ink.
local function prepareColors(self)
    local s=self.style
    local opacity=clamp(s.opacity,0,1,1)
    self.border=s.background and s.backgroundBorder and applyOpacity(color(s.backgroundBorder,s.background),opacity) or nil
    local colors=s.lineColors
    local inks
    if type(colors)=="table" then
        for k in pairs(colors) do
            local i=tonumber(k)
            if i and i>=1 and i<=self.sourceLines[#self.sourceLines] and i==math.floor(i) then
                local v=colors[i] or colors[tostring(i)]
                if v then
                    inks=inks or {}
                    inks[i]=applyOpacity(color(v,s.ink),opacity)
                end
            end
        end
    end
    if s.layout=="list" and s.titleInk then
        inks=inks or {}
        inks[1]=applyOpacity(color(s.titleInk,inks[1] or s.ink),opacity)
    end
    if self.runs then
        for i,run in ipairs(self.runs) do
            if run.ink then
                inks=inks or {}
                inks[i]=applyOpacity(color(run.ink,inks[i] or s.ink),opacity)
            end
        end
    end
    self.inks=inks
    if not inks then inks={} end
    if not inks[1] then inks[1]=applyOpacity(color(s.ink,white),opacity) end
    self.baseInk=applyOpacity(color(s.ink,white),opacity)
    self.halo=applyOpacity(color(s.halo,clear),opacity)
    self.shadow=effect(s.shadow,opacity)
    self.glow,self.glowFar=effect(s.glow,.22*opacity),effect(s.glow,.08*opacity)
end
local function copy(v)
    if type(v)~="table" then return v end
    local t={}
    for k,x in pairs(v) do t[k]=copy(x) end
    return t
end
-- Adapters are runtime resources. Never clone them into authored styles.
local function heightOf(font,adapter)
    if adapter and adapter.metrics then
        local ok,m=pcall(adapter.metrics,adapter,font)
        if ok and type(m)=="table" then
            local h=number(m.height,0)
            if h>0 then return h end
        end
    end
    if adapter and adapter.height then
        local h=number(adapter:height(font),0)
        if h>0 then return h end
    end
    return Text.getFontHeight(font)
end
local function lineHeightOf(font,adapter,height)
    if adapter and adapter.metrics then
        local ok,m=pcall(adapter.metrics,adapter,font)
        if ok and type(m)=="table" then
            local h=number(m.lineHeight,0)
            if h>0 then return h end
        end
    end
    if adapter and adapter.lineHeight then
        local h=number(adapter:lineHeight(font),0)
        if h>0 then return h end
    end
    return height+2
end
-- Authored sizes occupy native line slots. A standalone adapter without
-- a requested size still exposes its own unscaled atlas coordinates.
local function slotAdapter(style,adapter)
    if not style.fontSize then return adapter end
end
local function markers(text)
    local result=text:gsub("<%s*[Bb][Rr]%s*/?%s*>","\n"):gsub("<%s*[Ll][Ii][Nn][Ee]%s*>","\n")
    return result
end
-- Authored breaks own styles. Inline markers and automatic wraps are
-- display fragments, including within a multi-line column.
function CanvasText.hardLines(text)
    local s=tostring(text or ""):gsub("\\r\\n","\n"):gsub("\\[rn]","\n"):gsub("\r\n","\n"):gsub("\r","\n")
    local lines,first={},1
    while first<=#s+1 do
        local stop=s:find("\n",first,true) or #s+1
        lines[#lines+1]=s:sub(first,stop-1)
        first=stop+1
    end
    return lines
end
-- A mixed guide can opt in if at least one visible row has a usable atlas.
-- Resolving a face may queue its pages. Recheck after Fonts.revision changes.
function CanvasText.canItalic(ui,style,text)
    if not Project.available(ui) then return false,"projection" end
    style=style or {}
    local rows,reason={},"native"
    for _,v in ipairs(style.lineStyles or {}) do if v.fontId then rows[v.line]=v end end
    for i,raw in ipairs(CanvasText.hardLines(text)) do
        local ref=rows[i] or style
        if ref.fontId and ref.fontId~="native" then
            for line in (markers(raw).."\n"):gmatch("([^\n]*)\n") do
                if line~="" then
                    local face,why=Fonts.resolve(ref,line)
                    if face then
                        local pages
                        pages,why=face:projectPages()
                        if pages then return true end
                    end
                    if why and reason~="loading" then reason=why end
                end
            end
        end
    end
    return false,reason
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
    local lines,source,columns,widths,scales={},{},{},{},{}
    local overrides,runs,issue
    if style.lineStyles or (style.italic and style.fontId) then
        overrides={}
        for _,v in ipairs(style.lineStyles or {}) do overrides[v.line]=v end
    end
    if overrides or style.bold or (adapter and style.fontSize) then
        runs={}
        fontHeight=fontHeight or heightOf(font,slotAdapter(style,adapter))
    end
    local caches,measured={},{}
    local face=adapter
    local letterSpacing=clamp(style.letterSpacing,-10,64,0)
    local function width(line,temporary)
        local w=measured[line]
        if w==nil then
            if face and face.measure then w=number(face:measure(font,line),nil) end
            if not w or w<0 then w=(Text.measureNativeWidth or Text.measureTextWidth)(font,line) end
            local chars=Text.splitChars(line)
            if letterSpacing~=0 and #chars>1 then w=math.max(0,w+(#chars-1)*letterSpacing) end
            -- Do not hold every intermediate prefix of a long wrapped line.
            if not temporary then measured[line]=w end
        end
        return w
    end
    local index,column,lineScale,bold=1,1,scale,0
    local function push(line)
        local i=#lines+1
        lines[i],source[i]=line,index
        if measureRows then
            columns[i],widths[i],scales[i]=column,width(line)*lineScale+(line~="" and bold or 0),lineScale
        end
    end
    local function row(raw,hard)
        lineScale=index==1 and titleScale or scale
        local v=overrides and overrides[hard]
        if overrides then
            local ref=v and v.fontId and v or style
            face=adapter
            if ref.fontId=="native" then face=nil
            elseif ref.fontId then
                local why
                face,why=Fonts.resolve(ref,raw)
                issue=issue or why
            end
            local key=face or false
            if not caches[key] then caches[key]={} end
            measured=caches[key]
            if v and v.fontSize then lineScale=scale*v.fontSize/math.max(.01,number(style.fontSize,fontHeight)) end
        end
        if runs then
            local pixels=fontHeight*lineScale
            local heavy=style.bold
            if v and v.bold~=nil then heavy=v.bold end
            bold=heavy and math.min(2,math.max(.45,pixels*.045)) or 0
            local run={hard=hard,face=face,leading=lineScale,ink=v and v.ink,bold=bold}
            runs[index]=run
            if face then
                lineScale,run.offsetY=Fonts.fit(face,pixels,font,"canvas",raw)
            end
        end
        local line=face and face.display and face:display(font,raw) or Glyph.display(raw,font)
        local wrap=number(style.wrapWidth,0)
        local limit=wrap>0 and math.max(.01,wrap-bold)/lineScale or 0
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
    for hard,raw in ipairs(CanvasText.hardLines(text)) do
        local line=markers(raw)
        local start=1
        while start<=#line+1 do
            local last=line:find("\n",start,true) or #line+1
            row(line:sub(start,last-1),hard)
            if mode=="vertical" then column=column+1 end
            start=last+1
        end
        if mode=="columns" then column=column+1 end
    end
    return lines,source,columns,widths,scales,runs,issue
end
function CanvasText.parse(text,style,adapter)
    style=style or {}
    local height=style.layout=="list" and heightOf(style.font,slotAdapter(style,adapter)) or nil
    local lines,source=parse(text,style,adapter,height)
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
    local slot=slotAdapter(n,self.adapter)
    local fontHeight=heightOf(n.font,slot)
    n.lineHeight=math.max(1,self.fixedHeight or lineHeightOf(n.font,slot,fontHeight))
    n.align=(n.align=="center" or n.align=="right") and n.align or "left"
    n.minZoom=math.max(0,number(n.minZoom,0))
    n.maxZoom=number(n.maxZoom,24)
    if n.maxZoom<n.minZoom then n.minZoom,n.maxZoom=n.maxZoom,n.minZoom end
    n.ink=color(n.ink,white)
    n.halo=color(n.halo,clear)
    n.stroke=math.max(0,number(n.stroke,0))
    n.background=n.background and color(n.background,shade) or nil
    n.padding=math.max(0,number(n.padding,4))
    n.letterSpacing=clamp(n.letterSpacing,-10,64,0)
    n.lineSpacing=clamp(n.lineSpacing,-32,128,0)
    n.paragraphSpacing=clamp(n.paragraphSpacing,0,128,0)
    n.opacity=clamp(n.opacity,0,1,1)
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
    local slot=slotAdapter(s,self.adapter)
    fontHeight=fontHeight or heightOf(s.font,slot)
    local manager
    if type(getTextManager)=="function" then
        local ok,tm=pcall(getTextManager)
        if ok then manager=tm end
    end
    if not self.fixedHeight then
        s.lineHeight=lineHeightOf(s.font,slot,fontHeight)
    end
    local revision=self.adapter and self.adapter.revision
    local environment=Fonts.environmentRevision()
    local resource=(s.lineStyles or s.italic) and Fonts.revision()
    if not self.lines or self.input~=self.text or self.font~=s.font or self.scale~=s.scale
        or self.wrapWidth~=s.wrapWidth or self.fontHeight~=fontHeight or self.manager~=manager
        or self.layout~=s.layout or self.titleSize~=s.titleSize or self.fontSize~=s.fontSize
        or self.lineStyles~=s.lineStyles or self.fontId~=s.fontId or self.fontVersion~=s.fontVersion
        or self.measuredAdapter~=self.adapter or self.revision~=revision or self.environment~=environment
        or self.resource~=resource or self.bold~=s.bold or self.italic~=s.italic
        or self.letterSpacing~=s.letterSpacing or self.lineSpacing~=s.lineSpacing
        or self.paragraphSpacing~=s.paragraphSpacing or self.opacity~=s.opacity
        or (not manager and not self.adapter) then
        self.input,self.font,self.scale,self.wrapWidth=self.text,s.font,s.scale,s.wrapWidth
        self.fontHeight,self.manager=fontHeight,manager
        self.layout,self.titleSize,self.fontSize=s.layout,s.titleSize,s.fontSize
        self.measuredAdapter,self.revision=self.adapter,revision
        self.environment=environment
        self.lineStyles,self.fontId,self.fontVersion=s.lineStyles,s.fontId,s.fontVersion
        self.letterSpacing,self.lineSpacing,self.paragraphSpacing,self.opacity=s.letterSpacing,s.lineSpacing,s.paragraphSpacing,s.opacity
        self.lines,self.sourceLines,self.columns,self.widths,self.scales,self.runs,self.fontIssue=
            parse(self.text,s,self.adapter,fontHeight,true)
        self.bold,self.italic=s.bold,s.italic
        self.resource=(s.lineStyles or s.italic) and Fonts.revision()
        self.hasAtlas=false
        for _,run in ipairs(self.runs or {}) do if run.face then self.hasAtlas=true;break end end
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
        local run=self.runs and self.runs[self.sourceLines[i]]
        local step=run and run.leading or self.scales[i]
        if s.layout or run or s.underline or s.strike then height=math.max(height,y+fontHeight*step) end
        y=y+s.lineHeight*step+number(s.lineSpacing,0)*step
        if i<#self.lines and self.sourceLines[i+1]~=self.sourceLines[i] then
            y=y+number(s.paragraphSpacing,0)*step
        end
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
-- The rule follows the row's final advance and em slot, not the atlas top
-- bearing. Vertical text gets a right-hand rule and a central strike.
local function rules(ui,s,x,y,w,h,c)
    local draw=ui.drawCanvasRule or ui.drawRect
    if not draw or w<=0 or h<=0 or c.a<=0 then return end
    local size=math.min(w,h,math.max(.7,h*.055))
    if s.layout=="vertical" then
        if s.underline then draw(ui,x+w-size,y,size,h,c.a,c.r,c.g,c.b) end
        if s.strike then draw(ui,x+(w-size)*.5,y,size,h,c.a,c.r,c.g,c.b) end
    else
        if s.underline then draw(ui,x,y+h-size,w,size,c.a,c.r,c.g,c.b) end
        if s.strike then draw(ui,x,y+(h-size)*.54,w,size,c.a,c.r,c.g,c.b) end
    end
end
local function paint(ui,face,font,text,x,y,scale,ink)
    if face and face.draw then face:draw(ui,font,text,x,y,scale,ink)
    elseif ui.drawTextZoomed then ui:drawTextZoomed(text,x,y,scale,ink.r,ink.g,ink.b,ink.a,font)
    elseif ui.drawText then ui:drawText(text,x,y,ink.r,ink.g,ink.b,ink.a,font) end
end
local function paintSpaced(ui,face,font,text,x,y,scale,ink,spacing)
    if spacing==0 or text=="" then paint(ui,face,font,text,x,y,scale,ink);return end
    local chars=Text.splitChars(text)
    local advance=0
    for i,ch in ipairs(chars) do
        paint(ui,face,font,ch,x+advance*scale,y,scale,ink)
        local w=face and face.measure and face:measure(font,ch) or (Text.measureNativeWidth or Text.measureTextWidth)(font,ch)
        advance=advance+(number(w,0)+(i<#chars and spacing or 0))
    end
end
local function ring(ui,face,font,line,x,y,scale,ink,radius,first,last,spacing)
    for j=first,last do
        local d=offsets[j]
        paintSpaced(ui,face,font,line,x+d[1]*radius,y+d[2]*radius,scale,ink,spacing or 0)
    end
    return last-first+1
end
function CanvasText:draw(ui,z)
    if not ui or not self:visibleAt(z) then return 0 end
    local s,drawn=self.style,0
    local ratio=self.ratio
    local width,pad=self.width*ratio,s.padding*ratio
    if s.background and ui.drawRect then
        local bg=s.background
        local opacity=clamp(s.opacity,0,1,1)
        local x,y,w,h=self.x-pad,self.y-pad,width+pad*2,self.height*ratio+pad*2
        ui:drawRect(x,y,w,h,bg.a*opacity,bg.r,bg.g,bg.b)
        if s.backgroundBorder then
            local b=self.border
            local borderAlpha=(b.a or 1)*opacity
            if ratio==1 and ui.drawRectBorder then ui:drawRectBorder(x,y,w,h,borderAlpha,b.r,b.g,b.b)
            else
                local t=math.min(ratio,w*.5,h*.5)
                ui:drawRect(x,y,w,t,borderAlpha,b.r,b.g,b.b)
                ui:drawRect(x,y+h-t,w,t,borderAlpha,b.r,b.g,b.b)
                ui:drawRect(x,y+t,t,h-2*t,borderAlpha,b.r,b.g,b.b)
                ui:drawRect(x+w-t,y+t,t,h-2*t,borderAlpha,b.r,b.g,b.b)
            end
        end
    end
    local lines,inks=self.lines,self.inks
    local zoomed,plain=ui.drawTextZoomed,ui.drawText
    local halo,stroke=self.halo,s.stroke*ratio
    local outlined=stroke>0 and halo.a>0
    for i=1,#lines do
        if ui._cmlFull then break end
        local line=lines[i]
        local left,top=self.x+self.xs[i]*ratio,self.y+self.ys[i]*ratio
        local scale=self.scales[i]*ratio
        local ink=inks and inks[self.sourceLines[i]] or s.ink
        local face=self.adapter
        local run=self.runs and self.runs[self.sourceLines[i]]
        if run then
            face=run.face
            top=top+(run.offsetY or 0)*ratio
        end
        if (face and face.draw) or zoomed then
            local pixels=self.fontHeight*(run and run.leading or self.scales[i])*ratio
            if self.shadow and line~="" then
                local off=math.max(1,math.min(5,pixels*.07))+stroke
                paintSpaced(ui,face,s.font,line,left+off*.7,top+off,scale,self.shadow,s.letterSpacing)
                drawn=drawn+1
            end
            if self.glow and line~="" then
                local reach=math.max(1,math.min(6,pixels*.09))
                if pixels>=12 then
                    drawn=drawn+ring(ui,face,s.font,line,left,top,scale,self.glowFar,stroke+reach*1.85,1,8,s.letterSpacing)
                end
                drawn=drawn+ring(ui,face,s.font,line,left,top,scale,self.glow,stroke+reach,pixels>=12 and 1 or 5,8,s.letterSpacing)
            end
            if outlined then drawn=drawn+ring(ui,face,s.font,line,left,top,scale,halo,stroke,1,8,s.letterSpacing) end
            -- Below 8 px a second rasterized fill closes small CJK counters.
            if run and run.bold>0 and pixels>=8 and line~="" then
                paintSpaced(ui,face,s.font,line,left+math.min(2,run.bold*ratio),top,scale,ink,s.letterSpacing)
                drawn=drawn+1
            end
            paintSpaced(ui,face,s.font,line,left,top,scale,ink,s.letterSpacing)
            drawn=drawn+1
        elseif plain then
            if run and run.bold>0 and self.fontHeight*run.leading*ratio>=8 and line~="" then
                paintSpaced(ui,nil,s.font,line,left+math.min(2,run.bold*ratio),top,scale,ink,s.letterSpacing)
                drawn=drawn+1
            end
            paintSpaced(ui,nil,s.font,line,left,top,scale,ink,s.letterSpacing)
            drawn=drawn+1
        end
        if (s.underline or s.strike) and line~="" then
            rules(ui,s,left,self.y+self.ys[i]*ratio,self.widths[i]*ratio,
                self.fontHeight*(run and run.leading or self.scales[i])*ratio,ink)
        end
    end
    return drawn
end
return CanvasText
