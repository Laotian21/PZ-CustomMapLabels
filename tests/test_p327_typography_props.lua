if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end

UIFont={Small="Small"}
function getTextManager()
    return {getFontHeight=function() return 16 end,MeasureStringX=function(_,_,text) return #text*8 end}
end

local Model=require("CML_CanvasModel")
local CanvasText=require("CML_CanvasText")
local Controller=require("CML_CanvasController")

local doc=assert(Model.new("p327"))
assert(doc.version==5 and doc.format==Model.FORMAT_V5)
local text={id="text_1",kind="text",x=10,y=20,text="中文AB",style={ink={r=1,g=1,b=1,a=1},letterSpacing=4,lineSpacing=3,paragraphSpacing=7,opacity=.75,background={r=0,g=0,b=0,a=.5},backgroundBorder={r=1,g=1,b=1,a=1},padding=4,stroke=2,halo={r=1,g=1,b=1,a=1},shadow={color={r=0,g=0,b=0,a=1},strength=.3},glow={color={r=1,g=1,b=1,a=1},strength=.2}}}
assert(Model.add(doc,text))
assert(Model.validate(doc))
local raw,dto=assert(Model.serialize(doc))
assert(dto.version==5 and dto.format==Model.FORMAT_V5 and raw:find("letterSpacing",1,true))
local decoded=assert(Model.decode(raw))
assert(decoded.version==5 and decoded.items[1].style.letterSpacing==4)

local old={format=Model.FORMAT_V4,version=4,boardId="legacy",revision=0,layers={{id="default",visible=true,locked=false}},items={}}
assert(Model.validate(old))
local upgraded,updto=assert(Model.serialize(old))
assert(updto.version==5 and updto.format==Model.FORMAT_V5)

local c=assert(Controller.new(doc))
assert(c:selectObjects({"text_1"},"text_1"))
assert(c:batchEdit({style={letterSpacing=8,lineSpacing=5,paragraphSpacing=9,opacity=.5}}))
local item=c:selected()
assert(item.style.letterSpacing==8 and item.style.lineSpacing==5 and item.style.paragraphSpacing==9 and item.style.opacity==.5)
assert(#c.undo==1 and c:undoOnce())
assert(c:selected().style.letterSpacing==4)

local t=CanvasText.new{text="甲乙\n丙",style={font=UIFont.Small,ink={r=1,g=1,b=1,a=1},letterSpacing=4,lineSpacing=3,paragraphSpacing=7,opacity=.5}}
assert(t.width>0 and t.height>0 and t.style.opacity==.5)
local plain=CanvasText.new{text="甲乙",style={font=UIFont.Small,ink={r=1,g=1,b=1,a=1}}}
local spaced=CanvasText.new{text="甲乙",style={font=UIFont.Small,ink={r=1,g=1,b=1,a=1},letterSpacing=4}}
assert(spaced.width>plain.width,"letter spacing must affect measured width")
print("P3.27a typography, V5 model and batch properties passed")
