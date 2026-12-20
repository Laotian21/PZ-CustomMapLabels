if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local E=require("CML_AuthorExchange")
local J=require("CML_JsonCodec")
local files,clipboard,reads,writes,hook={},nil,0,0
local store={}
function getModStorage() return store end
function store:list(path)
    local names={}
    for k in pairs(files) do
        local dir,name=k:match("^([^/]+)/([^/]+)$")
        if dir==path then names[#names+1]=name end
    end
    return {size=function() return #names end,get=function(_,i) return names[i+1] end}
end
function store:exists(path) return files[path]~=nil end
function store:reader(path)
    reads=reads+1
    if hook then hook(path) end
    local raw=files[path]
    if not raw then return nil end
    local pos=1
    return {readLine=function()
        if pos>#raw then return nil end
        local n=raw:find("\n",pos,true) or #raw+1
        local v=raw:sub(pos,n-1)
        pos=n+1
        return (v:gsub("\r$",""))
    end,close=function() end}
end
function store:writer(path)
    assert(path:match("^author_archive/") and not files[path])
    writes=writes+1
    return {write=function(_,raw) files[path]=raw end,close=function() end}
end
Clipboard={setClipboard=function(raw) clipboard=raw end}
local function step(status,prior)
    local plan,why=E.step(prior and prior.raw)
    assert(why==status,"expected "..status.." got "..tostring(why))
    return plan
end
local function add(id,line)
    local path="drafts/draft_"..id
    local body="[\n  "..line.."\n]"
    files[path..".json"]=body:gsub("\n","\r\n").."\r\n"
    files[path..".ready"]="ready:"..tostring(#body).."\n"
    return path
end
local function record(key)
    return '{"id":"example","scope":"mod","name":{"en":"Example","cn":"Example"},"workshopId":"","modIds":["Example"],"label":{"key":"MapLabel_'..key..'","x":10,"y":12,"type":"Town","scale":3,"text":{"en":"Park","cn":"\\u516c\\u56ed"}}}'
end
local remove='{"action":"deleteLabel","scope":"mod","id":"example","last":false,"before":{"key":"MapLabel_Park","x":10,"y":12,"type":"Town","scale":3,"text":{"cn":"\\u516c\\u56ed","en":"Park"}}}'
files["drafts/draft_2_1.json"]="partial"
files["drafts/.claiming/draft_1_2.ready"]="ready:42"
files["drafts/../../unsafe.ready"]="ready:1"
files["draft_mod_labels.json"]="legacy"
files["personal/draft_5_4.ready"]="ready:1"
local raise,raised=error,0
error=function(msg) raised=raised+1;return raise(msg) end
step("Empty")
assert(reads==0 and writes==0)
local later=add("100_10",remove)
local earlier=add("100_2",record("Park"))
local p=step("Confirm")
assert(p.count==2 and p.removed==1 and not clipboard and writes==0)
local third=add("101_1",record("North"))
local next=step("Confirm",p)
assert(next.count==3 and writes==0)
add("101_1",record("South"))
local revised=step("Confirm",next)
assert(revised.raw~=next.raw and writes==0)
local sent=step("Copied",revised)
assert(clipboard==sent.raw and writes==2)
local doc=J.decode(clipboard)
assert(doc.format=="CML_AUTHOR_BATCH_V1" and doc.sources[1]=="draft_100_2" and #doc.drafts==3)
assert(doc.drafts[2].action=="deleteLabel" and doc.drafts[3].label.key=="MapLabel_South")
assert(files[earlier..".json"] and files[later..".ready"])
step("Empty")
files[earlier..".json"],files[earlier..".ready"]=nil,nil
step("Empty")
add("101_1",record("North"))
step("Changed")
add("101_1",record("South"))
local fourth=add("101_2",record("West"))
local more=step("Confirm")
assert(more.count==1 and more.removed==0)
error=raise
assert(raised==0,"Expected outcomes must never call error() in B42")
Clipboard.setClipboard=function() return false end
error=function(msg) raised=raised+1;return raise(msg) end
local localOnly=step("Archived",more)
assert(files[localOnly.base..".json"]==more.raw and clipboard==sent.raw)
step("Empty")
files[sent.base..".ready"]="ready:1"
step("Invalid")
files={}
local bad=add("1_1",record("X"):gsub('"mod"','"mine"'))
step("Invalid")
add("1_1",record("X"):gsub('"id":','"symbols":[],"id":'))
step("Invalid")
add("1_1",record("X"))
files[bad..".ready"]="ready:9"
step("Invalid")
add("1_1",record("X"))
local observed=step("Confirm")
hook=function(path) if path==bad..".json" then files[bad..".ready"]=nil end end
step("IO",observed)
assert(writes==4 and clipboard==sent.raw)
hook=nil
add("1_1",record("X"))
hook=function(path)
    if path:match("^author_archive/") then files[path]="truncated" end
end
step("IO",observed)
assert(not files[observed.base..".ready"] and files[bad..".ready"] and clipboard==sent.raw)
hook=nil
step("Conflict")
-- A crash after JSON readback but before receipt can resume the same batch.
files[observed.base..".json"]=observed.raw
local recovered=step("Confirm")
local priorWrites=writes
step("Archived",recovered)
assert(writes==priorWrites+1 and files[observed.base..".json"]==observed.raw)
step("Empty")
files={}
for i=1,65 do add("20_"..tostring(i),record("X")) end
local first=step("Confirm")
assert(first.count==64)
step("Archived",first)
local tail=step("Confirm")
assert(tail.count==1 and tail.raw:find("draft_20_65",1,true))
files={}
add("1_1",record("X"):gsub('"scale":3','"scale":3,"r":1.1'))
step("Invalid")
add("1_1",record("X"):gsub('"scale":3','"scale":3,"minZoom":1'))
step("Invalid")
add("1_1",record("X"):gsub('"scale":3','"scale":3,"minZoom":1,"maxZoom":17'))
step("Confirm")
error=raise
assert(raised==0,"Validation failures must not emit a Lua exception")
print("P6.3 author exchange passed")
