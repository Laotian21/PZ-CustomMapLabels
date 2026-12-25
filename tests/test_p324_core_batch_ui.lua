-- Exercise the real batch callbacks, including page-local versus all results.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
UIFont={Small="Small"}
local tm={getFontHeight=function() return 26 end,MeasureStringX=function(_,font,s) return #s*10 end}
function getTextManager() return tm end
function getText(k,a,b)
    local key=k:gsub("^UI_CML_Labels_","")
    if a then key=key.." "..a end
    if b then key=key.."/"..b end
    return key
end
local function widget(x,y,w,h)
    local b={x=x,y=y,width=w,height=h,visible=true}
    function b:setTitle(s) self.title=s end
    function b:setTooltip(s) self.tooltip=s end
    function b:setEnable(v) self.enable=v end
    function b:setVisible(v) self.visible=v end
    return b
end
ISButton={}
function ISButton:new(x,y,w,h,label,target,callback)
    local b=widget(x,y,w,h)
    b.target,b.onclick,b.title=target,callback,label
    return b
end
local B=require("CML_PersonalBrowse")
local w={preferencesOnly=true,browsing=true,mapUI={},labelBatch=true,labelList=widget(0,0,722,120)}
w.mapUI._cmlDraftWindow=w
w.labelList.itemheight=60
for _,key in ipairs({"pinBtn","myAdd","myRefresh","personalEditBtn","hideBtn","jumpBtn","resetBtn","backBtn"}) do
    w[key]=widget(0,0,150,40)
end
local items={}
for i=1,7 do items[i]={scope="vanilla",id="row"..i,custom=i<=3} end
function w:filterLabels() self.pageRows=B.page(self,items) end
B.attach(w,function(b) return b end,12,90,728,40,512)
B.reset(w);assert(B.layout(w,true)>0)
w:filterLabels()
local b=w.labelButtons
local function click(k)
    local v=b[k];assert(v.visible and v.enable~=false,k)
    v.onclick(w,v)
end
local last=0
for _,k in ipairs({"Prev","Next","Page","All"}) do
    local v=b[k];assert(v.x>=last and v.x+v.width<=740,k);last=v.x+v.width
end
assert(b.Page.x-b.Next.x-b.Next.width>b.Next.x-b.Prev.x-b.Prev.width)
assert(w.labelPages==4 and not b.Prev.enable and not b.Checked.enable)
assert(b.Page.title:find("1/4",1,true) and b.Checked.title:find("0",1,true))
click("Page")
assert(b.Checked.title:find("Checked 2",1,true) and b.Hide.enable and b.Show.enable)
click("Next")
local function empty(t) for _ in pairs(t) do return false end;return true end
assert(w.labelPage==2 and empty(w.labelChecked) and not b.Hide.enable and not b.Show.enable)
click("All")
assert(w.labelAll and b.Checked.title:find("AllCount 7",1,true))
B.toggle(w,w.pageRows[1])
assert(not w.labelAll and b.Checked.title:find("Checked 1",1,true))
click("Checked");assert(not b.Checked.enable and empty(w.labelChecked))
click("All");click("Modified")
assert(not w.labelAll and w.labelPage==1 and #w.labelResults==3 and not b.Hide.enable)
click("Next");click("Page")
assert(not b.Next.enable and b.Checked.title:find("1",1,true))
w.mapUI._cmlDraftWindow=nil
b.All.onclick(w,b.All);assert(not w.labelAll)
print("P3.24 personal batch count, selection scope, paging and stale controls passed")
