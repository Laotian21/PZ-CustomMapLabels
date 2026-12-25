-- CML-only resources. Neither shared styles nor external packs supply paths.
local Fonts={}
local Locale=require("CML_Locale")
local Adapter={}
Adapter.__index=Adapter
local builtin={reed=true,rice=true,slate=true,ink=true}
local catalog,revision=nil,0
local requested,pending={},{}
local function hex(s,a,b) return tonumber(string.sub(s,a,b),16) end

-- Use UTF-16 in Kahlua. The standalone Lua 5.1 test runtime supplies UTF-8.
local utf16=pcall(string.char,256)
local function nextCode(text,i)
    local a=string.byte(text,i)
    if utf16 or a<128 then return a,i+1 end
    local b=string.byte(text,i+1)
    if not b or b<128 or b>191 or a<194 then return -1,i+1 end
    if a<224 then return (a-192)*64+b-128,i+2 end
    local c=string.byte(text,i+2)
    if a>=240 or not c or c<128 or c>191 or (a==224 and b<160) then return -1,i+1 end
    return (a-224)*4096+(b-128)*64+c-128,i+3
end

-- B42 exposes Java UTF-16 code units. A surrogate or an absent BMP character
-- rejects this annotation as a whole before layout, so there is no lost suffix.
local function covers(self,cp)
    if cp==10 or cp==13 then return true end
    if cp>=0xD800 and cp<=0xDFFF then return false end
    local known=self.coverage[cp]
    if known~=nil then return known end
    local ranges=self.data.ranges
    local low,high=0,#ranges/8-1
    while low<=high do
        local mid=math.floor((low+high)/2)
        local i=mid*8+1
        if cp<hex(ranges,i,i+3) then high=mid-1
        elseif cp>hex(ranges,i+4,i+7) then low=mid+1
        else self.coverage[cp]=true;return true end
    end
    return false
end

-- Only decode the records used by this canvas or map. Indices in the compact
-- record are Unicode, page, x, y, width, height, biased bearings and advance.
local function glyph(self,cp)
    local cached=self.glyphs[cp]
    if cached then return cached end
    local s=self.data.metrics
    local low,high=0,self.data.count-1
    while low<=high do
        local mid=math.floor((low+high)/2)
        local i=mid*21+1
        local key=hex(s,i,i+3)
        if cp<key then high=mid-1
        elseif cp>key then low=mid+1
        else
            local g={page=hex(s,i+4,i+4)+1,x=hex(s,i+5,i+7),y=hex(s,i+8,i+10),
                w=hex(s,i+11,i+12),h=hex(s,i+13,i+14),dx=hex(s,i+15,i+16)-128,
                dy=hex(s,i+17,i+18)-128,advance=hex(s,i+19,i+20)}
            self.glyphs[cp]=g
            return g
        end
    end
end

-- The atlas and AngelCode faces expose one immutable authored metric contract.
-- Consumers use this for layout while draw() keeps the ink-top adjustment.
-- Keeping the values together prevents a font-ready transition from mixing
-- glyph height from the atlas with a native line height.
function Adapter:metrics(font)
    if not self._metrics then
        self._metrics={
            height=self.data.inkHeight,
            lineHeight=self.data.lineHeight,
            inkTop=self.data.inkTop,
            baseline=self.data.inkTop+self.data.inkHeight,
            revision=self.revision
        }
    else
        self._metrics.revision=self.revision
    end
    return self._metrics
end
function Adapter:height(font) return self:metrics(font).height end
function Adapter:lineHeight(font) return self:metrics(font).lineHeight end
function Adapter:display(font,text) return text end
function Adapter:measure(font,text)
    if text=="" then return 0 end
    if self.face then return self.face:getWidth(text,true) end
    local width=0
    local i,cp=1,nil
    while i<=#text do
        cp,i=nextCode(text,i)
        local g=glyph(self,cp)
        if not g then return nil end
        width=width+g.advance
    end
    return width
end

local function draw(self,ui,text,x,y,scale,ink)
    y=y-self.data.inkTop*scale
    if self.face then
        -- AngelCodeFont draws in screen space. ISUI subtextures take local coordinates.
        if ui.getAbsoluteX then x=x+ui:getAbsoluteX() end
        if ui.getAbsoluteY then y=y+ui:getAbsoluteY() end
        if ui.getXScroll then x=x+ui:getXScroll() end
        if ui.getYScroll then y=y+ui:getYScroll() end
        self.face:drawString(x,y,scale,text,ink.r,ink.g,ink.b,ink.a)
    else
        local advance=0
        local i,cp=1,nil
        while i<=#text do
            cp,i=nextCode(text,i)
            local g=glyph(self,cp)
            if cp~=32 and cp~=0x3000 then
                ui:drawSubTexture(self.textures[g.page],g.x,g.y,g.w,g.h,
                    x+(advance+g.dx)*scale,y+g.dy*scale,g.w*scale,g.h*scale,ink.a,ink.r,ink.g,ink.b)
            end
            advance=advance+g.advance
        end
    end
