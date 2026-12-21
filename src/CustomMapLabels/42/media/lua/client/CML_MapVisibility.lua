-- Other map panels may hide direct children, leaving map callbacks running.
-- Never change another panel's visibility or take over its restore list.
local Pan=require("CML_MapPan")
local Visibility = {}

function Visibility.hidden(child)
    if not child then return false end
    if child.getIsVisible then return not child:getIsVisible() end
    if child.isVisible then return not child:isVisible() end
    return child.visible == false
end

function Visibility.paused(ui)
    return ui and Visibility.hidden(ui._cmlPacksBtn)
end

-- An editor can remain open in UIManager while its map interactions pause.
function Visibility.editorPaused(ui,w)
    if not w or not (Visibility.paused(ui) or Visibility.hidden(w) or Visibility.hidden(w.toolbar)) then return false end
    w.drag=nil
    Pan.reset(w)
    return true
end

return Visibility
