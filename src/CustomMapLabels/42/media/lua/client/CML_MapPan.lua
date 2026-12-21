-- B42 middle button has no map callbacks. Poll during editing only.
-- Reproject against the initial view; never synthesize a left click.
local Pan={}

-- A gesture belongs to the tool that saw the press. When ownership
-- changes, discard the old anchor and wait for a fresh middle press.
function Pan.reset(s)
    s.middlePan=nil
    s.middleHeld=isMouseButtonDown and isMouseButtonDown(2) or false
end

function Pan.overPanel(w)
    return w.isMouseOver and w:isMouseOver()
end

function Pan.update(ui, s, blocked, overPanel)
    local api=ui.mapAPI
    if not isMouseButtonDown then return end
    local down = isMouseButtonDown(2)
    local pressed = down and not s.middleHeld
    s.middleHeld = down
    if not down or blocked or not api
        or (ui.symbolsUI and ui.symbolsUI.currentTool) then
        s.middlePan = nil
        return
    end
    if not pressed and not s.middlePan then return end
    local x, y = ui:getMouseX(), ui:getMouseY()
    if x < 0 or y < 0 or x >= ui.width or y >= ui.height then
        s.middlePan = nil
        return
    end
    if pressed then
        if (overPanel and overPanel(s,x,y)) or (ui.isMouseOver and not ui:isMouseOver())
            or not api.getCenterWorldX or not api.getCenterWorldY or not api.getZoomF
            or not api.centerOn or not api.uiToWorldX or not api.uiToWorldY then return end
        s.middlePan = { x=x, y=y, cx=api:getCenterWorldX(), cy=api:getCenterWorldY(),
            zoom=api:getZoomF(), wx=api:uiToWorldX(x,y), wy=api:uiToWorldY(x,y) }
        return
    end
    local pan = s.middlePan
    if x == pan.x and y == pan.y then return end
    pan.x, pan.y = x, y
    local wx = api:uiToWorldX(x,y,pan.zoom,pan.cx,pan.cy)
    local wy = api:uiToWorldY(x,y,pan.zoom,pan.cx,pan.cy)
    api:centerOn(pan.cx + pan.wx - wx, pan.cy + pan.wy - wy)
end

return Pan