end

local function finish(self,issue)
    pending[self.id]=nil
    self.issue=issue
    revision=revision+1
    self.revision=revision
end
function Adapter:draw(ui,font,text,x,y,scale,ink)
    if text=="" then return end
    if ui._cmlFontBatch then return ui:drawCanvasFont(self,font,text,x,y,scale,ink) end
    if not self.issue then
        local ok=pcall(draw,self,ui,text,x,y,scale,ink)
        if ok then return end
        finish(self,"missing")
    end
    if ui.drawTextZoomed then ui:drawTextZoomed(text,x,y,scale,ink.r,ink.g,ink.b,ink.a,font) end
end

local function open(self)
    local id=self.id
    local dir="media/cmlfonts/"..id.."/"
    if id=="ink" then
        self.glyphs={}
        self.textures={assert(getTexture(dir.."face_0.png")),assert(getTexture(dir.."face_1.png"))}
    else
        self.face=assert(AngelCodeFont.new(dir.."face.fnt",""))
    end
    self.started=getTimestampMs and getTimestampMs()
end
local function ready(self)
    if self.face then
        if self.face:isLoading() then return false end
        assert(self.face:getLineHeight()==self.data.lineHeight and not self.face:isSdf())
        assert(self.face:getWidth("ABC 123",true)>0)
    else
        for i=1,2 do
            local tex=self.textures[i]
            if tex.isFailure and tex:isFailure() then error("texture failed") end
            if tex.isReady then
                if not tex:isReady() then return false end
            elseif tex:isEmpty() then return false end
            assert(tex:getWidth()==2048 and tex:getHeight()==2048)
        end
    end
    return true
end
local function check(self)
    local ok,done=pcall(ready,self)
    if not ok then finish(self,"missing")
    elseif done then finish(self,nil)
    elseif self.started and getTimestampMs and getTimestampMs()-self.started>=10000 then finish(self,"missing") end
end
function Fonts.poll()
    for _,self in pairs(pending) do check(self) end
    return revision
end
function Fonts.revision() return revision end

-- The native line box includes ascenders and leading. These are median
-- (top,height) pairs from B42's Small/Medium/Large BMFonts at 1x through
-- 4x, sampled at alpha 96. SDF caps use the alpha 128 contour.
local native={
    -- line   CN ideographs, CN Latin, EN Latin
    [19]={4,12,5,10,5,9}, [26]={6,17,8,13,7,12},
    [29]={6,19,8,15,8,14}, [33]={7,22,9,18,9,16},
    [38]={8,25,11,20,10,18}, [40]={9,25.5,12,20,10,20},
    [45]={10,29,13,23,12,22}, [50]={11,32,14,26,13,24}
}
local inkSamples={reed={7,28,9,23},rice={6,28,9,23},
    slate={6,28,8,24},ink={5,29,9,23}}
local function ideographs(text)
    local i,cp=1,nil
    while i<=#text do
        cp,i=nextCode(text,i)
        if (cp>=0x2E80 and cp<=0x9FFF) or (cp>=0xAC00 and cp<=0xD7AF)
            or (cp>=0xF900 and cp<=0xFAFF) or (cp>=0xFF01 and cp<=0xFF60) then return true end
    end
    return false
end
local function nativeHeight(font)
    local tm=getTextManager and getTextManager() or TextManager and TextManager.instance
    local h=font and tm and tm.getFontHeight and tm:getFontHeight(font)
    if type(h)=="number" and h>0 then return h end
end
local environment,themeVersion,lastCheck=0,nil,nil
local lastTheme,lastLanguage,lastSmall,lastMedium,lastLarge
local canvasDefault
function Fonts.bindTheme(getVersion,getCanvasFont) themeVersion,canvasDefault=getVersion,getCanvasFont end
function Fonts.environmentRevision()
    local version=themeVersion and themeVersion()
    local now=getTimestampMs and getTimestampMs()
    if version==lastTheme and now and lastCheck and now>=lastCheck and now-lastCheck<100 then return environment end
    lastCheck=now
    local lang=Locale.languageCode()
    local s=nativeHeight(UIFont and UIFont.Small)
    local m=nativeHeight(UIFont and UIFont.Medium)
    local l=nativeHeight(UIFont and UIFont.Large)
    if version~=lastTheme or lang~=lastLanguage or s~=lastSmall or m~=lastMedium or l~=lastLarge then
        lastTheme,lastLanguage,lastSmall,lastMedium,lastLarge=version,lang,s,m,l
        environment=environment+1
    end
    -- A throttled check returns no height. Only reuse a fresh measurement.
    return environment,s
