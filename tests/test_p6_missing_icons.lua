-- Missing dependency rows in the manager and import preview share these handlers.
if package and package.path then
    package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;" .. package.path
end
UIFont = {Small="Small"}
function getTextManager()
    return {getFontHeight=function() return 28 end, MeasureStringX=function(_,_,s) return #s*14 end}
end
function getText(k,v)
    local labels = {CopyDetails="Copy details", Ids="Icon IDs:", Disputed="Conflict:",
        ModId="Mod ID: ", WorkshopId="Workshop ID: ", UnknownMod="Unattributed", CopiedDetails="Copied"}
    return (labels[k:match("MissingIcons_(.+)")] or k) .. tostring(v or "")
end
local UI = require("CML_PackManagerUI")
local PM = require("CML_PackManager")
local name = string.rep("Long name ",20)
local mods = PM.resolveMissingIconMods({requiredIconMods={
    {name="One",modId="A",workshopId="123",symbolIds={"same","a","present"}},
    {name=name,modId="B",workshopId="234",symbolIds={"b","b","same","c"}},
    {name="",modId="C",symbolIds={"d"}},
    {name="Other",modId="D",workshopId="234",symbolIds={"same"}}
}}, {"a","b","c","d","same","unlisted"})
local clip, calls = nil, 0
Clipboard = {setClipboard=function(s) clip=s; calls=calls+1 end}
local win = {rawJson="frozen", isMouseOver=function() return false end,
    getMouseX=function() return 244 end, getMouseY=function() return 515 end,
    drawRect=function(_,x,y,w,h) assert(x>=100 and x+w<=700 and y+h<=538) end,
    drawText=function(_,s,x,y) assert(x>=100 and x+#s*14<=700 and y+28<=538) end}
local function draw(i)
    win.missingOffset=i-1
    UI.drawMissingMods(win,mods,6,100,510,600,538,UIFont.Small,28,33)
    local a = win.missingArea
    assert(#a.details==1 and a.details[1].info==mods[i])
    local t = a.details[1]
    assert(not a.rows[1] or a.rows[1].x+a.rows[1].w<t.x)
    return t.x+2,t.y+4
end
local x,y = draw(1)
assert(UI.missingModsMouseWheel(win,1) and not win.missingArea and win.missingOffset==1)
x,y = draw(2)
win.isBlockedByModal=function() return true end
assert(UI.missingModsMouseDown(win,x,y) and calls==0)
win.isBlockedByModal=nil
assert(UI.missingModsMouseDown(win,x,y) and calls==1 and win.statusMsg=="Copied")
assert(clip==name.."\nMod ID: B\nWorkshop ID: 234\nIcon IDs: b, c\nConflict: same",clip)
assert(win.rawJson=="frozen" and #mods[2].symbolIds==4)
UI.missingModsMouseDown(win,draw(3))
assert(clip=="C\nMod ID: C\nWorkshop ID: -\nIcon IDs: d",clip)
UI.missingModsMouseDown(win,draw(4))
assert(clip=="Conflict: same",clip)
UI.missingModsMouseDown(win,draw(5))
assert(clip=="Unattributed\nWorkshop ID: -\nIcon IDs: unlisted",clip)
for _,fn in ipairs({function() return false end,function() error("denied") end}) do
    Clipboard.setClipboard=fn
    assert(UI.missingModsMouseDown(win,x,y) and win.statusIsError and win.statusMsg=="UI_CML_Export_ClipboardFail")
end
print("PASS P6.2 missing icon details, conflicts, clipping, scroll and clipboard errors")
