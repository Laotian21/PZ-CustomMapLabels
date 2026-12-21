-- Annotation metadata stays attached to the editable, exportable note.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local A=require("CML_CanvasAnnotations")
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local Geo=require("CML_CanvasGeometry")
local E=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local function pt(x,y) return {x=x,y=y} end
local d=assert(M.new("annotations"))
local c=assert(C.new(d))
local first=A.number(d,pt(30,30),"default")
assert(first.text=="1" and first.numbered and first.style.align=="center")
assert(c:create(first) and A.tool(c:selected())=="number")
local id=c:selected().id
assert(c:create(A.number(d,pt(55,30),"default")) and c:selected().text=="2")
assert(c:setSelection({id}) and c:updateSelected({text="42"}) and A.nextNumber(d)=="43")
for _,text in ipairs({"","0","01","-1","1.5","2e3","3 ","7\n","1000000"}) do
    assert(not M.validNumber(text) and not c:updateSelected({text=text}),text)
end
assert(c:updateSelected({text="999999"}) and not A.number(d,pt(90,50)))
assert(c:undoOnce() and A.nextNumber(d)=="43" and d.items[2].text=="2")
local v=A.callout(pt(-5,6),pt(20,6),"default",{ink="#123456"})
v.text="First floor\nSupplies"
assert(c:create(v))
v=c:selected()
assert(A.tool(v)=="callout" and M.pointCount(v)==2)
assert(not c:updateSelected({leader={x=1}}) and not c:updateSelected({leader={x=1,y=5,z=0}}))
assert(not c:updateSelected({leader=pt(1,1e9)}) and not c:updateSelected({numbered=true,text="1"}))
assert(Geo.contains(v,4,6,.1) and not Geo.contains(v,1,8,.1))
local box={kind="rect",x1=0,y1=0,x2=10,y2=10}
local r=assert(E.inspect(d,box))
assert(#r.crossed==1 and #r.included==0 and #r.selected==0 and #r.excluded==2)
local part=assert(E.makeDocument(d,box,{includeCrossing=true}))
assert(#part.items==1 and part.items[1].leader.x==-5 and part.items[1].text==v.text)
assert(#E.inspect(d,{kind="rect",x1=-10,x2=21,y1=5,y2=7}).included==1)
local decoded=assert(Share.decode(assert(Share.encode(assert(M.decode(assert(M.encode(d))))))))
assert(decoded.doc.items[1].text=="42" and decoded.doc.items[1].numbered and decoded.doc.items[2].text=="2")
local back=decoded.doc.items[3]
assert(back.leader.y==6 and back.x==20 and back.style.ink=="#123456")
Geo.translate(back,2,4)
assert(back.leader.x==-3 and back.x==22 and back.y==10 and back.leader.y==10)
Geo.scale(back,pt(0,0),2,2)
assert(back.x==44 and back.leader.x==-6 and back.leader.y==20)
local a,b=A.connector(box,30,5)
assert(a.x==10 and a.y==5 and b.x==30 and b.y==5 and not A.connector(box,8,8))
print("test_p4_annotations: all assertions passed")
