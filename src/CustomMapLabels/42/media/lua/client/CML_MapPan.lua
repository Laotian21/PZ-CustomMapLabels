-- B42 middle button has no map callbacks. Poll during editing only.
-- Reproject against the initial view; never synthesize a left click.
local Pan={}
local function finite(n) return type(n)=="number" and math.abs(n)<math.huge end
local function begin(api,x,y)
    local cx,cy,z=api:getCenterWorldX(),api:getCenterWorldY(),api:getZoomF()
    local wx,wy=api:uiToWorldX(x,y),api:uiToWorldY(x,y)
    if finite(cx) and finite(cy) and finite(z) and finite(wx) and finite(wy) then
        return {x=x,y=y,cx=cx,cy=cy,zoom=z,wx=wx,wy=wy}
    end
end
local function move(api,pan,x,y)
    local wx=api:uiToWorldX(x,y,pan.zoom,pan.cx,pan.cy)
    local wy=api:uiToWorldY(x,y,pan.zoom,pan.cx,pan.cy)
    if not finite(wx) or not finite(wy) then return false end
    local cx,cy=pan.cx+pan.wx-wx,pan.cy+pan.wy-wy
    if not finite(cx) or not finite(cy) or api:centerOn(cx,cy)==false then return false end
    pan.x,pan.y=x,y
    return true
end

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
    if not finite(x) or not finite(y) or x < 0 or y < 0 or x >= ui.width or y >= ui.height then
        s.middlePan = nil
        return
    end
    if pressed then
        if (overPanel and overPanel(s,x,y)) or (ui.isMouseOver and not ui:isMouseOver())
            or not api.getCenterWorldX or not api.getCenterWorldY or not api.getZoomF
            or not api.centerOn or not api.uiToWorldX or not api.uiToWorldY then return end
        local ok,pan=pcall(begin,api,x,y)
        s.middlePan=ok and pan or nil
        return
    end
    local pan = s.middlePan
    if x == pan.x and y == pan.y then return end
    local ok,moved=pcall(move,api,pan,x,y)
    if not ok or not moved then s.middlePan=nil end
end

return Pan
