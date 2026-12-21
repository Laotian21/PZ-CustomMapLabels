if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local probes=0
local tm={getFontHeight=function() return 10 end,MeasureStringX=function(_,font,text)
    probes=probes+1
    return #text*10
end}
function getTextManager() return tm end
local CanvasText=require("CML_CanvasText")
local Json=require("CML_Json")
local function eq(a,b,msg) if a~=b then error("ASSERT "..msg.." "..tostring(a).." != "..tostring(b)) end end
local shown={}
local screen={drawTextZoomed=function(_,text,x,y,scale,r,g,b,a,font)
    shown[#shown+1]={text=text,x=x,y=y,scale=scale,r=r,g=g,font=font}
end}
local list=CanvasText.new{text="abcd\r\nx\ry",style={layout="list",fontSize=10,titleSize=20,
    wrapWidth=40,align="right",ink={g=.25},titleInk={r=.8},lineColors={{r=.4},{r=.3},{r=.2}}}}
eq(#list.lines,4,"title wraps at title size")
eq(list.width,40,"title width")
eq(list.height,72,"title spacing")
eq(list:setPosition(5,7,.5):draw(screen,4),4,"draw count")
eq(list.bounds.right,25,"scaled width")
eq(list.bounds.bottom,43,"scaled height")
eq(shown[2].scale,1,"scaled title")
eq(shown[2].r,.8,"title override on wrap")
eq(shown[2].g,.25,"inherited green")
eq(shown[3].x,20,"right aligned body")
eq(shown[3].y,31,"body follows wrapped title")
eq(shown[3].r,.3,"body uses source ink")
eq(shown[4].r,.2,"lone CR advances color")
list:setStyle{titleSize=10,lineHeight=5}
eq(#list.lines,3,"size invalidation")
eq(list.height,20,"last glyph fits tight leading")
local cols=CanvasText.new{text="abc<BR />z\r\nxx<LINE>y\\n",style={layout="columns",columnGap=5,
    align="center",scale=2,lineColors={["2"]={r=.2},["3"]={r=.3}}}}
eq(cols.width,120,"two scaled gaps and trailing empty column")
eq(cols.height,48,"tallest column")
shown={}
cols:draw(screen,3)
eq(shown[2].x,20,"center in first column")
eq(shown[2].y,24,"inline break")
eq(shown[2].r,.2,"inline ink")
eq(shown[3].r,.3,"next column ink")
eq(shown[3].x,70,"column shift")
eq(shown[3].y,0,"column reset")
eq(shown[4].x,80,"second column centered")
local count=probes
cols:setStyle{columnGap=0,align="left",lineHeight=14}
eq(probes,count,"spacing reuses widths")
eq(cols.width,100,"zero gap")
eq(cols.height,56,"leading update")
local cn=Json.decode('"\\u4e2d\\u6587"')
local emoji=Json.decode('"\\ud83d\\ude00"')
local raw=cn.."10L\n-1F"..emoji.."1.5kg"
local v=CanvasText.new{text=raw,style={layout="vertical",columnGap=4,align="center",lineColors={{r=.5},{r=.4}}}}
eq(v.lines[1]..v.lines[2],cn,"upright CJK")
eq(v.lines[3],"10L","volume")
eq(v.lines[4],"-1F","floor")
eq(v.lines[5],emoji,"intact supplementary glyph")
eq(v.lines[6],"1.5kg","decimal unit")
eq(v.sourceLines[5],2,"vertical source")
eq(v.height,36,"three rows")
eq(v.width,84,"widest token per column")
count=probes
for i=1,30 do
    shown={}
    v:setPosition(i,i*2,2):draw(screen,4)
end
eq(probes,count,"pan zoom uses cached cells")
eq(shown[4].r,.4,"vertical ink")
eq(shown[4].x,118,"vertical centered token")
eq(shown[4].y,60,"top of column")
eq(v.bounds.right,198,"vertical right edge")
eq(v.bounds.bottom,132,"vertical bottom edge")
eq(v.text,raw,"raw pasted source preserved")
local adapter={revision=1,calls=0,advance=6}
function adapter:display(font,text) return text:upper() end
function adapter:height(font) return 15 end
function adapter:measure(font,text) self.calls=self.calls+1 return #text*self.advance end
function adapter:draw(ui,font,text,x,y,scale,ink) ui:drawTextZoomed(text,x,y,scale,ink.r,ink.g,ink.b,ink.a,font) end
local ext=CanvasText.new{adapter=adapter,text="ab\nab",style={layout="columns",columnGap=1,stroke=1,halo={a=1}}}
eq(ext.width,25,"adapter width")
eq(ext.height,17,"adapter height")
eq(adapter.calls,1,"duplicate row measured once")
shown={}
eq(ext:draw(screen,3),18,"adapter outlines")
eq(shown[9].text,"AB","adapter display")
eq(ext.text,"ab\nab","display cannot rewrite source")
adapter.advance=10
adapter.revision=2
ext:setStyle{}
eq(ext.width,41,"adapter revision invalidation")
eq(ext.sourceLines[2],2,"unchanged breaks")
eq(ext.style.adapter,nil,"adapter outside authored style")
print("P4 GUIDE LAYOUT PASS")
