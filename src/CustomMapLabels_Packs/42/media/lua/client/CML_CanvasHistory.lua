-- All surfaces navigate the controller's existing undo and redo stacks.
local History={}
function History.shortcut(key,release)
    if release or not Keyboard or not isCtrlKeyDown or not isCtrlKeyDown() then return end
    if key==Keyboard.KEY_Z then return "undo" end
    if key==Keyboard.KEY_Y then return "redo" end
end
function History.available(c,key)
    return c and not c.gesture and c[key] and #c[key]>0 or false
end
function History.navigate(c,key)
    if not History.available(c,key) then return false end
    if key=="undo" then return c:undoOnce() end
    if key=="redo" then return c:redoOnce() end
    return false
end
function History.enable(b,enabled)
    if b and b._cmlHistoryEnabled~=enabled then
        b._cmlHistoryEnabled=enabled
        if b.setEnable then b:setEnable(enabled) else b.enable=enabled end
    end
end
return History
