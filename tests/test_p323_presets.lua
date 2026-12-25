if package and package.path then
    package.path="src/CustomMapLabels_Packs/42/media/lua/client/?.lua;src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path
end
local P=require("CML_CanvasPresets")
local S=require("CML_CanvasStyles")
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local J=require("CML_Json")
local Theme=require("CML_Theme")
local files,store,fault,writes={},{},nil,0
local function noop() end
function getModStorage() return store end
function store:exists(path) return files[path]~=nil end
function store:reader(path)
    local raw=files[path]
    return {readLine=function() local s=raw;raw=nil;return s end,close=noop}
end
function store:writer(path)
    writes=writes+1
    return {write=function(_,s)
        files[path]=fault=="short" and s:sub(1,14) or fault=="foreign" and "other writer" or s
    end,close=function() return fault~="close" end}
end
function store:delete(path) files[path]=nil end
local path1,path2="canvas/named_styles_v1_1.json","canvas/named_styles_v1_2.json"
local cn=assert(J.decode('"\u5730\u56fe"'))
local draft={fontSize=21,fontId="@follow",fontVersion=1,ink="#112233",bold=true,underline=true,strike=false,italic=true,
    lineStyles={{line=1,bold=false},{line=3,fontId="reed",fontVersion=1}},referenceScale=1,rotation=5,
    text="private body",x=123,y=456,id="private-id",leader={x=3,y=4},minZoom=4,anchorX=.3,matchPerspective=true}
local sample=assert(S.fromStyle("text",draft))
assert(not sample.style.text and not sample.style.anchorX and not sample.style.referenceScale)
assert(sample.style.strike==false and sample.style.italic and sample.style.bold and sample.style.underline)
local empty=assert(P.load())
local t,why,id=P.change(empty,"Save",nil,"  "..cn.."  ",sample)
assert(t and not why and t.items[1].name==cn and t.items[1].id==id)
assert(not files[path1]:find("private",1,true) and not files[path1]:find("referenceScale",1,true))
local st={tool="guideList",nextTextSize=42}
assert(S.useNamed(st,id) and st.tool=="text" and st.namedPreset==id and not st.nextTextSize)
local made=S.creation(st,"text",{})
assert(made.fontId=="@follow" and made.lineStyles[1].bold==false and made.lineStyles[2].fontId=="reed")
made.lineStyles[1].bold=true;assert(not P.load().items[1].sample.style.lineStyles[1].bold)
assert(not P.change(empty,"Save",nil,"stale",sample) and writes==1)
for _,s in ipairs({"","   ","line\nbreak",string.rep("a",41)}) do assert(not P.change(t,"Save",nil,s,sample)) end
assert(not P.change(t,"Save",nil,"private",{kind="text",style=sample.style,text="forbidden"}))
local bad=M.clone(sample);bad.style.lineStyles[1].id="bad";assert(not P.change(t,"Save",nil,"bad",bad))
local new=M.clone(sample);new.style.fontSize=30
local nope,reason,target=P.change(t,"Save",nil,cn,new)
assert(not nope and reason=="ConfirmReplace" and target==id and writes==1)
assert(not P.change(t,"Save",nil,cn,new,"other"))
local edited=assert(P.change(t,"Save",nil,cn,new,id))
assert(edited.items[1].id==id and edited.items[1].sample.style.fontSize==30)
assert(not P.change(t,"Save",nil,cn,sample,id))
local saved1,saved2=files[path1],files[path2]
for _,mode in ipairs({"short","close","foreign"}) do
    fault=mode
    assert(not P.change(edited,"Rename",id,"failed"))
    if mode=="foreign" then assert(files[path1]=="other writer") end
    assert(P.load().items[1].name==cn)
    files[path1],files[path2]=saved1,saved2
