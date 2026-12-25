if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end

local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")

local doc=assert(Model.new("m4-follow"))
doc.layers[2]={id="hidden",visible=false}
doc.layers[3]={id="locked",locked=true}
local function add(id,kind,font,layer,locked)
    local style
    if font then style={fontId=font,fontVersion=1,lineStyles={{line=1,fontId="native",bold=false}}} end
    assert(Model.add(doc,{id=id,kind=kind,x=1,y=2,text="Text",style=style,layerId=layer,locked=locked}))
end
add("explicit_ink","text","ink")
add("legacy_native","note")
doc.items[1].style.lineColors={"#FF0000"}
add("already","text","@follow")
add("hidden_note","note","rice","hidden")
add("locked_layer","text","reed","locked")
add("locked_object","note","ink",nil,true)
assert(Model.add(doc,{kind="circle",cx=1,cy=2,r=3}))
local c=assert(Controller.new(doc))
local before=Model.encode(doc)
assert(c:fontResetCount()==2 and not c:resetTextFontsToFollow(3))
assert(#c.undo==0 and Model.encode(doc)==before)
local ok,count=c:resetTextFontsToFollow(2)
assert(ok and count==2 and #c.undo==1 and c:fontResetCount()==0)
assert(doc.items[1].style.fontId=="@follow" and doc.items[2].style.fontId=="@follow")
assert(doc.items[1].style.lineStyles[1].fontId=="native" and doc.items[1].style.lineStyles[1].bold==false)
assert(doc.items[4].style.fontId=="rice" and doc.items[5].style.fontId=="reed" and doc.items[6].style.fontId=="ink")
assert(not doc.items[1].style.lineColors and doc.items[1].style.lineStyles[1].ink=="#FF0000")
assert(c:resetTextFontsToFollow(0) and #c.undo==1)
assert(c:undoOnce() and c:fontResetCount()==2 and not doc.items[2].style and doc.items[1].style.fontId=="ink")
assert(doc.items[1].style.lineColors[1]=="#FF0000" and not doc.items[1].style.lineStyles[1].ink)
assert(c:redoOnce() and c:fontResetCount()==0 and doc.items[2].style.fontVersion==1)
print("M4 canvas font follow reset PASS")
