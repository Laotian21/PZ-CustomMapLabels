if package and package.path then package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local S=require("CML_CanvasStyles")
local d=M.new("test")
local function add(v) assert(M.add(d,v)) end
add({kind="rect",id="a",x1=1,y1=1,x2=2,y2=2,style={color="#FF0000",alpha=.7,width=4,fill="#AABBCC",dash={2,3},referenceScale=1,minZoom=12}})
add({kind="text",id="b",text="keep",x=10,y=3,style={stroke=2,fontSize=15,visible=false,minZoom=7,maxZoom=13,referenceScale=2}})
add({kind="circle",id="c",cx=1,cy=2,r=3,style={width=1,rotation=10}})
local c=assert(C.new(d))
assert(c:setSelection({"a"},"a"))
local pick=assert(S.sample(c));assert(pick.style.color.a==.7 and not pick.style.minZoom and not pick.style.referenceScale)
assert(c:setSelection({"b","c"},"b"));assert(not S.sample(c))
local old=d.revision
assert(S.apply(c,pick));assert(d.revision==old+1 and #c.undo==1)
local ok,n=S.apply(c,pick)
assert(ok and n==0 and d.revision==old+1 and #c.undo==1,"same preset must not create undo steps")
local b,x=d.items[2],d.items[3]
assert(b.id=="b" and b.text=="keep" and b.x==10 and b.style.ink.r==1 and b.style.ink.g==0 and b.style.stroke==2 and b.style.width==nil)
assert(b.style.minZoom==7 and b.style.maxZoom==13 and b.style.visible==false and b.style.referenceScale==2)
assert(x.style.dash[2]==3 and x.style.fill=="#AABBCC" and x.style.rotation==10 and x.style.width==4)
assert(c:undoOnce());assert(d.items[3].style.width==1 and not d.items[2].style.ink);assert(c:redoOnce())
d.items[3].locked=true;old=d.revision;assert(not S.apply(c,pick));assert(d.revision==old);d.items[3].locked=nil
local base={referenceScale=6,width=1};local state={drawSample=pick}
local made=S.creation(state,"triangle",base);assert(made.referenceScale==6 and made.width==4 and made.fill and base.width==1)
assert(not S.creation(state,"line",base).fill)
assert(c:setSelection({"b"},"b"));local label=assert(S.sample(c))
assert(S.creation({drawSample=label},"arrow",base).width==1)
local files,fault={},nil
function getModStorage()
    return {exists=function(_,k) return files[k]~=nil end,reader=function(_,k)
        local a=files[k];return {readLine=function() local x=a;a=nil;return x end,close=function() end} end,
        writer=function(_,k) return {write=function(_,raw) files[k]=fault=="partial" and raw:sub(1,12) or raw end,close=function() return fault~="close" end} end,
        delete=function(_,k) files[k]=nil end}
end
for i=1,3 do assert(S.save(i,pick));assert(S.load(i).sample.style.width==4) end
local token=S.load(1).raw;assert(not S.save(1,label));assert(not S.save(1,{kind="text",style={visible=false}},token))
for _,why in ipairs({"partial","close"}) do fault=why;assert(not S.save(1,label,token));assert(S.load(1).raw==token) end
fault=nil;assert(S.save(1,label,token));assert(S.load(1).sample.kind=="text");assert(not S.save(1,pick,token))
files["canvas/styles_v1_1_2.json"]="broken";assert(S.load(1).raw==token)
files["canvas/styles_v1_1_1.json"]="broken";assert(not S.load(1) and not S.save(1,label))
print("Canvas styles passed")
-- Exercise actual popup callbacks with a small map and simulated toolbar dismissal.
UIFont={Small="Small"}
function getText(k) return k end
function getTextManager() return {getFontHeight=function() return 18 end,MeasureStringX=function(_,_,s) return #s*8 end} end
local function noop() end
ISPanel={new=function() return {initialise=noop,addChild=noop,removeChild=noop,setVisible=noop,drawText=noop,drawRect=noop} end}
ISButton={new=function(_,x,y,w,h,title,target,callback)
    return {x=x,y=y,width=w,height=h,initialise=noop,setEnable=function(self,on) self.enable=on end,
        click=function(self) callback(target,self) end}
end}
local bar={state={controller=c},map={width=800,height=600,addChild=noop,removeChild=noop}}
bar.map._cmlCanvasToolbar=bar
function bar.makeMovable(p)
    p.releasePopup,p.drawGrip=noop,noop
    function p:popupBounds(w,h) self.width,self.height=w,h;assert(w<=800 and h<=600) end
end
local opened,p=S.open(bar);assert(opened and p and not S.open(bar));p:render()
for _,button in pairs(p.buttons) do assert(button.x>=0 and button.y>=0 and button.x+button.width<=p.width and button.y+button.height<=p.height) end
p.buttons.Sample:click();p.buttons.Save2:click();assert(p.pending==2 and S.load(2).sample.kind=="rect")
p:layout();assert(p.pending==2 and p.message and p.buttons.Confirm.enable)
p.buttons.Save2:click();assert(S.load(2).sample.kind=="rect")
p.buttons.Done:click();p.buttons.Confirm:click();assert(not bar.popup and S.load(2).sample.kind=="rect")
assert(S.open(bar));p=bar.popup;p.buttons.Save2:click();p.buttons.Confirm:click();assert(S.load(2).sample.kind=="text")
p.buttons.Draw:click();assert(not bar.popup and bar.state.drawSample.kind=="text")
assert(S.open(bar));bar.popup.buttons.Reset:click();assert(not bar.state.drawSample)
print("Canvas style popup passed")
local Export=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local function share()
    local board,report=assert(Export.makeDocument(d,{kind="full"}))
    local wire=assert(Share.encode(board,report.source))
    assert(Share.decode(wire));return wire
end
local before=share()
local localOnly=M.clone(pick);localOnly.style.width=127.875
assert(S.save(3,localOnly,S.load(3).raw));assert(S.load(3).sample.style.width==127.875)
assert(before==share() and not before:find("127.875",1,true))
assert(c:undoOnce() and d.items[3].style.width==1)
assert(c:redoOnce() and d.items[3].style.width==4 and d.items[2].style.ink.r==1)
assert(S.load(3).sample.style.width==127.875)
print("Canvas style share isolation and redo passed")
-- Callouts and number markers exchange appearance only. A saved preset
-- cannot turn another object into a number or move either callout anchor.
local notes=M.new("notes")
assert(M.add(notes,{kind="note",id="call",x=1,y=2,text="Here",leader={x=300,y=400},style={ink="#123456",fontSize=27}}))
assert(M.add(notes,{kind="note",id="num",x=3,y=4,text="12",numbered=true,style={ink="#FFEEDD",fontSize=15}}))
local nc=assert(C.new(notes));assert(nc:setSelection({"call"},"call"))
local call=assert(S.sample(nc));assert(not call.leader and not call.text and not call.style.leader)
assert(nc:setSelection({"num"},"num"));local number=assert(S.sample(nc))
assert(not number.numbered and not number.style.numbered and not number.text)
assert(S.apply(nc,call));local num=notes.items[2]
assert(num.numbered and num.text=="12" and num.style.fontSize==27 and not num.leader and num.x==3 and num.y==4)
assert(nc:setSelection({"call"},"call"));assert(S.apply(nc,number));local body=notes.items[1]
assert(body.text=="Here" and not body.numbered and body.x==1 and body.y==2 and body.leader.x==300 and body.leader.y==400)
assert(body.style.fontSize==15 and nc:undoOnce() and notes.items[1].style.fontSize==27 and nc:redoOnce())
for _,tool in ipairs({"number","callout"}) do
    local created=S.creation({drawSample=call},tool,{referenceScale=7})
    assert(created.fontSize==27 and created.ink and created.referenceScale==7 and not created.leader and not created.numbered)
end
print("Canvas note appearance isolation passed")
local legacy={kind="note",style={ink={r=1,g=0,b=0,a=1},layout="vertical",columnGap=15,lineColors={"#112233"}}}
local raw=require("CML_Json").encode({version=2,generation=7,sample=legacy})
files["canvas/styles_v1_1_1.json"]=raw
local slot=assert(S.load(1));assert(slot.raw==raw and not slot.sample.style.lineColors and slot.sample.style.columnGap==15)
assert(S.save(1,legacy,slot.raw) and legacy.style.lineColors and not S.load(1).raw:find("lineColors",1,true))
assert(not S.creation({drawSample=legacy},"guideList",{}).columnGap)
local paths=M.new("paths")
for _,kind in ipairs({"line","polyline"}) do
    assert(M.add(paths,{kind=kind,id=kind,points={{x=1,y=2},{x=5,y=6}},style={arrow="both"}}))
end
local pc=C.new(paths)
for _,kind in ipairs({"line","polyline"}) do
    assert(pc:setSelection({kind},kind));local sampled=assert(S.sample(pc))
    assert(sampled.style.arrow=="both" and S.creation({drawSample=sampled},"polyline",{}).arrow=="both")
    assert(S.save(1,sampled,S.load(1).raw) and S.load(1).sample.style.arrow=="both")
end
print("Legacy row color filtering and path arrows passed")
do
    local theme=require("CML_Theme")
    local before=M.encode(d)
    local input={fontSize=20}
    theme.setPreferences({uiMode="modern",uiFont="reed",canvasFont="ink"})
    theme.preview({canvasFont="slate"})
    for _,tool in ipairs({"text","note","guideList","verticalShop","bracketNote","number","callout"}) do
        local created=S.creation({},tool,input)
        assert(created.fontId=="@follow" and created.fontVersion==1 and not input.fontId)
    end
    assert(not S.creation({drawSample={kind="text",style={}}},"note",{}).fontId)
    assert(S.creation({}, "text", {fontId="slate",fontVersion=1}).fontId=="slate")
    assert(not S.creation({},"line",{}).fontId and M.encode(d)==before)
    local board=M.new("follow")
    assert(M.add(board,{kind="text",x=0,y=1,text="A",style=S.creation({},"text",input)}))
    assert(M.decode(M.encode(board)).items[1].style.fontId=="ink")
    theme.preview(nil)
    theme.setPreset("classic_vanilla")
    assert(S.creation({},"text",input).fontId=="@follow" and M.encode(d)==before)
    assert(not M.decode(M.encode(board)).items[1].style.fontId)
    assert(board.items[1].style.fontId=="@follow")
end
print("New text follows the saved default without rewriting samples or existing items")
