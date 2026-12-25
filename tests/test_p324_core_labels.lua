if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local V=require("CML_Visibility")
local files={};local store={}
function store:exists(p) return files[p]~=nil end
function store:reader(p) local lines={};for x in (files[p] or ""):gmatch("[^\n]+") do lines[#lines+1]=x end;local i=0;return {readLine=function() i=i+1;return lines[i] end,close=function() end} end
function store:writer(p) return {write=function(_,s) files[p]=s end,close=function() end} end
getModStorage=function() return store end
V.reset();assert(V.identity({scope="mine",id="p4",key="CML_Local_p4"})=="hidden:mine:p4:CML_Local_p4")
assert(not V.identity({scope="mine",id="p4",key="x"}))
local rows={{scope="mine",id="p4",key="CML_Local_p4"},{scope="mine",id="p4",key="CML_Local_p4"},{scope="mine",id="bad",key="x"},{scope="mine",id="p5",key="CML_Local_p5"}}
local stats,commit=V.reviewHidden(rows,true,function(r) return r.id~="p5" end)
assert(stats.total==4 and stats.changed==1 and stats.duplicate==1 and stats.skipped==2)
assert(commit() and V.hidden("mine","p4","CML_Local_p4"));assert(not commit())
local _,again=V.reviewHidden({rows[1]},false);files["always_visible_0.txt"]="CML1 1 0\nEND\n";assert(not again())
print("P3.24 visibility identity and one-shot batch OK")