end
-- Return the actual draw scale and the offset from the native line origin.
-- Adapter.draw and ProjectedFonts already subtract the atlas inkTop.
function Fonts.fit(face,slot,font,context,text)
    local sample=face and face.data and inkSamples[face.id]
    if not sample then
        local h=face and face.height and face:height(font) or nativeHeight(font)
        return slot/(h or slot),0
    end
    local cjk=ideographs(text or "")
    local top,height,ref
    if context=="sdf" and not cjk then
        top,height,ref=12,23,45
    else
        ref=context=="ui" and slot or nativeHeight(font)
        if not native[ref] then ref=native[slot] and slot or 33 end
        local pair=cjk and 1 or (Locale.isChinese() and 3 or 5)
        top,height=native[ref][pair],native[ref][pair+1]
    end
    local index=cjk and 1 or 3
    local scale=slot/ref*height/sample[index+1]
    return scale,slot/ref*top-(sample[index]-face.data.inkTop)*scale
end

local function metadata(id)
    if catalog==nil then
        local ok,data=pcall(require,"generated/CML_CanvasFontsData")
        catalog=ok and type(data)=="table" and data or false
    end
    local d=catalog and catalog[id]
    if type(d)~="table" or d.version~=1 or d.id~=id or d.pages~=2 or type(d.ranges)~="string"
        or #d.ranges%8~=0 or #d.ranges==0 or type(d.inkHeight)~="number" or d.inkHeight<=0
        or type(d.inkTop)~="number" or type(d.lineHeight)~="number" or d.lineHeight<=0
        or type(d.count)~="number" then return nil end
    if id=="ink" and (type(d.metrics)~="string" or #d.metrics~=21*d.count) then return nil end
    return d
end
function Fonts.resolve(style,text)
    local id=style and style.fontId
    if id==nil then return nil,nil end
    if id=="@follow" and style.fontVersion==1 then id=Fonts.followFont() end
    if id=="native" then return nil,nil end
    if not builtin[id] or style.fontVersion~=1 then return nil,"missing" end
    local self=requested[id]
    if not self then
        local d=metadata(id)
        if not d then return nil,"missing" end
        self=setmetatable({id=id,data=d,coverage={},revision=revision},Adapter)
        requested[id]=self
    end
    if self.issue=="missing" then return nil,"missing" end
    text=text or ""
    local i,cp=1,nil
    while i<=#text do
        cp,i=nextCode(text,i)
        if not covers(self,cp) then return nil,"glyph" end
    end
    if not self.attempted then
        self.attempted=true
        self.issue="loading"
        pending[id]=self
        if pcall(open,self) then check(self) else finish(self,"missing") end
    end
    if self.issue then return nil,self.issue end
    return self,nil
end

function Fonts.followFont()
    local face=canvasDefault and canvasDefault()
    return builtin[face] and face or "native"
end
-- BMFont pages are opened only for projection. Keep their failure state
-- separate so a missing split API cannot disable horizontal panel fonts.
local indexes={reed="generated/CML_ProjectedReed",rice="generated/CML_ProjectedRice",slate="generated/CML_ProjectedSlate"}
local function openPages(state,id,count)
    local dir="media/cmlfonts/"..id.."/"
    local raw=require(indexes[id])
    assert(type(raw)=="string" and #raw==21*count)
    state.data={metrics=raw,count=count}
    state.textures={assert(getTexture(dir.."face_0.png")),assert(getTexture(dir.."face_1.png"))}
    state.started=getTimestampMs and getTimestampMs()
end
function Adapter:projectPages()
    if self.issue then return nil,self.issue end
    if self.id=="ink" then return self end
    if not self.pages then
        local state={id="project-"..self.id,glyphs={},issue="loading"}
        self.pages=state
        pending[state.id]=state
        if pcall(openPages,state,self.id,self.data.count) then check(state) else finish(state,"missing") end
    end
    if self.pages.issue then return nil,self.pages.issue end
    return self.pages
end
function Adapter:drawFlat(ui,text,x,y,scale,ink)
    return draw(self,ui,text,x,y,scale,ink)
end
Fonts.nextCode=nextCode
Fonts.glyph=glyph
return Fonts
