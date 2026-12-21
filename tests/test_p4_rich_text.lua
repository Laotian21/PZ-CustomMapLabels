-- Exercise the actual display list, line metrics and authoring round trip.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local waiting,measures=true,0
local tm={getFontHeight=function() return 16 end,MeasureStringX=function(_,_,s) return #s*8 end}
function getTextManager() return tm end
local drawn={}
local function noop() end
AngelCodeFont={new=function(path)
    local id=assert(path:match("cmlfonts/(%a+)/face.fnt"))
    return {
        isLoading=function() return id=="rice" and waiting end,
        isSdf=function() return false end,
        getLineHeight=function() return id=="rice" and 39 or 38 end,
        getWidth=function(_,s)
            measures=measures+1
            return #s*(id=="reed" and 29 or 22)
        end,
        drawString=function(_,x,y,scale,line)
            drawn[#drawn+1]={id=id,text=line,x=x,y=y}
        end,
    }
end}
local M=require("CML_CanvasModel")
local T=require("CML_CanvasText")
local R=require("CML_CanvasRenderer")
local J=require("CML_Json")
local E=require("CML_CanvasExport")
local S=require("CML_CanvasShare")
local api={dx=0,dy=0}
function api:getZoomF() return 13 end
function api:getWorldScale() return 1 end
function api:worldToUIX(x,y) return x+self.dx end
function api:worldToUIY(x,y) return y+self.dy end
local ui={width=800,height=600,mapAPI=api,setStencilRect=noop,clearStencilRect=noop,
    drawRect=noop,drawRectBorder=noop,drawPolygon=noop,
    drawTextZoomed=function(_,text,x,y,scale,r,g,b,a)
        drawn[#drawn+1]={id="native",text=text,x=x,y=y,r=r,g=g,b=b,a=a}
    end}
local doc=assert(M.new("floors"))
local style={layout="list",fontId="reed",fontVersion=1,fontSize=16,titleSize=32,titleInk="#000000",
    lineStyles={{line=1,ink="#FF0000",fontSize=24,bold=true},
        {line=2,ink="#00FF00",fontId="native",fontSize=12},
        {line=3,ink="#0000FF",fontId="rice",fontVersion=1,fontSize=18}}}
assert(M.add(doc,{kind="text",x=42,y=76,text="2F\n1F\n-1F",style=style}))
local function draw()
    drawn={}
    assert(R.draw(ui,doc,{synchronous=true})==1)
    return ui._cmlCanvasCache.objects[doc.items[1]]
end
local before=assert(M.encode(doc))
local first=draw()
assert(first.fontIssue=="loading" and first.text.runs[1].face.id=="reed")
assert(not first.text.runs[2].face and not first.text.runs[3].face)
waiting=false
local rec=draw()
assert(rec~=first and not rec.fontIssue)
local t=rec.text
assert(t.runs[1].face.id=="reed" and not t.runs[2].face and t.runs[3].face.id=="rice")
assert(t.inks[1].r==1 and t.inks[2].g==1 and t.inks[3].b==1)
assert(t.ys[2]==27 and t.ys[3]==40.5 and t.height==60.75)
assert(#drawn==4 and drawn[1].id=="reed" and drawn[2].id=="reed")
assert(drawn[3].id=="native" and drawn[3].g==1 and drawn[4].id=="rice")
assert(R.hitTest(ui,doc,t.x+3,t.y+t.height-2)==doc.items[1])
assert(not R.hitTest(ui,doc,t.x+3,t.y+t.height+12))
local measured=measures
api.dx,api.dy=60,45
assert(draw()==rec and measures==measured and drawn[3].x==102)
assert(M.encode(doc)==before)
local part,report=assert(E.makeDocument(doc,{kind="full"}))
local bundle=assert(S.decode(assert(S.encode(part,report.source))))
assert(bundle.doc.items[1].style.lineStyles[2].fontId=="native")
assert(bundle.doc.items[1].style.lineStyles[1].bold and M.encode(doc)==before)
local bad=assert(J.decode('"\\u9f98"'))
assert(M.update(doc,doc.items[1].id,{text="2F\n1F\n"..bad.." END"}))
local missing=draw()
assert(missing.fontIssue=="glyph" and missing.text.runs[1].face.id=="reed")
assert(not missing.text.runs[3].face and drawn[#drawn].text:sub(-3)=="END")
-- Inline breaks and wrapped fragments keep the style of their hard row.
local a=T.new{text="ABC<br>DE\r\nFG\\nH",style={fontSize=16,layout="columns",wrapWidth=17,
    lineStyles={{line=1,ink="#F00000",bold=true},{line=2,fontSize=24,ink="#0011CC"}}}}
assert(#a.lines==6 and a.columns[3]==1 and a.columns[4]==2 and a.columns[6]==3)
assert(a.sourceLines[1]==a.sourceLines[2] and a.runs[a.sourceLines[3]].hard==1)
assert(a.inks[2].r==a.inks[1].r and a.inks[3].b>.7 and a.scales[4]==1.5)
local vertical=T.new{text="B!\nX?",style={layout="vertical",fontSize=16,
    lineStyles={{line=2,fontSize=24,bold=true}}}}
assert(#vertical.lines==4 and vertical.columns[3]==2 and vertical.scales[4]==1.5)
-- Effects do not move the text or change its wrapping. Their opacity is
-- multiplied exactly once and the small-size path skips the outer ring.
local e=T.new{x=99,y=84,text="A",style={fontSize=16,lineStyles={{line=1,bold=true}}}}
local width,height=e.width,e.height
drawn={}
assert(e:draw(ui,13)==2)
e:setStyle{shadow={color="#000000",strength=.3},glow={color="#FF0000",strength=.5}}
drawn={}
assert(e:draw(ui,13)==19 and #drawn==19)
assert(drawn[1].r==0 and drawn[1].a==.3 and drawn[2].r==1 and drawn[2].a==.04)
assert(e.width==width and e.height==height and drawn[19].x==99 and drawn[19].y==84)
e:setPosition(99,84,.25)
assert(e:draw(ui,13)==6)
print("PASS rich text, fallback, transforms, effects and share")
