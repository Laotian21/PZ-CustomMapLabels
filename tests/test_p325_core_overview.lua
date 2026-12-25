if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local O=require("CML_UnifiedMarkers")
local rows=O.collect({
    canvas={{id="c1",key="note",type="text",x=10,y=10,text="Board"}},
    personal={{id="p1",key="CML_Local_p1",kind="text",x=20,y=20,textCn="Personal"}},
    vanillaNotes={{id="n1",key="note",type="text",x=30,y=30,text="Vanilla"}},
    vanillaIcons={{id="i1",key="icon",type="icon",x=40,y=40,text="Map icon"}},
    packs={{id="pack1",key="poi",type="text",x=50,y=50,text="Pack"}},
})
assert(#rows==5 and rows[1].uid)
local a=O.filter(rows,{sources={canvas=false},types={icon=false},query="vanilla"})
assert(#a==1 and a[1].source=="vanilla_note")
local b=O.filter(rows,{viewportOnly=true,viewport={x1=0,y1=0,x2=25,y2=25}})
assert(#b==2)
local c=O.count(rows);assert(c.total==5 and c.bySource.canvas==1 and c.byType.icon==1)
local canvas,personal
for _,row in ipairs(rows) do
    if row.source=="canvas" then canvas=row elseif row.source=="personal" then personal=row end
end
assert(O.actions(canvas)[1]=="inspect")
assert(O.actions(personal)[1]=="copy_to_canvas")
local copied=false
assert(O.copyToCanvas(personal,function(r) copied=r.uid end) and copied==personal.uid)
assert(not O.copyToCanvas(canvas,function() return true end))
assert(not O.dispatch(canvas,"delete",{}))
print("P3.25 unified marker overview filtering and safe ownership actions passed")
