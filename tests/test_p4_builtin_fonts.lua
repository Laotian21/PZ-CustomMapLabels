if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local function eq(a,b,msg) if a~=b then error((msg or "mismatch").." got "..tostring(a).." expected "..tostring(b)) end end
local calls,probes,clock,loads,draws,tiles=0,0,100,0,{},{}
local loading,textureReady=true,false
local Layout=require("CML_TextLayout")
local Fonts=require("CML_CanvasFonts")
local function style(id) return {fontId=id,fontVersion=1} end
local reed,rice,slate,ink=style("reed"),style("rice"),style("slate"),style("ink")
local function issue(s,text,expected)
    local adapter,why=Fonts.resolve(s,text)
    eq(adapter,nil,"unexpected adapter");eq(why,expected,"issue")
end
function getTimestampMs() return clock end
local face={}
function face:isLoading() probes=probes+1;return loading end
function face:getLineHeight() return 38 end
function face:isSdf() return false end
function face:getWidth(t,advances) assert(advances);return #Layout.splitChars(t)*32 end
function face:drawString(x,y,scale,t,r,g,b,a) draws[#draws+1]={x,y,scale,t,r,g,b,a} end
AngelCodeFont={new=function(path,image)
    eq(image,"");calls=calls+1
    if path=="media/cmlfonts/rice/face.fnt" then error("removed") end
    assert(path=="media/cmlfonts/reed/face.fnt" or path=="media/cmlfonts/slate/face.fnt")
    return face
end}
function getTexture(path)
    eq(path,"media/cmlfonts/ink/face_"..loads..".png")
    loads=loads+1
    return {page=loads,isReady=function() return textureReady end,getWidth=function()return 2048 end,getHeight=function()return 2048 end}
end
local utf16=pcall(string.char,256)
local function u(cp)
    if utf16 then return string.char(cp) end
    return string.char(224+math.floor(cp/4096),128+math.floor(cp/64)%64,128+cp%64)
end
local cn=u(0x529E)..u(0x4ED3)..u(0x5E93)
local cross=u(0x623F)..u(0x8F66)..u(0x516C)..u(0x56ED)
local bad=cn..u(0x9F98).."ABC"
local smile=CML_JAVA_FIXTURES and CML_JAVA_FIXTURES.EMOJI_GRIN or string.char(240,159,152,128)
local original=bad
issue({},cn,nil);issue(nil,nil,nil);issue(style("../../unknown"),cn,"missing")
issue({fontId="reed",fontVersion=2},cn,"missing");issue({fontId="reed"},cn,"missing")
issue(reed,bad,"glyph");issue(reed,cn..smile,"glyph");issue(reed,u(0xD800),"glyph")
eq(bad,original);eq(Fonts.poll(),0);eq(calls+loads,0,"lazy resources")
issue(reed,cn,"loading");issue(reed,cn,"loading");eq(calls,1);eq(probes,1)
local before=Fonts.poll();eq(before,0);eq(probes,2)
loading=false
local ready=Fonts.poll();assert(ready>before);eq(Fonts.poll(),ready);eq(probes,3)
local a,why=Fonts.resolve(reed,cn.."\r\nA<br>B")
eq(why,nil);eq(a:height(),29);eq(a:measure(nil,cn),96);eq(a:display(nil,cn),cn);eq(a.revision,ready)
eq(Fonts.resolve(reed,cn),a);eq(calls,1);issue(reed,bad,"glyph")
local color={r=.1,g=.2,b=.3,a=.4}
local ui={getAbsoluteX=function()return 100 end,getAbsoluteY=function()return 50 end,
    getXScroll=function()return -4 end,getYScroll=function()return 3 end}
a:draw(ui,"Small",cn,10,30,2,color)
eq(#draws,1);eq(draws[1][1],106);eq(draws[1][2],71);eq(draws[1][3],2);eq(draws[1][4],cn)
eq(draws[1][5],.1);eq(draws[1][6],.2);eq(draws[1][7],.3);eq(draws[1][8],.4)
local batched=0
local batch={_cmlFontBatch=true,drawCanvasFont=function(_,adapter,font,text,x,y,z,c)
    batched=batched+1;eq(adapter,a);eq(font,"Small");eq(text,cn);eq(x,3);eq(y,4);eq(z,.5);eq(c,color)
end}
a:draw(batch,"Small",cn,3,4,.5,color);eq(batched,1);eq(#draws,1)
issue(rice,u(0x2192),"glyph");eq(calls,1);issue(rice,cn,"missing");issue(rice,cn,"missing");eq(calls,2)
loading=true;issue(slate,cn,"loading");clock=clock+10001;Fonts.poll();issue(slate,cn,"missing");eq(calls,3)
local idle=Fonts.poll();issue(ink,cross,"loading");eq(loads,2);eq(Fonts.poll(),idle)
textureReady=true;assert(Fonts.poll()>idle)
local cache=assert(Fonts.resolve(ink,cross))
eq(cache:height(),30);eq(cache:measure(nil,cross),128);eq(cache:measure(nil,""),0)
function ui:drawSubTexture(tex,sx,sy,sw,sh,x,y,w,h,alpha,r,g,b)
    assert(sx>=0 and sy>=0 and sx+sw<=2048 and sy+sh<=2048)
    eq(w,sw*.5);eq(h,sh*.5);eq(alpha,.4);eq(r,.1);eq(g,.2);eq(b,.3)
    tiles[#tiles+1]={page=tex.page,x=x,y=y}
end
cache:draw(ui,"Small",cross,7,8,.5,color)
eq(#tiles,4);eq(tiles[1].page,1);eq(tiles[2].page,2);eq(tiles[3].page,1);eq(tiles[4].page,1)
assert(tiles[1].x>=6 and tiles[1].x<10 and tiles[1].y>=6 and tiles[1].y<11)
assert(tiles[4].x>=54 and tiles[4].x<60)
issue(ink,cross..smile,"glyph");eq(loads,2)
local CanvasText=require("CML_CanvasText")
local item=CanvasText.new{text=cn.."\nABC",adapter=a,style={font="Small",scale=.5,stroke=1,halo={a=1}}}
eq(item.width,48);eq(item.fontHeight,29);eq(item:draw(ui,5),18);eq(#draws,19);eq(item.text,cn.."\nABC")
local fallback=0
function ui:drawTextZoomed(t) eq(t,cn);fallback=fallback+1 end
function face:drawString() error("resource discarded") end
local old=Fonts.poll();a:draw(ui,"Small",cn,3,4,1,color);eq(fallback,1);assert(Fonts.poll()>old)
issue(reed,cn,"missing");eq(calls,3)
print("PASS builtin font selection, safe fallback, polling, screen coordinates, cached subtextures and batch")