end
fault=nil
files[path2]="{"
assert(P.load().generation==1)
files[path2]='{"version":2,"generation":5,"items":[]}'
assert(not P.load() and not P.change(t,"Rename",id,"lost"))
files[path2]=files[path1];assert(not P.load())
files[path2]=saved2
t=assert(P.change(edited,"Rename",id,"Renamed"))
local other=assert(P.change(t,"Save",nil,"Other",new))
assert(not P.change(other,"Rename",id,"other"))
local no,err=P.change(other,"Delete",id)
assert(not no and err=="ConfirmDelete")
t=assert(P.change(other,"Delete",id,nil,nil,id));assert(#t.items==1 and not P.find(t,id))
local c=assert(C.new(M.new("icons")))
assert(c:create({kind="icon",symbolId="Pin",x=10,y=20,style={ink="#6699CC",scale=2,fixedSize=true,anchorX=.2,matchPerspective=true}}))
local icon=assert(S.sample(c))
assert(not icon.symbolId and not icon.style.anchorX and icon.style.ink.b==204/255)
assert(S.apply(c,sample))
local obj=c:selected()
assert(obj.kind=="icon" and obj.symbolId=="Pin" and obj.style.ink.r==17/255 and not obj.style.fontId and obj.style.scale==2)
assert(obj.style.anchorX==.2 and obj.style.matchPerspective and c:undoOnce())
assert(c:create({kind="note",x=5,y=6,text="Keep",style={fontSize=17,scale=1}}))
assert(S.apply(c,icon))
obj=c:selected();assert(obj.text=="Keep" and obj.style.scale==1 and not obj.style.fixedSize and obj.style.fontSize==17)
assert(S.apply(c,sample) and c:selected().style.bold and c:selected().style.fontId=="@follow" and c:undoOnce())
t=assert(P.change(t,"Save",nil,"Icon",icon));assert(#S.namedList()==1)
for i=3,24 do t=assert(P.change(t,"Save",nil,"Slot "..i,icon)) end
local full,limit=P.change(t,"Save",nil,"extra",icon);assert(not full and limit=="Full")
assert(P.change(t,"Save",nil,"Other",sample,t.items[1].id))
assert(S.save(2,sample) and S.load(2).sample.style.strike==false and #P.load().items==24)

-- Actual style dialog callbacks, keyboard cancellation and active map guards.
files={}
UIFont={Small=1}
local font=32
function getText(k) return k:gsub("UI_CML_CanvasStyles_","") end
local tm={getFontHeight=function() return font end,MeasureStringX=function(_,f,s) return #s*14 end}
function getTextManager() return tm end
local W={initialise=noop,instantiate=noop,drawText=noop,drawRect=noop}
function W:new() return setmetatable({children={}},{__index=self}) end
function W:addChild(b) self.children[b]=true end
function W:removeChild(b) assert(self.children[b]);self.children[b]=nil end
function W:setX(n) self.x=n end
function W:setY(n) self.y=n end
function W:setWidth(n) self.width=n end
function W:setHeight(n) self.height=n end
function W:setTitle(s) self.title=s end
function W:setEnable(v) self.enable=v end
function W:setVisible(v) self.visible=v end
function W:focus() self.focused=true end
function W:unfocus() self.focused=false end
function W:setText(v) self.text=v end
function W:getText() return self.text end
function W:click() self.fn(self.owner,self) end
ISPanel=W
ISTextEntryBox={new=function(_,s) local b=W:new();b.text=s;return b end}
ISButton={new=function(_,x,y,w,h,title,owner,fn)
    local b=W:new();b.owner,b.fn,b.x,b.y,b.width,b.height=owner,fn,x,y,w,h;return b
end}
local map=W:new();map.width,map.height=800,600
local bar={map=map,state={controller=c,tool="note",nextTextSize=24,changed=function(self) self.dirty=true end}}
map._cmlCanvasToolbar=bar
function bar.makeMovable(p)
    p.releasePopup,p.drawGrip=noop,noop
    function p:popupBounds(w,h) self.width,self.height=w,h end
    function p:closePanel() bar.popup=nil;map:removeChild(self) end
end
for _,theme in ipairs({"obsidian","atlas_dark","atlas_light","stealth","classic_vanilla"}) do
    assert(Theme.setPreset(theme))
    local ok,p=S.saveTemplate(bar)
    assert(ok and p.entry.focused and bar.popup==p)
    p:render()
    for _,b in pairs(p.buttons) do assert(b.x>=0 and b.y>=0 and b.x+b.width<=p.width and b.y+b.height<=p.height) end
    p.entry:setText(theme);p.buttons.Save:click()
    assert(p.selected.name==theme and p.selected.sample.style.fontSize==24)
    p.buttons.Save:click();assert(p.pending)
    p.entry:setText("changed");p.buttons.Confirm:click();assert(not p.pending and p.selected.name==theme)
    p.entry:setText("Local "..theme);p.buttons.Rename:click();assert(p.selected.name=="Local "..theme)
    p.buttons.Delete:click();assert(p.pending)
    p:key(1,false);assert(not p.pending and bar.popup==p)
    p.buttons.Draw:click();assert(not bar.popup and bar.state.namedPresetName=="Local "..theme)
    p.buttons.Delete:click();assert(not p.pending)
end
assert(S.open(bar));bar.popup.buttons.Named:click()
local p=assert(bar.popup);assert(p.namedLibrary)
local n=#c.undo
p.buttons.Apply:click();assert(not bar.popup and #c.undo==n+1 and bar.state.dirty)
assert(S.open(bar));bar.popup.buttons.Named:click();p=bar.popup
p.buttons.Delete:click();p.buttons.Confirm:click();assert(#P.load().items==4)
p.buttons.Done:click();assert(bar.popup and bar.popup.buttons.Sample)
print("P3.23 named style library, recovery, UI and icon isolation passed")
