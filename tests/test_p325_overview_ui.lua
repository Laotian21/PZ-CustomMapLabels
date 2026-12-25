-- P3.25 UI wiring contract test.  This stays engine-neutral and exercises the
-- provider rows consumed by CML_UnifiedMarkersUI, including B42 ownership rules.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local O=require("CML_UnifiedMarkers")
local rows={}
for i=1,20 do rows[#rows+1]={id="c"..i,type="text",x=i,y=i,text="Canvas "..i} end
rows[#rows+1]={id="n1",source="vanilla_note",type="text",x=40,y=40,text="Note"}
rows[#rows+1]={id="i1",source="vanilla_icon",type="icon",x=50,y=50,text="Icon"}
rows[#rows+1]={id="p1",source="pack",type="text",x=60,y=60,text="Pack"}
local all=O.collect({rows=rows});assert(#all==23)
assert(#O.filter(all,{sources={canvas=true,vanilla_note=false}})==22)
assert(#O.filter(all,{types={text=false}})==1 and O.filter(all,{types={text=false}})[1].type=="icon")
assert(#O.filter(all,{viewportOnly=true,viewport={x1=0,y1=0,x2=10,y2=10}})==10)
assert(#O.filter(all,{query="pack"})==1)
local by={}
for _,r in ipairs(all) do by[r.source]=r end
assert(O.actions(by.canvas)[1]=="inspect")
assert(O.actions(by.vanilla_note)[1]=="copy_to_canvas")
assert(O.actions(by.vanilla_icon)[2]=="edit_original")
assert(O.actions(by.pack)[1]=="open_pack")
assert(not O.copyToCanvas(by.pack,function() return true end))
local stale=false
assert(O.dispatch(by.vanilla_note,"copy_to_canvas",{copy_to_canvas=function() stale=true;return true end}))
assert(stale)
assert(not O.dispatch(by.vanilla_note,"edit_original",{edit_original=function() return false,"stale" end}))
assert(not O.dispatch(by.vanilla_note,"delete",{}))
local unknown=O.collect({rows={{id="u",source="vanilla_note",isUserDefined=nil,isShared=nil}}})[1]
assert(unknown and O.actions(unknown)[1]=="copy_to_canvas")
print("P3.25 unified overview UI provider contract passed")
